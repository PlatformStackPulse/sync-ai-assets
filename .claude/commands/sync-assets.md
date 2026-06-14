---
description: Discover and merge AI-assistant assets from a source tree into ~/.claude or ~/.codex (dry-run first).
argument-hint: "[claude|codex] [SOURCE] [--force]"
---

Run the `sync-assets` tool in this repository to merge AI-assistant assets.

Arguments: `$ARGUMENTS` (e.g. `claude ~/projects`, `codex`, `claude . --force`).

Steps:

1. Parse `$ARGUMENTS`: first token is the subcommand (`claude` or `codex`, default `claude`);
   the next non-flag token is `SOURCE` (default: current directory); pass any `--force` through.
2. **Always dry-run first** to show the discovery tree and let the user confirm scope:
   ```bash
   ./sync-assets-go/bin/sync-assets <cmd> <SOURCE> --dry-run
   ```
   (Fall back to `make -C sync-assets-go build` then re-run, or `./sync_assets.py <cmd> <SOURCE> --dry-run`.)
3. Show the planned tree and confirm with the user before the real merge.
4. On confirmation, run the merge with `-y`:
   ```bash
   ./sync-assets-go/bin/sync-assets <cmd> <SOURCE> [--force] -y
   ```
5. Report the destination summary (entries per category) that the tool prints.

Never bypass the dry-run preview, and never pass `--force` unless the user explicitly asks to
overwrite newer destination files.
