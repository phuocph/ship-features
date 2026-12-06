#!/bin/sh
set -u

usage='usage: lock.sh acquire|release <state_dir> <name> <run id> | lock.sh status|break <state_dir> <name>'

die() { echo "$usage" >&2; exit 64; }

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

owner_of() {
  if [ -f "$1" ]; then jq -c . "$1" 2>/dev/null || echo null; else echo null; fi
}

no_dir() {
  [ ! -d "$1" ] || { echo "lock.sh: $1 is a directory" >&2; exit 70; }
}

take() {
  tmp="$state_dir/locks/.$name.$$"
  printf '%s\n' "$2" > "$tmp" || exit 70
  if ln "$tmp" "$1" 2> /dev/null; then rm -f "$tmp"; return 0; fi
  rm -f "$tmp"
  return 1
}

older_than_a_minute() {
  [ -n "$(find "$1" -maxdepth 0 -mmin +1 2>/dev/null)" ]
}

is_stale() {
  owner=$(owner_of "$1")
  [ "$owner" != null ] || return 0
  run=$(printf '%s' "$owner" | jq -r '.run_id // empty')
  ledger="$state_dir/runs/$run/run.json"
  [ -n "$run" ] || return 0
  [ -f "$ledger" ] || return 0
  jq -e '.ended_at != null' "$ledger" > /dev/null 2>&1
}

status_json() {
  if [ ! -f "$1" ]; then
    jq -nc --arg n "$name" '{lock: $n, locked: false, owner: null, stale: false}'
    return
  fi
  if is_stale "$1"; then stale=true; else stale=false; fi
  jq -nc --arg n "$name" --argjson o "$(owner_of "$1")" --argjson s "$stale" '{lock: $n, locked: true, owner: $o, stale: $s}'
}

[ $# -ge 3 ] || die
verb=$1
state_dir=$2
name=$3
case $name in ''|*/*|.*) die ;; esac
lock="$state_dir/locks/$name"

case $verb in
  acquire)
    [ $# -eq 4 ] || die
    run_id=$4
    mkdir -p "$state_dir/locks" || exit 70
    no_dir "$lock"
    if take "$lock" "$(jq -nc --arg r "$run_id" --arg t "$(now)" '{run_id: $r, since: $t}')"; then
      jq -nc --arg n "$name" --argjson o "$(owner_of "$lock")" '{result: "acquired", lock: $n, owner: $o}'
      exit 0
    fi
    owner=$(owner_of "$lock")
    if [ "$(printf '%s' "$owner" | jq -r '.run_id // empty')" = "$run_id" ]; then
      jq -nc --arg n "$name" --argjson o "$owner" '{result: "held", lock: $n, owner: $o}'
      exit 0
    fi
    jq -nc --arg n "$name" --argjson o "$owner" '{result: "taken", lock: $n, owner: $o}'
    exit 1
    ;;
  release)
    [ $# -eq 4 ] || die
    run_id=$4
    if [ ! -f "$lock" ]; then
      jq -nc --arg n "$name" '{result: "absent", lock: $n}'
      exit 0
    fi
    owner=$(owner_of "$lock")
    if [ "$(printf '%s' "$owner" | jq -r '.run_id // empty')" = "$run_id" ]; then
      rm -f "$lock"
      jq -nc --arg n "$name" '{result: "released", lock: $n}'
      exit 0
    fi
    jq -nc --arg n "$name" --argjson o "$owner" '{result: "not_owner", lock: $n, owner: $o}'
    exit 1
    ;;
  status)
    [ $# -eq 3 ] || die
    status_json "$lock"
    ;;
  break)
    [ $# -eq 3 ] || die
    guard="$state_dir/locks/.$name.break"
    mkdir -p "$state_dir/locks" || exit 70
    no_dir "$lock"
    no_dir "$guard"
    if ! take "$guard" "$$"; then
      if older_than_a_minute "$guard"; then rm -f "$guard"; take "$guard" "$$" || exit 75; else
        jq -nc --arg n "$name" '{result: "busy", lock: $n}'
        exit 1
      fi
    fi
    if [ ! -f "$lock" ]; then
      rm -f "$guard"
      jq -nc --arg n "$name" '{result: "absent", lock: $n}'
      exit 0
    fi
    owner=$(owner_of "$lock")
    if is_stale "$lock"; then
      rm -f "$lock" "$guard"
      jq -nc --arg n "$name" --argjson o "$owner" '{result: "broken", lock: $n, owner: $o}'
      exit 0
    fi
    rm -f "$guard"
    jq -nc --arg n "$name" --argjson o "$owner" '{result: "refused", lock: $n, owner: $o, stale: false}'
    exit 1
    ;;
  *) die ;;
esac
