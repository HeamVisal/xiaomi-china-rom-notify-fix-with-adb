"""Build an x64 Windows console executable using pip's distlib launcher."""
from importlib.metadata import distribution
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / 'xiaomi-notify-windows.exe'
ENTRY = """import os
import sys
from main import main, failure, ERRORS

if sys.version_info < (3, 10):
    input('Python 3.10 or newer required. Press Enter to close.')
    sys.exit(1)
if os.name == 'nt' and sys.stdout.isatty():
    import ctypes
    kernel = ctypes.windll.kernel32
    handle = kernel.GetStdHandle(-11)
    mode = ctypes.c_uint()
    if kernel.GetConsoleMode(handle, ctypes.byref(mode)):
        kernel.SetConsoleMode(handle, mode.value | 4)
try:
    main()
except (EOFError, KeyboardInterrupt):
    sys.exit(130)
except ERRORS as error:
    failure(error)
    if len(sys.argv) == 1:
        input('Press Enter to close.')
    sys.exit(1)
"""


def build():
    pip = distribution('pip')
    launcher = Path(pip.locate_file('pip/_vendor/distlib/t64.exe'))
    license_file = next(f for f in pip.files if str(f).endswith('/distlib/LICENSE.txt'))
    OUTPUT.write_bytes(launcher.read_bytes() + b'#!python.exe -E -s\n')
    with ZipFile(OUTPUT, 'a', compression=ZIP_DEFLATED) as archive:
        archive.writestr('__main__.py', ENTRY)
        archive.write(pip.locate_file(license_file), 'distlib-LICENSE.txt')
        for name in ('main.py', 'ui.py', 'repair.py', 'diagnostics.py',
                     'adb_client.py', 'notification_apps.py', 'apps.json'):
            archive.write(ROOT / name, name)


if __name__ == '__main__':
    build()
