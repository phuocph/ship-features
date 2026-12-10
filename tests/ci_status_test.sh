#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  ci_status_test: $*" >&2; exit 1; }
filter=$(sed -n "s#^printf '%s\\\\n' \"\$s\" | jq -r --arg c \"\$(jq -r .config.ci.status_context \"<run directory>/run.json\")\" '\(.*\)'\$#\1#p" "$root/skills/ship-features/deploy.md")
[ "$(printf '%s\n' "$filter" | grep -c .)" -eq 1 ] || fail "deploy.md has no single CI status filter"
status() { jq -cn --arg c "$1" --arg s "$2" '{context: $c, state: $s}'; }
expect() {
  got=$(printf '{"state":"pending","statuses":[%s]}' "$2" | jq -r --arg c "$context" "$filter") || fail "the filter failed on $3"
  [ "$got" = "$1" ] || fail "$3 gives $got, $1 expected"
}
context=signoff
other=$(status ci/other success)
expect success "$(status signoff success),$other" "a passed status"
expect pending "$other,$(status signoff pending)" "a pending status"
expect failure "$(status signoff failure),$other" "a failed status"
expect error "$(status signoff error)" "an error status"
expect missing "$other" "only a status of another context"
expect missing "" "an empty list"
context="sign \"off\" \$HOME"
expect success "$(status "$context" success),$(status signoff failure)" "a context with a space, a quotation mark and a dollar sign"
expect missing "$(status signoff success)" "a status of another context for a context with a space, a quotation mark and a dollar sign"
