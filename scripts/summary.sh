#!/usr/bin/env bash
#
# Render the build's step summary: one row per theme/provider with the exact
# version and JAR checksum that went into the image.
#
# Env:
#   PINNED_JARS        TAB-separated repo, artifact, version, sha256
#   KEYCLOAK_VERSION   base image reference
#   IMAGE_TAGS         newline-separated tags pushed by this run
#   MANIFEST_COMMIT    commit the image was built from
#   PUSHED             true|false (false on a dry run)
#
# Writes to $GITHUB_STEP_SUMMARY.
set -euo pipefail

pinned_jars=${PINNED_JARS:?PINNED_JARS is required}
: "${KEYCLOAK_VERSION:=unknown}"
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
    printf '| Keycloak base | `%s` |\n' "$KEYCLOAK_VERSION"
    printf '| Manifest commit | `%s` — %s |\n' "$MANIFEST_COMMIT" "$commit_subject"
    printf '| Image tags | `%s` |\n' "$(printf '%s' "$IMAGE_TAGS" | tr '\n' ' ' | sed 's/ *$//')"
    printf '| Pushed | %s |\n\n' "$PUSHED"

    printf '### Baked themes & providers\n\n'
    printf '| Repository | Artifact | Version | SHA-256 |\n'
    printf '| --- | --- | --- | --- |\n'
    while IFS=$'\t' read -r repo artifact version digest; do
        printf '| [`%s`](https://github.com/%s) | `%s.jar` | **`%s`** | `%s` |\n' \
            "$repo" "$repo" "$artifact" "$version" "${digest:0:12}"
    done < "$pinned_jars"

    printf '\n<details><summary>Full checksums</summary>\n\n```\n'
    while IFS=$'\t' read -r _repo artifact _version digest; do
        printf '%s  %s.jar\n' "$digest" "$artifact"
    done < "$pinned_jars"
    printf '```\n\n</details>\n'
} >> "$summary"
