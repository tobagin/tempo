/* PatternEngine.vala
 *
 * Copyright 2025-2026 Tobias Guimarães
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

using GLib;
using Gst;

namespace Tempo {

    /**
     * Pattern playback engine with sample-accurate audio-clock timing.
     *
     * Plays rhythm patterns with accurate loop wrap-around, per-pattern
     * subdivisions (e.g., triplets for Swing Ride, 16ths for Clave/Bossa),
     * per-step sound type ("high"/"low"), and user-configured volumes/sounds.
     */
    public class PatternEngine : GLib.Object {

        // Properties
        public RhythmPattern? active_pattern { get; set; default = null; }
        public bool is_running { get; private set; default = false; }
        public int current_beat { get; private set; default = 0; }
        public int bpm { get; set; default = 120; }
        public int subdivisions_per_beat { get; set; default = 4; }

        // Signals
        public signal void step_occurred(PatternStep step, int beat_number);
        public signal void pattern_loop_completed();
        public signal void audio_system_failed(string error_message);

        // Audio mixer & thread-safe snapshot
        private AudioClickMixer mixer;
        private bool audio_initialized = false;
        private Mutex engine_mutex = Mutex();

        private AudioSample high_sample;
        private AudioSample low_sample;
        private float click_volume_f = 0.8f;
        private float accent_volume_f = 1.0f;

        // Pattern scheduling state (protected by engine_mutex)
        private Gee.ArrayList<PatternStep>? sorted_steps = null;
        private int pattern_position = 0;
        private double next_step_frame = 0.0;
        private uint64 session_generation = 0;

        // Visual-only fallback timer
        private uint timeout_id = 0;
        private int64 next_fallback_time_us = 0;

        // Settings reference
        private GLib.Settings? settings = null;

        /**
         * Creates a new PatternEngine.
         */
        public PatternEngine() {
            mixer = new AudioClickMixer();
            audio_initialized = mixer.is_audio_available();

            high_sample = mixer.get_builtin_sample("default", true);
            low_sample = mixer.get_builtin_sample("default", false);

            this.notify["active-pattern"].connect(() => {
                engine_mutex.lock();
                prepare_pattern_for_playback_locked();
                engine_mutex.unlock();
            });

            initialize_settings_and_audio();
        }

        /**
         * Access underlying mixer (useful for testing).
         */
        public AudioClickMixer get_mixer() {
            return mixer;
        }

        private void initialize_settings_and_audio() {
            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                settings = new GLib.Settings(Config.APP_ID);
                refresh_audio_config();

                settings.changed.connect((key) => {
                    switch (key) {
                        case "click-volume":
                        case "accent-volume":
                        case "high-sound-type":
                        case "low-sound-type":
                        case "use-custom-sounds":
                        case "high-sound-path":
                        case "low-sound-path":
                            refresh_audio_config();
                            break;
                    }
                });
            }

            if (!audio_initialized) {
                audio_system_failed("Failed to initialize GStreamer audio output for pattern engine.");
            }
        }

        /**
         * Reload pre-decoded high/low samples and user volumes from GSettings.
         */
        public void refresh_audio_config() {
            if (settings == null) {
                return;
            }

            float new_click_vol = (float)settings.get_double("click-volume").clamp(0.0, 1.0);
            float new_accent_vol = (float)settings.get_double("accent-volume").clamp(0.0, 1.0);

            bool use_custom = settings.get_boolean("use-custom-sounds");
            AudioSample? new_high = null;
            AudioSample? new_low = null;

            if (use_custom) {
                string custom_high = settings.get_string("high-sound-path");
                if (custom_high != null && custom_high.length > 0) {
                    new_high = mixer.load_custom_sample(custom_high);
                }
                string custom_low = settings.get_string("low-sound-path");
                if (custom_low != null && custom_low.length > 0) {
                    new_low = mixer.load_custom_sample(custom_low);
                }
            }

            if (new_high == null) {
                new_high = mixer.get_builtin_sample(settings.get_string("high-sound-type"), true);
            }
            if (new_low == null) {
                new_low = mixer.get_builtin_sample(settings.get_string("low-sound-type"), false);
            }

            engine_mutex.lock();
            click_volume_f = new_click_vol;
            accent_volume_f = new_accent_vol;
            high_sample = new_high;
            low_sample = new_low;
            engine_mutex.unlock();
        }

        /**
         * Start pattern playback.
         */
        public void start() {
            if (is_running) {
                return;
            }

            engine_mutex.lock();
            if (active_pattern == null) {
                engine_mutex.unlock();
                warning("Cannot start pattern engine: no active pattern");
                return;
            }

            prepare_pattern_for_playback_locked();
            if (sorted_steps == null || sorted_steps.size == 0) {
                engine_mutex.unlock();
                warning("Cannot start pattern engine: pattern has no steps");
                return;
            }

            is_running = true;
            current_beat = 0;
            pattern_position = 0;
            // Respect first step's offset if pattern doesn't start on beat 0 / sub 0
            double first_offset_ms = sorted_steps.get(0).calculate_time_ms(bpm, subdivisions_per_beat);
            next_step_frame = (first_offset_ms / 1000.0) * (double)AudioClickMixer.SAMPLE_RATE;
            session_generation++;
            engine_mutex.unlock();

            if (audio_initialized) {
                bool started = mixer.start_stream((block_start, block_frames) => {
                    process_audio_block(block_start, block_frames);
                });
                if (started) {
                    return;
                }
                audio_initialized = false;
            }

            next_fallback_time_us = GLib.get_monotonic_time() + (int64)(first_offset_ms * 1000.0);
            schedule_next_fallback_step();
        }

        /**
         * Stop pattern playback.
         */
        public void stop() {
            if (!is_running) {
                return;
            }

            engine_mutex.lock();
            is_running = false;
            current_beat = 0;
            pattern_position = 0;
            session_generation++;
            engine_mutex.unlock();

            mixer.stop_stream();

            if (timeout_id != 0) {
                Source.remove(timeout_id);
                timeout_id = 0;
            }
        }

        /**
         * Set the active pattern and prepare for playback.
         */
        public void set_pattern(RhythmPattern? pattern) {
            bool was_running = is_running;

            if (was_running) {
                stop();
            }

            active_pattern = pattern;

            engine_mutex.lock();
            prepare_pattern_for_playback_locked();
            engine_mutex.unlock();

            if (was_running && pattern != null) {
                start();
            }
        }

        /**
         * Calculate the exact time difference in milliseconds from step `from_index`
         * to `to_index`, correctly handling wrap-around at the end of the pattern.
         */
        public double calculate_step_interval_ms(int from_index, int to_index) {
            if (active_pattern == null || sorted_steps == null || sorted_steps.size == 0) {
                return 0.0;
            }

            var from_step = sorted_steps.get(from_index);
            var to_step = sorted_steps.get(to_index);

            double from_ms = from_step.calculate_time_ms(bpm, subdivisions_per_beat);
            double to_ms = to_step.calculate_time_ms(bpm, subdivisions_per_beat);
            double pattern_length_ms = active_pattern.length_beats * (60000.0 / (double)bpm);

            if (to_index <= from_index) {
                // Wrapped around to the next loop of the pattern
                double diff = (pattern_length_ms - from_ms) + to_ms;
                return double.max(1.0, diff);
            }

            double diff = to_ms - from_ms;
            return double.max(0.0, diff);
        }

        /**
         * Prepare pattern for playback by copying and sorting steps chronologically.
         */
        private void prepare_pattern_for_playback_locked() {
            if (active_pattern == null) {
                sorted_steps = null;
                return;
            }

            subdivisions_per_beat = active_pattern.subdivisions_per_beat.clamp(1, 8);

            sorted_steps = new Gee.ArrayList<PatternStep>();
            sorted_steps.add_all(active_pattern.get_steps());

            sorted_steps.sort((a, b) => {
                if (a.beat != b.beat) {
                    return a.beat - b.beat;
                }
                return a.subdivision - b.subdivision;
            });
        }

        /**
         * Resolve the audio sample and volume gain for a pattern step.
         */
        private void resolve_step_audio_locked(PatternStep step, out AudioSample sample, out float gain) {
            bool is_low = (step.sound_type != null && step.sound_type.down() == "low");
            sample = is_low ? low_sample : high_sample;

            switch (step.accent) {
                case AccentLevel.STRONG:
                    gain = accent_volume_f;
                    break;
                case AccentLevel.GHOST:
                    gain = click_volume_f * 0.4f;
                    break;
                case AccentLevel.REGULAR:
                default:
                    gain = click_volume_f;
                    break;
            }
        }

        /**
         * Sample-accurate audio block processor for pattern steps.
         */
        public void process_audio_block(int64 block_start_frame, int block_frames) {
            int64 block_end_frame = block_start_frame + block_frames;

            engine_mutex.lock();
            if (!is_running || sorted_steps == null || sorted_steps.size == 0 || active_pattern == null) {
                engine_mutex.unlock();
                return;
            }

            uint64 gen = session_generation;

            while (next_step_frame < (double)block_end_frame) {
                int offset = (int)Math.round(next_step_frame - (double)block_start_frame);
                if (offset < 0) {
                    offset = 0;
                }
                if (offset >= block_frames) {
                    break;
                }

                int cur_idx = pattern_position;
                var step = sorted_steps.get(cur_idx);

                AudioSample sample;
                float gain;
                resolve_step_audio_locked(step, out sample, out gain);
                mixer.trigger_at_offset(offset, sample, gain);

                current_beat = step.beat + 1;
                int cb_beat = current_beat;

                int next_idx = cur_idx + 1;
                bool looped = false;
                if (next_idx >= sorted_steps.size) {
                    next_idx = 0;
                    looped = true;
                }

                double diff_ms = calculate_step_interval_ms(cur_idx, next_idx);
                pattern_position = next_idx;
                next_step_frame += (diff_ms / 1000.0) * (double)AudioClickMixer.SAMPLE_RATE;

                var cb_step = step;
                bool cb_looped = looped;
                Idle.add(() => {
                    if (session_generation != gen || !is_running) {
                        return false;
                    }
                    step_occurred(cb_step, cb_beat);
                    if (cb_looped) {
                        pattern_loop_completed();
                    }
                    return false;
                });
            }

            engine_mutex.unlock();
        }

        /**
         * Begin deterministic audio-block simulation for unit tests without GStreamer.
         */
        public void begin_test_simulation() {
            engine_mutex.lock();
            prepare_pattern_for_playback_locked();
            is_running = (sorted_steps != null && sorted_steps.size > 0);
            current_beat = 0;
            pattern_position = 0;
            double first_offset_ms = (is_running)
                ? sorted_steps.get(0).calculate_time_ms(bpm, subdivisions_per_beat)
                : 0.0;
            next_step_frame = (first_offset_ms / 1000.0) * (double)AudioClickMixer.SAMPLE_RATE;
            session_generation++;
            engine_mutex.unlock();
        }

        /**
         * Visual-only fallback scheduler when audio is unavailable.
         */
        private void schedule_next_fallback_step() {
            if (!is_running || sorted_steps == null || sorted_steps.size == 0) {
                return;
            }

            int64 now = GLib.get_monotonic_time();
            int64 wait_us = next_fallback_time_us - now;
            int64 beat_us = (int64)((60.0 / (double)bpm) * 1000000.0);

            if (wait_us < -beat_us) {
                next_fallback_time_us = now;
                wait_us = 0;
            }

            uint wait_ms = (wait_us <= 0) ? 1 : (uint)(wait_us / 1000);
            timeout_id = Timeout.add(wait_ms, on_fallback_step_timeout);
        }

        private bool on_fallback_step_timeout() {
            timeout_id = 0;
            if (!is_running || sorted_steps == null || sorted_steps.size == 0 || active_pattern == null) {
                return false;
            }

            int cur_idx = pattern_position;
            var step = sorted_steps.get(cur_idx);
            current_beat = step.beat + 1;
            step_occurred(step, current_beat);

            int next_idx = cur_idx + 1;
            if (next_idx >= sorted_steps.size) {
                next_idx = 0;
                pattern_loop_completed();
            }

            double diff_ms = calculate_step_interval_ms(cur_idx, next_idx);
            pattern_position = next_idx;
            next_fallback_time_us += (int64)(diff_ms * 1000.0);

            schedule_next_fallback_step();
            return false;
        }

        /**
         * Check if audio system is available.
         */
        public bool is_audio_available() {
            return audio_initialized;
        }

        /**
         * Get current pattern information.
         */
        public HashTable<string, Variant> get_pattern_info() {
            var info = new HashTable<string, Variant>(str_hash, str_equal);

            if (active_pattern != null) {
                info["pattern_name"] = new Variant.string(active_pattern.name);
                info["pattern_length"] = new Variant.int32(active_pattern.length_beats);
                info["current_beat"] = new Variant.int32(current_beat);
                info["beat_in_pattern"] = new Variant.string("%d/%d".printf(
                    current_beat, active_pattern.length_beats));
            } else {
                info["pattern_name"] = new Variant.string("");
                info["pattern_length"] = new Variant.int32(0);
                info["current_beat"] = new Variant.int32(0);
                info["beat_in_pattern"] = new Variant.string("0/0");
            }

            info["is_running"] = new Variant.boolean(is_running);
            info["bpm"] = new Variant.int32(bpm);

            return info;
        }
    }
}
