#!/usr/bin/env bash
# Specway docs action. Two modes:
#   spec + token: run the specway CLI (check on pull requests, push otherwise)
#   sync-url:     v1 behavior, call the API's deploy hook
set -uo pipefail

out() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }
fail() {
  if [ "$FAIL_ON_ERROR" = "false" ]; then echo "::warning::$1"; exit 0; fi
  echo "::error::$1"; exit 1
}

# ---------------------------------------------------------------- v1: hook
if [ -z "$SPEC" ]; then
  if [ -z "$SPECWAY_SYNC_URL" ]; then
    echo "::error::Pass spec and token (or sync-url for the v1 deploy hook)."
    exit 1
  fi
  echo "::add-mask::${SPECWAY_SYNC_URL}"
  body="$(mktemp)"
  call() {
    curl -sS -X POST -o "$body" -D "$body.headers" -w '%{http_code}' \
      --retry 2 --retry-connrefused --max-time 120 "$SPECWAY_SYNC_URL"
  }
  status="$(call)"
  if [ "$status" = "429" ]; then
    wait="$(grep -i '^retry-after:' "$body.headers" | tr -dc '0-9')"
    wait="${wait:-30}"
    echo "Called too soon after the last sync. Waiting ${wait}s and trying once more."
    sleep "$wait"
    status="$(call)"
  fi
  field() { sed -n "s/.*\"$1\":\([0-9]*\).*/\1/p" "$body" | head -n1; }
  if [ "$status" = "200" ]; then
    added="$(field added)"; changed="$(field changed)"; removed="$(field removed)"; breaking="$(field breaking)"
    out added "${added:-0}"; out changed "${changed:-0}"; out removed "${removed:-0}"; out breaking "${breaking:-0}"
    echo "Specway docs synced: ${added:-0} added, ${changed:-0} changed, ${removed:-0} removed, ${breaking:-0} breaking."
    {
      echo "### Specway docs synced"
      echo ""
      echo "| Added | Changed | Removed | Breaking |"
      echo "| --- | --- | --- | --- |"
      echo "| ${added:-0} | ${changed:-0} | ${removed:-0} | ${breaking:-0} |"
    } >> "$GITHUB_STEP_SUMMARY"
    exit 0
  fi
  error="$(sed -n 's/.*"error":"\([^"]*\)".*/\1/p' "$body" | head -n1)"
  fail "Specway sync failed (HTTP ${status}): ${error:-no details}"
fi

# ---------------------------------------------------------------- v2: CLI
if [ -z "$SPECWAY_TOKEN" ]; then
  echo "::error::token is empty. Create a key in Specway (Settings, then Team, then CLI keys) and pass it from a secret."
  exit 1
fi
echo "::add-mask::${SPECWAY_TOKEN}"
if [ ! -f "$SPEC" ]; then
  echo "::error::No file at ${SPEC}."
  exit 1
fi

if [ "$MODE" = "auto" ]; then
  case "$EVENT" in
    pull_request|pull_request_target) MODE=check ;;
    *) MODE=push ;;
  esac
fi

if [ -n "${SPECWAY_CLI:-}" ]; then
  read -r -a cli <<< "$SPECWAY_CLI"   # testing: e.g. "node /path/to/dist/index.js"
else
  cli=(npx --yes "specway@${CLI_VERSION}")
fi
api_args=()
[ -n "$API" ] && api_args=(--api "$API")
json="$(mktemp)"
# Read counts from the CLI's JSON; check gives arrays, push gives numbers.
count() {
  node -e '
    const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    const v = r[process.argv[2]];
    process.stdout.write(String(Array.isArray(v) ? v.length : (v ?? 0)));
  ' "$json" "$1" 2>/dev/null || echo 0
}
error_of() {
  node -e 'try { const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); process.stdout.write(String(r.error ?? "")) } catch {}' "$json"
}
outputs() {
  for k in added changed removed breaking; do out "$k" "$(count "$k")"; done
}

if [ "$MODE" = "check" ]; then
  md="$(mktemp)"
  "${cli[@]}" check "$SPEC" ${api_args[@]+"${api_args[@]}"} --json --markdown "$md" > "$json"
  code=$?
  if [ "$code" -ne 0 ] && [ "$code" -ne 2 ]; then
    fail "Specway check failed: $(error_of)"
  fi
  outputs
  breaking="$(count breaking)"
  echo "Specway check: $(count added) added, $(count changed) changed, $(count removed) removed, ${breaking} breaking."

  if [ "$COMMENT" = "true" ] && [ -n "$PR_NUMBER" ] && [ -s "$md" ]; then
    # One comment per pull request, updated on each push.
    existing="$(gh api "repos/${REPO}/issues/${PR_NUMBER}/comments" --paginate \
      --jq '[.[] | select(.body | startswith("<!-- specway-check -->"))][0].id // empty' 2>/dev/null | head -n1)"
    if [ -n "$existing" ]; then
      gh api -X PATCH "repos/${REPO}/issues/comments/${existing}" -F body=@"$md" >/dev/null \
        || echo "::warning::Could not update the pull request comment. Does the job have pull-requests: write?"
    else
      gh api -X POST "repos/${REPO}/issues/${PR_NUMBER}/comments" -F body=@"$md" >/dev/null \
        || echo "::warning::Could not comment on the pull request. Does the job have pull-requests: write?"
    fi
  fi

  if [ "$FAIL_ON_BREAKING" = "true" ] && [ "$breaking" != "0" ]; then
    echo "::error::${breaking} breaking change(s). See the job summary."
    exit 1
  fi
  exit 0
fi

if [ "$MODE" = "push" ]; then
  push_args=()
  [ "$REFUSE_BREAKING" = "true" ] && push_args=(--refuse-breaking)
  "${cli[@]}" push "$SPEC" ${api_args[@]+"${api_args[@]}"} ${push_args[@]+"${push_args[@]}"} --json > "$json"
  code=$?
  if [ "$code" -eq 2 ]; then
    outputs
    echo "::error::Not published: the spec has breaking changes and refuse-breaking is on."
    exit 1
  fi
  [ "$code" -ne 0 ] && fail "Specway push failed: $(error_of)"
  outputs
  url="$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).changelog_url ?? "")' "$json")"
  echo "Specway docs published: $(count added) added, $(count changed) changed, $(count removed) removed, $(count breaking) breaking."
  {
    echo "### Specway docs published"
    echo ""
    echo "| Added | Changed | Removed | Breaking |"
    echo "| --- | --- | --- | --- |"
    echo "| $(count added) | $(count changed) | $(count removed) | $(count breaking) |"
    [ -n "$url" ] && echo "" && echo "[Changelog](${url})"
  } >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

echo "::error::mode must be auto, check or push (got ${MODE})."
exit 1
