import os
import re
import shutil
import sys
import textwrap

TTY = sys.stdout.isatty()
COLOR = TTY and 'NO_COLOR' not in os.environ and os.getenv('TERM') != 'dumb'


def width():
    return max(20, min(100, shutil.get_terminal_size().columns - 1))


def clean(value):
    return re.sub(r'[\x00-\x1f\x7f-\x9f]', ' ', str(value)).encode(sys.stdout.encoding or 'ascii','replace').decode(sys.stdout.encoding or 'ascii')


def say(value='', color=0):
    for line in textwrap.wrap(clean(value), width()) or ['']:
        print(f'\033[{color}m{line}\033[0m' if color and COLOR else line)


def clear_screen():
    if TTY and os.getenv('TERM') != 'dumb':
        print('\033[2J\033[H', end='', flush=True)


def title(label):
    border = '=' * min(width(),60)
    say(border,36)
    say(label.upper().center(len(border)),36)
    say(border,36)


def tone(value):
    s = str(value).lower()
    if s in ('unknown', 'review'):
        return 94
    if s.startswith(('blocked','failed','failure')):
        return 31
    if any(word in s for word in ('warning','missing','inactive','pending','disconnected','unsupported','potential','skipped')):
        return 33
    if s.startswith(('have','done','allowed','ready','present','active','healthy','already','connected','installed','authorized')):
        return 32
    return 0


def colored(value, color):
    return f'\033[{color}m{value}\033[0m' if COLOR and color else value


def table(rows):
    if not rows:
        return
    align = min(max(map(len, rows))+2, width()//2)
    for label, value in rows.items():
        name = clean(label)
        if len(name)>=align:
            say(name)
            name = ''
        for line in textwrap.wrap(clean(value), width()-align) or ['']:
            print(name.ljust(align) + colored(line, tone(value)))
            name = ''


def progress(label):
    if TTY:
        print('\r'+clean(label)[:width()].ljust(width()),end='',flush=True)


def ask(prompt):
    return input(prompt + ' > ').strip()


def confirm(prompt):
    return ask(prompt+' [y/N]').lower() in ('y','yes')


def profile(user):
    return {0: 'Main', 999: 'Clone'}.get(user, str(user))


def summary(rows, names):
    title('Application notification status')
    room = width()-54
    if room>=12:
        say(f'{"No.":>3} {"Application":<{room}} Profile Notification Whitelist Runtime  Status',36)
    for n, ((user,p),r) in enumerate(rows.items(),1):
        name = clean(names.get(p,p))
        values = [r[k] for k in ('Permission','Stored','Runtime','Status')]
        if room<12 or len(name)>room:
            say(f'{n}. {name} ({profile(user)})',36)
            table(dict(zip(('Notification','Whitelist','Runtime','Status'),values)))
        else:
            number = colored(f'{n:3}', 96)
            account = colored(f'{profile(user):7}', 36 if user else 0)
            cells = [colored(value.ljust(size), tone(value))
                     for value, size in zip(values, (12, 9, 8, 0))]
            print(' '.join([number, name.ljust(room), account, *cells]))
    if not rows:
        say('No matching apps found. Use + to check another installed app.',33)
        return
    say('-'*width(),36)
    say(f'{len(rows)} app entries   '+'   '.join(f'{s}: {sum(r["Status"]==s for r in rows.values())}' for s in ('Ready','Warning','Blocked','Review')))
    say('Main = user 0. Clone = Dual Apps (999). Notification = permission to post alerts.')
    say('Whitelist = saved Xiaomi entry. Runtime = current protection from freezing.')
    say('Ready = core checks passed. Warning = possible restriction.')
    say('Blocked = app or notifications disabled. Review = incomplete evidence.')
    if all(r['Runtime']=='Unknown' for r in rows.values()):
        say('Runtime protection could not be verified for any app. This prevents a Ready result.',33)
    say('Unknown means unverified. Actual delivery requires a real message test.',33)


def app_choice(rows, names):
    keys = list(rows)
    if keys:
        example = next((i for i,key in enumerate(keys) if key == (0,'org.telegram.messenger')),0)
        user,p = keys[example]
        say(f'Enter a row number (1-{len(keys)}) to view details, or type an app name.',36)
        say(f'Example: type {example+1} and press Enter for {names.get(p,p)} ({profile(user)}).')
    say('[+] Check another installed app    [Enter] Main menu')
    while True:
        answer = ask('Your choice')
        if answer in ('', '0', '+'):
            return '+' if answer=='+' else None
        if answer.isascii() and answer.isdigit() and len(answer)<=len(str(len(keys))):
            if 1 <= int(answer) <= len(keys):
                return keys[int(answer)-1]
        else:
            matches = [(i,key) for i,key in enumerate(keys,1)
                       if answer.casefold() in (names.get(key[1],'').casefold(),key[1].casefold())]
            if len(matches)==1:
                return matches[0][1]
            if matches:
                say('Choose a profile by row number:',36)
                for i,(user,p) in matches:
                    say(f'[{i}] {names.get(p,p)} ({profile(user)})')
                continue
        if keys:
            say(f'Choose a row from 1 to {len(keys)}, type +, or press Enter to return.',33)
        else:
            say('Type + or press Enter to return.',33)


def whitelist_table(rows):
    title('Whitelist membership - user 0')
    columns = ('Xiaomi whitelist', 'Doze whitelist')
    room = min(42, width() - 34)
    if room < 20:
        for name, xiaomi, doze in rows:
            say(name, 36)
            say('Xiaomi: ' + xiaomi, tone(xiaomi))
            say('Doze: ' + doze, tone(doze))
        return
    say(f'{"Application":<{room}}  {columns[0]}  {columns[1]}', 36)
    say('-' * (room + 34), 36)
    for name, xiaomi, doze in rows:
        lines = textwrap.wrap(clean(name), room) or ['']
        for line in lines[:-1]:
            say(line)
        cells = []
        for value, size in ((xiaomi, 16), (doze, 14)):
            color = tone(value)
            cell = value.ljust(size)
            cells.append(colored(cell, color))
        print('  '.join([lines[-1].ljust(room), *cells]).rstrip())
    say('-' * (room + 34), 36)
