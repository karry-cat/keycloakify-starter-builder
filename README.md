# keycloakify-starter-builder

Builds a custom Keycloak Docker image from the exact release artifacts pinned in `manifest.json`.

## How it works

```
Unit repo A ──release──▶ repository_dispatch ──▶ pin-unit.yaml ──┐
Unit repo B ──release──▶ repository_dispatch ────────────────────┤
                                                                 ▼
                                        commit: manifest.json version + sha256
                                                                 │
                                                                 ▼
                                        build-image.yaml ──▶ verified JARs
                                                                 │
                                          build ─▶ smoke test ─▶ push ghcr.io
```

A **unit** is one repository released as a set of artifacts that must move together:
a provider (`provider`), a keycloakify theme (`theme`), or both (`bundle`). The theme
templates and the authenticator that renders them are one contract, so they are one unit.

Three workflows, one responsibility each:

- **`pin-unit.yaml`** receives the `unit-released` event and does exactly one thing: verify the
  release (exists, published, not a prerelease, contains every declared artifact), download the
  artifacts, compute their sha256, then commit the version and digests into `manifest.json`.
  The pin is reviewable in `git log` and revertable.
- **`build-image.yaml`** never asks a unit repo what its latest release is. It reads
  `manifest.json`, downloads exactly those tags, verifies every recorded sha256, builds the
  image, boots it in a smoke test, and pushes it. It is triggered by the pin workflow, by a
  push to `main` touching the manifest, Dockerfile, or scripts, and by manual dispatch.
- **`release-unit.yaml`** is a reusable workflow the unit repos call after they build and
  test. It creates the GitHub release and dispatches `unit-released` to this repo — the only
  copy of that contract.

The image is tagged `sha-<full manifest commit>` only. There is no mutable `latest` and no
concurrency group: two builds can never overwrite each other, so no event has to be dropped
or reordered. A rollback is a manifest edit or a revert.

Every build writes a summary listing each artifact with its exact version and JAR SHA-256.

See `docs/ARCHITECTURE.md` for why the split looks like this, and
`docs/THEME_REPO_SETUP.md` for how a unit repo connects to it.

## Adding a unit

1. Add an entry to `manifest.json` with the release tag you want baked in:
   ```json
   {
     "repo": "your-org/keycloak-customize-login",
     "kind": "bundle",
     "version": "v1.0.0",
     "artifacts": [
       { "name": "spi-login-common.jar" },
       { "name": "spi-login-sms.jar" },
       { "name": "iot-campus-login-theme.jar" }
     ],
     "providers": ["sms-login", "sms-password-login"]
   }
   ```
   The next pin fills in the sha256 values; until then the build warns for the missing
   digests. `sha256` is verified on every build once present.
2. In the unit repo, follow `docs/THEME_REPO_SETUP.md` (tag-driven release, reusable publish
   workflow, builder token).

From then on the `version` and digests maintain themselves: each release dispatch updates the
entry. Edit them by hand only to roll back or to adopt a repo that has never dispatched.

## Manifest rules

`bash scripts/manifest.sh validate` (the same check CI runs) rejects:

- a missing or non-`sha256:` Keycloak digest, and a non-exact Keycloak tag;
- a version that is not an exact `vX.Y.Z` tag (never `latest`, a branch, or `HEAD`);
- an unknown `kind`, or a unit without artifacts;
- duplicate artifact filenames across units (one would silently overwrite the other in
  `providers/`);
- malformed sha256 values.

`manifest.schema.json` describes the same shape for editors.

## Rolling back a unit

Revert the pin commit (or set `version` back by hand) and push. The build runs from the
manifest — no dispatch, no "latest".

## Required secrets and variables

### This repo (builder)

| Name | Purpose |
|------|---------|
| `THEME_READ_TOKEN` | PAT with `repo` scope to read releases from private unit repos. Not needed if unit repos are public. |

### Each unit repo

| Name | Type | Purpose |
|------|------|---------|
| `BUILDER_DISPATCH_TOKEN` | Secret | PAT with `repo` scope that can dispatch events to this builder repo |
| `BUILDER_REPO` | Variable (optional) | `owner/repo` of this builder; defaults to `karry-cat/keycloakify-starter-builder` |

The release job calls `release-unit.yaml` in this repo; a private builder repo must allow the
unit repos to use its workflows.

## Manual trigger

Rebuild at any time via `workflow_dispatch` (Actions → "build image" → Run workflow).
`dry_run: true` builds and smoke-tests without pushing.

## Updating Keycloak version

Edit `keycloak.version` and `keycloak.digest` in `manifest.json` and push — the build triggers
on its own. Both fields are required: a moved upstream tag cannot change the base layer
silently. Unit repos must compile against the same `keycloak.version`.

## Scripts

| File | Purpose |
|------|---------|
| `scripts/manifest.sh` | validate/read/write `manifest.json`; run `bash scripts/manifest.sh` for usage |
| `scripts/pin-release.sh` | the pin job's logic, runnable locally with a `GH_TOKEN` |
| `scripts/smoke.sh` | boots the built image and checks the expected provider ids are registered |
| `scripts/summary.sh` | renders the version/checksum table |

All of them run locally, which is the point: `bash scripts/manifest.sh validate` is the same
check CI runs.
