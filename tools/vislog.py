"""Show a castle-doom3 vislog (Unreal's Visual Logger): the state of the
player, the monsters and the characters over game time.

Record one with console "vislog start [file] [rate]" / "vislog stop"
(default: vislog_<map>.jsonl next to the game's log, 10 snapshots a second
of game time), or env CD3_VISLOG=<dir> (every map, <dir>/<map>.jsonl;
CD3_VISLOG_RATE another rate). Each snapshot also has the game log's size,
so the log lines written between two snapshots belong to that moment.

  python tools/vislog.py html <file.jsonl> [out.html] [--log <game log>]
      a page with a top-down view of everyone's tracks (Doom 3 x, y), a time
      slider (play, step with the arrow keys), the states at that time and
      the log lines of that moment; click a name to follow it. --log when
      the game's log has moved (a tour copies it to <OutDir>/<map>.log):
      the log named in the recording is overwritten by the next run.
  python tools/vislog.py track <file.jsonl> <name part> [--every]
      an entity's (or "player"'s) changes over time: health, state, script
      state, legs anim; --every prints every snapshot with its place
  python tools/vislog.py at <file.jsonl> <game time>
      everyone's state at that game time (the nearest snapshot)
  python tools/vislog.py events <file.jsonl> [pattern] [--log <game log>]
      the log lines with the game time they were written at (a regular
      expression to keep some: "Killed|hits the player")
"""
import json
import os
import re
import sys
import html as htmlmod

MON = ('name', 'x', 'y', 'z', 'hp', 'state', 'script', 'legs', 'anim', 'enemy', 'dormant')
CHAR = ('name', 'x', 'y', 'z', 'script', 'legs', 'anim', 'moving')


def load(path):
    header, snaps = {}, []
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue  # a line cut off by a crash
            if 'vislog' in d:
                if snaps:
                    break  # a second recording appended: only the first
                header = d
            else:
                snaps.append(d)
    return header, snaps


def option(args, name):
    if name in args:
        i = args.index(name)
        v = args[i + 1]
        del args[i:i + 2]
        return v
    return None


def log_slices(header, snaps, log):
    """the log lines written up to each snapshot (since the one before)"""
    log = log or header.get('log', '')
    result = [[] for _ in snaps]
    if not log or not os.path.exists(log):
        return result, None
    with open(log, 'rb') as f:
        data = f.read()
    start = None
    for i, s in enumerate(snaps):
        end = s.get('log', -1)
        if end < 0:
            continue
        if start is None:
            # the lines of the frame before the first snapshot
            start = data.rfind(b'\n', 0, max(0, end - 1)) + 1
        end = min(end, len(data))
        if end > start:
            chunk = data[start:end].decode('utf-8', errors='replace')
            result[i] = [l for l in chunk.splitlines() if l.strip()]
            start = end
    return result, log


def entities(snap):
    out = {'player': dict(snap['pl'], kind='player')}
    for m in snap.get('m', []):
        d = dict(zip(MON, m))
        d['kind'] = 'monster'
        out[d['name']] = d
    for c in snap.get('c', []):
        d = dict(zip(CHAR, c))
        d['kind'] = 'character'
        out[d['name']] = d
    return out


def describe(name, d):
    if d['kind'] == 'player':
        x, y, z = d['p']
        return 'player at %.0f %.0f %.0f yaw %.0f, health %d, armor %d, area %d%s%s%s' % (
            x, y, z, d['yaw'], d['hp'], d['ar'], d['area'], ', ' + d['w'] if d.get('w') else '',
            ', dead' if d.get('dead') else '', ', noclip' if d.get('nc') else '')
    if d['kind'] == 'monster':
        return '%s at %.0f %.0f %.0f, health %d, %s, %s, legs %s (%s)%s%s' % (
            name, d['x'], d['y'], d['z'], d['hp'], d['state'], d['script'] or '-', d['legs'] or '-',
            d['anim'] or '-', ', enemy' if d['enemy'] else '', ', dormant' if d['dormant'] else '')
    return '%s at %.0f %.0f %.0f, %s, legs %s (%s)%s' % (
        name, d['x'], d['y'], d['z'], d['script'], d['legs'], d['anim'], ', moving' if d['moving'] else '')


def cmd_track(args):
    every = '--every' in args
    if every:
        args.remove('--every')
    path, part = args
    _, snaps = load(path)
    keys = ('hp', 'state', 'script', 'legs', 'anim', 'enemy', 'dormant', 'moving', 'dead', 'w', 'area', 'nc', 'ar')
    last = {}
    for s in snaps:
        for name, d in entities(s).items():
            if part.lower() not in name.lower():
                continue
            sig = tuple(d.get(k) for k in keys)
            if every or last.get(name) != sig:
                change = ''
                if name in last and not every:
                    change = '  (' + ', '.join('%s %s -> %s' % (k, a, b) for k, a, b in
                                              zip(keys, last[name], sig) if a != b) + ')'
                print('%8.2f  %s%s' % (s['t'], describe(name, d), change))
            last[name] = sig
    seen = set(last)
    if not seen:
        print('No entity named like "%s" in %d snapshots' % (part, len(snaps)))


def cmd_at(args):
    path, t = args
    t = float(t)
    _, snaps = load(path)
    if not snaps:
        print('no snapshots')
        return
    s = min(snaps, key=lambda s: abs(s['t'] - t))
    print('game time %.2f' % s['t'])
    for name, d in sorted(entities(s).items(), key=lambda kv: (kv[1]['kind'] != 'player', kv[0])):
        print('  ' + describe(name, d))


def cmd_events(args):
    log = option(args, '--log')
    path = args[0]
    pattern = re.compile(args[1]) if len(args) > 1 else None
    header, snaps = load(path)
    slices, used = log_slices(header, snaps, log)
    if used is None:
        print('No game log (give --log <file>)')
        return
    for s, lines in zip(snaps, slices):
        for l in lines:
            if pattern is None or pattern.search(l):
                print('%8.2f  %s' % (s['t'], l))


PAGE = r'''<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>vislog %(title)s</title>
<style>
body { font: 13px system-ui, sans-serif; margin: 0; background: #16181c; color: #ddd; display: flex; height: 100vh; }
#left { flex: 1; display: flex; flex-direction: column; min-width: 0; }
#view { flex: 1; background: #0d0e10; cursor: grab; }
#bar { padding: 6px 8px; display: flex; gap: 8px; align-items: center; background: #202329; }
#bar input[type=range] { flex: 1; }
#right { width: 520px; display: flex; flex-direction: column; border-left: 1px solid #333; }
#states { flex: 1; overflow: auto; padding: 6px 8px; }
#log { height: 38%%; overflow: auto; padding: 6px 8px; border-top: 1px solid #333; font: 11px Consolas, monospace; white-space: pre-wrap; }
.row { padding: 1px 0; cursor: pointer; } .row:hover { background: #2a2e36; }
.sel { background: #3a3f2a; }
.player { color: #fff; } .monster { color: #f87; } .character { color: #8cf; } .dormant { color: #888; } .dead { color: #844; }
button { background: #333; color: #ddd; border: 1px solid #555; padding: 2px 8px; }
.hi { color: #fe6; }
</style></head><body>
<div id="left"><canvas id="view"></canvas>
<div id="bar"><button id="play">play</button><span id="time"></span>
<input id="slider" type="range" min="0" max="%(last)d" value="0">
<label><input id="trails" type="checkbox" checked> tracks</label>
<label>log filter <input id="filter" size="18" placeholder="regex"></label></div></div>
<div id="right"><div id="states"></div><div id="log"></div></div>
<script>
const DATA = %(data)s;
const HEADER = %(header)s;
const MON = %(mon)s, CHAR = %(char)s;
const snaps = DATA.snaps, logs = DATA.logs;
const canvas = document.getElementById('view'), ctx = canvas.getContext('2d');
const slider = document.getElementById('slider');
let cur = 0, playing = false, follow = null;
// tracks: name -> array of [snapIndex, x, y]
const tracks = {};
function ents(s) {
  const out = [];
  out.push({name: 'player', kind: 'player', x: s.pl.p[0], y: s.pl.p[1], z: s.pl.p[2], d: s.pl});
  for (const m of s.m || []) { const d = {}; MON.forEach((k, i) => d[k] = m[i]); d.kind = 'monster'; out.push(d); }
  for (const c of s.c || []) { const d = {}; CHAR.forEach((k, i) => d[k] = c[i]); d.kind = 'character'; out.push(d); }
  return out;
}
let minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
snaps.forEach((s, i) => { for (const e of ents(s)) {
  (tracks[e.name] = tracks[e.name] || []).push([i, e.x, e.y]);
  minX = Math.min(minX, e.x); maxX = Math.max(maxX, e.x); minY = Math.min(minY, e.y); maxY = Math.max(maxY, e.y);
}});
let scale = 1, ox = 0, oy = 0;
function fit() {
  canvas.width = canvas.clientWidth; canvas.height = canvas.clientHeight;
  const w = Math.max(64, maxX - minX), h = Math.max(64, maxY - minY);
  scale = 0.9 * Math.min(canvas.width / w, canvas.height / h);
  ox = canvas.width / 2 - (minX + maxX) / 2 * scale; oy = canvas.height / 2 + (minY + maxY) / 2 * scale;
}
// Doom 3 x right, y up
const sx = x => ox + x * scale, sy = y => oy - y * scale;
function color(e) {
  if (e.kind === 'player') return '#ffffff';
  if (e.kind === 'character') return '#88ccff';
  if (e.state === 'dead') return '#884444';
  if (e.dormant) return '#888888';
  if (e.state === 'chase' || e.state === 'attack') return '#ff7766';
  return '#ffcc44';
}
function draw() {
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  ctx.strokeStyle = '#2a2d33'; ctx.lineWidth = 1;
  const step = Math.pow(10, Math.ceil(Math.log10(80 / scale)));
  for (let x = Math.floor(-ox / scale / step) * step; sx(x) < canvas.width; x += step) { ctx.beginPath(); ctx.moveTo(sx(x), 0); ctx.lineTo(sx(x), canvas.height); ctx.stroke(); }
  for (let y = Math.floor((oy - canvas.height) / scale / step) * step; sy(y) > 0; y += step) { ctx.beginPath(); ctx.moveTo(0, sy(y)); ctx.lineTo(canvas.width, sy(y)); ctx.stroke(); }
  const now = ents(snaps[cur]);
  if (document.getElementById('trails').checked) {
    for (const e of now) {
      const t = tracks[e.name]; ctx.strokeStyle = color(e) + '66'; ctx.lineWidth = e.name === follow ? 2.5 : 1;
      ctx.beginPath(); let started = false;
      for (const [i, x, y] of t) { if (i > cur) break; if (!started) { ctx.moveTo(sx(x), sy(y)); started = true; } else ctx.lineTo(sx(x), sy(y)); }
      ctx.stroke();
    }
  }
  for (const e of now) {
    ctx.fillStyle = color(e);
    ctx.beginPath(); ctx.arc(sx(e.x), sy(e.y), e.name === follow ? 6 : 4, 0, 7); ctx.fill();
    if (e.kind === 'player') {
      const a = e.d.yaw * Math.PI / 180;
      ctx.strokeStyle = '#fff'; ctx.beginPath(); ctx.moveTo(sx(e.x), sy(e.y));
      ctx.lineTo(sx(e.x) + 16 * Math.cos(a), sy(e.y) - 16 * Math.sin(a)); ctx.stroke();
    }
    ctx.fillStyle = e.name === follow ? '#fe6' : '#aaa'; ctx.font = '11px sans-serif';
    ctx.fillText(e.name, sx(e.x) + 7, sy(e.y) - 5);
  }
}
function esc(s) { return String(s).replace(/[&<>]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;'})[c]); }
function describe(e) {
  if (e.kind === 'player') { const d = e.d;
    return `player ${e.x.toFixed(0)} ${e.y.toFixed(0)} ${e.z.toFixed(0)} yaw ${d.yaw.toFixed(0)}, health ${d.hp}, armor ${d.ar}, area ${d.area}${d.w ? ', ' + d.w : ''}${d.dead ? ', DEAD' : ''}${d.nc ? ', noclip' : ''}`; }
  if (e.kind === 'monster')
    return `${e.name} ${e.x.toFixed(0)} ${e.y.toFixed(0)} ${e.z.toFixed(0)}, health ${e.hp}, ${e.state}, ${e.script || '-'}, legs ${e.legs || '-'} (${e.anim || '-'})${e.enemy ? ', enemy' : ''}${e.dormant ? ', dormant' : ''}`;
  return `${e.name} ${e.x.toFixed(0)} ${e.y.toFixed(0)} ${e.z.toFixed(0)}, ${e.script}, legs ${e.legs} (${e.anim})${e.moving ? ', moving' : ''}`;
}
function show() {
  const s = snaps[cur];
  document.getElementById('time').textContent = 'game time ' + s.t.toFixed(2) + ' s (' + (cur + 1) + ' of ' + snaps.length + ')';
  if (follow) { const e = ents(s).find(e => e.name === follow); if (e) { ox = canvas.width / 2 - e.x * scale; oy = canvas.height / 2 + e.y * scale; } }
  draw();
  const rows = ents(s).map(e => `<div class="row ${e.kind} ${e.dormant ? 'dormant' : ''} ${e.state === 'dead' ? 'dead' : ''} ${e.name === follow ? 'sel' : ''}" data-n="${esc(e.name)}">${esc(describe(e))}</div>`);
  document.getElementById('states').innerHTML = rows.join('');
  // the log lines of the last second, the current moment's highlighted
  let re = null; try { const f = document.getElementById('filter').value; if (f) re = new RegExp(f, 'i'); } catch (e) {}
  const out = [];
  for (let i = cur; i >= 0 && s.t - snaps[i].t <= 1.0; i--) {
    const lines = (logs[i] || []).filter(l => !re || re.test(l));
    if (lines.length) out.unshift(`<div class="${i === cur ? 'hi' : ''}">${snaps[i].t.toFixed(2)}\n${esc(lines.join('\n'))}</div>`);
  }
  document.getElementById('log').innerHTML = out.join('');
}
document.getElementById('states').onclick = ev => { const r = ev.target.closest('.row'); if (r) { follow = follow === r.dataset.n ? null : r.dataset.n; show(); } };
slider.oninput = () => { cur = +slider.value; show(); };
document.getElementById('trails').onchange = show;
document.getElementById('filter').oninput = show;
document.getElementById('play').onclick = () => { playing = !playing; document.getElementById('play').textContent = playing ? 'pause' : 'play'; };
document.addEventListener('keydown', ev => {
  if (ev.target.tagName === 'INPUT' && ev.target.type !== 'range') return;
  if (ev.key === 'ArrowRight') cur = Math.min(snaps.length - 1, cur + 1);
  else if (ev.key === 'ArrowLeft') cur = Math.max(0, cur - 1);
  else if (ev.key === ' ') { document.getElementById('play').click(); ev.preventDefault(); return; }
  else return;
  slider.value = cur; show(); ev.preventDefault();
});
let drag = null;
canvas.onmousedown = ev => drag = [ev.clientX, ev.clientY];
window.onmouseup = () => drag = null;
window.onmousemove = ev => { if (drag) { ox += ev.clientX - drag[0]; oy += ev.clientY - drag[1]; drag = [ev.clientX, ev.clientY]; follow = null; draw(); } };
canvas.onwheel = ev => { const k = ev.deltaY < 0 ? 1.2 : 1 / 1.2; ox = ev.offsetX - (ev.offsetX - ox) * k; oy = ev.offsetY - (ev.offsetY - oy) * k; scale *= k; draw(); ev.preventDefault(); };
let last = 0;
function tick(ts) {
  if (playing && ts - last > 1000 / (HEADER.rate || 10)) { last = ts; if (cur < snaps.length - 1) { cur++; slider.value = cur; show(); } else playing = false; }
  requestAnimationFrame(tick);
}
window.onresize = () => { fit(); show(); };
fit(); show(); requestAnimationFrame(tick);
</script></body></html>
'''


def cmd_html(args):
    log = option(args, '--log')
    path = args[0]
    out = args[1] if len(args) > 1 else os.path.splitext(path)[0] + '.html'
    header, snaps = load(path)
    if not snaps:
        print('no snapshots in ' + path)
        return
    slices, used = log_slices(header, snaps, log)
    data = json.dumps({'snaps': snaps, 'logs': slices}, separators=(',', ':')).replace('</', '<\\/')
    page = PAGE % {'title': htmlmod.escape(header.get('map', '')), 'last': len(snaps) - 1, 'data': data,
                   'header': json.dumps(header).replace('</', '<\\/'), 'mon': json.dumps(MON), 'char': json.dumps(CHAR)}
    with open(out, 'w', encoding='utf-8') as f:
        f.write(page)
    print('%s: %d snapshots, %.1f s of game time, %s' % (
        out, len(snaps), snaps[-1]['t'] - snaps[0]['t'],
        'log lines from %s' % used if used else 'no game log (give --log <file>)'))


if __name__ == '__main__':
    cmds = {'html': cmd_html, 'track': cmd_track, 'at': cmd_at, 'events': cmd_events}
    if len(sys.argv) < 3 or sys.argv[1] not in cmds:
        print(__doc__)
        sys.exit(1)
    cmds[sys.argv[1]](sys.argv[2:])
