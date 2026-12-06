#!/bin/sh

sf_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

sf_usage() { echo "$1" >&2; exit 64; }

sf_storage() {
  jq -nc --arg p "$1" '{result: "error", problem: $p}'
  exit 70
}

sf_fenced() {
  jq -nc --arg r "$1" --argjson o "$2" '{result: "fenced", run_id: $r, lease: $o, problem: "Another session owns this run."}'
  exit 3
}

sf_slug() {
  case $1 in ''|-*|*[!0-9a-z-]*) return 1 ;; *) return 0 ;; esac
}

sf_ref_part() {
  case $1 in ''|.*|*..*|*/*|*[!0-9A-Za-z._-]*) return 1 ;; *) return 0 ;; esac
}

sf_coord_init() {
  mkdir -p "$1" 2> /dev/null || sf_storage "cannot create $1"
  sf_state=$(cd "$1" && pwd -P) || sf_storage "cannot read $1"
  sf_git_dir=$(git -C "$sf_state" rev-parse --path-format=absolute --git-common-dir 2> /dev/null) || sf_storage "$1 is not inside a git repository"
}

sf_root() { printf '%s' "$sf_state"; }

sf_git() { git --git-dir="$sf_git_dir" "$@"; }

sf_coord_dir() {
  mkdir -p "$sf_git_dir/ship-features" 2> /dev/null || sf_storage "cannot create $sf_git_dir/ship-features"
  printf '%s' "$sf_git_dir/ship-features"
}

sf_ledger_path() { printf '%s/runs/%s/run.json' "$sf_state" "$1"; }

sf_oid() { sf_git rev-parse --verify --quiet "$1" 2> /dev/null; }

sf_blob() { printf '%s\n' "$1" | sf_git hash-object -w --stdin 2> /dev/null; }

sf_read() { sf_git cat-file blob "$1" 2> /dev/null | jq -c 'select(type == "object")' 2> /dev/null; }

sf_txn() {
  sf_txn_error=$(printf '%s' "$1" | sf_git update-ref --stdin 2>&1 > /dev/null)
}

sf_last_error() { printf '%s' "$sf_txn_error"; }

sf_proc_start() {
  ps -o lstart= -p "$1" 2> /dev/null | tr -s ' ' '_' | sed 's/^_//; s/_$//'
}

sf_alive() {
  [ -n "$1" ] && [ -n "$2" ] || return 1
  kill -0 "$1" 2> /dev/null || return 1
  [ "$(sf_proc_start "$1")" = "$2" ]
}

sf_lease_ref() { printf 'refs/ship-features/runs/%s' "$1"; }

sf_lease() {
  sf_lease_oid=$(sf_oid "$(sf_lease_ref "$1")") || { sf_lease_json=null; return 1; }
  sf_lease_json=$(sf_read "$sf_lease_oid")
  [ -n "$sf_lease_json" ] || sf_lease_json=null
  [ "$(printf '%s' "$sf_lease_json" | jq -r '.session // empty')" = "$2" ]
}

sf_lease_verify() { printf 'verify %s %s' "$(sf_lease_ref "$1")" "$sf_lease_oid"; }

sf_require_lease() {
  sf_lease "$1" "$2" || sf_fenced "$1" "$sf_lease_json"
}

sf_ledger_state() {
  [ -n "$1" ] || { echo unknown; return 0; }
  if [ ! -e "$1" ]; then
    if [ -d "$(dirname "$1")" ]; then echo unknown; else echo stale; fi
    return 0
  fi
  _state=$(jq -r --arg s "${2:-}" '
    if (type != "object") then "unknown"
    elif .ended_at != null then "stale"
    elif $s == "" then "live"
    elif ((.slices[$s].status // "") | IN("planning", "building", "reviewing")) then "live"
    else "stale" end' "$1" 2> /dev/null) || _state=unknown
  case $_state in live|stale) echo "$_state" ;; *) echo unknown ;; esac
}

sf_pause() {
  [ -n "${SHIP_FEATURES_TEST_PAUSE_DIR:-}" ] || return 0
  [ -e "$SHIP_FEATURES_TEST_PAUSE_DIR/$1.wait" ] || return 0
  : > "$SHIP_FEATURES_TEST_PAUSE_DIR/$1.reached"
  while [ ! -e "$SHIP_FEATURES_TEST_PAUSE_DIR/$1.go" ]; do sleep 1; done
}
