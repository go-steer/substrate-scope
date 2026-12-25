#!/usr/bin/env bash
# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Checks whether web/vendor/mast-web/VERSION is behind the latest non-prerelease
# GitHub Release of go-steer/mast-web.
#
# Outputs (stdout, and GITHUB_OUTPUT if set):
#   drift=true|false
#   status=current|ahead|behind|diverged
#   current_describe=<describe from VERSION>
#   current_commit=<40-char SHA from VERSION>
#   latest_tag=<latest release tag>
#   latest_commit=<40-char SHA for latest_tag>
#
# Optional env vars:
#   VERSION_FILE   path to VERSION file (default: web/vendor/mast-web/VERSION)
#   UPSTREAM_REPO  GitHub owner/repo (default: go-steer/mast-web)
#   PR_BODY_FILE   when set and drift=true, write a Markdown PR body here
#   SUMMARY_FILE   Markdown summary destination (default: GITHUB_STEP_SUMMARY if set)
set -euo pipefail

VERSION_FILE=${VERSION_FILE:-web/vendor/mast-web/VERSION}
UPSTREAM_REPO=${UPSTREAM_REPO:-go-steer/mast-web}
PR_BODY_FILE=${PR_BODY_FILE:-}
SUMMARY_FILE=${SUMMARY_FILE:-${GITHUB_STEP_SUMMARY:-}}

if [[ ! -f "$VERSION_FILE" ]]; then
  echo "error: VERSION file not found: $VERSION_FILE" >&2
  exit 1
fi

current_commit=$(sed -n 's/^commit: //p' "$VERSION_FILE" | head -n 1)
current_describe=$(sed -n 's/^describe: //p' "$VERSION_FILE" | head -n 1)

if [[ ! "$current_commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "error: invalid commit in $VERSION_FILE: '$current_commit'" >&2
  exit 1
fi
if [[ -z "$current_describe" ]]; then
  echo "error: missing describe in $VERSION_FILE" >&2
  exit 1
fi

latest_json=$(gh api "repos/${UPSTREAM_REPO}/releases/latest")
latest_tag=$(jq -r '.tag_name // empty' <<<"$latest_json")
latest_url=$(jq -r '.html_url // empty' <<<"$latest_json")

if [[ ! "$latest_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
  echo "error: unexpected latest release tag from ${UPSTREAM_REPO}: '$latest_tag'" >&2
  exit 1
fi
if [[ -z "$latest_url" ]]; then
  latest_url="https://github.com/${UPSTREAM_REPO}/releases/tag/${latest_tag}"
fi

# Resolve refs/tags/<tag> explicitly so a branch with the same name cannot
# shadow the release tag; the commits endpoint peels annotated tags to the
# underlying commit SHA.
latest_commit=$(gh api "repos/${UPSTREAM_REPO}/commits/refs/tags/${latest_tag}" --jq '.sha')
if [[ ! "$latest_commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "error: could not resolve commit SHA for ${UPSTREAM_REPO}@${latest_tag}: '$latest_commit'" >&2
  exit 1
fi

drift=false
status=current
if [[ "$current_commit" != "$latest_commit" ]]; then
  # Compare current_commit...latest_commit:
  #   ahead     => latest_commit has commits not in current_commit (newer release)
  #   behind    => current_commit is ahead of latest_commit (deliberate post-release pin; don't downgrade)
  #   diverged  => different histories; surface drift + warning for human review
  #   identical => same commit
  cmp_status=$(gh api "repos/${UPSTREAM_REPO}/compare/${current_commit}...${latest_commit}" --jq '.status')
  case "$cmp_status" in
    identical)
      drift=false
      status=current
      ;;
    behind)
      drift=false
      status=ahead
      ;;
    ahead)
      drift=true
      status=behind
      ;;
    diverged)
      drift=true
      status=diverged
      ;;
    *)
      echo "error: unexpected GitHub compare status: '$cmp_status'" >&2
      exit 1
      ;;
  esac
fi

emit() {
  printf '%s=%s\n' "$1" "$2"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  fi
}

emit drift "$drift"
emit status "$status"
emit current_describe "$current_describe"
emit current_commit "$current_commit"
emit latest_tag "$latest_tag"
emit latest_commit "$latest_commit"

if [[ -n "$SUMMARY_FILE" ]]; then
  {
    echo "### mast-web vendor pin check"
    echo ""
    echo "| Field | Value |"
    echo "|---|---|"
    echo "| Upstream | \`${UPSTREAM_REPO}\` |"
    echo "| Vendored | \`${current_describe}\` (\`${current_commit:0:12}\`) |"
    echo "| Latest release | [\`${latest_tag}\`](${latest_url}) (\`${latest_commit:0:12}\`) |"
    echo "| Status | \`${status}\` (drift: \`${drift}\`) |"
    echo ""
  } >>"$SUMMARY_FILE"
fi

if [[ "$drift" == "true" && -n "$PR_BODY_FILE" ]]; then
  # Strip git-describe suffix (e.g. v0.5.0-6-ga000c8f -> v0.5.0) to find the
  # baseline tag when collecting intervening release notes.
  base_tag=$(sed -E 's/-[0-9]+-g[0-9a-f]+$//' <<<"$current_describe")
  releases_json=$(gh api "repos/${UPSTREAM_REPO}/releases?per_page=30")
  # Start collecting at $latest_tag (skipping any out-of-order backports above
  # it), check $base_tag BEFORE skipping prereleases so prerelease pins stop at
  # the right boundary, fall back cleanly on empty/whitespace bodies, and cap
  # total length under GitHub's 65,536-char PR body limit so </details> stays
  # balanced.
  release_notes=$(jq -r \
    --arg latest "$latest_tag" \
    --arg base "$base_tag" \
    --arg repo "$UPSTREAM_REPO" '
    reduce .[] as $r ({started: false, stop: false, items: []};
      if .stop then .
      elif (.started | not) then
        if $r.tag_name == $latest then
          .started = true
          | if $r.tag_name == $base then .stop = true
            elif ($r.draft == false and $r.prerelease == false) then .items += [$r]
            else .
            end
        else .
        end
      elif $r.tag_name == $base then .stop = true
      elif ($r.draft == false and $r.prerelease == false and (.items | length) < 10) then
        .items += [$r]
      else .
      end)
    | .items
    | map(
        "### [" + .tag_name + "](" + .html_url + ")\n\n" +
        ((.body // "") | gsub("\r\n"; "\n") | if test("^\\s*$") then "_No release notes._" else . end)
      )
    | join("\n\n---\n\n")
    | if length > 48000 then
        .[0:48000] + "\n\n---\n\n_Release notes truncated; see full list at https://github.com/" + $repo + "/releases._"
      else .
      end
  ' <<<"$releases_json")

  diverged_warning=""
  if [[ "$status" == "diverged" ]]; then
    diverged_warning=$(cat <<EOF

> [!WARNING]
> **Diverged history:** The currently vendored commit (\`${current_commit:0:12}\`) contains commits not reachable from \`${latest_tag}\` that would be dropped by this refresh. Review the reverse diff before merging: https://github.com/${UPSTREAM_REPO}/compare/${latest_tag}...${current_commit}
EOF
)
  fi

  {
    cat <<EOF
## Summary

Automated refresh of vendored \`mast-web\` under \`web/vendor/mast-web/\` via \`hack/vendor-mast-web.sh ${latest_tag}\` (from \`.github/workflows/mast-web-pin-check.yml\`).
${diverged_warning}

| Field | Value |
|---|---|
| Status | \`${status}\` |
| Previous | \`${current_describe}\` (\`${current_commit:0:12}\`) |
| New | [\`${latest_tag}\`](${latest_url}) (\`${latest_commit:0:12}\`) |
| Diff | https://github.com/${UPSTREAM_REPO}/compare/${current_commit}...${latest_tag} |

After merging, bump \`substrate-scope\` in \`go-steer/shipmind\` \`versions.yaml\` once the new image is published.

<details>
<summary>Upstream release notes (${UPSTREAM_REPO})</summary>

${release_notes:-_See upstream releases at https://github.com/${UPSTREAM_REPO}/releases._}

</details>
EOF
  } >"$PR_BODY_FILE"
fi
