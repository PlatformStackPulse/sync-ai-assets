# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

`sync-assets` discovers AI-assistant assets scattered anywhere under a source tree and
merge-copies them into the user's global assistant home. It has two subcommands:

- **`claude`** — finds every `.claude`/`.agents` container and every folder containing a
  `SKILL.md`, then merges them into `~/.claude` in the canonical layout
  (`skills/ agents/ commands/ workflows/ scripts/ schemas/ registries/ memory/ docs/` plus
  root files like `CLAUDE.md`, `*.yaml`, `*.prompt`).
- **`codex`** — finds every `.codex` container and every `AGENTS.md`, then merges them into
  `~/.codex` (`AGENTS.md agents/ prompts/ skills/ rules/`, with project-local `AGENTS.md`
  files namespaced into `AGENTS.d/<slug>.md`).

Every run follows the same contract: **DISCOVER → print a tree → MERGE**. The merge is
rsync-like (`copy if dest missing or src newer`, unless `--force`); it **never deletes**
anything in the destination and **never touches runtime/secret files**.

## Critical: four implementations must stay behaviorally identical

The same tool is implemented four ways, and a change to one is incomplete until the others
match:

| File | Role |
|------|------|
| [sync-claude-assets.sh](sync-claude-assets.sh) | Original bash — `claude` command only |
| [sync-codex-assets.sh](sync-codex-assets.sh) | Original bash — `codex` command only |
| [sync_assets.py](sync_assets.py) | Python port — both commands as subcommands |
| [sync-assets-go/main.go](sync-assets-go/main.go) | Go port — both commands as subcommands |

The Python and Go versions are direct ports of the two bash scripts and deliberately mirror
their function names, control flow, and output formatting (the colour helpers, `print_category`
tree drawing, discovery order, etc.). When you change discovery rules, the canonical layout,
exclude lists, or output, **apply the edit across all four files**.

### Things that must agree exactly across implementations

- **Exclude / secret lists.** Each impl hard-codes what it refuses to copy. Claude skips
  `settings.json`, `settings.local.json`, `*.lock`, `__pycache__`, etc. Codex skips
  `config.toml`, `auth.json`, `*.sqlite*`, `installation_id`, `session_index.jsonl`,
  `models_cache.json`, and runtime dirs (`sessions`, `cache`, `shell_snapshots`, `tmp`). These
  lists are the safety boundary — keep them synchronized and never narrow them casually.
- **Pruned trees.** `node_modules` and `.git` are never descended into, anywhere.
- **Discovery semantics.** Claude: `.claude`/`.agents` dirs + any dir holding `SKILL.md`.
  Codex: `.codex` dirs + `AGENTS.md` classified as *global* (a sibling `.codex/` exists →
  promoted to `~/.codex/AGENTS.md`, first one wins) vs *project* (→ `AGENTS.d/<slug>.md`).
- **Merge timestamp rule.** Default copies only when dest is missing or `src mtime > dest
  mtime`; `--force` overrides. Bash uses `rsync --update`; Python/Go reimplement this in
  `copy_file`/`copyFile`.

## Common commands

The Go CLI is the primary artifact. From [sync-assets-go/](sync-assets-go/):

```bash
make build                       # compile ./bin/sync-assets (embeds version via -ldflags)
make install                     # go install -> $GOBIN (or ~/go/bin)
make run ARGS="codex --dry-run"  # run without installing
make fmt                         # gofmt -w .
make vet                         # go vet ./...
make test                        # go test ./...  (no tests exist yet)
make clean
```

Run the equivalent Python or bash implementations directly:

```bash
./sync_assets.py claude --dry-run
./sync-claude-assets.sh --src . --dest ~/.claude -y
./sync-codex-assets.sh --dry-run
```

The source root is a **positional `SOURCE` argument** that defaults to the current directory
(`--src DIR` is kept as a back-compat alias; positional wins if both are given). Flags and
`SOURCE` may appear in any order in all four implementations — the Go CLI uses a parse loop
(`parseArgs`) to allow flags after the positional, since `flag.Parse` otherwise stops at the
first non-flag token. Other shared flags: `--dest DIR` (default `~/.claude` or `~/.codex`),
`--dry-run`, `--force`, `-y/--yes`.

## Notes

- Go module is stdlib-only (`go 1.26.4`, no dependencies) — keep it that way; the ports
  intentionally avoid third-party packages.
- Bash scripts require `rsync` on PATH; Python/Go do the copying natively.
- `--dry-run` always exits after printing the planned tree — use it to verify discovery before
  any real merge.
- Committed binaries (`sync-assets-go/bin/sync-assets`, `sync-assets-go/sync-assets`) are build
  outputs; rebuild rather than editing them.
```
