/**
 * Precision timing engine for the metronome application.
 *
 * Uses a sample-accurate audio-clock mixer (44100 Hz) to eliminate main-loop
 * jitter and high-BPM click cut-offs, with automatic fallback to monotonic
 * GLib.Timeout scheduling in visual-only mode.
 */

using GLib;
using Gst;

/**
 * Error domain for metronome-related errors.
 */
public errordomain MetronomeError {
    INVALID_BPM,
    INVALID_TIME_SIGNATURE
}

/**
 * Subdivision modes for metronome timing.
 */
public enum SubdivisionMode {
    NONE = 0,      // No subdivisions
    EIGHTH = 2,    // 2 per beat (eighth notes, supports swing)
    SIXTEENTH = 4, // 4 per beat (sixteenth notes)
    TRIPLET = 3    // 3 per beat (triplet feel)
}

/**
 * Per-beat accent level within a measure.
 */
public enum BeatAccent {
    REGULAR = 0,
    STRONG = 1,
    MUTED = 2;

    public BeatAccent next() {
        switch (this) {
            case STRONG:
                return REGULAR;
            case REGULAR:
                return MUTED;
            case MUTED:
            default:
                return STRONG;
        }
    }

    public string to_code() {
        switch (this) {
            case STRONG:
                return "S";
            case MUTED:
                return "M";
            case REGULAR:
            default:
                return "R";
        }
    }

    public static BeatAccent from_code(string code) {
        switch (code.strip().up()) {
            case "S":
                return STRONG;
            case "M":
                return MUTED;
            case "R":
            default:
                return REGULAR;
        }
    }
}

/**
 * High-precision metronome timing engine.
 *
 * Schedules beats, subdivisions (with optional swing), per-beat accents,
 * mute patterns, and count-in bars directly on the audio sample clock.
 */
public class MetronomeEngine : GLib.Object {
    public const int MIN_BPM = 20;
    public const int MAX_BPM = 300;
    public const double MIN_SWING = 0.50;
    public const double MAX_SWING = 0.75;

    // Core metronome properties
    public int bpm { get; set; default = 120; }
    public int beats_per_bar { get; set; default = 4; }
    public int beat_value { get; set; default = 4; }
    public bool is_running { get; private set; default = false; }
    public int current_beat { get; set; default = 0; }

    // Subdivision & swing properties
    public SubdivisionMode subdivision_mode { get; set; default = SubdivisionMode.NONE; }
    public double subdivision_volume { get; set; default = 0.5; }
    public double swing_ratio { get; set; default = 0.50; }

    // Count-in properties
    public int count_in_bars { get; set; default = 0; }
    public bool is_counting_in { get; private set; default = false; }

    // Mute pattern properties
    public bool mute_enabled { get; set; default = false; }
    public Tempo.MutePattern? mute_pattern { get; set; default = null; }

    // Signals
    public signal void beat_occurred(int beat_number, bool is_downbeat, bool is_muted);
    public signal void subdivision_occurred(int beat_number, int subdivision_index, int subdivisions_per_beat);
    public signal void count_in_beat(int beat_in_bar, int bars_remaining);
    public signal void beat_accents_changed();
    public signal void audio_system_failed(string error_message);

    // Sample-accurate mixer
    private Tempo.AudioClickMixer mixer;
    private bool audio_initialized = false;

    // Pre-resolved sound & volume snapshot (protected by engine_mutex for audio thread safety)
    private Mutex engine_mutex = Mutex();
    private Tempo.AudioSample high_sample;
    private Tempo.AudioSample low_sample;
    private Tempo.AudioSample sub_sample;
    private float click_volume_f = 0.8f;
    private float accent_volume_f = 1.0f;
    private float sub_volume_f = 0.5f;

    // Per-beat accents (0-indexed: index 0 = beat 1)
    private BeatAccent[] beat_accents;

    // Audio-clock scheduling state (protected by engine_mutex)
    private double next_event_frame = 0.0;
    private int subdivisions_per_beat = 1;
    private int current_subdivision_index = 0; // 0 = main beat, 1..N-1 = subdivisions
    private int remaining_count_in_beats = 0;
    private int count_in_beat_counter = 0;
    private uint64 session_generation = 0;

    // Fallback monotonic timer state (used only when audio is unavailable)
    private uint timeout_id = 0;
    private int64 next_fallback_time_us = 0;

    // Settings and optional practice timer integration
    private GLib.Settings? settings = null;
    private PracticeTimer? practice_timer = null;

    /**
     * Return classical musical tempo marking for a given BPM.
     */
    public static string get_tempo_marking(int bpm) {
        if (bpm < 25) {
            return _("Larghissimo");
        } else if (bpm < 40) {
            return _("Grave");
        } else if (bpm < 60) {
            return _("Largo");
        } else if (bpm < 66) {
            return _("Larghetto");
        } else if (bpm < 76) {
            return _("Adagio");
        } else if (bpm < 108) {
            return _("Andante");
        } else if (bpm < 120) {
            return _("Moderato");
        } else if (bpm < 132) {
            return _("Allegretto");
        } else if (bpm < 168) {
            return _("Allegro");
        } else if (bpm < 184) {
            return _("Vivace");
        } else if (bpm < 208) {
            return _("Presto");
        } else {
            return _("Prestissimo");
        }
    }

    /**
     * Creates a new MetronomeEngine.
     */
    public MetronomeEngine() {
        mixer = new Tempo.AudioClickMixer();
        audio_initialized = mixer.is_audio_available();

        // Initialize default samples immediately
        high_sample = mixer.get_builtin_sample("default", true);
        low_sample = mixer.get_builtin_sample("default", false);
        sub_sample = mixer.get_builtin_sample("default", false);

        // Default accents for 4/4: beat 1 = STRONG, rest = REGULAR
        beat_accents = create_default_accents(beats_per_bar);

        this.notify["beats-per-bar"].connect(() => {
            resize_beat_accents(beats_per_bar);
        });

        this.notify["subdivision-mode"].connect(() => {
            engine_mutex.lock();
            update_subdivisions_per_beat_locked();
            if (is_running) {
                current_subdivision_index = 0;
            }
            engine_mutex.unlock();
        });

        this.notify["subdivision-volume"].connect(() => {
            engine_mutex.lock();
            sub_volume_f = (float)subdivision_volume.clamp(0.0, 1.0);
            engine_mutex.unlock();
        });

        this.notify["swing-ratio"].connect(() => {
            double clamped = swing_ratio.clamp(MIN_SWING, MAX_SWING);
            if (Math.fabs(clamped - swing_ratio) > 0.0001) {
                swing_ratio = clamped;
            }
        });

        this.notify["count-in-bars"].connect(() => {
            int clamped = count_in_bars.clamp(0, 2);
            if (clamped != count_in_bars) {
                count_in_bars = clamped;
            }
        });

        engine_mutex.lock();
        update_subdivisions_per_beat_locked();
        engine_mutex.unlock();

        initialize_settings_and_audio();
    }

    /**
     * Access the underlying AudioClickMixer (useful for tests & shared audio inspection).
     */
    public Tempo.AudioClickMixer get_mixer() {
        return mixer;
    }

    /**
     * Initialize GSettings bindings if the schema is installed, and load sound samples.
     */
    private void initialize_settings_and_audio() {
        var schema_source = SettingsSchemaSource.get_default();
        if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
            settings = new GLib.Settings(Config.APP_ID);
            bind_settings();
            refresh_audio_config();
        } else {
            // Headless unit test without compiled schema
            click_volume_f = 0.8f;
            accent_volume_f = 1.0f;
            sub_volume_f = (float)subdivision_volume.clamp(0.0, 1.0);
        }

        if (!audio_initialized) {
            audio_system_failed("Failed to initialize GStreamer audio output.");
        }
    }

    /**
     * Bind relevant GSettings keys to MetronomeEngine.
     */
    private void bind_settings() {
        if (settings == null) {
            return;
        }

        // Subdivision mode
        int mode_value = settings.get_int("subdivision-mode");
        subdivision_mode = int_to_subdivision_mode(mode_value);

        // Subdivision volume
        subdivision_volume = settings.get_double("subdivision-volume").clamp(0.0, 1.0);

        // Optional newer keys (guarded with schema check for safety)
        var schema = settings.settings_schema;
        if (schema != null && schema.has_key("swing-ratio")) {
            swing_ratio = settings.get_double("swing-ratio").clamp(MIN_SWING, MAX_SWING);
        }
        if (schema != null && schema.has_key("count-in-bars")) {
            count_in_bars = settings.get_int("count-in-bars").clamp(0, 2);
        }
        if (schema != null && schema.has_key("beat-accents")) {
            string saved_accents = settings.get_string("beat-accents");
            if (saved_accents.strip().length > 0) {
                load_beat_accents_string(saved_accents, false);
            }
        }

        settings.changed.connect((key) => {
            switch (key) {
                case "subdivision-mode":
                    subdivision_mode = int_to_subdivision_mode(settings.get_int("subdivision-mode"));
                    break;
                case "subdivision-volume":
                    subdivision_volume = settings.get_double("subdivision-volume").clamp(0.0, 1.0);
                    break;
                case "swing-ratio":
                    swing_ratio = settings.get_double("swing-ratio").clamp(MIN_SWING, MAX_SWING);
                    break;
                case "count-in-bars":
                    count_in_bars = settings.get_int("count-in-bars").clamp(0, 2);
                    break;
                case "beat-accents":
                    string str = settings.get_string("beat-accents");
                    if (str != get_beat_accents_string()) {
                        load_beat_accents_string(str, false);
                    }
                    break;
                case "click-volume":
                case "accent-volume":
                case "high-sound-type":
                case "low-sound-type":
                case "subdivision-sound-type":
                case "use-custom-sounds":
                case "high-sound-path":
                case "low-sound-path":
                    refresh_audio_config();
                    break;
            }
        });

        this.notify["subdivision-mode"].connect(() => {
            if (settings != null && settings.get_int("subdivision-mode") != (int)subdivision_mode) {
                settings.set_int("subdivision-mode", (int)subdivision_mode);
            }
        });

        this.notify["subdivision-volume"].connect(() => {
            if (settings != null && Math.fabs(settings.get_double("subdivision-volume") - subdivision_volume) > 0.005) {
                settings.set_double("subdivision-volume", subdivision_volume);
            }
        });
    }

    private static SubdivisionMode int_to_subdivision_mode(int mode_value) {
        switch (mode_value) {
            case 2:
                return SubdivisionMode.EIGHTH;
            case 3:
                return SubdivisionMode.TRIPLET;
            case 4:
                return SubdivisionMode.SIXTEENTH;
            default:
                return SubdivisionMode.NONE;
        }
    }

    /**
     * Refresh pre-decoded samples and volume levels from GSettings.
     * Safe to call on the main thread while playing.
     */
    public void refresh_audio_config() {
        if (settings == null) {
            return;
        }

        float new_click_vol = (float)settings.get_double("click-volume").clamp(0.0, 1.0);
        float new_accent_vol = (float)settings.get_double("accent-volume").clamp(0.0, 1.0);
        float new_sub_vol = (float)settings.get_double("subdivision-volume").clamp(0.0, 1.0);

        bool use_custom = settings.get_boolean("use-custom-sounds");
        Tempo.AudioSample? new_high = null;
        Tempo.AudioSample? new_low = null;

        if (use_custom) {
            string custom_high = settings.get_string("high-sound-path");
            if (custom_high != null && custom_high != "") {
                new_high = mixer.load_custom_sample(custom_high);
                if (new_high == null) {
                    warning("Invalid custom high sound path, falling back to built-in: %s", custom_high);
                    settings.set_string("high-sound-path", "");
                }
            }

            string custom_low = settings.get_string("low-sound-path");
            if (custom_low != null && custom_low != "") {
                new_low = mixer.load_custom_sample(custom_low);
                if (new_low == null) {
                    warning("Invalid custom low sound path, falling back to built-in: %s", custom_low);
                    settings.set_string("low-sound-path", "");
                }
            }
        }

        if (new_high == null) {
            new_high = mixer.get_builtin_sample(settings.get_string("high-sound-type"), true);
        }
        if (new_low == null) {
            new_low = mixer.get_builtin_sample(settings.get_string("low-sound-type"), false);
        }

        string sub_type = "default";
        var schema = settings.settings_schema;
        if (schema != null && schema.has_key("subdivision-sound-type")) {
            sub_type = settings.get_string("subdivision-sound-type");
        }
        var new_sub = mixer.get_builtin_sample(sub_type, false);

        engine_mutex.lock();
        click_volume_f = new_click_vol;
        accent_volume_f = new_accent_vol;
        sub_volume_f = new_sub_vol;
        high_sample = new_high;
        low_sample = new_low;
        sub_sample = new_sub;
        engine_mutex.unlock();
    }

    // ========== Per-Beat Accent API ==========

    private static BeatAccent[] create_default_accents(int count) {
        int n = count.clamp(1, 16);
        var arr = new BeatAccent[n];
        for (int i = 0; i < n; i++) {
            arr[i] = (i == 0) ? BeatAccent.STRONG : BeatAccent.REGULAR;
        }
        return arr;
    }

    private void resize_beat_accents(int new_count) {
        int n = new_count.clamp(1, 16);
        engine_mutex.lock();
        if (beat_accents.length == n) {
            engine_mutex.unlock();
            return;
        }
        var updated = new BeatAccent[n];
        for (int i = 0; i < n; i++) {
            if (i < beat_accents.length) {
                updated[i] = beat_accents[i];
            } else {
                updated[i] = (i == 0) ? BeatAccent.STRONG : BeatAccent.REGULAR;
            }
        }
        beat_accents = (owned)updated;
        engine_mutex.unlock();

        persist_beat_accents();
        beat_accents_changed();
    }

    /**
     * Get the configured accent for a 1-based beat in the bar.
     */
    public BeatAccent get_beat_accent(int beat_in_bar) {
        engine_mutex.lock();
        BeatAccent result;
        if (beat_in_bar >= 1 && beat_in_bar <= beat_accents.length) {
            result = beat_accents[beat_in_bar - 1];
        } else {
            result = (beat_in_bar == 1) ? BeatAccent.STRONG : BeatAccent.REGULAR;
        }
        engine_mutex.unlock();
        return result;
    }

    /**
     * Set the accent level for a 1-based beat in the bar.
     */
    public void set_beat_accent(int beat_in_bar, BeatAccent accent) {
        if (beat_in_bar < 1 || beat_in_bar > beats_per_bar) {
            return;
        }
        engine_mutex.lock();
        if (beat_accents.length != beats_per_bar) {
            beat_accents = create_default_accents(beats_per_bar);
        }
        beat_accents[beat_in_bar - 1] = accent;
        engine_mutex.unlock();

        persist_beat_accents();
        beat_accents_changed();
    }

    /**
     * Cycle a beat's accent: STRONG -> REGULAR -> MUTED -> STRONG.
     */
    public BeatAccent cycle_beat_accent(int beat_in_bar) {
        var next = get_beat_accent(beat_in_bar).next();
        set_beat_accent(beat_in_bar, next);
        return next;
    }

    /**
     * Reset all beat accents to default (beat 1 = STRONG, others = REGULAR).
     */
    public void reset_beat_accents() {
        engine_mutex.lock();
        beat_accents = create_default_accents(beats_per_bar);
        engine_mutex.unlock();

        persist_beat_accents();
        beat_accents_changed();
    }

    /**
     * Serialize per-beat accents as a comma-separated string (e.g., "S,R,R,R").
     */
    public string get_beat_accents_string() {
        engine_mutex.lock();
        var parts = new string[beat_accents.length];
        for (int i = 0; i < beat_accents.length; i++) {
            parts[i] = beat_accents[i].to_code();
        }
        engine_mutex.unlock();
        return string.joinv(",", parts);
    }

    /**
     * Parse and apply a serialized beat accents string (e.g., "S,R,M,R").
     */
    public void load_beat_accents_string(string serialized, bool persist = true) {
        string[] parts = serialized.split(",");
        int n = beats_per_bar.clamp(1, 16);
        var arr = create_default_accents(n);
        for (int i = 0; i < n && i < parts.length; i++) {
            if (parts[i].strip().length > 0) {
                arr[i] = BeatAccent.from_code(parts[i]);
            }
        }
        engine_mutex.lock();
        beat_accents = (owned)arr;
        engine_mutex.unlock();

        if (persist) {
            persist_beat_accents();
        }
        beat_accents_changed();
    }

    private void persist_beat_accents() {
        if (settings != null && settings.settings_schema != null &&
            settings.settings_schema.has_key("beat-accents")) {
            string s = get_beat_accents_string();
            if (settings.get_string("beat-accents") != s) {
                settings.set_string("beat-accents", s);
            }
        }
    }

    /**
     * Set the practice timer instance for integration.
     */
    public void set_practice_timer(PracticeTimer? timer) {
        this.practice_timer = timer;

        if (this.practice_timer != null) {
            this.practice_timer.auto_stop_triggered.connect(() => {
                this.stop();
            });
        }
    }

    /**
     * Check if audio system is available.
     */
    public bool is_audio_available() {
        return audio_initialized;
    }

    /**
     * Start the metronome (with instant beat 1 or configured count-in).
     */
    public void start() {
        if (is_running) {
            return;
        }

        engine_mutex.lock();
        is_running = true;
        current_beat = 0;
        current_subdivision_index = 0;
        update_subdivisions_per_beat_locked();
        remaining_count_in_beats = count_in_bars.clamp(0, 2) * beats_per_bar;
        count_in_beat_counter = 0;
        is_counting_in = remaining_count_in_beats > 0;
        next_event_frame = 0.0; // Instant beat 1!
        session_generation++;
        engine_mutex.unlock();

        if (mute_pattern != null) {
            mute_pattern.reset();
        }

        // Start practice timer if enabled, synced, and not waiting on count-in
        if (!is_counting_in && practice_timer != null && practice_timer.enabled) {
            if (settings == null || settings.get_boolean("timer-pause-with-metronome")) {
                practice_timer.start();
            }
        }

        if (audio_initialized) {
            bool started = mixer.start_stream((block_start, block_frames) => {
                process_audio_block(block_start, block_frames);
            });
            if (started) {
                return;
            }
            // Fall back to visual-only timing loop if audio stream couldn't start
            audio_initialized = false;
        }

        next_fallback_time_us = GLib.get_monotonic_time();
        schedule_next_fallback_click();
    }

    /**
     * Stop the metronome.
     */
    public void stop() {
        if (!is_running) {
            return;
        }

        engine_mutex.lock();
        is_running = false;
        is_counting_in = false;
        remaining_count_in_beats = 0;
        count_in_beat_counter = 0;
        current_subdivision_index = 0;
        session_generation++;
        engine_mutex.unlock();

        mixer.stop_stream();

        if (timeout_id != 0) {
            Source.remove(timeout_id);
            timeout_id = 0;
        }

        if (practice_timer != null && practice_timer.enabled) {
            if (settings == null || settings.get_boolean("timer-pause-with-metronome")) {
                practice_timer.pause();
            }
        }
    }

    /**
     * Set the tempo in beats per minute (20-300).
     */
    public void set_tempo(int new_bpm) throws MetronomeError {
        if (new_bpm < MIN_BPM || new_bpm > MAX_BPM) {
            throw new MetronomeError.INVALID_BPM(
                _("BPM must be between %d and %d, got %d").printf(MIN_BPM, MAX_BPM, new_bpm)
            );
        }
        bpm = new_bpm;
    }

    /**
     * Set the time signature.
     */
    public void set_time_signature(int numerator, int denominator) throws MetronomeError {
        if (numerator < 1 || numerator > 16) {
            throw new MetronomeError.INVALID_TIME_SIGNATURE(
                _("Time signature numerator must be 1-16, got %d").printf(numerator)
            );
        }

        if (!(denominator == 2 || denominator == 4 || denominator == 8 || denominator == 16)) {
            throw new MetronomeError.INVALID_TIME_SIGNATURE(
                _("Time signature denominator must be 2, 4, 8, or 16, got %d").printf(denominator)
            );
        }

        beats_per_bar = numerator;
        beat_value = denominator;
    }

    /**
     * Reset the beat counter to 0.
     */
    public void reset_beat_counter() {
        engine_mutex.lock();
        current_beat = 0;
        current_subdivision_index = 0;
        engine_mutex.unlock();
    }

    /**
     * Get current beat information.
     */
    public HashTable<string, Variant> get_beat_info() {
        var info = new HashTable<string, Variant>(str_hash, str_equal);

        info["current_beat"] = new Variant.int32(current_beat);
        info["beats_per_bar"] = new Variant.int32(beats_per_bar);

        int beat_in_bar;
        if (current_beat == 0) {
            beat_in_bar = 1;
        } else {
            beat_in_bar = ((current_beat - 1) % beats_per_bar) + 1;
        }

        info["beat_in_bar"] = new Variant.int32(beat_in_bar);
        info["is_downbeat"] = new Variant.boolean(beat_in_bar == 1);
        info["is_running"] = new Variant.boolean(is_running);
        info["bpm"] = new Variant.int32(bpm);
        info["time_signature"] = new Variant.string("%d/%d".printf(beats_per_bar, beat_value));
        info["is_counting_in"] = new Variant.boolean(is_counting_in);

        return info;
    }

    /**
     * Calculate beat duration in seconds based on BPM and time signature denominator.
     */
    public double calculate_beat_duration() {
        double quarter_note_duration = 60.0 / (double)bpm;
        double multiplier = 4.0 / (double)beat_value;
        return quarter_note_duration * multiplier;
    }

    /**
     * Calculate the duration (in seconds) from subdivision_idx to the next tick,
     * applying swing_ratio when SubdivisionMode.EIGHTH is active.
     */
    public double calculate_step_duration_seconds(int subdivision_idx) {
        double beat_dur = calculate_beat_duration();
        if (subdivision_mode == SubdivisionMode.NONE) {
            return beat_dur;
        }
        if (subdivision_mode == SubdivisionMode.EIGHTH) {
            double ratio = swing_ratio.clamp(MIN_SWING, MAX_SWING);
            return (subdivision_idx == 0) ? (beat_dur * ratio) : (beat_dur * (1.0 - ratio));
        }
        if (subdivision_mode == SubdivisionMode.TRIPLET) {
            return beat_dur / 3.0;
        }
        return beat_dur / 4.0;
    }

    /**
     * Sample-accurate audio block processor.
     * Schedules all beats/subdivisions falling in [block_start_frame, block_start_frame + block_frames)
     * directly into the AudioClickMixer and dispatches UI signals on the main loop.
     */
    public void process_audio_block(int64 block_start_frame, int block_frames) {
        int64 block_end_frame = block_start_frame + block_frames;

        engine_mutex.lock();
        if (!is_running) {
            engine_mutex.unlock();
            return;
        }

        uint64 gen = session_generation;

        while (next_event_frame < (double)block_end_frame) {
            int offset = (int)Math.round(next_event_frame - (double)block_start_frame);
            if (offset < 0) {
                offset = 0;
            }
            if (offset >= block_frames) {
                break;
            }

            // Count-in mode: play main beats only, no subdivisions, no timer/trainer
            if (remaining_count_in_beats > 0) {
                int bpb = beats_per_bar;
                int beat_in_bar = (count_in_beat_counter % bpb) + 1;
                int bars_left = (remaining_count_in_beats + bpb - 1) / bpb;
                bool downbeat = (beat_in_bar == 1);

                var sample = downbeat ? high_sample : low_sample;
                float gain = downbeat ? accent_volume_f : click_volume_f;
                mixer.trigger_at_offset(offset, sample, gain);

                count_in_beat_counter++;
                remaining_count_in_beats--;
                bool finished_count_in = (remaining_count_in_beats == 0);
                if (finished_count_in) {
                    is_counting_in = false;
                }

                double step_frames = calculate_beat_duration() * (double)Tempo.AudioClickMixer.SAMPLE_RATE;
                next_event_frame += step_frames;

                int cb_beat = beat_in_bar;
                int cb_bars = bars_left;
                bool start_timer_after = finished_count_in;
                Idle.add(() => {
                    if (session_generation != gen || !is_running) {
                        return false;
                    }
                    count_in_beat(cb_beat, cb_bars);
                    if (start_timer_after && practice_timer != null && practice_timer.enabled) {
                        if (settings == null || settings.get_boolean("timer-pause-with-metronome")) {
                            practice_timer.start();
                        }
                    }
                    return false;
                });
                continue;
            }

            // Normal playback (main beat or subdivision)
            bool is_main_beat = (current_subdivision_index == 0);
            int sub_idx = current_subdivision_index;
            int sub_count = subdivisions_per_beat;

            if (is_main_beat) {
                current_beat++;
                int bpb = beats_per_bar;
                int beat_num = current_beat;
                int beat_in_bar = ((beat_num - 1) % bpb) + 1;

                // Determine accent from per-beat accent array
                BeatAccent accent = (beat_in_bar >= 1 && beat_in_bar <= beat_accents.length)
                    ? beat_accents[beat_in_bar - 1]
                    : ((beat_in_bar == 1) ? BeatAccent.STRONG : BeatAccent.REGULAR);

                bool pattern_muted = should_mute_beat_locked(beat_num, bpb);
                bool muted = (accent == BeatAccent.MUTED) || pattern_muted;
                bool accented = (accent == BeatAccent.STRONG);

                if (!muted) {
                    var sample = accented ? high_sample : low_sample;
                    float gain = accented ? accent_volume_f : click_volume_f;
                    mixer.trigger_at_offset(offset, sample, gain);
                }

                int cb_beat_num = beat_num;
                int cb_beat_in_bar = beat_in_bar;
                int cb_bpb = bpb;
                bool cb_accented = accented;
                bool cb_muted = muted;
                Idle.add(() => {
                    if (session_generation != gen || !is_running) {
                        return false;
                    }
                    if (practice_timer != null && practice_timer.enabled) {
                        practice_timer.on_beat_occurred(cb_beat_in_bar, cb_bpb);
                    }
                    beat_occurred(cb_beat_num, cb_accented, cb_muted);
                    return false;
                });
            } else {
                // Subdivision click
                int beat_num = current_beat;
                int bpb = beats_per_bar;
                int beat_in_bar = ((beat_num - 1) % bpb) + 1;
                BeatAccent accent = (beat_in_bar >= 1 && beat_in_bar <= beat_accents.length)
                    ? beat_accents[beat_in_bar - 1]
                    : BeatAccent.REGULAR;

                // Respect per-beat mute on subdivisions too
                if (accent != BeatAccent.MUTED) {
                    float gain = click_volume_f * sub_volume_f;
                    mixer.trigger_at_offset(offset, sub_sample, gain);
                }

                int cb_beat_num = beat_num;
                int cb_sub_idx = sub_idx;
                int cb_sub_count = sub_count;
                Idle.add(() => {
                    if (session_generation != gen || !is_running) {
                        return false;
                    }
                    subdivision_occurred(cb_beat_num, cb_sub_idx, cb_sub_count);
                    return false;
                });
            }

            double step_sec = calculate_step_duration_seconds(sub_idx);
            next_event_frame += step_sec * (double)Tempo.AudioClickMixer.SAMPLE_RATE;

            current_subdivision_index++;
            if (current_subdivision_index >= subdivisions_per_beat) {
                current_subdivision_index = 0;
            }
        }

        engine_mutex.unlock();
    }

    /**
     * Prepare deterministic audio-block simulation for unit tests without starting GStreamer.
     */
    public void begin_test_simulation() {
        engine_mutex.lock();
        is_running = true;
        current_beat = 0;
        current_subdivision_index = 0;
        update_subdivisions_per_beat_locked();
        remaining_count_in_beats = count_in_bars.clamp(0, 2) * beats_per_bar;
        count_in_beat_counter = 0;
        is_counting_in = remaining_count_in_beats > 0;
        next_event_frame = 0.0;
        session_generation++;
        engine_mutex.unlock();
    }

    /**
     * Visual-only fallback scheduler when no GStreamer audio output is available.
     */
    private void schedule_next_fallback_click() {
        if (!is_running) {
            return;
        }

        int64 now = GLib.get_monotonic_time();
        int64 wait_us = next_fallback_time_us - now;
        int64 beat_us = (int64)(calculate_beat_duration() * 1000000.0);

        if (wait_us < -beat_us) {
            next_fallback_time_us = now;
            wait_us = 0;
            current_subdivision_index = 0;
        }

        uint wait_ms = (wait_us <= 0) ? 1 : (uint)(wait_us / 1000);
        timeout_id = Timeout.add(wait_ms, on_fallback_timeout);
    }

    private bool on_fallback_timeout() {
        timeout_id = 0;
        if (!is_running) {
            return false;
        }

        if (remaining_count_in_beats > 0) {
            int bpb = beats_per_bar;
            int beat_in_bar = (count_in_beat_counter % bpb) + 1;
            int bars_left = (remaining_count_in_beats + bpb - 1) / bpb;
            count_in_beat_counter++;
            remaining_count_in_beats--;
            if (remaining_count_in_beats == 0) {
                is_counting_in = false;
                if (practice_timer != null && practice_timer.enabled) {
                    if (settings == null || settings.get_boolean("timer-pause-with-metronome")) {
                        practice_timer.start();
                    }
                }
            }
            count_in_beat(beat_in_bar, bars_left);
            next_fallback_time_us += (int64)(calculate_beat_duration() * 1000000.0);
            schedule_next_fallback_click();
            return false;
        }

        int sub_idx = current_subdivision_index;
        if (sub_idx == 0) {
            current_beat++;
            int bpb = beats_per_bar;
            int beat_in_bar = ((current_beat - 1) % bpb) + 1;
            var accent = get_beat_accent(beat_in_bar);
            bool muted = (accent == BeatAccent.MUTED) || should_mute_beat_locked(current_beat, bpb);
            bool accented = (accent == BeatAccent.STRONG);

            if (practice_timer != null && practice_timer.enabled) {
                practice_timer.on_beat_occurred(beat_in_bar, bpb);
            }
            beat_occurred(current_beat, accented, muted);
        } else {
            subdivision_occurred(current_beat, sub_idx, subdivisions_per_beat);
        }

        next_fallback_time_us += (int64)(calculate_step_duration_seconds(sub_idx) * 1000000.0);

        current_subdivision_index++;
        if (current_subdivision_index >= subdivisions_per_beat) {
            current_subdivision_index = 0;
        }

        schedule_next_fallback_click();
        return false;
    }

    private bool should_mute_beat_locked(int beat_num, int bpb) {
        if (!mute_enabled || mute_pattern == null) {
            return false;
        }
        return mute_pattern.should_mute_beat(beat_num, bpb);
    }

    private void update_subdivisions_per_beat_locked() {
        switch (subdivision_mode) {
            case SubdivisionMode.EIGHTH:
                subdivisions_per_beat = 2;
                break;
            case SubdivisionMode.TRIPLET:
                subdivisions_per_beat = 3;
                break;
            case SubdivisionMode.SIXTEENTH:
                subdivisions_per_beat = 4;
                break;
            case SubdivisionMode.NONE:
            default:
                subdivisions_per_beat = 1;
                break;
        }
    }
}
