import os
import shutil
import sys
from pathlib import Path
import re
import shlex
import subprocess


class Error(Exception):
    pass


def package(name):
    if not isinstance(name, str) or not re.fullmatch(r'[A-Za-z]\w*(?:\.[A-Za-z]\w*)*', name, re.ASCII):
        raise Error("Invalid package ID. Check apps.json or your selection.")
    return name


def adb_command():
    if os.name != 'nt':
        return 'adb'
    root = Path(sys.argv[0]).resolve().parent
    for folder in (root, root / 'platform-tools', Path(os.getenv('LOCALAPPDATA', '')) / 'Android/Sdk/platform-tools'):
        candidate = folder / 'adb.exe'
        if candidate.is_file():
            return str(candidate)
    executable = shutil.which('adb.exe')
    if not executable:
        raise Error('Install Android Platform Tools or place the platform-tools folder beside the EXE.')
    return executable


def run(*args):
    try:
        result = subprocess.run([adb_command(), *args], capture_output=True, timeout=20,
                                encoding='utf8', errors='replace')
    except OSError:
        raise Error("Cannot start ADB. Check your Android Platform Tools installation.")
    except subprocess.TimeoutExpired:
        raise Error("ADB timed out. Check USB and authorization.")
    if result.returncode and (not args or args[0] == 'devices' or
                              re.search('offline|closed|device .*not found|unauthorized|transport error',
                                        result.stderr, re.I)):
        raise Error("ADB unavailable. Check the local server, USB cable and phone authorization.")
    if result.returncode or re.match(r"(?i)\s*(permission denial|securityexception|error:|can't find service|exception occurred)", result.stdout):
        raise Unsupported("Android rejected or does not support this command.")
    return result.stdout.removesuffix('\n').removesuffix('\r')


class Unsupported(Error):
    pass


def transport():
    rows = [line.split() for line in run('devices', '-l').splitlines()
            if line.strip() and not line.startswith(('List of', '*'))]
    if len(rows) != 1:
        raise Error("Connect exactly one USB device." if rows else "No phone detected. Connect USB and enable USB debugging.")
    if len(rows[0]) < 2:
        raise Error("Unrecognized ADB device listing.")
    serial, state, *info = rows[0]
    if state != 'device':
        raise Error("ADB " + state + ". Unlock the phone and authorize USB debugging. Check USB permissions.")
    if ':' in serial or serial.startswith('emulator-') or not re.fullmatch('[a-zA-Z0-9_.-]+', serial):
        raise Error("Use a physical USB device.")
    usb = any(i.startswith('usb:') for i in info)
    if not usb:
        try:
            usb = run('-d', 'get-serialno').strip() == serial
        except Unsupported:
            pass
    return serial, usb


def connect():
    return Device(*transport())


class Device:
    def __init__(self, serial, usb):
        self.serial, self.usb = serial, usb
        properties = self.shell("getprop | sed -nE '/^\\[ro\\.(product\\.(manufacturer|model|device)|miui\\.region|mi\\.os\\.version\\.incremental|build\\.version\\.(incremental|release|sdk))\\]/p'")
        self.props = dict(re.findall(r'^\[(.*?)\]: \[(.*?)\]$', properties, re.M))
        self.model = self.props.get('ro.product.model', '?')
        self.code = self.props.get('ro.product.device', '?')
        self.build = self.props.get('ro.mi.os.version.incremental') or self.props.get('ro.build.version.incremental', '?')
        self.android = self.props.get('ro.build.version.release', '?')
        self.api = self.props.get('ro.build.version.sdk', '?')
        self.boot = self.optional('cat /proc/sys/kernel/random/boot_id').strip()

    def shell(self, cmd):
        return run('-s', self.serial, 'shell', cmd)

    def optional(self, cmd):
        try:
            return self.shell(cmd)
        except Unsupported:
            return ''

    def compatible(self):
        return (self.usb and self.model == '2410DPN6CC' and self.code == 'haotian'
                and self.android == '17' and self.api == '37'
                and self.build == 'OS4.0.5.0.XOBCNXM')

    def guard(self):
        if transport() != (self.serial, True):
            raise Error("USB selection changed. Reconnect one phone.")
        if not self.compatible():
            raise Error("Writes require verified USB and the specified haotian OS4.0.5.0.XOBCNXM build.")
        if not re.fullmatch('[a-f0-9-]{36}', self.boot) or self.shell('cat /proc/sys/kernel/random/boot_id') != self.boot:
            raise Error("Boot identity unavailable or changed. Reconnect and retry.")
        if self.shell('am get-current-user').strip() != '0':
            raise Error("Switch to primary user 0 first.")

    def installed(self, user=0):
        data = self.shell(f'pm list packages -U --user {int(user)}')
        found = {package(p): int(uid) for p, uid in re.findall(r'^package:(\S+)\s+uid:(\d+)', data, re.M)
                 if int(uid)//100000 == user}
        if not found:
            raise Unsupported("Cannot resolve installed packages and profile UIDs.")
        return found

    def write(self, *args):
        self.guard()
        return self.shell(shlex.join(args))
