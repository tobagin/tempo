# Vala unit tests

# 1. TapTempo tests
tap_tempo_test = executable('test_tap_tempo',
  [
    'test_tap_tempo.vala',
    join_paths(meson.project_source_root(), 'src', 'utils', 'TapTempo.vala'),
  ],
  dependencies: [glib_dep, gobject_dep],
  vala_args: ['--pkg=glib-2.0', '--pkg=gobject-2.0', '--target-glib=2.90'],
  link_args: ['-lm'],
)
test('test_tap_tempo', tap_tempo_test, timeout: 30)

# 2. MetronomeEngine & AudioClickMixer tests
if gstreamer_dep.found() and gstreamer_audio_dep.found() and gstreamer_app_dep.found()
  metronome_engine_test = executable('test_metronome_engine',
    [
      'test_metronome_engine.vala',
      join_paths(meson.project_source_root(), 'src', 'utils', 'AudioClickMixer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MetronomeEngine.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MutePattern.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PracticeTimer.vala'),
      config_vala,
    ],
    dependencies: [
      glib_dep, gobject_dep, gio_dep, gee_dep,
      gstreamer_dep, gstreamer_audio_dep, gstreamer_app_dep,
    ],
    vala_args: [
      '--pkg=glib-2.0', '--pkg=gobject-2.0', '--pkg=gio-2.0', '--pkg=gee-0.8',
      '--pkg=gstreamer-1.0', '--pkg=gstreamer-audio-1.0', '--pkg=gstreamer-app-1.0',
      '--target-glib=2.90',
    ],
    c_args: ['-DGETTEXT_PACKAGE="tempo"'],
    link_args: ['-lm'],
  )
  test('test_metronome_engine', metronome_engine_test,
    timeout: 30,
    env: {
      'TEMPO_AUDIO_SINK': 'fakesink',
      'MESON_SOURCE_ROOT': meson.project_source_root(),
    },
  )

  # 3. API Compatibility tests
  api_compat_test = executable('test_api_compatibility',
    [
      'test_api_compatibility.vala',
      join_paths(meson.project_source_root(), 'src', 'utils', 'AudioClickMixer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MetronomeEngine.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MutePattern.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PracticeTimer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'TapTempo.vala'),
      config_vala,
    ],
    dependencies: [
      glib_dep, gobject_dep, gio_dep, gee_dep,
      gstreamer_dep, gstreamer_audio_dep, gstreamer_app_dep,
    ],
    vala_args: [
      '--pkg=glib-2.0', '--pkg=gobject-2.0', '--pkg=gio-2.0', '--pkg=gee-0.8',
      '--pkg=gstreamer-1.0', '--pkg=gstreamer-audio-1.0', '--pkg=gstreamer-app-1.0',
      '--target-glib=2.90',
    ],
    c_args: ['-DGETTEXT_PACKAGE="tempo"'],
    link_args: ['-lm'],
  )
  test('test_api_compatibility', api_compat_test,
    timeout: 30,
    env: {'TEMPO_AUDIO_SINK': 'fakesink'},
  )

  # 4. PatternEngine & PatternLibrary tests
  pattern_engine_test = executable('test_pattern_engine',
    [
      'test_pattern_engine.vala',
      join_paths(meson.project_source_root(), 'src', 'utils', 'AudioClickMixer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'RhythmPattern.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PatternEngine.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PatternLibrary.vala'),
      config_vala,
    ],
    dependencies: [
      glib_dep, gobject_dep, gee_dep, json_glib_dep,
      gstreamer_dep, gstreamer_audio_dep, gstreamer_app_dep,
    ],
    vala_args: [
      '--pkg=glib-2.0', '--pkg=gobject-2.0', '--pkg=gee-0.8', '--pkg=json-glib-1.0',
      '--pkg=gstreamer-1.0', '--pkg=gstreamer-audio-1.0', '--pkg=gstreamer-app-1.0',
      '--target-glib=2.90',
    ],
    c_args: ['-DGETTEXT_PACKAGE="tempo"'],
    link_args: ['-lm'],
  )
  test('test_pattern_engine', pattern_engine_test,
    timeout: 30,
    env: {
      'TEMPO_AUDIO_SINK': 'fakesink',
      'MESON_SOURCE_ROOT': meson.project_source_root(),
    },
  )
endif

# 5. Practice features tests (TempoTrainer, MutePattern, PracticeTimer, Preset, Setlist)
practice_features_test = executable('test_practice_features',
  [
    'test_practice_features.vala',
    join_paths(meson.project_source_root(), 'src', 'utils', 'TempoTrainer.vala'),
    join_paths(meson.project_source_root(), 'src', 'utils', 'MutePattern.vala'),
    join_paths(meson.project_source_root(), 'src', 'utils', 'PracticeTimer.vala'),
    join_paths(meson.project_source_root(), 'src', 'utils', 'Preset.vala'),
    join_paths(meson.project_source_root(), 'src', 'utils', 'PresetManager.vala'),
    join_paths(meson.project_source_root(), 'src', 'utils', 'Setlist.vala'),
    join_paths(meson.project_source_root(), 'src', 'utils', 'SetlistManager.vala'),
    config_vala,
  ],
  dependencies: [glib_dep, gobject_dep, gee_dep, json_glib_dep],
  vala_args: [
    '--pkg=glib-2.0', '--pkg=gobject-2.0', '--pkg=gee-0.8', '--pkg=json-glib-1.0',
    '--target-glib=2.90',
  ],
  c_args: ['-DGETTEXT_PACKAGE="tempo"'],
  link_args: ['-lm'],
)
test('test_practice_features', practice_features_test, timeout: 30)

# 6. Live GStreamer streaming, OGG decoding, and GTK/Adwaita UI smoke tests
if gstreamer_dep.found() and gstreamer_audio_dep.found() and gstreamer_app_dep.found()
  live_audio_ui_test = executable('test_live_audio_and_ui',
    [
      'test_live_audio_and_ui.vala',
      join_paths(meson.project_source_root(), 'src', 'windows', 'MainWindow.vala'),
      join_paths(meson.project_source_root(), 'src', 'dialogs', 'PreferencesDialog.vala'),
      join_paths(meson.project_source_root(), 'src', 'dialogs', 'KeyboardShortcutsDialog.vala'),
      join_paths(meson.project_source_root(), 'src', 'dialogs', 'PresetManagerDialog.vala'),
      join_paths(meson.project_source_root(), 'src', 'dialogs', 'SetlistManagerDialog.vala'),
      join_paths(meson.project_source_root(), 'src', 'dialogs', 'PatternEditorDialog.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'AudioClickMixer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MetronomeEngine.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'TapTempo.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PracticeTimer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'TempoTrainer.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'Preset.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PresetManager.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MutePattern.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'MutePatternFactory.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'VisualMode.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'RhythmPattern.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PatternLibrary.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'PatternEngine.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'Setlist.vala'),
      join_paths(meson.project_source_root(), 'src', 'utils', 'SetlistManager.vala'),
      config_vala,
      gresource_h,
    ],
    dependencies: [
      gtk4_dep, adw_dep, glib_dep, gobject_dep, gio_dep,
      json_glib_dep, gee_dep,
      gstreamer_dep, gstreamer_audio_dep, gstreamer_app_dep,
    ],
    vala_args: [
      '--pkg=gtk4', '--pkg=libadwaita-1', '--pkg=glib-2.0', '--pkg=gobject-2.0',
      '--pkg=gio-2.0', '--pkg=json-glib-1.0', '--pkg=gee-0.8',
      '--pkg=gstreamer-1.0', '--pkg=gstreamer-audio-1.0', '--pkg=gstreamer-app-1.0',
      '--target-glib=2.90',
    ] + (development ? ['--define=DEVELOPMENT'] : []),
    c_args: ['-DGETTEXT_PACKAGE="tempo"'],
    link_args: ['-lm'],
  )
  test('test_live_audio_and_ui', live_audio_ui_test,
    timeout: 30,
    env: {
      'TEMPO_AUDIO_SINK': 'fakesink',
      'GSETTINGS_BACKEND': 'memory',
      'GSETTINGS_SCHEMA_DIR': join_paths(meson.project_build_root(), 'data'),
      'MESON_SOURCE_ROOT': meson.project_source_root(),
    },
  )
endif
