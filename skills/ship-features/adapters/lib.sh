#!/bin/sh

. "${here:?}/../scripts/coord.sh"

sf_write_failed=''

sf_is_default() {
  case ${1:-} in ''|default) return 0 ;; *) return 1 ;; esac
}

sf_abs() {
  case $1 in
    /*) printf '%s' "$1" ;;
    *) printf '%s/%s' "$(pwd -P)" "$1" ;;
  esac
}

sf_clear_session_env() {
  unset CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_CHILD_SESSION \
    CLAUDE_CODE_HOST_SESSION_ID CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN \
    CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_SDK_HAS_HOST_AUTH_REFRESH \
    CLAUDE_CODE_TERMINAL_MCP_TOOLS CLAUDE_PID CLAUDE_EFFORT AI_AGENT \
    CODEX_THREAD_ID CODEX_SESSION_ID CODEX_TOOL_CALL_ID CODEX_CI CODEX_SANDBOX CODEX_SANDBOX_NETWORK_DISABLED
}

sf_uuid() {
  if command -v uuidgen > /dev/null; then
    uuidgen | tr 'A-F' 'a-f'
  elif [ -r /proc/sys/kernel/random/uuid ]; then
    cat /proc/sys/kernel/random/uuid
  else
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' |
      sed 's/^\(........\)\(....\).\(...\).\(...\)\(............\)$/\1-\2-4\3-a\4-\5/'
  fi
}

sf_put() {
  [ ! -d "$1" ] && { printf '%s\n' "$2" > "$1.tmp.$$" && mv "$1.tmp.$$" "$1"; } 2> /dev/null && return 0
  rm -f "$1.tmp.$$"
  sf_write_failed="$sf_write_failed $1"
  return 1
}

sf_note() {
  printf '%s\n' "$2" >> "$1.errors" 2> /dev/null || sf_write_failed="$sf_write_failed $1.errors"
}

sf_refuse() {
  jq -nc --arg p "$1" --arg l "$2" --arg s "$3" '{result: "refused", out_prefix: $p, session_id: (if $s == "" then null else $s end), problem: $l}'
  exit 75
}

sf_claim_alive() {
  [ -s "$1.claim" ] || return 1
  read -r _cpid _cstart < "$1.claim" || return 1
  sf_alive "$_cpid" "$_cstart"
}

sf_prepare() {
  _prefix=$1
  mkdir -p "$(dirname "$_prefix")" 2> /dev/null || sf_storage "cannot create the directory of $_prefix"
  for _ext in claim pid exit; do
    [ -e "$_prefix.$_ext" ] && sf_refuse "$_prefix" "The out prefix $_prefix was used before. Each call needs a new out prefix." ""
  done
  printf '%s %s\n' "$$" "$(sf_proc_start $$)" > "$_prefix.claim.$$" 2> /dev/null || sf_storage "cannot write $_prefix.claim"
  if ! ln "$_prefix.claim.$$" "$_prefix.claim" 2> /dev/null; then
    rm -f "$_prefix.claim.$$"
    sf_refuse "$_prefix" "Another call uses the out prefix $_prefix." ""
  fi
  rm -f "$_prefix.claim.$$"
  for _ext in errors log events.jsonl; do
    : > "$_prefix.$_ext" 2> /dev/null || sf_storage "cannot write $_prefix.$_ext"
  done
}

sf_session_claim() {
  sf_ref_part "$1" || sf_refuse "$2" "The session id $1 is not valid." "$1"
  sf_coord_init "$(dirname "$2")"
  sf_session_ref="refs/ship-features/sessions/$1"
  sf_session_blob=$(sf_blob "$(jq -nc --arg s "$1" --arg p "$2" '{session: $s, out_prefix: $p}')") || sf_storage "cannot write the session lease of $1"
  sf_txn "create $sf_session_ref $sf_session_blob
" && return 0
  _old=$(sf_oid "$sf_session_ref") || sf_storage "session $1: $(sf_last_error)"
  _prev=$(sf_read "$_old" | jq -r '.out_prefix // empty')
  if [ -n "$_prev" ] && [ ! -e "$_prev.exit" ] && sf_claim_alive "$_prev"; then
    sf_session_blob=''
    sf_refuse "$2" "A turn of this session still runs: $_prev" "$1"
  fi
  sf_pause session
  if ! sf_txn "update $sf_session_ref $sf_session_blob $_old
"; then
    sf_session_blob=''
    sf_refuse "$2" "Another turn of this session started at the same time." "$1"
  fi
}

sf_session_release() {
  [ -n "${sf_session_blob:-}" ] || return 0
  sf_txn "delete $sf_session_ref $sf_session_blob
" || true
}

sf_run() {
  _prefix=$1
  _session=$2
  _input=$3
  shift 3
  "$@" < "$_input" > "$_prefix.events.jsonl" 2> "$_prefix.log" &
  _child=$!
  sf_put "$_prefix.pid" "$_child ${_session:--} $(sf_proc_start "$_child")"
  sf_now > "$_prefix.heartbeat" 2> /dev/null || sf_write_failed="$sf_write_failed $_prefix.heartbeat"
  _beat=${SHIP_FEATURES_HEARTBEAT_SECONDS:-20}
  while kill -0 "$_child" 2> /dev/null; do
    _i=0
    while [ "$_i" -lt "$_beat" ] && kill -0 "$_child" 2> /dev/null; do
      sleep 1
      _i=$((_i + 1))
    done
    if kill -0 "$_child" 2> /dev/null; then sf_now >> "$_prefix.heartbeat" 2> /dev/null; fi
  done
  wait "$_child"
}

sf_limit_pattern='usage limit|usage_limit|rate limit|rate_limit|hit your limit|limit reached|limit will reset|try again at|quota|status: 429|status 429'

sf_limit() {
  if grep -E -i -q "$sf_limit_pattern" "$1.errors" "$1.log" 2> /dev/null; then echo true; else echo false; fi
}

sf_session_json() {
  sf_put "$1.session.json" "$(jq -nc --arg a "$2" --arg s "$3" --arg m "$4" --arg e "$5" \
    --arg ms "$6" --arg es "$7" --arg rm "$8" --arg re "$9" '
    def n: if . == "" then null else . end;
    {agent: $a, session_id: ($s | n), model: ($m | n), effort: ($e | n),
     source: {model: ($ms | n), effort: ($es | n)},
     requested: {model: ($rm | n), effort: ($re | n)}}')"
}

sf_requested() {
  for _file in "$(dirname "$1")"/*.session.json; do
    [ -f "$_file" ] || continue
    _value=$(jq -r --arg s "$2" --arg k "$3" 'select(.session_id == $s) | .requested[$k] // empty' "$_file" 2> /dev/null)
    if [ -n "$_value" ]; then
      printf '%s' "$_value"
      return 0
    fi
  done
  return 0
}

sf_review_publish() {
  _prefix=$1
  _status=$2
  if [ -s "$_prefix.review.json.tmp" ] && jq -e -f "${here:?}/../schemas/review.jq" "$_prefix.review.json.tmp" > /dev/null 2>&1; then
    mv "$_prefix.review.json.tmp" "$_prefix.review.json" 2> /dev/null || sf_write_failed="$sf_write_failed $_prefix.review.json"
    return 0
  fi
  if [ -s "$_prefix.review.json.tmp" ]; then
    sf_note "$_prefix" "the review result breaks review.schema.json: $(head -c 400 "$_prefix.review.json.tmp")"
  elif [ "$_status" -eq 0 ]; then
    sf_note "$_prefix" "no review result"
  fi
  rm -f "$_prefix.review.json.tmp"
}

sf_result() {
  if [ -s "$1.errors" ]; then _errors=$(wc -l < "$1.errors" | tr -d ' '); else _errors=0; fi
  _session=null
  [ -s "$1.session.json" ] && _session=$(jq -c . "$1.session.json" 2> /dev/null)
  jq -nc --arg v "$2" --arg a "$4" --argjson x "$3" --argjson l "$(sf_limit "$1")" --argjson n "$_errors" \
    --arg p "$1" --argjson s "${_session:-null}" '
    {verb: $v, agent: $a, exit: $x, limit: $l, errors: $n, out_prefix: $p, session: $s}'
}

sf_finish() {
  _prefix=$1
  _status=$2
  _agent=$3
  _verb=$4
  if [ -n "$sf_write_failed" ]; then
    echo "adapter: cannot write$sf_write_failed" >&2
    sf_note "$_prefix" "adapter: cannot write$sf_write_failed"
    _status=70
  fi
  _result=$(sf_result "$_prefix" "$_verb" "$_status" "$_agent")
  if ! sf_put "$_prefix.result.json" "$_result"; then
    _status=70
    _result=$(printf '%s' "$_result" | jq -c '.exit = 70')
    echo "adapter: cannot write $_prefix.result.json" >&2
  fi
  printf '%s\n' "$_result"
  if ! sf_put "$_prefix.exit" "$_status"; then
    echo "adapter: cannot write $_prefix.exit" >&2
    sf_session_release
    exit 70
  fi
  sf_session_release
  exit "$_status"
}

sf_fail_early() {
  sf_note "$1" "$4"
  sf_session_json "$1" "$2" "${5:-}" "" "" "" "" "${6:-}" "${7:-}"
  sf_finish "$1" 2 "$2" "$3"
}

sf_stop() {
  _prefix=$1
  if [ -e "$_prefix.exit" ]; then
    jq -nc --arg p "$_prefix" --argjson x "$(cat "$_prefix.exit" 2> /dev/null || echo null)" '{result: "ended", out_prefix: $p, exit: $x}'
    return 0
  fi
  if [ ! -f "$_prefix.claim" ]; then
    jq -nc --arg p "$_prefix" '{result: "absent", out_prefix: $p}'
    return 0
  fi
  _owner=''
  if [ -s "$_prefix.pid" ] && read -r _pid _owner _start < "$_prefix.pid" && sf_alive "$_pid" "$_start"; then
    kill "$_pid" 2> /dev/null
    _i=0
    while sf_alive "$_pid" "$_start" && [ "$_i" -lt 10 ]; do sleep 1; _i=$((_i + 1)); done
    sf_alive "$_pid" "$_start" && kill -9 "$_pid" 2> /dev/null
  fi
  _i=0
  while [ ! -e "$_prefix.exit" ] && sf_claim_alive "$_prefix" && [ "$_i" -lt 10 ]; do sleep 1; _i=$((_i + 1)); done
  if [ ! -e "$_prefix.exit" ]; then
    if sf_claim_alive "$_prefix"; then
      jq -nc --arg p "$_prefix" '{result: "error", out_prefix: $p, problem: "The adapter process still runs and wrote no exit file."}'
      return 70
    fi
    sf_note "$_prefix" "stopped: the adapter process ended before it wrote the exit file"
    sf_put "$_prefix.exit" 143 || { jq -nc --arg p "$_prefix" '{result: "error", out_prefix: $p, problem: "cannot write the exit file"}'; return 70; }
  fi
  jq -nc --arg p "$_prefix" --arg s "$_owner" --argjson x "$(cat "$_prefix.exit")" '{result: "stopped", out_prefix: $p, session_id: $s, exit: $x}'
}

sf_check_fail() {
  jq -nc --arg a "$1" --arg r "$2" --arg p "$3" --arg f "$4" '{agent: $a, role: $r, ok: false, problem: $p, fix: $f}'
  exit 1
}

sf_check_pass() {
  jq -nc --arg a "$1" --arg r "$2" --arg d "$3" '{agent: $a, role: $r, ok: true, detail: $d}'
  exit 0
}
