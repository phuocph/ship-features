#!/bin/sh
set -u

usage='usage: slot.sh acquire <state_dir> <limit> <run id> <slice id> | slot.sh release <state_dir> <run id> <slice id> | slot.sh sweep <state_dir>'

die() { echo "$usage" >&2; exit 64; }

owner_of() {
  if [ -f "$1" ]; then jq -c . "$1" 2>/dev/null || echo null; else echo null; fi
}

slot_of() {
  for dir in "$slots"/*; do
    [ -f "$dir" ] || continue
    if jq -e --arg r "$1" --arg s "$2" '.run_id == $r and .slice_id == $s' "$dir" > /dev/null 2>&1; then
      basename "$dir"
      return 0
    fi
  done
  return 1
}

owners() {
  for dir in "$slots"/*; do
    [ -f "$dir" ] || continue
    jq -nc --arg n "$(basename "$dir")" --argjson o "$(owner_of "$dir")" '{slot: $n, owner: $o}'
  done | jq -sc .
}

[ $# -ge 2 ] || die
verb=$1
state_dir=$2
slots="$state_dir/slots"

case $verb in
  acquire)
    [ $# -eq 5 ] || die
    limit=$3
    run_id=$4
    slice_id=$5
    case $limit in ''|*[!0-9]*|0) die ;; esac
    mkdir -p "$slots" || exit 70
    if held=$(slot_of "$run_id" "$slice_id"); then
      jq -nc --argjson n "$held" '{result: "held", slot: $n}'
      exit 0
    fi
    tmp="$slots/.$$"
    jq -nc --arg r "$run_id" --arg s "$slice_id" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{run_id: $r, slice_id: $s, since: $t}' > "$tmp" || exit 70
    n=1
    while [ "$n" -le "$limit" ]; do
      [ ! -d "$slots/$n" ] || { rm -f "$tmp"; echo "slot.sh: $slots/$n is a directory" >&2; exit 70; }
      if ln "$tmp" "$slots/$n" 2> /dev/null; then
        rm -f "$tmp"
        jq -nc --argjson n "$n" '{result: "acquired", slot: $n}'
        exit 0
      fi
      n=$((n + 1))
    done
    rm -f "$tmp"
    jq -nc --argjson o "$(owners)" '{result: "full", slot: null, owners: $o}'
    exit 1
    ;;
  release)
    [ $# -eq 4 ] || die
    if held=$(slot_of "$3" "$4"); then
      rm -f "${slots:?}/$held"
      jq -nc --argjson n "$held" '{result: "released", slot: $n}'
    else
      jq -nc '{result: "absent", slot: null}'
    fi
    ;;
  sweep)
    [ $# -eq 2 ] || die
    removed=''
    for dir in "$slots"/*; do
      [ -f "$dir" ] || continue
      if [ -n "$(find "$dir" -maxdepth 0 -mmin -1 2>/dev/null)" ]; then continue; fi
      owner=$(owner_of "$dir")
      run=$(printf '%s' "$owner" | jq -r '.run_id // empty')
      slice=$(printf '%s' "$owner" | jq -r '.slice_id // empty')
      ledger="$state_dir/runs/$run/run.json"
      keep=0
      if [ -n "$run" ] && [ -f "$ledger" ] && jq -e --arg s "$slice" '.ended_at == null and ((.slices[$s].status // "") | IN("planning", "building", "reviewing"))' "$ledger" > /dev/null 2>&1; then
        keep=1
      fi
      if [ "$keep" -eq 0 ]; then
        rm -f "$dir"
        removed="$removed
$(jq -nc --arg n "$(basename "$dir")" --argjson o "$owner" '{slot: $n, owner: $o}')"
      fi
    done
    printf '%s\n' "$removed" | jq -sc '{result: "swept", removed: .}'
    ;;
  *) die ;;
esac
