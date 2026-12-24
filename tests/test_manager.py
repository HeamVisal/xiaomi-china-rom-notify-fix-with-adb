import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from adb_client import Error
from diagnostics import fcm, runtime
from repair import GMS, append, entries

TG = 'org.telegram.messenger'


class TestManager(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.raw = self.home/'raw'
        self.raw.write_text('com.old,  com.other ')
        self.limit = self.home/'limit'
        self.limit.write_text('true')
        self.writes = self.home/'writes'

    def cli(self,*args,keys='',code=0,**env):
        env = dict(os.environ,HOME=str(self.home),PATH=str(Path('tests').resolve())+':'+os.environ['PATH'],COLUMNS=env.pop('COLUMNS','100'),**env)
        r = subprocess.run(['./xiaomi-notify-ubuntu',*args],input=keys,text=True,capture_output=True,env=env,timeout=15)
        self.assertEqual(r.returncode,code,r.stdout+r.stderr)
        self.assertNotIn('Traceback',r.stderr)
        return r.stdout

    def test_healthy(self):
        self.limit.write_text('false')
        self.raw.write_text(GMS+', '+TG)
        self.assertIn('Healthy configuration',self.cli('--status'))
        self.cli('--fix','--yes')
        self.assertFalse(self.writes.exists())

    def test_warning(self):
        s = self.cli('--status',FCM='false')
        self.assertRegex(s,'Google stored +Missing')
        self.assertRegex(s,'GMS limiter +Enabled')
        self.assertRegex(s,'FCM connection +Disconnected')
        self.assertFalse(self.writes.exists())

    def test_profiles(self):
        s = self.cli('--apps','--advanced',PERMISSION='false',FROZEN='true')
        self.assertIn('Blocked',s)
        self.assertIn('99910555',s)
        self.assertRegex(s,'Frozen +True')
        self.assertRegex(s,'Frozen +False')
        self.assertIn('1187.0',s)

    def test_repeated_restore(self):
        original = self.raw.read_text()
        self.cli('--backup')
        self.cli('--fix','--yes')
        self.assertEqual(self.raw.read_text(),original+', '+GMS+', '+TG)
        self.cli('--fix','--yes')
        self.assertEqual(len(self.writes.read_text().splitlines()),2)
        self.cli('--restore','--yes')
        self.assertEqual(self.raw.read_text(),original)
        self.assertEqual(self.limit.read_text().strip(),'true')

    def test_preserve(self):
        self.cli('--fix-all','--yes')
        self.raw.write_text(self.raw.read_text()+', com.new')
        self.cli('--restore','--yes')
        self.assertEqual(entries(self.raw.read_text()),['com.old','com.other','com.new'])

    def test_empty(self):
        for raw in ('null',''):
            self.raw.write_text(raw)
            self.cli('--fix','--yes')
            self.cli('--restore','--yes')
            self.assertEqual(self.raw.read_text(),raw)

    def test_partial(self):
        (self.home/'fail').touch()
        self.assertIn('Failed read-back',self.cli('--fix','--yes',code=1))
        self.cli('--restore','--yes')
        self.assertEqual(self.limit.read_text().strip(),'true')

    def test_disconnect(self):
        (self.home/'unplug').touch()
        self.cli('--fix','--yes',code=1)
        self.assertEqual(len(list(self.home.rglob('*-backup.json'))),1)

    def test_guards(self):
        for env in ({'BUILD':'other'},{'STATE':'unauthorized'},{'STATE':'offline'}):
            self.cli('--fix','--yes',code=1,**env)
        self.raw.write_text('com.bad;rm')
        self.cli('--fix','--yes',code=1)
        (self.home/'multiple').touch()
        self.cli('--fix','--yes',code=1)
        self.assertFalse(self.writes.exists())

    def test_parsers(self):
        self.assertEqual(append('a.b, a.b',[TG,TG,'a.b']),'a.b, a.b, '+TG)
        for raw in ('a,,b','a b','a|b','"'):
            self.assertRaises(Error,entries,raw)
        self.assertEqual(fcm('Connected: true'),'Connected')
        self.assertEqual(fcm('12:20:30 connected'),'Unknown')
        self.assertEqual(runtime('uid=123 frozen=true',TG,456)['Frozen'],'Unknown')

    def test_menu(self):
        s = self.cli(keys='1\ny\n\n2\n2\ny\n\ny\n3\n5\n\n3\n0\n0\n')
        for phrase in ('Doze whitelist','Visible delivery reported','PREVIEW CHANGES'):
            self.assertIn(phrase,s)
        self.assertFalse(self.writes.exists())

    def test_manual(self):
        s = self.cli(keys='3\n3\nextra\n1\ny\n\n3\n2\nn\n\n3\n1\ny\n\n3\n4\n\ny\n\n0\n')
        self.assertIn('Restore verified',s)
        self.assertIn('com.example.extra',self.cli('--dry-run'))
        self.assertNotIn('com.example.extra',self.raw.read_text())

    def test_failed_write_does_not_own_later_additions(self):
        (self.home/'fail').touch()
        self.cli('--fix','--yes',code=1)
        self.raw.write_text(TG)
        self.cli('--restore','--yes')
        self.assertEqual(self.raw.read_text(),TG)

    def test_bad_snapshot(self):
        self.cli('--backup')
        next(self.home.rglob('*-backup.json')).write_text('{}')
        self.cli('--restore','--yes',code=1)
        self.assertFalse(self.writes.exists())

    def test_baseline(self):
        initial = self.raw.read_text()
        self.cli('--backup')
        path = next(self.home.rglob('*-backup.json'))
        self.cli('--fix','--yes')
        self.cli('--restore','--snapshot',path.name,'--yes')
        self.assertEqual(self.raw.read_text(),initial)

    def test_preview(self):
        self.cli('--fix-all','--yes','--dry-run')
        self.assertFalse(self.writes.exists())

    def test_metadata_filters(self):
        from diagnostics import GCM
        from notification_apps import CHANNELS, POSTS, RECEIPTS
        for cmd,example,expected in [
            (GCM,'Connected: true secret\nToken: secret\n09:15:30 disconnected secret','Connected: true\n09:15:30 disconnected'),
            (CHANNELS,'PackagePreferences: app.example (10234) importance=NONE\n NotificationChannel{mName=secret, mImportance=0, mDeleted=false}', 'app.example 10234 seen\napp.example 10234 blocked\napp.example 10234 muted'),
            (POSTS,'1777000000.123 I notification_enqueue: [10234,88,app.example,secret]','app.example 10234 1777000000.123'),
            (RECEIPTS,'1777000000.234 I GCM: Received message for app.example secret','app.example 1777000000.234')]:
            result = subprocess.run(['sh','-c',cmd.split(' | ',1)[1]],input=example+'\n',text=True,capture_output=True,check=True)
            self.assertEqual(result.stdout.strip(),expected)

    def test_narrow_screen(self):
        out = self.cli('--apps',TERM='dumb',COLUMNS='35')
        self.assertNotIn('\033',out)
        self.assertIn('Status',out)

    def test_failed_backup(self):
        (self.home/'.local').write_text('storage unavailable')
        self.cli('--fix','--yes',code=1)
        self.assertFalse(self.writes.exists())

    def test_profile_ambiguity(self):
        self.assertEqual(runtime(TG+' NO_RESTRICT_APP',TG,10555,allow_name=False)['Runtime'],'Unknown')

    def test_hostile_selection(self):
        s = self.cli(keys='3\n3\n\norg.telegram.messenger;id\n\n0\n')
        self.assertIn('Invalid package',s)
        self.assertFalse(self.writes.exists())

    def test_disconnected_restore(self):
        (self.home/'unplug').touch()
        self.cli('--fix','--yes',code=1)
        (self.home/'lost').unlink()
        (self.home/'unplug').unlink()
        self.raw.write_text(TG)
        self.cli('--restore','--yes')
        self.assertEqual(self.raw.read_text(),TG)
        self.assertEqual(self.limit.read_text().strip(),'true')

    def test_whitelist_table(self):
        from diagnostics import Scan
        scan = Scan.__new__(Scan)
        scan.packages = {0:{TG:10347,GMS:10132,'com.paypal.android.p2pmobile':10374}}
        scan.stored = [TG,'com.paypal.android.p2pmobile']
        scan.doze = ('system-excidle,'+GMS+',10132 system,'+GMS+',10132\nuser,'+TG+',10347')
        names = {GMS:'Google Play services',TG:'Telegram','com.test.absent':'Absent'}
        self.assertEqual(scan.whitelist_rows(names),[
            ('Google Play services','Missing','Have'), ('Telegram','Have','Have'),
            ('Absent','Not Installed','Not Installed'), ('PayPal','Have','Missing')])
        scan.doze = ''
        scan.stored = None
        self.assertEqual(scan.whitelist_rows(names)[0][1:],('Unknown','Unknown'))
        output = self.cli('--status','--advanced')
        self.assertRegex(output,r'Telegram +Missing +Unknown')
        self.assertRegex(output,r'Telegram Direct +Not Installed +Not Installed')

    def test_app_picker(self):
        out = self.cli(keys='2\n99\nTelegram\n3\n\n\n0\n')
        for text in ('Example: type 2','Choose a row from 1 to 3','[2] Telegram (Main)',
                     '[3] Telegram (Clone)','TELEGRAM - CLONE','[Enter] Main menu'):
            self.assertIn(text,out)
        self.assertFalse(self.writes.exists())

    def test_check_other_app(self):
        out = self.cli(keys='2\n+\n\nextra\n1\n4\n\n\n0\n')
        self.assertIn('COM.EXAMPLE.EXTRA - MAIN',out)
        self.assertFalse(self.writes.exists())
