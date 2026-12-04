#!/usr/bin/env bash
# Specway docs action. Two modes:
#   spec/guides/changelog + token: run the specway CLI (check on pull requests,
#                                  push otherwise)
#   sync-url:     v1 behavior, call the API's deploy hook
set -uo pipefail

out() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }
fail() {
  if [ "$FAIL_ON_ERROR" = "false" ]; then echo "::warning::$1"; exit 0; fi
  echo "::error::$1"; exit 1
}

# ---------------------------------------------------------------- v1: hook
GUIDES="${GUIDES:-}"
CHANGELOG="${CHANGELOG:-}"
if [ -z "$SPEC" ] && [ -z "$GUIDES" ] && [ -z "$CHANGELOG" ]; then
  if [ -z "$SPECWAY_SYNC_URL" ]; then
    echo "::error::Pass spec, guides or changelog with token (or sync-url for the v1 deploy hook)."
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
if [ -n "$SPEC" ] && [ ! -f "$SPEC" ]; then
  echo "::error::No file at ${SPEC}."
  exit 1
fi
if [ -n "$GUIDES" ] && [ ! -d "$GUIDES" ]; then
  echo "::error::No folder at ${GUIDES}."
  exit 1
fi
if [ -n "$CHANGELOG" ] && [ ! -e "$CHANGELOG" ]; then
  echo "::error::Nothing at ${CHANGELOG}."
  exit 1
fi
content_args=()
[ -n "$GUIDES" ] && content_args+=(--guides "$GUIDES")
[ -n "$CHANGELOG" ] && content_args+=(--changelog "$CHANGELOG")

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

# Guides and changelog lines for the job summary, from the CLI's JSON.
content_summary() {
  node -e '
    const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    const say = (name, x) => {
      if (!x) return;
      const parts = [["added", x.added], ["updated", x.updated], ["removed", x.removed]]
        .filter(([, v]) => v && v.length).map(([k, v]) => `${k}: ${v.join(", ")}`);
      console.log(`- **${name}**: ${parts.length ? parts.join("; ") : "no changes"}`);
    };
    say("Guides", r.guides);
    say("Changelog", r.changelog);
  ' "$1" 2>/dev/null
}

if [ "$MODE" = "check" ]; then
  if [ -n "$GUIDES$CHANGELOG" ]; then
    # Validate the guides and changelog against what is live; publish nothing.
    cjson="$(mktemp)"
    "${cli[@]}" push ${api_args[@]+"${api_args[@]}"} ${content_args[@]+"${content_args[@]}"} --dry-run --json > "$cjson" \
      || fail "Specway could not read the guides or changelog: $(json="$cjson" error_of)"
    { echo "### Specway guides and changelog (on merge)"; echo ""; content_summary "$cjson"; } >> "$GITHUB_STEP_SUMMARY"
  fi
  [ -z "$SPEC" ] && exit 0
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
  spec_args=()
  [ -n "$SPEC" ] && spec_args=("$SPEC")
  "${cli[@]}" push ${spec_args[@]+"${spec_args[@]}"} ${api_args[@]+"${api_args[@]}"} ${push_args[@]+"${push_args[@]}"} ${content_args[@]+"${content_args[@]}"} --json > "$json"
  code=$?
  if [ "$code" -eq 2 ]; then
    outputs
    echo "::error::Not published: the spec has breaking changes and refuse-breaking is on."
    exit 1
  fi
  [ "$code" -ne 0 ] && fail "Specway push failed: $(error_of)"
  outputs
  url="$(node -e 'const r = JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); process.stdout.write(r.changelog_url ?? r.changelog?.url ?? "")' "$json")"
  {
    echo "### Specway docs published"
    echo ""
    if [ -n "$SPEC" ]; then
      echo "Specway docs published: $(count added) added, $(count changed) changed, $(count removed) removed, $(count breaking) breaking." >&2
      echo "| Added | Changed | Removed | Breaking |"
      echo "| --- | --- | --- | --- |"
      echo "| $(count added) | $(count changed) | $(count removed) | $(count breaking) |"
      echo ""
    fi
    content_summary "$json"
    [ -n "$url" ] && echo "" && echo "[Changelog](${url})"
  } >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

echo "::error::mode must be auto, check or push (got ${MODE})."
exit 1
