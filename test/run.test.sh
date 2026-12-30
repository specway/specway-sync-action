#!/usr/bin/env bash
# Runs run.sh the way action.yml does, against a stub CLI: bash test/run.test.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "openapi: 3.1.0" > "$tmp/openapi.yaml"
mkdir "$tmp/guides"
failures=0

# action NAME=value...: run.sh with action.yml's defaults, then these.
action() {
  : > "$tmp/output"; : > "$tmp/summary"; : > "$tmp/args"
  env SPEC="" GUIDES="" CHANGELOG="" SPECWAY_TOKEN=test-key API="" MODE=auto \
    COMMENT=false FAIL_ON_BREAKING=false REFUSE_BREAKING=false FAIL_ON_ERROR=true \
    SPECWAY_SYNC_URL="" CLI_VERSION=1 EVENT=push PR_NUMBER="" REPO=o/r \
    SPECWAY_CLI="node test/specway-stub.js" STUB_LOG="$tmp/args" STUB_EXIT=0 \
    GITHUB_OUTPUT="$tmp/output" GITHUB_STEP_SUMMARY="$tmp/summary" \
    "$@" bash run.sh > "$tmp/log" 2>&1
  code=$?
}
# expect <what> <exit code> [<file> <text it contains>]...
expect() {
  local what="$1" want="$2" ok=1
  shift 2
  [ "$code" = "$want" ] || ok=0
  while [ $# -gt 0 ]; do
    grep -qF -- "$2" "$tmp/$1" || ok=0
    shift 2
  done
  if [ "$ok" = 1 ]; then echo "ok   $what"; return; fi
  echo "FAIL $what (exit $code, wanted $want)"
  cat "$tmp/log" "$tmp/output" "$tmp/args"
  failures=$((failures + 1))
}

spec="SPEC=$tmp/openapi.yaml"

action
expect "no inputs is an error" 1 log "Pass spec, guides or changelog"
action "$spec" SPECWAY_TOKEN=
expect "an empty token is an error" 1 log "token is empty"
action SPEC=missing.yaml
expect "a missing spec is an error" 1 log "No file at missing.yaml"
action "$spec" MODE=nope
expect "an unknown mode is an error" 1 log "mode must be auto, check or push"

action "$spec" EVENT=pull_request
expect "a pull request checks" 0 args "check $tmp/openapi.yaml" output "changed=2" output "breaking=1"
action "$spec" EVENT=pull_request STUB_EXIT=2 FAIL_ON_BREAKING=true
expect "fail-on-breaking fails the check" 1 log "1 breaking change(s)"
action "GUIDES=$tmp/guides" EVENT=pull_request
expect "guides on a pull request publish nothing" 0 args "--dry-run" summary "added: intro"

action "$spec" API=pets
expect "a push publishes" 0 args "push $tmp/openapi.yaml --api pets" output "added=3" output "removed=1"
action "$spec" REFUSE_BREAKING=true STUB_EXIT=2
expect "refuse-breaking publishes nothing" 1 args "--refuse-breaking" log "Not published"
action "$spec" STUB_EXIT=1
expect "a failed push fails the job" 1 log "::error::Specway push failed: stub error"
action "$spec" STUB_EXIT=1 FAIL_ON_ERROR=false
expect "fail-on-error false only warns" 0 log "::warning::Specway push failed: stub error"

[ "$failures" = 0 ] || { echo "$failures failed"; exit 1; }
