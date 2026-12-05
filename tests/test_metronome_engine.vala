/**
 * Test suite for MetronomeEngine and AudioClickMixer.
 *
 * Verifies BPM range (20-300), tempo markings, time signatures,
 * interactive per-beat accents, swing timing, count-in bars,
 * WAV decoding, and sample-accurate audio mixing with zero high-BPM cutoffs.
 */

using GLib;
using Gst;

private static MetronomeEngine? test_engine;

private static void setup_test() {
    test_engine = new MetronomeEngine();
}

private static void teardown_test() {
    if (test_engine != null && test_engine.is_running) {
        test_engine.stop();
    }
    test_engine = null;
}

private static void drain_main_context() {
    var ctx = MainContext.default();
    while (ctx.pending()) {
        ctx.iteration(false);
    }
}

private static void test_metronome_engine_creation() {
    setup_test();
    assert(test_engine != null);
    assert(test_engine.bpm == 120);
    assert(test_engine.beats_per_bar == 4);
    assert(test_engine.beat_value == 4);
    assert(!test_engine.is_running);
    assert(test_engine.current_beat == 0);
    assert(test_engine.count_in_bars == 0);
    assert(Math.fabs(test_engine.swing_ratio - 0.50) < 0.001);
    teardown_test();
}

private static void test_bpm_setting_and_validation() {
    setup_test();
    try {
        test_engine.set_tempo(20);
        assert(test_engine.bpm == 20);
        test_engine.set_tempo(300);
        assert(test_engine.bpm == 300);
        test_engine.set_tempo(120);
        assert(test_engine.bpm == 120);
    } catch (MetronomeError e) {
        assert_not_reached();
    }

    try {
        test_engine.set_tempo(19);
        assert_not_reached();
    } catch (MetronomeError e) {
        assert(e is MetronomeError.INVALID_BPM);
    }

    try {
        test_engine.set_tempo(301);
        assert_not_reached();
    } catch (MetronomeError e) {
        assert(e is MetronomeError.INVALID_BPM);
    }
    teardown_test();
}

private static void test_tempo_markings() {
    assert(MetronomeEngine.get_tempo_marking(20) == "Larghissimo");
    assert(MetronomeEngine.get_tempo_marking(35) == "Grave");
    assert(MetronomeEngine.get_tempo_marking(50) == "Largo");
    assert(MetronomeEngine.get_tempo_marking(70) == "Adagio");
    assert(MetronomeEngine.get_tempo_marking(90) == "Andante");
    assert(MetronomeEngine.get_tempo_marking(112) == "Moderato");
    assert(MetronomeEngine.get_tempo_marking(120) == "Allegretto");
    assert(MetronomeEngine.get_tempo_marking(144) == "Allegro");
    assert(MetronomeEngine.get_tempo_marking(176) == "Vivace");
    assert(MetronomeEngine.get_tempo_marking(192) == "Presto");
    assert(MetronomeEngine.get_tempo_marking(240) == "Prestissimo");
    assert(MetronomeEngine.get_tempo_marking(300) == "Prestissimo");
}

private static void test_time_signature_validation() {
    setup_test();
    try {
        test_engine.set_time_signature(7, 8);
        assert(test_engine.beats_per_bar == 7);
        assert(test_engine.beat_value == 8);
        // Beat duration in 7/8 at 120 BPM = 0.25s
        assert(Math.fabs(test_engine.calculate_beat_duration() - 0.25) < 0.0001);
    } catch (MetronomeError e) {
        assert_not_reached();
    }

    try {
        test_engine.set_time_signature(0, 4);
        assert_not_reached();
    } catch (MetronomeError e) {
        assert(e is MetronomeError.INVALID_TIME_SIGNATURE);
    }

    try {
        test_engine.set_time_signature(17, 4);
        assert_not_reached();
    } catch (MetronomeError e) {
        assert(e is MetronomeError.INVALID_TIME_SIGNATURE);
    }

    try {
        test_engine.set_time_signature(4, 3);
        assert_not_reached();
    } catch (MetronomeError e) {
        assert(e is MetronomeError.INVALID_TIME_SIGNATURE);
    }
    teardown_test();
}

private static void test_per_beat_accents() {
    setup_test();
    // Default 4/4: S, R, R, R
    assert(test_engine.get_beat_accent(1) == BeatAccent.STRONG);
    assert(test_engine.get_beat_accent(2) == BeatAccent.REGULAR);
    assert(test_engine.get_beat_accent(3) == BeatAccent.REGULAR);
    assert(test_engine.get_beat_accent(4) == BeatAccent.REGULAR);
    assert(test_engine.get_beat_accents_string() == "S,R,R,R");

    // Cycle beat 2: REGULAR -> MUTED -> STRONG -> REGULAR
    assert(test_engine.cycle_beat_accent(2) == BeatAccent.MUTED);
    assert(test_engine.cycle_beat_accent(2) == BeatAccent.STRONG);
    assert(test_engine.cycle_beat_accent(2) == BeatAccent.REGULAR);

    // Custom 7/8 grouping: 2+2+3 (S,R,S,R,S,R,R)
    try {
        test_engine.set_time_signature(7, 8);
    } catch (MetronomeError e) {
        assert_not_reached();
    }
    test_engine.load_beat_accents_string("S,R,S,R,S,R,R", false);
    assert(test_engine.get_beat_accent(1) == BeatAccent.STRONG);
    assert(test_engine.get_beat_accent(3) == BeatAccent.STRONG);
    assert(test_engine.get_beat_accent(5) == BeatAccent.STRONG);
    assert(test_engine.get_beat_accent(7) == BeatAccent.REGULAR);

    // Reset restores default
    test_engine.reset_beat_accents();
    assert(test_engine.get_beat_accents_string() == "S,R,R,R,R,R,R");
    teardown_test();
}

private static void test_swing_timing_math() {
    setup_test();
    test_engine.bpm = 120; // beat = 0.500s
    test_engine.subdivision_mode = SubdivisionMode.EIGHTH;

    // Straight (50%): 0.25s + 0.25s
    test_engine.swing_ratio = 0.50;
    assert(Math.fabs(test_engine.calculate_step_duration_seconds(0) - 0.25) < 0.0001);
    assert(Math.fabs(test_engine.calculate_step_duration_seconds(1) - 0.25) < 0.0001);

    // Triplet swing (67%): 0.335s + 0.165s = 0.500s
    test_engine.swing_ratio = 0.67;
    double first = test_engine.calculate_step_duration_seconds(0);
    double second = test_engine.calculate_step_duration_seconds(1);
    assert(Math.fabs(first - 0.335) < 0.0001);
    assert(Math.fabs(second - 0.165) < 0.0001);
    assert(Math.fabs((first + second) - 0.500) < 0.0001);

    // Dotted swing (75%): 0.375s + 0.125s = 0.500s
    test_engine.swing_ratio = 0.75;
    assert(Math.fabs(test_engine.calculate_step_duration_seconds(0) - 0.375) < 0.0001);
    assert(Math.fabs(test_engine.calculate_step_duration_seconds(1) - 0.125) < 0.0001);
    teardown_test();
}

private static void test_sample_accurate_simulation_and_instant_beat1() {
    setup_test();
    test_engine.bpm = 120; // 22050 frames per beat
    test_engine.beats_per_bar = 4;
    test_engine.subdivision_mode = SubdivisionMode.NONE;
    test_engine.count_in_bars = 0;

    int beat_count = 0;
    int downbeat_count = 0;
    test_engine.beat_occurred.connect((beat_num, is_downbeat, is_muted) => {
        beat_count++;
        if (is_downbeat) downbeat_count++;
    });

    test_engine.begin_test_simulation();
    var mixer = test_engine.get_mixer();
    float[] block = new float[Tempo.AudioClickMixer.BLOCK_FRAMES];

    // Block 0 MUST contain non-zero audio right away (instant beat 1!)
    mixer.render_block_to_array(0, block, (start, n) => {
        test_engine.process_audio_block(start, n);
    });
    float peak0 = 0.0f;
    foreach (float s in block) {
        float a = Math.fabsf(s);
        if (a > peak0) peak0 = a;
    }
    assert(peak0 > 0.01f);

    // Render strictly less than 2.0 seconds (frames [0, 88064) -> exactly 4 beats: 0, 22050, 44100, 66150)
    int64 frame = Tempo.AudioClickMixer.BLOCK_FRAMES;
    while (frame + Tempo.AudioClickMixer.BLOCK_FRAMES <= 88200) {
        mixer.render_block_to_array(frame, block, (start, n) => {
            test_engine.process_audio_block(start, n);
        });
        frame += Tempo.AudioClickMixer.BLOCK_FRAMES;
    }

    drain_main_context();
    assert(beat_count == 4);
    assert(downbeat_count == 1);
    test_engine.stop();
    teardown_test();
}

private static void test_high_bpm_sixteenths_no_cutoff() {
    setup_test();
    test_engine.bpm = 300; // 200ms per beat, 50ms (2205 frames) per 16th note!
    test_engine.subdivision_mode = SubdivisionMode.SIXTEENTH;
    test_engine.count_in_bars = 0;

    int beats = 0;
    int subs = 0;
    test_engine.beat_occurred.connect((b, d, m) => { beats++; });
    test_engine.subdivision_occurred.connect((b, si, sc) => { subs++; });

    test_engine.begin_test_simulation();
    var mixer = test_engine.get_mixer();
    float[] block = new float[Tempo.AudioClickMixer.BLOCK_FRAMES];

    // Simulate strictly < 1.0 second at 300 BPM = 5 beats + 15 subdivisions = 20 clicks
    for (int64 frame = 0; frame + Tempo.AudioClickMixer.BLOCK_FRAMES <= 44100; frame += Tempo.AudioClickMixer.BLOCK_FRAMES) {
        mixer.render_block_to_array(frame, block, (start, n) => {
            test_engine.process_audio_block(start, n);
        });
        // Verify all output samples stay cleanly bounded in [-1, 1]
        foreach (float s in block) {
            assert(s >= -1.0f && s <= 1.0f);
        }
    }

    drain_main_context();
    assert(beats == 5);
    assert(subs == 15);
    test_engine.stop();
    teardown_test();
}

private static void test_count_in_bars() {
    setup_test();
    test_engine.bpm = 120; // 0.5s per beat
    test_engine.beats_per_bar = 4;
    test_engine.count_in_bars = 1; // 4 count-in beats

    int count_in_events = 0;
    int real_beats = 0;
    test_engine.count_in_beat.connect((beat_in_bar, bars_rem) => {
        count_in_events++;
    });
    test_engine.beat_occurred.connect((beat_num, is_downbeat, is_muted) => {
        real_beats++;
    });

    test_engine.begin_test_simulation();
    assert(test_engine.is_counting_in);

    var mixer = test_engine.get_mixer();
    float[] block = new float[Tempo.AudioClickMixer.BLOCK_FRAMES];

    // Simulate strictly < 3.0 seconds = 6 beats (4 count-in + 2 real beats)
    for (int64 frame = 0; frame + Tempo.AudioClickMixer.BLOCK_FRAMES <= 44100 * 3; frame += Tempo.AudioClickMixer.BLOCK_FRAMES) {
        mixer.render_block_to_array(frame, block, (start, n) => {
            test_engine.process_audio_block(start, n);
        });
    }

    drain_main_context();
    assert(!test_engine.is_counting_in);
    assert(count_in_events == 4);
    assert(real_beats == 2);
    test_engine.stop();
    teardown_test();
}

private static void test_wav_decoding_all_builtin_sounds() {
    string[] sound_files = {
        "high.wav", "low.wav",
        "woodblock-high.wav", "woodblock-low.wav",
        "metal-high.wav", "metal-low.wav",
        "digital-high.wav", "digital-low.wav"
    };

    string? src_root = Environment.get_variable("MESON_SOURCE_ROOT");
    if (src_root == null) {
        src_root = ".";
    }

    foreach (string fname in sound_files) {
        string path = Path.build_filename(src_root, "data", "sounds", fname);
        if (FileUtils.test(path, FileTest.IS_REGULAR)) {
            uint8[] raw;
            try {
                assert(FileUtils.get_data(path, out raw));
                var sample = Tempo.AudioClickMixer.decode_wav_bytes(raw);
                assert(sample != null);
                assert(sample.data.length > 100);
            } catch (Error e) {
                assert_not_reached();
            }
        }
    }
}

private static void test_start_stop_and_reset() {
    setup_test();
    assert(!test_engine.is_running);
    test_engine.start();
    assert(test_engine.is_running);
    // Double start is a no-op
    test_engine.start();
    assert(test_engine.is_running);

    test_engine.stop();
    assert(!test_engine.is_running);
    // Double stop is a no-op
    test_engine.stop();
    assert(!test_engine.is_running);

    test_engine.current_beat = 5;
    test_engine.reset_beat_counter();
    assert(test_engine.current_beat == 0);
    teardown_test();
}

public static int main(string[] args) {
    Environment.set_variable("TEMPO_AUDIO_SINK", "fakesink", true);
    Gst.init(ref args);
    Test.init(ref args);

    Test.add_func("/metronome/creation", test_metronome_engine_creation);
    Test.add_func("/metronome/bpm_validation", test_bpm_setting_and_validation);
    Test.add_func("/metronome/tempo_markings", test_tempo_markings);
    Test.add_func("/metronome/time_signature_validation", test_time_signature_validation);
    Test.add_func("/metronome/per_beat_accents", test_per_beat_accents);
    Test.add_func("/metronome/swing_timing", test_swing_timing_math);
    Test.add_func("/metronome/sample_accurate_instant_beat1", test_sample_accurate_simulation_and_instant_beat1);
    Test.add_func("/metronome/high_bpm_sixteenths_no_cutoff", test_high_bpm_sixteenths_no_cutoff);
    Test.add_func("/metronome/count_in_bars", test_count_in_bars);
    Test.add_func("/metronome/wav_decoding", test_wav_decoding_all_builtin_sounds);
    Test.add_func("/metronome/start_stop_reset", test_start_stop_and_reset);

    return Test.run();
}
