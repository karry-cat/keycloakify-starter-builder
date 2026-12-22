#!/usr/bin/env bash
#
# Read and write manifest.json. The single place that knows the manifest's
# shape, shared by scripts/pin-release.sh, the workflows and local runs.
#
#   bash scripts/manifest.sh validate                 fail on a malformed manifest
#   bash scripts/manifest.sh keycloak-version         base image tag (e.g. 26.4.2)
#   bash scripts/manifest.sh keycloak-ref             tag@sha256:... for the Dockerfile
#   bash scripts/manifest.sh pins                     TAB: repo, kind, version
#   bash scripts/manifest.sh has-repo <repo>          exit 0 when the repo is listed
#   bash scripts/manifest.sh kind <repo>              provider|theme|bundle
#   bash scripts/manifest.sh version <repo>           pinned release tag
#   bash scripts/manifest.sh artifacts <repo>         TAB: name, sha256 (sha may be empty)
#   bash scripts/manifest.sh provider-ids             one expected provider id per line
#   bash scripts/manifest.sh set-version <repo> <tag>
#   bash scripts/manifest.sh set-artifacts <repo> <tsv>   replace artifacts; lines: name<TAB>sha256
#
# MANIFEST overrides the path (default: manifest.json at the repo root).
# Deliberately no dependency beyond bash and jq, so it runs unchanged on a
# runner and on a workstation.
set -euo pipefail

manifest=${MANIFEST:-manifest.json}

die() {
    printf '::error::%s\n' "$*" >&2
    exit 1
}

require_manifest() {
    [ -f "$manifest" ] || die "$manifest not found (run from the repo root, or set MANIFEST)"
}

cmd=${1:-}
[ -n "$cmd" ] || die "usage: manifest.sh <validate|keycloak-version|keycloak-ref|pins|has-repo|kind|version|artifacts|provider-ids|set-version|set-artifacts> [args]"
shift

case $cmd in
    validate)
        require_manifest
        jq -e . "$manifest" > /dev/null 2>&1 || die "$manifest is not valid JSON"

        [ "$(jq -r '.schemaVersion // empty' "$manifest")" = "2" ] \
            || die "schemaVersion must be 2"

        keycloak_version=$(jq -r '.keycloak.version // empty' "$manifest")
        keycloak_digest=$(jq -r '.keycloak.digest // empty' "$manifest")
        printf '%s' "$keycloak_version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
            || die "keycloak.version '$keycloak_version' must be an exact tag like 26.4.2"
        printf '%s' "$keycloak_digest" | grep -Eq '^sha256:[0-9a-f]{64}$' \
            || die "keycloak.digest '$keycloak_digest' must be sha256:<64 hex>"

        # Structural errors that jq can report in one pass with the unit's name.
        invalid=$(jq -r '
            .units[]
            | select(
                ((has("repo") and has("kind") and has("version") and has("artifacts")) | not)
                or ((.kind | IN("provider", "theme", "bundle")) | not)
                or ((.artifacts | length) == 0)
              )
            | .repo // "<unit without repo>"' "$manifest")
        [ -z "$invalid" ] || die "units with missing fields, bad kind or no artifacts:
$invalid"

        # A floating ref makes the image depend on when it was built.
        floating=$(jq -r '.units[] | select(.version | test("^v?[0-9]+\\.[0-9]+\\.[0-9]+$") | not)
            | "\(.repo) -> \(.version)"' "$manifest")
        [ -z "$floating" ] || die "version must be an exact release tag like v1.2.3:
$floating"

        # Two artifacts with one filename means one JAR silently overwrites the
        # other in /opt/keycloak/providers.
        duplicates=$(jq -r '[.units[].artifacts[].name] | group_by(.) | map(select(length > 1) | .[0]) | .[]' "$manifest")
        [ -z "$duplicates" ] || die "duplicate artifact name:
$duplicates"

        # A digest, when present, must be a full sha256.
        bad_digest=$(jq -r '.units[].artifacts[]
            | select(has("sha256") and (.sha256 | test("^[0-9a-f]{64}$") | not))
            | "\(.name) -> \(.sha256)"' "$manifest")
        [ -z "$bad_digest" ] || die "sha256 must be 64 lowercase hex characters:
$bad_digest"

        printf 'manifest OK — %s unit(s), %s artifact(s)\n' \
            "$(jq '.units | length' "$manifest")" \
            "$(jq '[.units[].artifacts[]] | length' "$manifest")"
        ;;

    keycloak-version)
        require_manifest
        jq -er '.keycloak.version' "$manifest"
        ;;

    keycloak-ref)
        require_manifest
        jq -er '(.keycloak.version + "@" + .keycloak.digest)' "$manifest"
        ;;

    pins)
        require_manifest
        jq -r '.units[] | [.repo, .kind, .version] | @tsv' "$manifest"
        ;;

    has-repo)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh has-repo <owner/repo>"
        jq -e --arg r "$repo" 'any(.units[]; .repo == $r)' "$manifest" > /dev/null
        ;;

    kind)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh kind <owner/repo>"
        jq -er --arg r "$repo" '.units[] | select(.repo == $r) | .kind' "$manifest"
        ;;

    version)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh version <owner/repo>"
        jq -er --arg r "$repo" '.units[] | select(.repo == $r) | .version' "$manifest"
        ;;

    artifacts)
        require_manifest
        repo=${1:-}
        [ -n "$repo" ] || die "usage: manifest.sh artifacts <owner/repo>"
        jq -r --arg r "$repo" \
            '.units[] | select(.repo == $r) | .artifacts[] | [.name, (.sha256 // "")] | @tsv' "$manifest"
        ;;

    provider-ids)
        require_manifest
        jq -r '.units[] | (.providers // [])[]' "$manifest"
        ;;

    set-version)
        require_manifest
        repo=${1:-}
        tag=${2:-}
        if [ -z "$repo" ] || [ -z "$tag" ]; then
            die "usage: manifest.sh set-version <owner/repo> <tag>"
        fi
        bash "$(dirname "${BASH_SOURCE[0]}")/manifest.sh" has-repo "$repo" \
            || die "$repo is not listed in $manifest"

        tmp=$(mktemp)
        jq --indent 2 --arg r "$repo" --arg v "$tag" \
            '(.units[] | select(.repo == $r) | .version) = $v' "$manifest" > "$tmp"
        mv "$tmp" "$manifest"
        ;;

    set-artifacts)
        require_manifest
        repo=${1:-}
        tsv=${2:-}
        if [ -z "$repo" ] || [ -z "$tsv" ]; then
            die "usage: manifest.sh set-artifacts <owner/repo> <name<TAB>sha256 lines>"
        fi
        bash "$(dirname "${BASH_SOURCE[0]}")/manifest.sh" has-repo "$repo" \
            || die "$repo is not listed in $manifest"

        tmp=$(mktemp)
        # jq reads the TSV from the environment so its newlines survive the shell.
        MANIFEST_TSV=$tsv jq --indent 2 --arg r "$repo" \
            '(.units[] | select(.repo == $r) | .artifacts) =
                (env.MANIFEST_TSV | split("\n")
                 | map(select(length > 0) | split("\t"))
                 | map({name: .[0], sha256: .[1]}))' "$manifest" > "$tmp"
        mv "$tmp" "$manifest"
        ;;

    *)
        die "unknown command: $cmd"
        ;;
esac
