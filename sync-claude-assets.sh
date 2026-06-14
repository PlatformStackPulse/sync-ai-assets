#!/usr/bin/env bash
#
# sync-claude-assets.sh
# ---------------------------------------------------------------------------
# Discover every Claude-related asset (skills, agents, commands, workflows,
# scripts, schemas, registries, memory, docs, and root config files) anywhere
# under a source tree, print them as a tree, then merge-copy them into the
# user's global Claude home (~/.claude) using the canonical Claude layout:
#
#   ~/.claude/
#   ├── agents/        all agent definitions
#   ├── commands/      all slash-command definitions (per-agent subfolders)
#   ├── skills/        all skill folders (each containing SKILL.md)
#   ├── workflows/     all workflow YAMLs
#   ├── scripts/       all helper scripts
#   ├── schemas/       all schema YAMLs
#   ├── registries/    all registry YAMLs
#   ├── memory/        institutional memory files
#   ├── docs/          governance / operational docs
#   └── <root files>   CLAUDE.md, *.yaml, *.prompt, ...
#
# Sources recognised (node_modules and .git are always ignored):
#   * any  .claude/  directory
#   * any  .agents/  directory
#   * any folder that directly contains a SKILL.md  (treated as one skill)
#
# The copy MERGES — it never deletes anything already in the destination, so
# live runtime dirs (sessions/, ide/, backups/, ...) are left untouched.
#
# Usage:
#   ./sync-claude-assets.sh [SOURCE] [--dest DIR] [--dry-run] [--force] [-y]
#
#   SOURCE        Source root to scan      (default: current directory)
#   --src DIR     Same as the positional SOURCE (back-compat alias)
#   --dest DIR    Destination Claude home  (default: $HOME/.claude)
#   --dry-run     Discover + print tree only; copy nothing
#   --force       Overwrite destination files even if newer
#   -y, --yes     Skip the confirmation prompt before copying
#   -h, --help    Show this help
# ---------------------------------------------------------------------------
set -euo pipefail

# ---- defaults --------------------------------------------------------------
SRC=""                       # resolved to the current directory after parsing
DEST="${HOME}/.claude"
DRY_RUN=0
FORCE=0
ASSUME_YES=0

# Category subdirectories merged by type (skills handled separately).
CATEGORIES=(agents commands workflows scripts schemas registries memory docs)
# Root-level files copied verbatim into the destination root.
ROOT_GLOBS=("*.md" "*.yaml" "*.yml" "*.prompt")
# Things we never copy.
EXCLUDES=(--exclude '.DS_Store' --exclude '*.lock' --exclude 'node_modules'
          --exclude '.git' --exclude 'settings.json' --exclude 'settings.local.json'
          --exclude 'scheduled_tasks.lock' --exclude '__pycache__' --exclude '*.pyc')

# ---- colours (only if stdout is a tty) -------------------------------------
if [[ -t 1 ]]; then
  B="\033[1m"; DIM="\033[2m"; G="\033[32m"; Y="\033[33m"; C="\033[36m"; R="\033[0m"
else
  B=""; DIM=""; G=""; Y=""; C=""; R=""
fi

usage() { sed -n '2,40p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0; }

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

echo -e "${B}Claude asset sync${R}"
echo -e "  ${DIM}source     :${R} $SRC"
echo -e "  ${DIM}destination:${R} $DEST"
echo

# ---- discovery -------------------------------------------------------------
# Container source dirs: every .claude and .agents folder (skip vendored trees).
mapfile -t CONTAINERS < <(
  find "$SRC" -type d \( -name .claude -o -name .agents \) \
       -not -path '*/node_modules/*' -not -path '*/.git/*' \
  | sort
)

# Skill folders: any directory directly holding a SKILL.md.
mapfile -t SKILL_DIRS < <(
  find "$SRC" -type f -name SKILL.md \
       -not -path '*/node_modules/*' -not -path '*/.git/*' \
  -exec dirname {} \; | sort -u
)

if [[ ${#CONTAINERS[@]} -eq 0 && ${#SKILL_DIRS[@]} -eq 0 ]]; then
  echo "No Claude assets found under $SRC" >&2
  exit 1
fi

rel() { local p="${1#"$SRC"/}"; [[ "$p" == "$1" ]] && echo "$p" || echo "$p"; }

echo -e "${B}Discovered source containers (.claude / .agents):${R}"
for c in "${CONTAINERS[@]}"; do echo -e "  ${C}$(rel "$c")${R}"; done
echo
echo -e "${B}Discovered skill folders (with SKILL.md): ${Y}${#SKILL_DIRS[@]}${R}"
echo

# ---- pretty tree of what WILL be assembled, grouped by category ------------
# Builds a deduplicated set of basenames per category across all containers.
declare -A SEEN
print_category() {
  local cat="$1"; shift
  local -a items=("$@")
  [[ ${#items[@]} -eq 0 ]] && return
  echo -e "${B}├─ ${cat}/${R} ${DIM}(${#items[@]})${R}"
  local i n="${#items[@]}"
  for ((i=0; i<n; i++)); do
    local lead="│  ├─"; [[ $i -eq $((n-1)) ]] && lead="│  └─"
    echo -e "${lead} ${items[i]}"
  done
}

echo -e "${B}Planned merge into ${DEST} (canonical layout):${R}"
echo -e "${B}.claude/${R}"

# skills
SKILL_NAMES=()
for d in "${SKILL_DIRS[@]}"; do SKILL_NAMES+=("$(basename "$d")"); done
mapfile -t SKILL_NAMES < <(printf '%s\n' "${SKILL_NAMES[@]}" | sort -u)
print_category "skills" "${SKILL_NAMES[@]}"

# other categories
for cat in "${CATEGORIES[@]}"; do
  names=()
  for c in "${CONTAINERS[@]}"; do
    [[ -d "$c/$cat" ]] || continue
    while IFS= read -r entry; do names+=("$(basename "$entry")"); done \
      < <(find "$c/$cat" -mindepth 1 -maxdepth 1 -not -name '.DS_Store')
  done
  [[ ${#names[@]} -eq 0 ]] && continue
  mapfile -t names < <(printf '%s\n' "${names[@]}" | sort -u)
  print_category "$cat" "${names[@]}"
done

# root files
rootfiles=()
for c in "${CONTAINERS[@]}"; do
  [[ "$(basename "$c")" == ".claude" ]] || continue
  for g in "${ROOT_GLOBS[@]}"; do
    while IFS= read -r f; do rootfiles+=("$(basename "$f")"); done \
      < <(find "$c" -mindepth 1 -maxdepth 1 -type f -name "$g")
  done
done
if [[ ${#rootfiles[@]} -gt 0 ]]; then
  mapfile -t rootfiles < <(printf '%s\n' "${rootfiles[@]}" | sort -u)
  echo -e "${B}└─ <root files>${R} ${DIM}(${#rootfiles[@]})${R}"
  for f in "${rootfiles[@]}"; do echo -e "   • $f"; done
fi
echo

if [[ $DRY_RUN -eq 1 ]]; then
  echo -e "${Y}--dry-run: nothing copied.${R}"
  exit 0
fi

# ---- confirm ---------------------------------------------------------------
if [[ $ASSUME_YES -eq 0 ]]; then
  read -r -p "Merge these assets into ${DEST}? [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
fi

RSYNC_OPTS=(-a "${EXCLUDES[@]}")
[[ $FORCE -eq 0 ]] && RSYNC_OPTS+=(--update)   # default: keep newer dest files

copy_dir() {  # copy_dir SRC_DIR DEST_DIR
  local s="$1" d="$2"
  [[ -d "$s" ]] || return 0
  mkdir -p "$d"
  rsync "${RSYNC_OPTS[@]}" "$s"/ "$d"/
}

echo
echo -e "${B}Copying...${R}"

# 1) skills — each SKILL.md folder becomes DEST/skills/<basename>/
mkdir -p "$DEST/skills"
for d in "${SKILL_DIRS[@]}"; do
  copy_dir "$d" "$DEST/skills/$(basename "$d")"
done
echo -e "  ${G}✓${R} skills        (${#SKILL_DIRS[@]} folders)"

# 2) typed categories from every container
for cat in "${CATEGORIES[@]}"; do
  n=0
  for c in "${CONTAINERS[@]}"; do
    if [[ -d "$c/$cat" ]]; then copy_dir "$c/$cat" "$DEST/$cat"; n=$((n+1)); fi
  done
  [[ $n -gt 0 ]] && echo -e "  ${G}✓${R} ${cat}$(printf '%*s' $((13-${#cat})) '')(${n} source(s))"
done

# 3) root files from .claude containers
for c in "${CONTAINERS[@]}"; do
  [[ "$(basename "$c")" == ".claude" ]] || continue
  for g in "${ROOT_GLOBS[@]}"; do
    find "$c" -mindepth 1 -maxdepth 1 -type f -name "$g" -print0 \
      | while IFS= read -r -d '' f; do
          base="$(basename "$f")"
          case "$base" in settings.json|settings.local.json|*.lock) continue ;; esac
          if [[ $FORCE -eq 1 || ! -e "$DEST/$base" || "$f" -nt "$DEST/$base" ]]; then
            cp -p "$f" "$DEST/$base"
          fi
        done
  done
done
echo -e "  ${G}✓${R} root files"

# ---- final tree of the destination asset categories ------------------------
echo
echo -e "${B}Result — ${DEST}:${R}"
for cat in skills agents commands workflows scripts schemas registries memory docs; do
  [[ -d "$DEST/$cat" ]] || continue
  cnt=$(find "$DEST/$cat" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
  printf "  %b%-12s%b %s entries\n" "$C" "$cat/" "$R" "$cnt"
done
echo
echo -e "${G}${B}Done.${R} Claude assets merged into ${DEST}."
