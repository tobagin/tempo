/* PatternEditorDialog.vala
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

using Gtk;
using Adw;

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/tempo/Devel/ui/pattern_editor_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/tempo/ui/pattern_editor_dialog.ui")]
#endif
public class PatternEditorDialog : Adw.Dialog {

    [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
    [GtkChild] private unowned Gtk.Button new_button;
    [GtkChild] private unowned Gtk.Button delete_button;
    [GtkChild] private unowned Gtk.Button preview_button;
    [GtkChild] private unowned Gtk.Button save_button;
    [GtkChild] private unowned Gtk.Button clear_button;
    [GtkChild] private unowned Adw.EntryRow name_entry;
    [GtkChild] private unowned Adw.EntryRow description_entry;
    [GtkChild] private unowned Adw.SpinRow length_spin;
    [GtkChild] private unowned Adw.ComboRow subdivision_row;
    [GtkChild] private unowned Gtk.Grid step_grid;

    private Tempo.PatternLibrary library;
    private Tempo.PatternEngine preview_engine;
    private int preview_bpm;

    // Original name when editing an existing user pattern (null for new/forked)
    private string? editing_user_pattern_name = null;

    // Step state per lane: key = "high:beat:sub" or "low:beat:sub" -> AccentLevel
    private HashTable<string, int> step_states = new HashTable<string, int>(str_hash, str_equal);
    private bool rebuilding_grid = false;

    public signal void pattern_saved(string pattern_name);
    public signal void pattern_deleted(string pattern_name);

    public PatternEditorDialog(
        Tempo.PatternLibrary library,
        Tempo.RhythmPattern? initial_pattern,
        int current_bpm
    ) {
        GLib.Object();
        this.library = library;
        this.preview_bpm = current_bpm;
        this.preview_engine = new Tempo.PatternEngine();
        this.preview_engine.bpm = current_bpm;

        connect_signals();

        if (initial_pattern != null) {
            load_pattern(initial_pattern);
        } else {
            start_blank_pattern();
        }
    }

    private void connect_signals() {
        new_button.clicked.connect(start_blank_pattern);
        delete_button.clicked.connect(on_delete_clicked);
        preview_button.clicked.connect(on_preview_clicked);
        save_button.clicked.connect(on_save_clicked);
        clear_button.clicked.connect(on_clear_clicked);

        length_spin.notify["value"].connect(() => {
            if (!rebuilding_grid) {
                rebuild_step_grid();
                update_preview_if_running();
            }
        });

        subdivision_row.notify["selected"].connect(() => {
            if (!rebuilding_grid) {
                rebuild_step_grid();
                update_preview_if_running();
            }
        });

        this.closed.connect(() => {
            stop_preview();
        });
    }

    private void load_pattern(Tempo.RhythmPattern pattern) {
        stop_preview();
        rebuilding_grid = true;

        bool is_builtin = library.is_built_in(pattern.name);
        if (is_builtin) {
            editing_user_pattern_name = null;
            name_entry.text = "%s (Custom)".printf(pattern.name);
            delete_button.sensitive = false;
            this.title = _("Customize Pattern");
        } else {
            editing_user_pattern_name = pattern.name;
            name_entry.text = pattern.name;
            delete_button.sensitive = true;
            this.title = _("Edit Pattern");
        }

        description_entry.text = pattern.description;
        length_spin.value = pattern.length_beats.clamp(1, 16);
        subdivision_row.selected = subdivisions_to_combo_index(pattern.subdivisions_per_beat);

        step_states.remove_all();
        foreach (var step in pattern.get_steps()) {
            string lane = (step.sound_type != null && step.sound_type.down() == "low") ? "low" : "high";
            string key = step_key(lane, step.beat, step.subdivision);
            step_states.insert(key, (int)step.accent + 1); // 1=GHOST, 2=REGULAR, 3=STRONG
        }

        rebuilding_grid = false;
        rebuild_step_grid();
    }

    private void start_blank_pattern() {
        stop_preview();
        rebuilding_grid = true;

        editing_user_pattern_name = null;
        this.title = _("New Pattern");
        name_entry.text = _("My Pattern");
        description_entry.text = "";
        length_spin.value = 4;
        subdivision_row.selected = 2; // 16ths (4 per beat)
        delete_button.sensitive = false;

        step_states.remove_all();
        // Seed beat 1 with a strong high hit so preview works right away
        step_states.insert(step_key("high", 0, 0), (int)Tempo.AccentLevel.STRONG + 1);

        rebuilding_grid = false;
        rebuild_step_grid();
    }

    private int get_subdivisions_per_beat() {
        switch (subdivision_row.selected) {
            case 0: return 2;
            case 1: return 3;
            case 2:
            default: return 4;
        }
    }

    private static uint subdivisions_to_combo_index(int subs) {
        switch (subs) {
            case 2: return 0;
            case 3: return 1;
            case 4:
            default: return 2;
        }
    }

    private static string step_key(string lane, int beat, int sub) {
        return "%s:%d:%d".printf(lane, beat, sub);
    }

    private void rebuild_step_grid() {
        // Clear existing children
        Gtk.Widget? child = step_grid.get_first_child();
        while (child != null) {
            var next = child.get_next_sibling();
            step_grid.remove(child);
            child = next;
        }

        int beats = (int)length_spin.value;
        int subs = get_subdivisions_per_beat();
        int total_cols = beats * subs;

        // Lane labels in column 0
        var beat_hdr = new Gtk.Label(_("Beat"));
        beat_hdr.add_css_class("caption");
        beat_hdr.add_css_class("dim-label");
        beat_hdr.halign = Gtk.Align.START;
        beat_hdr.margin_end = 8;
        step_grid.attach(beat_hdr, 0, 0, 1, 1);

        var high_lbl = new Gtk.Label(_("High"));
        high_lbl.add_css_class("heading");
        high_lbl.halign = Gtk.Align.START;
        high_lbl.margin_end = 8;
        step_grid.attach(high_lbl, 0, 1, 1, 1);

        var low_lbl = new Gtk.Label(_("Low"));
        low_lbl.add_css_class("heading");
        low_lbl.halign = Gtk.Align.START;
        low_lbl.margin_end = 8;
        step_grid.attach(low_lbl, 0, 2, 1, 1);

        for (int col = 0; col < total_cols; col++) {
            int beat = col / subs;
            int sub = col % subs;

            // Column header
            string hdr_text = (sub == 0) ? (beat + 1).to_string() : "·";
            var col_lbl = new Gtk.Label(hdr_text);
            col_lbl.add_css_class("caption");
            if (sub != 0) {
                col_lbl.add_css_class("dim-label");
            }
            if (sub == 0 && beat > 0) {
                col_lbl.margin_start = 6;
            }
            step_grid.attach(col_lbl, col + 1, 0, 1, 1);

            // High lane button
            var high_btn = create_step_button("high", beat, sub);
            if (sub == 0 && beat > 0) {
                high_btn.margin_start = 6;
            }
            step_grid.attach(high_btn, col + 1, 1, 1, 1);

            // Low lane button
            var low_btn = create_step_button("low", beat, sub);
            if (sub == 0 && beat > 0) {
                low_btn.margin_start = 6;
            }
            step_grid.attach(low_btn, col + 1, 2, 1, 1);
        }
    }

    private Gtk.Button create_step_button(string lane, int beat, int sub) {
        var btn = new Gtk.Button();
        btn.width_request = 34;
        btn.height_request = 34;
        btn.add_css_class("pattern-step-btn");

        string key = step_key(lane, beat, sub);
        int state = step_states.lookup(key); // 0=Off, 1=Ghost, 2=Regular, 3=Strong
        apply_step_button_style(btn, state);

        btn.clicked.connect(() => {
            int cur = step_states.lookup(key);
            // Cycle: Off (0) -> Regular (2) -> Strong (3) -> Ghost (1) -> Off (0)
            int next_state;
            switch (cur) {
                case 0: next_state = 2; break; // Regular
                case 2: next_state = 3; break; // Strong
                case 3: next_state = 1; break; // Ghost
                default: next_state = 0; break; // Off
            }

            if (next_state == 0) {
                step_states.remove(key);
            } else {
                step_states.insert(key, next_state);
            }

            apply_step_button_style(btn, next_state);
            update_preview_if_running();
        });

        return btn;
    }

    private static void apply_step_button_style(Gtk.Button btn, int state) {
        btn.remove_css_class("step-off");
        btn.remove_css_class("step-ghost");
        btn.remove_css_class("step-regular");
        btn.remove_css_class("step-strong");

        switch (state) {
            case 3: // STRONG
                btn.label = "★";
                btn.add_css_class("step-strong");
                btn.tooltip_text = _("Strong accent");
                break;
            case 2: // REGULAR
                btn.label = "●";
                btn.add_css_class("step-regular");
                btn.tooltip_text = _("Regular beat");
                break;
            case 1: // GHOST
                btn.label = "○";
                btn.add_css_class("step-ghost");
                btn.tooltip_text = _("Ghost note");
                break;
            default:
                btn.label = "·";
                btn.add_css_class("step-off");
                btn.tooltip_text = _("Rest (off)");
                break;
        }
    }

    private Tempo.RhythmPattern build_pattern_from_ui() {
        string name = name_entry.text.strip();
        string desc = description_entry.text.strip();
        int beats = (int)length_spin.value;
        int subs = get_subdivisions_per_beat();

        var pattern = new Tempo.RhythmPattern(name, desc);
        pattern.length_beats = beats;
        pattern.subdivisions_per_beat = subs;
        pattern.time_signature_numerator = int.min(beats, 4);
        pattern.time_signature_denominator = 4;

        for (int beat = 0; beat < beats; beat++) {
            for (int sub = 0; sub < subs; sub++) {
                foreach (string lane in new string[] { "high", "low" }) {
                    int state = step_states.lookup(step_key(lane, beat, sub));
                    if (state > 0) {
                        Tempo.AccentLevel accent = (Tempo.AccentLevel)(state - 1);
                        pattern.add_step(new Tempo.PatternStep(beat, sub, accent, lane));
                    }
                }
            }
        }

        return pattern;
    }

    private void on_clear_clicked() {
        step_states.remove_all();
        rebuild_step_grid();
        stop_preview();
    }

    private void on_preview_clicked() {
        if (preview_engine.is_running) {
            stop_preview();
            return;
        }

        var pattern = build_pattern_from_ui();
        if (pattern.get_step_count() == 0) {
            show_toast(_("Add at least one step to preview"));
            return;
        }

        preview_engine.bpm = preview_bpm;
        preview_engine.set_pattern(pattern);
        preview_engine.start();
        preview_button.icon_name = "media-playback-stop-symbolic";
        preview_button.tooltip_text = _("Stop Preview");
    }

    private void update_preview_if_running() {
        if (!preview_engine.is_running) {
            return;
        }
        var pattern = build_pattern_from_ui();
        if (pattern.get_step_count() == 0) {
            stop_preview();
        } else {
            preview_engine.set_pattern(pattern);
        }
    }

    private void stop_preview() {
        if (preview_engine.is_running) {
            preview_engine.stop();
        }
        preview_button.icon_name = "media-playback-start-symbolic";
        preview_button.tooltip_text = _("Preview Pattern");
    }

    private void on_save_clicked() {
        var pattern = build_pattern_from_ui();

        if (pattern.name.length == 0) {
            show_toast(_("Please enter a pattern name"));
            return;
        }

        if (pattern.get_step_count() == 0) {
            show_toast(_("Please add at least one step to the pattern"));
            return;
        }

        if (library.is_built_in(pattern.name)) {
            show_toast(_("Cannot overwrite a built-in pattern — choose a different name"));
            return;
        }

        try {
            // If renaming an existing user pattern, remove old file first
            if (editing_user_pattern_name != null && editing_user_pattern_name != pattern.name) {
                try {
                    library.delete_user_pattern(editing_user_pattern_name);
                } catch (Error e) {
                    warning("Failed to remove old pattern during rename: %s", e.message);
                }
            }

            library.save_user_pattern(pattern);
            editing_user_pattern_name = pattern.name;
            delete_button.sensitive = true;

            stop_preview();
            pattern_saved(pattern.name);
            this.close();
        } catch (Error e) {
            show_toast(_("Failed to save pattern: %s").printf(e.message));
        }
    }

    private void on_delete_clicked() {
        if (editing_user_pattern_name == null) {
            return;
        }

        string to_delete = editing_user_pattern_name;
        try {
            stop_preview();
            library.delete_user_pattern(to_delete);
            pattern_deleted(to_delete);
            this.close();
        } catch (Error e) {
            show_toast(_("Failed to delete pattern: %s").printf(e.message));
        }
    }

    private void show_toast(string message) {
        var toast = new Adw.Toast(message);
        toast.timeout = 3;
        toast_overlay.add_toast(toast);
    }
}
