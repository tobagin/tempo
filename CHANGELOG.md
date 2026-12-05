# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.6.0] - 2026-12-05

### ✨ Added

- **Sample-Accurate Audio-Clock Engine**: Replaced per-beat `playbin` restarts with a continuous pre-decoded PCM audio mixer (`AudioClickMixer`), eliminating main-loop jitter, high-BPM/subdivision click cutoffs, and first-beat startup lag.
- **Rhythm Pattern Editor**: Interactive step-grid dialog to create, edit, customize, preview, and delete custom rhythm patterns with High and Low lanes and 2/3/4 subdivisions per beat.
- **Interactive Per-Beat Accents**: Clickable beat pills on the main view to cycle each beat between Strong, Regular, and Muted accents (persisted in GSettings and Presets).
- **Swing & Count-In**: Adjustable eighth-note swing feel (50% straight → 67% triplet → 75% dotted) and 1–2 bar count-in before playback starts.
- **Wider BPM Range & Tempo Markings**: Expanded tempo range to 20–300 BPM with live classical musical tempo markings (*Larghissimo* through *Prestissimo*).
- **Live Setlist Navigation**: Active song title/tempo/meter display on the main view and keyboard shortcuts (`Alt+Left`/`Alt+Right`, `PageUp`/`PageDown`) to step through setlists.
- **Scroll Wheel BPM Toggle**: Added a preference to disable scroll wheel changes to the tempo. When disabled, scrolling over BPM controls (spin box, BPM scale, pattern tempo scale) no longer changes the tempo, preventing accidental changes during performance (#16).

### 🐛 Fixed

- **Touchscreen Window Dragging**: Handle touch movement and release events in GTK's X11 window move/resize path, including ignoring secondary fingers. Bundle patched GTK 4.24.2 in both Flatpak builds while retaining GNOME 51 (#17).
- **Rhythm Pattern Loop Timing & Triplets**: Fixed loop wrap-around delay in `PatternEngine` (no longer adds a full pattern length after the last step), added per-pattern `subdivisions_per_beat` (fixing `Swing Ride` triplet feel), and properly respected per-step `high`/`low` sound types and user volume settings.
- **Hardcoded Sound Paths**: Resolved built-in sound files from `Config.DATADIR` and GResource instead of hardcoded `/app/share/tempo/sounds`, fixing native distro builds.
- **Subdivision Preferences & Toast Notifications**: Wired existing subdivision preference controls, wrapped `MainWindow` in `Adw.ToastOverlay` so toasts actually display, synced GSettings preset/setlist updates to the running engine, and cancelled debounce timers on Preferences close.
- **Pattern Visual Feedback & CSS**: Fixed beat indicator animation during rhythm pattern playback, drew subdivision ring markers when enabled, and removed an invalid GTK4 `@media` rule in `style.css`.
- **Metadata, Cleanup & Translations**: Fixed all AppStream metainfo validation warnings, removed non-functional "Keep Window on Top" toggle, unused view controller files, and stray backup files; fixed `po/POTFILES.in` and build-time schema compilation; expanded automated test suite to 6 suites.

## [1.5.4] - 2026-10-01

### 🔧 Changed

- **Flatpak Runtime**: Updated runtime and SDK to GNOME Platform 51.
- **Dependencies**: Raised minimum build dependency versions to match the GNOME 51 runtime baseline (GTK ≥ 4.24, libadwaita ≥ 1.10, GLib/GObject ≥ 2.90, GStreamer ≥ 1.28).

## [1.5.3] - 2026-06-03

### 🔧 Changed

- **Dependencies**: Raised minimum build dependency versions to match the GNOME 50 runtime baseline (GTK ≥ 4.18, libadwaita ≥ 1.9, GLib/GObject ≥ 2.84, json-glib ≥ 1.10, GStreamer ≥ 1.24).

## [1.5.2] - 2026-03-23

### 🐛 Fixed

- **Keyboard Shortcuts**: Spacebar now starts/stops the metronome immediately on launch, regardless of which widget has focus (fixes #15).

### 🔧 Changed

- **Flatpak Runtime**: Updated runtime and SDK to GNOME Platform 50.
- **Build Script**: Updated to use a shared local Flatpak repo to avoid stale build artifacts.

## [1.5.1] - 2026-01-12

### Changed

- **Metadata**: Improved summary and description for better Flathub presentation.
- **Branding**: Updated primary branding colors to distinctive Teal theme.
- **Documentation**: Simplified README, added Flathub/Ko-Fi badges, and clarified build instructions.

## [1.5.0] - 2026-01-10

### Added

- **Setlists**: Added ability to organize presets into sequences.
- **✨ New Icons**: Fresh new application icons (Thanks to @oiimrosabel).
- **Setlist Manager**: New dialog to create, rename, and manage setlists and their presets.
- **Setlist Navigation**: Quick navigation buttons (Previous/Next) in the main UI when a setlist is active.
- **Rhythm Patterns**: New patterns for practice (Son Clave, Rumba Clave, Bossa Nova, etc.).
- **Visual Modes**: Five new styles for the beat indicator (Pendulum, Bar Graph, etc.).
- **Silent Beats**: Selective muting of beats for interval training.
- **Practice Timer**: Count-up and countdown modes with auto-stop.

### Changed

- **Mobile Layout**: Adaptive UI improvements for mobile Linux devices.
- **Sound Selection**: New built-in sound types (Woodblock, Metal, Digital).
- **Preset Manager**: Redesigned for better mobile and desktop experience.

### Fixed

- **Time Signatures**: Corrected timing for different note value denominators.
- **Audio Reliability**: Improved error handling and visual-only fallback mode.
- **Security**: Added comprehensive file validation for custom sounds.

## [1.4.0] - 2025-11-03

### Added
- **Sound Type Selection**: Multiple built-in sound types: Default, Woodblock, Metal, and Digital.
- **Independent Sounds**: Independent high/low sound type selection.

### Changed
- Refined "Custom Sounds" settings section.

## [1.3.0] - 2025-10-20

### Added
- **File Validation**: MIME type and size checks for custom audio files.
- **Error Handling**: Modal alerts for audio system failures.
- **Visual-Only Mode**: Graceful degradation when audio is unavailable.

## [1.1.1] - 2025-08-16

### Changed
- Ported the entire application from Python to Vala for performance.
- Migrated to GTK4 and Libadwaita.

## [1.0.0] - 2025-01-14

### Added
- Initial release with high-precision timing and basic metronome features.
