#!/usr/bin/env bash
#
# Pin one unit release into manifest.json and push the commit.
# Called only by .github/workflows/pin-unit.yaml.
#
# Required env:
#   RELEASE_REPO      owner/repo that published the release
#   RELEASE_VERSION   release tag, e.g. v1.2.0
#   GH_TOKEN          token that can read the unit repo's releases
#
# Writes to $GITHUB_OUTPUT:
#   changed=true|false   false means "nothing to build" (already pinned, or a
#                        prerelease was skipped) — the caller skips the build
#   revision=<sha>       the commit the build must run against
#
# Everything that can go wrong here fails before the commit, so the manifest
# never records a version the build could not fetch. The artifacts are
# downloaded and hashed here, so the pin records the exact bytes, not just a tag.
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
    || die "$repo is not listed in manifest.json — add the unit (repo, kind, version, artifacts) and re-dispatch"

# Only pin a release that exists, is published, and actually ships every
# artifact the unit declares.
release=$(gh release view "$version" --repo "$repo" --json isDraft,isPrerelease,assets 2>/dev/null) \
    || die "$repo has no release tagged $version (tag missing, or GH_TOKEN cannot see the repo)"

[ "$(jq -r '.isDraft' <<< "$release")" = "false" ] \
    || die "$repo@$version is a draft release — publish it first"

if [ "$(jq -r '.isPrerelease' <<< "$release")" = "true" ]; then
    notice "$version of $repo is a prerelease — skipped, nothing pinned"
    emit changed false
    exit 0
fi

# Download what the unit declares and hash it. The declared filenames are
# stable across releases; a renamed asset is a manifest change, not a silent
# re-pin.
tmp=$(mktemp -d)
artifacts_tsv=""
while IFS=$'\t' read -r name _declared_sha; do
    [ -n "$name" ] || continue
    gh release download "$version" --repo "$repo" --pattern "$name" --dir "$tmp" > /dev/null \
        || die "$repo@$version has no $name asset"

    file="$tmp/$name"
    [ -s "$file" ] || die "$repo@$version has no non-empty $name asset"
    unzip -l "$file" META-INF/MANIFEST.MF > /dev/null 2>&1 \
        || die "$repo@$version asset $name is not a valid JAR"

    digest=$(sha256sum "$file" | cut -d' ' -f1)
    artifacts_tsv+="$name"$'\t'"$digest"$'\n'
done < <("${manifest_cmd[@]}" artifacts "$repo")

previous=$("${manifest_cmd[@]}" version "$repo")
previous_artifacts=$("${manifest_cmd[@]}" artifacts "$repo")
if [ "$previous" = "$version" ] && [ "$previous_artifacts" = "${artifacts_tsv%$'\n'}" ]; then
    notice "$repo is already pinned at $version with the same artifacts — nothing to build"
    emit changed false
    exit 0
fi

"${manifest_cmd[@]}" set-version "$repo" "$version"
"${manifest_cmd[@]}" set-artifacts "$repo" "$artifacts_tsv"
git --no-pager diff --color=always -- manifest.json

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add manifest.json
# Body format follows .github/git-commit-instructions.md.
git commit \
    -m "chore(manifest): pin $repo to $version" \
    -m "$(printf '%s\n' \
        "* set the unit version and artifact sha256 values in manifest.json to the release reported by the unit dispatch" \
        "* keeps manifest.json the only input of the image, so sha-<commit> stays truthful and every jar is verified by digest" \
        "* replaces $previous, reported by $repo release $version")"

# Push by explicit ref: never let upstream tracking decide where the pin lands.
# Retries cover a concurrent pin that moved the branch in the meantime. Two pins
# touching different units rebase cleanly; two pins for the same unit resolve to
# whichever commit lands last.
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
