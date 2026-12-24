import re
from datetime import timedelta
from adb_client import Error, Unsupported, package
from repair import GMS, whitelist, entries, limiter, files, load

UNKNOWN = 'Unknown'


def match(pattern, data, default=UNKNOWN):
    hit = re.search(pattern, data, re.I | re.M)
    return hit.group(1) if hit else default


def toggle(value):
    return {True: 'Enabled', False: 'Disabled', None: UNKNOWN}[value]


# Extract only state and time fields before GCM diagnostics leave Android.
GCM = r"""dumpsys activity service com.google.android.gms/.gcm.GcmService | sed -nE '
s/^[[:space:]]*([mM]?[Cc]onnected|[Cc]onnection( [Ss]tate)?|[Ss]tate|isConnected)[[:space:]]*[:=][[:space:]]*([Cc][Oo][Nn][Nn][Ee][Cc][Tt][Ee][Dd]|[Dd][Ii][Ss][Cc][Oo][Nn][Nn][Ee][Cc][Tt][Ee][Dd]|true|false)([^[:alnum:]_].*)?$/Connected: \3/p
s/^.*([0-9]{2}:[0-9]{2}:[0-9]{2}).*[^a-zA-Z]([Dd]isconnected|[Cc]onnected|[Rr]econnect(ed|ing)?)([^a-zA-Z].*)?$/\1 \2/p
'"""


def fcm(data):
    states = re.findall(r'^\s*(?:m?connected|connection(?: state)?|state|isConnected)\s*[:=]\s*(connected|disconnected|true|false)\b', data, re.I | re.M)
    values = {v.lower() in ('true', 'connected') for v in states}
    if len(values) != 1:
        return UNKNOWN
    return 'Connected' if values.pop() else 'Disconnected'


def events(data, pattern):
    out = []
    for line in data.splitlines():
        event = re.search(pattern, line, re.I)
        stamp = re.search(r'(?:\d{2,4}[-/]\d\d(?:[-/]\d\d)?\s+)?\d\d:\d\d:\d\d(?:\.\d+)?', line)
        if event and stamp:
            out.append(stamp[0] + ' ' + event[0])
    return ', '.join(out[-4:]) or UNKNOWN


def runtime(data, p, uid, pids=(), allow_name=True):
    # Attribute only single-package or explicit UID/PID records, never a bare number.
    identity = rf'(?<![\w.]){re.escape(package(p))}(?![\w.])'
    lines = []
    for line in data.splitlines():
        ids = re.findall(r'\buid\s*[:= ]\s*(\d+)\b', line, re.I)
        if ids and set(ids) != {str(uid)}:
            continue
        named = re.search(identity, line)
        pid = match(r'\bpid\s*[:= ]\s*(\d+)\b', line)
        if not (ids or pid in pids or (allow_name and named and 0 <= uid < 100000 and not re.search(r'\buser(?:Id)?[=: ]+\s*[1-9]', line, re.I))):
            continue
        if len(set(re.findall(r'\b[a-zA-Z]\w*(?:\.[a-zA-Z]\w*)+\b', line))) > 1:
            continue
        lines.append(line)
    subset = '\n'.join(lines)
    active = frozen = seconds = UNKNOWN
    for line in lines:
        if re.search(r'\d\d:\d\d:\d\d', line):
            continue
        if re.search(r'\bNO_RESTRICT_APP\b', line):
            active = 'Inactive' if re.search(r'NO_RESTRICT_APP\s*[:=]\s*(false|0)', line) else 'Active'
        flag = match(r'\b(?:isFrozen|frozen|mFrozen)\s*[:=]\s*(true|false)\b', line)
        if flag != UNKNOWN:
            frozen = flag.lower().capitalize()
        counter = re.search(r'\b(?:total[ _]?)?(?:frozen|freeze|freezing)[ _]?(?:time|duration)\s*[:=]\s*((?:\d+(?:\.\d+)?(?:ms|[dhms])\s*)+)(?!\w)', line, re.I)
        if counter:
            seconds = sum(float(n)*{'d':86400,'h':3600,'m':60,'s':1,'ms':.001}[unit]
                          for n, unit in re.findall(r'(\d+(?:\.\d+)?)(ms|[dhms])', counter[1].lower()))
    return {'Runtime': active, 'Frozen': frozen, 'Frozen seconds': seconds,
            'Freeze events': events(subset, r'\b(?:freeze|thaw|frozen|unfreeze|thawed)\b')}


class Scan:
    def __init__(self, d):
        self.d = d
        self.g = d.optional('dumpsys greezer')
        self.limit = limiter(self.g)
        try:
            self.raw = whitelist(d)
            self.stored = entries(self.raw)
        except Error:
            self.raw = self.stored = None
        self.idle = d.optional('dumpsys deviceidle')
        self.doze = d.optional('cmd deviceidle whitelist')
        self.users = {int(u) for u in re.findall(r'UserInfo\{(\d+):', d.optional('pm list users'))}
        self.packages = {0: d.installed()}
        self.ps = d.optional('ps -A -o UID,PID,NAME')

    def process(self, p, uid, pids=()):
        unique = (self.users == set(self.packages) and
                  sum(p in packages for packages in self.packages.values()) == 1)
        return runtime(self.g, p, uid, pids, allow_name=unique)

    def membership(self, p):
        return UNKNOWN if self.stored is None else ('Present' if p in self.stored else 'Missing')

    def status(self):
        d = self.d
        battery = d.optional('dumpsys battery')
        network = d.optional("dumpsys connectivity | sed -nE 's/^.*(Active default network: *[0-9]+).*$/\\1/p; s/^.*(network\\{[0-9]+\\}).*(Transports: *[A-Z_|]+).*$/\\1 \\2/p'")
        net = match(r'Active default network:\s*(\d+)', network)
        transport = match(rf'network\{{{net}\}}.*?Transports:\s*([A-Z_|]+)', network)
        up = match(r'^(\d+)', d.optional('cat /proc/uptime'))
        info = {
            'Manufacturer': d.props.get('ro.product.manufacturer', UNKNOWN),
            'Model': d.model, 'Codename': d.code, 'HyperOS': d.build,
            'Android / API': d.android + ' / ' + d.api,
            'Region': d.props.get('ro.miui.region') or ('CN' if d.build.endswith('CNXM') else UNKNOWN),
            'Uptime': str(timedelta(seconds=int(up))) if up.isdigit() else UNKNOWN,
            'Battery %': match(r'level:\s*(\d+)', battery),
            'Charging': {'2':'Charging','3':'Discharging','4':'Not charging','5':'Full'}.get(match(r'status:\s*(\d+)', battery), UNKNOWN),
            'Network': transport, 'Users': ', '.join(map(str,sorted(self.users))) or UNKNOWN,
            'ADB': 'Authorized', 'Repair support': 'Supported' if d.compatible() else 'Unsupported or USB unverified'}
        gcm = d.optional(GCM)
        pkg = d.optional('dumpsys package ' + GMS + " | sed -n '/versionName=/p'")
        found = GMS in self.packages[0]
        for user in self.users - {0}:
            try:
                self.packages[user] = d.installed(user)
            except Unsupported:
                pass
        rt = self.process(GMS, self.packages[0].get(GMS, -1))
        saver = d.optional('settings get global low_power')
        system = {
            'Google Play services': 'Installed ' + match(r'versionName=(\S+)', pkg) if found else 'Missing',
            'FCM connection': fcm(gcm),
            'FCM events': events(gcm, r'\b(?:connected|disconnected|reconnect(?:ed|ing)?)\b'),
            'GMS limiter': toggle(self.limit),
            'Greezer': match(r'\b(?:mGreezerEnabled|greezerEnabled)\s*[:=]\s*(true|false)', self.g,
                             'Responding, state unknown' if self.g else UNKNOWN),
            'Google stored': self.membership(GMS), 'Google runtime': rt['Runtime'],
            'Google frozen': rt['Frozen'], 'Frozen seconds': rt['Frozen seconds'], 'Google events': rt['Freeze events'],
            'Battery saver': {'1':'Enabled','0':'Disabled'}.get(saver, UNKNOWN),
            'Doze state': match(r'\bmState=(\w+)', self.idle),
            'Data saver': match(r'status:\s*(enabled|disabled)', d.optional('cmd netpolicy get restrict-background')),
            'Last repair': UNKNOWN}
        for p, uid in self.packages[0].items():
            if p in ('org.telegram.messenger', 'org.telegram.messenger.web'):
                system['Telegram' + (' Direct' if p.endswith('.web') else '')] = self.membership(p) + ' / ' + self.process(p,uid)['Runtime']
        history = files(d, 'selection')
        if history and d.boot and self.stored is not None and self.limit is not None:
            last = load(d, history[-1])
            intact = not self.limit and set(last['apps']).issubset(self.stored)
            system['Last repair'] = ('Same boot' if last['boot']==d.boot else 'After reboot') + (' / stored and limiter intact' if intact else ' / settings changed')
        overall = 'Unknown'
        if not found or rt['Frozen']=='True':
            overall = 'Failure detected'
        elif self.limit or system['Google stored']=='Missing' or rt['Runtime']=='Inactive' or saver=='1' or fcm(gcm)=='Disconnected':
            overall = 'Potential restriction'
        elif self.limit is False and system['Google stored']=='Present' and rt['Runtime']=='Active' and fcm(gcm)=='Connected' and saver=='0' and rt['Frozen']=='False':
            overall = 'Healthy configuration'
        system['Overall'] = overall
        return info, system, {'Recent events': events(self.g, r'\b(?:freeze|thaw|unfreeze|thawed)\b'),
                              'Light Doze': match(r'mLightState=(\w+)', self.idle),
                              'Saver threshold': d.optional('settings get global low_power_trigger_level') or UNKNOWN}

    def whitelist_rows(self, names):
        doze = set(re.findall(
            r'(?:^|\s)(?:system-excidle|system|user),([\w.]+),\d+(?=\s|$)', self.doze))
        labels = dict(names)
        labels.setdefault('com.paypal.android.p2pmobile', 'PayPal')
        labels.setdefault('com.google.android.gsf', 'Google Services Framework')
        stored = None if self.stored is None else set(self.stored)
        packages = list(names) + sorted(((stored or set()) | doze) - names.keys())

        def membership(p, items):
            if p not in self.packages[0]:
                return 'Not Installed'
            if items is None:
                return UNKNOWN
            return 'Have' if p in items else 'Missing'

        return [(labels.get(p, p), membership(p, stored), membership(p, doze or None))
                for p in packages]
