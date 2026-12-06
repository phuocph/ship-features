#!/bin/sh

sf_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

sf_usage() { echo "$1" >&2; exit 64; }

sf_is_default() {
  case ${1:-} in ''|default) return 0 ;; *) return 1 ;; esac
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

sf_prepare() {
  _prefix=$1
  mkdir -p "$(dirname "$_prefix")" || exit 70
  rm -f "$_prefix.pid" "$_prefix.heartbeat" "$_prefix.log" "$_prefix.events.jsonl" "$_prefix.session.json" \
    "$_prefix.errors" "$_prefix.review.json" "$_prefix.result.json" "$_prefix.exit"
  : > "$_prefix.errors"
  : > "$_prefix.log"
  : > "$_prefix.events.jsonl"
}

sf_run() {
  _prefix=$1
  _session=$2
  _input=$3
  shift 3
  "$@" < "$_input" > "$_prefix.events.jsonl" 2> "$_prefix.log" &
  _child=$!
  printf '%s %s\n' "$_child" "${_session:--}" > "$_prefix.pid"
  sf_now > "$_prefix.heartbeat"
  _beat=${SHIP_FEATURES_HEARTBEAT_SECONDS:-20}
  while kill -0 "$_child" 2> /dev/null; do
    _i=0
    while [ "$_i" -lt "$_beat" ] && kill -0 "$_child" 2> /dev/null; do
      sleep 1
      _i=$((_i + 1))
    done
    if kill -0 "$_child" 2> /dev/null; then sf_now >> "$_prefix.heartbeat"; fi
  done
  wait "$_child"
}

sf_limit_pattern='usage limit|usage_limit|rate limit|rate_limit|hit your limit|limit reached|limit will reset|try again at|quota|status: 429|status 429'

sf_limit() {
  _prefix=$1
  if grep -E -i -q "$sf_limit_pattern" "$_prefix.errors" "$_prefix.log" 2> /dev/null; then echo true; else echo false; fi
}

sf_session_json() {
  _prefix=$1
  _agent=$2
  _session=$3
  _model=$4
  _effort=$5
  _model_source=$6
  _effort_source=$7
  _requested_model=$8
  _requested_effort=$9
  jq -nc --arg a "$_agent" --arg s "$_session" --arg m "$_model" --arg e "$_effort" \
    --arg ms "$_model_source" --arg es "$_effort_source" --arg rm "$_requested_model" --arg re "$_requested_effort" '
    def n: if . == "" then null else . end;
    {agent: $a, session_id: ($s | n), model: ($m | n), effort: ($e | n),
     source: {model: ($ms | n), effort: ($es | n)},
     requested: {model: ($rm | n), effort: ($re | n)}}' > "$_prefix.session.json"
}

sf_requested() {
  _prefix=$1
  _session=$2
  _key=$3
  for _file in "$(dirname "$_prefix")"/*.session.json; do
    [ -f "$_file" ] || continue
    _value=$(jq -r --arg s "$_session" --arg k "$_key" 'select(.session_id == $s) | .requested[$k] // empty' "$_file" 2> /dev/null)
    if [ -n "$_value" ]; then
      printf '%s' "$_value"
      return 0
    fi
  done
  return 0
}

sf_live_turn() {
  _prefix=$1
  _session=$2
  for _file in "$(dirname "$_prefix")"/*.pid; do
    [ -f "$_file" ] || continue
    read -r _pid _owner < "$_file" || continue
    [ "$_owner" = "$_session" ] || continue
    [ -f "${_file%.pid}.exit" ] && continue
    if kill -0 "$_pid" 2> /dev/null; then
      printf '%s' "${_file%.pid}"
      return 0
    fi
  done
  return 1
}

sf_finish() {
  _prefix=$1
  _status=$2
  _result=$3
  printf '%s\n' "$_result" > "$_prefix.result.json"
  printf '%s\n' "$_result"
  printf '%s\n' "$_status" > "$_prefix.exit"
  exit "$_status"
}

sf_result() {
  _prefix=$1
  _verb=$2
  _status=$3
  _agent=$4
  if [ -s "$_prefix.errors" ]; then _errors=$(wc -l < "$_prefix.errors" | tr -d ' '); else _errors=0; fi
  jq -nc --arg v "$_verb" --arg a "$_agent" --argjson x "$_status" --argjson l "$(sf_limit "$_prefix")" --argjson n "$_errors" \
    --arg p "$_prefix" --slurpfile s "$_prefix.session.json" '
    {verb: $v, agent: $a, exit: $x, limit: $l, errors: $n, out_prefix: $p, session: ($s[0] // null)}'
}

sf_stop() {
  _prefix=$1
  if [ ! -f "$_prefix.pid" ]; then
    jq -nc --arg p "$_prefix" '{result: "absent", out_prefix: $p}'
    return 0
  fi
  read -r _pid _owner < "$_prefix.pid"
  if kill -0 "$_pid" 2> /dev/null; then
    kill "$_pid" 2> /dev/null
    _i=0
    while kill -0 "$_pid" 2> /dev/null && [ "$_i" -lt 10 ]; do sleep 1; _i=$((_i + 1)); done
    kill -0 "$_pid" 2> /dev/null && kill -9 "$_pid" 2> /dev/null
  fi
  _i=0
  while [ ! -f "$_prefix.exit" ] && [ "$_i" -lt 5 ]; do sleep 1; _i=$((_i + 1)); done
  if [ ! -f "$_prefix.exit" ]; then
    echo "stopped: the adapter process ended before it wrote the exit file" >> "$_prefix.errors"
    printf '143\n' > "$_prefix.exit"
  fi
  jq -nc --arg p "$_prefix" --arg s "$_owner" --argjson x "$(cat "$_prefix.exit")" '{result: "stopped", out_prefix: $p, session_id: $s, exit: $x}'
}

sf_refuse() {
  jq -nc --arg p "$1" --arg l "$2" --arg s "$3" '{result: "refused", out_prefix: $p, session_id: $s, problem: ("A turn of this session still runs: " + $l)}'
  exit 75
}

sf_check_fail() {
  jq -nc --arg a "$1" --arg r "$2" --arg p "$3" --arg f "$4" '{agent: $a, role: $r, ok: false, problem: $p, fix: $f}'
  exit 1
}

sf_check_pass() {
  jq -nc --arg a "$1" --arg r "$2" --arg d "$3" '{agent: $a, role: $r, ok: true, detail: $d}'
  exit 0
}
