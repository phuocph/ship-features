#!/bin/sh

unset CDPATH
sf_failed=''
usage=${usage:-"usage: ${0##*/} check <role> <rules file> [flags] | self | start <worktree> <prompt file> <model> <effort> <out prefix> [flags] | send <session id> <worktree> <message file> <out prefix> [flags] | review <worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> [flags] | stop <out prefix>"}

sf_usage() {
  jq -nc --arg u "$1" '{result: "error", problem: $u}'
  exit 64
}

sf_is_default() { case ${1:-} in ''|default) return 0 ;; *) return 1 ;; esac; }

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
  od -An -N16 -tx1 /dev/urandom | tr -d ' \n' | sed 's/^\(........\)\(....\).\(...\).\(...\)\(............\)$/\1-\2-4\3-a\4-\5/'
}

sf_start_of() {
  if ! _st=$(TZ=UTC0 LC_ALL=C ps -o stat= -o lstart= -p "$1" 2> /dev/null) || [ "$(printf '%s' "$_st" | wc -w)" -ne 6 ]; then _st=''; kill -0 "$1" 2> /dev/null && _st='?'; printf '%s' "${_st:--}"; return 0; fi
  _st=$(printf '%s' "$_st" | grep -v '^ *Z' | tr -s ' ' '_' | sed 's/^_//; s/_$//; s/^[^_]*_//')
  printf '%s' "${_st:--}"
}

sf_alive() { [ -n "${1:-}" ] && [ "${2:--}" != - ] || return 1; _s=$(sf_start_of "$1"); [ "$_s" = "$2" ] && return 0; [ "$_s" = '?' ] && return 2; return 1; }

sf_tree() {
  ps -A -o pid= -o ppid= | awk -v root="$1" '
    { parent[$1] = $2 }
    END { n = 1; list[1] = root; print root
          for (i = 1; i <= n; i++) for (p in parent) if (parent[p] == list[i]) { list[++n] = p; print p } }'
}

sf_stop_tree() {
  _marks=''
  for _p in $(sf_tree "$1"); do
    _s=$(sf_start_of "$_p")
    case $_s in -|'?') ;; *) _marks="$_marks $_p=$_s" ;; esac
  done
  for _m in $_marks; do kill -TERM "${_m%%=*}" 2> /dev/null; done
  _i=0
  while [ "$_i" -lt "$2" ]; do
    _alive=''
    for _m in $_marks; do sf_alive "${_m%%=*}" "${_m#*=}" && _alive=1; done
    [ -n "$_alive" ] || return 0
    sleep 1
    _i=$((_i + 1))
  done
  for _m in $_marks; do sf_alive "${_m%%=*}" "${_m#*=}" && kill -KILL "${_m%%=*}" 2> /dev/null; done
  return 0
}

sf_deadline() {
  _end=$(($(date +%s) + $3))
  while :; do
    sf_alive "$1" "$2"
    [ $? -ne 1 ] || return 0
    if [ "$(date +%s)" -ge "$_end" ]; then
      sf_stop_tree "$1" "${SHIP_FEATURES_STOP_GRACE:-30}" 2> /dev/null
      return 1
    fi
    sleep 1
  done
}

sf_lost() {
  case "
$sf_failed" in *"
$1
"*) ;; *) sf_failed="$sf_failed$1
" ;; esac
}

sf_put() {
  [ ! -d "$1" ] && { printf '%s\n' "$2" > "$1.tmp" && mv "$1.tmp" "$1"; } 2> /dev/null && return 0
  rm -f "$1.tmp" 2> /dev/null
  sf_lost "$1"
  return 1
}

sf_note() {
  [ -z "$2" ] && return 0
  { printf '%s\n' "$2" >> "$1.errors"; } 2> /dev/null || sf_lost "$1.errors"
}

sf_begin() {
  mkdir -p "$(dirname "$1")" 2> /dev/null || sf_lost "$(dirname "$1")"
  for _ext in errors log events.jsonl; do
    { printf '' > "$1.$_ext"; } 2> /dev/null || sf_lost "$1.$_ext"
  done
}

sf_turn_begin() {
  sf_begin "$prefix"
  sf_clear_session_env
  [ -d "$worktree" ] || sf_fail_early "$prefix" "$1" "${verb:?}" "worktree $worktree does not exist" "$session" "$model" "$effort"
  [ -f "${input:?}" ] || [ -c "$input" ] || sf_fail_early "$prefix" "$1" "$verb" "input file $input does not exist" "$session" "$model" "$effort"
}

sf_run() {
  _prefix=$1 _input=$2 _dir=$3
  shift 3
  [ -z "$sf_failed" ] || return 70
  (
    _i=0
    until [ -f "$_prefix.pid" ] && [ -s "$_prefix.pid" ]; do [ "$_i" -lt 30 ] || exit 70; sleep 1; _i=$((_i + 1)); done
    cd "$_dir" && exec "$@"
  ) < "$_input" > "$_prefix.events.jsonl" 2> "$_prefix.log" &
  _child=$!
  _ids="$_child $(sf_start_of "$_child") $$ $(sf_start_of $$)"
  case "$_ids " in *" - "*|*" ? "*) sf_note "$_prefix" "adapter: ps cannot read the start of process $_child or $$"; _ids='' ;; esac
  if [ -z "$_ids" ] || ! sf_put "$_prefix.pid" "$_ids"; then
    kill "$_child" 2> /dev/null
    wait "$_child"
    return 70
  fi
  wait "$_child"
  _status=$?
  if [ "$_status" -eq 137 ] && [ -e "$_prefix.kill" ]; then
    _i=0
    while [ ! -s "$_prefix.kill" ] && [ "$_i" -lt 10 ]; do sleep 1; _i=$((_i + 1)); done
    [ "$(cat "$_prefix.kill" 2> /dev/null)" = KILL ] && _status=143
  fi
  return "$_status"
}

sf_limit() {
  if grep -E -i -q 'usage limit|usage_limit|rate limit|rate_limit|session limit|weekly limit|hit your limit|limit reached|limit will reset|try again at|quota|status:? 429' "$1.errors" "$1.log" 2> /dev/null; then echo true; else echo false; fi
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
    [ -n "$_value" ] && { printf '%s' "$_value"; return 0; }
  done
  return 0
}

sf_review_publish() {
  if [ -n "$3" ] && printf '%s\n' "$3" | jq -e -f "${here:?}/../schemas/review.jq" > /dev/null 2>&1; then
    sf_put "$1.review.json" "$3"
    return 0
  fi
  if [ -n "$3" ]; then
    sf_note "$1" "the review result breaks review.schema.json: $(printf '%s' "$3" | head -c 400)"
  elif [ "$2" -eq 0 ]; then
    sf_note "$1" "no review result"
  fi
  return 1
}

sf_finish() {
  _prefix=$1 _status=$2
  [ -z "$sf_failed" ] || { sf_note "$_prefix" "adapter: cannot write $(printf '%s' "$sf_failed" | tr '\n' ' ')"; _status=70; }
  _errors=$(grep -c . "$_prefix.errors" 2> /dev/null)
  _session=$(jq -c . "$_prefix.session.json" 2> /dev/null)
  _result() {
    jq -nc --arg v "$4" --arg a "$3" --argjson x "$_status" --argjson l "$(sf_limit "$_prefix")" --argjson n "${_errors:-0}" \
      --arg p "$_prefix" --argjson s "${_session:-null}" --arg f "$sf_failed" '
      {verb: $v, agent: $a, exit: $x, limit: $l, errors: $n, out_prefix: $p, session: $s, failed: ($f | split("\n") | map(select(. != "")))}'
  }
  sf_put "$_prefix.result.json" "$(_result "$@")" || _status=70
  sf_put "$_prefix.exit" "$_status" || _status=70
  _result "$@"
  exit "$_status"
}

sf_fail_early() {
  sf_note "$1" "$4"
  sf_session_json "$1" "$2" "${5:-}" "" "" "" "" "${6:-}" "${7:-}"
  sf_finish "$1" 2 "$2" "$3"
}

sf_stop() {
  _prefix=$1
  _grace=${SHIP_FEATURES_STOP_GRACE:-30}
  _say() { jq -nc --arg r "$1" --arg p "$_prefix" --arg m "${2:-}" '{result: $r, out_prefix: $p} + (if $m == "" then {} else {problem: $m} end)'; }
  mkdir -p "$(dirname "$_prefix")" 2> /dev/null
  { printf '' > "$_prefix.stop"; } 2> /dev/null || { _say error "cannot write the stop file"; return 70; }
  _i=0
  while [ ! -s "$_prefix.pid" ] && [ ! -e "$_prefix.exit" ] && [ "$_i" -lt 120 ]; do sleep 1; _i=$((_i + 1)); done
  [ -s "$_prefix.pid" ] || [ -e "$_prefix.exit" ] || { _say absent "No pid file after 120 seconds."; return 1; }
  _pid='' _start='' _bad=''
  [ -s "$_prefix.pid" ] && read -r _pid _start _rest < "$_prefix.pid"
  _mark=ended
  sf_alive "$_pid" "$_start" && kill "$_pid" 2> /dev/null && _mark=TERM
  { printf '%s\n' "$_mark" > "$_prefix.stop"; } 2> /dev/null || _bad="cannot write the stop marker"
  [ "$_mark" = TERM ] || [ -n "$_bad" ] || { _say ended; return 0; }
  _i=0
  while sf_alive "$_pid" "$_start" && [ "$_i" -lt "$_grace" ]; do sleep 1; _i=$((_i + 1)); done
  sf_alive "$_pid" "$_start" && { { printf '' > "$_prefix.kill"; } 2> /dev/null || _bad="cannot write the kill marker"; }
  [ -e "$_prefix.kill" ] && [ -z "$_bad" ] && { _k=none; kill -9 "$_pid" 2> /dev/null && _k=KILL; { printf '%s\n' "$_k" > "$_prefix.kill"; } 2> /dev/null || _bad="cannot write the kill marker"; sleep 1; }
  sf_alive "$_pid" "$_start" && _bad="The agent still runs after KILL."
  [ -z "$_bad" ] || { _say error "$_bad"; return 70; }
  _say stopped
}

sf_check_begin() {
  [ $# -ge 3 ] || sf_usage "$usage"
  role=$2 rules=$3
  case $role in sub|review) ;; *) sf_check_fail "$1" "$role" "The role $role is not sub or review." "Run check with the role sub or review." ;; esac
  [ -f "$rules" ] || sf_check_fail "$1" "$role" "The rules file $rules does not exist." "Set rules.file to a file at the root of the worktree."
}

sf_self_fail() { jq -nc --arg a "$1" --arg p "$2" '{agent: $a, session_id: null, model: null, effort: null, problem: $p}'; exit 1; }

sf_check_fail() { jq -nc --arg a "$1" --arg r "$2" --arg p "$3" --arg f "$4" '{agent: $a, role: $r, ok: false, problem: $p, fix: $f}'; exit 1; }

sf_check_pass() { jq -nc --arg a "$1" --arg r "$2" --arg d "$3" '{agent: $a, role: $r, ok: true, detail: $d}'; exit 0; }

sf_main() {
  _verb=${1:-}
  [ $# -eq 0 ] || shift
  case $_verb in
    start)
      [ $# -ge 5 ] || sf_usage "$usage"
      _wt=$(sf_abs "$1") _in=$(sf_abs "$2") _model=$3 _effort=$4 _prefix=$(sf_abs "$5")
      shift 5
      turn start "$(sf_uuid)" "$_wt" "$_in" "$_prefix" "$_model" "$_effort" "$@"
      ;;
    send)
      [ $# -ge 4 ] || sf_usage "$usage"
      _session=$1 _wt=$(sf_abs "$2") _in=$(sf_abs "$3") _prefix=$(sf_abs "$4")
      shift 4
      turn send "$_session" "$_wt" "$_in" "$_prefix" "$(sf_requested "$_prefix" "$_session" model)" "$(sf_requested "$_prefix" "$_session" effort)" "$@"
      ;;
    stop) [ $# -eq 1 ] || sf_usage "$usage"; sf_stop "$(sf_abs "$1")" ;;
    *) sf_usage "$usage" ;;
  esac
}
