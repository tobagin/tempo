# Touchscreen window dragging (issue #17)

Tempo 1.5.4 switched from GNOME 50 to GNOME 51 without changing the window
or header bar implementation. The failure is in GTK's emulated X11 window
move/resize path, used for touchscreen drags.

GTK's [grab refactor](https://github.com/GNOME/gtk/commit/9c28341af5) replaced
caller-selected pointer events with a mask that also selects touch events.
During a finger drag, Xorg therefore sends `XI_TouchUpdate` and `XI_TouchEnd`
instead of emulated pointer events. Both the event translator and the
move/resize handler still handle only `XI_Motion` and `XI_ButtonRelease`.
Movement stops and the grab does not end when the finger lifts. Subsequent
input can affect the unfinished drag.

The patch in `packaging/patches/gtk-x11-touch-moveresize.patch` routes those
touch events through the move/resize handler, applies their root coordinates
with the surface scale, and releases the grab on touch end. Only the
pointer-emulating finger controls the drag; secondary fingers are ignored.
Both Flatpak manifests include the same patched GTK 4.24.2 module. The
runtime and application dependency requirements remain on GNOME 51.

Remove the GTK module from both manifests once the runtime ships this fix.
Native distro builds need the fix in their system GTK; the Flatpak patch
does not modify system libraries.

## Automated regression test

`test_x11_touch_drag.py` starts a private Xorg server with dummy video and
inputtest touchscreen/pointer drivers. It sends real XI2 input through the
driver's socket and checks the window's actual position using Xlib. It
requires Python 3, Xorg with those drivers, Flatpak, and the user installation
of `org.gnome.Sdk//51`. It isolates Tempo's settings and session bus and
terminates its test processes afterward.

Build the working tree without installing it:

```sh
flatpak-builder --user --disable-rofiles-fuse _build/touch-drag packaging/io.github.tobagin.tempo.Devel.yml
python3 tests/test_x11_touch_drag.py --tempo-files _build/touch-drag/files
python3 tests/test_x11_touch_drag.py --tempo-files _build/touch-drag/files --scale 2
```

For a minimal header bar reproduction, omit `--tempo-files`. With no GTK
override the unpatched GNOME 51 SDK fails the first movement assertion.
Pass `--gtk-library-dir <build>/files/lib` to test the packaged GTK with the
minimal probe. Add `--window-manager /usr/bin/marco` to run with MATE's
window manager inside the private display. `--module-path` accepts a custom Xorg module search path if
the dummy driver is unpacked locally rather than installed.

Verified locally:

- Unpatched GNOME 51 / GTK 4.24.0 fails: a `(100, 50)` finger move produces
  no window movement. The older GNOME 50 / GTK 4.22.4 follows the same swipe.
- Patched GTK 4.24.0 passes the movement and release checks.
- Packaged GTK 4.24.1 and GTK 4.24.2 pass all eight checks at both scales 1 and 2:
  finger movement, ignoring a secondary finger, preserving the primary drag
  on secondary release, final release position, ending the touch grab,
  subsequent touch dragging, mouse movement, and ending the mouse grab.
- Tempo's actual development window passes the same checks, including under
  MATE's Marco 1.29.0 window manager at both scales. The unpatched SDK also
  fails the movement check under Marco.

## Verification on Mint MATE

The automated reproduction isolates the GTK defect. Confirm the original
report on the affected desktop before closing the issue:

1. Drag from an empty area of the header bar with one finger, slowly and quickly,
   horizontally, vertically, and diagonally. The window should follow the finger
   without jumps and stop when the finger lifts.
2. Repeat after moving the window elsewhere, and on each monitor if available.
   Verify the window does not jump back to its previous position.
3. Repeat with the mouse. Verify normal dragging still works.
4. Tap the menu and window buttons and switch tabs. Verify that these controls
   respond without starting a window drag.
5. Scroll the metronome view and adjust its tempo slider with touch. Verify that
   these gestures operate their controls without moving the window.
6. Repeat the header bar checks on Wayland if available.

Record the desktop/session, monitor scaling, Flatpak runtime commit, and result.
Compare against the released 1.5.4 build on the same machine and GNOME 51
runtime. Do not run the two builds simultaneously during the comparison.
