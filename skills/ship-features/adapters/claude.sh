#!/bin/sh
set -u

usage='usage: claude.sh check <role> <rules file> | self | start <worktree> <prompt file> <model> <effort> <out prefix> [flags] | send <session id> <worktree> <message file> <out prefix> [flags] | review <worktree> <base ref> <model> <effort> <out prefix> <rules file> <rules heading> [flags] | stop <out prefix>'

here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"

claude_bin=${SHIP_FEATURES_CLAUDE:-claude}
config_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
schema="$here/../schemas/review.schema.json"

transcript_of() {
  find "$config_dir/projects" -maxdepth 2 -name "$1.jsonl" 2> /dev/null | head -n 1
}

transcript_value() {
  file=$(transcript_of "$1")
  [ -n "$file" ] || return 0
  jq -r --arg k "$2" 'select(.type == "assistant") | (if $k == "model" then .message.model else .[$k] end) // empty' "$file" 2> /dev/null | tail -n 1
}

collect_errors() {
  jq -rR 'fromjson? | select(.type == "result" and .is_error == true) | (.result // .subtype // "error result")' "$1.events.jsonl" 2> /dev/null | grep -v '^$' >> "$1.errors"
  if [ "$2" -ne 0 ]; then
    grep -v '^$' "$1.log" >> "$1.errors"
    [ -s "$1.errors" ] || printf 'claude exited with status %s\n' "$2" >> "$1.errors"
  fi
}

write_session() {
  prefix=$1
  fallback=$2
  requested_model=$3
  requested_effort=$4
  init=$(jq -cR 'fromjson? | select(.type == "system" and .subtype == "init")' "$prefix.events.jsonl" 2> /dev/null | head -n 1)
  [ -n "$init" ] || init='{}'
  session=$(printf '%s' "$init" | jq -r '.session_id // empty')
  [ -n "$session" ] || session=$fallback
  model=$(printf '%s' "$init" | jq -r '.model // empty')
  model_source='init event'
  if [ -z "$model" ]; then model=$(transcript_value "$session" model); model_source=transcript; fi
  [ -n "$model" ] || model_source=''
  effort=$(transcript_value "$session" effort)
  effort_source=transcript
  [ -n "$effort" ] || effort_source=''
  sf_session_json "$prefix" claude "$session" "$model" "$effort" "$model_source" "$effort_source" "$requested_model" "$requested_effort"
}

turn() {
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
  command -v "$claude_bin" > /dev/null || sf_fail_early "$prefix" claude "$verb" "claude CLI not found" "$session" "$model" "$effort"
  [ -d "$worktree" ] || sf_fail_early "$prefix" claude "$verb" "worktree $worktree does not exist" "$session" "$model" "$effort"
  [ -f "$input" ] || sf_fail_early "$prefix" claude "$verb" "input file $input does not exist" "$session" "$model" "$effort"
  sf_is_default "$effort" || set -- --effort "$effort" "$@"
  sf_is_default "$model" || set -- --model "$model" "$@"
  if [ "$verb" = send ]; then
    set -- "$claude_bin" -p --resume "$session" --output-format stream-json --verbose "$@"
  else
    set -- "$claude_bin" -p --session-id "$session" --output-format stream-json --verbose "$@"
  fi
  (cd "$worktree" && sf_run "$prefix" "$session" "$input" "$@")
  status=$?
  collect_errors "$prefix" "$status"
  write_session "$prefix" "$session" "$model" "$effort"
  if [ "$verb" = review ]; then
    jq -cR 'fromjson? | select(.type == "result") | (.structured_output // (.result | fromjson?) // empty)' "$prefix.events.jsonl" 2> /dev/null | tail -n 1 |
      jq 'select((.verdict == "correct" or .verdict == "incorrect") and (.findings | type == "array"))
        | {verdict, explanation: (.explanation // ""), findings: [.findings[] | {title: (.title // ""), body: (.body // ""), priority: (if (.priority | type) == "number" then .priority else null end), file: (.file // ""), start_line: (.start_line // 1), end_line: (.end_line // .start_line // 1)}]}' > "$prefix.review.json.tmp" 2> /dev/null
    sf_review_publish "$prefix" "$status"
    [ -e "$prefix.review.json" ] || [ "$status" -ne 0 ] || status=1
  fi
  sf_finish "$prefix" "$status" claude "$verb"
}

[ $# -ge 1 ] || sf_usage "$usage"
verb=$1
shift

case $verb in
  check)
    [ $# -ge 2 ] || sf_usage "$usage"
    role=$1
    rules=$2
    command -v "$claude_bin" > /dev/null || sf_check_fail claude "$role" "The claude CLI is not on PATH." "Install Claude Code, or set SHIP_FEATURES_CLAUDE to its path."
    if [ -z "${ANTHROPIC_API_KEY:-}" ]; then
      auth=$("$claude_bin" auth status 2> /dev/null)
      [ "$(printf '%s' "$auth" | jq -r '.loggedIn // false' 2> /dev/null)" = true ] || sf_check_fail claude "$role" "The claude CLI is not signed in: claude auth status has loggedIn false." "Run: claude auth login"
    fi
    if [ "$role" = review ]; then
      [ -f "$rules" ] || sf_check_fail claude review "The rules file $rules does not exist." "Create $rules with the review rules section."
      [ -f "$schema" ] || sf_check_fail claude review "The review schema $schema is missing." "Install the plugin again."
    fi
    sf_check_pass claude "$role" "$("$claude_bin" --version 2> /dev/null | head -n 1)"
    ;;
  self)
    if [ "${CLAUDECODE:-}" != 1 ] || [ -z "${CLAUDE_CODE_SESSION_ID:-}" ]; then
      jq -nc '{agent: "claude", session_id: null, model: null, effort: null, problem: "CLAUDECODE or CLAUDE_CODE_SESSION_ID is not set."}'
      exit 1
    fi
    model=$(transcript_value "$CLAUDE_CODE_SESSION_ID" model)
    effort=${CLAUDE_EFFORT:-}
    effort_source=CLAUDE_EFFORT
    if [ -z "$effort" ]; then effort=$(transcript_value "$CLAUDE_CODE_SESSION_ID" effort); effort_source=transcript; fi
    jq -nc --arg s "$CLAUDE_CODE_SESSION_ID" --arg m "$model" --arg e "$effort" --arg es "$effort_source" '
      def n: if . == "" then null else . end;
      {agent: "claude", session_id: $s, model: ($m | n), effort: ($e | n), source: {session_id: "CLAUDE_CODE_SESSION_ID", model: (if $m == "" then null else "transcript" end), effort: (if $e == "" then null else $es end)}}'
    ;;
  start)
    [ $# -ge 5 ] || sf_usage "$usage"
    worktree=$(sf_abs "$1") prompt=$(sf_abs "$2") model=$3 effort=$4 prefix=$(sf_abs "$5")
    shift 5
    turn start "$(sf_uuid)" "$worktree" "$prompt" "$prefix" "$model" "$effort" "$@"
    ;;
  send)
    [ $# -ge 4 ] || sf_usage "$usage"
    session=$1 worktree=$(sf_abs "$2") message=$(sf_abs "$3") prefix=$(sf_abs "$4")
    shift 4
    model=$(sf_requested "$prefix" "$session" model)
    effort=$(sf_requested "$prefix" "$session" effort)
    turn send "$session" "$worktree" "$message" "$prefix" "$model" "$effort" "$@"
    ;;
  review)
    [ $# -ge 7 ] || sf_usage "$usage"
    worktree=$(sf_abs "$1") base=$2 model=$3 effort=$4 prefix=$(sf_abs "$5") rules=$6 heading=$7
    shift 7
    [ $# -eq 0 ] && set -- --permission-mode dontAsk --allowedTools 'Read,Grep,Glob,Bash(git diff:*),Bash(git log:*),Bash(git show:*),Bash(git merge-base:*),Bash(git status:*)'
    history=${SHIP_FEATURES_REVIEW_HISTORY:-tmp/review}
    mkdir -p "$(dirname "$prefix")" || sf_storage "cannot create the directory of $prefix"
    [ -e "$prefix.claim" ] && sf_refuse "$prefix" "The out prefix $prefix was used before. Each call needs a new out prefix." ""
    {
      printf 'You review one change. Follow these four orders.\n'
      printf '1. Review the diff of HEAD against its merge base with %s: run git diff %s...HEAD. Read other files only to confirm a finding.\n' "$base" "$base"
      printf '2. Apply the section "%s" of %s. Read that section before the diff.\n' "$heading" "$rules"
      printf '3. Read each file in %s when the directory exists. These are the comments of the earlier review rounds.\n' "$history"
      printf '4. Change no file, and run no command that writes.\n'
      printf 'Give the verdict "correct" when the diff adds no defect, else "incorrect". Each finding has a title that starts with its tag [P0] to [P3], a body that names the input that gives the wrong result, the priority as an integer from 0 to 3, the file path from the repository root, and the first and last line.\n'
    } > "$prefix.prompt" || sf_storage "cannot write $prefix.prompt"
    turn review "$(sf_uuid)" "$worktree" "$prefix.prompt" "$prefix" "$model" "$effort" --json-schema "$(cat "$schema")" "$@"
    ;;
  stop)
    [ $# -ge 1 ] || sf_usage "$usage"
    sf_stop "$(sf_abs "$1")"
    ;;
  *) sf_usage "$usage" ;;
esac
