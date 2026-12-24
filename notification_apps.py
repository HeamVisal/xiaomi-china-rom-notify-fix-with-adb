"""Batch per-package queries and reduce sensitive Android reports on the phone."""
import re
from collections import Counter
from adb_client import package
from diagnostics import UNKNOWN, match, runtime

# Only numeric metadata and package IDs leave the phone.
CHANNELS = r"""dumpsys notification | sed -nE '
/PackagePreferences:|AppSettings:/ {
  h
  s/^.*(PackagePreferences:|AppSettings:) *([A-Za-z0-9_.]+) +\(([0-9]+)\).*$/\2 \3 seen/p
  g
  s/^.*(PackagePreferences:|AppSettings:) *([A-Za-z0-9_.]+) +\(([0-9]+)\).*importance=(NONE|0)([, ].*)?$/\2 \3 blocked/p
  b
}
/^ *(Ranking Config|Zen Mode|Notification listeners|Notification List):/h
/^ *NotificationChannel\{/ {
  /mDeleted=true/b
  /mImportance=0[,}]/ {
    g
    s/^.*(PackagePreferences:|AppSettings:) *([A-Za-z0-9_.]+) +\(([0-9]+)\).*$/\2 \3 muted/p
  }
}
'"""
POSTS = r"""logcat -b events -d -t 2000 -v epoch notification_enqueue:I '*:S' | sed -nE '
s/^ *([0-9]+\.[0-9]+).*notification_enqueue: *\[([0-9]+),[0-9]+,([a-zA-Z0-9_.]+),.*$/\3 \2 \1/p'"""
RECEIPTS = r"""logcat -d -t 2000 -v epoch GCM-DMM:I GCM:I '*:S' | sed -nE '
s/^ *([0-9]+\.[0-9]+).* [Rr]eceived (message )?for ([a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+)( .*)?$/\3 \1/p'"""


def query(d, user, names):
    for start in range(0, len(names), 8):
        group = ' '.join(package(p) for p in names[start:start+8])
        result = d.optional(f'''for p in {group}; do
echo "=== $p"
dumpsys package "$p" | sed -n '/^ *User {int(user)}:/,/^ *User [0-9][0-9]*:/ {{
/^ *User {int(user)}:/p
/android.permission.POST_NOTIFICATIONS:/p
}}'
cmd appops get --user {user} "$p"
echo "BUCKET $(am get-standby-bucket --user {user} "$p")"
done''')
        blocks = re.split(r'^=== (\S+)\n', result, flags=re.M)
        yield from zip(blocks[1::2],blocks[2::2])


def op(data, key):
    return match(rf'^\s*(?:Uid mode:\s*)?{key}:\s*(\w+)', data)


def classify(row):
    if row['Permission']=='Blocked' or row['Enabled']=='No':
        return 'Blocked'
    if (row['Stored']=='Missing' or row['Runtime']=='Inactive' or row['Frozen']=='True'
        or row['Background data'].startswith('Restricted') or row['Standby'] in ('45','50')
        or row['Channels'].startswith('Muted') or any(row[k] in ('ignore','deny','foreground')
        for k in ('Background','Any background','Autostart'))):
        return 'Warning'
    if (row['Permission']=='Allowed' and row['Enabled']=='Yes' and row['Runtime']=='Active'
            and row['Frozen']=='False' and row['Stored']=='Present'):
        return 'Ready'
    return 'Review'


def inspect(scan, selected, progress=lambda x: None):
    d = scan.d
    rows = {}
    channels = d.optional(CHANNELS).splitlines()
    posts = d.optional(POSTS)
    receipts = d.optional(RECEIPTS)
    denied = d.optional('cmd netpolicy list restrict-background-blacklist')
    allowed = d.optional('cmd netpolicy list restrict-background-whitelist')
    saver = d.optional('cmd netpolicy get restrict-background')
    for user, names in selected.items():
        if not names:
            continue
        packages = scan.packages[user]
        counts = Counter(packages.values())
        disabled = set(re.findall(r'^package:(\S+)',d.optional(f'pm list packages -d --user {user}'),re.M))
        blocks = dict(query(d,user,names))
        for p in names:
            progress(p)
            uid = packages[p]
            data = blocks.get(p,'')
            pids = re.findall(rf'^\s*{uid}\s+(\d+)\s+{re.escape(p)}(?::\S+)?\s*$',scan.ps,re.M)
            tag = f'{p} {uid} '
            muted = channels.count(tag+'muted')
            perm = match(r'POST_NOTIFICATIONS: granted=(true|false)',data)
            permission = {'true':'Allowed','false':'Blocked'}.get(perm,UNKNOWN)
            if tag+'blocked' in channels or op(data,'POST_NOTIFICATION') in ('ignore','deny'):
                permission = 'Blocked'
            enabled = match(r'\benabled=(\d+)',data)
            net = UNKNOWN
            if str(uid) in denied.split():
                net = 'Restricted on metered networks'
            elif str(uid) in allowed.split():
                net = 'Data saver exception'
            elif 'disabled' in saver and 'uids' in denied.lower():
                net = 'No listed metered block'
            elif 'enabled' in saver and 'uids' in allowed.lower():
                net = 'Restricted by data saver'
            row = {'Package':p,'Profile':user,'UID':uid,'PIDs':', '.join(pids) or UNKNOWN,
                   'Installed':'Yes','Enabled':'No' if p in disabled or enabled in ('2','3','4') else 'Yes' if enabled in ('0','1') else UNKNOWN,
                   'Permission':permission,'Channels':f'Muted ({muted})' if muted else 'No zero importance seen' if tag+'seen' in channels else UNKNOWN,
                   'Background':op(data,'RUN_IN_BACKGROUND'),'Any background':op(data,'RUN_ANY_IN_BACKGROUND'),
                   'Background data':net,'Standby':match(r'^BUCKET (\d+)',data),
                   'Autostart':op(data,'(?:MIUIOP_AUTO_START|AUTO_START|AUTOSTART)'),
                   'Doze exemption':'Listed' if re.search(rf'^.*,{re.escape(p)},\d+',scan.doze,re.M) else 'Unlisted' if ',' in scan.doze else UNKNOWN,
                   'Stored':scan.membership(p) if user==0 else UNKNOWN}
            row.update(scan.process(p,uid,pids) if counts[uid]==1 else runtime('',p,uid))
            for label, log, prefix in [('Post attempt',posts,tag),('FCM receipt hint',receipts,p+' ')]:
                stamps = re.findall(rf'^{re.escape(prefix)}(\d+\.\d+)$',log,re.M)
                if label.startswith('FCM') and (not scan.users or scan.users != set(scan.packages)
                        or sum(p in ps for ps in scan.packages.values()) != 1):
                    stamps = []
                row[label] = stamps[-1] if stamps else UNKNOWN
            row['Status'] = classify(row)
            rows[user,p] = row
    return rows
