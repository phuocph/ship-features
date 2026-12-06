#!/bin/sh
set -u

usage='usage: lock.sh acquire|release <state_dir> <name> <run id> <session id> | lock.sh status|break <state_dir> <name>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/coord.sh"

[ $# -ge 3 ] || sf_usage "$usage"
verb=$1
state_dir=$2
name=$3
sf_slug "$name" || sf_usage "$usage"
case $verb in
  acquire|release) [ $# -eq 5 ] || sf_usage "$usage"; run_id=$4; session=$5; sf_slug "$run_id" || sf_usage "$usage" ;;
  status|break) [ $# -eq 3 ] || sf_usage "$usage" ;;
  *) sf_usage "$usage" ;;
esac
sf_coord_init "$state_dir"
ref="refs/ship-features/locks/$name"

owner_of() {
  owner=null
  oid=$(sf_oid "$ref") || return 1
  owner=$(sf_read "$oid")
  [ -n "$owner" ] || owner=null
  return 0
}

state_of() {
  [ "$1" != null ] || { echo unknown; return 0; }
  sf_ledger_state "$(printf '%s' "$1" | jq -r '.ledger // empty')" ""
}

out() {
  jq -nc --arg r "$1" --arg n "$name" --argjson o "$2" '{result: $r, lock: $n, owner: $o}'
}

case $verb in
  acquire)
    sf_require_lease "$run_id" "$session"
    new=$(jq -nc --arg r "$run_id" --arg s "$session" --arg l "$(sf_ledger_path "$run_id")" --arg t "$(sf_now)" '{run_id: $r, session: $s, ledger: $l, since: $t}')
    blob=$(sf_blob "$new") || sf_storage "cannot write the owner of lock $name"
    if sf_txn "$(sf_lease_verify "$run_id")
create $ref $blob
"; then
      out acquired "$new"
      exit 0
    fi
    sf_require_lease "$run_id" "$session"
    if owner_of; then
      if [ "$(printf '%s' "$owner" | jq -r '.run_id // empty')" = "$run_id" ]; then out held "$owner"; exit 0; fi
      out taken "$owner"
      exit 1
    fi
    sf_storage "lock $name: $(sf_last_error)"
    ;;
  release)
    sf_require_lease "$run_id" "$session"
    owner_of || { out absent null; exit 0; }
    [ "$(printf '%s' "$owner" | jq -r '.run_id // empty')" = "$run_id" ] || { out not_owner "$owner"; exit 1; }
    seen=$oid
    sf_pause release
    if sf_txn "$(sf_lease_verify "$run_id")
delete $ref $seen
"; then
      out released "$owner"
      exit 0
    fi
    sf_require_lease "$run_id" "$session"
    owner_of || { out absent null; exit 0; }
    [ "$oid" != "$seen" ] && { out not_owner "$owner"; exit 1; }
    sf_storage "lock $name: $(sf_last_error)"
    ;;
  status)
    owner_of || { jq -nc --arg n "$name" '{lock: $n, locked: false, owner: null, state: null, stale: false}'; exit 0; }
    state=$(state_of "$owner")
    jq -nc --arg n "$name" --argjson o "$owner" --arg s "$state" '{lock: $n, locked: true, owner: $o, state: $s, stale: ($s == "stale")}'
    ;;
  break)
    owner_of || { out absent null; exit 0; }
    state=$(state_of "$owner")
    if [ "$state" != stale ]; then
      jq -nc --arg n "$name" --argjson o "$owner" --arg s "$state" '{result: "refused", lock: $n, owner: $o, state: $s}'
      exit 1
    fi
    seen=$oid
    sf_pause break
    if sf_txn "delete $ref $seen
"; then
      out broken "$owner"
      exit 0
    fi
    owner_of || { out absent null; exit 0; }
    if [ "$oid" != "$seen" ]; then
      jq -nc --arg n "$name" --argjson o "$owner" '{result: "refused", lock: $n, owner: $o, state: "changed"}'
      exit 1
    fi
    sf_storage "lock $name: $(sf_last_error)"
    ;;
esac
