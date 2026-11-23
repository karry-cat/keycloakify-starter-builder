# keycloakify-starter-builder

Builds a custom Keycloak Docker image containing all tenant theme and provider JARs from their
respective repos.

## How It Works

```
Theme Repo A ──release──▶ repository_dispatch ──▶ pin-theme.yaml ──┐
Theme Repo B ──release──▶ repository_dispatch ──────────────────────┤
                                                                   ▼
                                              commit: themes.json version bump
                                                                   │
                                                                   ▼
                                              build-image.yaml ──▶ ghcr.io image
```

Two workflows, one responsibility each:

**`pin-theme.yaml`** receives the `theme-released` event and does exactly one thing: verify the
release (exists, published, actually contains `{artifact_id}.jar`), then commit `version: <tag>`
into `themes.json`. That pin is reviewable in `git log` and revertable.

**`build-image.yaml`** never asks a theme repo what its latest release is. It reads `themes.json`
and fetches exactly those tags, builds the image, and pushes it. It is triggered by the pin
workflow, by a push to `main` that touches the manifest, Dockerfile, `.dockerignore`,
`scripts/manifest.sh` or the workflow itself, and by manual dispatch.

Nothing in the image is resolved at build time — `themes.json` is the whole input. Re-running any
commit of this repo rebuilds the same image contents, and the image is tagged
`sha-<manifest commit>` plus `latest`.

Every build writes a summary listing each theme/provider with its exact version and JAR SHA-256.

See `docs/ARCHITECTURE.md` for why the split looks like this (including why the pin workflow calls
the build instead of relying on the commit to trigger it).

## Adding a New Theme

1. Add an entry to `themes.json`, with the release tag you want baked in:
   ```json
   {
     "repo": "your-org/keycloakify-theme-new-tenant",
     "artifact_id": "keycloak-theme-new-tenant",
     "version": "v1.0.0"
   }
   ```
2. In the theme repo, ensure:
   - `vite.config.ts` sets `keycloakVersionTargets` with JAR name matching `{artifact_id}.jar`.
   - The CI workflow includes the `notify_builder` job (see `docs/THEME_REPO_SETUP.md`).
   - The repo has `BUILDER_DISPATCH_TOKEN` secret and `BUILDER_REPO` variable configured.

From then on the `version` field maintains itself: each release dispatch moves it forward. Edit it
by hand only to roll back or to adopt a repo that has never dispatched.

## Version Pinning

`version` must be an exact release tag (e.g. `v1.1.1`) — never `latest`, a branch, or a floating
ref. `scripts/manifest.sh validate` rejects those, along with duplicate `artifact_id`s (which would
silently overwrite one JAR with another), before anything is downloaded.

On a theme release the pin workflow checks the payload's repo and `artifact_id` against the
manifest (an unknown repo fails loudly, so a typo'd `BUILDER_REPO` surfaces immediately), checks
the release is publishable, skips prereleases (the theme CI marks `SNAPSHOT` versions as
prereleases), and commits the pin.

A repeated dispatch for a version that is already pinned is a no-op: nothing is committed and
nothing is built.

The bot needs push access to the default branch. If `main` is protected, allow
`github-actions[bot]` to bypass it, or the pin step fails after three push attempts.

## Rolling Back a Theme

Revert the pin commit (or set `version` back by hand) and push. The build runs from the manifest —
no dispatch, no "latest".

## Required Secrets & Variables

### This repo (builder)
| Name | Purpose |
|------|---------|
| `THEME_READ_TOKEN` | PAT with `repo` scope to read releases from private theme repos. Not needed if theme repos are public. |

### Each theme repo
| Name | Type | Purpose |
|------|------|---------|
| `BUILDER_DISPATCH_TOKEN` | Secret | PAT with `repo` scope to dispatch events to this builder repo |
| `BUILDER_REPO` | Variable | `owner/repo` path of this builder (e.g., `your-org/keycloakify-starter-builder`) |

## Manual Trigger

Rebuild at any time via `workflow_dispatch` (Actions tab → "build image" → Run workflow).
Use `dry_run: true` to build without pushing.

## Updating Keycloak Version

Edit `keycloak_version` in `themes.json` and push — the build triggers on its own. Keep it
digest-pinned (`26.4.2@sha256:…`) so a moved upstream tag cannot change the base layer silently.

## Scripts

| File | Purpose |
|------|---------|
| `scripts/manifest.sh` | validate/read/write `themes.json`; run `bash scripts/manifest.sh` for usage |
| `scripts/pin-release.sh` | the pin job's logic, runnable locally with a `GH_TOKEN` |
| `scripts/summary.sh` | renders the version/checksum table |

All of them run locally, which is the point: `bash scripts/manifest.sh validate` is the same check
CI runs.
