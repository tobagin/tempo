/**
 * Preferences dialog for the Tempo metronome application.
 * 
 * This class handles user preferences and settings for the application,
 * including audio settings, sound customization, and visual preferences.
 */

using Gtk;
using Adw;
using Gst;

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/tempo/Devel/ui/preferences_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/tempo/ui/preferences_dialog.ui")]
#endif
public class PreferencesDialog : Adw.PreferencesDialog {
    
    // UI Elements from Blueprint template - Audio Settings
    [GtkChild] private unowned Scale volume_scale;
    [GtkChild] private unowned Scale accent_volume_scale;
    [GtkChild] private unowned DropDown high_sound_type_dropdown;
    [GtkChild] private unowned DropDown low_sound_type_dropdown;
    [GtkChild] private unowned Switch custom_sounds_switch;
    [GtkChild] private unowned Adw.ActionRow high_sound_row;
    [GtkChild] private unowned Button high_sound_button;
    [GtkChild] private unowned Adw.ActionRow low_sound_row;
    [GtkChild] private unowned Button low_sound_button;

    // UI Elements - Subdivision Settings
    [GtkChild] private unowned DropDown subdivision_mode_dropdown;
    [GtkChild] private unowned Scale subdivision_volume_scale;
    [GtkChild] private unowned DropDown subdivision_sound_type_dropdown;
    [GtkChild] private unowned Switch show_subdivision_indicators_switch;
    
    // UI Elements - Behavior Settings
    [GtkChild] private unowned SpinButton tap_sensitivity_spin;
    [GtkChild] private unowned Switch start_on_launch_switch;
    [GtkChild] private unowned Switch scroll_bpm_switch;
    
    // UI Elements - Visual Settings
    [GtkChild] private unowned DropDown theme_dropdown;
    [GtkChild] private unowned Adw.ComboRow visual_mode_row;
    [GtkChild] private unowned Switch show_beat_numbers_switch;
    [GtkChild] private unowned Switch flash_on_beat_switch;
    [GtkChild] private unowned Switch downbeat_color_switch;

    // UI Elements - Practice Timer Settings
    [GtkChild] private unowned Switch timer_enabled_switch;
    [GtkChild] private unowned Switch timer_show_switch;
    [GtkChild] private unowned DropDown timer_mode_dropdown;
    [GtkChild] private unowned SpinButton countdown_duration_spin;
    [GtkChild] private unowned Switch timer_pause_with_metronome_switch;
    [GtkChild] private unowned DropDown auto_stop_mode_dropdown;
    [GtkChild] private unowned SpinButton auto_stop_value_spin;

    // UI Elements - Mute Settings
    [GtkChild] private unowned Switch mute_enabled_switch;
    [GtkChild] private unowned Adw.ComboRow mute_pattern_row;
    [GtkChild] private unowned Adw.PreferencesGroup every_nth_group;
    [GtkChild] private unowned Adw.SpinRow mute_interval_spin;
    [GtkChild] private unowned Adw.PreferencesGroup random_group;
    [GtkChild] private unowned Scale mute_percentage_scale;
    [GtkChild] private unowned Adw.PreferencesGroup specific_group;
    [GtkChild] private unowned Adw.EntryRow mute_specific_beats_entry;
    [GtkChild] private unowned Adw.PreferencesGroup progressive_group;
    [GtkChild] private unowned Scale progressive_start_scale;
    [GtkChild] private unowned Scale progressive_end_scale;
    [GtkChild] private unowned Adw.SpinRow progressive_interval_spin;

    // GSettings object for persistent storage
    private GLib.Settings settings;

    // Reference to metronome engine to check audio availability
    private MetronomeEngine? engine = null;
    
    // File paths for custom sounds
    private string? high_sound_path = null;
    private string? low_sound_path = null;

    // Debounce timers for settings changes
    private uint volume_debounce_timer = 0;
    private uint accent_volume_debounce_timer = 0;
    private uint subdivision_volume_debounce_timer = 0;
    private bool loading_settings = false;
    
    /**
     * Create a new preferences dialog.
     *
     * @param metronome_engine Optional reference to check audio availability
     */
    public PreferencesDialog(MetronomeEngine? metronome_engine = null) {
        GLib.Object();

        // Store engine reference
        this.engine = metronome_engine;

        // Initialize settings
        settings = new GLib.Settings(Config.APP_ID);

        // Load initial settings
        load_settings();

        // Connect signals
        connect_signals();

        // Listen for external settings changes
        settings.changed.connect(on_external_settings_changed);

        // Check if audio is available and disable audio settings if not
        check_audio_availability();

        // Cancel any pending debounce timers when dialog closes
        this.closed.connect(cancel_debounce_timers);
    }

    ~PreferencesDialog() {
        cancel_debounce_timers();
    }

    private void cancel_debounce_timers() {
        if (volume_debounce_timer != 0) {
            Source.remove(volume_debounce_timer);
            volume_debounce_timer = 0;
        }
        if (accent_volume_debounce_timer != 0) {
            Source.remove(accent_volume_debounce_timer);
            accent_volume_debounce_timer = 0;
        }
        if (subdivision_volume_debounce_timer != 0) {
            Source.remove(subdivision_volume_debounce_timer);
            subdivision_volume_debounce_timer = 0;
        }
        if (mute_percentage_debounce_timer != 0) {
            Source.remove(mute_percentage_debounce_timer);
            mute_percentage_debounce_timer = 0;
        }
        if (progressive_start_debounce_timer != 0) {
            Source.remove(progressive_start_debounce_timer);
            progressive_start_debounce_timer = 0;
        }
        if (progressive_end_debounce_timer != 0) {
            Source.remove(progressive_end_debounce_timer);
            progressive_end_debounce_timer = 0;
        }
    }
    
    /**
     * Present the preferences dialog with a parent window.
     */
    public new void present(Gtk.Window parent) {
        base.present(parent);
    }
    
    /**
     * Load settings from GSettings.
     */
    private void load_settings() {
        loading_settings = true;

        // Audio settings
        volume_scale.set_value(settings.get_double("click-volume"));
        accent_volume_scale.set_value(settings.get_double("accent-volume"));

        // Load sound type settings
        load_sound_type_dropdown(high_sound_type_dropdown, settings.get_string("high-sound-type"));
        load_sound_type_dropdown(low_sound_type_dropdown, settings.get_string("low-sound-type"));

        custom_sounds_switch.set_active(settings.get_boolean("use-custom-sounds"));

        // Update sound picker sensitivity based on custom sounds setting
        update_custom_sounds_sensitivity();

        // Get custom sound paths if they exist
        high_sound_path = settings.get_string("high-sound-path");
        low_sound_path = settings.get_string("low-sound-path");

        // Update button labels if custom paths are set
        if (high_sound_path != null && high_sound_path != "") {
            update_sound_button_label(high_sound_button, high_sound_path);
        }

        if (low_sound_path != null && low_sound_path != "") {
            update_sound_button_label(low_sound_button, low_sound_path);
        }

        // Load subdivision settings
        load_subdivision_mode_dropdown(settings.get_int("subdivision-mode"));
        subdivision_volume_scale.set_value(settings.get_double("subdivision-volume"));
        load_sound_type_dropdown(subdivision_sound_type_dropdown, settings.get_string("subdivision-sound-type"));
        show_subdivision_indicators_switch.set_active(settings.get_boolean("show-subdivision-indicators"));
        
        // Load behavior settings
        tap_sensitivity_spin.set_value(settings.get_int("tap-sensitivity"));
        start_on_launch_switch.set_active(settings.get_boolean("start-on-launch"));
        scroll_bpm_switch.set_active(settings.get_boolean("scroll-to-change-bpm"));
        
        // Load visual settings
        theme_dropdown.set_selected(settings.get_int("theme"));
        load_visual_mode_dropdown();
        show_beat_numbers_switch.set_active(settings.get_boolean("show-beat-numbers"));
        flash_on_beat_switch.set_active(settings.get_boolean("flash-on-beat"));
        downbeat_color_switch.set_active(settings.get_boolean("downbeat-color"));

        // Load practice timer settings
        timer_enabled_switch.set_active(settings.get_boolean("timer-enabled"));
        timer_show_switch.set_active(settings.get_boolean("timer-show-in-main-window"));
        timer_mode_dropdown.set_selected(settings.get_int("timer-mode"));
        countdown_duration_spin.set_value(settings.get_int("timer-countdown-duration"));
        timer_pause_with_metronome_switch.set_active(settings.get_boolean("timer-pause-with-metronome"));
        auto_stop_mode_dropdown.set_selected(settings.get_int("timer-auto-stop-mode"));
        auto_stop_value_spin.set_value(settings.get_int("timer-auto-stop-value"));

        // Load mute settings
        mute_enabled_switch.set_active(settings.get_boolean("mute-enabled"));
        load_mute_pattern_dropdown();
        mute_interval_spin.set_value(settings.get_int("mute-interval"));
        mute_percentage_scale.set_value(settings.get_double("mute-percentage"));
        mute_specific_beats_entry.set_text(settings.get_string("mute-specific-beats"));
        progressive_start_scale.set_value(settings.get_double("mute-progressive-start"));
        progressive_end_scale.set_value(settings.get_double("mute-progressive-end"));
        progressive_interval_spin.set_value(settings.get_int("mute-progressive-interval"));

        // Update parameter group visibility based on pattern
        update_mute_pattern_visibility();

        loading_settings = false;
    }
    
    /**
     * Connect UI signals to handlers.
     */
    private void connect_signals() {
        // Audio settings with debouncing
        volume_scale.value_changed.connect(() => {
            debounce_volume_change();
        });

        accent_volume_scale.value_changed.connect(() => {
            debounce_accent_volume_change();
        });

        // Sound type dropdowns
        high_sound_type_dropdown.notify["selected"].connect(() => {
            save_sound_type_dropdown(high_sound_type_dropdown, "high-sound-type");
        });

        low_sound_type_dropdown.notify["selected"].connect(() => {
            save_sound_type_dropdown(low_sound_type_dropdown, "low-sound-type");
        });

        custom_sounds_switch.state_set.connect((state) => {
            settings.set_boolean("use-custom-sounds", state);
            update_custom_sounds_sensitivity();
            return false; // Let the switch handle the state change
        });
        
        high_sound_button.clicked.connect(() => {
            choose_sound_file(true);
        });
        
        low_sound_button.clicked.connect(() => {
            choose_sound_file(false);
        });
        
        // Add right-click context menu for clearing sounds
        setup_sound_button_context_menu(high_sound_button, true);
        setup_sound_button_context_menu(low_sound_button, false);

        // Subdivision settings
        subdivision_mode_dropdown.notify["selected"].connect(() => {
            if (loading_settings) return;
            save_subdivision_mode_dropdown();
        });

        subdivision_volume_scale.value_changed.connect(() => {
            if (loading_settings) return;
            debounce_subdivision_volume_change();
        });

        subdivision_sound_type_dropdown.notify["selected"].connect(() => {
            if (loading_settings) return;
            save_sound_type_dropdown(subdivision_sound_type_dropdown, "subdivision-sound-type");
        });

        show_subdivision_indicators_switch.state_set.connect((state) => {
            if (!loading_settings) {
                settings.set_boolean("show-subdivision-indicators", state);
            }
            return false;
        });
        
        // Behavior settings
        tap_sensitivity_spin.value_changed.connect(() => {
            settings.set_int("tap-sensitivity", (int)tap_sensitivity_spin.get_value());
        });
        
        start_on_launch_switch.state_set.connect((state) => {
            settings.set_boolean("start-on-launch", state);
            return false;
        });

        scroll_bpm_switch.state_set.connect((state) => {
            settings.set_boolean("scroll-to-change-bpm", state);
            return false;
        });

        // Visual settings
        theme_dropdown.notify["selected"].connect(() => {
            settings.set_int("theme", (int)theme_dropdown.get_selected());
            update_theme();
        });

        visual_mode_row.notify["selected"].connect(() => {
            save_visual_mode();
        });

        show_beat_numbers_switch.state_set.connect((state) => {
            settings.set_boolean("show-beat-numbers", state);
            return false;
        });
        
        flash_on_beat_switch.state_set.connect((state) => {
            settings.set_boolean("flash-on-beat", state);
            return false;
        });
        
        downbeat_color_switch.state_set.connect((state) => {
            settings.set_boolean("downbeat-color", state);
            return false;
        });

        // Practice Timer settings
        timer_enabled_switch.state_set.connect((state) => {
            settings.set_boolean("timer-enabled", state);
            return false;
        });

        timer_show_switch.state_set.connect((state) => {
            settings.set_boolean("timer-show-in-main-window", state);
            return false;
        });

        timer_mode_dropdown.notify["selected"].connect(() => {
            settings.set_int("timer-mode", (int)timer_mode_dropdown.get_selected());
        });

        countdown_duration_spin.value_changed.connect(() => {
            settings.set_int("timer-countdown-duration", (int)countdown_duration_spin.get_value());
        });

        timer_pause_with_metronome_switch.state_set.connect((state) => {
            settings.set_boolean("timer-pause-with-metronome", state);
            return false;
        });

        auto_stop_mode_dropdown.notify["selected"].connect(() => {
            settings.set_int("timer-auto-stop-mode", (int)auto_stop_mode_dropdown.get_selected());
        });

        auto_stop_value_spin.value_changed.connect(() => {
            settings.set_int("timer-auto-stop-value", (int)auto_stop_value_spin.get_value());
        });

        // Mute settings
        mute_enabled_switch.state_set.connect((state) => {
            settings.set_boolean("mute-enabled", state);
            return false;
        });

        mute_pattern_row.notify["selected"].connect(() => {
            save_mute_pattern_type();
            update_mute_pattern_visibility();
        });

        mute_interval_spin.notify["value"].connect(() => {
            settings.set_int("mute-interval", (int)mute_interval_spin.get_value());
        });

        mute_percentage_scale.value_changed.connect(() => {
            debounce_mute_percentage_change();
        });

        mute_specific_beats_entry.notify["text"].connect(() => {
            settings.set_string("mute-specific-beats", mute_specific_beats_entry.get_text());
        });

        progressive_start_scale.value_changed.connect(() => {
            debounce_progressive_start_change();
        });

        progressive_end_scale.value_changed.connect(() => {
            debounce_progressive_end_change();
        });

        progressive_interval_spin.notify["value"].connect(() => {
            settings.set_int("mute-progressive-interval", (int)progressive_interval_spin.get_value());
        });
    }
    
    /**
     * Handle external settings changes (e.g., from another instance or gsettings command).
     */
    private void on_external_settings_changed(string key) {
        switch (key) {
            case "high-sound-type":
                load_sound_type_dropdown(high_sound_type_dropdown, settings.get_string("high-sound-type"));
                break;
            case "low-sound-type":
                load_sound_type_dropdown(low_sound_type_dropdown, settings.get_string("low-sound-type"));
                break;
            case "high-sound-path":
                high_sound_path = settings.get_string("high-sound-path");
                update_sound_button_label(high_sound_button, high_sound_path);
                update_custom_sounds_sensitivity();
                break;
            case "low-sound-path":
                low_sound_path = settings.get_string("low-sound-path");
                update_sound_button_label(low_sound_button, low_sound_path);
                update_custom_sounds_sensitivity();
                break;
            case "use-custom-sounds":
                custom_sounds_switch.set_active(settings.get_boolean("use-custom-sounds"));
                update_custom_sounds_sensitivity();
                break;
            case "subdivision-mode":
                loading_settings = true;
                load_subdivision_mode_dropdown(settings.get_int("subdivision-mode"));
                loading_settings = false;
                break;
            case "subdivision-volume":
                loading_settings = true;
                subdivision_volume_scale.set_value(settings.get_double("subdivision-volume"));
                loading_settings = false;
                break;
            case "subdivision-sound-type":
                loading_settings = true;
                load_sound_type_dropdown(subdivision_sound_type_dropdown, settings.get_string("subdivision-sound-type"));
                loading_settings = false;
                break;
            case "show-subdivision-indicators":
                loading_settings = true;
                show_subdivision_indicators_switch.set_active(settings.get_boolean("show-subdivision-indicators"));
                loading_settings = false;
                break;
        }
    }

    /**
     * Check audio system availability and disable audio settings if unavailable.
     */
    private void check_audio_availability() {
        if (engine != null && !engine.is_audio_available()) {
            // Disable all audio-related controls
            volume_scale.set_sensitive(false);
            accent_volume_scale.set_sensitive(false);
            custom_sounds_switch.set_sensitive(false);
            high_sound_row.set_sensitive(false);
            low_sound_row.set_sensitive(false);

            message("Audio system unavailable - audio settings disabled");
        }
    }
    
    /**
     * Debounce volume scale changes to prevent rapid GSettings writes.
     */
    private void debounce_volume_change() {
        if (volume_debounce_timer != 0) {
            Source.remove(volume_debounce_timer);
        }

        volume_debounce_timer = Timeout.add(100, () => {
            settings.set_double("click-volume", volume_scale.get_value());
            volume_debounce_timer = 0;
            return false;
        });
    }

    /**
     * Debounce accent volume scale changes to prevent rapid GSettings writes.
     */
    private void debounce_accent_volume_change() {
        if (accent_volume_debounce_timer != 0) {
            Source.remove(accent_volume_debounce_timer);
        }

        accent_volume_debounce_timer = Timeout.add(100, () => {
            settings.set_double("accent-volume", accent_volume_scale.get_value());
            accent_volume_debounce_timer = 0;
            return false;
        });
    }

    /**
     * Debounce subdivision volume scale changes.
     */
    private void debounce_subdivision_volume_change() {
        if (subdivision_volume_debounce_timer != 0) {
            Source.remove(subdivision_volume_debounce_timer);
        }

        subdivision_volume_debounce_timer = Timeout.add(100, () => {
            settings.set_double("subdivision-volume", subdivision_volume_scale.get_value());
            subdivision_volume_debounce_timer = 0;
            return false;
        });
    }

    private void load_subdivision_mode_dropdown(int mode_value) {
        switch (mode_value) {
            case 2: subdivision_mode_dropdown.set_selected(1); break;
            case 3: subdivision_mode_dropdown.set_selected(2); break;
            case 4: subdivision_mode_dropdown.set_selected(3); break;
            default: subdivision_mode_dropdown.set_selected(0); break;
        }
    }

    private void save_subdivision_mode_dropdown() {
        int mode_value;
        switch (subdivision_mode_dropdown.get_selected()) {
            case 1: mode_value = 2; break;
            case 2: mode_value = 3; break;
            case 3: mode_value = 4; break;
            default: mode_value = 0; break;
        }
        settings.set_int("subdivision-mode", mode_value);
    }

    /**
     * Update the sensitivity of custom sound picker rows and sound type dropdowns.
     * When custom sounds are enabled and paths are set, disable sound type dropdowns.
     */
    private void update_custom_sounds_sensitivity() {
        bool use_custom = custom_sounds_switch.get_active();
        high_sound_row.set_sensitive(use_custom);
        low_sound_row.set_sensitive(use_custom);

        // Disable sound type dropdown when custom sound is set
        bool high_custom_set = use_custom && high_sound_path != null && high_sound_path != "";
        bool low_custom_set = use_custom && low_sound_path != null && low_sound_path != "";

        high_sound_type_dropdown.set_sensitive(!high_custom_set);
        low_sound_type_dropdown.set_sensitive(!low_custom_set);
    }
    
    /**
     * Choose a custom sound file.
     *
     * @param is_high_sound Whether this is for the high (accent) sound or low sound
     */
    private void choose_sound_file(bool is_high_sound) {
        var file_dialog = new Gtk.FileDialog();

        // Set dialog title
        file_dialog.title = is_high_sound ? _("Choose High Sound") : _("Choose Low Sound");

        // Create audio file filter
        var audio_filter = new Gtk.FileFilter();
        audio_filter.name = _("Audio Files");
        audio_filter.add_mime_type("audio/wav");
        audio_filter.add_mime_type("audio/x-wav");
        audio_filter.add_mime_type("audio/ogg");
        audio_filter.add_mime_type("audio/mpeg");
        audio_filter.add_mime_type("audio/mp3");
        audio_filter.add_mime_type("audio/flac");
        audio_filter.add_mime_type("audio/x-flac");

        // Create list model for filters
        var filter_list = new GLib.ListStore(typeof(Gtk.FileFilter));
        filter_list.append(audio_filter);

        // Add "All Files" filter as fallback
        var all_filter = new Gtk.FileFilter();
        all_filter.name = _("All Files");
        all_filter.add_pattern("*");
        filter_list.append(all_filter);

        file_dialog.filters = filter_list;
        file_dialog.default_filter = audio_filter;

        // Show the dialog asynchronously
        file_dialog.open.begin(this.get_root() as Gtk.Window, null, (obj, res) => {
            try {
                var file = file_dialog.open.end(res);
                if (file != null) {
                    // Validate the selected file
                    string? error_message = validate_audio_file(file);
                    if (error_message != null) {
                        show_error_dialog(_("Invalid Audio File"), error_message);
                        return;
                    }

                    string path = file.get_path();

                    // Test if GStreamer can actually load the file before saving
                    test_and_save_sound(path, is_high_sound);
                }
            } catch (Error e) {
                // User cancelled or other error occurred
                if (!(e is GLib.IOError.CANCELLED)) {
                    show_error_dialog(_("File Selection Error"),
                        _("Failed to open file: %s").printf(e.message));
                }
            }
        });
    }

    /**
     * Validate an audio file for security and format requirements.
     *
     * @param file The GLib.File to validate
     * @return Error message if validation fails, null if valid
     */
    private string? validate_audio_file(GLib.File file) {
        try {
            string path = file.get_path();

            // Validate path length (4096 character limit)
            const int MAX_PATH_LENGTH = 4096;
            if (path.length > MAX_PATH_LENGTH) {
                return _("File path too long: %d characters exceeds %d limit").printf(
                    path.length, MAX_PATH_LENGTH
                );
            }

            // Check if file exists and is a regular file (not directory or symlink to directory)
            var file_type = file.query_file_type(FileQueryInfoFlags.NONE);
            if (file_type != FileType.REGULAR) {
                return _("Path is not a regular file");
            }

            // Query file info for size and MIME type
            FileInfo info = file.query_info("standard::size,standard::content-type",
                                           FileQueryInfoFlags.NONE);

            // Validate file size (10MB limit)
            int64 size = info.get_size();
            const int64 MAX_FILE_SIZE = 10 * 1024 * 1024; // 10MB
            if (size > MAX_FILE_SIZE) {
                return _("File too large: %s exceeds 10MB limit").printf(
                    format_size((uint64)size)
                );
            }

            // Validate MIME type against allowlist
            string? mime_type = info.get_content_type();
            if (mime_type != null) {
                string[] allowed_types = {
                    "audio/wav", "audio/x-wav", "audio/vnd.wave",
                    "audio/mpeg", "audio/mp3", "audio/x-mpeg",
                    "audio/ogg", "audio/x-vorbis+ogg", "audio/x-ogg",
                    "audio/flac", "audio/x-flac"
                };

                bool valid_format = false;
                foreach (string allowed in allowed_types) {
                    if (mime_type == allowed) {
                        valid_format = true;
                        break;
                    }
                }

                if (!valid_format) {
                    return _("Unsupported audio format: %s\nPlease use WAV, MP3, OGG, or FLAC").printf(
                        mime_type
                    );
                }
            }

            return null; // Validation passed

        } catch (Error e) {
            return _("Failed to validate file: %s").printf(e.message);
        }
    }

    /**
     * Show an error alert dialog for file validation failures.
     *
     * @param title The error title
     * @param message The error message to display
     */
    private void show_error_dialog(string title, string message) {
        var dialog = new Adw.AlertDialog(title, message);
        dialog.add_response("ok", _("OK"));
        dialog.set_response_appearance("ok", Adw.ResponseAppearance.DEFAULT);
        dialog.set_default_response("ok");
        dialog.set_close_response("ok");

        dialog.present(this);
    }
    
    /**
     * Update a sound button label with filename.
     */
    private void update_sound_button_label(Button button, string path) {
        if (path == null || path == "") {
            button.set_label(_("Choose File..."));
            return;
        }
        
        // Extract filename from path
        string filename = Path.get_basename(path);
        if (filename.length > 20) {
            filename = filename.substring(0, 17) + "...";
        }
        button.set_label(filename);
    }
    
    /**
     * Reset a custom sound to default by clearing the path.
     * Re-enables the corresponding sound type dropdown.
     */
    private void reset_custom_sound(bool is_high_sound) {
        if (is_high_sound) {
            high_sound_path = "";
            settings.set_string("high-sound-path", "");
            update_sound_button_label(high_sound_button, "");
        } else {
            low_sound_path = "";
            settings.set_string("low-sound-path", "");
            update_sound_button_label(low_sound_button, "");
        }

        // Re-enable sound type dropdown after clearing custom sound
        update_custom_sounds_sensitivity();
    }
    
    /**
     * Setup context menu for sound buttons to allow clearing custom sounds.
     */
    private void setup_sound_button_context_menu(Button button, bool is_high_sound) {
        var gesture = new Gtk.GestureClick();
        gesture.set_button(3); // Right mouse button
        
        gesture.pressed.connect((n_press, x, y) => {
            // Only show context menu if a custom sound is set
            string current_path = is_high_sound ? high_sound_path : low_sound_path;
            if (current_path != null && current_path != "") {
                show_sound_context_menu(button, is_high_sound, x, y);
            }
        });
        
        button.add_controller(gesture);
    }
    
    /**
     * Show context menu for sound button.
     */
    private void show_sound_context_menu(Button button, bool is_high_sound, double x, double y) {
        var popover = new Gtk.Popover();
        popover.set_parent(button);
        popover.set_position(Gtk.PositionType.BOTTOM);
        
        var box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        box.add_css_class("menu");
        
        var clear_button = new Gtk.Button.with_label(_("Clear Custom Sound"));
        clear_button.add_css_class("flat");
        clear_button.clicked.connect(() => {
            reset_custom_sound(is_high_sound);
            popover.popdown();
        });
        
        box.append(clear_button);
        popover.set_child(box);
        popover.popup();
    }
    
    /**
     * Test if audio file can be loaded by GStreamer and save if successful.
     *
     * @param path The file path to test and save
     * @param is_high_sound Whether this is for high (accent) or low sound
     */
    private void test_and_save_sound(string path, bool is_high_sound) {
        // Create a simple pipeline to test the sound
        try {
            var pipeline = Gst.ElementFactory.make("playbin", "test-player");
            if (pipeline == null) {
                warning("Failed to create playbin for test sound");
                show_error_dialog(_("Audio System Error"),
                    _("Failed to create audio player. The audio system may not be properly initialized."));
                return;
            }

            // Set the file URI using safe File.get_uri() method
            var file = GLib.File.new_for_path(path);
            pipeline.set("uri", file.get_uri());

            // Set a reasonable volume
            pipeline.set("volume", 0.8);

            // Track loading state
            bool load_failed = false;
            bool load_succeeded = false;

            // Listen for state change to detect loading success/failure
            Gst.Bus bus = pipeline.get_bus();
            bus.add_watch(0, (bus, message) => {
                switch (message.type) {
                    case Gst.MessageType.ERROR:
                        GLib.Error err;
                        string debug;
                        message.parse_error(out err, out debug);
                        load_failed = true;
                        pipeline.set_state(Gst.State.NULL);

                        // Show error dialog on main thread
                        string filename = Path.get_basename(path);
                        string error_msg = err.message;
                        Idle.add(() => {
                            show_error_dialog(_("Invalid Audio File"),
                                _("The file '%s' cannot be loaded.\n\nReason: %s\n\nPlease select a valid audio file (WAV, MP3, OGG, or FLAC).").printf(filename, error_msg));
                            return false;
                        });
                        warning("GStreamer error loading file: %s - %s", path, err.message);
                        return false;

                    case Gst.MessageType.STATE_CHANGED:
                        if (message.src == pipeline) {
                            Gst.State old_state, new_state, pending;
                            message.parse_state_changed(out old_state, out new_state, out pending);
                            if (new_state == Gst.State.PLAYING && !load_succeeded) {
                                load_succeeded = true;

                                // File loaded successfully! Save to settings on main thread
                                Idle.add(() => {
                                    if (is_high_sound) {
                                        high_sound_path = path;
                                        settings.set_string("high-sound-path", path);
                                        update_sound_button_label(high_sound_button, path);
                                    } else {
                                        low_sound_path = path;
                                        settings.set_string("low-sound-path", path);
                                        update_sound_button_label(low_sound_button, path);
                                    }
                                    return false;
                                });

                                // Stop after 1 second
                                Timeout.add(1000, () => {
                                    pipeline.set_state(Gst.State.NULL);
                                    return false;
                                });
                            }
                        }
                        break;
                }
                return true;
            });

            // Set a 5-second timeout for loading
            Timeout.add(5000, () => {
                if (!load_succeeded && !load_failed) {
                    load_failed = true;
                    pipeline.set_state(Gst.State.NULL);
                    string filename = Path.get_basename(path);
                    show_error_dialog(_("Audio Loading Timeout"),
                        _("The file '%s' took too long to load.\n\nThis usually means the file is corrupted or in an unsupported format.").printf(filename));
                    warning("Audio file loading timed out: %s", path);
                }
                return false;
            });

            // Start playing
            var ret = pipeline.set_state(Gst.State.PLAYING);
            if (ret == Gst.StateChangeReturn.FAILURE) {
                warning("Failed to start playing test sound: %s", path);
                string filename = Path.get_basename(path);
                show_error_dialog(_("Audio Playback Failed"),
                    _("The file '%s' could not be played.\n\nThe format may not be supported by your audio system.").printf(filename));
                return;
            }

        } catch (Error e) {
            warning("Failed to test audio file: %s", e.message);
            show_error_dialog(_("Audio Test Error"),
                _("An unexpected error occurred while testing the audio file:\n\n%s").printf(e.message));
        }
    }
    
    /**
     * Update application theme based on settings.
     */
    private void update_theme() {
        var style_manager = Adw.StyleManager.get_default();

        switch (theme_dropdown.get_selected()) {
            case 0: // Auto
                style_manager.color_scheme = Adw.ColorScheme.DEFAULT;
                break;
            case 1: // Light
                style_manager.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                break;
            case 2: // Dark
                style_manager.color_scheme = Adw.ColorScheme.FORCE_DARK;
                break;
        }
    }

    /**
     * Load sound type from settings into dropdown.
     * Maps sound type string to dropdown index.
     *
     * @param dropdown The dropdown to update
     * @param sound_type The sound type string from settings
     */
    private void load_sound_type_dropdown(DropDown dropdown, string sound_type) {
        uint index = 0;
        switch (sound_type) {
            case "default":
                index = 0;
                break;
            case "woodblock":
                index = 1;
                break;
            case "metal":
                index = 2;
                break;
            case "digital":
                index = 3;
                break;
            default:
                warning("Unknown sound type '%s', using default", sound_type);
                index = 0;
                break;
        }
        dropdown.set_selected(index);
    }

    /**
     * Save sound type from dropdown to settings.
     * Maps dropdown index to sound type string.
     *
     * @param dropdown The dropdown that changed
     * @param settings_key The GSettings key to save to
     */
    private void save_sound_type_dropdown(DropDown dropdown, string settings_key) {
        string sound_type = "default";
        switch (dropdown.get_selected()) {
            case 0:
                sound_type = "default";
                break;
            case 1:
                sound_type = "woodblock";
                break;
            case 2:
                sound_type = "metal";
                break;
            case 3:
                sound_type = "digital";
                break;
        }
        settings.set_string(settings_key, sound_type);
    }

    /**
     * Load visual mode from settings into dropdown.
     * Maps visual mode string to dropdown index.
     */
    private void load_visual_mode_dropdown() {
        uint index = 0;
        string visual_mode = settings.get_string("visual-mode");
        switch (visual_mode) {
            case "circle":
                index = 0;
                break;
            case "pendulum":
                index = 1;
                break;
            case "bar":
                index = 2;
                break;
            case "ring":
                index = 3;
                break;
            case "flash":
                index = 4;
                break;
            default:
                warning("Unknown visual mode '%s', using circle", visual_mode);
                index = 0;
                break;
        }
        visual_mode_row.set_selected(index);
    }

    /**
     * Save visual mode from dropdown to settings.
     * Maps dropdown index to visual mode string.
     */
    private void save_visual_mode() {
        string visual_mode = "circle";
        switch (visual_mode_row.get_selected()) {
            case 0:
                visual_mode = "circle";
                break;
            case 1:
                visual_mode = "pendulum";
                break;
            case 2:
                visual_mode = "bar";
                break;
            case 3:
                visual_mode = "ring";
                break;
            case 4:
                visual_mode = "flash";
                break;
        }
        settings.set_string("visual-mode", visual_mode);
    }

    /**
     * Load mute pattern dropdown from settings.
     */
    private void load_mute_pattern_dropdown() {
        string pattern_type = settings.get_string("mute-pattern-type");
        uint selected = 0;

        switch (pattern_type) {
            case "none":
                selected = 0;
                break;
            case "every-nth":
                selected = 1;
                break;
            case "random":
                selected = 2;
                break;
            case "specific":
                selected = 3;
                break;
            case "progressive":
                selected = 4;
                break;
        }

        mute_pattern_row.set_selected(selected);
    }

    /**
     * Save mute pattern type from dropdown to settings.
     */
    private void save_mute_pattern_type() {
        string pattern_type;

        switch (mute_pattern_row.get_selected()) {
            case 0:
                pattern_type = "none";
                break;
            case 1:
                pattern_type = "every-nth";
                break;
            case 2:
                pattern_type = "random";
                break;
            case 3:
                pattern_type = "specific";
                break;
            case 4:
                pattern_type = "progressive";
                break;
            default:
                pattern_type = "none";
                break;
        }

        settings.set_string("mute-pattern-type", pattern_type);
    }

    /**
     * Update visibility of pattern parameter groups based on selected pattern.
     */
    private void update_mute_pattern_visibility() {
        uint selected = mute_pattern_row.get_selected();

        // Hide all groups first
        every_nth_group.set_visible(false);
        random_group.set_visible(false);
        specific_group.set_visible(false);
        progressive_group.set_visible(false);

        // Show the appropriate group
        switch (selected) {
            case 1: // Every Nth
                every_nth_group.set_visible(true);
                break;
            case 2: // Random
                random_group.set_visible(true);
                break;
            case 3: // Specific
                specific_group.set_visible(true);
                break;
            case 4: // Progressive
                progressive_group.set_visible(true);
                break;
        }
    }

    // Debounce timers for mute settings
    private uint mute_percentage_debounce_timer = 0;
    private uint progressive_start_debounce_timer = 0;
    private uint progressive_end_debounce_timer = 0;

    /**
     * Debounce mute percentage scale changes.
     */
    private void debounce_mute_percentage_change() {
        if (mute_percentage_debounce_timer != 0) {
            Source.remove(mute_percentage_debounce_timer);
        }

        mute_percentage_debounce_timer = Timeout.add(100, () => {
            settings.set_double("mute-percentage", mute_percentage_scale.get_value());
            mute_percentage_debounce_timer = 0;
            return false;
        });
    }

    /**
     * Debounce progressive start scale changes.
     */
    private void debounce_progressive_start_change() {
        if (progressive_start_debounce_timer != 0) {
            Source.remove(progressive_start_debounce_timer);
        }

        progressive_start_debounce_timer = Timeout.add(100, () => {
            settings.set_double("mute-progressive-start", progressive_start_scale.get_value());
            progressive_start_debounce_timer = 0;
            return false;
        });
    }

    /**
     * Debounce progressive end scale changes.
     */
    private void debounce_progressive_end_change() {
        if (progressive_end_debounce_timer != 0) {
            Source.remove(progressive_end_debounce_timer);
        }

        progressive_end_debounce_timer = Timeout.add(100, () => {
            settings.set_double("mute-progressive-end", progressive_end_scale.get_value());
            progressive_end_debounce_timer = 0;
            return false;
        });
    }
}
