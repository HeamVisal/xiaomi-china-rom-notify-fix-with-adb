"""Conservative read/plan/verify operations for the two observed controls."""
import hashlib
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path

from adb_client import Error, package

GMS = 'com.google.android.gms'
KEY = 'MILLET_NO_RESTRICT_APP'
BASE = Path.home() / '.local/state/xiaomi-notify'


def entries(raw):
    if raw is None or not raw.strip():
        return []
    return [package(item.strip()) for item in raw.split(',')]


def whitelist(d):
    raw = d.shell('settings --user 0 get system ' + KEY)
    if raw == 'null':
        return None
    if any(ord(c) < 32 for c in raw):
        raise Error("Unsafe whitelist format.")
    entries(raw)
    return raw


def limiter(dump):
    states = set(re.findall(r'\bmGmsLimitEnabled\s*[:=]\s*(true|false)\b', dump))
    return states.pop() == 'true' if len(states) == 1 else None


def read(d):
    raw = whitelist(d)
    limit = limiter(d.shell('dumpsys greezer'))
    if limit is None:
        raise Error("Cannot establish GMS limiter state. No further writes.")
    return dict(raw=raw, limit=limit)


def append(raw, selected):
    old = entries(raw)
    missing = list(dict.fromkeys(package(p) for p in selected if p not in old))
    if not missing:
        return raw
    return ((raw + ', ') if old else '') + ', '.join(missing)


def directory(d):
    return BASE / (hashlib.sha256(d.serial.encode()).hexdigest() + '-0')


def lock_file(stream):
    if os.name == 'nt':
        import msvcrt
        stream.seek(0)
        msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
    else:
        import fcntl
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)


def save(d, kind, data):
    folder = directory(d)
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = folder / (datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S.%fZ') + '-' + kind + '.json')
    payload = dict(serial=d.serial, user=0, build=d.build, boot=d.boot, **data)
    encoded = json.dumps(payload, sort_keys=True).encode()
    with path.open('xb') as stream:
        stream.write(json.dumps(dict(checksum=hashlib.sha256(encoded).hexdigest(),
                                     data=payload), indent=2).encode())
        stream.flush()
        os.fsync(stream.fileno())
    if os.name != 'nt':
        fd = os.open(folder, os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    if load(d, path) != payload:
        raise Error("Backup verification failed.")
    return path


def load(d, path):
    document = json.loads(path.read_bytes())
    digest = document['checksum']
    obj = document['data']
    data = json.dumps(obj, sort_keys=True).encode()
    if (digest != hashlib.sha256(data).hexdigest() or
            (obj['serial'], obj['user'], obj['build']) != (d.serial, 0, d.build)):
        raise Error("Invalid or mismatched backup.")
    return obj


def files(d, kind):
    return sorted(directory(d).glob('*-' + kind + '.json'))


def backup(d, before, target=None, action='snapshot'):
    d.guard()
    return save(d, 'backup', dict(before=before, target=target or before, action=action))


def preferences(d, default):
    paths = files(d, 'selection')
    return [package(p) for p in load(d, paths[-1])['apps']] if paths else default


def restore_plan(d, path, current):
    """Undo this operation only. A standalone snapshot rolls back subsequent managed changes."""
    item = load(d, path)
    records = [path]
    if item['action'] == 'snapshot':
        records = [f for f in reversed(files(d, 'backup')) if f > path]
    result = current.copy()
    for source in records:
        record = load(d, source)
        old = record['before']
        new = old.copy()
        for field in ('limit', 'raw'):
            marker = source.with_suffix('.' + field)
            if marker.exists() and not marker.with_suffix('.' + field + '.failed').exists():
                new[field] = record['target'][field]
        if old == new:
            continue
        if new['limit'] != old['limit'] and result['limit'] == new['limit']:
            result['limit'] = old['limit']
        if old['raw'] == new['raw']:
            continue
        if result['raw'] == new['raw']:
            result['raw'] = old['raw']
            continue
        added = set(entries(new['raw'])) - set(entries(old['raw']))
        removed = set(entries(old['raw'])) - set(entries(new['raw']))
        raw = result['raw']
        if added.intersection(entries(raw)):
            raw = ','.join(v for v in raw.split(',') if v.strip() not in added).lstrip()
            if not raw:
                raw = None if old['raw'] is None else ''
        result['raw'] = append(raw, [p for p in entries(old['raw']) if p in removed])
    return result


def apply(d, before, target, action, report=print):
    d.guard()
    if before == target:
        return before, None
    path = backup(d, before, target, action)
    report('Backup  ' + str(path))
    state = before.copy()
    for field in ('limit', 'raw'):
        if state[field] == target[field]:
            continue
        if read(d) != state:
            raise Error("Settings changed during repair. Stopped. Review backup before restoring.")
        # Intent markers distinguish interrupted writes from steps never reached.
        marker = path.with_suffix('.' + field)
        marker.touch(exist_ok=False)
        value = target[field]
        if field == 'limit':
            d.write('dumpsys', 'greezer', 'IM', 'GMS', 'enable' if value else 'disable')
        elif value is None:
            d.write('settings', '--user', '0', 'delete', 'system', KEY)
        else:
            d.write('settings', '--user', '0', 'put', 'system', KEY, value)
        state[field] = value
        actual = read(d)
        if actual[field] == before[field]:
            path.with_suffix('.' + field + '.failed').touch(exist_ok=False)
        if actual != state:
            raise Error("Failed read-back for " + field + ". Partial changes possible. Review the backup.")
        report(('GMS limiter' if field == 'limit' else 'Stored whitelist') + '  Done (verified)')
    return state, path
