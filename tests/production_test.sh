#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "  production_test: $*" >&2; exit 1; }
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'exec 2> /dev/null; [ -s "$tmp/sleeper" ] && kill -9 "$(cat "$tmp/sleeper")"; rm -rf "$tmp"' EXIT
repo="$tmp/my shop" run="$tmp/run dir"
mkdir -p "$run"
git init -q -b main "$repo" || fail "cannot create the test repository"
commit() { git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$1" && git -C "$repo" rev-parse HEAD; }
if ! { old=$(commit old) && tip=$(commit tip); }; then fail "cannot commit the base"; fi
if ! { git -C "$repo" checkout -q -b other "$old" && side=$(commit side); }; then fail "cannot commit the side branch"; fi
unknown=0123456789abcdef0123456789abcdef01234567

fence=$(printf '\140\140\140')
sed -n '/^## Production by command$/,/^## /p' "$root/skills/ship-features/deploy.md" | sed -n "/^${fence}bash\$/,/^${fence}\$/p" | grep -v "$fence" > "$tmp/block.raw"
[ "$(grep -c . "$tmp/block.raw")" -eq 3 ] || fail "deploy.md has no read block of three lines: $(cat "$tmp/block.raw")"
sed -e "s|<main checkout>|$repo|g" -e "s|<run directory>|$run|g" -e "s|<skill>|$root/skills/ship-features|g" \
  -e "s|<deploy.version_command>|sh \"$tmp/version.sh\"|g" -e "s|<tip>|$tip|g" "$tmp/block.raw" > "$tmp/block.sh"

read_with() {
  printf '%s\n' "$1" > "$tmp/version.sh"
  rm -f "$tmp/code"
  (cd "$tmp" && sh "$tmp/block.sh" > "$tmp/out" 2> "$tmp/err"; echo $? > "$tmp/code") &
  i=0
  while [ ! -s "$tmp/code" ] && [ "$i" -lt 15 ]; do sleep 1; i=$((i + 1)); done
  [ -s "$tmp/code" ] || fail "$2 does not end in 15 seconds"
  wait
  return "$(cat "$tmp/code")"
}

expect() {
  read_with "$1" "$4"
  got=$?
  [ "$got" -eq "$2" ] || fail "$4 (exit $got, $2 expected): $(cat "$tmp/out" "$tmp/err")"
  [ "$(jq -r .result "$tmp/out")" = "$3" ] || fail "$4 (result is not $3): $(cat "$tmp/out")"
}

expect "echo $tip" 0 current "the tip"
[ "$(jq -r .sha "$tmp/out")" = "$tip" ] || fail "current does not name the SHA: $(cat "$tmp/out")"
[ "$(pwd -P)" != "$repo" ] || fail "the test runs in the repository"
expect "[ \"\$(pwd -P)\" = \"\$(git rev-parse --show-toplevel)\" ] && git rev-parse main" 0 current "a command that reads the main checkout"
expect "echo $old" 1 behind "an ancestor of the tip"
[ "$(jq -r '.sha + " " + .tip' "$tmp/out")" = "$old $tip" ] || fail "behind does not name the production commit and the tip: $(cat "$tmp/out")"
expect "echo $side" 2 off_base "a commit of another branch"
expect "echo $unknown" 2 off_base "a SHA that the clone does not have"
expect "echo warning >&2; echo $tip" 0 current "a warning on stderr"
[ "$(jq -r .errors "$tmp/out")" = warning ] || fail "the read does not carry the stderr: $(cat "$tmp/out")"
expect "echo $tip; exit 1" 3 unreadable "an exit of 1"
[ "$(jq -r .exit "$tmp/out")" = 1 ] || fail "unreadable does not carry the exit: $(cat "$tmp/out")"
expect ":" 3 unreadable "an empty output"
expect "echo $tip; echo $tip" 3 unreadable "two lines"
expect "echo $tip | cut -c 2-" 3 unreadable "39 characters"
expect "echo $tip | tr a-f A-F" 3 unreadable "uppercase hex"
expect "printf '%s \\n' $tip" 3 unreadable "a trailing space"
expect "echo 'bin/kamal: not found'" 3 unreadable "an error message"
[ "$(jq -r .output "$tmp/out")" = "bin/kamal: not found" ] || fail "unreadable does not carry the stdout: $(cat "$tmp/out")"
[ -f "$run/production.out" ] || fail "the read does not write production.out in the run directory"
export SHIP_FEATURES_READ_LIMIT=2 SHIP_FEATURES_STOP_GRACE=1
expect "echo $tip; sleep 300 & echo \$! > \"$tmp/sleeper\"; wait" 3 unreadable "a read that passes its time limit"
[ "$(jq -r .time_limit "$tmp/out")" = true ] || fail "the read at its time limit has no time_limit: $(cat "$tmp/out")"
i=0
while kill -0 "$(cat "$tmp/sleeper")" 2> /dev/null && [ "$i" -lt 5 ]; do sleep 1; i=$((i + 1)); done
kill -0 "$(cat "$tmp/sleeper")" 2> /dev/null && fail "the child of the version command runs after the time limit"
exit 0
