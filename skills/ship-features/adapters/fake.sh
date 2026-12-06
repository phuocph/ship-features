#!/bin/sh
set -u

usage='usage: fake.sh check <role> <rules file> | self | start <worktree> <prompt file> <model> <effort> <out prefix> | send <session id> <worktree> <message file> <out prefix> | review <worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> | stop <out prefix>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"

case_name=${SHIP_FEATURES_FAKE_CASE:-approve}
case $case_name in approve|findings|fail|limit|hang) ;; *) sf_usage "SHIP_FEATURES_FAKE_CASE must be approve, findings, fail, limit or hang" ;; esac

fake_agent() {
  parent=$(env | grep -c -E "^(CLAUDECODE|CLAUDE_CODE_SESSION_ID|CODEX_THREAD_ID)=")
  printf '{"type":"fake","case":"%s","parent_session_vars":%s}\n' "$1" "$parent"
  case $1 in
    fail) echo "fake agent: the turn failed" >&2; exit 1 ;;
    limit) echo "fake agent: You have hit your usage limit. Try again at 18:00." >&2; exit 1 ;;
    hang) exec sleep 86400 ;;
  esac
  exit 0
}

turn() {
  verb=$1
  session=$2
  worktree=$3
  input=$4
  prefix=$5
  model=$6
  effort=$7
  sf_prepare "$prefix"
  sf_clear_session_env
  [ -d "$worktree" ] || { echo "worktree $worktree does not exist" >> "$prefix.errors"; sf_session_json "$prefix" fake "$session" "" "" "" "" "$model" "$effort"; sf_finish "$prefix" 2 "$(sf_result "$prefix" "$verb" 2 fake)"; }
  (cd "$worktree" && sf_run "$prefix" "$session" "$input" fake_agent "$case_name")
  status=$?
  if [ "$status" -ne 0 ]; then
    sed 's/^/agent: /' "$prefix.log" >> "$prefix.errors"
  elif [ "$verb" = start ]; then
    echo ok > "$worktree/probe.txt"
  fi
  reported_model=$model
  reported_effort=$effort
  sf_is_default "$model" && reported_model=fake-model
  sf_is_default "$effort" && reported_effort=fake-effort
  sf_session_json "$prefix" fake "$session" "$reported_model" "$reported_effort" "fake adapter" "fake adapter" "$model" "$effort"
  if [ "$verb" = review ] && [ "$status" -eq 0 ]; then
    if [ "$case_name" = findings ]; then
      jq -n '{verdict: "incorrect", explanation: "The fake reviewer found two defects.", findings: [
        {title: "[P1] Handle the empty list", body: "An empty list raises an error.", priority: 1, file: "ship-features-probe.txt", start_line: 1, end_line: 1},
        {title: "[P3] Name the constant", body: "The number has no name.", priority: null, file: "ship-features-probe.txt", start_line: 1, end_line: 1}]}' > "$prefix.review.json"
    else
      jq -n '{verdict: "correct", explanation: "The fake reviewer found no defect.", findings: []}' > "$prefix.review.json"
    fi
  fi
  sf_finish "$prefix" "$status" "$(sf_result "$prefix" "$verb" "$status" fake)"
}

[ $# -ge 1 ] || sf_usage "$usage"
verb=$1
shift

case $verb in
  check)
    [ $# -ge 2 ] || sf_usage "$usage"
    [ "$case_name" = fail ] && sf_check_fail fake "$1" "The fake adapter is set to fail." "Unset SHIP_FEATURES_FAKE_CASE."
    [ -f "$2" ] || sf_check_fail fake "$1" "The rules file $2 does not exist." "Set rules.file in .ship-features.yml."
    sf_check_pass fake "$1" "fake adapter"
    ;;
  self)
    if [ -n "${SHIP_FEATURES_FAKE_SELF:-}" ]; then
      jq -nc --arg s "$SHIP_FEATURES_FAKE_SELF" '{agent: "fake", session_id: $s, model: "fake-model", effort: "fake-effort", source: {session_id: "SHIP_FEATURES_FAKE_SELF", model: "fake adapter", effort: "fake adapter"}}'
      exit 0
    fi
    jq -nc '{agent: "fake", session_id: null, model: null, effort: null, problem: "SHIP_FEATURES_FAKE_SELF is not set."}'
    exit 1
    ;;
  start)
    [ $# -ge 5 ] || sf_usage "$usage"
    turn start "fake-$(sf_uuid)" "$1" "$2" "$5" "$3" "$4"
    ;;
  send)
    [ $# -ge 4 ] || sf_usage "$usage"
    if live=$(sf_live_turn "$4" "$1"); then sf_refuse "$4" "$live" "$1"; fi
    model=$(sf_requested "$4" "$1" model)
    effort=$(sf_requested "$4" "$1" effort)
    turn send "$1" "$2" "$3" "$4" "$model" "$effort"
    ;;
  review)
    [ $# -ge 7 ] || sf_usage "$usage"
    mkdir -p "$(dirname "$5")" || exit 70
    printf 'Review HEAD against %s with %s of %s.\n' "$2" "$7" "$6" > "${5}.prompt"
    turn review "fake-$(sf_uuid)" "$1" "${5}.prompt" "$5" "$3" "$4"
    ;;
  stop)
    [ $# -ge 1 ] || sf_usage "$usage"
    sf_stop "$1"
    ;;
  *) sf_usage "$usage" ;;
esac
