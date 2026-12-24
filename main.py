import argparse
from pathlib import Path
import json
import os
import sys
import time
from collections import Counter

from adb_client import connect, Error, Unsupported, package
from diagnostics import Scan, UNKNOWN, toggle
from notification_apps import inspect
import repair as rep
from repair import GMS
from ui import clear_screen, app_choice, profile, ask, confirm, progress, say, summary, table, title, whitelist_table


def config():
    path = Path(__file__).with_name('apps.json')
    cfg = json.loads(__loader__.get_data(str(path)))
    names = {package(p):str(label) for p,label in cfg['apps'].items()}
    return names, [package(p) for p in cfg['quick']]


def status(d, interactive, advanced=False):
    progress('Reading system services...')
    scan = Scan(d)
    info, system, extra = scan.status()
    progress('')
    clear_screen()
    title('Device status')
    table(info)
    title('Notification system')
    table(system)
    if system['GMS limiter']=='Enabled':
        say('Warning: Google Play services may be restricted after screen-off.',33)
    if system['Overall']!='Healthy configuration':
        say('Review restrictions. Use option 3 for missing stored protection or an enabled limiter.')
    say('Actual notification delivery unverified.',33)
    if advanced or (interactive and confirm('Show advanced details?')):
        names, _ = config()
        whitelist_table(scan.whitelist_rows(names))
        table(extra)


def catalog(d):
    names, quick = config()
    installed = d.installed()
    for p in installed:
        if 'jobplify' in p.lower() and p not in names:
            names[p] = 'Jobplify candidate ('+p+')'
    return names, installed, quick


def choose(packages, names):
    search = ask('Filter by name or package (Enter lists all)').lower()
    options = sorted(p for p in packages if search in (p+' '+names.get(p,'')).lower())
    for i,p in enumerate(options,1):
        say(f'[{i}] {names.get(p,"")} {p}')
    chosen = []
    for token in ask('Numbers or installed package IDs, separated by spaces (Enter cancels)').replace(',',' ').split():
        if token.isdigit() and 1<=int(token)<=len(options):
            token = options[int(token)-1]
        if package(token) not in packages:
            raise Error('Selection is not installed on this profile.')
        if token not in chosen:
            chosen.append(token)
    return chosen


def detail(row):
    labels = {'Permission': 'Notification', 'Stored': 'Whitelist'}
    table({labels.get(key, key): value for key, value in row.items()})
    if row['Profile'] != 0:
        say('This profile is read-only. Review its app settings separately on your phone.',33)
    if row['Permission']=='Blocked' or row['Channels'].startswith('Muted'):
        say('Review notification permission and individual channels on your phone.')
    if row['Enabled']=='No':
        say('Check whether you intended to disable this app.')
    if row['Stored']=='Missing' and row['Profile']==0:
        say('Use option 3 to add this app to the Xiaomi whitelist.')
    if row['Status']=='Warning':
        say('Review Autostart, battery limits and metered data settings for this app.')
    say('Log times are Unix seconds. Missing evidence is inconclusive. Delivery unverified.',33)


def real_test(d, key):
    user,p = key
    def sample(phone):
        scan = Scan(phone)
        if user:
            scan.packages[user] = phone.installed(user)
        if p not in scan.packages[user]:
            raise Error('App is no longer installed.')
        row = inspect(scan,{user:[p]})[key]
        row['Phone time'] = phone.optional('date +%s') or UNKNOWN
        return row
    before = sample(d)
    say('Baseline recorded. Disconnect USB, lock the phone and have someone send a real message. Reconnect and unlock.')
    while True:
        if ask('Enter to compare, q to cancel').lower()=='q':
            return
        try:
            other = connect()
            if other.serial!=d.serial:
                raise Error('Reconnect the original phone.')
            after = sample(other)
            break
        except Error as e:
            say(e,33)
    if not d.boot or other.boot!=d.boot or before['UID']!=after['UID']:
        raise Error('Cannot compare across reboots, unknown boot IDs or changed UIDs.')
    for field in ['Phone time','Frozen seconds','Freeze events','FCM receipt hint','Post attempt']:
        a,b = before[field],after[field]
        say(f'{field}  {a} -> {b}')
        if field=='Frozen seconds' and UNKNOWN not in (a,b):
            say(f'Additional frozen seconds: {b-a:g}' if b>=a else 'Counter reset. Inconclusive.')
        if field in ('FCM receipt hint','Post attempt') and UNKNOWN not in (a,b) and float(b)>float(a):
            say('Newer event observed.',32)
    seen = ask('Did you see the test notification while locked? [y/n/unknown]').lower()
    say({'y':'Visible delivery reported by you for this test only.', 'n':'You reported no visible notification.'}.get(seen,'Visible delivery unverified.'))


def apps(d, interactive, advanced=False):
    names,_ = config()
    progress('Reading apps and profiles...')
    scan = Scan(d)
    for user in sorted(scan.users-{0}):
        try:
            scan.packages[user] = d.installed(user)
        except Unsupported:
            say(f'Profile {user} unavailable.',33)
    for packages in scan.packages.values():
        for p in packages:
            if 'jobplify' in p.lower():
                names.setdefault(p,'Jobplify candidate '+p)
    selected = {u:[p for p in names if p in ps] for u,ps in scan.packages.items()}
    rows = inspect(scan,selected,lambda p:progress('Checking '+p))
    progress('')
    clear_screen()
    summary(rows,names)
    if advanced:
        for r in rows.values():
            detail(r)
    while interactive:
        key = app_choice(rows,names)
        if key is None:
            return
        if key == '+':
            clear_screen()
            user = 0
            if len(scan.packages)>1:
                for u in scan.packages:
                    say(f'[{u}] {profile(u)}')
                choice = ask('Profile number (Enter for Main)')
                choices = {str(u):u for u in scan.packages}
                if choice and choice not in choices:
                    say('Choose one of the listed profile numbers.',33)
                    continue
                user = choices.get(choice,0)
            rows.update(inspect(scan,{user:choose(scan.packages[user],names)}))
        else:
            user,p = key
            clear_screen()
            title(f'{names.get(p,p)} - {profile(user)}')
            detail(rows[key])
            if confirm('Run a real-message test? Press Enter to return to the app list.'):
                real_test(d,key)
                return
        clear_screen()
        summary(rows,names)


def fix(d, mode, yes=False, dry=False, interactive=False, snapshot=None):
    d.guard()
    folder = rep.directory(d)
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (folder/'lock').open('a') as lock:
        rep.lock_file(lock)
        before = rep.read(d)
        if mode=='backup':
            say('Backup saved  '+str(rep.backup(d,before)),32)
            return
        clear_screen()
        title('Preview changes' if dry else 'Notification repair')
        say(f'{d.model}  {d.serial}  {d.build}  User 0')
        if mode=='restore':
            paths = rep.files(d,'backup')
            if not paths:
                raise Error('No backups for this device.')
            path = paths[-1]
            if snapshot:
                path = next((f for f in paths if f.name==snapshot),None)
                if not path:
                    raise Error('Unknown backup filename.')
            elif interactive:
                for i,f in enumerate(paths,1):
                    say(f'[{i}] {f.name} {rep.load(d,f)["action"]}')
                index = int(ask('Backup number [latest]') or len(paths))
                if not 1<=index<=len(paths):
                    raise Error('Invalid backup number.')
                path = paths[index-1]
            say('Restore from '+path.name)
            target = rep.restore_plan(d,path,before)
            table({'Current':before['raw'],'Proposed':target['raw']})
        else:
            names,installed,quick = catalog(d)
            wanted = rep.preferences(d,quick) if mode=='fix' else list(names)
            if mode=='fix_all':
                # A substring alone cannot establish app identity.
                defined,_ = config()
                wanted = list(defined)
            if mode=='manual':
                wanted = choose(installed,names)
                if not wanted:
                    return
            if GMS not in installed:
                raise Error('Google Play services missing. Repair stopped.')
            chosen = list(dict.fromkeys([GMS]+[p for p in wanted if p in installed]))
            skipped = [names.get(p,p) for p in wanted if p not in installed]
            if mode=='fix_all' and not any('jobplify' in p.lower() for p in wanted if p in installed):
                skipped.append('Jobplify (verify ID via manual selection)')
            old = rep.entries(before['raw'])
            target = dict(raw=rep.append(before['raw'],chosen),limit=False)
            table({'Add':', '.join(p for p in chosen if p not in old) or 'None',
                   'Already stored':', '.join(p for p in chosen if p in old) or 'None',
                   'Skipped':', '.join(skipped) or 'None'})
            say('Protecting more apps may increase battery use. Verified selection becomes your Quick Repair list.',33)
        table({'GMS limiter':toggle(before['limit'])+' -> '+toggle(target['limit'])})
        if dry or not (yes or confirm('Apply this configuration?')):
            return
        try:
            _,path = rep.apply(d,before,target,mode,lambda s:say(s,32))
        except Error:
            say('Repair incomplete. Stopped at the first error.',31)
            try:
                current = rep.read(d)
                table({'GMS limiter now':toggle(current['limit']),
                       'Whitelist matches target':'Yes' if current['raw']==target['raw'] else 'No'})
            except Error:
                say('Current device state unknown. Reconnect before checking status.',33)
            raise
        if mode=='restore':
            say('Restore verified.' if path else 'Already restored.',32)
            return
        if rep.read(d)!=target:
            raise Error('Final verification failed. Check status.')

        scan = Scan(d)
        for user in scan.users - {0}:
            try:
                scan.packages[user] = d.installed(user)
            except Unsupported:
                pass
        if not set(chosen).issubset(scan.packages[0]):
            raise Error('Package list changed during repair. Recheck status.')
        rows = inspect(scan,{0:chosen})
        if any(r['Runtime']!= 'Active' for r in rows.values()):
            time.sleep(1)
            scan.g = d.optional('dumpsys greezer')
            counts = Counter(scan.packages[0].values())
            for (_,p),r in rows.items():
                if counts[r['UID']] == 1:
                    r['Runtime'] = scan.process(p,r['UID'])['Runtime']
        if rep.read(d)!=target:
            raise Error('Settings changed during runtime verification. Check status.')
        rep.save(d,'selection',dict(apps=chosen))
        pending = modified = 0
        review = []
        for (_,p),r in rows.items():
            changed = p not in old
            modified += changed
            label = 'Done' if changed else 'Already configured'
            if r['Runtime']!='Active':
                pending += 1
                label += ' / runtime '+r['Runtime']
            if r['Permission']=='Blocked' or r['Enabled']=='No' or r['Channels'].startswith('Muted'):
                review.append(names.get(p,p))
            say(names.get(p,p)+'  '+label,33 if '/' in label else 32)
        table({'Modified packages':modified,'Already configured':len(chosen)-modified,'Skipped':len(skipped),
               'Failed writes':0,'Manual review':', '.join(review) or 'None','Runtime pending':pending})
        say('Limiter disabled. Delivery unverified. Recheck after reboot or if notifications slow down.',33)


def rom_name(build):
    regions = {'CNXM': 'China', 'MIXM': 'Global', 'EUXM': 'EEA', 'INXM': 'India',
               'IDXM': 'Indonesia', 'RUXM': 'Russia', 'TWXM': 'Taiwan', 'TRXM': 'Turkey'}
    return regions.get(build[-4:].upper(), 'Unknown')


def menu():
    while True:
        try:
            clear_screen()
            title('Xiaomi Notification Manager')
            try:
                d = connect()
                table({'Device':'Xiaomi 15 Pro' if d.code=='haotian' else d.model,
                       'HyperOS':d.build.removeprefix('OS').split('.X')[0],
                       'Android': d.android, 'ROM': rom_name(d.build),
                       'Connection':'USB Connected' if d.usb else 'ADB / USB unverified'})
            except Error as e:
                say(e,33)
                say('1. Settings > About phone > Tap OS version repeatedly to enable Developer options.')
                say('2. Settings > Additional settings > Developer options > Enable USB debugging.')
                say('3. Connect one phone by USB, unlock it and allow USB debugging.')
                if input('Press Enter to rescan or type q to exit > ').strip().lower() in ('q','0'):
                    return
                continue
            for line in ['[1] Check Device Status','[2] Check Application Notifications','[3] Fix Notifications','','[0] Exit']:
                say(line)
            choice = ask('Select')
            if choice=='0':
                return
            if choice not in ('1','2','3'):
                continue
            if choice=='1':
                status(d,True)
            elif choice=='2':
                apps(d,True)
                continue
            else:
                clear_screen()
                title('Fix notifications')
                for line in ['[1] Quick Repair - Google + selected messaging apps','[2] Repair All Supported Installed Apps',
                             '[3] Select Applications Manually','[4] Restore Previous Configuration','[5] Preview Changes','[0] Back']:
                    say(line)
                option = ask('Select')
                if option not in ('1','2','3','4','5'):
                    continue
                fix(d,{'1':'fix','2':'fix_all','3':'manual','4':'restore','5':'fix'}[option],dry=option=='5',interactive=True)
        except KeyboardInterrupt:
            say('Interrupted. Check status if a write started.',33)
            continue
        except ERRORS as e:
            failure(e)
        input('Press enter to back to menu ')


ERRORS = (Error,OSError,ValueError,KeyError,TypeError)


def failure(e):
    say('Another repair is running.' if isinstance(e,BlockingIOError) else 'Failed: '+str(e),31)
    say('If a write started, check status and the saved backup before retrying.',33)


def main():
    parser = argparse.ArgumentParser(prog='xiaomi-notify-windows.exe' if os.name == 'nt' else 'xiaomi-notify-ubuntu',description='Xiaomi Notification Manager | offline USB diagnostics and reversible user 0 repairs')
    group = parser.add_mutually_exclusive_group()
    for flag,helptext in [('status','Read device status'),('apps','Scan supported installed apps'),('fix','Apply saved or default selection'),
                          ('fix-all','Apply to supported installed apps'),('backup','Save current settings locally'),('restore','Undo latest operation or restore named snapshot')]:
        group.add_argument('--'+flag,action='store_const',const=flag.replace('-','_'),dest='mode',help=helptext)
    parser.add_argument('--yes',action='store_true',help='Confirm proposed writes')
    parser.add_argument('--dry-run',action='store_true',help='Preview repair or restore without device writes')
    parser.add_argument('--advanced',action='store_true',help='Show diagnostic details')
    parser.add_argument('--snapshot',help='Backup filename for --restore')
    a = parser.parse_args()
    if a.yes and not a.mode and not a.dry_run:
        parser.error('--yes needs an operation')
    if a.snapshot and a.mode!='restore':
        parser.error('--snapshot requires --restore')
    if a.dry_run and a.mode=='backup':
        parser.error('Choose backup or preview')
    if not a.mode and not a.dry_run:
        return menu()
    d = connect()
    if a.mode in ('apps','status'):
        return (apps if a.mode=='apps' else status)(d,False,a.advanced)
    fix(d,a.mode or 'fix',a.yes,a.dry_run,snapshot=a.snapshot)


if __name__=='__main__':
    os.umask(0o077)
    try:
        main()
    except (EOFError,KeyboardInterrupt):
        say('Cancelled. Check status if a write started.',33)
        sys.exit(130)
    except ERRORS as exc:
        failure(exc)
        sys.exit(1)
