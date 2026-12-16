"""Compare castle-doom3 screenshots with dhewm3's of the same views.

  python tools/dhewm3_compare.py cfg <our map log> <out.cfg> [--wait N] [--every K] [--unpause] [--view-wait N]
      writes a dhewm3 console script that puts the eye where each of our
      screenshots was taken ("Screenshot ... eye x y z, yaw a" log lines),
      waits and takes a screenshot there, then quits. Copy it to
      <fs_savepath>\\base and run dhewm3 with +map <map> +exec <out.cfg>.
      --unpause sets com_pause 0 at every view: Doom 3 BFG (Chocolate
      DOOM-3-BFG) pauses the game while its window isn't the active one,
      and every later view is then the same picture.
  python tools/dhewm3_compare.py compare <our map log> <dhewm3 screenshot dir> <out.jpg> [--ref name]
      pairs our screenshots with dhewm3's (in order, the same --every),
      prints each pair's mean luma and image difference (the mean absolute
      difference of the two views in gray, shrunk to 160 x 90, in percent of
      white; under 5 is the same view) and writes a sheet: ours left,
      dhewm3 right (--ref names the other engine, e.g. chocolate). Views
      taken from outside every area ("area -1") are marked "outside areas".
      When over half of the reference views are the same picture as the
      one before (the reference engine froze), a line
      "Reference views frozen: ..." says so and the table leaves the map out.
      Each line also has Unreal's screenshot comparison numbers
      (FImageComparisonResult): "tol" the share of pixels with a channel
      more than 16 apart (Unreal's Low tolerance), "local" the worst of
      16 x 9 blocks' differences (a small part of the view that differs
      a lot: a missing light, a lamp). The sheet's third column is the
      difference, brightened 4 times (Unreal's delta image).
      --repeat N: our screenshots come N per reference view (ours
      --repeat N); the closest one is scored and a view whose shots differ
      by more than 3 is marked "varies a..b" (a flickering lamp, a strobe,
      steam: a difference that one shot can't tell from a real one).
  python tools/dhewm3_compare.py table <dir with *_compare.txt> <out.md>
      one row per map from those files: the pairs, the median lumas, the
      median luma difference, the pairs within 15% of dhewm3's luma, the
      median image difference and the pairs under 5, without the views from
      outside every area (Doom 3 draws all areas there, this port almost
      nothing): the last column counts them. Maps whose reference views
      froze are listed under the table, not in it.

  python tools/dhewm3_compare.py ours <reference cfg> [--times <file>] [--repeat N] [--gap S]
      prints a --demo script for this port that takes the cfg's views
      (on a fresh load, like the reference engine's). --repeat N shoots
      each view N times, S seconds apart (0.3), for compare --repeat N.
  python tools/dhewm3_compare.py either <dir with *_compare.txt> <reference dir 2>
      scores our screenshots of those files (<map>_ours/s_<n>.png) also
      against a second reference run (<reference dir 2>/<map>/shot<n>.tga,
      e.g. chocolate_timed): a lamp that flickers, a monster or a view the
      reference engine turned differ between its own runs. Prints the views
      under 5 against the first run and against either, and the views over
      5 against both.
  python tools/dhewm3_compare.py delta <run dir A> <run dir B> [--min 1]
      the views whose difference changed by --min or more between two runs
      (before and after a change): worse ones first, then the better ones,
      and the counts under 5 in both.
  python tools/dhewm3_compare.py same <screenshot dir>
      prints how many of the screenshots look the same as the one before
      (a reference engine whose view froze).

dhewm3's "wait" counts frames; "setviewpos x y z yaw" takes the eye height.
God mode, noclip and notarget keep the reference views still. The bottom 18% of
both views (our HUD and weapon) is left out of the numbers and the sheet.
"""
import re
import sys
import os
import glob

SHOT = re.compile(r'Screenshot "([^"]+)" \(([\d.]+) FPS, eye (\S+) (\S+) (\S+), yaw ([^,]+),(?: area (-?\d+))?')


def shots(log, every):
    result = []
    with open(log, encoding='utf-8', errors='replace') as f:
        for line in f:
            m = SHOT.search(line)
            if m:
                result.append((m.group(1), float(m.group(2)), float(m.group(3)), float(m.group(4)),
                               float(m.group(5)), float(m.group(6)), int(m.group(7) or 0)))
    return result[::every]


def option(args, name, default):
    if name in args:
        i = args.index(name)
        value = args[i + 1]
        del args[i:i + 2]
        return int(value)
    return default


def write_cfg(args):
    wait = option(args, '--wait', 600)
    every = option(args, '--every', 1)
    view_wait = option(args, '--view-wait', 90)
    unpause = '--unpause' in args
    if unpause:
        args.remove('--unpause')
    log, out = args
    lines = ['// reference views for castle-doom3 (tools/dhewm3_compare.py)',
             'wait %d' % wait, 'god', 'notarget', 'noclip', 'g_showHud 0', 'ui_showGun 0', 'r_screenshotFormat 2']
    if unpause:
        # also before the first wait: a window opened meanwhile (this port's
        # run beside it) can take the focus and pause the game
        lines.insert(1, 'com_pause 0')
    views = 0
    for path, fps, x, y, z, yaw, area in shots(log, every):
        lines.append('setviewpos %.1f %.1f %.1f %.0f' % (x, y, z, yaw))
        if unpause:
            lines.append('com_pause 0')
        lines += ['wait %d' % view_wait, 'screenshot']
        views += 1
    lines += ['quit', '']
    with open(out, 'w', newline='\n') as f:
        f.write('\n'.join(lines))
    print('%s: %d views' % (out, views))


def luma(im):
    g = im.convert('L')
    h = g.histogram()
    return sum(i * n for i, n in enumerate(h)) / max(1, sum(h))


def image_diff(a, b):
    from PIL import ImageChops, ImageFilter
    ga = a.convert('L').resize((160, 90)).filter(ImageFilter.GaussianBlur(1))
    gb = b.convert('L').resize((160, 90)).filter(ImageFilter.GaussianBlur(1))
    h = ImageChops.difference(ga, gb).histogram()
    return 100.0 * sum(i * n for i, n in enumerate(h)) / max(1, sum(h)) / 255


def unreal_metrics(a, b, tolerance=16):
    # Unreal's screenshot comparison (FImageComparisonResult): the share of
    # pixels outside the per channel tolerance, in percent, and the largest
    # mean difference of a block (16 x 9 blocks), in percent of white
    from PIL import ImageChops
    ga = a.convert('RGB').resize((320, 180))
    gb = b.convert('RGB').resize((320, 180))
    d = ImageChops.difference(ga, gb)
    r, g, bl = d.split()
    worst = ImageChops.lighter(ImageChops.lighter(r, g), bl)
    h = worst.histogram()
    outside = 100.0 * sum(h[tolerance + 1:]) / max(1, sum(h))
    gray = d.convert('L')
    local = 0.0
    bw, bh = 320 // 16, 180 // 9
    for by in range(9):
        for bx in range(16):
            hb = gray.crop((bx * bw, by * bh, (bx + 1) * bw, (by + 1) * bh)).histogram()
            local = max(local, 100.0 * sum(i * n for i, n in enumerate(hb)) / max(1, sum(hb)) / 255)
    return outside, local


def delta_image(a, b, size):
    from PIL import ImageChops
    d = ImageChops.difference(a.convert('RGB').resize(size), b.convert('RGB').resize(size))
    return d.point(lambda v: min(255, v * 4))


def median(values):
    v = sorted(values)
    if not v:
        return 0.0
    m = len(v) // 2
    return v[m] if len(v) % 2 else (v[m - 1] + v[m]) / 2


PAIR = re.compile(r'^\s*\d+\s+ours\s+([\d.]+)\s+(\S+)\s+([\d.]+)\s+\(\s*([-+\d.]+)%\)\s+diff\s+([\d.]+)')


def table(args):
    folder, out = args
    rows = []
    frozen = []
    ref_name = 'dhewm3'
    outside_all = 0
    for path in sorted(glob.glob(os.path.join(folder, '*_compare.txt'))):
        ours, refs, rel, diffs = [], [], [], []
        outside = 0
        vary = 0
        with open(path, encoding='utf-8-sig', errors='replace') as f:
            for line in f:
                if line.startswith(FROZEN):
                    frozen.append('%s (%s)' % (os.path.basename(path)[:-len('_compare.txt')], line[len(FROZEN):].strip()))
                    ours = []
                    break
                m = PAIR.match(line)
                if m:
                    ref_name = m.group(2)
                    # views from outside every area: Doom 3 draws all areas
                    # there, this port almost nothing, so they don't count
                    if 'outside areas' in line:
                        outside += 1
                        continue
                    if '  varies ' in line:
                        vary += 1
                    ours.append(float(m.group(1)))
                    refs.append(float(m.group(3)))
                    rel.append(abs(float(m.group(4))))
                    diffs.append(float(m.group(5)))
        outside_all += outside
        if ours:
            rows.append((os.path.basename(path)[:-len('_compare.txt')], ours, refs, rel, diffs, outside, vary))
    lines = ['| Map | Views | Luma here | Luma %s | Median luma difference | Views within 15%% | Median image difference | Views under 5 | Left out (outside areas) | Views that vary (--repeat) |' % ref_name,
             '|---|---|---|---|---|---|---|---|---|---|']
    all_rel, all_diffs = [], []
    vary_all = 0
    for name, ours, refs, rel, diffs, outside, vary in rows:
        all_rel += rel
        all_diffs += diffs
        vary_all += vary
        lines.append('| %s | %d | %.1f | %.1f | %.0f%% | %d | %.1f | %d | %d | %d |' % (
            name, len(ours), median(ours), median(refs), median(rel),
            sum(1 for r in rel if r <= 15), median(diffs), sum(1 for d in diffs if d < 5), outside, vary))
    lines.append('| **all** | %d | | | %.0f%% | %d | %.1f | %d | %d | %d |' % (
        len(all_rel), median(all_rel), sum(1 for r in all_rel if r <= 15),
        median(all_diffs), sum(1 for d in all_diffs if d < 5), outside_all, vary_all))
    if frozen:
        lines += ['', 'Left out, the reference views froze: %s.' % ', '.join(frozen)]
    with open(out, 'w', newline='\n') as f:
        f.write('\n'.join(lines) + '\n')
    print('\n'.join(lines))


def compare(args):
    from PIL import Image, ImageDraw
    every = option(args, '--every', 1)
    repeat = max(1, option(args, '--repeat', 1))
    ref_name = 'dhewm3'
    if '--ref' in args:
        i = args.index('--ref')
        ref_name = args[i + 1]
        del args[i:i + 2]
    log, refdir, out = args
    ours = shots(log, every)
    refs = sorted(glob.glob(os.path.join(refdir, 'shot*.png')) + glob.glob(os.path.join(refdir, 'shot*.tga')))
    n = min(len(ours) // repeat, len(refs))
    stuck = frozen_count(refs)
    if stuck * 2 > len(refs):
        print('%s%d of %d the same picture as the one before' % (FROZEN, stuck, len(refs)))
    w, h = 400, 225
    sheet = Image.new('RGB', (3 * w, n * h), (0, 0, 0))
    draw = ImageDraw.Draw(sheet)
    for i in range(n):
        b0 = Image.open(refs[i]).convert('RGB')
        # the closest of the view's shots (--repeat)
        best = None
        diffs = []
        for k in range(repeat):
            shot = ours[i * repeat + k]
            a = Image.open(shot[0]).convert('RGB')
            # without the bottom 18%: our HUD and weapon (dhewm3's are hidden)
            a = a.crop((0, 0, a.size[0], int(a.size[1] * 0.82)))
            b = b0.resize((a.size[0], int(a.size[1] / 0.82 + 0.5))).crop((0, 0, a.size[0], a.size[1]))
            d = image_diff(a, b)
            diffs.append(d)
            if best is None or d < best[0]:
                best = (d, shot, a, b)
        d, (path, fps, x, y, z, yaw, area), a, b = best
        la, lb = luma(a), luma(b)
        tol, local = unreal_metrics(a, b)
        varies = ''
        if repeat > 1 and max(diffs) - min(diffs) > 3:
            varies = '  varies %.1f..%.1f' % (min(diffs), max(diffs))
        print('%2d  ours %5.1f  %s %5.1f  (%+5.1f%%)  diff %4.1f  eye %.0f %.0f %.0f yaw %.0f  %s  tol %4.1f%%  local %4.1f%s%s' % (
            i + 1, la, ref_name, lb, 100 * (la - lb) / max(1, lb), d, x, y, z, yaw,
            os.path.basename(path), tol, local, varies, '  outside areas' if area < 0 else ''))
        sheet.paste(a.resize((w, h)), (0, i * h))
        sheet.paste(b.resize((w, h)), (w, i * h))
        sheet.paste(delta_image(a, b, (w, h)), (2 * w, i * h))
        draw.text((4, i * h + 4), '%d ours %.0f' % (i + 1, la), fill=(255, 255, 0))
        draw.text((w + 4, i * h + 4), '%s %.0f' % (ref_name, lb), fill=(255, 255, 0))
        draw.text((2 * w + 4, i * h + 4), 'diff %.1f, local %.1f%s' % (d, local, varies), fill=(255, 255, 0))
    sheet.save(out, quality=85)
    print('%s: %d pairs' % (out, n))


def ours_demo(args):
    # a demo script for this port with the reference views of a cfg: our
    # setviewpos takes the feet (the eye is 68 higher); Doom 3's takes the
    # eye and puts the feet at z - 67.75, then the teleport 0.25 up
    # (Cmd_SetViewpos_f, idPlayer::Teleport's CM_CLIP_EPSILON): its eye is
    # 0.5 higher than the cfg says, 40 pixels on a wall 14 units away
    # --times <file>: the game time of each reference screenshot
    # (tools/chocolate_timed.ps1): each view waits for it (WT:) instead of
    # a fixed time, so lamps and other time driven things match
    times = []
    if '--times' in args:
        i = args.index('--times')
        with open(args[i + 1]) as f:
            times = [float(t) for t in f.read().split()]
        # env CD3_REF_LAG: seconds taken off each reference time. Off by
        # default: 0.0333 matched le_enpro1 19's fade (6.0 -> 0.1; Chocolate
        # ran at 30 FPS, its fade starting on its frame) but script lights
        # switched on at phobos2 2 were then still off (1.2 -> 7.4)
        lag = float(os.environ.get('CD3_REF_LAG', '0'))
        times = [t - lag for t in times]
        del args[i:i + 2]
    repeat = max(1, option(args, '--repeat', 1))
    gap = 0.3
    if '--gap' in args:
        i = args.index('--gap')
        gap = float(args[i + 1])
        del args[i:i + 2]
    cfg, = args
    # no gun and no HUD, like the cfg's ui_showGun 0 and g_showHud 0;
    # the views at the reference's game times: its waits count frames, 60 a
    # second (Doom 3 BFG runs a game tic a frame), the first one from the
    # map's start (hellhole's start lift goes down in the first 10 s)
    views = []
    waits = []
    with open(cfg, encoding='utf-8', errors='replace') as f:
        for line in f:
            w = line.split()
            if len(w) == 5 and w[0] == 'setviewpos':
                views.append((float(w[1]), float(w[2]), float(w[3]) - 67.5, float(w[4])))
            elif len(w) == 2 and w[0] == 'wait':
                waits.append(int(w[1]))
    start = waits[0] / 60.0 if waits else 5.0
    view_wait = max(1.0, waits[1] / 60.0) if len(waits) > 1 else 1.5
    # without the reference's times: when Chocolate DOOM-3-BFG shoots them
    # (measured with tools/chocolate_timed.ps1 on five maps: the first view
    # 2.05 s after the first wait, as the map's load runs game time too, then
    # a view every wait plus the screenshot's frame); a skipped cinematic
    # must not push them later (cpu's fade in after its opening camera)
    if not times:
        times = [start + 2.05 + k * (view_wait * 60 + 1) / 60.0 for k in range(len(views))]
    else:
        # the reference's clock (tools/chocolate_timed.ps1): its first view
        # can come before the cfg's first wait would here. The demo runs a
        # command a frame: the 7 steps up to the first view's WTF: took
        # 0.5 s at 15 FPS, and view 1 was shot up to 1.1 s late on 15 maps
        # (hell1's lightning flash, 0.11 s, missed); Chocolate DOOM-3-BFG's
        # cfg puts the eye there 60 frames before its shot too
        start = min(start, max(0.5, times[0] - 1.5))
    # cinematics run on, not skipped, like the cfg's: in noclip the view
    # stays the player's (idPlayer::CalculateRenderView), their fades show;
    # god and noclip after the first wait, like the cfg's (monorail's
    # cinematic leaves the player on trigger_once_41, which fades back in:
    # noclip touches no triggers)
    # ...and in one frame with the first setviewpos, like the cfg's lines:
    # the frame before the eye moves is the one kept under the void
    # (erebus1's view 1, out of the map: the opening cinematic's last frame)
    steps = ['WT:%.1f' % start]
    setup = 'god;notarget;noclip;ui_showGun 0;g_showHud 0;'
    for k, (x, y, z, yaw) in enumerate(views):
        steps.append('O:%ssetviewpos %.1f %.1f %.1f %.0f' % (setup if k == 0 else '', x, y, z, yaw))
        if k < len(times):
            # a few frames at the place first, even when that time is past;
            # late (after a skipped cinematic), also until a fade is over
            steps += ['W:0.1', 'WTF:%.3f' % times[k], 'S']
            # the view's other shots by the game's clock, done 0.55 s before
            # the next view's time: slow frames (0.45 s with every area
            # drawn, an eye outside them) took a W: gap past it, and the
            # next view was shot late (mc_underground 22)
            last = times[k + 1] - 0.55 if k + 1 < len(times) else times[k] + gap * repeat
            for j in range(1, repeat):
                steps += ['WT:%.3f' % max(times[k], min(times[k] + gap * j, last)), 'S']
        else:
            steps += ['W:%g' % view_wait, 'S']
            steps += ['W:%g' % gap, 'S'] * (repeat - 1)
    steps.append('Q')
    print(','.join(steps))


FROZEN = 'Reference views frozen: '


def frozen_count(paths):
    # how many of the screenshots look the same as the one before
    from PIL import Image
    count, last = 0, None
    for path in paths:
        im = Image.open(path).convert('RGB')
        if last is not None and image_diff(im, last) < 0.3:
            count += 1
        last = im
    return count


def same(args):
    folder, = args
    print(frozen_count(sorted(glob.glob(os.path.join(folder, 'shot*.png')) + glob.glob(os.path.join(folder, 'shot*.tga')))))


def either(args):
    from PIL import Image
    folder, second = args
    line_re = re.compile(r'\s*(\d+)\s+ours.*diff\s+([\d.]+)')
    views, first_under, either_under, over = 0, 0, 0, []
    for path in sorted(glob.glob(os.path.join(folder, '*_compare.txt'))):
        name = os.path.basename(path)[:-len('_compare.txt')]
        with open(path, encoding='utf-8-sig', errors='replace') as f:
            for line in f:
                m = line_re.match(line)
                if not m or 'outside' in line:
                    continue
                n, first = int(m.group(1)), float(m.group(2))
                views += 1
                best = first
                ref2 = os.path.join(second, name, 'shot%05d.tga' % n)
                # the shot the line scored (with --repeat not s_<n>.png)
                shot = re.search(r'\s(s_\d+\.png)', line)
                ours = os.path.join(folder, name + '_ours', shot.group(1) if shot else 's_%d.png' % n)
                if os.path.exists(ref2) and os.path.exists(ours):
                    im2 = Image.open(ref2).convert('RGB')
                    best = min(best, image_diff(Image.open(ours).convert('RGB'), im2))
                if first < 5:
                    first_under += 1
                if best < 5:
                    either_under += 1
                else:
                    over.append('%s %d: %.1f (the closer run %.1f)' % (name, n, first, best))
    print('%d views: %d under 5 against the first reference run, %d against either' % (views, first_under, either_under))
    for item in over:
        print('  ' + item)


def run_diffs(folder):
    line_re = re.compile(r'\s*(\d+)\s+ours.*diff\s+([\d.]+)')
    result = {}
    for path in sorted(glob.glob(os.path.join(folder, '*_compare.txt'))):
        name = os.path.basename(path)[:-len('_compare.txt')]
        with open(path, encoding='utf-8-sig', errors='replace') as f:
            for line in f:
                m = line_re.match(line)
                if m and 'outside' not in line:
                    result[(name, int(m.group(1)))] = float(m.group(2))
    return result


def delta(args):
    least = 1.0
    if '--min' in args:
        i = args.index('--min')
        least = float(args[i + 1])
        del args[i:i + 2]
    a_dir, b_dir = args
    a, b = run_diffs(a_dir), run_diffs(b_dir)
    both = sorted(set(a) & set(b))
    changes = [(b[k] - a[k], k) for k in both if abs(b[k] - a[k]) >= least]
    worse = sorted((c for c in changes if c[0] > 0), reverse=True)
    better = sorted(c for c in changes if c[0] < 0)
    print('%d views in both: under 5 %d -> %d; %d worse, %d better by %g or more' % (
        len(both), sum(1 for k in both if a[k] < 5), sum(1 for k in both if b[k] < 5), len(worse), len(better), least))
    for title, rows in (('worse', worse), ('better', better)):
        for d, (name, n) in rows:
            print('  %s %s %d: %.1f -> %.1f' % (title, name, n, a[(name, n)], b[(name, n)]))


if __name__ == '__main__':
    if len(sys.argv) < 2 or sys.argv[1] not in ('cfg', 'compare', 'table', 'same', 'ours', 'either', 'delta'):
        print(__doc__)
        sys.exit(1)
    {'cfg': write_cfg, 'compare': compare, 'table': table, 'same': same, 'ours': ours_demo, 'either': either, 'delta': delta}[sys.argv[1]](sys.argv[2:])
