/**
 * Test suite for RhythmPattern, PatternEngine, and PatternLibrary.
 *
 * Specifically verifies the loop wrap-around timing fix, triplet feel for
 * Swing Ride, per-step sound/accent handling, JSON round-tripping, and
 * user pattern CRUD in an isolated config directory.
 */

using GLib;
using Gst;

private static void drain_main_context() {
    var ctx = MainContext.default();
    while (ctx.pending()) {
        ctx.iteration(false);
    }
}

private static string get_pattern_file(string filename) {
    string? src_root = Environment.get_variable("MESON_SOURCE_ROOT");
    if (src_root == null) {
        src_root = ".";
    }
    return Path.build_filename(src_root, "data", "patterns", filename);
}

/**
 * Verify Son Clave (3-2) wrap-around interval:
 * 8 beats total, last hit at beat 5 sub 2 (= 5.5 beats), first at beat 0 sub 0.
 * At 120 BPM (500ms/beat), wrap-around MUST be 2.5 * 500 = 1250ms (NOT 4000ms!).
 */
private static void test_son_clave_wraparound_timing() {
    try {
        var pattern = Tempo.RhythmPattern.from_json_file(get_pattern_file("son-clave-32.json"));
        assert(pattern != null);
        assert(pattern.length_beats == 8);
        assert(pattern.subdivisions_per_beat == 4);
        assert(pattern.get_step_count() == 5);

        var engine = new Tempo.PatternEngine();
        engine.bpm = 120;
        engine.set_pattern(pattern);

        // Step 0 (beat 0.0) -> Step 1 (beat 1.5) = 750ms
        assert(Math.fabs(engine.calculate_step_interval_ms(0, 1) - 750.0) < 0.01);
        // Step 4 (beat 5.5) -> Step 0 (beat 0.0 next loop) = 1250ms
        double wrap_ms = engine.calculate_step_interval_ms(4, 0);
        assert(Math.fabs(wrap_ms - 1250.0) < 0.01);
    } catch (Error e) {
        assert_not_reached();
    }
}

/**
 * Verify Bossa Nova wrap-around interval:
 * 8 beats total, last hit at beat 7 sub 2 (= 7.5 beats) -> wrap = 0.5 beats = 250ms at 120 BPM.
 */
private static void test_bossa_nova_wraparound_timing() {
    try {
        var pattern = Tempo.RhythmPattern.from_json_file(get_pattern_file("bossa-nova.json"));
        assert(pattern != null);

        var engine = new Tempo.PatternEngine();
        engine.bpm = 120;
        engine.set_pattern(pattern);

        int last_idx = pattern.get_step_count() - 1;
        double wrap_ms = engine.calculate_step_interval_ms(last_idx, 0);
        assert(Math.fabs(wrap_ms - 250.0) < 0.01);
    } catch (Error e) {
        assert_not_reached();
    }
}

/**
 * Verify Swing Ride uses triplet subdivisions (3 per beat):
 * Beat 0 sub 0 -> Beat 0 sub 2 at 120 BPM = (2/3) * 500ms = 333.33ms,
 * Beat 0 sub 2 -> Beat 1 sub 0 = (1/3) * 500ms = 166.67ms.
 */
private static void test_swing_ride_triplet_feel() {
    try {
        var pattern = Tempo.RhythmPattern.from_json_file(get_pattern_file("swing-ride.json"));
        assert(pattern != null);
        assert(pattern.subdivisions_per_beat == 3);

        var engine = new Tempo.PatternEngine();
        engine.bpm = 120;
        engine.set_pattern(pattern);
        assert(engine.subdivisions_per_beat == 3);

        double long_eighth = engine.calculate_step_interval_ms(0, 1);
        double short_eighth = engine.calculate_step_interval_ms(1, 2);
        assert(Math.fabs(long_eighth - (500.0 * 2.0 / 3.0)) < 0.1);
        assert(Math.fabs(short_eighth - (500.0 / 3.0)) < 0.1);

        // Wrap-around from beat 3 sub 2 to beat 0 sub 0 = 1/3 beat = 166.67ms
        int last_idx = pattern.get_step_count() - 1;
        double wrap_ms = engine.calculate_step_interval_ms(last_idx, 0);
        assert(Math.fabs(wrap_ms - (500.0 / 3.0)) < 0.1);
    } catch (Error e) {
        assert_not_reached();
    }
}

/**
 * Simulate 2 full loops of Son Clave (3-2) at 120 BPM (8 seconds = 352800 frames)
 * and verify exact step count (10 steps) and loop completions (2 loops).
 */
private static void test_pattern_engine_audio_loop_simulation() {
    try {
        var pattern = Tempo.RhythmPattern.from_json_file(get_pattern_file("son-clave-32.json"));
        assert(pattern != null);

        var engine = new Tempo.PatternEngine();
        engine.bpm = 120;
        engine.set_pattern(pattern);

        int steps_fired = 0;
        int loops_completed = 0;
        engine.step_occurred.connect((step, beat_num) => { steps_fired++; });
        engine.pattern_loop_completed.connect(() => { loops_completed++; });

        engine.begin_test_simulation();
        var mixer = engine.get_mixer();
        float[] block = new float[Tempo.AudioClickMixer.BLOCK_FRAMES];

        // 2 loops of 8 beats at 120 BPM = 8.0 seconds = 352800 frames
        // Stop just before frame 352800 (step 0 of loop 3)
        int64 total_frames = 352000;
        for (int64 frame = 0; frame < total_frames; frame += Tempo.AudioClickMixer.BLOCK_FRAMES) {
            mixer.render_block_to_array(frame, block, (start, n) => {
                engine.process_audio_block(start, n);
            });
        }

        drain_main_context();
        assert(steps_fired == 10);
        assert(loops_completed == 2);
        engine.stop();
    } catch (Error e) {
        assert_not_reached();
    }
}

/**
 * Test RhythmPattern JSON serialization round-trip and clone().
 */
private static void test_rhythm_pattern_json_roundtrip() {
    var orig = new Tempo.RhythmPattern("Custom Groove", "Test 3-subdivision groove");
    orig.length_beats = 6;
    orig.subdivisions_per_beat = 3;
    orig.time_signature_numerator = 6;
    orig.time_signature_denominator = 8;
    orig.add_step(new Tempo.PatternStep(0, 0, Tempo.AccentLevel.STRONG, "low"));
    orig.add_step(new Tempo.PatternStep(1, 2, Tempo.AccentLevel.GHOST, "high"));
    orig.add_step(new Tempo.PatternStep(3, 0, Tempo.AccentLevel.REGULAR, "high"));

    string json = orig.to_json_string();
    try {
        var parsed = Tempo.RhythmPattern.from_json_string(json);
        assert(parsed != null);
        assert(parsed.name == "Custom Groove");
        assert(parsed.description == "Test 3-subdivision groove");
        assert(parsed.length_beats == 6);
        assert(parsed.subdivisions_per_beat == 3);
        assert(parsed.time_signature_numerator == 6);
        assert(parsed.time_signature_denominator == 8);
        assert(parsed.get_step_count() == 3);
        assert(parsed.get_steps().get(0).sound_type == "low");
        assert(parsed.get_steps().get(0).accent == Tempo.AccentLevel.STRONG);
        assert(parsed.get_steps().get(1).accent == Tempo.AccentLevel.GHOST);

        var cloned = parsed.clone();
        assert(cloned.subdivisions_per_beat == 3);
        assert(cloned.get_step_count() == 3);
    } catch (Error e) {
        assert_not_reached();
    }
}

/**
 * Test PatternLibrary user pattern save, reload, and delete in an isolated temp dir.
 */
private static void test_pattern_library_user_crud() {
    try {
        string tmp_dir = DirUtils.make_tmp("tempo-pattern-test-XXXXXX");
        Environment.set_variable("XDG_CONFIG_HOME", tmp_dir, true);

        var lib = new Tempo.PatternLibrary();
        var custom = new Tempo.RhythmPattern("Unit Test Beat", "Created in test");
        custom.length_beats = 4;
        custom.subdivisions_per_beat = 4;
        custom.add_step(new Tempo.PatternStep(0, 0, Tempo.AccentLevel.STRONG, "high"));
        custom.add_step(new Tempo.PatternStep(2, 0, Tempo.AccentLevel.REGULAR, "low"));

        lib.save_user_pattern(custom);
        assert(lib.has_pattern("Unit Test Beat"));
        assert(!lib.is_built_in("Unit Test Beat"));
        assert(lib.get_user_pattern_count() == 1);

        // Reload in a fresh library instance
        var lib2 = new Tempo.PatternLibrary();
        lib2.load_user_patterns();
        var reloaded = lib2.get_pattern("Unit Test Beat");
        assert(reloaded != null);
        assert(reloaded.get_step_count() == 2);

        // Delete
        lib2.delete_user_pattern("Unit Test Beat");
        assert(!lib2.has_pattern("Unit Test Beat"));
        assert(lib2.get_user_pattern_count() == 0);

        // Cleanup
        DirUtils.remove(Path.build_filename(tmp_dir, "tempo", "patterns"));
        DirUtils.remove(Path.build_filename(tmp_dir, "tempo"));
        DirUtils.remove(tmp_dir);
    } catch (Error e) {
        assert_not_reached();
    }
}

public static int main(string[] args) {
    Environment.set_variable("TEMPO_AUDIO_SINK", "fakesink", true);
    Gst.init(ref args);
    Test.init(ref args);

    Test.add_func("/pattern/son_clave_wraparound", test_son_clave_wraparound_timing);
    Test.add_func("/pattern/bossa_nova_wraparound", test_bossa_nova_wraparound_timing);
    Test.add_func("/pattern/swing_ride_triplets", test_swing_ride_triplet_feel);
    Test.add_func("/pattern/audio_loop_simulation", test_pattern_engine_audio_loop_simulation);
    Test.add_func("/pattern/json_roundtrip", test_rhythm_pattern_json_roundtrip);
    Test.add_func("/pattern/library_user_crud", test_pattern_library_user_crud);

    return Test.run();
}
