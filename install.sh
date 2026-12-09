#!/usr/bin/env bash
# cc-memory installer. Idempotent: running it again updates in place.
#
#   curl -fsSL https://raw.githubusercontent.com/pavlo-petrychenko/cc-memory/main/install.sh | bash
#   ./install.sh [flags]
#
# Flags:
#   --dry-run              print every change, write nothing
#   --yes                  no questions; use defaults and flags
#   --ref <tag|branch>     what to install when run from a pipe (default: newest v* tag, else main)
#   --uninstall            remove what the installer wired (`memory uninstall`); vaults and registry stay
#   --workspace <name> --match <dir> --kb <vault dir>
#                          register a first workspace (asked for when --yes is absent)
#   --agents <list>        passed through to `memory install` (claude,pi)
#   --help                 this text
#
# Run from a pipe, it clones the repo to ~/.local/share/cc-memory (override CC_MEMORY_DIR)
# and runs itself from there. The build comes first: the installed shim and every
# registered hook point at dist/memory.js by absolute path.
set -euo pipefail

REPO_URL="${CC_MEMORY_REPO_URL:-https://github.com/pavlo-petrychenko/cc-memory}"
DEST="${CC_MEMORY_DIR:-$HOME/.local/share/cc-memory}"

DRY=0 YES=0 UNINSTALL=0 REF="" WS_NAME="" WS_MATCH="" WS_KB="" AGENTS=""

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]:-$0}" 2>/dev/null | sed '$d;s/^# \{0,1\}//' ; }

if [ -t 1 ]; then G=$'\033[32m' Y=$'\033[33m' R=$'\033[31m' D=$'\033[2m' Z=$'\033[0m'; else G="" Y="" R="" D="" Z=""; fi
ok() { printf '%s✓%s %s\n' "$G" "$Z" "$*"; }
warn() { printf '%s!%s %s\n' "$Y" "$Z" "$*"; }
die() { printf '%s✗%s %s\n' "$R" "$Z" "$*" >&2; exit 1; }
would() { printf '%s·%s would %s\n' "$D" "$Z" "$*"; }

need_val() { [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes|-y) YES=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --ref) need_val "$@"; REF="$2"; shift ;;
    --workspace) need_val "$@"; WS_NAME="$2"; shift ;;
    --match) need_val "$@"; WS_MATCH="$2"; shift ;;
    --kb) need_val "$@"; WS_KB="$2"; shift ;;
    --agents) need_val "$@"; AGENTS="$2"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) die "unknown flag: $1 (see --help)" ;;
  esac
  shift
done

# --- bootstrap: run from a pipe (no repo around the script) -> clone, then re-run from the clone ---
SELF="${BASH_SOURCE[0]:-}"
HERE=""
if [ -n "$SELF" ] && [ -f "$SELF" ]; then HERE="$(cd "$(dirname "$SELF")" && pwd)"; fi
if [ -z "$HERE" ] || [ ! -f "$HERE/package.json" ] || [ ! -d "$HERE/src" ]; then
  if [ "$UNINSTALL" = 1 ]; then
    # Uninstall uses the clone that is already installed; it never fetches or switches ref.
    [ -f "$DEST/install.sh" ] || die "nothing to uninstall: $DEST is not installed"
    if [ "$DRY" = 1 ]; then exec bash "$DEST/install.sh" --uninstall --dry-run; fi
    exec bash "$DEST/install.sh" --uninstall
  fi
  command -v git >/dev/null 2>&1 || die "git is required"
  if [ -d "$DEST/.git" ]; then
    ACTION="update $DEST"
  else
    ACTION="clone $REPO_URL to $DEST"
  fi
  if [ "$DRY" = 1 ]; then
    would "$ACTION at ${REF:-the newest v* tag, else main}"
    would "run the installer from there (build, shim, skills, hooks, registry)"
    exit 0
  fi
  if [ -d "$DEST/.git" ]; then
    git -C "$DEST" fetch --quiet --tags --force origin || die "git fetch failed in $DEST"
  else
    mkdir -p "$(dirname "$DEST")"
    git clone --quiet "$REPO_URL" "$DEST" || die "git clone $REPO_URL failed"
  fi
  if [ -z "$REF" ]; then
    REF="$(git -C "$DEST" tag -l 'v*' --sort=-v:refname | head -1)"
    [ -n "$REF" ] || REF="main"
  fi
  if git -C "$DEST" show-ref --verify --quiet "refs/remotes/origin/$REF"; then
    git -C "$DEST" checkout --quiet -B "$REF" "origin/$REF" || die "cannot check out $REF"
  else
    git -C "$DEST" checkout --quiet "$REF" || die "ref not found: $REF"
  fi
  ok "source $REF ($(git -C "$DEST" rev-parse --short HEAD))"
  args=()
  [ "$YES" = 1 ] && args+=(--yes)
  [ "$UNINSTALL" = 1 ] && args+=(--uninstall)
  [ -n "$WS_NAME" ] && args+=(--workspace "$WS_NAME")
  [ -n "$WS_MATCH" ] && args+=(--match "$WS_MATCH")
  [ -n "$WS_KB" ] && args+=(--kb "$WS_KB")
  [ -n "$AGENTS" ] && args+=(--agents "$AGENTS")
  exec bash "$DEST/install.sh" ${args[@]+"${args[@]}"}
fi

cd "$HERE"
LOG="$(mktemp)"; trap 'rm -f "$LOG"' EXIT
STATE_DIR="$DEST"

run_quiet() { # label, command...
  local label="$1"; shift
  if "$@" >"$LOG" 2>&1; then ok "$label"; else
    cat "$LOG" >&2; die "$label failed"
  fi
}

memory_cmd() {
  if [ -f "$HERE/dist/memory.js" ]; then bun "$HERE/dist/memory.js" "$@"
  elif [ -x "$HOME/.local/bin/memory" ]; then "$HOME/.local/bin/memory" "$@"
  else return 127; fi
}

# --- uninstall ---
if [ "$UNINSTALL" = 1 ]; then
  if [ "$DRY" = 1 ]; then would "run \`memory uninstall\` and delete $STATE_DIR/.installed"; exit 0; fi
  if memory_cmd uninstall >"$LOG" 2>&1; then ok "unwired hooks, skills and shim"; else
    cat "$LOG" >&2; die "memory uninstall failed"
  fi
  rm -f "$STATE_DIR/.installed"
  ok "removed $STATE_DIR/.installed"
  warn "vaults, the registry and the clone at $HERE were left in place"
  exit 0
fi

command -v bun >/dev/null 2>&1 || die "bun is required on PATH: https://bun.com/docs/installation"

VERSION="$(git -C "$HERE" describe --tags --always --dirty 2>/dev/null || echo unknown)"

if [ "$DRY" = 1 ]; then
  would "build the bundle (bun install, bun run build)"
  would "run \`memory install --dry-run\` (settings diff below)"
  bun install --frozen-lockfile >"$LOG" 2>&1 || { cat "$LOG" >&2; die "bun install failed"; }
  bun run build >"$LOG" 2>&1 || { cat "$LOG" >&2; die "build failed"; }
  extra=(); [ -n "$AGENTS" ] && extra+=(--agents "$AGENTS")
  bun dist/memory.js install --dry-run ${extra[@]+"${extra[@]}"}
  if [ -n "$WS_NAME" ]; then would "register workspace '$WS_NAME' (match ${WS_MATCH:-?}, kb ${WS_KB:-?})"; fi
  would "write $STATE_DIR/.installed"
  exit 0
fi

run_quiet "dependencies" bun install --frozen-lockfile
run_quiet "build dist/memory.js" bun run build

extra=(); [ -n "$AGENTS" ] && extra+=(--agents "$AGENTS")
if bun dist/memory.js install ${extra[@]+"${extra[@]}"} >"$LOG" 2>&1; then
  n="$(grep -c '^hook ' "$LOG" || true)"; [ "$n" -gt 0 ] && ok "hooks registered ($n)"
  n="$(grep -c '^skill ' "$LOG" || true)"; [ "$n" -gt 0 ] && ok "skills linked ($n)"
  grep -q '^command ' "$LOG" && ok "slash command linked"
  grep -q '^pi extension' "$LOG" && ok "pi extension linked"
  ok "memory shim in ~/.local/bin"
  grep -q '^seeded registry' "$LOG" && ok "registry seeded (~/.claude/memory/registry.toml)"
else
  cat "$LOG" >&2; die "memory install failed"
fi

# --- first workspace ---
ask() { # prompt, varname ; reads from the terminal even when the script was piped
  local ans=""
  if [ -r /dev/tty ] && { : >/dev/tty; } 2>/dev/null; then
    printf '%s' "$1" >/dev/tty; IFS= read -r ans </dev/tty || ans=""
  fi
  printf -v "$2" '%s' "$ans"
}
if [ -z "$WS_NAME" ] && [ "$YES" = 0 ]; then
  ask "Register a first workspace? Name (empty to skip): " WS_NAME
  if [ -n "$WS_NAME" ]; then
    [ -n "$WS_MATCH" ] || ask "  Directory to match (e.g. ~/code/acme): " WS_MATCH
    [ -n "$WS_KB" ] || ask "  Vault directory (e.g. ~/Documents/Acme Vault): " WS_KB
  fi
fi
if [ -n "$WS_NAME" ]; then
  if [ -z "$WS_MATCH" ] || [ -z "$WS_KB" ]; then
    warn "workspace '$WS_NAME' skipped: --match and --kb are both needed"
  elif bun dist/memory.js workspace ls 2>/dev/null | grep -qE "(^|[[:space:]])$WS_NAME([[:space:]]|$)"; then
    ok "workspace '$WS_NAME' already registered"
  elif bun dist/memory.js workspace add "$WS_NAME" --match "$WS_MATCH" --kb "$WS_KB" >"$LOG" 2>&1; then
    ok "workspace '$WS_NAME' registered"
  else
    cat "$LOG" >&2; warn "workspace '$WS_NAME' was not registered"
  fi
fi

# --- record what is installed ---
COMMIT="$(git -C "$HERE" rev-parse HEAD 2>/dev/null || echo unknown)"
REF_NAME="${REF:-$(git -C "$HERE" describe --tags --exact-match 2>/dev/null || git -C "$HERE" symbolic-ref --short -q HEAD 2>/dev/null || echo "$COMMIT")}"
mkdir -p "$STATE_DIR"
printf '{"ref": "%s", "commit": "%s"}\n' "$REF_NAME" "$COMMIT" >"$STATE_DIR/.installed"
ok "recorded $STATE_DIR/.installed"

echo
ok "cc-memory $VERSION installed. Open a new Claude Code or pi session under a registered workspace."
