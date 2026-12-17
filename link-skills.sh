#!/usr/bin/env bash
# Link a project's .claude/skills to the shared copies in this repo.
#
#   ./link-skills.sh [--dry-run] [--replace] <project-folder> [more folders...]
#
# - Identical copies are moved to <project>/.claude/skills-backup-<timestamp>/ and linked.
# - Copies that differ from this repo are skipped, so unpromoted edits are never lost.
#   Use --replace to back them up and link anyway.
# - Skills that exist only in the project are left alone.
set -euo pipefail

TEMPLATE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
DRY=0; REPLACE=0; PROJECTS=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --replace) REPLACE=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    -*) echo "Unknown option: $arg" >&2; exit 2 ;;
    *) PROJECTS+=("$arg") ;;
  esac
done
if [ "${#PROJECTS[@]}" -eq 0 ]; then sed -n '2,10p' "$0" >&2; exit 2; fi

STAMP="$(date +%Y%m%d-%H%M%S)"
STATUS=0
for project in "${PROJECTS[@]}"; do
  if [ ! -d "$project" ]; then echo "Not a folder: $project" >&2; STATUS=1; continue; fi
  project="$(cd "$project" && pwd -P)"
  if [ "$project" = "$TEMPLATE" ]; then echo "Skipping the template itself" >&2; continue; fi
  echo "$(basename "$project")"
  if [ -L "$project/.claude/skills" ] || [ -L "$project/.claude" ]; then
    echo "  skipped: .claude or .claude/skills is already a link" >&2; STATUS=1; continue
  fi

  # Side-by-side folders get relative links, which survive moving the parent folder.
  if [ "$(dirname "$project")" = "$(dirname "$TEMPLATE")" ]; then
    base="../../../$(basename "$TEMPLATE")/.claude/skills"
  else
    base="$TEMPLATE/.claude/skills"
  fi

  for source in "$TEMPLATE"/.claude/skills/*/; do
    name="$(basename "$source")"
    target="$project/.claude/skills/$name"
    if [ -L "$target" ]; then
      if [ "$target" -ef "$source" ]; then echo "  ok       $name"
      else echo "  SKIPPED  $name (links somewhere else)"; STATUS=1; fi
      continue
    fi
    if [ -e "$target" ]; then
      if ! diff -rq -x __pycache__ -x .DS_Store "$source" "$target" >/dev/null && [ "$REPLACE" -eq 0 ]; then
        echo "  SKIPPED  $name (differs from this repo; promote the edits or use --replace)"
        STATUS=1; continue
      fi
      if [ "$DRY" -eq 0 ]; then
        mkdir -p "$project/.claude/skills-backup-$STAMP"
        mv "$target" "$project/.claude/skills-backup-$STAMP/$name"
      fi
    fi
    if [ "$DRY" -eq 0 ]; then
      mkdir -p "$project/.claude/skills"
      ln -s "$base/$name" "$target"
      echo "  linked   $name"
    else
      echo "  would link $name"
    fi
  done
done
exit "$STATUS"
