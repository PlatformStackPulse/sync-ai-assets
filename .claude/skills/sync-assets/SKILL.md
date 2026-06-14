---
name: sync-assets
description: Discover and merge Claude/Codex AI-assistant assets from any source tree into the global ~/.claude or ~/.codex homes. USE WHEN: syncing skills/agents/commands into ~/.claude, merging AGENTS.md/prompts into ~/.codex, distributing assistant config across machines or repos, dry-running an asset discovery tree. SKIP: editing the assets themselves, non-assistant file copying.
---

# sync-assets

`sync-assets` walks a **source tree**, discovers AI-assistant assets, prints a tree of what it
found, and **merge-copies** them into the user's global assistant home. It never deletes and
never overwrites runtime/secret files.

## Two subcommands

| Command | Discovers | Merges into | Canonical layout |
|---------|-----------|-------------|------------------|
| `claude` | every `.claude`/`.agents` dir, every folder containing `SKILL.md` | `~/.claude` | `skills/ agents/ commands/ workflows/ scripts/ schemas/ registries/ memory/ docs/` + root files (`CLAUDE.md`, `*.yaml`, `*.prompt`) |
| `codex` | every `.codex` dir, every `AGENTS.md` | `~/.codex` | `AGENTS.md agents/ prompts/ skills/ rules/`, project-local `AGENTS.md` → `AGENTS.d/<slug>.md` |

## The contract (identical in every run)

1. **DISCOVER** — walk `SOURCE`, pruning `node_modules` and `.git`.
2. **PRINT TREE** — show exactly what the merge will assemble.
3. **MERGE** — copy a file only if the destination is missing or older (`--force` overrides).
   Never delete. Never touch excluded/secret files.

## Usage

```bash
sync-assets claude [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
sync-assets codex  [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
```

- `SOURCE` is positional and defaults to the **current directory** (`--src DIR` is a
  back-compat alias; positional wins). Flags and `SOURCE` may appear in any order.
- `--dest` defaults to `~/.claude` / `~/.codex`.
- `--dry-run` stops after the tree — always dry-run first to verify discovery.
- `-y/--yes` skips the confirmation prompt (use in CI/scripts).

## Safety boundaries (never copied)

- **Always pruned:** `node_modules`, `.git`.
- **Claude excludes:** `settings.json`, `settings.local.json`, `*.lock`, `scheduled_tasks.lock`,
  `__pycache__`, `*.pyc`, `.DS_Store`.
- **Codex secrets/runtime:** `config.toml`, `auth.json`, `*.sqlite*`, `installation_id`,
  `session_index.jsonl`, `models_cache.json`, and dirs `sessions/ cache/ shell_snapshots/ tmp/`.

## Four implementations — keep them in lockstep

The tool exists as four behaviourally identical programs. A change to discovery rules, the
canonical layout, exclude/secret lists, or output **must land in all four**:

- `sync-claude-assets.sh` — bash, `claude` only
- `sync-codex-assets.sh` — bash, `codex` only
- `sync_assets.py` — Python, both subcommands
- `sync-assets-go/main.go` — Go, both subcommands (the primary distributable binary)

After editing, smoke-test each with `--dry-run` and confirm the printed trees match.
