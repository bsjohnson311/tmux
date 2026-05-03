#!/usr/bin/env python3
"""
Reads ~/.claude/sessions/*.json, maps each live Claude process to its tmux
session/window/pane via PID → TTY, then sets:
  @claude_status      on each session  (combined summary, collapsed view)
  @claude_win_status  on each window   (combined summary, window-level view)
  @claude_pane_status on each pane     (single agent, pane-level view)
"""
import json, os, subprocess, glob, time

def run(*cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)

def pane_maps():
    """Returns (tty→sid, tty→wid, tty→pane_id, all sids, all wids, all pane_ids)."""
    out = run('tmux', 'list-panes', '-a',
              '-F', '#{pane_tty}\t#{session_id}\t#{window_id}\t#{pane_id}').stdout
    tty_sid = {}; tty_wid = {}; tty_pan = {}
    all_sids = set(); all_wids = set(); all_pans = set()
    for line in out.splitlines():
        parts = line.split('\t')
        if len(parts) == 4:
            tty, sid, wid, pan = parts
            tty_sid[tty] = sid;  tty_wid[tty] = wid;  tty_pan[tty] = pan
            all_sids.add(sid);   all_wids.add(wid);    all_pans.add(pan)
    return tty_sid, tty_wid, tty_pan, all_sids, all_wids, all_pans

def parse_etime(s):
    """[[dd-]hh:]mm:ss → seconds"""
    s = s.strip()
    days, s = (int(s.split('-')[0]), s.split('-')[1]) if '-' in s else (0, s)
    p = s.split(':')
    h, m, sec = (int(p[0]), int(p[1]), int(p[2])) if len(p) == 3 else (0, int(p[0]), int(p[1]))
    return days * 86400 + h * 3600 + m * 60 + sec

def pid_valid(pid, started_at_ms):
    """True if process exists AND its start time matches the session file (guards recycled PIDs)."""
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    raw = run('ps', '-p', str(pid), '-o', 'etime=').stdout.strip()
    if not raw:
        return False
    try:
        ps_elapsed   = parse_etime(raw)
        json_elapsed = int(time.time() - started_at_ms / 1000)
        return abs(ps_elapsed - json_elapsed) < 120
    except (ValueError, IndexError):
        return True  # can't verify, assume alive

def pid_tty(pid):
    tty = run('ps', '-p', str(pid), '-o', 'tty=').stdout.strip()
    return f'/dev/{tty}' if tty and tty != '??' else None

def short_path(path):
    home = os.path.expanduser('~')
    path = path.rstrip('/')
    if path == home: return '~'
    if path.startswith(home + '/'): path = '~' + path[len(home):]
    return os.path.basename(path) or path

STATUS_LABEL    = {'busy': 'Running', 'waiting': 'Waiting'}
STATUS_PRIORITY = {'Running': 0, 'Waiting': 1, 'Idle': 2}

tty_sid, tty_wid, tty_pan, all_sids, all_wids, all_pans = pane_maps()
ses_agents = {}   # sid  → [(priority, label, cwd)]
win_agents = {}   # wid  → [(priority, label, cwd)]
pan_agent  = {}   # pan  → (label, cwd)   — at most one Claude per pane

for path in glob.glob(os.path.expanduser('~/.claude/sessions/*.json')):
    try:
        data = json.load(open(path))
    except Exception:
        continue

    pid        = data.get('pid')
    started_at = data.get('startedAt', 0)
    status     = data.get('status', '')
    cwd        = data.get('cwd', '')
    if not pid or not pid_valid(pid, started_at):
        continue

    tty = pid_tty(pid)
    sid = tty_sid.get(tty) if tty else None
    wid = tty_wid.get(tty) if tty else None
    pan = tty_pan.get(tty) if tty else None
    if not sid:
        continue

    label = STATUS_LABEL.get(status, 'Idle')
    entry = (STATUS_PRIORITY[label], label, cwd)
    ses_agents.setdefault(sid, []).append(entry)
    if wid: win_agents.setdefault(wid, []).append(entry)
    if pan: pan_agent[pan] = (label, cwd)

def fmt_parts(entries):
    return '  ·  '.join(f'{label} ({short_path(cwd)})' for _, label, cwd in sorted(entries))

for sid in all_sids:
    entries = ses_agents.get(sid)
    if entries: run('tmux', 'set-option',      '-t', sid, '@claude_status',     fmt_parts(entries))
    else:       run('tmux', 'set-option', '-u', '-t', sid, '@claude_status')

for wid in all_wids:
    entries = win_agents.get(wid)
    if entries: run('tmux', 'set-option',      '-w', '-t', wid, '@claude_win_status', fmt_parts(entries))
    else:       run('tmux', 'set-option', '-u', '-w', '-t', wid, '@claude_win_status')

for pan in all_pans:
    agent = pan_agent.get(pan)
    if agent:
        label, cwd = agent
        run('tmux', 'set-option',      '-p', '-t', pan, '@claude_pane_status', f'{label} ({short_path(cwd)})')
    else:
        run('tmux', 'set-option', '-u', '-p', '-t', pan, '@claude_pane_status')
