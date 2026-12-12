#!/bin/sh
set -u

usage='usage: merge-lock.sh status <checkout> <stall minutes> | merge-lock.sh acquire|release <checkout> <ledger> <slice> <pr> <observed oid>'
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/../adapters/lib.sh"

storage() {
  jq -nc --arg problem "$1" '{result: "error", problem: $problem}'
  exit 70
}

result() { jq -nc --arg result "$1" '{result: $result}'; }

positive_integer() {
  case $1 in ''|0*|*[!0-9]*) return 1 ;; esac
}

object_id() {
  case $1 in ''|*[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" -eq 40 ] || [ "${#1}" -eq 64 ]
}

ref='refs/ship-features/merge-lock'
verb=${1:-}
checkout=${2:-}
[ -n "$checkout" ] || sf_usage "$usage"
case $verb in
  status)
    [ $# -eq 3 ] || sf_usage "$usage"
    positive_integer "$3" || sf_usage "$usage"
    stall=$3
    ;;
  acquire|release)
    [ $# -eq 6 ] || sf_usage "$usage"
    if [ -z "$3" ] || [ -z "$4" ]; then sf_usage "$usage"; fi
    positive_integer "$5" || sf_usage "$usage"
    ledger=$(sf_abs "$3") slice=$4 pr=$5 observed=$6
    if [ "$verb" = release ] || [ -n "$observed" ]; then
      object_id "$observed" || sf_usage "$usage"
    fi
    ;;
  *) sf_usage "$usage" ;;
esac

read_ref() {
  line=$(git -C "$checkout" for-each-ref --format='%(refname) %(objectname) %(symref)' "$ref" 2>&1) || storage "cannot read $ref: $line"
  oid=''
  [ -n "$line" ] || return 0
  case $line in "$ref "*) ;; *) storage "invalid ref $ref: $line" ;; esac
  oid=${line#"$ref "}
  oid=${oid%" "}
  object_id "$oid" || storage "invalid ref $ref: $line"
}

read_record() {
  record='{}'
  [ -n "$oid" ] || return 0
  record=$(git -C "$checkout" cat-file blob "$oid") || storage "cannot read lock record $oid"
  printf '%s\n' "$record" | jq -e '
    def text: type == "string" and length > 0;
    if has("owner") then
      .owner | (.run_id | text) and (.ledger | startswith("/")) and (.slice | text)
        and (.pr | type == "number" and . > 0 and floor == .)
        and (.acquired_at | fromdateiso8601 | type == "number")
        and (.session_id | . == null or text)
    else
      .free_after | test("^[0-9a-f]{40}([0-9a-f]{24})?$")
    end' > /dev/null 2>&1 || storage "invalid lock record $oid"
}

update_ref() {
  new_oid=$(printf '%s\n' "$1" | git -C "$checkout" hash-object -w --stdin) || storage "cannot write lock record"
  if error=$(git -C "$checkout" update-ref --no-deref "$ref" "$new_oid" "$observed" 2>&1); then
    return 0
  fi
  read_ref
  [ "$oid" != "$observed" ] || storage "cannot update $ref: $error"
  result changed
  exit $?
}

read_ref
if [ "$verb" != status ] && [ "$oid" != "$observed" ]; then
  result changed
  exit $?
fi
read_record
owner=$(printf '%s\n' "$record" | jq -c '.owner') || storage "cannot read lock owner"

case $verb in
  status)
    if [ "$owner" = null ]; then
      jq -nc --arg oid "$oid" '{result: "free", oid: $oid}'
    else
      holder_ledger=$(printf '%s\n' "$owner" | jq -r '.ledger') || storage "cannot read lock owner ledger path"
      holder=$(jq -ce --argjson owner "$owner" '
        select(.run_id == $owner.run_id) | {ended_at, updated_at: .orchestrator.updated_at}' "$holder_ledger" 2> /dev/null) || holder='{}'
      jq -nc --arg oid "$oid" --argjson owner "$owner" --argjson holder "$holder" --argjson stall "$stall" '
        (try ($holder.updated_at | fromdateiso8601) catch null) as $updated
        | ($updated // ($owner.acquired_at | fromdateiso8601)) as $last_write
        | {result: "held", oid: $oid, owner: $owner, health:
            (if ($holder.ended_at | type) == "string" then "ended"
             elif now - $last_write >= $stall * 60 then "stalled"
             else "active" end)}'
    fi
    ;;
  acquire)
    if [ "$owner" != null ]; then
      result changed
      exit $?
    fi
    acquired_at=$(date -u +%Y-%m-%dT%H:%M:%SZ) || storage "cannot read acquisition time"
    next=$(jq -ce --arg ledger "$ledger" --arg slice "$slice" --argjson pr "$pr" --arg acquired_at "$acquired_at" --arg previous_free "$observed" '
      select((.run_id | type == "string" and length > 0) and (.orchestrator.session_id | . == null or (type == "string" and length > 0)))
      | {previous_free: $previous_free, owner: {run_id, session_id: .orchestrator.session_id, ledger: $ledger, slice: $slice, pr: $pr, acquired_at: $acquired_at}}' "$ledger") || storage "cannot read run identity from $ledger"
    update_ref "$next"
    printf '%s\n' "$next" | jq -c --arg oid "$new_oid" '{result: "acquired", oid: $oid, owner}'
    ;;
  release)
    run_id=$(jq -er '.run_id | strings | select(length > 0)' "$ledger") || storage "cannot read run identity from $ledger"
    printf '%s\n' "$owner" | jq -e --arg run_id "$run_id" --arg ledger "$ledger" --arg slice "$slice" --argjson pr "$pr" '
      .run_id == $run_id and .ledger == $ledger and .slice == $slice and .pr == $pr' > /dev/null || storage "the run, slice and pull request do not own $ref"
    # A free record keeps any prior observation of an unlocked ref from succeeding.
    next=$(jq -nc --arg oid "$observed" '{free_after: $oid}') || storage "cannot build free lock record"
    update_ref "$next"
    result released
    ;;
esac
