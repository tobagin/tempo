#!/usr/bin/env python3
"""Exercise real XI2 touch window moves in an isolated Xorg server.

Requires Xorg with dummy and inputtest drivers, Flatpak, and org.gnome.Sdk 51.
Run without --gtk-library-dir to reproduce the unpatched runtime failure.
"""

import argparse
import ctypes as C
import os
from pathlib import Path
import select
import signal
import shlex
import socket
import struct
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET


class Valuators(C.Structure):
    _fields_ = [('unaccelerated', C.c_uint32), ('mask', C.c_uint8 * 8),
                ('values', C.c_double * 64), ('raw', C.c_double * 64)]


class Touch(C.Structure):
    _fields_ = [('length', C.c_uint32), ('type', C.c_uint32),
                ('id', C.c_uint32), ('phase', C.c_uint32), ('axes', Valuators)]


class Motion(C.Structure):
    _fields_ = [('length', C.c_uint32), ('type', C.c_uint32),
                ('absolute', C.c_uint32), ('axes', Valuators)]


class Button(C.Structure):
    _fields_ = [('length', C.c_uint32), ('type', C.c_uint32),
                ('absolute', C.c_int32), ('button', C.c_int32),
                ('pressed', C.c_uint32), ('axes', Valuators)]


class Input:
    """Xorg inputtest protocol 1.1; events go to this test server only."""

    def __init__(self, path, screen_size):
        self.width, self.height = screen_size
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.settimeout(5)
        self.socket.connect(str(path))
        self.socket.sendall(struct.pack('=IIHH', 12, 0, 1, 1))
        response = b''
        while len(response) < 12:
            chunk = self.socket.recv(12 - len(response))
            assert chunk, 'Input driver closed the connection'
            response += chunk
        assert response == struct.pack('=IIHH', 12, 0, 1, 1), response

    def send(self, event, x, y):
        event.length = C.sizeof(event)
        event.axes.mask[0] = 3
        event.axes.values[0] = x * 65535 / (self.width - 1)
        event.axes.values[1] = y * 65535 / (self.height - 1)
        self.socket.sendall(bytes(event))
        # Let GTK process the event, including a possible grab or configure.
        time.sleep(0.08)

    def touch(self, phase, x, y, touch_id=1):
        event = Touch(type=6, id=touch_id, phase=phase)
        self.send(event, x, y)

    def motion(self, x, y):
        self.send(Motion(type=2, absolute=1), x, y)

    def button(self, pressed, x, y):
        self.send(Button(type=4, absolute=1, button=1, pressed=pressed), x, y)


class Windows:
    def __init__(self, display):
        self.x = C.CDLL('libX11.so.6')
        pointer, window = C.c_void_p, C.c_ulong
        signatures = {
            'XOpenDisplay': ([C.c_char_p], pointer),
            'XDefaultRootWindow': ([pointer], window),
            'XDefaultScreen': ([pointer], C.c_int),
            'XDisplayWidth': ([pointer, C.c_int], C.c_int),
            'XDisplayHeight': ([pointer, C.c_int], C.c_int),
            'XQueryTree': ([pointer, window, C.POINTER(window), C.POINTER(window),
                           C.POINTER(C.POINTER(window)), C.POINTER(C.c_uint)], C.c_int),
            'XFetchName': ([pointer, window, C.POINTER(C.c_char_p)], C.c_int),
            'XFree': ([pointer], C.c_int),
            'XMoveWindow': ([pointer, window, C.c_int, C.c_int], C.c_int),
            'XSync': ([pointer, C.c_int], C.c_int),
            'XGetGeometry': ([pointer, window, C.POINTER(window),
                              C.POINTER(C.c_int), C.POINTER(C.c_int)] +
                             [C.POINTER(C.c_uint)] * 4, C.c_int),
            'XTranslateCoordinates': ([pointer, window, window, C.c_int, C.c_int,
                                       C.POINTER(C.c_int), C.POINTER(C.c_int),
                                       C.POINTER(window)], C.c_int),
            'XCloseDisplay': ([pointer], C.c_int),
        }
        for name, (args, result) in signatures.items():
            function = getattr(self.x, name)
            function.argtypes, function.restype = args, result
        self.display = self.x.XOpenDisplay(display.encode())
        assert self.display, 'Cannot connect to test Xorg'

    def screen_size(self):
        screen = self.x.XDefaultScreen(self.display)
        return (self.x.XDisplayWidth(self.display, screen),
                self.x.XDisplayHeight(self.display, screen))

    def find(self, title=b'Tempo touch regression'):
        def visit(parent_window):
            root, parent, count = C.c_ulong(), C.c_ulong(), C.c_uint()
            children = C.POINTER(C.c_ulong)()
            self.x.XQueryTree(self.display, parent_window, C.byref(root), C.byref(parent),
                             C.byref(children), C.byref(count))
            result = None
            for i in range(count.value):
                name = C.c_char_p()
                self.x.XFetchName(self.display, children[i], C.byref(name))
                if name.value == title or (title is None and name.value is not None):
                    sizes = [C.c_uint() for _ in range(4)]
                    x, y = C.c_int(), C.c_int()
                    self.x.XGetGeometry(self.display, children[i], C.byref(root),
                                        C.byref(x), C.byref(y),
                                        *[C.byref(size) for size in sizes])
                    if sizes[0].value >= 100:
                        result = children[i]
                if name:
                    self.x.XFree(name)
                result = result or visit(children[i])
                if result:
                    break
            self.x.XFree(children)
            return result
        return visit(self.x.XDefaultRootWindow(self.display))

    def position(self, window):
        x, y, child = C.c_int(), C.c_int(), C.c_ulong()
        self.x.XTranslateCoordinates(self.display, window,
                                     self.x.XDefaultRootWindow(self.display), 0, 0,
                                     C.byref(x), C.byref(y), C.byref(child))
        return x.value, y.value

    def move(self, window, x, y):
        self.x.XMoveWindow(self.display, window, x, y)
        self.x.XSync(self.display, 0)
        time.sleep(0.2)


def assert_position(windows, window, expected, description):
    actual = windows.position(window)
    assert all(abs(a - b) <= 2 for a, b in zip(actual, expected)), (
        f'{description}: expected {expected}, got {actual}')
    print(f'PASS: {description}: {actual}', flush=True)


def run_gestures(windows, window, touch, pointer, scale):
    windows.move(window, 120, 100)
    origin = windows.position(window)
    start = (origin[0] + 200 * scale, origin[1] + 30 * scale)
    touch.touch(18, *start)  # XI_TouchBegin
    for delta in (5, 15, 30, 50, 80, 100):
        touch.touch(19, start[0] + delta, start[1] + delta // 2)
    expected = (origin[0] + 100, origin[1] + 50)
    assert_position(windows, window, expected, 'touch follows finger')

    # A second finger must neither move the window nor end the primary drag.
    touch.touch(18, 900, 650, touch_id=2)
    touch.touch(19, 950, 700, touch_id=2)
    assert_position(windows, window, expected, 'secondary finger is ignored')
    touch.touch(20, 950, 700, touch_id=2)
    touch.touch(19, start[0] + 120, start[1] + 60)
    expected = (origin[0] + 120, origin[1] + 60)
    assert_position(windows, window, expected, 'secondary release preserves drag')
    # Release at a new point to check final positioning as well as cleanup.
    touch.touch(20, start[0] + 140, start[1] + 70)
    expected = (origin[0] + 140, origin[1] + 70)
    assert_position(windows, window, expected, 'touch release uses final position')
    pointer.motion(1000, 700)
    assert_position(windows, window, expected, 'touch release ends grab')

    start = (expected[0] + 200 * scale, expected[1] + 30 * scale)
    touch.touch(18, *start, touch_id=3)
    touch.touch(19, start[0] - 30, start[1] + 20, touch_id=3)
    touch.touch(19, start[0] - 60, start[1] + 40, touch_id=3)
    touch.touch(20, start[0] - 60, start[1] + 40, touch_id=3)
    expected = (origin[0] + 80, origin[1] + 110)
    assert_position(windows, window, expected, 'subsequent touch drag works')

    start = (expected[0] + 200 * scale, expected[1] + 30 * scale)
    pointer.motion(*start)
    pointer.button(True, *start)
    for delta in (15, 30, 60):
        pointer.motion(start[0] + delta, start[1] + delta // 2)
    pointer.button(False, start[0] + 60, start[1] + 30)
    expected = (origin[0] + 140, origin[1] + 140)
    assert_position(windows, window, expected, 'mouse dragging still works')
    pointer.motion(1000, 700)
    assert_position(windows, window, expected, 'mouse release ends grab')


PROBE = '''import gi
gi.require_version('Gtk', '4.0')
gi.require_version('Adw', '1')
from gi.repository import Gtk, Adw, GLib
Gtk.init()
Adw.init()
window = Adw.Window(title='Tempo touch regression', default_width=400, default_height=300)
toolbar = Adw.ToolbarView()
header = Adw.HeaderBar()
header.set_title_widget(Adw.WindowTitle(title='Touch regression'))
toolbar.add_top_bar(header)
toolbar.set_content(Gtk.Label(label='Drag the header'))
window.set_content(toolbar)
window.present()
print('GTK', Gtk.get_major_version(), Gtk.get_minor_version(), Gtk.get_micro_version(), flush=True)
GLib.MainLoop().run()
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--gtk-library-dir', type=Path)
    parser.add_argument('--tempo-files', type=Path,
                        help='Flatpak build files directory; test Tempo instead of the probe')
    parser.add_argument('--window-manager', type=Path,
                        help='Optional window manager executable for the private display')
    parser.add_argument('--module-path', help='Xorg module search path (dummy and inputtest)')
    parser.add_argument('--scale', type=int, choices=(1, 2), default=1)
    args = parser.parse_args()
    processes, inputs, windows = [], [], None
    with tempfile.TemporaryDirectory(prefix='tempo-touch-test-') as directory:
        folder = Path(directory)
        config = Path(__file__).with_name('x11-touch-test.conf').read_text()
        (folder / 'xorg.conf').write_text(config.replace('@TEST_DIR@', directory))
        (folder / 'probe.py').write_text(PROBE)
        with (folder / 'server.log').open('w+') as server_log, (folder / 'probe.log').open('w+') as probe_log:
            read_fd, write_fd = os.pipe()
            try:
                command = ['/usr/lib/Xorg', '-displayfd', str(write_fd), '-config',
                           str(folder / 'xorg.conf'), '-logfile', str(folder / 'Xorg.log'),
                           '-noreset', '-novtswitch', '-nolisten', 'tcp', '-ac']
                if args.module_path:
                    command += ['-modulepath', args.module_path]
                processes.append(subprocess.Popen(command, pass_fds=(write_fd,),
                                                  stdout=server_log, stderr=server_log,
                                                  start_new_session=True))
                os.close(write_fd)
                assert select.select([read_fd], [], [], 15)[0], 'Xorg startup timed out'
                number = os.read(read_fd, 32).decode().strip()
                os.close(read_fd)
                assert number.isdigit(), 'Xorg did not allocate a display'
                display = ':' + number
                if args.window_manager:
                    processes.append(subprocess.Popen(
                        [str(args.window_manager.resolve())],
                        env={**os.environ, 'DISPLAY': display, 'GDK_BACKEND': 'x11',
                             'GSETTINGS_BACKEND': 'memory', 'GIO_USE_VFS': 'local',
                             'XDG_CONFIG_HOME': directory},
                        stdout=server_log, stderr=server_log, start_new_session=True))
                    time.sleep(1)
                    assert processes[-1].poll() is None, 'Window manager exited'
                command = ['flatpak', 'run', '--user', '--share=network', '--nosocket=x11',
                           '--filesystem=' + directory, '--command=sh', 'org.gnome.Sdk//51']
                environment = ['DISPLAY=' + display, 'GDK_BACKEND=x11', 'GSK_RENDERER=cairo',
                               'GTK_A11Y=none', 'GDK_SCALE=' + str(args.scale)]
                if args.gtk_library_dir:
                    library_dir = str(args.gtk_library_dir.resolve())
                    command.insert(6, '--filesystem=' + library_dir)
                    environment.append('LD_LIBRARY_PATH=' + library_dir)
                executable = ['python3', str(folder / 'probe.py')]
                if args.tempo_files:
                    files = args.tempo_files.resolve()
                    command.insert(6, '--filesystem=' + str(files))
                    environment += ['LD_LIBRARY_PATH=' + str(files / 'lib'),
                                    'GSETTINGS_SCHEMA_DIR=' + str(files / 'share/glib-2.0/schemas'),
                                    'GSETTINGS_BACKEND=keyfile', 'XDG_CONFIG_HOME=' + directory]
                    settings = folder / 'glib-2.0/settings'
                    settings.mkdir(parents=True)
                    schema = ET.parse(next((files / 'share/glib-2.0/schemas').glob(
                        'io.github.tobagin.tempo*.gschema.xml'))).find('schema')
                    metainfo = files / ('share/metainfo/' + schema.attrib['id'] + '.metainfo.xml')
                    version = ET.parse(metainfo).find('releases/release').attrib['version']
                    section = schema.attrib['path'].strip('/')
                    (settings / 'keyfile').write_text(
                        f"[{section}]\nlast-version-shown='{version}'\n")
                    executable = ['dbus-run-session', '--', str(files / 'bin/tempo')]
                command += ['-c', shlex.join(['env', *environment, *executable])]
                processes.append(subprocess.Popen(command, stdout=probe_log, stderr=probe_log,
                                                  start_new_session=True))
                windows = Windows(display)
                deadline = time.monotonic() + 15
                window = None
                while time.monotonic() < deadline:
                    window = windows.find(None if args.tempo_files else b'Tempo touch regression')
                    if window:
                        break
                    time.sleep(0.1)
                assert window, 'GTK probe did not open a window'
                time.sleep(0.3)
                size = windows.screen_size()
                touch = Input(folder / 'touch.sock', size)
                pointer = Input(folder / 'pointer.sock', size)
                inputs.extend([touch, pointer])
                run_gestures(windows, window, touch, pointer, args.scale)
            except Exception:
                for log in (server_log, probe_log):
                    log.flush()
                    log.seek(0)
                    print(log.read()[-4000:])
                raise
            finally:
                for device in inputs:
                    device.socket.close()
                if windows:
                    windows.x.XCloseDisplay(windows.display)
                for process in reversed(processes):
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait()


if __name__ == '__main__':
    main()
