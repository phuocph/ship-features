#!/bin/sh
set -u

usage='usage: run.sh claim|takeover <state_dir> <run id> <session id> | run.sh write <state_dir> <run id> <session id> <file> | run.sh owner <state_dir> <run id> | run.sh list <state_dir>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/coord.sh"

[ $# -ge 2 ] || sf_usage "$usage"
verb=$1
state_dir=$2
case $verb in
  claim|takeover) [ $# -eq 4 ] || sf_usage "$usage"; run_id=$3; session=$4 ;;
  write) [ $# -eq 5 ] || sf_usage "$usage"; run_id=$3; session=$4; file=$5 ;;
  owner) [ $# -eq 3 ] || sf_usage "$usage"; run_id=$3 ;;
  list) [ $# -eq 2 ] || sf_usage "$usage"; run_id='' ;;
  *) sf_usage "$usage" ;;
esac
case $verb in list) ;; *) sf_slug "$run_id" || sf_usage "$usage" ;; esac
sf_coord_init "$state_dir"
root=$(sf_root)
lease_ref=$(sf_lease_ref "${run_id:-x}")
writing_ref="refs/ship-features/writing/${run_id:-x}"
run_dir="$root/runs/$run_id"

clear_dead_writer() {
  w=$(sf_oid "$writing_ref") || return 0
  writer=$(sf_read "$w")
  if sf_alive "$(printf '%s' "$writer" | jq -r '.pid // empty')" "$(printf '%s' "$writer" | jq -r '.start // empty')"; then
    jq -nc --arg r "$run_id" --argjson w "${writer:-null}" '{result: "busy", run_id: $r, writer: $w, problem: "A ledger write of this run is in progress."}'
    exit 1
  fi
  sf_txn "delete $writing_ref $w
" || [ "$(sf_oid "$writing_ref")" != "$w" ] || sf_storage "run $run_id: $(sf_last_error)"
}

case $verb in
  claim)
    [ ! -e "$run_dir" ] || { jq -nc --arg r "$run_id" '{result: "taken", run_id: $r, problem: "The run directory exists."}'; exit 1; }
    new=$(jq -nc --arg r "$run_id" --arg s "$session" --arg l "$(sf_ledger_path "$run_id")" '{run_id: $r, session: $s, ledger: $l}')
    blob=$(sf_blob "$new") || sf_storage "cannot write the lease of run $run_id"
    if ! sf_txn "create $lease_ref $blob
"; then
      sf_oid "$lease_ref" > /dev/null && { jq -nc --arg r "$run_id" '{result: "taken", run_id: $r, problem: "The run id has a lease."}'; exit 1; }
      sf_storage "run $run_id: $(sf_last_error)"
    fi
    mkdir -p "$run_dir" || sf_storage "cannot create $run_dir"
    jq -nc --argjson l "$new" --arg d "$run_dir" '{result: "claimed", lease: $l, run_dir: $d}'
    ;;
  takeover)
    old=$(sf_oid "$lease_ref") || { jq -nc --arg r "$run_id" '{result: "absent", run_id: $r}'; exit 1; }
    lease=$(sf_read "$old")
    [ -n "$lease" ] || sf_storage "the lease of run $run_id cannot be read"
    clear_dead_writer
    new=$(printf '%s' "$lease" | jq -c --arg s "$session" '.session = $s')
    blob=$(sf_blob "$new") || sf_storage "cannot write the lease of run $run_id"
    sf_pause takeover
    if ! sf_txn "verify $writing_ref $(printf '%s' "$old" | sed 's/./0/g')
update $lease_ref $blob $old
"; then
      [ "$(sf_oid "$lease_ref")" != "$old" ] && { jq -nc --arg r "$run_id" '{result: "changed", run_id: $r, problem: "The lease changed during the takeover."}'; exit 1; }
      sf_oid "$writing_ref" > /dev/null && { jq -nc --arg r "$run_id" '{result: "busy", run_id: $r, problem: "A ledger write of this run is in progress."}'; exit 1; }
      sf_storage "run $run_id: $(sf_last_error)"
    fi
    jq -nc --argjson p "$lease" --argjson l "$new" '{result: "taken_over", previous: $p, lease: $l}'
    ;;
  write)
    [ -f "$file" ] || sf_usage "$usage"
    [ "$(cd "$(dirname "$file")" && pwd -P)" = "$run_dir" ] || { jq -nc --arg f "$file" '{result: "error", problem: ("The file must be in the run directory: " + $f)}'; exit 64; }
    [ "$(basename "$file")" != run.json ] || sf_usage "$usage"
    jq -e 'type == "object"' "$file" > /dev/null 2>&1 || { jq -nc --arg f "$file" '{result: "invalid", problem: ("The file is not a JSON object: " + $f)}'; exit 65; }
    sf_require_lease "$run_id" "$session"
    clear_dead_writer
    me=$(jq -nc --argjson p "$$" --arg s "$(sf_proc_start $$)" --arg e "$session" '{pid: $p, start: $s, session: $e}')
    blob=$(sf_blob "$me") || sf_storage "cannot write the writer record of run $run_id"
    if ! sf_txn "$(sf_lease_verify "$run_id")
create $writing_ref $blob
"; then
      sf_require_lease "$run_id" "$session"
      sf_oid "$writing_ref" > /dev/null && { jq -nc --arg r "$run_id" '{result: "busy", run_id: $r, problem: "A ledger write of this run is in progress."}'; exit 1; }
      sf_storage "run $run_id: $(sf_last_error)"
    fi
    sf_pause write
    if ! mv "$file" "$run_dir/run.json"; then
      sf_txn "delete $writing_ref $blob
"
      sf_storage "cannot rename $file to $run_dir/run.json"
    fi
    sf_txn "delete $writing_ref $blob
" || sf_storage "run $run_id: the ledger is written, and the writer record stays: $(sf_last_error)"
    jq -nc --arg l "$run_dir/run.json" '{result: "written", ledger: $l}'
    ;;
  owner)
    old=$(sf_oid "$lease_ref") || { jq -nc --arg r "$run_id" '{result: "absent", run_id: $r}'; exit 1; }
    lease=$(sf_read "$old")
    [ -n "$lease" ] || sf_storage "the lease of run $run_id cannot be read"
    jq -nc --argjson l "$lease" '{result: "owned", lease: $l}'
    ;;
  list)
    sf_git for-each-ref --format='%(objectname)' refs/ship-features/runs/ | while read -r oid; do
      lease=$(sf_read "$oid")
      [ -n "$lease" ] || continue
      ledger=$(printf '%s' "$lease" | jq -r '.ledger // empty')
      if [ ! -e "$ledger" ]; then state=missing
      elif ended=$(jq -r 'if type == "object" then (.ended_at // "") else error end' "$ledger" 2> /dev/null); then
        if [ -n "$ended" ]; then state=ended; else state=open; fi
      else state=unreadable
      fi
      jq -nc --argjson l "$lease" --arg s "$state" '$l + {state: $s}'
    done | jq -sc '{result: "listed", runs: .}'
    ;;
esac
