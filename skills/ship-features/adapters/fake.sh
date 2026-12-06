#!/bin/sh
set -u

usage='usage: fake.sh check <role> <rules file> | self | start <worktree> <prompt file> <model> <effort> <out prefix> | send <session id> <worktree> <message file> <out prefix> | review <worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> | stop <out prefix>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"

case_name=${SHIP_FEATURES_FAKE_CASE:-approve}
case $case_name in approve|findings|fail|limit|hang|invalid) ;; *) sf_usage "SHIP_FEATURES_FAKE_CASE must be approve, findings, fail, limit, hang or invalid" ;; esac

fake_agent() {
  parent=$(env | grep -c -E "^(CLAUDECODE|CLAUDE_CODE_SESSION_ID|CODEX_THREAD_ID)=")
  printf '{"type":"fake","case":"%s","parent_session_vars":%s,"cwd":"%s"}\n' "$1" "$parent" "$(pwd -P)"
  case $1 in
    fail) echo "fake agent: the turn failed" >&2; exit 1 ;;
    limit) echo "fake agent: You have hit your usage limit. Try again at 18:00." >&2; exit 1 ;;
    hang) exec sleep 86400 ;;
  esac
  exit 0
}

turn() {
  verb=$1 session=$2 worktree=$3 input=$4 prefix=$5 model=$6 effort=$7
  sf_prepare "$prefix"
  [ "$verb" = send ] && sf_session_claim "$session" "$prefix"
  sf_clear_session_env
  [ -d "$worktree" ] || sf_fail_early "$prefix" fake "$verb" "worktree $worktree does not exist" "$session" "$model" "$effort"
  [ -f "$input" ] || sf_fail_early "$prefix" fake "$verb" "input file $input does not exist" "$session" "$model" "$effort"
  (cd "$worktree" && sf_run "$prefix" "$session" "$input" fake_agent "$case_name")
  status=$?
  if [ "$status" -ne 0 ]; then
    sed 's/^/agent: /' "$prefix.log" >> "$prefix.errors"
  elif [ "$verb" = start ]; then
    probe=${SHIP_FEATURES_FAKE_PROBE_FILE:-probe.txt}
    echo ok > "$worktree/$probe"
  fi
  reported_model=$model
  reported_effort=$effort
  sf_is_default "$model" && reported_model=fake-model
  sf_is_default "$effort" && reported_effort=fake-effort
  sf_session_json "$prefix" fake "$session" "$reported_model" "$reported_effort" "fake adapter" "fake adapter" "$model" "$effort"
  if [ "$verb" = review ] && [ "$status" -eq 0 ]; then
    case $case_name in
      findings)
        jq -n '{verdict: "incorrect", explanation: "The fake reviewer found two defects.", findings: [
          {title: "[P1] Handle the empty list", body: "An empty list raises an error.", priority: 1, file: "ship-features-probe.txt", start_line: 1, end_line: 1},
          {title: "[P3] Name the constant", body: "The number has no name.", priority: null, file: "ship-features-probe.txt", start_line: 1, end_line: 1}]}' ;;
      invalid)
        jq -n '{verdict: "incorrect", explanation: "", findings: [{title: "x", body: "y", priority: 7, file: "f", start_line: 0, end_line: 1}]}' ;;
      *)
        jq -n '{verdict: "correct", explanation: "The fake reviewer found no defect.", findings: []}' ;;
    esac > "$prefix.review.json.tmp"
    sf_review_publish "$prefix" "$status"
    [ -e "$prefix.review.json" ] || status=1
  fi
  sf_finish "$prefix" "$status" fake "$verb"
}

[ $# -ge 1 ] || sf_usage "$usage"
verb=$1
shift

case $verb in
  check)
    [ $# -eq 2 ] || sf_usage "$usage"
    [ "$case_name" = fail ] && sf_check_fail fake "$1" "The fake adapter is set to fail." "Unset SHIP_FEATURES_FAKE_CASE."
    [ -f "$2" ] || sf_check_fail fake "$1" "The rules file $2 does not exist." "Set rules.file in .ship-features.yml."
    sf_check_pass fake "$1" "fake adapter"
    ;;
  self)
    [ $# -eq 0 ] || sf_usage "$usage"
    if [ -n "${SHIP_FEATURES_FAKE_SELF:-}" ]; then
      jq -nc --arg s "$SHIP_FEATURES_FAKE_SELF" '{agent: "fake", session_id: $s, model: "fake-model", effort: "fake-effort", source: {session_id: "SHIP_FEATURES_FAKE_SELF", model: "fake adapter", effort: "fake adapter"}}'
      exit 0
    fi
    jq -nc '{agent: "fake", session_id: null, model: null, effort: null, problem: "SHIP_FEATURES_FAKE_SELF is not set."}'
    exit 1
    ;;
  start)
    [ $# -ge 5 ] || sf_usage "$usage"
    turn start "fake-$(sf_uuid)" "$(sf_abs "$1")" "$(sf_abs "$2")" "$(sf_abs "$5")" "$3" "$4"
    ;;
  send)
    [ $# -ge 4 ] || sf_usage "$usage"
    prefix=$(sf_abs "$4")
    turn send "$1" "$(sf_abs "$2")" "$(sf_abs "$3")" "$prefix" "$(sf_requested "$prefix" "$1" model)" "$(sf_requested "$prefix" "$1" effort)"
    ;;
  review)
    [ $# -ge 7 ] || sf_usage "$usage"
    prefix=$(sf_abs "$5")
    mkdir -p "$(dirname "$prefix")" || sf_storage "cannot create the directory of $prefix"
    [ -e "$prefix.claim" ] && sf_refuse "$prefix" "The out prefix $prefix was used before. Each call needs a new out prefix." ""
    printf 'Review HEAD against %s with %s of %s.\n' "$2" "$7" "$6" > "$prefix.prompt" || sf_storage "cannot write $prefix.prompt"
    turn review "fake-$(sf_uuid)" "$(sf_abs "$1")" "$prefix.prompt" "$prefix" "$3" "$4"
    ;;
  stop)
    [ $# -eq 1 ] || sf_usage "$usage"
    sf_stop "$(sf_abs "$1")"
    ;;
  *) sf_usage "$usage" ;;
esac
