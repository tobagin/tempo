/* AudioClickMixer.vala
 *
 * Copyright 2026 Tobias Guimarães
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
     * Immutable pre-decoded mono float PCM audio sample (44100 Hz).
     */
    public class AudioSample : GLib.Object {
        public float[] data;

        public AudioSample(owned float[] samples) {
            this.data = (owned) samples;
        }
    }

    /**
     * Active mixing voice triggered at an exact sample offset.
     */
    private class ActiveVoice : GLib.Object {
        public AudioSample sample;
        public int sample_pos;
        public int start_offset;
        public float gain;

        public ActiveVoice(AudioSample sample, int start_offset, float gain) {
            this.sample = sample;
            this.sample_pos = 0;
            this.start_offset = start_offset;
            this.gain = gain;
        }
    }

    /**
     * Callback invoked by the audio clock for each output block.
     * Implementations schedule clicks inside [block_start_frame, block_start_frame + block_frames)
     * by calling mixer.trigger_at_offset().
     */
    public delegate void AudioBlockCallback(int64 block_start_frame, int block_frames);

    /**
     * Sample-accurate low-latency audio click mixer backed by a continuous
     * GStreamer appsrc pipeline (44100 Hz, mono F32LE).
     *
     * Pre-decodes built-in WAVs and custom audio files into memory so beats
     * never tear down GStreamer pipelines, never cut off overlapping clicks
     * at high tempos/subdivisions, and fire with single-sample precision.
     */
    public class AudioClickMixer : GLib.Object {
        public const int SAMPLE_RATE = 44100;
        public const int BLOCK_FRAMES = 512;
        private const int MAX_CLICK_FRAMES = SAMPLE_RATE * 2; // 2 seconds max per click
        private const int MAX_ACTIVE_VOICES = 24;

        private Gst.Pipeline? pipeline = null;
        private Gst.App.Src? appsrc = null;
        private bool audio_available = false;
        private bool streaming = false;
        private int64 current_frame = 0;

        private Mutex state_mutex = Mutex();
        private Mutex cache_mutex = Mutex();
        private GenericArray<ActiveVoice> active_voices = new GenericArray<ActiveVoice>();
        private HashTable<string, AudioSample> sample_cache = new HashTable<string, AudioSample>(str_hash, str_equal);
        private AudioBlockCallback? block_callback = null;

        public AudioClickMixer() {
            initialize_pipeline();
        }

        ~AudioClickMixer() {
            stop_stream();
            if (pipeline != null) {
                pipeline.set_state(Gst.State.NULL);
                pipeline = null;
                appsrc = null;
            }
        }

        /**
         * Returns true if GStreamer audio output is initialized and ready.
         */
        public bool is_audio_available() {
            return audio_available;
        }

        /**
         * Returns whether the continuous audio stream is currently running.
         */
        public bool is_streaming() {
            state_mutex.lock();
            bool active = streaming;
            state_mutex.unlock();
            return active;
        }

        /**
         * Build the continuous appsrc -> audioconvert -> audioresample -> sink pipeline.
         */
        private void initialize_pipeline() {
            if (!Gst.is_initialized()) {
                unowned string[]? empty_args = null;
                Gst.init(ref empty_args);
            }

            string? sink_override = Environment.get_variable("TEMPO_AUDIO_SINK");
            string sink_name = (sink_override != null && sink_override.strip().length > 0)
                ? sink_override.strip()
                : "autoaudiosink";

            var pipe = new Gst.Pipeline("tempo-click-mixer");
            var src_elem = Gst.ElementFactory.make("appsrc", "click-src");
            var convert = Gst.ElementFactory.make("audioconvert", "click-convert");
            var resample = Gst.ElementFactory.make("audioresample", "click-resample");
            var sink = Gst.ElementFactory.make(sink_name, "click-sink");

            if (sink == null && sink_name != "autoaudiosink") {
                sink = Gst.ElementFactory.make("autoaudiosink", "click-sink");
            }
            if (sink == null) {
                sink = Gst.ElementFactory.make("fakesink", "click-sink");
            }

            if (src_elem == null || convert == null || resample == null || sink == null) {
                warning("Failed to create GStreamer elements for AudioClickMixer");
                audio_available = false;
                return;
            }

            var app_src = src_elem as Gst.App.Src;
            if (app_src == null) {
                warning("appsrc element is not a Gst.App.Src");
                audio_available = false;
                return;
            }

            var caps = Gst.Caps.from_string(
                "audio/x-raw,format=F32LE,layout=interleaved,rate=%d,channels=1".printf(SAMPLE_RATE)
            );
            app_src.set_caps(caps);
            app_src.set_stream_type(Gst.App.StreamType.STREAM);
            app_src.set("format", Gst.Format.TIME);
            app_src.set("is-live", true);
            app_src.set("block", false);
            app_src.set("min-latency", (int64)0);
            app_src.set_max_bytes((uint64)(BLOCK_FRAMES * sizeof(float) * 4));

            if (sink_name == "fakesink") {
                sink.set("sync", true);
            }

            pipe.add_many(app_src, convert, resample, sink);
            if (!app_src.link_many(convert, resample, sink)) {
                warning("Failed to link AudioClickMixer GStreamer pipeline");
                audio_available = false;
                return;
            }

            app_src.need_data.connect(on_need_data);

            // Probe READY state to verify sink creation
            var ret = pipe.set_state(Gst.State.READY);
            if (ret == Gst.StateChangeReturn.FAILURE) {
                warning("AudioClickMixer failed to enter READY state");
                pipe.set_state(Gst.State.NULL);
                audio_available = false;
                return;
            }

            this.pipeline = pipe;
            this.appsrc = app_src;
            this.audio_available = true;
        }

        /**
         * Start continuous sample-accurate audio streaming.
         *
         * @return true if the audio stream started, false if unavailable
         */
        public bool start_stream(owned AudioBlockCallback callback) {
            state_mutex.lock();
            this.block_callback = (owned) callback;
            this.active_voices.length = 0;
            this.current_frame = 0;
            state_mutex.unlock();

            if (!audio_available || pipeline == null || appsrc == null) {
                return false;
            }

            state_mutex.lock();
            streaming = true;
            state_mutex.unlock();

            var ret = pipeline.set_state(Gst.State.PLAYING);
            if (ret == Gst.StateChangeReturn.FAILURE) {
                warning("AudioClickMixer failed to transition to PLAYING");
                state_mutex.lock();
                streaming = false;
                this.block_callback = null;
                state_mutex.unlock();
                audio_available = false;
                return false;
            }

            return true;
        }

        /**
         * Stop audio streaming and clear any active voices.
         */
        public void stop_stream() {
            state_mutex.lock();
            bool was_streaming = streaming;
            streaming = false;
            block_callback = null;
            active_voices.length = 0;
            current_frame = 0;
            state_mutex.unlock();

            if (was_streaming && pipeline != null) {
                pipeline.set_state(Gst.State.READY);
            }
        }

        /**
         * Trigger a click sample at an exact frame offset within the current block.
         * Must be called from within the AudioBlockCallback or with mixer lock held.
         *
         * @param frame_offset Frame offset in [0, BLOCK_FRAMES)
         * @param sample Pre-decoded AudioSample
         * @param gain Linear volume multiplier (0.0 - 1.5)
         */
        public void trigger_at_offset(int frame_offset, AudioSample sample, float gain) {
            if (sample.data.length == 0 || gain <= 0.0001f) {
                return;
            }
            int clamped_offset = int.max(0, frame_offset);
            float clamped_gain = gain.clamp(0.0f, 1.5f);

            // Drop oldest voice if we hit polyphony ceiling
            if (active_voices.length >= MAX_ACTIVE_VOICES) {
                active_voices.remove_index(0);
            }
            active_voices.add(new ActiveVoice(sample, clamped_offset, clamped_gain));
        }

        /**
         * Render a single audio block into `output` using the registered callback
         * (or directly using `custom_callback` when invoked from unit tests).
         */
        public void render_block_to_array(int64 block_start_frame, float[] output, AudioBlockCallback? custom_callback = null) {
            int n_frames = output.length;
            for (int i = 0; i < n_frames; i++) {
                output[i] = 0.0f;
            }

            state_mutex.lock();
            unowned AudioBlockCallback? cb = custom_callback ?? block_callback;
            if (cb != null) {
                cb(block_start_frame, n_frames);
            }

            // Mix all active voices into output buffer
            for (int v = (int)active_voices.length - 1; v >= 0; v--) {
                var voice = active_voices[v];
                unowned float[] src = voice.sample.data;
                int src_len = src.length;
                int start = voice.start_offset;
                voice.start_offset = 0;

                if (start >= n_frames) {
                    voice.start_offset = start - n_frames;
                    continue;
                }

                int src_pos = voice.sample_pos;
                float gain = voice.gain;
                int i = start;
                while (i < n_frames && src_pos < src_len) {
                    output[i] += src[src_pos] * gain;
                    i++;
                    src_pos++;
                }

                voice.sample_pos = src_pos;
                if (src_pos >= src_len) {
                    active_voices.remove_index_fast(v);
                }
            }
            state_mutex.unlock();

            // Soft clamp to prevent harsh digital clipping on overlapping clicks
            for (int i = 0; i < n_frames; i++) {
                float s = output[i];
                if (s > 1.0f) {
                    output[i] = 1.0f;
                } else if (s < -1.0f) {
                    output[i] = -1.0f;
                }
            }
        }

        /**
         * GStreamer appsrc need-data callback (runs on GStreamer streaming thread).
         */
        private void on_need_data(uint length) {
            state_mutex.lock();
            if (!streaming || appsrc == null) {
                state_mutex.unlock();
                return;
            }
            int64 block_start = current_frame;
            current_frame += BLOCK_FRAMES;
            state_mutex.unlock();

            float[] pcm = new float[BLOCK_FRAMES];
            render_block_to_array(block_start, pcm);

            size_t byte_size = (size_t)(BLOCK_FRAMES * sizeof(float));
            var buffer = new Gst.Buffer.allocate(null, byte_size, null);
            Gst.MapInfo map;
            if (buffer.map(out map, Gst.MapFlags.WRITE)) {
                GLib.Memory.copy(map.data, (void*)pcm, byte_size);
                buffer.unmap(map);
            }

            buffer.pts = Gst.Util.uint64_scale((uint64)block_start, Gst.SECOND, (uint64)SAMPLE_RATE);
            buffer.duration = Gst.Util.uint64_scale((uint64)BLOCK_FRAMES, Gst.SECOND, (uint64)SAMPLE_RATE);

            appsrc.push_buffer((owned)buffer);
        }

        /**
         * Resolve and pre-decode a built-in sound sample.
         * Searches Config.DATADIR/tempo/sounds, then GResource, then source data/sounds,
         * and falls back to a synthesized click so audio never fails on missing assets.
         */
        public AudioSample get_builtin_sample(string sound_type, bool is_high) {
            string safe_type = sound_type.strip();
            string filename;
            string beat_suffix = is_high ? "high" : "low";

            switch (safe_type) {
                case "woodblock":
                case "metal":
                case "digital":
                    filename = "%s-%s.wav".printf(safe_type, beat_suffix);
                    break;
                case "":
                case "default":
                default:
                    filename = is_high ? "high.wav" : "low.wav";
                    break;
            }

            string cache_key = "builtin:" + filename;
            cache_mutex.lock();
            var cached = sample_cache.lookup(cache_key);
            cache_mutex.unlock();
            if (cached != null) {
                return cached;
            }

            AudioSample? loaded = null;

            // 1. Installed pkgdatadir (works for Flatpak /app/share and native /usr/share)
            string installed_path = Path.build_filename(Config.DATADIR, "tempo", "sounds", filename);
            if (FileUtils.test(installed_path, FileTest.IS_REGULAR)) {
                loaded = decode_wav_file(installed_path);
            }

            // 2. Compiled GResource bundle
            if (loaded == null) {
                try {
                    string res_path = Config.RESOURCE_PATH + "/sounds/" + filename;
                    var bytes = GLib.resources_lookup_data(res_path, GLib.ResourceLookupFlags.NONE);
                    loaded = decode_wav_bytes(bytes.get_data());
                } catch (Error e) {
                    // Try next fallback
                }
            }

            // 3. Relative data/sounds directory (uninstalled unit tests)
            if (loaded == null) {
                string local_path = Path.build_filename("data", "sounds", filename);
                if (FileUtils.test(local_path, FileTest.IS_REGULAR)) {
                    loaded = decode_wav_file(local_path);
                }
            }

            // 4. Fallback to default sound if named variant missing
            if (loaded == null && safe_type != "" && safe_type != "default") {
                return get_builtin_sample("default", is_high);
            }

            // 5. Last-resort synthesized click
            if (loaded == null) {
                loaded = synthesize_click(is_high ? 1000.0 : 700.0);
            }

            cache_mutex.lock();
            sample_cache.insert(cache_key, loaded);
            cache_mutex.unlock();

            return loaded;
        }

        /**
         * Load and cache a user-provided custom audio file (WAV, MP3, OGG, FLAC).
         *
         * @return Pre-decoded AudioSample or null if invalid/unreadable
         */
        public AudioSample? load_custom_sample(string path) {
            if (!validate_audio_path(path)) {
                return null;
            }

            int64 mtime = 0;
            try {
                var file = GLib.File.new_for_path(path);
                var info = file.query_info(FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
                mtime = (int64)info.get_attribute_uint64(FileAttribute.TIME_MODIFIED);
            } catch (Error e) {
                return null;
            }

            string cache_key = "custom:%s:%lld".printf(path, mtime);
            cache_mutex.lock();
            var cached = sample_cache.lookup(cache_key);
            cache_mutex.unlock();
            if (cached != null) {
                return cached;
            }

            // Fast-path plain PCM WAV files
            AudioSample? loaded = decode_wav_file(path);
            if (loaded == null) {
                // Decode MP3/OGG/FLAC/exotic WAV using GStreamer
                loaded = decode_with_gstreamer(path);
            }

            if (loaded != null) {
                cache_mutex.lock();
                sample_cache.insert(cache_key, loaded);
                cache_mutex.unlock();
            }

            return loaded;
        }

        /**
         * Validate a custom audio file path (regular file, <= 10 MB).
         */
        public bool validate_audio_path(string path) {
            if (path.strip().length == 0 || path.length > 4096) {
                return false;
            }
            try {
                var file = GLib.File.new_for_path(path);
                if (!file.query_exists()) {
                    return false;
                }
                if (file.query_file_type(FileQueryInfoFlags.NONE) != FileType.REGULAR) {
                    return false;
                }
                var info = file.query_info("standard::size", FileQueryInfoFlags.NONE);
                const int64 MAX_FILE_SIZE = 10 * 1024 * 1024;
                if (info.get_size() <= 0 || info.get_size() > MAX_FILE_SIZE) {
                    return false;
                }
                return true;
            } catch (Error e) {
                return false;
            }
        }

        /**
         * Read and parse a standard PCM/float WAV file into mono 44100 Hz float samples.
         */
        private AudioSample? decode_wav_file(string path) {
            try {
                uint8[] raw;
                if (!FileUtils.get_data(path, out raw)) {
                    return null;
                }
                return decode_wav_bytes(raw);
            } catch (Error e) {
                return null;
            }
        }

        /**
         * Parse WAV bytes (supports 8/16/24/32-bit PCM & 32-bit IEEE float, mono/stereo).
         */
        public static AudioSample? decode_wav_bytes(uint8[] raw) {
            if (raw.length < 44) {
                return null;
            }

            // Check RIFF....WAVE header
            if (raw[0] != 'R' || raw[1] != 'I' || raw[2] != 'F' || raw[3] != 'F' ||
                raw[8] != 'W' || raw[9] != 'A' || raw[10] != 'V' || raw[11] != 'E') {
                return null;
            }

            int pos = 12;
            uint16 audio_format = 0;
            uint16 num_channels = 0;
            uint32 sample_rate = 0;
            uint16 bits_per_sample = 0;
            bool found_fmt = false;

            int data_offset = -1;
            int data_size = 0;

            while (pos + 8 <= raw.length) {
                string chunk_id = "%c%c%c%c".printf(raw[pos], raw[pos + 1], raw[pos + 2], raw[pos + 3]);
                uint32 chunk_size = read_u32_le(raw, pos + 4);
                int chunk_data = pos + 8;

                if (chunk_id == "fmt " && chunk_size >= 16 && chunk_data + 16 <= raw.length) {
                    audio_format = read_u16_le(raw, chunk_data);
                    num_channels = read_u16_le(raw, chunk_data + 2);
                    sample_rate = read_u32_le(raw, chunk_data + 4);
                    bits_per_sample = read_u16_le(raw, chunk_data + 14);
                    found_fmt = true;
                } else if (chunk_id == "data") {
                    data_offset = chunk_data;
                    data_size = (int)uint32.min(chunk_size, (uint32)(raw.length - chunk_data));
                    break;
                }

                // Chunks are word-aligned (pad byte if odd size)
                int advance = 8 + (int)chunk_size + ((chunk_size & 1) != 0 ? 1 : 0);
                if (advance <= 0 || pos + advance > raw.length) {
                    break;
                }
                pos += advance;
            }

            if (!found_fmt || data_offset < 0 || data_size <= 0 || num_channels == 0 || sample_rate == 0) {
                return null;
            }

            // Only handle PCM (1) or IEEE float (3) directly
            if (audio_format != 1 && audio_format != 3) {
                return null;
            }

            int bytes_per_sample = bits_per_sample / 8;
            if (bytes_per_sample <= 0) {
                return null;
            }

            int frame_bytes = bytes_per_sample * num_channels;
            int total_frames = data_size / frame_bytes;
            if (total_frames <= 0) {
                return null;
            }

            int max_src_frames = (int)(((int64)MAX_CLICK_FRAMES * sample_rate) / SAMPLE_RATE);
            int src_frames = int.min(total_frames, int.max(1, max_src_frames));

            float[] mono = new float[src_frames];
            for (int f = 0; f < src_frames; f++) {
                float sum = 0.0f;
                int frame_pos = data_offset + f * frame_bytes;
                for (int ch = 0; ch < num_channels; ch++) {
                    int s_pos = frame_pos + ch * bytes_per_sample;
                    float val = 0.0f;
                    if (audio_format == 1 && bits_per_sample == 16) {
                        int16 s16 = (int16)read_u16_le(raw, s_pos);
                        val = (float)s16 / 32768.0f;
                    } else if (audio_format == 1 && bits_per_sample == 8) {
                        val = ((float)raw[s_pos] - 128.0f) / 128.0f;
                    } else if (audio_format == 1 && bits_per_sample == 24) {
                        int32 s24 = (int32)raw[s_pos] | ((int32)raw[s_pos + 1] << 8) | ((int32)raw[s_pos + 2] << 16);
                        if ((s24 & 0x800000) != 0) {
                            s24 |= ~0xFFFFFF;
                        }
                        val = (float)s24 / 8388608.0f;
                    } else if (audio_format == 1 && bits_per_sample == 32) {
                        int32 s32 = (int32)read_u32_le(raw, s_pos);
                        val = (float)((double)s32 / 2147483648.0);
                    } else if (audio_format == 3 && bits_per_sample == 32) {
                        uint32 bits = read_u32_le(raw, s_pos);
                        float fval = 0.0f;
                        GLib.Memory.copy(&fval, &bits, sizeof(float));
                        val = fval;
                    } else {
                        return null;
                    }
                    sum += val;
                }
                mono[f] = sum / (float)num_channels;
            }

            if (sample_rate == SAMPLE_RATE) {
                return new AudioSample((owned)mono);
            }

            // Linear resample to SAMPLE_RATE
            int out_frames = (int)(((int64)src_frames * SAMPLE_RATE) / sample_rate);
            out_frames = int.min(out_frames, MAX_CLICK_FRAMES);
            if (out_frames <= 0) {
                return null;
            }

            float[] resampled = new float[out_frames];
            double ratio = (double)sample_rate / (double)SAMPLE_RATE;
            for (int i = 0; i < out_frames; i++) {
                double src_idx = i * ratio;
                int idx0 = (int)src_idx;
                int idx1 = int.min(idx0 + 1, src_frames - 1);
                double frac = src_idx - idx0;
                resampled[i] = (float)(mono[idx0] * (1.0 - frac) + mono[idx1] * frac);
            }

            return new AudioSample((owned)resampled);
        }

        /**
         * Decode non-WAV audio formats (MP3, OGG, FLAC) into mono 44100 Hz float PCM
         * using a short synchronous GStreamer appsink pipeline.
         */
        private AudioSample? decode_with_gstreamer(string path) {
            if (!Gst.is_initialized()) {
                return null;
            }

            var pipe = new Gst.Pipeline("tempo-sample-decoder");
            var src = Gst.ElementFactory.make("filesrc", "dec-src");
            var dec = Gst.ElementFactory.make("decodebin", "dec-decode");
            var conv = Gst.ElementFactory.make("audioconvert", "dec-conv");
            var resamp = Gst.ElementFactory.make("audioresample", "dec-resamp");
            var sink_elem = Gst.ElementFactory.make("appsink", "dec-sink");

            if (src == null || dec == null || conv == null || resamp == null || sink_elem == null) {
                return null;
            }

            var sink = sink_elem as Gst.App.Sink;
            if (sink == null) {
                return null;
            }

            src.set("location", path);
            sink.set("sync", false);
            var caps = Gst.Caps.from_string(
                "audio/x-raw,format=F32LE,layout=interleaved,rate=%d,channels=1".printf(SAMPLE_RATE)
            );
            sink.set_caps(caps);

            pipe.add_many(src, dec, conv, resamp, sink);
            if (!src.link(dec) || !conv.link_many(resamp, sink)) {
                return null;
            }

            dec.pad_added.connect((pad) => {
                var sink_pad = conv.get_static_pad("sink");
                if (sink_pad != null && !sink_pad.is_linked()) {
                    pad.link(sink_pad);
                }
            });

            var state_ret = pipe.set_state(Gst.State.PLAYING);
            if (state_ret == Gst.StateChangeReturn.FAILURE) {
                pipe.set_state(Gst.State.NULL);
                return null;
            }

            var collected = new Array<float>();
            while (collected.length < MAX_CLICK_FRAMES) {
                var sample = sink.try_pull_sample(2 * Gst.SECOND);
                if (sample == null) {
                    break;
                }
                var buf = sample.get_buffer();
                if (buf == null) {
                    continue;
                }
                Gst.MapInfo map;
                if (buf.map(out map, Gst.MapFlags.READ)) {
                    int n_floats = (int)(map.size / sizeof(float));
                    int remaining = MAX_CLICK_FRAMES - (int)collected.length;
                    int to_copy = int.min(n_floats, remaining);
                    unowned float[] chunk = (float[])map.data;
                    for (int i = 0; i < to_copy; i++) {
                        collected.append_val(chunk[i]);
                    }
                    buf.unmap(map);
                }
            }

            pipe.set_state(Gst.State.NULL);

            if (collected.length == 0) {
                return null;
            }

            float[] result = new float[collected.length];
            for (uint i = 0; i < collected.length; i++) {
                result[i] = collected.index(i);
            }
            return new AudioSample((owned)result);
        }

        /**
         * Synthesize a crisp percussive click as an emergency fallback.
         */
        public static AudioSample synthesize_click(double freq_hz) {
            int n_frames = 1323; // 30 ms at 44100 Hz
            float[] data = new float[n_frames];
            for (int i = 0; i < n_frames; i++) {
                double t = (double)i / (double)SAMPLE_RATE;
                double env = Math.exp(-t * 140.0);
                data[i] = (float)(Math.sin(2.0 * Math.PI * freq_hz * t) * env * 0.85);
            }
            return new AudioSample((owned)data);
        }

        private static uint16 read_u16_le(uint8[] buf, int offset) {
            return (uint16)buf[offset] | ((uint16)buf[offset + 1] << 8);
        }

        private static uint32 read_u32_le(uint8[] buf, int offset) {
            return (uint32)buf[offset]
                | ((uint32)buf[offset + 1] << 8)
                | ((uint32)buf[offset + 2] << 16)
                | ((uint32)buf[offset + 3] << 24);
        }
    }
}
