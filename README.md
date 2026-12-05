# Tempo

A modern metronome for musicians.

<div align="center">

![Tempo Application](data/screenshots/main-window.png)

<a href="https://flathub.org/en/apps/io.github.tobagin.tempo"><img src="https://flathub.org/api/badge" height="110" alt="Get it on Flathub"></a>
<a href="https://ko-fi.com/tobagin"><img src="data/kofi_button.png" height="82" alt="Support me on Ko-Fi"></a>

</div>

## 🎉 Version 1.6.0 - Sample-Accurate Audio Engine & Pattern Editor

**Tempo 1.6.0** introduces a sample-accurate continuous PCM audio engine, an interactive Rhythm Pattern Editor, clickable per-beat accents, eighth-note swing, 1–2 bar count-in, a widened 20–300 BPM range with classical tempo markings, live setlist shortcuts, and an X11 touchscreen window-dragging fix on GNOME Platform 51.

### ✨ Key Features

- **🚀 Sample-Accurate Timing**: Pre-decoded PCM click mixer on a continuous GStreamer audio stream with zero main-loop drift or high-BPM click cutoffs
- **🎛️ Interactive Per-Beat Accents**: Click any beat in the bar to cycle Strong, Regular, or Muted accents
- **🎹 Rhythm Patterns & Pattern Editor**: Built-in Cuban, Brazilian, Jazz, and Rock patterns plus an interactive step-grid editor with live preview
- **🎷 Swing & Count-In**: Adjustable eighth-note swing feel (50% straight → 67% triplet → 75% dotted) and 1–2 bar count-in
- **🎼 Wide Tempo Range**: 20–300 BPM with classical musical tempo markings (*Largo*, *Andante*, *Allegro*, *Presto*…)
- **📋 Live Setlists & Presets**: Step through songs directly from the main view with `Alt+Left`/`Alt+Right` or `PageUp`/`PageDown`
- **🎨 Visual Feedback**: 5 visual modes (Circle, Pendulum, Bar Graph, Progress Ring, Minimalist Flash) with subdivision indicators
- **🔒 Privacy Focused**: No telemetry, all data stays locally on your machine

For detailed release notes and version history, see [CHANGELOG.md](CHANGELOG.md).

## Features

### Core Features
- **Sample-Accurate Audio Engine**: Pre-decoded PCM clicks mixed into a continuous audio stream for drift-free, cut-off-free playback even at 300 BPM with 16th-note subdivisions.
- **Dynamic Tempo**: Adjust BPM from 20 to 300 with slider, stepper, or tap tempo, accompanied by classical tempo markings.
- **Time Signatures & Custom Accents**: Full meter support with clickable per-beat accents (Strong, Regular, Muted).
- **Subdivisions, Swing & Count-In**: Eighths (with 50–75% swing), triplets, sixteenths, and 1–2 bar count-in.
- **Rhythm Patterns & Editor**: Practice with built-in patterns or build custom step-grid patterns with live preview.

### User Experience
- **Adaptive Layout**: Reconfigures UI elements for optimal use on any screen size.
- **Visual Modes**: Choose from 5 different animation styles to suit your preference.
- **Shortcuts**: Comprehensive keyboard controls for efficient operation.
- **Practice Timer**: Session tracking with countdowns and auto-stop functionality.

### Privacy & Performance
- **Low-Latency Audio**: Optimized GStreamer pipeline for immediate response.
- **Resource Protection**: Intelligent limiting to ensure stability on all hardware.
- **Local Data**: Presets and setlists are stored locally in standard config paths.
- **Open Source**: Built using modern Vala and GNOME technologies.

## Building from source

```bash
# Clone the repository
git clone https://github.com/tobagin/tempo.git
cd tempo

# Build and install development version
./scripts/build.sh --dev --install
flatpak run io.github.tobagin.tempo.Devel
```

## Usage

### Basic Usage

Launch Tempo from your applications menu or run:
```bash
flatpak run io.github.tobagin.tempo
```

- **Start/Stop**: Click the play button or press `Spacebar`.
- **Adjust Tempo**: Use the slider or arrow keys (`↑`/`↓`).
- **Tap Tempo**: Press `T` repeatedly to set the tempo.

### Keyboard Shortcuts

- `Spacebar` - Start/Stop metronome
- `Escape` - Stop playback
- `T` - Tap tempo
- `↑` / `↓` (hold `Shift` for ±10) - Increase / Decrease BPM
- `Alt+←` / `Alt+→` or `PageUp` / `PageDown` - Previous / Next song in active setlist
- `Ctrl+1`–`9` - Set beats per bar
- `Ctrl+R` - Reset beat counter
- `Ctrl+,` - Open Preferences
- `Ctrl+P` - Manage Presets
- `Ctrl+?` - Show Keyboard Shortcuts
- `F1` - About Tempo



## Privacy & Security

Tempo is designed to respect your privacy:

- **Sandboxed**: Distributed as a Flatpak with minimal necessary permissions.
- **No Tracking**: No telemetry, analytics, or external data reporting.
- **Secure Handling**: Validates all custom audio files and user inputs.

## Contributing

Contributions are welcome! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

- Reporting Bugs: [GitHub Issues](https://github.com/tobagin/tempo/issues)
- Discussions: [GitHub Discussions](https://github.com/tobagin/tempo/discussions)

## License

Tempo is licensed under the [GPL-3.0-or-later](LICENSE).

## Acknowledgments

- **GTK / Libadwaita Team**: For the excellent UI toolkit.
- **GStreamer**: For the powerful multimedia framework.
- **Vala**: For the productive native language.

## Screenshots

| Metronome View | Setlists View | Patterns View |
|:---:|:---:|:---:|
| ![Main Window](data/screenshots/main-window.png) | ![Setlists](data/screenshots/setlist.png) | ![Patterns](data/screenshots/patterns.png) |

| Trainer View | Presets View | Preferences |
|:---:|:---:|:---:|
| ![Trainer](data/screenshots/trainer.png) | ![Presets](data/screenshots/presets.png) | ![Preferences](data/screenshots/preferences.png) |

| About Dialog |
|:---:|
| ![About](data/screenshots/about.png) |

---

**Tempo** - A modern metronome for musicians.
