/**
 * End-to-end integration tests for:
 * 1. Live GStreamer appsrc streaming in MetronomeEngine & PatternEngine
 * 2. Non-WAV custom sound decoding (OGG Vorbis via GStreamer appsink)
 * 3. Real GTK4/Libadwaita UI instantiation & workflows (TempoWindow,
 *    PreferencesDialog, PatternEditorDialog, PresetManagerDialog,
 *    KeyboardShortcutsDialog) under G_DEBUG=fatal-criticals.
 */

using GLib;
using Gtk;
using Adw;
using Gst;

private static void test_live_metronome_gstreamer_streaming() {
    var engine = new MetronomeEngine();
    assert(engine.is_audio_available());

    try {
        engine.set_tempo(240); // 4 beats/sec = 250ms/beat
    } catch (MetronomeError e) {
        assert_not_reached();
    }
    engine.count_in_bars = 0;

    int beats = 0;
    int downbeats = 0;
    engine.beat_occurred.connect((beat_num, is_downbeat, is_muted) => {
        beats++;
        if (is_downbeat) downbeats++;
    });

    var loop = new MainLoop();
    engine.start();
    assert(engine.is_running);

    Timeout.add(650, () => {
        engine.stop();
        loop.quit();
        return false;
    });
    loop.run();

    assert(!engine.is_running);
    // At 240 BPM with instant beat 1, 650ms must deliver at least 2 real beats from appsrc
    assert(beats >= 2);
    assert(downbeats >= 1);
}

private static void test_live_pattern_gstreamer_streaming() {
    string? src_root = Environment.get_variable("MESON_SOURCE_ROOT");
    if (src_root == null) src_root = ".";

    Tempo.RhythmPattern? pattern = null;
    try {
        pattern = Tempo.RhythmPattern.from_json_file(
            Path.build_filename(src_root, "data", "patterns", "backbeat.json")
        );
    } catch (Error e) {
        assert_not_reached();
    }
    assert(pattern != null);

    var engine = new Tempo.PatternEngine();
    assert(engine.is_audio_available());
    engine.bpm = 240; // 250ms per beat
    engine.set_pattern(pattern);

    int steps = 0;
    engine.step_occurred.connect((step, beat_num) => {
        steps++;
    });

    var loop = new MainLoop();
    engine.start();
    assert(engine.is_running);

    Timeout.add(650, () => {
        engine.stop();
        loop.quit();
        return false;
    });
    loop.run();

    assert(!engine.is_running);
    assert(steps >= 2);
}

private static void test_custom_ogg_gstreamer_decoding() {
    string tmp_ogg = Path.build_filename(Environment.get_tmp_dir(), "tempo-test-click.ogg");
    FileUtils.unlink(tmp_ogg);

    // Synthesize a short valid OGG Vorbis file using GStreamer
    try {
        var enc_pipe = Gst.parse_launch(
            "audiotestsrc num-buffers=8 wave=sine freq=880 ! audioconvert ! vorbisenc ! oggmux ! filesink location=\"%s\"".printf(tmp_ogg)
        );
        assert(enc_pipe != null);
        enc_pipe.set_state(Gst.State.PLAYING);
        var bus = enc_pipe.get_bus();
        bus.timed_pop_filtered(5 * Gst.SECOND, Gst.MessageType.EOS | Gst.MessageType.ERROR);
        enc_pipe.set_state(Gst.State.NULL);
    } catch (Error e) {
        // If vorbisenc isn't present in this environment, skip gracefully
        Test.message("Skipping OGG encode check: %s", e.message);
        return;
    }

    assert(FileUtils.test(tmp_ogg, FileTest.IS_REGULAR));

    var mixer = new Tempo.AudioClickMixer();
    var sample = mixer.load_custom_sample(tmp_ogg);
    assert(sample != null);
    assert(sample.data.length > 100);

    // Invalid / nonexistent path must return null cleanly
    assert(mixer.load_custom_sample("/nonexistent/does-not-exist.ogg") == null);

    FileUtils.unlink(tmp_ogg);
}

private static void test_gtk_ui_windows_and_dialogs() {
    if (!Gtk.init_check()) {
        Test.message("No display available for GTK UI test; skipping GUI check");
        return;
    }
    Adw.init();

    var app = new Adw.Application(Config.APP_ID, ApplicationFlags.NON_UNIQUE);
    bool ui_verified = false;

    app.activate.connect(() => {
        var win = new TempoWindow(app);
        win.present();

        // Pump main loop briefly so map/layout run
        var ctx = MainContext.default();
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }

        // Verify external GSettings updates (as done by Preset/Setlist apply) sync cleanly
        var settings = new GLib.Settings(Config.APP_ID);
        settings.set_int("tempo", 144);
        settings.set_int("time-signature-numerator", 7);
        settings.set_int("time-signature-denominator", 8);
        settings.set_int("subdivision-mode", 2);
        settings.set_double("swing-ratio", 0.67);
        settings.set_int("count-in-bars", 1);
        settings.set_string("beat-accents", "S,R,S,R,S,R,R");
        settings.set_boolean("show-subdivision-indicators", true);
        settings.set_boolean("scroll-to-change-bpm", false);
        for (int i = 0; i < 30 && ctx.pending(); i++) {
            ctx.iteration(false);
        }

        // Open Preferences dialog and close cleanly
        win.show_preferences();
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }

        // Open Keyboard Shortcuts dialog
        win.show_keyboard_shortcuts();
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }

        // Open Preset Manager dialog
        win.show_preset_manager();
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }

        // Open Setlist Manager dialog
        var setlist_mgr = new SetlistManager();
        var preset_mgr = new PresetManager();
        var setlist_dlg = new SetlistManagerDialog(win, setlist_mgr, preset_mgr);
        setlist_dlg.present(win);
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }
        setlist_dlg.close();

        // Full interactive PatternEditorDialog flow: fork built-in -> save -> reload -> delete
        var lib = new Tempo.PatternLibrary();
        try {
            lib.load_built_in_patterns();
            lib.load_user_patterns();
        } catch (Error e) {
            assert_not_reached();
        }
        assert(lib.get_built_in_pattern_count() == 6);
        var clave = lib.get_pattern("Son Clave (3-2)");
        assert(clave != null);

        string? saved_name = null;
        var editor = new PatternEditorDialog(lib, clave, 120);
        editor.pattern_saved.connect((name) => { saved_name = name; });
        editor.present(win);
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }

        // Find and click a step button in the grid (cycles accent state)
        var step_btn = find_button_by_css_class(editor, "pattern-step-btn");
        assert(step_btn != null);
        string before_lbl = step_btn.label;
        step_btn.clicked();
        assert(step_btn.label != before_lbl);

        // Find and click the Save button inside PatternEditorDialog headerbar
        var save_btn = find_button_by_label(editor, _("Save"));
        assert(save_btn != null);
        save_btn.clicked();
        for (int i = 0; i < 30 && ctx.pending(); i++) {
            ctx.iteration(false);
        }
        assert(saved_name == "Son Clave (3-2) (Custom)");
        assert(lib.has_pattern("Son Clave (3-2) (Custom)"));
        assert(!lib.is_built_in("Son Clave (3-2) (Custom)"));

        // Reopen the saved user pattern and click Delete
        string? deleted_name = null;
        var custom_pat = lib.get_pattern("Son Clave (3-2) (Custom)");
        assert(custom_pat != null);
        var editor2 = new PatternEditorDialog(lib, custom_pat, 120);
        editor2.pattern_deleted.connect((name) => { deleted_name = name; });
        editor2.present(win);
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }
        var del_btn = find_button_by_icon(editor2, "user-trash-symbolic");
        assert(del_btn != null);
        assert(del_btn.sensitive);
        del_btn.clicked();
        for (int i = 0; i < 30 && ctx.pending(); i++) {
            ctx.iteration(false);
        }
        assert(deleted_name == "Son Clave (3-2) (Custom)");
        assert(!lib.has_pattern("Son Clave (3-2) (Custom)"));

        var blank_editor = new PatternEditorDialog(lib, null, 120);
        blank_editor.present(win);
        for (int i = 0; i < 20 && ctx.pending(); i++) {
            ctx.iteration(false);
        }
        blank_editor.close();

        win.close();
        ui_verified = true;
        app.quit();
    });

    int status = app.run(null);
    assert(status == 0);
    assert(ui_verified);
}

private static Gtk.Button? find_button_by_css_class(Gtk.Widget root, string css_class) {
    if (root is Gtk.Button && root.has_css_class(css_class)) {
        return (Gtk.Button)root;
    }
    for (Gtk.Widget? child = root.get_first_child(); child != null; child = child.get_next_sibling()) {
        var found = find_button_by_css_class(child, css_class);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private static Gtk.Button? find_button_by_label(Gtk.Widget root, string target_label) {
    if (root is Gtk.Button) {
        var btn = (Gtk.Button)root;
        if (btn.label == target_label) {
            return btn;
        }
    }
    for (Gtk.Widget? child = root.get_first_child(); child != null; child = child.get_next_sibling()) {
        var found = find_button_by_label(child, target_label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private static Gtk.Button? find_button_by_icon(Gtk.Widget root, string icon_name) {
    if (root is Gtk.Button) {
        var btn = (Gtk.Button)root;
        if (btn.icon_name == icon_name) {
            return btn;
        }
    }
    for (Gtk.Widget? child = root.get_first_child(); child != null; child = child.get_next_sibling()) {
        var found = find_button_by_icon(child, icon_name);
        if (found != null) {
            return found;
        }
    }
    return null;
}

public static int main(string[] args) {
    string? tmp_cfg = null;
    try {
        tmp_cfg = DirUtils.make_tmp("tempo-ui-test-XXXXXX");
        Environment.set_variable("XDG_CONFIG_HOME", tmp_cfg, true);
    } catch (Error e) {}
    Environment.set_variable("TEMPO_AUDIO_SINK", "fakesink", false);
    Environment.set_variable("GSETTINGS_BACKEND", "memory", true);
    Gst.init(ref args);
    Test.init(ref args);

    Test.add_func("/live/metronome_gstreamer_streaming", test_live_metronome_gstreamer_streaming);
    Test.add_func("/live/pattern_gstreamer_streaming", test_live_pattern_gstreamer_streaming);
    Test.add_func("/live/custom_ogg_gstreamer_decoding", test_custom_ogg_gstreamer_decoding);
    Test.add_func("/live/gtk_ui_windows_and_dialogs", test_gtk_ui_windows_and_dialogs);

    return Test.run();
}
