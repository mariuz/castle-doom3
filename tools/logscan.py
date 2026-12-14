"""Summarize a castle-doom3 log on one screen: what went wrong, what is
slow, what is missing, instead of grepping it by hand.

  python tools/logscan.py [<log>] [<other log>] [--all]

  Without a log: the game's (%LOCALAPPDATA%/castle-doom3/castle-doom3.log).
  Groups the lines (numbers taken out) and counts them: exceptions and
  errors, warnings, "Not supported yet", missing files and sounds, shader
  link failures; the map loads with their times and memory, long frames
  (the worst ones and the total), stalls of 0.3 s and more, deaths and
  kills, screenshots. With a second log: the groups whose counts differ
  (a run before and after a change). --all prints every group, not the
  first 12 of each kind.
"""
import os
import re
import sys
from collections import Counter, OrderedDict

KINDS = OrderedDict([
    ('errors', re.compile(r'Exception|Access violation|\bError\b|EAccess|Runtime error|Constant register limit|failed to link|Cannot ', re.I)),
    ('warnings', re.compile(r'Warning')),
    ('not supported', re.compile(r'Not supported')),
    ('missing', re.compile(r'Missing|not found|No such file|cannot find|Image missing|missing image', re.I)),
])
NUM = re.compile(r'-?\d+(\.\d+)?')
LONG = re.compile(r'Profile: Long frame: ([\d.]+) s \(eye ([^,]+),')
MAPLOAD = re.compile(r'Profile: Map "([^"]+)".*?(\d+(\.\d+)?) s')
MEMORY = re.compile(r'Memory: Map "([^"]+)" \(load \d+\): process (\d+) MB.*?(\d+) shader programs linked')


def norm(line):
    # the message without its numbers and quoted names' digits: one group
    # per kind of line
    return NUM.sub('#', line.strip())[:150]


def scan(path):
    r = {k: Counter() for k in KINDS}
    r['first'] = {}
    longs, loads, memory = [], [], []
    counts = Counter()
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            line = line.rstrip('\n')
            for k, rx in KINDS.items():
                # "0 images missing", "0 missing": counts that are fine
                if k == 'missing' and re.search(r'\b0 (\w+ )?missing', line):
                    continue
                if rx.search(line):
                    key = norm(line)
                    r[k][key] += 1
                    r['first'].setdefault(key, line.strip()[:220])
                    break
            m = LONG.search(line)
            if m:
                longs.append((float(m.group(1)), m.group(2), line))
            m = MEMORY.search(line)
            if m:
                memory.append((m.group(1), int(m.group(2)), int(m.group(3))))
            if 'Profile: Map "' in line:
                loads.append(line.strip()[:200])
            if 'Screenshot "' in line:
                counts['screenshots'] += 1
            if re.search(r'\bKilled \S+ \(', line):
                counts['monsters killed'] += 1
            if 'Player killed by' in line:
                counts['player deaths'] += 1
            if 'Game saved' in line:
                counts['saves'] += 1
    r['longs'], r['loads'], r['memory'], r['counts'] = longs, loads, memory, counts
    return r


def report(path, r, show_all):
    print('== %s' % path)
    for k in KINDS:
        c = r[k]
        if not c:
            continue
        print('%s: %d lines, %d kinds' % (k, sum(c.values()), len(c)))
        for key, n in c.most_common(None if show_all else 12):
            print('  %5d  %s' % (n, r['first'][key]))
    for name, mb, programs in r['memory']:
        print('map %s: process %d MB, %d shader programs linked' % (name, mb, programs))
    longs = r['longs']
    if longs:
        stalls = [l for l in longs if l[0] >= 0.3]
        print('long frames: %d (%.1f s in all), %d stalls of 0.3 s or more; the worst:' % (
            len(longs), sum(l[0] for l in longs), len(stalls)))
        for s, eye, line in sorted(longs, reverse=True)[:5]:
            tail = line.split('loaded:')[-1].strip()[:110] if 'loaded:' in line else ''
            print('  %.2f s at %s  %s' % (s, eye, tail))
    if r['counts']:
        print(', '.join('%s %d' % kv for kv in sorted(r['counts'].items())))


def diff(a, b):
    print('== differences (first -> second)')
    for k in KINDS:
        keys = set(a[k]) | set(b[k])
        rows = [(b[k][x] - a[k][x], x) for x in keys if a[k][x] != b[k][x]]
        for d, x in sorted(rows, key=lambda r: -abs(r[0]))[:15]:
            print('  %s %+d (%d -> %d)  %s' % (k, d, a[k][x], b[k][x], (b['first'].get(x) or a['first'].get(x))))
    for name in sorted(set(a['counts']) | set(b['counts'])):
        if a['counts'][name] != b['counts'][name]:
            print('  %s %d -> %d' % (name, a['counts'][name], b['counts'][name]))
    la, lb = a['longs'], b['longs']
    print('  long frames %d (%.1f s) -> %d (%.1f s)' % (len(la), sum(x[0] for x in la), len(lb), sum(x[0] for x in lb)))


def main(args):
    show_all = '--all' in args
    if show_all:
        args.remove('--all')
    if not args:
        args = [os.path.join(os.environ.get('LOCALAPPDATA', ''), 'castle-doom3', 'castle-doom3.log')]
    results = [scan(p) for p in args]
    for p, r in zip(args, results):
        report(p, r, show_all)
    if len(results) == 2:
        diff(*results)


if __name__ == '__main__':
    main(sys.argv[1:])
