#!/usr/bin/env bash
#
# Render the build's step summary: one row per artifact with the exact version
# and JAR checksum that went into the image.
#
# Env:
#   PINNED_ARTIFACTS   TAB-separated: repo, kind, version, name, sha256 (one line per artifact)
#   KEYCLOAK_REF       base image tag@digest
#   IMAGE_TAGS         newline-separated tags pushed by this run
#   MANIFEST_COMMIT    commit the image was built from
#   PUSHED             true|false (false on a dry run)
#
# Writes to $GITHUB_STEP_SUMMARY.
set -euo pipefail

pinned_artifacts=${PINNED_ARTIFACTS:?PINNED_ARTIFACTS is required}
: "${KEYCLOAK_REF:=unknown}"
: "${IMAGE_TAGS:=}"
: "${MANIFEST_COMMIT:=}"
: "${PUSHED:=false}"
summary=${GITHUB_STEP_SUMMARY:-/dev/stdout}

commit_subject=$(git log -1 --format=%s "$MANIFEST_COMMIT" 2>/dev/null || echo "unknown")

# The backticks below are literal Markdown, not command substitution, so the
# format strings must stay in single quotes while printf expands the %s.
# shellcheck disable=SC2016
{
    printf '## Keycloak image build\n\n'
    printf '| | |\n| --- | --- |\n'
    printf '| Keycloak base | `%s` |\n' "$KEYCLOAK_REF"
    printf '| Manifest commit | `%s` — %s |\n' "$MANIFEST_COMMIT" "$commit_subject"
    printf '| Image tags | `%s` |\n' "$(printf '%s' "$IMAGE_TAGS" | tr '\n' ' ' | sed 's/ *$//')"
    printf '| Pushed | %s |\n\n' "$PUSHED"

    printf '### Baked artifacts\n\n'
    printf '| Repository | Kind | Artifact | Version | SHA-256 |\n'
    printf '| --- | --- | --- | --- | --- |\n'
    while IFS=$'\t' read -r repo kind version name digest; do
        printf '| [`%s`](https://github.com/%s) | %s | `%s` | **`%s`** | `%s` |\n' \
            "$repo" "$repo" "$kind" "$name" "$version" "${digest:0:12}"
    done < "$pinned_artifacts"

    printf '\n<details><summary>Full checksums</summary>\n\n```\n'
    while IFS=$'\t' read -r _repo _kind _version name digest; do
        printf '%s  %s\n' "$digest" "$name"
    done < "$pinned_artifacts"
    printf '```\n\n</details>\n'
} >> "$summary"
