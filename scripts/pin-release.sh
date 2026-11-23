#!/usr/bin/env bash
#
# Pin one theme release into themes.json and push the commit.
# Called only by .github/workflows/pin-theme.yaml.
#
# Required env:
#   RELEASE_REPO      owner/repo that published the release
#   RELEASE_VERSION   release tag, e.g. v1.2.0
#   RELEASE_ARTIFACT  artifact_id from the dispatch payload (optional; falls
#                     back to the manifest, so older theme CIs keep working)
#   GH_TOKEN          token that can read the theme repo's releases
#
# Writes to $GITHUB_OUTPUT:
#   changed=true|false   false means "nothing to build" (already pinned, or a
#                        prerelease was skipped) — the caller skips the build
#   revision=<sha>       the commit the build must run against
#
# Everything that can go wrong here fails before the commit, so the manifest
# never records a version the build could not fetch.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
manifest_cmd=(bash "$here/manifest.sh")
out=${GITHUB_OUTPUT:-/dev/stdout}

emit() { printf '%s=%s\n' "$1" "$2" >> "$out"; }
die() { printf '::error::%s\n' "$*" >&2; exit 1; }
notice() { printf '::notice::%s\n' "$*"; }
warn() { printf '::warning::%s\n' "$*"; }

repo=${RELEASE_REPO:?RELEASE_REPO is required}
version=${RELEASE_VERSION:?RELEASE_VERSION is required}

"${manifest_cmd[@]}" has-repo "$repo" \
    || die "$repo is not listed in themes.json — add the entry (repo, artifact_id, version) and re-dispatch"

manifest_artifact=$("${manifest_cmd[@]}" artifact "$repo")
artifact=${RELEASE_ARTIFACT:-$manifest_artifact}
[ "$artifact" = "$manifest_artifact" ] \
    || die "dispatch artifact_id '$artifact' does not match themes.json '$manifest_artifact' for $repo"

# Only pin a release that exists, is published, and actually ships the JAR.
release=$(gh release view "$version" --repo "$repo" --json isDraft,isPrerelease,assets 2>/dev/null) \
    || die "$repo has no release tagged $version (tag missing, or GH_TOKEN cannot see the repo)"

[ "$(jq -r '.isDraft' <<< "$release")" = "false" ] \
    || die "$repo@$version is a draft release — publish it first"

jq -e --arg a "$artifact.jar" 'any(.assets[]; .name == $a)' <<< "$release" > /dev/null \
    || die "$repo@$version has no $artifact.jar asset"

if [ "$(jq -r '.isPrerelease' <<< "$release")" = "true" ]; then
    notice "$version of $repo is a prerelease — skipped, nothing pinned"
    emit changed false
    exit 0
fi

previous=$("${manifest_cmd[@]}" version "$repo")
if [ "$previous" = "$version" ]; then
    notice "$repo is already pinned at $version — nothing to build"
    emit changed false
    exit 0
fi

"${manifest_cmd[@]}" set "$repo" "$version"
git --no-pager diff --color=always -- themes.json

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add themes.json
# Body format follows .github/git-commit-instructions.md.
git commit \
    -m "chore(themes): pin $repo to $version" \
    -m "$(printf '%s\n' \
        "* set version in themes.json to the release tag reported by the theme dispatch" \
        "* keeps themes.json the only input of the image, so sha-<commit> stays truthful" \
        "* replaces $previous, reported by $repo release $version")"

# Push by explicit ref: never let upstream tracking decide where the pin lands.
# Retries cover a concurrent dispatch that moved the branch in the meantime.
branch=${GITHUB_REF_NAME:-$(git rev-parse --abbrev-ref HEAD)}
pushed=false
for attempt in 1 2 3; do
    if git push origin "HEAD:$branch"; then
        pushed=true
        break
    fi
    warn "push attempt $attempt rejected — rebasing on the new tip"
    git pull --rebase --autostash origin "$branch"
done
[ "$pushed" = "true" ] || die "could not push the pin commit after 3 attempts (branch protection blocking the bot?)"

emit changed true
emit revision "$(git rev-parse HEAD)"
