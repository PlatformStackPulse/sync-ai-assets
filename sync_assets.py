#!/usr/bin/env python3
"""
sync-assets — merge AI-assistant assets into their global homes.

Two commands:

  claude   Discover Claude assets (skills, agents, commands, workflows, scripts,
           schemas, registries, memory, docs, root files) under a source tree and
           merge-copy them into ~/.claude in the canonical layout.

  codex    Discover ChatGPT Codex assets (AGENTS.md, agents/*.toml, prompts,
           skills, rules) under a source tree and merge-copy them into ~/.codex.

Both commands DISCOVER -> print a tree -> MERGE (never delete, never touch
runtime/secret files). Mirrors sync-claude-assets.sh and sync-codex-assets.sh.

Usage:
  sync_assets.py claude [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
  sync_assets.py codex  [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]

SOURCE is the source root to scan; it defaults to the current directory.
"""
from __future__ import annotations

import argparse
import fnmatch
import os
import shutil
import sys
from pathlib import Path

# --------------------------------------------------------------------------- #
# colours (only when stdout is a tty)
# --------------------------------------------------------------------------- #
_TTY = sys.stdout.isatty()
def _c(code: str) -> str: return code if _TTY else ""
B, DIM, G, Y, C, R = (_c(x) for x in
    ("\033[1m", "\033[2m", "\033[32m", "\033[33m", "\033[36m", "\033[0m"))

PRUNE = {"node_modules", ".git"}  # never descend into these


# --------------------------------------------------------------------------- #
# generic filesystem helpers
# --------------------------------------------------------------------------- #
def find_dirs(root: Path, names: set[str]) -> list[Path]:
    """All directories whose basename is in `names` (pruning vendored trees)."""
    out: list[Path] = []
    for dp, dns, _ in os.walk(root):
        dns[:] = [d for d in dns if d not in PRUNE]
        if os.path.basename(dp) in names:
            out.append(Path(dp))
    return sorted(out)


def find_files(root: Path, name: str) -> list[Path]:
    """All files named exactly `name` (pruning vendored trees)."""
    out: list[Path] = []
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d not in PRUNE]
        if name in fns:
            out.append(Path(dp) / name)
    return sorted(out)


def excluded(name: str, patterns: list[str]) -> bool:
    return any(fnmatch.fnmatch(name, p) for p in patterns)


def copy_file(src: Path, dst: Path, force: bool) -> None:
    """Copy preserving mtime; skip if dest is newer unless --force (rsync -u)."""
    if force or not dst.exists() or src.stat().st_mtime > dst.stat().st_mtime:
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)


def merge_tree(src: Path, dst: Path, patterns: list[str], force: bool) -> None:
    """Recursively merge `src` into `dst` (no deletes, honouring excludes)."""
    if not src.is_dir():
        return
    for dp, dns, fns in os.walk(src):
        dns[:] = [d for d in dns if not excluded(d, patterns)]
        rel = os.path.relpath(dp, src)
        tgt = dst if rel == "." else dst / rel
        tgt.mkdir(parents=True, exist_ok=True)
        for fn in fns:
            if excluded(fn, patterns):
                continue
            copy_file(Path(dp) / fn, tgt / fn, force)


def dedup(items: list[str]) -> list[str]:
    return sorted(set(items))


def print_category(cat: str, items: list[str]) -> None:
    if not items:
        return
    print(f"{B}├─ {cat}/{R} {DIM}({len(items)}){R}")
    for i, it in enumerate(items):
        lead = "│  └─" if i == len(items) - 1 else "│  ├─"
        print(f"{lead} {it}")


def count_entries(d: Path) -> int:
    return len(list(d.iterdir())) if d.is_dir() else 0


def confirm(dest: Path, assume_yes: bool) -> bool:
    if assume_yes:
        return True
    try:
        ans = input(f"Merge these assets into {dest}? [y/N] ")
    except EOFError:
        return False
    return ans.strip().lower() == "y"


# --------------------------------------------------------------------------- #
# command: claude
# --------------------------------------------------------------------------- #
CLAUDE_CATEGORIES = ["agents", "commands", "workflows", "scripts",
                     "schemas", "registries", "memory", "docs"]
CLAUDE_ROOT_GLOBS = ["*.md", "*.yaml", "*.yml", "*.prompt"]
CLAUDE_EXCLUDES = [".DS_Store", "*.lock", "node_modules", ".git",
                   "settings.json", "settings.local.json",
                   "scheduled_tasks.lock", "__pycache__", "*.pyc"]
CLAUDE_ROOT_SKIP = {"settings.json", "settings.local.json"}


def cmd_claude(args: argparse.Namespace) -> int:
    src = Path(args.src).resolve()
    dest = Path(args.dest).expanduser()

    print(f"{B}Claude asset sync{R}")
    print(f"  {DIM}source     :{R} {src}")
    print(f"  {DIM}destination:{R} {dest}\n")

    containers = find_dirs(src, {".claude", ".agents"})
    skill_dirs = sorted({f.parent for f in find_files(src, "SKILL.md")})

    if not containers and not skill_dirs:
        print(f"No Claude assets found under {src}", file=sys.stderr)
        return 1

    print(f"{B}Discovered source containers (.claude / .agents):{R}")
    for c in containers:
        print(f"  {C}{c.relative_to(src)}{R}")
    print()
    print(f"{B}Discovered skill folders (with SKILL.md): {Y}{len(skill_dirs)}{R}\n")

    # planned tree
    print(f"{B}Planned merge into {dest} (canonical layout):{R}")
    print(f"{B}.claude/{R}")
    print_category("skills", dedup([d.name for d in skill_dirs]))
    for cat in CLAUDE_CATEGORIES:
        names: list[str] = []
        for c in containers:
            sub = c / cat
            if sub.is_dir():
                names += [p.name for p in sub.iterdir() if p.name != ".DS_Store"]
        print_category(cat, dedup(names))

    root_files: list[Path] = []
    for c in containers:
        if c.name != ".claude":
            continue
        for g in CLAUDE_ROOT_GLOBS:
            root_files += [p for p in c.iterdir() if p.is_file() and fnmatch.fnmatch(p.name, g)]
    root_names = dedup([p.name for p in root_files])
    if root_names:
        print(f"{B}└─ <root files>{R} {DIM}({len(root_names)}){R}")
        for n in root_names:
            print(f"   • {n}")
    print()

    if args.dry_run:
        print(f"{Y}--dry-run: nothing copied.{R}")
        return 0
    if not confirm(dest, args.yes):
        print("Aborted.")
        return 0

    print(f"\n{B}Copying...{R}")
    (dest / "skills").mkdir(parents=True, exist_ok=True)
    for d in skill_dirs:
        merge_tree(d, dest / "skills" / d.name, CLAUDE_EXCLUDES, args.force)
    print(f"  {G}✓{R} skills        ({len(skill_dirs)} folders)")

    for cat in CLAUDE_CATEGORIES:
        n = 0
        for c in containers:
            if (c / cat).is_dir():
                merge_tree(c / cat, dest / cat, CLAUDE_EXCLUDES, args.force)
                n += 1
        if n:
            print(f"  {G}✓{R} {cat:<13}({n} source(s))")

    for p in root_files:
        if p.name in CLAUDE_ROOT_SKIP or p.name.endswith(".lock"):
            continue
        copy_file(p, dest / p.name, args.force)
    print(f"  {G}✓{R} root files")

    print(f"\n{B}Result — {dest}:{R}")
    for cat in ["skills", *CLAUDE_CATEGORIES]:
        d = dest / cat
        if d.is_dir():
            print(f"  {C}{cat + '/':<12}{R} {count_entries(d)} entries")
    print(f"\n{G}{B}Done.{R} Claude assets merged into {dest}.")
    return 0


# --------------------------------------------------------------------------- #
# command: codex
# --------------------------------------------------------------------------- #
CODEX_KNOWN = ["agents", "prompts", "skills", "rules"]
CODEX_EXCLUDES = [".DS_Store", "*.lock", "node_modules", ".git",
                  "config.toml", "auth.json", "*.sqlite", "*.sqlite-shm",
                  "*.sqlite-wal", "installation_id", "session_index.jsonl",
                  ".codex-global-state.json*", "models_cache.json",
                  "__pycache__", "*.pyc", "sessions", "cache",
                  "shell_snapshots", "tmp", ".tmp"]
CODEX_SECRET_ROOT = {"config.toml", "auth.json", "installation_id",
                     "session_index.jsonl", "models_cache.json",
                     ".personality_migration"}


def _slug(rel_path: str) -> str:
    return rel_path.removesuffix("/AGENTS.md").replace("/", "-").replace(" ", "-")


def cmd_codex(args: argparse.Namespace) -> int:
    src = Path(args.src).resolve()
    dest = Path(args.dest).expanduser()

    print(f"{B}Codex asset sync{R}")
    print(f"  {DIM}source     :{R} {src}")
    print(f"  {DIM}destination:{R} {dest}\n")

    containers = find_dirs(src, {".codex"})
    agents_md = find_files(src, "AGENTS.md")
    if not containers and not agents_md:
        print(f"No Codex assets found under {src}", file=sys.stderr)
        return 1

    global_agents = [f for f in agents_md if (f.parent / ".codex").is_dir()]
    project_agents = [f for f in agents_md if not (f.parent / ".codex").is_dir()]

    print(f"{B}Discovered .codex containers:{R}")
    for c in containers or []:
        print(f"  {C}{c.relative_to(src)}{R}")
    if not containers:
        print(f"  {DIM}(none){R}")
    print(f"\n{B}Discovered AGENTS.md files: {Y}{len(agents_md)}{R}")
    for f in global_agents:
        print(f"  {G}global {R} {f.relative_to(src)}")
    for f in project_agents:
        print(f"  {DIM}project{R} {f.relative_to(src)}")
    print()

    # union of category subdir names, known order first then extras
    cat_set: set[str] = set()
    for c in containers:
        cat_set |= {p.name for p in c.iterdir() if p.is_dir()}
    ordered = [k for k in CODEX_KNOWN if k in cat_set] + \
              [x for x in sorted(cat_set) if x not in CODEX_KNOWN]

    print(f"{B}Planned merge into {dest} (canonical Codex layout):{R}")
    print(f"{B}.codex/{R}")
    if global_agents:
        print(f"{B}├─ AGENTS.md{R} {DIM}(<- {global_agents[0].relative_to(src)}){R}")
    for cat in ordered:
        names: list[str] = []
        for c in containers:
            sub = c / cat
            if sub.is_dir():
                names += [p.name for p in sub.iterdir() if p.name != ".DS_Store"]
        print_category(cat, dedup(names))
    if project_agents:
        print_category("AGENTS.d",
                       [f"{_slug(str(f.relative_to(src)))}.md" for f in project_agents])
    print()

    if args.dry_run:
        print(f"{Y}--dry-run: nothing copied.{R}")
        return 0
    if not confirm(dest, args.yes):
        print("Aborted.")
        return 0

    print(f"\n{B}Copying...{R}")
    dest.mkdir(parents=True, exist_ok=True)

    for cat in ordered:
        n = 0
        for c in containers:
            if (c / cat).is_dir():
                merge_tree(c / cat, dest / cat, CODEX_EXCLUDES, args.force)
                n += 1
        if n:
            print(f"  {G}✓{R} {cat}/  ({n} source(s))")

    # non-secret root files from each container
    for c in containers:
        for p in c.iterdir():
            if p.is_file() and p.name not in CODEX_SECRET_ROOT \
                    and ".sqlite" not in p.name and p.name != ".DS_Store":
                copy_file(p, dest / p.name, args.force)

    if global_agents:
        copy_file(global_agents[0], dest / "AGENTS.md", args.force)
        print(f"  {G}✓{R} AGENTS.md  (<- {global_agents[0].relative_to(src)})")
        for extra in global_agents[1:]:
            copy_file(extra, dest / "AGENTS.d" / f"{_slug(str(extra.relative_to(src)))}.md", args.force)

    if project_agents:
        for f in project_agents:
            copy_file(f, dest / "AGENTS.d" / f"{_slug(str(f.relative_to(src)))}.md", args.force)
        print(f"  {G}✓{R} AGENTS.d/  ({len(project_agents)} project file(s))")

    print(f"\n{B}Result — {dest}:{R}")
    if (dest / "AGENTS.md").is_file():
        print(f"  {C}AGENTS.md{R}")
    for cat in [*ordered, "AGENTS.d"]:
        d = dest / cat
        if d.is_dir():
            print(f"  {C}{cat + '/':<10}{R} {count_entries(d)} entries")
    print(f"\n{G}{B}Done.{R} Codex assets merged into {dest}.")
    return 0


# --------------------------------------------------------------------------- #
# argument parsing
# --------------------------------------------------------------------------- #
def add_common(p: argparse.ArgumentParser, default_dest: str) -> None:
    p.add_argument("source", nargs="?", default=None,
                   help="source root to scan (default: current directory)")
    p.add_argument("--src", default=None,
                   help="same as the positional SOURCE (back-compat alias)")
    p.add_argument("--dest", default=str(Path.home() / default_dest),
                   help=f"destination home (default: ~/{default_dest})")
    p.add_argument("--dry-run", action="store_true", help="discover + tree only; copy nothing")
    p.add_argument("--force", action="store_true", help="overwrite dest files even if newer")
    p.add_argument("-y", "--yes", action="store_true", help="skip confirmation prompt")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="sync-assets",
        description="Merge Claude/Codex assets into their global homes.")
    sub = parser.add_subparsers(dest="command", required=True)

    pc = sub.add_parser("claude", help="sync Claude assets into ~/.claude")
    add_common(pc, ".claude")
    pc.set_defaults(func=cmd_claude)

    px = sub.add_parser("codex", help="sync Codex assets into ~/.codex")
    add_common(px, ".codex")
    px.set_defaults(func=cmd_codex)

    args = parser.parse_args(argv)
    # positional SOURCE wins, then --src, then the current directory
    args.src = args.source or args.src or os.getcwd()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
