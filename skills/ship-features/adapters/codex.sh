#!/bin/sh
set -u

usage='usage: codex.sh check <role> <rules file> | self | start <worktree> <prompt file> <model> <effort> <out prefix> [flags] | send <session id> <worktree> <message file> <out prefix> [flags] | review <worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> [flags] | stop <out prefix>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"

codex_home=${CODEX_HOME:-$HOME/.codex}
doc_bytes=${SHIP_FEATURES_CODEX_DOC_BYTES:-65536}

codex_bin() {
  if [ -n "${SHIP_FEATURES_CODEX:-}" ]; then printf '%s' "$SHIP_FEATURES_CODEX"; return 0; fi
  if command -v codex > /dev/null; then command -v codex; return 0; fi
  app=/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex
  if [ -x "$app" ]; then printf '%s' "$app"; return 0; fi
  return 1
}

record_of() {
  for record in "$codex_home"/sessions/*/*/*/rollout-*-"$1".jsonl; do
    [ -f "$record" ] && { printf '%s' "$record"; return 0; }
  done
  return 0
}

settings_of() {
  record=$(record_of "$1")
  [ -n "$record" ] || return 1
  jq -c 'select(.payload.type == "thread_settings_applied") | .payload.thread_settings | {model, effort: .reasoning_effort}' "$record" | tail -n 1
}

thread_of() {
  jq -rR 'fromjson? | select(.type == "thread.started") | .thread_id' "$1.events.jsonl" 2> /dev/null | head -n 1
}

collect_errors() {
  jq -rR 'fromjson? | (select(.type == "item.completed" and .item.type == "error") | .item.message), (select(.type == "error") | .message), (select(.type == "turn.failed") | .error.message // "turn failed")' "$1.events.jsonl" 2> /dev/null | grep -v '^$' >> "$1.errors"
}

log_errors() {
  [ "$2" -eq 0 ] && return 0
  grep -v '^Reading additional input' "$1.log" | grep -i -E 'error|denied|not inside|failed|limit' >> "$1.errors"
  [ -s "$1.errors" ] || printf 'codex exited with status %s: %s\n' "$2" "$(tail -n 1 "$1.log")" >> "$1.errors"
}

write_session() {
  prefix=$1
  thread=$2
  model=$3
  effort=$4
  settings=''
  [ -n "$thread" ] && settings=$(settings_of "$thread")
  if [ -n "$settings" ]; then
    sf_session_json "$prefix" codex "$thread" "$(printf '%s' "$settings" | jq -r '.model // empty')" "$(printf '%s' "$settings" | jq -r '.effort // empty')" \
      "session record: thread_settings_applied" "session record: thread_settings_applied" "$model" "$effort"
  else
    sf_session_json "$prefix" codex "$thread" "" "" "" "" "$model" "$effort"
  fi
}

run_turn() {
  verb=$1
  session=$2
  worktree=$3
  input=$4
  prefix=$5
  model=$6
  effort=$7
  shift 7
  sf_prepare "$prefix"
  [ "$verb" = send ] && sf_session_claim "$session" "$prefix"
  sf_clear_session_env
  bin=$(codex_bin) || sf_fail_early "$prefix" codex "$verb" "codex CLI not found" "$session" "$model" "$effort"
  [ -d "$worktree" ] || sf_fail_early "$prefix" codex "$verb" "worktree $worktree does not exist" "$session" "$model" "$effort"
  [ -f "$input" ] || sf_fail_early "$prefix" codex "$verb" "input file $input does not exist" "$session" "$model" "$effort"
  if [ "$verb" = start ]; then
    set -- "$@" -
  else
    set -- "$@" "$session" -
  fi
  sf_is_default "$effort" || set -- -c "model_reasoning_effort=\"$effort\"" "$@"
  sf_is_default "$model" || set -- -m "$model" "$@"
  if [ "$verb" = start ]; then
    set -- "$bin" exec --json -C "$worktree" "$@"
  else
    set -- "$bin" exec resume --json "$@"
  fi
  (cd "$worktree" && sf_run "$prefix" "$session" "$input" "$@")
  status=$?
  collect_errors "$prefix"
  log_errors "$prefix" "$status"
  thread=$(thread_of "$prefix")
  [ -n "$thread" ] || thread=$session
  write_session "$prefix" "$thread" "$model" "$effort"
  sf_finish "$prefix" "$status" codex "$verb"
}

review() {
  worktree=$1
  base=$2
  model=$3
  effort=$4
  prefix=$5
  rules=$6
  shift 7
  sf_prepare "$prefix"
  sf_clear_session_env
  [ $# -eq 0 ] && set -- -c 'sandbox_mode="read-only"'
  bin=$(codex_bin) || sf_fail_early "$prefix" codex review "codex CLI not found" "" "$model" "$effort"
  [ -d "$worktree" ] || sf_fail_early "$prefix" codex review "worktree $worktree does not exist" "" "$model" "$effort"
  case $rules in /*) rules_path=$rules ;; *) rules_path=$worktree/$rules ;; esac
  bytes=$(wc -c < "$rules_path" 2> /dev/null | tr -d ' ')
  if [ -z "$bytes" ] || [ "$bytes" -gt "$doc_bytes" ]; then
    sf_fail_early "$prefix" codex review "rules file $rules has ${bytes:-no} bytes, the budget is $doc_bytes" "" "$model" "$effort"
  fi
  sf_is_default "$effort" || set -- -c "model_reasoning_effort=\"$effort\"" "$@"
  sf_is_default "$model" || set -- -m "$model" "$@"
  (cd "$worktree" && sf_run "$prefix" "" /dev/null "$bin" exec review --base "$base" -c "project_doc_max_bytes=$doc_bytes" --json "$@")
  status=$?
  collect_errors "$prefix"
  log_errors "$prefix" "$status"
  thread=$(thread_of "$prefix")
  record=''
  [ -n "$thread" ] && record=$(record_of "$thread")
  if [ -n "$record" ]; then
    real=$(cd "$worktree" && pwd -P)
    jq -c 'select(.payload.item.type == "ExitedReviewMode") | .payload.item.review_output' "$record" | tail -n 1 |
      jq --arg a "$worktree/" --arg b "$real/" '
        if (.overall_correctness == "patch is correct" or .overall_correctness == "patch is incorrect") and ((.findings // []) | type == "array") then
          {verdict: (if .overall_correctness == "patch is correct" then "correct" else "incorrect" end),
           explanation: (.overall_explanation // ""),
           findings: [(.findings // [])[] | {
             title: (.title // ""), body: (.body // ""),
             priority: (if (.priority | type) == "number" then .priority else null end),
             file: ((.code_location.absolute_file_path // "") | ltrimstr($a) | ltrimstr($b)),
             start_line: (.code_location.line_range.start // 1),
             end_line: (.code_location.line_range.end // .code_location.line_range.start // 1)}]}
        else empty end' > "$prefix.review.json.tmp"
    sf_review_publish "$prefix" "$status"
    dir=$(dirname "$record")
    for file in "$dir"/rollout-*.jsonl; do
      jq -e --arg t "$thread" 'select(.type == "session_meta") | .payload | select(.id == $t or .parent_thread_id == $t)' "$file" > /dev/null 2>&1 &&
        jq -c 'select(.payload.type == "thread_settings_applied") | .payload.thread_settings | {model, effort: .reasoning_effort}' "$file"
    done | sort -u > "$prefix.threads.jsonl"
  elif [ "$status" -eq 0 ]; then
    sf_note "$prefix" "no session record for thread ${thread:-unknown}"
  fi
  write_session "$prefix" "$thread" "$model" "$effort"
  if [ -s "$prefix.threads.jsonl" ]; then
    jq --slurpfile t "$prefix.threads.jsonl" '.threads = $t' "$prefix.session.json" > "$prefix.session.json.tmp" && mv "$prefix.session.json.tmp" "$prefix.session.json"
  fi
  rm -f "$prefix.threads.jsonl"
  [ -e "$prefix.review.json" ] || [ "$status" -ne 0 ] || status=1
  sf_finish "$prefix" "$status" codex review
}

[ $# -ge 1 ] || sf_usage "$usage"
verb=$1
shift

case $verb in
  check)
    [ $# -ge 2 ] || sf_usage "$usage"
    role=$1
    rules=$2
    bin=$(codex_bin) || sf_check_fail codex "$role" "The codex CLI is not on PATH." "Install the Codex CLI, or set SHIP_FEATURES_CODEX to its path."
    "$bin" login status > /dev/null 2>&1 || sf_check_fail codex "$role" "The codex CLI is not signed in." "Run: codex login"
    if [ "$role" = review ]; then
      [ -f "$rules" ] || sf_check_fail codex review "The rules file $rules does not exist." "Create $rules with the review rules section."
      dir=$(cd "$(dirname "$rules")" && pwd -P)
      top=$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null)
      if [ "$(basename "$rules")" != AGENTS.md ] || [ "$dir" != "$top" ]; then
        sf_check_fail codex review "A Codex review loads AGENTS.md from the root of the worktree, and $rules is another file." "Set rules.file to AGENTS.md at the root of the repository, or choose another review agent."
      fi
      [ ! -e "$top/AGENTS.override.md" ] || sf_check_fail codex review "$top/AGENTS.override.md replaces AGENTS.md in a Codex review." "Remove AGENTS.override.md from the repository, or choose another review agent."
      bytes=$(wc -c < "$rules" | tr -d ' ')
      [ "$bytes" -le "$doc_bytes" ] || sf_check_fail codex review "$rules has $bytes bytes, and the review loads $doc_bytes bytes." "Make $rules shorter, or set SHIP_FEATURES_CODEX_DOC_BYTES after one review by hand shows that a larger budget loads the whole file."
    fi
    sf_check_pass codex "$role" "$("$bin" --version 2> /dev/null | head -n 1)"
    ;;
  self)
    if [ -z "${CODEX_THREAD_ID:-}" ]; then
      jq -nc '{agent: "codex", session_id: null, model: null, effort: null, problem: "CODEX_THREAD_ID is not set."}'
      exit 1
    fi
    settings=$(settings_of "$CODEX_THREAD_ID")
    [ -n "$settings" ] || settings='{}'
    jq -nc --arg s "$CODEX_THREAD_ID" --argjson t "$settings" '{agent: "codex", session_id: $s, model: ($t.model // null), effort: ($t.effort // null), source: {session_id: "CODEX_THREAD_ID", model: "session record: thread_settings_applied", effort: "session record: thread_settings_applied"}}'
    ;;
  start)
    [ $# -ge 5 ] || sf_usage "$usage"
    worktree=$(sf_abs "$1") prompt=$(sf_abs "$2") model=$3 effort=$4 prefix=$(sf_abs "$5")
    shift 5
    run_turn start "" "$worktree" "$prompt" "$prefix" "$model" "$effort" "$@"
    ;;
  send)
    [ $# -ge 4 ] || sf_usage "$usage"
    session=$1 worktree=$(sf_abs "$2") message=$(sf_abs "$3") prefix=$(sf_abs "$4")
    shift 4
    model=$(sf_requested "$prefix" "$session" model)
    effort=$(sf_requested "$prefix" "$session" effort)
    run_turn send "$session" "$worktree" "$message" "$prefix" "$model" "$effort" "$@"
    ;;
  review)
    [ $# -ge 7 ] || sf_usage "$usage"
    worktree=$(sf_abs "$1") base=$2 model=$3 effort=$4 prefix=$(sf_abs "$5") rules=$6 heading=$7
    shift 7
    review "$worktree" "$base" "$model" "$effort" "$prefix" "$rules" "$heading" "$@"
    ;;
  stop)
    [ $# -ge 1 ] || sf_usage "$usage"
    sf_stop "$(sf_abs "$1")"
    ;;
  *) sf_usage "$usage" ;;
esac
