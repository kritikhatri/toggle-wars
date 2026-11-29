#!/usr/bin/env bash
# Shared helpers for the flagsmith-run-experiment scripts. Needs: bash, flagsmith CLI v2+.
set -euo pipefail

STATE_DIR=".flagsmith/experiments"
FS_ERR="$(mktemp)"
trap 'rm -f "$FS_ERR" "$FS_ERR.body"' EXIT

die()  { echo "✗ $*" >&2; exit 1; }
note() { echo "$*"; }

command -v flagsmith >/dev/null 2>&1 || die "flagsmith CLI not found. Install: brew install Flagsmith/tap/flagsmith (or curl -fsSL https://get.flagsmith.com | sh)"

# Run the CLI quietly. Fails on a non-zero exit OR an "Error:" line on stderr
# (the npm wrapper of CLI 2.0.0 exits 0 even when a command fails).
fs() {
  local out rc=0
  out="$(flagsmith "$@" 2>"$FS_ERR")" || rc=$?
  if [ "$rc" -ne 0 ] || grep -q '^Error:' "$FS_ERR"; then
    printf '%s' "$out" > "$FS_ERR.body"
    return 1
  fi
  printf '%s' "$out"
}
fs_error() { sed -n '1p' "$FS_ERR" | sed 's/^Error: //'; }
fs_body()  { { cat "$FS_ERR.body"; grep -v "^Error:\|^Think this\|^Run \`" "$FS_ERR"; } 2>/dev/null | tr -d "\n" || true; }

# Environment bound by flagsmith.json / -e / FLAGSMITH_ENVIRONMENT.
# (ENV_*, PROJECT_ID, API_URL and EP are used by the scripts that source this file.)
# shellcheck disable=SC2034
load_env() {
  ENV_KEY="$(fs config --jq '.environment.value // empty')" || die "Could not read CLI config: $(fs_error)"
  [ -n "$ENV_KEY" ] || die "No environment bound. Run: flagsmith init --project <project> --environment <env key>"
  ENV_NAME="$(fs config --jq '.environment.name // "?"')"
  PROJECT_ID="$(fs config --jq '.project.value')"
  API_URL="$(fs config --jq '.apiUrl.value')"
  EP="api/v1/environments/$ENV_KEY"
}

state_file() { echo "$STATE_DIR/$1.env"; }

load_state() {
  local f; f="$(state_file "$1")"
  [ -f "$f" ] || die "No experiment state for '$1'. Run scripts/setup.sh first."
  # shellcheck disable=SC1090
  . "$f"
  load_env
  [ "$ENV_KEY" = "$STATE_ENV_KEY" ] || die "State is for environment '$STATE_ENV_NAME' but the CLI is bound to '$ENV_NAME'."
}

save_state() { # flag, then KEY=VALUE lines on stdin (merged over existing)
  local f; f="$(state_file "$1")"; mkdir -p "$STATE_DIR"
  local tmp; tmp="$(mktemp)"
  [ -f "$f" ] && cat "$f" > "$tmp"
  while IFS= read -r line; do
    local k="${line%%=*}"
    grep -v "^$k=" "$tmp" > "$tmp.2" || true; mv "$tmp.2" "$tmp"
    echo "$line" >> "$tmp"
  done
  mv "$tmp" "$f"
}

dashboard_url() { # experiment id
  local web="${API_URL%/}"
  case "$web" in *api.flagsmith.com*) web="https://app.flagsmith.com";; esac
  echo "$web/project/$PROJECT_ID/environment/$ENV_KEY/experiments/$1"
}

# Changes to live traffic need an explicit approval token equal to the environment name.
require_confirm() { # given-token, action description
  if [ "${1:-}" != "$ENV_NAME" ]; then
    echo "APPROVAL NEEDED: $2 in environment '$ENV_NAME'."
    echo "Ask the user. Only after they say yes, re-run with: --confirm \"$ENV_NAME\""
    exit 2
  fi
}

# Sample transient identities (nothing is persisted) and count the variant keys served.
sample_split() { # flag, n
  local i v counts=""
  for i in $(seq 1 "$2"); do
    v="$(fs eval "$1" --identity "xp-check-$RANDOM-$i" --jq '.variant // "value:\(.value)"' 2>/dev/null || echo '?')"
    counts="$counts$v"$'\n'
  done
  printf '%s' "$counts" | sort | uniq -c | awk '{printf "%s%s=%s", (NR>1?", ":""), $2, $1} END{print ""}'
}
