#!/usr/bin/env python3
"""
Live-updating Claude Code agent status table.
Launched via: display-popup -EE "python3 ~/.config/tmux/claude-popup.sh"
"""
import atexit, json, os, select, signal, subprocess, glob, sys, termios, time, tty

PID_FILE  = '/tmp/claude-popup.pid'
_old_term = None

def _cleanup():
    try: os.unlink(PID_FILE)
    except: pass
    if _old_term is not None:
        try: termios.tcsetattr(sys.stdin, termios.TCSADRAIN, _old_term)
        except: pass

def run(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True)

def pid_alive(pid):
    try:
        os.kill(pid, 0); return True
    except OSError:
        return False

def pid_tty(pid):
    tty_val = run('ps', '-p', str(pid), '-o', 'tty=').stdout.strip()
    return f'/dev/{tty_val}' if tty_val and tty_val != '??' else None

def tty_session_map():
    out = run('tmux', 'list-panes', '-a', '-F', '#{pane_tty}\t#{session_name}').stdout
    m = {}
    for line in out.splitlines():
        t, _, name = line.partition('\t')
        if t and name:
            m[t] = name
    return m

def short_path(path):
    home = os.path.expanduser('~')
    path = path.rstrip('/')
    if path == home: return '~'
    if path.startswith(home + '/'): return '~' + path[len(home):]
    return path

def fmt_uptime(started_ms):
    s = int(time.time() - started_ms / 1000)
    if s < 60:   return f'{s}s'
    if s < 3600: return f'{s // 60}m{s % 60:02d}s'
    h = s // 3600; m = (s % 3600) // 60
    return f'{h}h{m:02d}m'

STATUS_LABEL    = {'busy': 'Running', 'waiting': 'Waiting'}
STATUS_PRIORITY = {'Running': 0, 'Waiting': 1, 'Idle': 2}
STATUS_COLOR    = {'Running': '\033[92m', 'Waiting': '\033[93m', 'Idle': '\033[2m'}
RESET = '\033[0m'
BOLD  = '\033[1m'
DIM   = '\033[2m'

def get_agents(tty_session):
    agents = []
    for path in sorted(glob.glob(os.path.expanduser('~/.claude/sessions/*.json'))):
        try: data = json.load(open(path))
        except: continue
        pid = data.get('pid')
        if not pid or not pid_alive(pid): continue
        t       = pid_tty(pid)
        session = tty_session.get(t, '?') if t else '?'
        status  = data.get('status', '')
        label   = STATUS_LABEL.get(status, 'Idle')
        cwd     = data.get('cwd', '')
        started = data.get('startedAt', 0)
        agents.append((STATUS_PRIORITY[label], session, label, cwd, started))
    agents.sort()
    return agents

def put(s=''):
    """Print with \\r\\n — required in raw terminal mode so lines start at column 0."""
    sys.stdout.write(s + '\r\n')
    sys.stdout.flush()

def render(agents):
    sys.stdout.write('\033[H\033[J')  # cursor home + clear screen
    sys.stdout.flush()

    if not agents:
        put()
        put(f'  {BOLD}Claude Code{RESET}  {DIM}—  no active agents{RESET}')
        put()
        put(f'  {DIM}q / Esc to close{RESET}')
        return

    rows = []
    for _, session, label, cwd, started in agents:
        rows.append((session, label, fmt_uptime(started) if started else '?', short_path(cwd)))

    w_s = max(len('Session'), max(len(r[0]) for r in rows))
    w_l = max(len('Status'),  max(len(r[1]) for r in rows))
    w_u = max(len('Uptime'),  max(len(r[2]) for r in rows))
    w_d = min(42, max(len('Directory'), max(len(r[3]) for r in rows)))
    bar  = '─' * (w_s + w_l + w_u + w_d + 6)
    noun = 'agent' if len(agents) == 1 else 'agents'

    put()
    put(f'  {BOLD}Claude Code{RESET}  {DIM}•  {len(agents)} {noun}{RESET}')
    put()
    put(f'  {DIM}{bar}{RESET}')
    put(f'  {BOLD}{"Session":<{w_s}}  {"Status":<{w_l}}  {"Uptime":<{w_u}}  {"Directory":<{w_d}}{RESET}')
    put(f'  {DIM}{bar}{RESET}')
    for session, label, uptime, d in rows:
        color = STATUS_COLOR[label]
        if len(d) > w_d: d = '…' + d[-(w_d - 1):]
        put(f'  {session:<{w_s}}  {color}{label:<{w_l}}{RESET}  {uptime:<{w_u}}  {d}')
    put(f'  {DIM}{bar}{RESET}')
    put()
    put(f'  {DIM}q / Esc to close  •  refreshes every 2s{RESET}')

def check_key():
    """Return True if q or bare Escape pressed."""
    if not sys.stdin.isatty(): return False
    if not select.select([sys.stdin], [], [], 0)[0]: return False
    ch = sys.stdin.read(1)
    if ch in ('q', 'Q'): return True
    if ch == '\x1b':
        # Drain any following bytes (arrow keys, etc.) — bare Escape has none
        time.sleep(0.05)
        if select.select([sys.stdin], [], [], 0)[0]:
            sys.stdin.read(16)
            return False
        return True
    return False

def main():
    global _old_term

    with open(PID_FILE, 'w') as f:
        f.write(str(os.getpid()))
    atexit.register(_cleanup)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

    if sys.stdin.isatty():
        _old_term = termios.tcgetattr(sys.stdin)
        tty.setraw(sys.stdin.fileno())

    try:
        while True:
            render(get_agents(tty_session_map()))
            for _ in range(20):
                time.sleep(0.1)
                if check_key():
                    sys.exit(0)
    except KeyboardInterrupt:
        sys.exit(0)

if __name__ == '__main__':
    main()
