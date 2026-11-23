#!/usr/bin/env bash
#
# Read and write themes.json. The single place that knows the manifest's shape,
# shared by scripts/pin-release.sh and .github/workflows/build-image.yaml.
#
#   bash scripts/manifest.sh validate            fail on a malformed manifest
#   bash scripts/manifest.sh keycloak-version    base image reference
#   bash scripts/manifest.sh pins                TAB-separated repo, artifact, version
#   bash scripts/manifest.sh has-repo <repo>     exit 0 when the repo is listed
#   bash scripts/manifest.sh artifact <repo>     artifact_id of a listed repo
#   bash scripts/manifest.sh version <repo>      pinned release tag of a listed repo
#   bash scripts/manifest.sh set <repo> <tag>    rewrite the pin in place
#
# MANIFEST overrides the path (default: themes.json at the repo root).
# Deliberately no dependency beyond bash and jq, so it runs unchanged on a
# runner and on a workstation.
set -euo pipefail

manifest=${MANIFEST:-themes.json}

die() {
    printf '::error::%s\n' "$*" >&2
    exit 1
}

require_manifest() {
    [ -f "$manifest" ] || die "$manifest not found (run from the repo root, or set MANIFEST)"
}

cmd=${1:-}
[ -n "$cmd" ] || die "usage: manifest.sh <validate|keycloak-version|pins|has-repo|artifact|version|set> [args]"
shift

case $cmd in
    validate)
        require_manifest
        jq -e . "$manifest" > /dev/null 2>&1 || die "$manifest is not valid JSON"

        missing=$(jq -r '.themes[]
            | select((has("repo") and has("artifact_id") and has("version")) | not)
            | .repo // "<entry without repo>"' "$manifest")
        [ -z "$missing" ] || die "entries missing repo, artifact_id or version:
$missing"

        # Two entries with one artifact_id means one JAR silently overwrites the
        # other in /opt/keycloak/providers.
        duplicates=$(jq -r '[.themes[].artifact_id] | group_by(.) | map(select(length > 1) | .[0]) | .[]' "$manifest")
        [ -z "$duplicates" ] || die "duplicate artifact_id:
$duplicates"

        # Anything but an exact tag makes the image depend on when it was built.
        floating=$(jq -r '.themes[]
            | select(.version | test("^(latest|main|master|HEAD|auto)$"))
            | "\(.repo) -> \(.version)"' "$manifest")
        [ -z "$floating" ] || die "version must be an exact release tag, not a floating ref:
$floating"

        printf 'manifest OK — %s entries\n' "$(jq '.themes | length' "$manifest")"
        ;;

    keycloak-version)
        require_manifest
        jq -er '.keycloak_version' "$manifest"
        ;;

    pins)
        require_manifest
        jq -r '.themes[] | [.repo, .artifact_id, .version] | @tsv' "$manifest"
        ;;

    has-repo)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh has-repo <owner/repo>"
        jq -e --arg r "$repo" 'any(.themes[]; .repo == $r)' "$manifest" > /dev/null
        ;;

    artifact)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh artifact <owner/repo>"
        jq -er --arg r "$repo" '.themes[] | select(.repo == $r) | .artifact_id' "$manifest"
        ;;

    version)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh version <owner/repo>"
        jq -er --arg r "$repo" '.themes[] | select(.repo == $r) | .version' "$manifest"
        ;;

    set)
        require_manifest
        repo=${1:-}
        tag=${2:-}
        if [ -z "$repo" ] || [ -z "$tag" ]; then
            die "usage: manifest.sh set <owner/repo> <tag>"
        fi
        bash "$(dirname "${BASH_SOURCE[0]}")/manifest.sh" has-repo "$repo" \
            || die "$repo is not listed in $manifest"

        # Write via jq so key order and 2-space indentation survive: the pin
        # commit's diff stays one line.
        tmp=$(mktemp)
        jq --indent 2 --arg r "$repo" --arg v "$tag" \
            '(.themes[] | select(.repo == $r) | .version) = $v' "$manifest" > "$tmp"
        mv "$tmp" "$manifest"
        ;;

    *)
        die "unknown command: $cmd"
        ;;
esac
