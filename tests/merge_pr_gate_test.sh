#!/bin/sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
deploy="$root/skills/ship-features/deploy.md"
fail() { echo "  merge_pr_gate_test: $*" >&2; exit 1; }
fixture=$(mktemp -d "${TMPDIR:-/tmp}/ship-merge-pr-gate.XXXXXX") || exit 1
trap 'rm -rf "$fixture"' EXIT

gate=$(sed -n '/^## Merge gate$/,/^## Rebase$/p' "$deploy")
guard=$(printf '%s\n' "$gate" | sed -n '/^   jq -er --arg base/,/^   .* <pull request read>$/p' | sed '1d;$d')
[ -n "$guard" ] || fail "the merge gate has no pull request guard"
approved=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
candidate=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
other=cccccccccccccccccccccccccccccccccccccccc
pr() {
  jq -nc --arg state "$1" --arg base "$2" --arg head "$3" --argjson draft "$4" --argjson auto "$5" '
    {state: $state, baseRefName: $base, headRefOid: $head, isDraft: $draft, autoMergeRequest: $auto}'
}
expect_guard() {
  got=$(printf '%s\n' "$2" | jq -er --arg base main --arg head "${5:-$approved}" \
    --argjson standalone "$3" --argjson rebase "$4" "$guard") || fail "the guard rejected a valid PR read"
  [ "$got" = "$1" ] || fail "expected $1 for PR $2 with rebase $4, got $got"
}
open=$(pr OPEN main "$approved" false null)
expect_guard ready "$open" true null
expect_guard merged "$(pr MERGED main "$approved" false null)" true null
expect_guard closed "$(pr CLOSED main "$approved" false null)" true null
expect_guard base "$(pr OPEN release "$approved" false null)" true null
expect_guard draft "$(pr OPEN main "$approved" true null)" true null
expect_guard auto_merge "$(pr OPEN main "$approved" false '{}')" true null
expect_guard head "$(pr OPEN main "$other" false null)" true null
expect_guard ready "$(pr OPEN main "$approved" true null)" false null

journal=$(jq -nc --arg head "$candidate" '{head: $head, published: false}')
published=$(printf '%s\n' "$journal" | jq -c '.published = true')
rebased=$(pr OPEN main "$candidate" false null)
expect_guard ready "$open" true "$journal"
expect_guard ready "$rebased" true "$journal"
expect_guard ready "$rebased" true "$published"
expect_guard head "$open" true "$published"
expect_guard head "$(pr OPEN main "$other" false null)" true "$journal"
expect_guard head "$(pr OPEN main "$other" false null)" true "$published"
expect_guard head "$(pr OPEN main "$other" false null)" true "$published" "$candidate"

if printf '%s\n' '{"state":"OPEN","baseRefName":"main"}' | jq -er --arg base main --arg head "$approved" \
  --argjson standalone true --argjson rebase null "$guard" >/dev/null 2>&1; then
  fail "an incomplete GitHub read went through the pull request guard"
fi

# Run the gate's actual Checks block against a fake gh.
printf '%s\n' "$gate" | sed -n '/^   check_exit=0$/,/^   printf .*check_output.*>\&2$/p' |
  sed -e 's/<number>/7/g' -e 's#<host>/<repo>#github.com/phuocph/ship-features#g' > "$fixture/checks.sh"
[ -s "$fixture/checks.sh" ] || fail "the merge gate has no GitHub checks block"
mkdir "$fixture/bin" || exit 1
cat > "$fixture/bin/gh" <<'GH'
#!/bin/sh
case "$*" in
  'pr checks 7 --repo github.com/phuocph/ship-features')
    printf '%s\n' "$fixture_check_output"
    exit "$fixture_check_exit" ;;
  "api --hostname github.com repos/phuocph/ship-features/commits/$fixture_status_sha/status")
    printf '%s\n' "$fixture_status_output" ;;
  *) exit 99 ;;
esac
GH
cat > "$fixture/bin/date" <<'DATE'
#!/bin/sh
[ "$*" = '+%s' ] || exit 99
printf '%s\n' "$fixture_now"
DATE
chmod +x "$fixture/bin/gh" "$fixture/bin/date" || exit 1
expect_checks() {
  got=$(PATH="$fixture/bin:$PATH" ci_workflow_configured=$2 fixture_check_exit=$3 fixture_check_output=$4 \
    check_deadline=${5:-0} fixture_now=${6:-100} \
    sh "$fixture/checks.sh" 2> "$fixture/checks.err") || fail "the checks block failed"
  [ "$got" = "$1" ] || fail "expected check result $1, got $got"
  [ "$(cat "$fixture/checks.err")" = "$4" ] || fail "the checks block lost the command output"
}
expect_checks passed true 0 'test passed'
expect_checks pending true 8 'test pending'
expect_checks failed true 1 'test failed'
expect_checks failed true 1 'no checks reported on the feature branch'
expect_checks passed false 1 'no checks reported on the feature branch'
expect_checks registering false 1 'no checks reported on the feature branch' 160
expect_checks registering true 1 'no checks reported on the feature branch' 160
expect_checks registering false 1 'no checks reported on the feature branch' 160 159
expect_checks failed false 1 'no checks reported on the feature branch' 160 160
expect_checks pending false 8 'a newly registered check is pending' 160
expect_checks passed false 0 'a newly registered check passed' 160

# Follow the gate's actual status read and route for the verified check SHA.
# shellcheck disable=SC2016
printf '%s\n' 'check_status=$(' > "$fixture/status.sh"
# shellcheck disable=SC2016
sed -n '/^s=$(gh api .*\/commits\/<sha>\/status/,/^printf .*statuses.*$/p' "$deploy" |
  sed -e 's/<host>/github.com/g' -e 's|<repo>|phuocph/ship-features|g' -e 's/<sha>/$check_sha/g' \
    -e "s|<run directory>|$fixture|g" >> "$fixture/status.sh"
printf '%s\n' ') || exit 1' >> "$fixture/status.sh"
# shellcheck disable=SC2016
route=$(printf '%s\n' "$gate" | sed -n '/^   case "\$check_status" in$/,/^   esac$/p')
[ -n "$route" ] || fail 'the merge gate has no local CI status route'
printf '%s\n' "$route" >> "$fixture/status.sh"
printf '%s\n' '{"config":{"ci":{"status_context":"local-ci"}}}' > "$fixture/run.json"
expect_status() {
  got=$(PATH="$fixture/bin:$PATH" check_sha=$3 fixture_status_sha=$3 standalone_current=$2 \
    fixture_status_output="{\"statuses\":[$4]}" sh "$fixture/status.sh") || fail 'the local CI status read failed'
  [ "$got" = "$1" ] || fail "expected status route $1, got $got"
}
expect_status local_ci true "$approved" '{"context":"other","state":"success"}'
expect_status passed true "$approved" '{"context":"local-ci","state":"success"}'
expect_status failed true "$approved" '{"context":"local-ci","state":"pending"}'
expect_status failed true "$approved" '{"context":"local-ci","state":"failure"}'
expect_status failed true "$approved" '{"context":"local-ci","state":"error"}'
expect_status failed false "$candidate" ''
expect_status failed false "$approved" ''

# A historical merge can be covered by verified production between it and the tip.
main_checkout="$fixture/main checkout"
git init -q "$main_checkout" &&
  git -C "$main_checkout" config user.name 'Test user' &&
  git -C "$main_checkout" config user.email 'test@example.org' &&
  git -C "$main_checkout" commit -qm before --allow-empty || exit 1
before=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
git -C "$main_checkout" commit -qm merged-pr --allow-empty || exit 1
merge_sha=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
git -C "$main_checkout" commit -qm released --allow-empty || exit 1
released=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
git -C "$main_checkout" commit -qm tip --allow-empty || exit 1
tip=$(git -C "$main_checkout" rev-parse HEAD) || exit 1
outcome=$(sed -n '/^case .*production_result.* in$/,/^esac$/p' "$deploy")
[ -n "$outcome" ] || fail "there is no production outcome filter"
expect_production() {
  got=$(production_result=$2 production_sha=$3 allow_containing_sha=$4 allow_current_tip=false \
    main_checkout=$main_checkout tip=$tip merge_sha=$merge_sha sh -c "$outcome") || fail "production check failed"
  [ "$got" = "$1" ] || fail "expected production result $1, got $got"
}
expect_production passed verified "$released" true
expect_production failed verified "$before" true
expect_production unverified unverified "$released" true
expect_production failed verified "$released" false
expect_production passed verified "$merge_sha" false

# A fresh base fetch must see a merge that lands during the production read.
final_check=$(sed -n '/^\*\*Final base check\.\*\*/,/^\*\*Older merge/p' "$deploy" |
  sed -n '/^git .*fetch --no-tags/,/^\[ .*exit 2/p')
[ -n "$final_check" ] || fail "standalone deploy has no final base check"
sed -n '/^2\. \*\*Worktree\.\*\*/,/^3\. \*\*Start\.\*\*/p' "$deploy" |
  grep -Fq 'For a standalone pull request, run **Final base check**' || fail "worktree step skips the final base check"
remote="$fixture/deploy origin.git"
if ! { git clone -q --bare "$main_checkout" "$remote" &&
  git -C "$remote" update-ref refs/heads/deploy-base "$merge_sha" &&
  git -C "$main_checkout" remote add origin "$remote"; }; then
  fail "cannot create the deploy base fixture"
fi
printf '%s\n' "$final_check" |
  sed -e "s|<main checkout>|$main_checkout|g" -e "s|<merge_sha>|$merge_sha|g" \
    -e 's|<base.remote>|origin|g' -e 's|<base.branch>|deploy-base|g' > "$fixture/final-check.sh"
expect_final_check() {
  code=0
  fetched=$(sh "$fixture/final-check.sh" 2> "$fixture/final-check.err") || code=$?
  if [ "$code" -ne "$1" ] || [ "$fetched" != "$2" ]; then
    fail "final base check returned $code and $fetched, expected $1 and $2"
  fi
}
expect_final_check 0 "$merge_sha"
git -C "$remote" update-ref refs/heads/deploy-base "$tip" "$merge_sha" || fail "cannot advance the deploy base"
expect_final_check 2 "$tip"
git -C "$main_checkout" remote set-url origin "$fixture/missing.git" || fail "cannot change the fixture URL"
expect_final_check 1 ''
