"""Run CI's autotests (tools/ci_autotests.sh, run by the autotest job of
.github/workflows/build.yml) here on Windows: the same run_test calls and log checks, with the
game's log file (%LOCALAPPDATA%/castle-doom3/castle-doom3.log) copied to
test_output/<name>.log after each run (on Windows the game doesn't write
its log to stdout).

    python tools/ci_local.py [name ...]

With names, only those run_test calls run (and the checks after them).
--shard i/n runs every n-th test from the i-th; --emit prints the script
(unchanged, for CI's Linux job) instead of running it.
Set CD3_LIMIT_FPS=3 for CI's software rendering speed. The game runs minimized
and muted (--minimized --mute); CD3_CI_VISIBLE=1 shows its window.
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def step_script():
    return open(os.path.join(ROOT, 'tools', 'ci_autotests.sh'), encoding='utf-8').read().splitlines()


def select(lines, only=(), shard=None):
    """The script's lines for the run_test calls named in only (all without
    names) and, with shard (i, n), only every n-th test from the i-th (1
    based); a test's checks are the lines after its run_test line, up to
    the next one, and go with it."""
    out = []
    skipping = False
    index = -1
    for l in lines:
        m = re.match(r'\s*run_test (\S+) ', l)
        if m:
            index += 1
            skipping = (bool(only) and m.group(1) not in only) or \
                (shard is not None and index % shard[1] != shard[0] - 1)
        if not skipping:
            out.append(l)
    return out


def main():
    args = sys.argv[1:]
    shard = None
    emit = '--emit' in args
    if emit:
        args.remove('--emit')
    if '--shard' in args:
        i = args.index('--shard')
        shard = tuple(int(x) for x in args[i + 1].split('/'))
        del args[i:i + 2]
    lines = select(step_script(), set(args), shard)
    if emit:
        # the script as it is (CI's Linux job runs it with bash)
        sys.stdout.write('\n'.join(lines) + '\n')
        return
    log = os.path.join(os.environ['LOCALAPPDATA'], 'castle-doom3', 'castle-doom3.log').replace('\\', '/')
    out = []
    for l in lines:
        if 'xvfb-run' in l:
            # minimized and muted (screenshots render offscreen), unless
            # CD3_CI_VISIBLE=1
            flags = '' if os.environ.get('CD3_CI_VISIBLE') == '1' else '--mute --minimized '
            l = ('  env $runenv timeout 600 ./castle-doom3.exe %s--autotest "$map" "test_output/$name" --demo "$demo" || status=$?\n'
                 '  cp "%s" "test_output/$name.log"' % (flags, log))
        out.append(l)
    script = '\n'.join(out) + '\necho "CI autotests passed"\n'
    path = os.path.join(ROOT, 'test_output', 'ci_local.sh')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', newline='\n') as f:
        f.write(script)
    # Git Bash (a plain "bash" from Python on Windows may be WSL's)
    # sound off for the whole run (--mute too, unless CD3_CI_VISIBLE=1)
    env = dict(os.environ)
    if env.get('CD3_CI_VISIBLE') != '1':
        env['CD3_MUTE'] = '1'
    bash = os.environ.get('CD3_BASH', r'C:\Program Files\Git\bin\bash.exe')
    if not os.path.exists(bash):
        bash = 'bash'
    sys.exit(subprocess.call([bash, 'test_output/ci_local.sh'], cwd=ROOT, env=env))


if __name__ == '__main__':
    main()
