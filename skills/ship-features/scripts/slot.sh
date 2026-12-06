#!/bin/sh
set -u

usage='usage: slot.sh acquire <state_dir> <limit> <run id> <slice id> <session id> | slot.sh release <state_dir> <run id> <slice id> <session id> | slot.sh sweep <state_dir> [--check]'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/coord.sh"

[ $# -ge 2 ] || sf_usage "$usage"
verb=$1
state_dir=$2
case $verb in
  acquire)
    [ $# -eq 6 ] || sf_usage "$usage"
    limit=$3 run_id=$4 slice_id=$5 session=$6
    case $limit in ''|*[!0-9]*) sf_usage "$usage" ;; esac
    limit=$(printf '%s' "$limit" | sed 's/^0*//')
    [ -n "$limit" ] || sf_usage "$usage"
    ;;
  release) [ $# -eq 5 ] || sf_usage "$usage"; run_id=$3 slice_id=$4 session=$5 ;;
  sweep) [ $# -le 3 ] || sf_usage "$usage"; check=${3:-}; case $check in ''|--check) ;; *) sf_usage "$usage" ;; esac ;;
  *) sf_usage "$usage" ;;
esac
case $verb in
  acquire|release) if ! sf_slug "$run_id" || ! sf_slug "$slice_id"; then sf_usage "$usage"; fi ;;
esac
sf_coord_init "$state_dir"
prefix=refs/ship-features/slots

slots() {
  sf_git for-each-ref --format='%(refname:lstrip=3) %(objectname)' "$prefix/" 2> /dev/null | sort -n
}

slot_of() {
  slots | while read -r n oid; do
    if sf_read "$oid" | jq -e --arg r "$1" --arg s "$2" '.run_id == $r and .slice_id == $s' > /dev/null 2>&1; then
      printf '%s %s\n' "$n" "$oid"
    fi
  done
}

owners() {
  slots | while read -r n oid; do
    o=$(sf_read "$oid")
    jq -nc --argjson n "$n" --argjson o "${o:-null}" '{slot: $n, owner: $o}'
  done | jq -sc .
}

case $verb in
  acquire)
    sf_require_lease "$run_id" "$session"
    held=$(slot_of "$run_id" "$slice_id" | head -n 1)
    if [ -n "$held" ]; then jq -nc --argjson n "${held%% *}" '{result: "held", slot: $n}'; exit 0; fi
    new=$(jq -nc --arg r "$run_id" --arg s "$slice_id" --arg e "$session" --arg l "$(sf_ledger_path "$run_id")" --arg t "$(sf_now)" --argjson x "$(date +%s)" \
      '{run_id: $r, slice_id: $s, session: $e, ledger: $l, since: $t, since_epoch: $x}')
    blob=$(sf_blob "$new") || sf_storage "cannot write the owner of a slot"
    n=1
    while [ "$n" -le "$limit" ]; do
      if sf_txn "$(sf_lease_verify "$run_id")
create $prefix/$n $blob
"; then
        lower=$(slot_of "$run_id" "$slice_id" | head -n 1)
        if [ -n "$lower" ] && [ "${lower%% *}" -lt "$n" ]; then
          sf_txn "delete $prefix/$n $blob
" || sf_storage "slot $n: $(sf_last_error)"
          jq -nc --argjson n "${lower%% *}" '{result: "held", slot: $n}'
          exit 0
        fi
        jq -nc --argjson n "$n" '{result: "acquired", slot: $n}'
        exit 0
      fi
      sf_require_lease "$run_id" "$session"
      sf_oid "$prefix/$n" > /dev/null || sf_storage "slot $n: $(sf_last_error)"
      n=$((n + 1))
    done
    held=$(slot_of "$run_id" "$slice_id" | head -n 1)
    if [ -n "$held" ]; then jq -nc --argjson n "${held%% *}" '{result: "held", slot: $n}'; exit 0; fi
    jq -nc --argjson o "$(owners)" '{result: "full", slot: null, owners: $o}'
    exit 1
    ;;
  release)
    sf_require_lease "$run_id" "$session"
    held=$(slot_of "$run_id" "$slice_id" | head -n 1)
    [ -n "$held" ] || { jq -nc '{result: "absent", slot: null}'; exit 0; }
    n=${held%% *}
    oid=${held#* }
    sf_pause release
    if ! sf_txn "$(sf_lease_verify "$run_id")
delete $prefix/$n $oid
"; then
      sf_require_lease "$run_id" "$session"
      [ "$(sf_oid "$prefix/$n")" = "$oid" ] && sf_storage "slot $n: $(sf_last_error)"
      jq -nc '{result: "absent", slot: null}'
      exit 0
    fi
    jq -nc --argjson n "$n" '{result: "released", slot: $n}'
    ;;
  sweep)
    now=$(date +%s)
    result=$(slots | while read -r n oid; do
      owner=$(sf_read "$oid")
      if [ -z "$owner" ]; then
        jq -nc --argjson n "$n" '{slot: $n, action: "kept", state: "unknown", owner: null}'
        continue
      fi
      since=$(printf '%s' "$owner" | jq -r '.since_epoch // 0')
      if [ $((now - since)) -lt 60 ]; then
        jq -nc --argjson n "$n" --argjson o "$owner" '{slot: $n, action: "kept", state: "new", owner: $o}'
        continue
      fi
      state=$(sf_ledger_state "$(printf '%s' "$owner" | jq -r '.ledger // empty')" "$(printf '%s' "$owner" | jq -r '.slice_id // empty')")
      if [ "$state" != stale ]; then
        jq -nc --argjson n "$n" --argjson o "$owner" --arg s "$state" '{slot: $n, action: "kept", state: $s, owner: $o}'
        continue
      fi
      if [ "$check" = --check ]; then
        jq -nc --argjson n "$n" --argjson o "$owner" '{slot: $n, action: "would_remove", state: "stale", owner: $o}'
        continue
      fi
      sf_pause sweep
      if sf_txn "delete $prefix/$n $oid
"; then
        jq -nc --argjson n "$n" --argjson o "$owner" '{slot: $n, action: "removed", state: "stale", owner: $o}'
      elif [ "$(sf_oid "$prefix/$n")" != "$oid" ]; then
        jq -nc --argjson n "$n" --argjson o "$owner" '{slot: $n, action: "kept", state: "changed", owner: $o}'
      else
        jq -nc --argjson n "$n" --arg e "$(sf_last_error)" '{slot: $n, action: "error", state: "stale", problem: $e}'
      fi
    done | jq -sc '{result: (if any(.[]; .action == "error") then "error" else "swept" end), slots: .}')
    [ -n "$result" ] || sf_storage "cannot list the slots"
    printf '%s\n' "$result"
    [ "$(printf '%s' "$result" | jq -r .result)" = swept ] || exit 70
    ;;
esac
