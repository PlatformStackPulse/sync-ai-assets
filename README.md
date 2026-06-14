# sync-ai-assets

A small, dependency-free tool that **discovers AI-assistant assets** scattered anywhere under a
source tree and **merge-copies them into your global assistant homes** — `~/.claude` and
`~/.codex`. It is shipped as four behaviourally identical implementations (Go, Python, and two
Bash scripts) so you can run it however your environment prefers.

The guiding contract for every run is always the same:

> **DISCOVER → print a tree → MERGE.**
> The merge is rsync-like (copy only when the destination is missing or older), it **never
> deletes** anything in the destination, and it **never touches runtime/secret files.**

---

## Why this exists

Claude Code and ChatGPT Codex read shared config from a single global home (`~/.claude`,
`~/.codex`). In practice, useful skills, agents, commands, prompts, and `AGENTS.md` files end up
scattered across many repos and project folders. `sync-assets` walks any tree, finds those
assets by their well-known names/locations, and consolidates them into the canonical global
layout — without clobbering live session state or secrets.

---

## What gets discovered and where it goes

### `claude` command → `~/.claude`

| Discovered in the source | Merged into |
|--------------------------|-------------|
| any `.claude/` or `.agents/` directory | the matching canonical subfolders below |
| any directory directly containing a `SKILL.md` | `~/.claude/skills/<folder-name>/` |

Canonical destination layout:

```
~/.claude/
├── skills/       each SKILL.md folder, by basename
├── agents/       agent definitions
├── commands/     slash-command definitions
├── workflows/    workflow YAMLs
├── scripts/      helper scripts
├── schemas/      schema YAMLs
├── registries/   registry YAMLs
├── memory/       institutional memory files
├── docs/         governance / operational docs
└── <root files>  CLAUDE.md, *.yaml, *.yml, *.prompt (from .claude containers)
```

### `codex` command → `~/.codex`

| Discovered in the source | Merged into |
|--------------------------|-------------|
| any `.codex/` directory (its subdirs + non-secret root files) | the matching subfolders / `~/.codex` root |
| an `AGENTS.md` **next to** a `.codex/` (a "global" one) | `~/.codex/AGENTS.md` (first one wins) |
| any other `AGENTS.md` (a "project" one) | `~/.codex/AGENTS.d/<slug>.md` (reference only) |

Canonical destination layout:

```
~/.codex/
├── AGENTS.md     promoted global instructions
├── agents/       agent definitions (*.toml)
├── prompts/      custom slash-command prompts (*.md)
├── skills/       skill folders
├── rules/        rule files
└── AGENTS.d/     project-local AGENTS.md files, namespaced (NOT auto-loaded by Codex)
```

---

## Installation & usage

### Go CLI (primary distributable)

From [`sync-assets-go/`](sync-assets-go/):

```bash
make build      # compile ./bin/sync-assets (version embedded via -ldflags)
make install    # go install -> $GOBIN (or ~/go/bin)
make run ARGS="codex --dry-run"
```

Then:

```bash
sync-assets claude [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
sync-assets codex  [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
```

### Python or Bash (no build step)

```bash
./sync_assets.py claude [SOURCE] [--dry-run] [-y]
./sync-claude-assets.sh [SOURCE] [--dry-run] [-y]    # claude only; needs rsync
./sync-codex-assets.sh  [SOURCE] [--dry-run] [-y]    # codex only; needs rsync
```

### Arguments & flags (identical across all four)

| Arg / flag | Meaning |
|------------|---------|
| `SOURCE` (positional) | Root to scan. **Defaults to the current directory.** |
| `--src DIR` | Back-compat alias for `SOURCE` (positional wins if both given). |
| `--dest DIR` | Destination home. Default `~/.claude` or `~/.codex`. |
| `--dry-run` | Discover + print the tree only; copy nothing. Run this first. |
| `--force` | Overwrite destination files even if they are newer. |
| `-y`, `--yes` | Skip the confirmation prompt (for CI/scripts). |

`SOURCE` and flags may appear in **any order** in all four implementations.

---

## Repository layout

| Path | What it is |
|------|------------|
| [`sync-assets-go/`](sync-assets-go/) | The Go CLI — the primary, installable binary. |
| [`sync-assets-go/main.go`](sync-assets-go/main.go) | Whole program: both subcommands, discovery, merge, CLI. Stdlib-only. |
| [`sync-assets-go/Makefile`](sync-assets-go/Makefile) | `build`, `install`, `run`, `fmt`, `vet`, `test`, `clean` targets. |
| [`sync-assets-go/go.mod`](sync-assets-go/go.mod) | Module definition (`go 1.26.4`, no dependencies). |
| [`sync-assets-go/bin/`](sync-assets-go/bin/) | Build output (the compiled `sync-assets`). |
| [`sync_assets.py`](sync_assets.py) | Python port — both subcommands in one script (`argparse`). |
| [`sync-claude-assets.sh`](sync-claude-assets.sh) | Original Bash — `claude` command only (uses `rsync`). |
| [`sync-codex-assets.sh`](sync-codex-assets.sh) | Original Bash — `codex` command only (uses `rsync`). |
| [`.claude/`](.claude/) | This repo's own Claude assets (dogfooding — discoverable by the tool). |
| [`.claude/skills/sync-assets/SKILL.md`](.claude/skills/sync-assets/SKILL.md) | Skill describing the tool, contract, and safety boundaries. |
| [`.claude/commands/sync-assets.md`](.claude/commands/sync-assets.md) | Slash command that dry-runs then merges assets. |
| [`.claude/agents/asset-sync-agent.md`](.claude/agents/asset-sync-agent.md) | Agent that maintains the four implementations in lockstep. |
| [`CLAUDE.md`](CLAUDE.md) | Guidance for Claude Code working in this repo. |
| `README.md` | This file. |

---

## How the logic works

All four implementations share the same five-stage flow:

1. **Resolve `SOURCE`.** Positional arg → `--src` alias → current directory.
2. **Discover.** Walk the tree, skipping the pruned dirs (`node_modules`, `.git`):
   - *claude:* collect `.claude`/`.agents` containers and every directory that directly holds a
     `SKILL.md`.
   - *codex:* collect `.codex` containers and every `AGENTS.md`, classifying each `AGENTS.md` as
     **global** (a sibling `.codex/` exists) or **project** (everything else).
3. **Plan & print.** Build a deduplicated, sorted tree of what the merge will assemble per
   category, and print it. `--dry-run` stops here.
4. **Confirm.** Prompt `Merge these assets into <dest>? [y/N]` unless `-y` is given.
5. **Merge.** For each category, recursively copy into the canonical destination:
   - A file is copied only if the destination is **missing or older** than the source — unless
     `--force`. Bash uses `rsync --update`; Python/Go reimplement this via mtime comparison in
     `copy_file`/`copyFile`.
   - Excluded and secret/runtime files are skipped (see below). Nothing is ever deleted.

### Safety boundaries (never copied)

- **Always pruned:** `node_modules`, `.git`.
- **Claude excludes:** `settings.json`, `settings.local.json`, `*.lock`,
  `scheduled_tasks.lock`, `__pycache__`, `*.pyc`, `.DS_Store`.
- **Codex secrets/runtime:** `config.toml`, `auth.json`, `*.sqlite*`, `installation_id`,
  `session_index.jsonl`, `models_cache.json`, `.codex-global-state.json*`,
  `.personality_migration`, and the dirs `sessions/ cache/ shell_snapshots/ tmp/`.

---

## Contributing — keep the four in lockstep

The four implementations are deliberate ports of each other. **A change to discovery rules, the
canonical layout, the exclude/secret lists, the merge timestamp rule, or the CLI surface is not
complete until it lands in all four** (`sync-claude-assets.sh`, `sync-codex-assets.sh`,
`sync_assets.py`, `sync-assets-go/main.go`).

Before opening a PR:

```bash
cd sync-assets-go && go build ./... && go vet ./... && gofmt -l .   # expect no output
python3 -c "import ast; ast.parse(open('../sync_assets.py').read())"
bash -n ../sync-claude-assets.sh ../sync-codex-assets.sh
# then smoke-test each with --dry-run and confirm the printed trees match
```

---

## Appendix: workstation setup

Install a shell theme and fonts: <https://github.com/romkatv/powerlevel10k#installation>

```bash
# macOS
brew install eza bat fzf ripgrep zoxide btop zsh-autosuggestions zsh-syntax-highlighting
```
