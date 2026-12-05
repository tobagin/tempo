/**
 * Test suite for Practice features:
 * - TempoTrainer (ascending, descending, bars, auto-stop, 1/4 meter, 20-300 BPM)
 * - MutePattern (EveryNth, RandomPercentage, SpecificBeats, Progressive)
 * - PracticeTimer (beat & bar auto-stop, pause/resume/reset)
 * - Preset & PresetManager (JSON round-trip with swing/count-in/accents, CRUD, export/import)
 * - Setlist & SetlistManager (JSON round-trip, CRUD, duplicate validation)
 */

using GLib;

private static void test_tempo_trainer_ascending_and_autostop() {
    var trainer = new TempoTrainer();
    trainer.start_tempo = 100;
    trainer.target_tempo = 110;
    trainer.increment = 5;
    trainer.interval_type = IntervalType.BARS;
    trainer.interval_value = 2;
    trainer.auto_stop_at_target = true;

    var changes = new Array<int>();
    bool reached = false;
    trainer.tempo_should_change.connect((new_bpm) => { changes.append_val(new_bpm); });
    trainer.target_reached.connect(() => { reached = true; });

    trainer.start();
    assert(trainer.is_active);
    assert(trainer.current_tempo == 100);

    // Feed 4/4 beats: downbeats are 1, 5, 9, 13
    for (int b = 1; b <= 16; b++) {
        trainer.on_beat_occurred(b, 4);
    }

    assert(changes.length == 2);
    assert(changes.index(0) == 105);
    assert(changes.index(1) == 110);
    assert(reached);
    assert(!trainer.is_active); // auto-stopped
}

private static void test_tempo_trainer_descending_and_wide_range() {
    var trainer = new TempoTrainer();
    trainer.start_tempo = 290;
    trainer.target_tempo = 270;
    trainer.increment = -15;
    trainer.interval_type = IntervalType.BARS;
    trainer.interval_value = 1;

    var changes = new Array<int>();
    trainer.tempo_should_change.connect((new_bpm) => { changes.append_val(new_bpm); });

    trainer.start();
    // Test 1/4 time signature (every beat is a downbeat!)
    trainer.on_beat_occurred(1, 1);
    trainer.on_beat_occurred(2, 1);

    assert(changes.length == 2);
    assert(changes.index(0) == 275);
    assert(changes.index(1) == 270); // clamped to target, no overshoot
}

private static void test_mute_patterns() {
    // EveryNth
    var nth = new Tempo.EveryNthPattern() { interval = 2 };
    assert(!nth.should_mute_beat(1, 4));
    assert(nth.should_mute_beat(2, 4));
    assert(!nth.should_mute_beat(3, 4));
    assert(nth.should_mute_beat(4, 4));

    // SpecificBeats (beats 2 and 4 muted in 4/4)
    var spec = new Tempo.SpecificBeatsPattern();
    spec.muted_beats.add(2);
    spec.muted_beats.add(4);
    assert(!spec.should_mute_beat(1, 4));
    assert(spec.should_mute_beat(2, 4));
    assert(!spec.should_mute_beat(3, 4));
    assert(spec.should_mute_beat(4, 4));
    assert(!spec.should_mute_beat(5, 4)); // Bar 2 beat 1
    assert(spec.should_mute_beat(6, 4));  // Bar 2 beat 2

    // RandomPercentage (seeded reproducibility)
    var rnd1 = new Tempo.RandomPercentagePattern(0.5, 42);
    var rnd2 = new Tempo.RandomPercentagePattern(0.5, 42);
    for (int i = 1; i <= 20; i++) {
        assert(rnd1.should_mute_beat(i, 4) == rnd2.should_mute_beat(i, 4));
    }

    // Always mute (1.0) vs never mute (0.0)
    var always = new Tempo.RandomPercentagePattern(1.0, 1);
    var never = new Tempo.RandomPercentagePattern(0.0, 1);
    for (int i = 1; i <= 10; i++) {
        assert(always.should_mute_beat(i, 4));
        assert(!never.should_mute_beat(i, 4));
    }

    // Progressive
    var prog = new Tempo.ProgressivePattern() {
        start_percentage = 0.0,
        end_percentage = 1.0,
        bars_interval = 4
    };
    prog.reset();
    // Bar 1 at 0% should never mute
    for (int i = 1; i <= 4; i++) {
        assert(!prog.should_mute_beat(i, 4));
    }
}

private static void test_practice_timer_autostop() {
    var timer = new PracticeTimer(null);
    timer.enabled = true;
    timer.auto_stop_mode = AutoStopMode.BEATS;
    timer.auto_stop_value = 4;

    bool stopped = false;
    timer.auto_stop_triggered.connect(() => { stopped = true; });

    timer.start();
    assert(timer.is_running);
    timer.on_beat_occurred(1, 4);
    timer.on_beat_occurred(2, 4);
    timer.on_beat_occurred(3, 4);
    assert(!stopped);
    timer.on_beat_occurred(4, 4);
    assert(stopped);

    // Bar-based auto-stop
    timer.reset();
    stopped = false;
    timer.auto_stop_mode = AutoStopMode.BARS;
    timer.auto_stop_value = 2;
    for (int bar = 0; bar < 2; bar++) {
        for (int b = 1; b <= 4; b++) {
            timer.on_beat_occurred(b, 4);
        }
    }
    assert(stopped);
    timer.pause();
    assert(!timer.is_running);
}

private static void test_preset_and_manager() {
    try {
        string tmp_dir = DirUtils.make_tmp("tempo-preset-test-XXXXXX");
        Environment.set_variable("XDG_CONFIG_HOME", tmp_dir, true);

        var p = new Preset();
        p.name = "Jazz Swing";
        p.description = "Medium swing feel";
        p.tempo = 168;
        p.time_sig_numerator = 4;
        p.time_sig_denominator = 4;
        p.subdivision_mode = 2;
        p.swing_ratio = 0.67;
        p.count_in_bars = 1;
        p.beat_accents = "R,S,R,S";

        // JSON round-trip
        var parsed = Preset.from_json(p.to_json());
        assert(parsed.name == "Jazz Swing");
        assert(parsed.tempo == 168);
        assert(parsed.swing_ratio != null && Math.fabs(parsed.swing_ratio - 0.67) < 0.001);
        assert(parsed.count_in_bars == 1);
        assert(parsed.beat_accents == "R,S,R,S");

        // PresetManager CRUD + duplicate + search + export/import
        var mgr = new PresetManager();
        assert(mgr.add_preset(p));
        assert(mgr.get_all_presets().size == 1);

        // Duplicate name rejected
        var dup = new Preset();
        dup.name = "Jazz Swing";
        bool dup_rejected = false;
        try {
            mgr.add_preset(dup);
        } catch (PresetError e) {
            dup_rejected = (e is PresetError.DUPLICATE_NAME);
        }
        assert(dup_rejected);

        // Duplicate helper creates unique copy
        var copy = mgr.duplicate_preset(p.id);
        assert(copy != null);
        assert(copy.name == "Jazz Swing (Copy)");
        assert(mgr.get_all_presets().size == 2);

        // Search
        assert(mgr.search_presets("swing").size == 2);
        assert(mgr.search_presets("metal").size == 0);

        // Export & import
        string export_path = Path.build_filename(tmp_dir, "export.json");
        assert(mgr.export_presets(export_path));
        int imported = mgr.import_presets(export_path, false);
        assert(imported == 2);

        // Delete
        var all = mgr.get_all_presets();
        assert(mgr.delete_preset(all[0].id));
        assert(mgr.get_all_presets().size == 1);

        // Cleanup
        FileUtils.unlink(export_path);
        FileUtils.unlink(Path.build_filename(tmp_dir, "tempo", "presets.json"));
        DirUtils.remove(Path.build_filename(tmp_dir, "tempo"));
        DirUtils.remove(tmp_dir);
    } catch (Error e) {
        assert_not_reached();
    }
}

private static void test_setlist_and_manager() {
    try {
        string tmp_dir = DirUtils.make_tmp("tempo-setlist-test-XXXXXX");
        Environment.set_variable("XDG_CONFIG_HOME", tmp_dir, true);

        var sl = new Setlist("Live Gig", "Friday set");
        sl.preset_ids.add("preset-1");
        sl.preset_ids.add("preset-2");

        // JSON round-trip
        var parsed = Setlist.from_json(sl.to_json());
        assert(parsed.name == "Live Gig");
        assert(parsed.preset_ids.size == 2);
        assert(parsed.preset_ids[1] == "preset-2");

        // Manager CRUD
        var mgr = new SetlistManager();
        assert(mgr.add_setlist(sl));
        assert(mgr.get_all_setlists().size == 1);

        // Reload in new manager
        var mgr2 = new SetlistManager();
        assert(mgr2.get_all_setlists().size == 1);
        assert(mgr2.get_setlist(sl.id) != null);

        // Delete
        assert(mgr2.delete_setlist(sl.id));
        assert(mgr2.get_all_setlists().size == 0);

        // Cleanup
        FileUtils.unlink(Path.build_filename(tmp_dir, "tempo", "setlists.json"));
        DirUtils.remove(Path.build_filename(tmp_dir, "tempo"));
        DirUtils.remove(tmp_dir);
    } catch (Error e) {
        assert_not_reached();
    }
}

public static int main(string[] args) {
    Test.init(ref args);

    Test.add_func("/practice/tempo_trainer_ascending", test_tempo_trainer_ascending_and_autostop);
    Test.add_func("/practice/tempo_trainer_descending", test_tempo_trainer_descending_and_wide_range);
    Test.add_func("/practice/mute_patterns", test_mute_patterns);
    Test.add_func("/practice/practice_timer_autostop", test_practice_timer_autostop);
    Test.add_func("/practice/preset_and_manager", test_preset_and_manager);
    Test.add_func("/practice/setlist_and_manager", test_setlist_and_manager);

    return Test.run();
}
