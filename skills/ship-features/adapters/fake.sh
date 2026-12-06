#!/bin/sh
set -u

usage='usage: fake.sh check <role> <rules file> [flags] | self | start <worktree> <prompt file> <model> <effort> <out prefix> [flags] | send <session id> <worktree> <message file> <out prefix> [flags] | review <worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> [flags] | stop <out prefix>'

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 70
. "$here/lib.sh"

case_name=${SHIP_FEATURES_FAKE_CASE:-approve}
case $case_name in approve|findings|fail|limit|hang|deaf|invalid) ;; *) sf_usage "SHIP_FEATURES_FAKE_CASE must be approve, findings, fail, limit, hang, deaf or invalid" ;; esac

fake_review() {
  case $case_name in
    findings)
      jq -n '{verdict: "incorrect", explanation: "The fake reviewer found two defects.", findings: [
        {title: "[P1] Handle the empty list", body: "An empty list raises an error.", priority: 1, file: "probe.txt", start_line: 1, end_line: 1},
        {title: "[P3] Name the constant", body: "The number has no name.", priority: null, file: "probe.txt", start_line: 1, end_line: 1}]}' ;;
    invalid)
      jq -n '{verdict: "incorrect", explanation: "", findings: [{title: "x", body: "y", priority: 7, file: "f", start_line: 0, end_line: 1}]}' ;;
    *)
      jq -n '{verdict: "correct", explanation: "The fake reviewer found no defect.", findings: []}' ;;
  esac
}

turn() {
  verb=$1 session=$2 worktree=$3 input=$4 prefix=$5 model=$6 effort=$7
  sf_begin "$prefix"
  sf_clear_session_env
  [ -d "$worktree" ] || sf_fail_early "$prefix" fake "$verb" "worktree $worktree does not exist" "$session" "$model" "$effort"
  [ -f "$input" ] || sf_fail_early "$prefix" fake "$verb" "input file $input does not exist" "$session" "$model" "$effort"
  sf_run "$prefix" "$input" "$worktree" sh "$here/fake.sh" agent
  status=$?
  [ "$status" -eq 0 ] || sf_note "$prefix" "$(sed 's/^/agent: /' "$prefix.log"; echo "fake agent exited with status $status")"
  reported_model=$model reported_effort=$effort
  sf_is_default "$model" && reported_model=fake-model
  sf_is_default "$effort" && reported_effort=fake-effort
  sf_session_json "$prefix" fake "$session" "$reported_model" "$reported_effort" "fake adapter" "fake adapter" "$model" "$effort"
  if [ "$verb" = review ] && [ "$status" -eq 0 ]; then
    review=$(fake_review)
    sf_review_publish "$prefix" "$status" "$review" || status=1
  fi
  sf_finish "$prefix" "$status" fake "$verb"
}

[ $# -ge 1 ] || sf_usage "$usage"
verb=$1
shift

case $verb in
  agent)
    [ "$case_name" = deaf ] && trap '' TERM
    input=$(cat)
    jq -nc --arg c "$case_name" --arg i "$input" --arg d "$(pwd -P)" --argjson n "$(env | grep -c -E '^(CLAUDECODE|CLAUDE_CODE_SESSION_ID|CODEX_THREAD_ID)=')" \
      '{type: "fake", case: $c, input: $i, cwd: $d, parent_session_vars: $n}'
    case $case_name in
      fail) echo "fake agent: the turn failed" >&2; exit 1 ;;
      limit) echo "fake agent: You have hit your usage limit. Try again at 18:00." >&2; exit 1 ;;
      hang) exec sleep 86400 ;;
      deaf) while :; do sleep 1; done ;;
    esac
    file=$(printf '%s\n' "$input" | tr -d '\140' | sed -n 's/^Write the word ok to the file \([^ ]*\) and stop\.$/\1/p' | head -n 1)
    case $file in ''|*/*|.*) ;; *) echo ok > "$file" ;; esac
    ;;
  check)
    [ $# -ge 2 ] || sf_usage "$usage"
    [ "$case_name" = fail ] && sf_check_fail fake "$1" "The fake adapter is set to fail." "Unset SHIP_FEATURES_FAKE_CASE."
    [ -f "$2" ] || sf_check_fail fake "$1" "The rules file $2 does not exist." "Set rules.file in .ship-features.yml."
    sf_check_pass fake "$1" "fake adapter"
    ;;
  self)
    if [ -z "${SHIP_FEATURES_FAKE_SELF:-}" ]; then
      jq -nc '{agent: "fake", session_id: null, model: null, effort: null, problem: "SHIP_FEATURES_FAKE_SELF is not set."}'
      exit 1
    fi
    jq -nc --arg s "$SHIP_FEATURES_FAKE_SELF" '{agent: "fake", session_id: $s, model: "fake-model", effort: "fake-effort", source: {session_id: "SHIP_FEATURES_FAKE_SELF", model: "fake adapter", effort: "fake adapter"}}'
    ;;
  review)
    [ $# -ge 7 ] || sf_usage "$usage"
    prefix=$(sf_abs "$5")
    sf_begin "$prefix"
    if ! sf_put "$prefix.prompt" "$(printf 'Review HEAD against %s with %s of %s.' "$2" "$7" "$6")"; then
      sf_fail_early "$prefix" fake review "cannot write $prefix.prompt"
    fi
    turn review "$(sf_uuid)" "$(sf_abs "$1")" "$prefix.prompt" "$prefix" "$3" "$4"
    ;;
  *) sf_main "$verb" "$@" ;;
esac
