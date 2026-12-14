"""Compare the entities alive in a map with dhewm3's at the same game time.

The port's console `census <file>` writes a line per map entity and script
spawned entity (name, class, state: alive, spawned, removed, picked,
carried, inhibited, spawnfunc, nodef, dead; the actors' script state and health). dhewm3's console
`listEntities` and `listMonsters` print what it has spawned; its log
(Documents\\My Games\\dhewm3\\dhewm3log.txt) keeps them unwrapped.

  python tools/map_census.py cfg <out.cfg> [--seconds 10] [--frames-per-second 400]
      dhewm3's console script: listings at several points, each after
      "echo CENSUS_TIME" and its game time (sys.getTime() through the
      console's script command: dhewm3's wait counts rendered frames, several
      a game tic, so it can't measure game time)
  python tools/map_census.py pick <dhewm3log.txt> <seconds> <out>
      the listing nearest that game time, to <out>; prints its time
  python tools/map_census.py compare <port census> <dhewm3log.txt> [--out <file>]
      what differs: entities one side has and the other doesn't, the
      monsters' deaths and script states, dhewm3's runtime entities
  python tools/map_census.py table <dir> <out.md>
      a table of every <map>_census.txt in <dir>

tools/dhewm3_census.ps1 runs both games on a list of maps.
"""
import argparse
import collections
import os
import re
import sys

# what is there in Doom 3 at the time of the census
PRESENT = {"alive", "spawned", "dead", "carried"}

ENTITY_RE = re.compile(r"^\s*(\d+): (\S+)\s+(\S+)\s+(.+?)\s*$")
# dhewm3 renames these to their location text: matched by count
RENAMED_CLASSES = {"info_location"}
MONSTER_RE = re.compile(r"^\s*(\d+): (\S+)\s+(\S+)\s+(.*?)\s+move: (\d+)\s*$")


def read_port(path):
    result = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 3 or not parts[0]:
                continue
            extra = parts[3] if len(parts) > 3 else ""
            result[parts[0].lower()] = {"name": parts[0], "class": parts[1].lower(),
                                        "state": parts[2], "extra": extra}
    return result


def read_dhewm3(path):
    """The last listEntities and listMonsters of a dhewm3 log."""
    entities, monsters = {}, {}
    section = None
    current_e, current_m = {}, {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if line.startswith(" Num  EntityDef") and "Class" in line:
                section, current_e = "e", {}
                continue
            if line.startswith(" Num  EntityDef"):
                section, current_m = "m", {}
                continue
            if line.startswith("...") and section == "e" and "entities" in line:
                entities, section = current_e, None
                continue
            if line.startswith("...") and section == "m" and "monsters" in line:
                monsters, section = current_m, None
                continue
            if section == "e":
                m = ENTITY_RE.match(line)
                if m:
                    current_e[m.group(4).lower()] = {"num": int(m.group(1)), "def": m.group(2).lower(),
                                                     "class": m.group(3), "name": m.group(4)}
            elif section == "m":
                m = MONSTER_RE.match(line)
                if m:
                    state = m.group(4)
                    func = state.split("::")[-1] if "::" in state else state
                    current_m[m.group(3).lower()] = {"def": m.group(2).lower(), "state": state,
                                                     "func": func, "move": int(m.group(5))}
    return entities, monsters


def port_state_func(extra):
    for word in extra.split():
        if word.startswith("state_") or word.startswith("Legs_") or word.startswith("Torso_"):
            return word
    return ""


def compare(port, d_entities, d_monsters):
    """Returns (summary dict, report lines)."""
    lines = []
    only_dhewm3 = []      # dhewm3 has it, the port removed / didn't spawn it
    only_port = []        # the port has it, dhewm3 doesn't
    runtime = collections.Counter()
    renamed = collections.Counter()
    for key, d in d_entities.items():
        if d["def"] in RENAMED_CLASSES:
            renamed[d["def"]] += 1
            continue
        p = port.get(key)
        if p is None:
            runtime[d["def"]] += 1
        elif p["state"] not in PRESENT:
            only_dhewm3.append((p["name"], p["class"], p["state"], d["class"]))
    port_renamed = collections.Counter()
    spawned_matched = 0
    for key, p in port.items():
        if p["class"] in RENAMED_CLASSES:
            if p["state"] in PRESENT:
                port_renamed[p["class"]] += 1
            continue
        if p["state"] in PRESENT and key not in d_entities:
            # script spawns and actors' def_attach props (dhewm3 names them
            # idAnimated_<class>_<number>, the port <actor>_def_attach):
            # named differently in dhewm3, matched by class
            if (p["state"] == "spawned" or "_def_attach" in p["name"]) and runtime[p["class"]] > 0:
                runtime[p["class"]] -= 1
                spawned_matched += 1
                continue
            only_port.append((p["name"], p["class"], p["state"]))
    for c in sorted(set(renamed) | set(port_renamed)):
        if renamed[c] != port_renamed[c]:
            only_port.append(("(%d against dhewm3's %d)" % (port_renamed[c], renamed[c]), c, "count"))
    # monsters: dead on one side only, script states that differ
    dead_diff, state_diff = [], []
    for key, d in d_monsters.items():
        p = port.get(key)
        if p is None or p["state"] not in PRESENT:
            continue
        d_dead = d["func"].lower() in ("state_killed", "state_dead") or "killed" in d["func"].lower()
        p_dead = p["state"] == "dead"
        if d_dead != p_dead:
            dead_diff.append((p["name"], p["state"], d["state"]))
        pf = port_state_func(p["extra"])
        if pf and d["func"] != "state" and pf != d["func"]:
            state_diff.append((p["name"], pf, d["func"]))
    present = sum(1 for p in port.values() if p["state"] in PRESENT)
    matched = sum(1 for k, p in port.items()
                  if p["state"] in PRESENT and k in d_entities and p["class"] not in RENAMED_CLASSES)
    matched += sum(min(renamed[c], port_renamed[c]) for c in renamed)
    matched += spawned_matched
    summary = {
        "port": present, "dhewm3": len(d_entities), "matched": matched,
        "only_dhewm3": len(only_dhewm3), "only_port": len(only_port),
        "runtime": sum(runtime.values()), "monsters_dhewm3": len(d_monsters),
        "dead_diff": len(dead_diff), "state_diff": len(state_diff),
    }
    lines.append("Census: port %(port)d entities present, dhewm3 %(dhewm3)d, %(matched)d in both; "
                 "%(only_dhewm3)d only in dhewm3, %(only_port)d only in the port, "
                 "%(runtime)d dhewm3 runtime entities; %(monsters_dhewm3)d dhewm3 monsters, "
                 "%(dead_diff)d dead on one side, %(state_diff)d other script states" % summary)
    if only_dhewm3:
        lines.append("")
        lines.append("In dhewm3, not in the port (port state, dhewm3 class):")
        for n, c, s, dc in sorted(only_dhewm3):
            lines.append("  %s (%s): %s; dhewm3 %s" % (n, c, s, dc))
    if only_port:
        lines.append("")
        lines.append("In the port, not in dhewm3 (removed there, or never spawned):")
        by_class = collections.defaultdict(list)
        for n, c, s in only_port:
            by_class[c].append(n if s == "alive" else "%s (%s)" % (n, s))
        for c in sorted(by_class):
            names = sorted(by_class[c])
            lines.append("  %s: %d: %s" % (c, len(names), ", ".join(names[:12]) + (" ..." if len(names) > 12 else "")))
    if dead_diff:
        lines.append("")
        lines.append("Dead on one side only (port, dhewm3):")
        for n, ps, ds in sorted(dead_diff):
            lines.append("  %s: %s; %s" % (n, ps, ds))
    if state_diff:
        lines.append("")
        lines.append("Other script states (port, dhewm3):")
        for n, pf, df in sorted(state_diff):
            lines.append("  %s: %s; %s" % (n, pf, df))
    if +runtime:
        lines.append("")
        lines.append("dhewm3 runtime entities (not map entities) by def:")
        lines.append("  " + ", ".join("%s %d" % (k, v) for k, v in runtime.most_common() if v > 0))
    return summary, lines


def cmd_cfg(args):
    # listings up to twice the time at the guessed frame rate: one of them
    # is near it, and the port takes its census at that listing's own time
    step = max(1, int(round(args.seconds * args.frames_per_second / args.listings * 2)))
    lines = list(args.pre)
    for _ in range(args.listings):
        lines += ["wait %d" % step, "echo CENSUS_TIME", "script sys.println( sys.getTime() );",
                  "listEntities", "listMonsters"]
    lines.append("quit")
    with open(args.out, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def read_listings(path):
    """[(game time, [lines])] of a dhewm3 log written by a cfg script."""
    result = []
    current = None
    want_time = False
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if line.strip() == "CENSUS_TIME":
                current = [None, []]
                result.append(current)
                want_time = True
                continue
            if current is None:
                continue
            if want_time:
                try:
                    current[0] = float(line.strip())
                    want_time = False
                    continue
                except ValueError:
                    pass
            current[1].append(line)
    return [(t, l) for t, l in result if t is not None]


def cmd_pick(args):
    listings = read_listings(args.dhewm3)
    if not listings:
        sys.exit("no CENSUS_TIME listings in %s" % args.dhewm3)
    time, lines = min(listings, key=lambda x: abs(x[0] - args.seconds))
    with open(args.out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("%.3f" % time)


def cmd_compare(args):
    port = read_port(args.port)
    d_entities, d_monsters = read_dhewm3(args.dhewm3)
    if not d_entities:
        sys.exit("no listEntities output in %s" % args.dhewm3)
    summary, lines = compare(port, d_entities, d_monsters)
    text = "\n".join(lines) + "\n"
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            f.write(text)
    print(lines[0])
    if not args.out:
        sys.stdout.write("\n".join(lines[1:]) + "\n")


def cmd_table(args):
    rows = []
    for name in sorted(os.listdir(args.dir)):
        if not name.endswith("_census.txt"):
            continue
        with open(os.path.join(args.dir, name), encoding="utf-8") as f:
            first = f.readline()
        nums = [int(x) for x in re.findall(r"(\d+)", first.replace("dhewm3", "dhewm"))]
        if len(nums) < 9:
            continue
        rows.append((name[:-len("_census.txt")], nums))
    with open(args.out, "w", encoding="utf-8") as f:
        f.write("| Map | Port | dhewm3 | Both | Only dhewm3 | Only port | dhewm3 runtime | dhewm3 monsters | Dead on one side | Other states |\n")
        f.write("|---|---|---|---|---|---|---|---|---|---|\n")
        for m, n in rows:
            f.write("| %s | %s |\n" % (m, " | ".join(str(x) for x in n[:9])))
    print("%d maps in %s" % (len(rows), args.out))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("cfg")
    a.add_argument("out")
    a.add_argument("--seconds", type=float, default=10)
    a.add_argument("--frames-per-second", type=float, default=400,
                   help="dhewm3's rendered frames a second of game time (a guess)")
    a.add_argument("--listings", type=int, default=10)
    a.add_argument("--pre", action="append", default=["god", "notarget"],
                   help="console lines before the listings")
    a.set_defaults(func=cmd_cfg)
    a = sub.add_parser("pick")
    a.add_argument("dhewm3")
    a.add_argument("seconds", type=float)
    a.add_argument("out")
    a.set_defaults(func=cmd_pick)
    a = sub.add_parser("compare")
    a.add_argument("port")
    a.add_argument("dhewm3")
    a.add_argument("--out")
    a.set_defaults(func=cmd_compare)
    a = sub.add_parser("table")
    a.add_argument("dir")
    a.add_argument("out")
    a.set_defaults(func=cmd_table)
    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
