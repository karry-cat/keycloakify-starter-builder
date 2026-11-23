# Architecture

## System Overview

```
┌──────────────────────────────────────────────────────────────────────┐
│                         Theme Repos (N repos)                        │
│                                                                      │
│  keycloakify-theme-acme/     keycloak-group-role-mapper/     ...     │
│  ├── src/login/              ├── src/main/java/                      │
│  ├── vite.config.ts          ├── pom.xml                             │
│  └── .github/workflows/      └── .github/workflows/                  │
│       ci.yaml                     ci.yaml                            │
│         │                           │                                │
│         └──── release + dispatch ───┘                                │
└──────────────────────┬───────────────────────────────────────────────┘
                       │ repository_dispatch (theme-released)
                       ▼
┌──────────────────────────────────────────────────────────────────────┐
│                 keycloakify-starter-builder                          │
│                                                                      │
│  themes.json                     ← the only input of the image       │
│  scripts/manifest.sh             ← read/write/validate the manifest  │
│                                                                      │
│  1. pin-theme.yaml               ← receives the event                │
│     scripts/pin-release.sh         verifies the release              │
│                                    commits version: <tag>            │
│                                       │                              │
│  ─────────────────── git commit ────  │ ─────────────────────────    │
│                                       ▼                              │
│  2. build-image.yaml             ← pure function of the manifest     │
│     scripts/summary.sh             downloads pinned JARs, builds     │
│                                    pushes image, writes summary      │
└──────────────────────┬───────────────────────────────────────────────┘
                       │ docker push
                       ▼
┌──────────────────────────────────────────────────────────────────────┐
│                      GHCR (Container Registry)                       │
│                                                                      │
│  ghcr.io/your-org/keycloakify-starter-builder:sha-<manifest commit>  │
│  ghcr.io/your-org/keycloakify-starter-builder:latest                 │
└──────────────────────┬───────────────────────────────────────────────┘
                       │ deploy (your choice: docker-compose / k3s)
                       ▼
┌──────────────────────────────────────────────────────────────────────┐
│                      Environments                                    │
│                                                                      │
│  dev ──── deploy :latest or :sha (auto)                              │
│  staging ─ promote tested image tag                                  │
│  prod ──── promote validated tag                                     │
└──────────────────────────────────────────────────────────────────────┘
```

## The central contract

**The build is a pure function of committed state.** `build-image.yaml` never asks a theme
repo what its latest release is; it reads `themes.json` and fetches exactly those tags. That
single rule is what makes the rest of the design work:

- the image contents are reviewable before they exist (the pin is a commit);
- `sha-<commit>` is a truthful tag, so it is a rollback target;
- a hand edit, a rollback, a Keycloak bump and a theme release all take the same code path;
- the build workflow knows nothing about `repository_dispatch`, so it can be run, copied or
  reused on its own.

Everything below follows from it.

## Two workflows, one responsibility each

`pin-theme.yaml` reacts to `repository_dispatch` and does exactly one thing: record a released
tag in `themes.json`. It verifies the release exists, is published, and actually contains
`{artifact_id}.jar` *before* committing — the point of those checks is to protect the commit,
not the build. A manifest that records an unbootstrappable version is worse than a failed run.

`build-image.yaml` only reads the manifest. It is triggered by:

| Trigger | Purpose |
| --- | --- |
| `push` to `main` touching `themes.json`, `Dockerfile`, `.dockerignore`, `scripts/manifest.sh` or the workflow itself | hand edits, rollbacks, image recipe changes |
| `workflow_call` from `pin-theme.yaml` | the automated path, after a pin commit |
| `workflow_dispatch` | explicit rebuild of whatever is currently pinned |

`push` is scoped to `main` and to those paths, because a build that publishes `latest` from a
feature branch or from an unrelated commit is noise.

## Why `workflow_call` instead of "just let the push trigger it"

A commit pushed with the default `GITHUB_TOKEN` **does not trigger workflows**. GitHub does this
deliberately, to stop a workflow from recursively triggering itself. So a pin committed by
`pin-theme.yaml` would land on `main` and fire nothing: the manifest would say one thing and the
registry another.

Three ways out, and the trade-offs that chose the first:

1. **`workflow_call`** (current). The pin job calls the build as a reusable workflow, passing the
   new commit. No extra credential, and the pin and its build appear in one run. The `push`
   trigger still exists for changes a human (or a token) makes.
2. **Push with a PAT or GitHub App token.** Closest to "the build only watches pushes", but adds a
   long-lived credential that expires silently and authors the commit as a human account.
   Switching to it later is a two-line change in `pin-release.sh`.
3. **`workflow_run` chaining.** No extra secret, but the build runs against the branch tip rather
   than the exact pin commit, and it still needs a second trigger for hand edits.

## Version pinning

`themes.json` pins an exact release tag per theme. Floating refs (`latest`, `main`, `HEAD`,
`auto`) are rejected by `scripts/manifest.sh validate` before anything is downloaded, because a
floating ref makes the image depend on when it was built.

Automation moves the pin rather than removing it. A duplicate dispatch for an already-pinned
version changes nothing and builds nothing — re-publishing an identical image on every replayed
event is churn, and `workflow_dispatch` exists when you actually want a rebuild.

Prereleases are skipped rather than pinned, because the theme CI marks `SNAPSHOT` versions as
prereleases and those should not reach a deployable image.

## Supply chain

Registry pushes are tagged by manifest commit, so identical inputs are identifiable and different
inputs can never collide on one tag. Runs are serialized by `concurrency`, so two simultaneous
releases cannot interleave pin commits or land out of order on `latest`. The Keycloak base image
is digest-pinned in `themes.json`, so a moved upstream tag does not silently change the base layer.

The operator-facing record of what went into an image is the run summary: one row per theme or
provider with repository, artifact, exact version, and JAR SHA-256, plus the manifest commit that
produced it. Because the summary is derived from the pinned manifest, it cannot drift from the
image.

## Scripts

Workflow files hold orchestration; anything that needs a decision lives in `scripts/`, so the
same rules apply to CI and to a local run and can be shellchecked.

| File | Used by | Responsibility |
| --- | --- | --- |
| `scripts/manifest.sh` | both | the only place that knows the manifest's shape: validate, read pins, rewrite a pin |
| `scripts/pin-release.sh` | `pin-theme.yaml` | verify a release, commit the pin, push with retry |
| `scripts/summary.sh` | `build-image.yaml` | render the version/checksum table |

All are invoked as `bash scripts/...` so they do not depend on the executable bit surviving a
Windows checkout.

## Separation of concerns

Theme repos own UI design, Keycloakify/SPI configuration and building the JAR. The builder repo
owns assembling JARs into an image and publishing it. Deployment owns which tag runs where.

## Why not a monorepo?

Each tenant's theme may be maintained by a different team or external contractor. Separate repos
provide natural access control boundaries.
