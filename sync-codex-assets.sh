#!/usr/bin/env bash
#
# sync-codex-assets.sh
# ---------------------------------------------------------------------------
# Discover every ChatGPT Codex asset (agent definitions, prompts, skills,
# rules, and AGENTS.md instruction files) anywhere under a source tree, print
# them as a tree, then merge-copy them into the user's global Codex home
# (~/.codex) using the canonical Codex layout:
#
#   ~/.codex/
#   ├── AGENTS.md      global instructions (from the canonical container)
#   ├── agents/        agent definitions (*.toml)
#   ├── prompts/       custom slash-command prompts (*.md)
#   ├── skills/        skill folders
#   ├── rules/         rule files (*.rules)
#   └── AGENTS.d/      project-local AGENTS.md files, kept for reference
#                      (namespaced; NOT auto-loaded by Codex)
#
# Sources recognised (node_modules and .git are always ignored):
#   * any  .codex/  directory  -> each immediate subdir merges by name,
#                                 each non-secret root file copies to ~/.codex
#   * AGENTS.md next to a .codex/  -> promoted to global ~/.codex/AGENTS.md
#   * any other AGENTS.md          -> copied to ~/.codex/AGENTS.d/<slug>.md
#
# The copy MERGES — it never deletes anything in the destination, and it never
# overwrites Codex runtime/secret files (config.toml, auth.json, *.sqlite, ...).
#
# Usage:
#   ./sync-codex-assets.sh [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
#
#   SOURCE        Source root to scan      (default: current directory)
#   --src DIR     Same as the positional SOURCE (back-compat alias)
#   --dest DIR    Destination Codex home   (default: $HOME/.codex)
#   --dry-run     Discover + print tree only; copy nothing
#   --force       Overwrite destination asset files even if newer
#   -y, --yes     Skip the confirmation prompt before copying
#   -h, --help    Show this help
# ---------------------------------------------------------------------------
set -euo pipefail

# ---- defaults --------------------------------------------------------------
SRC=""                       # resolved to the current directory after parsing
DEST="${HOME}/.codex"
DRY_RUN=0
FORCE=0
ASSUME_YES=0

# Preferred display order for known Codex category subdirs (others appended).
KNOWN_CATEGORIES=(agents prompts skills rules)

# Never copy these — Codex runtime state / secrets / caches.
EXCLUDES=(--exclude '.DS_Store' --exclude '*.lock' --exclude 'node_modules'
          --exclude '.git' --exclude 'config.toml' --exclude 'auth.json'
          --exclude '*.sqlite' --exclude '*.sqlite-shm' --exclude '*.sqlite-wal'
          --exclude 'installation_id' --exclude 'session_index.jsonl'
          --exclude '.codex-global-state.json*' --exclude 'models_cache.json'
          --exclude '__pycache__' --exclude '*.pyc' --exclude 'sessions'
          --exclude 'cache' --exclude 'shell_snapshots' --exclude 'tmp'
          --exclude '.tmp')

# Secret/runtime root-file basenames never copied into ~/.codex root.
SECRET_ROOT='config.toml auth.json installation_id session_index.jsonl
             models_cache.json .personality_migration'

# ---- colours ---------------------------------------------------------------
if [[ -t 1 ]]; then
  B="\033[1m"; DIM="\033[2m"; G="\033[32m"; Y="\033[33m"; C="\033[36m"; R="\033[0m"
else
  B=""; DIM=""; G=""; Y=""; C=""; R=""
fi

usage() { sed -n '2,42p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0; }

# ---- arg parsing -----------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --src)    SRC="$2"; shift 2 ;;
    --dest)   DEST="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --force)  FORCE=1; shift ;;
    -y|--yes) ASSUME_YES=1; shift ;;
    -h|--help) usage ;;
    -*) echo "Unknown option: $1" >&2; exit 2 ;;
    *) SRC="$1"; shift ;;          # positional SOURCE
  esac
done

SRC="$(cd "${SRC:-$(pwd)}" && pwd)"
command -v rsync >/dev/null 2>&1 || { echo "rsync is required but not found" >&2; exit 1; }

echo -e "${B}Codex asset sync${R}"
echo -e "  ${DIM}source     :${R} $SRC"
echo -e "  ${DIM}destination:${R} $DEST"
echo

# ---- discovery -------------------------------------------------------------
mapfile -t CONTAINERS < <(
  find "$SRC" -type d -name .codex \
       -not -path '*/node_modules/*' -not -path '*/.git/*' | sort
)
mapfile -t AGENTS_MD < <(
  find "$SRC" -type f -name AGENTS.md \
       -not -path '*/node_modules/*' -not -path '*/.git/*' | sort
)

if [[ ${#CONTAINERS[@]} -eq 0 && ${#AGENTS_MD[@]} -eq 0 ]]; then
  echo "No Codex assets found under $SRC" >&2
  exit 1
fi

rel() { echo "${1#"$SRC"/}"; }

# Classify each AGENTS.md: "global" if a sibling .codex/ exists, else project.
GLOBAL_AGENTS=()    # promoted to ~/.codex/AGENTS.md (first one wins)
PROJECT_AGENTS=()   # copied to ~/.codex/AGENTS.d/<slug>.md
for f in "${AGENTS_MD[@]}"; do
  if [[ -d "$(dirname "$f")/.codex" ]]; then GLOBAL_AGENTS+=("$f")
  else PROJECT_AGENTS+=("$f"); fi
done

slug() { rel "$1" | sed 's#/AGENTS.md$##; s#[/ ]#-#g'; }

echo -e "${B}Discovered .codex containers:${R}"
if [[ ${#CONTAINERS[@]} -eq 0 ]]; then echo -e "  ${DIM}(none)${R}"; fi
for c in "${CONTAINERS[@]}"; do echo -e "  ${C}$(rel "$c")${R}"; done
echo
echo -e "${B}Discovered AGENTS.md files: ${Y}${#AGENTS_MD[@]}${R}"
for f in "${GLOBAL_AGENTS[@]}";  do echo -e "  ${G}global ${R} $(rel "$f")"; done
for f in "${PROJECT_AGENTS[@]}"; do echo -e "  ${DIM}project${R} $(rel "$f")"; done
echo

# ---- planned tree ----------------------------------------------------------
print_category() {
  local cat="$1"; shift; local -a items=("$@")
  [[ ${#items[@]} -eq 0 ]] && return
  echo -e "${B}├─ ${cat}/${R} ${DIM}(${#items[@]})${R}"
  local i n="${#items[@]}"
  for ((i=0; i<n; i++)); do
    local lead="│  ├─"; [[ $i -eq $((n-1)) ]] && lead="│  └─"
    echo -e "${lead} ${items[i]}"
  done
}

# Collect the union of category subdir names across all containers.
CAT_SET=()
for c in "${CONTAINERS[@]}"; do
  while IFS= read -r d; do CAT_SET+=("$(basename "$d")"); done \
    < <(find "$c" -mindepth 1 -maxdepth 1 -type d)
done
mapfile -t CAT_SET < <(printf '%s\n' "${CAT_SET[@]}" | sort -u)
# Order: known categories first, then any extras.
ORDERED=()
for k in "${KNOWN_CATEGORIES[@]}"; do
  for x in "${CAT_SET[@]:-}"; do [[ "$x" == "$k" ]] && ORDERED+=("$k"); done
done
for x in "${CAT_SET[@]:-}"; do
  skip=0; for k in "${KNOWN_CATEGORIES[@]}"; do [[ "$x" == "$k" ]] && skip=1; done
  [[ $skip -eq 0 ]] && ORDERED+=("$x")
done

echo -e "${B}Planned merge into ${DEST} (canonical Codex layout):${R}"
echo -e "${B}.codex/${R}"
[[ ${#GLOBAL_AGENTS[@]} -gt 0 ]] && echo -e "${B}├─ AGENTS.md${R} ${DIM}(<- $(rel "${GLOBAL_AGENTS[0]}"))${R}"
for cat in "${ORDERED[@]:-}"; do
  names=()
  for c in "${CONTAINERS[@]}"; do
    [[ -d "$c/$cat" ]] || continue
    while IFS= read -r e; do names+=("$(basename "$e")"); done \
      < <(find "$c/$cat" -mindepth 1 -maxdepth 1 -not -name '.DS_Store')
  done
  [[ ${#names[@]} -eq 0 ]] && continue
  mapfile -t names < <(printf '%s\n' "${names[@]}" | sort -u)
  print_category "$cat" "${names[@]}"
done
if [[ ${#PROJECT_AGENTS[@]} -gt 0 ]]; then
  names=(); for f in "${PROJECT_AGENTS[@]}"; do names+=("$(slug "$f").md"); done
  print_category "AGENTS.d" "${names[@]}"
fi
echo

if [[ $DRY_RUN -eq 1 ]]; then
  echo -e "${Y}--dry-run: nothing copied.${R}"; exit 0
fi

# ---- confirm ---------------------------------------------------------------
if [[ $ASSUME_YES -eq 0 ]]; then
  read -r -p "Merge these assets into ${DEST}? [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
fi

RSYNC_OPTS=(-a "${EXCLUDES[@]}")
[[ $FORCE -eq 0 ]] && RSYNC_OPTS+=(--update)

copy_dir() { local s="$1" d="$2"; [[ -d "$s" ]] || return 0; mkdir -p "$d"; rsync "${RSYNC_OPTS[@]}" "$s"/ "$d"/; }
copy_file() {  # copy_file SRC DEST_PATH
  local s="$1" d="$2"
  if [[ $FORCE -eq 1 || ! -e "$d" || "$s" -nt "$d" ]]; then mkdir -p "$(dirname "$d")"; cp -p "$s" "$d"; fi
}

echo
echo -e "${B}Copying...${R}"
mkdir -p "$DEST"

# 1) category subdirs from every container
for cat in "${ORDERED[@]:-}"; do
  n=0
  for c in "${CONTAINERS[@]}"; do
    [[ -d "$c/$cat" ]] && { copy_dir "$c/$cat" "$DEST/$cat"; n=$((n+1)); }
  done
  [[ $n -gt 0 ]] && echo -e "  ${G}✓${R} ${cat}/  (${n} source(s))"
done

# 2) non-secret root files from each container
for c in "${CONTAINERS[@]}"; do
  while IFS= read -r f; do
    base="$(basename "$f")"; skip=0
    for s in $SECRET_ROOT; do [[ "$base" == "$s" ]] && skip=1; done
    [[ "$base" == *.sqlite* || "$base" == .DS_Store ]] && skip=1
    [[ $skip -eq 0 ]] && copy_file "$f" "$DEST/$base"
  done < <(find "$c" -mindepth 1 -maxdepth 1 -type f)
done

# 3) global AGENTS.md (first canonical wins)
if [[ ${#GLOBAL_AGENTS[@]} -gt 0 ]]; then
  copy_file "${GLOBAL_AGENTS[0]}" "$DEST/AGENTS.md"
  echo -e "  ${G}✓${R} AGENTS.md  (<- $(rel "${GLOBAL_AGENTS[0]}"))"
  # any extra global candidates beyond the first -> AGENTS.d to avoid clobber
  for ((i=1; i<${#GLOBAL_AGENTS[@]}; i++)); do
    copy_file "${GLOBAL_AGENTS[i]}" "$DEST/AGENTS.d/$(slug "${GLOBAL_AGENTS[i]}").md"
  done
fi

# 4) project-local AGENTS.md -> AGENTS.d/<slug>.md (reference, not auto-loaded)
if [[ ${#PROJECT_AGENTS[@]} -gt 0 ]]; then
  for f in "${PROJECT_AGENTS[@]}"; do copy_file "$f" "$DEST/AGENTS.d/$(slug "$f").md"; done
  echo -e "  ${G}✓${R} AGENTS.d/  (${#PROJECT_AGENTS[@]} project file(s))"
fi

# ---- result ----------------------------------------------------------------
echo
echo -e "${B}Result — ${DEST}:${R}"
[[ -f "$DEST/AGENTS.md" ]] && echo -e "  ${C}AGENTS.md${R}"
for cat in "${ORDERED[@]:-}" AGENTS.d; do
  [[ -d "$DEST/$cat" ]] || continue
  cnt=$(find "$DEST/$cat" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
  printf "  %b%-10s%b %s entries\n" "$C" "$cat/" "$R" "$cnt"
done
echo
echo -e "${G}${B}Done.${R} Codex assets merged into ${DEST}."
