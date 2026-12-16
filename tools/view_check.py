"""Shoot this port at one Chocolate DOOM-3-BFG comparison view and score it,
in one command (instead of cutting the map's whole demo by hand).

  python tools/view_check.py <map> <view> [<view> ...] [--repeat N] [--gap S]
        [--ref chocolate_timed2] [--other chocolate_fresh7] [--extra "O:...,O:..."]
        [--classic] [--out partcheck/view_check] [--exe castle-doom3.exe] [--vislog]

  <map> without "game/" (admin, mc_underground...), views counted from 1 as
  in the _compare.txt files. With the reference's times.txt (a timed run)
  the game goes straight to each view's moment; without, it waits through
  the views before, as the full run does. --extra adds console commands
  before the views (a switch to compare: "O:r_skipFogLights 1"); --repeat
  shoots each view N times --gap s apart (0.3) and prints each shot.
  --vislog records the state of everyone (tools/vislog.py) next to the shots.
  Prints each shot's image difference against the reference run and the
  other run, Unreal's numbers (pixels out of tolerance, worst block), and
  writes <out>/<map>_<view>.jpg: ours, the reference, the difference x4.

  The paths (BFG_BASE, CHOCOLATE_EXE for the cfgs) come from
  tools/local_paths.txt or env CD3_<NAME>, like the .ps1 tools.
"""
import os
import re
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dhewm3_compare as dc  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def local_path(name):
    v = os.environ.get('CD3_' + name)
    if v:
        return v
    p = os.path.join(ROOT, 'tools', 'local_paths.txt')
    if os.path.exists(p):
        with open(p, encoding='utf-8-sig') as f:
            for line in f:
                line = line.strip()
                if line.startswith(name + '='):
                    return line[len(name) + 1:].strip().strip('"')
    sys.exit('No %s path: set env CD3_%s or add it to tools/local_paths.txt' % (name, name))


def opt(args, name, default=None, flag=False):
    if name in args:
        i = args.index(name)
        if flag:
            del args[i]
            return True
        v = args[i + 1]
        del args[i:i + 2]
        return v
    return False if flag else default


def demo_for(cfg, times, views, repeat, gap, extra):
    """the map's demo (dhewm3_compare.py ours) cut down to the given views"""
    cmd = [sys.executable, os.path.join(ROOT, 'tools', 'dhewm3_compare.py'), 'ours', cfg,
           '--repeat', str(repeat), '--gap', str(gap)]
    if times:
        cmd += ['--times', times]
    steps = subprocess.check_output(cmd, text=True).strip().split(',')
    # the steps before the first view, then one block per view
    # the first view's step also has the cfg's setup commands (god;noclip;...)
    head, blocks, block, setup = [], [], None, ''
    for s in steps:
        if s.startswith('O:') and 'setviewpos' in s:
            setup = setup or s[2:s.index('setviewpos')]
            s = 'O:' + s[s.index('setviewpos'):]
            block = [s]
            blocks.append(block)
        elif block is None:
            head.append(s)
        elif s != 'Q':
            block.append(s)
    if extra:
        head = head[:1] + extra.split(',') + head[1:]
    out = list(head)
    last = max(views)
    for k, b in enumerate(blocks, 1):
        if k > last:
            break
        if k in views:
            out += b
        elif not times:
            # waits only: the views after come at the same time
            out += [s for s in b if s != 'S']
    for i, s in enumerate(out):
        if s.startswith('O:setviewpos'):
            out[i] = 'O:' + setup + s[2:]
            break
    out.append('Q')
    return ','.join(out), len(blocks)


def main(args):
    repeat = int(opt(args, '--repeat', 1))
    gap = float(opt(args, '--gap', 0.3))
    ref = opt(args, '--ref', 'chocolate_timed2')
    other = opt(args, '--other', 'chocolate_fresh7')
    extra = opt(args, '--extra', '')
    out_dir = opt(args, '--out', os.path.join('partcheck', 'view_check'))
    exe = opt(args, '--exe', 'castle-doom3.exe')
    classic = opt(args, '--classic', flag=True)
    vislog = opt(args, '--vislog', flag=True)
    if len(args) < 2:
        print(__doc__)
        sys.exit(1)
    m = args[0].replace('game/', '')
    views = sorted(int(v) for v in args[1:])
    cfgs = os.path.join(os.path.dirname(local_path('CHOCOLATE_EXE')), 'base')
    cfg = os.path.join(cfgs, 'ref_%s.cfg' % m)
    times = os.path.join(ref, m, 'times.txt')
    times = times if os.path.exists(times) else None
    demo, count = demo_for(cfg, times, views, repeat, gap, extra)
    if max(views) > count:
        sys.exit('%s has %d views' % (m, count))
    shots = os.path.abspath(os.path.join(out_dir, '%s_shots' % m))
    if os.path.isdir(shots):
        shutil.rmtree(shots)
    os.makedirs(shots)
    env = dict(os.environ)
    if vislog:
        env['CD3_VISLOG'] = os.path.abspath(out_dir)
    cmd = [os.path.join(ROOT, exe), '-basepath', local_path('BFG_BASE'), '--mute', '--minimized']
    # env CD3_VIEW_VISIBLE=1: a visible window (the void views' kept frame is copied every frame,
    # not only when a screenshot renders offscreen)
    if os.environ.get('CD3_VIEW_VISIBLE') == '1':
        cmd.remove('--minimized')
    if classic:
        cmd.append('--classic')
    cmd += ['--autotest', 'game/' + m, os.path.join(shots, 's'), '--demo', demo]
    print('%s views %s%s%s' % (m, ' '.join(map(str, views)), ' at the reference\'s times' if times else '',
                               ', ' + extra if extra else ''))
    subprocess.run(cmd, cwd=ROOT, env=env)
    log = os.path.join(os.environ['LOCALAPPDATA'], 'castle-doom3', 'castle-doom3.log')
    log_copy = os.path.join(out_dir, '%s.log' % m)
    shutil.copyfile(log, log_copy)
    ours = dc.shots(log_copy, 1)
    for line in open(log_copy, encoding='utf-8', errors='replace'):
        if re.search(r'Exception|Warning: .*(shader|link)', line):
            print('  ' + line.rstrip()[:200])
    if len(ours) != len(views) * repeat:
        print('  %d screenshots, %d expected (see %s)' % (len(ours), len(views) * repeat, log_copy))
    from PIL import Image
    for vi, v in enumerate(views):
        refs = []
        for d in (ref, other):
            p = os.path.join(d, m, 'shot%05d.tga' % v)
            if os.path.exists(p):
                refs.append((d, Image.open(p).convert('RGB')))
        best = None
        for k in range(repeat):
            i = vi * repeat + k
            if i >= len(ours):
                break
            path, fps, x, y, z, yaw, area = ours[i]
            a = Image.open(path).convert('RGB')
            a = a.crop((0, 0, a.size[0], int(a.size[1] * 0.82)))
            parts = []
            for d, r in refs:
                b = r.resize((a.size[0], int(a.size[1] / 0.82 + 0.5))).crop((0, 0, a.size[0], a.size[1]))
                diff = dc.image_diff(a, b)
                tol, local = dc.unreal_metrics(a, b)
                parts.append('%s %.1f (tol %.0f%%, local %.0f)' % (d, diff, tol, local))
                if d == ref and (best is None or diff < best[0]):
                    best = (diff, a, b)
            print('  view %d shot %d: %s  [%s, eye %.0f %.0f %.0f yaw %.0f]' % (
                v, k + 1, ', '.join(parts), os.path.basename(path), x, y, z, yaw))
        if best:
            w, h = 640, 293
            sheet = Image.new('RGB', (3 * w, h))
            sheet.paste(best[1].resize((w, h)), (0, 0))
            sheet.paste(best[2].resize((w, h)), (w, 0))
            sheet.paste(dc.delta_image(best[1], best[2], (w, h)), (2 * w, 0))
            jpg = os.path.join(out_dir, '%s_%d.jpg' % (m, v))
            sheet.save(jpg, quality=88)
            print('  view %d: best %.1f, %s' % (v, best[0], jpg))
    if vislog:
        print('  vislog: python tools/vislog.py html %s --log %s' % (
            os.path.join(out_dir, 'game_%s.jsonl' % m), log_copy))


if __name__ == '__main__':
    main(sys.argv[1:])
