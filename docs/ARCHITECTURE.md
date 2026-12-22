# Architecture

## System overview

```
┌──────────────────────────────────────────────────────────────────────┐
│                     Unit repos (one release unit each)               │
│                                                                      │
│  keycloak-group-role-mapper/     keycloak-customize-login/           │
│  ├── src/main/java/              ├── spi-login-common/               │
│  ├── pom.xml                     ├── spi-login-sms/                  │
│  └── .github/workflows/ci.yaml   ├── iot-campus-login-theme/         │
│       │                          └── .github/workflows/ci.yaml       │
│       │                                │                             │
│       └──── release + dispatch ────────┘                             │
└──────────────────────┬───────────────────────────────────────────────┘
                       │ repository_dispatch (unit-released)
                       ▼
┌──────────────────────────────────────────────────────────────────────┐
│                 keycloakify-starter-builder                          │
│                                                                      │
│  manifest.json        ← the only input of the image                  │
│  scripts/manifest.sh  ← read/write/validate the manifest             │
│                                                                      │
│  1. pin-unit.yaml     ← receives the event, downloads the declared   │
│     scripts/pin-release.sh  artifacts, records version + sha256      │
│                                       │                              │
│  ─────────────────── git commit ────  │ ──────────────────────────   │
│                                       ▼                              │
│  2. build-image.yaml  ← verifies sha256, builds, smoke-tests, pushes │
│     scripts/smoke.sh                                                 │
│     scripts/summary.sh                                               │
└──────────────────────┬───────────────────────────────────────────────┘
                       │ docker push
                       ▼
┌──────────────────────────────────────────────────────────────────────┐
│  ghcr.io/<owner>/keycloakify-starter-builder:sha-<full commit>       │
└──────────────────────┬───────────────────────────────────────────────┘
                       │ deploy by digest
                       ▼
                 environments (dev / staging / prod)
```

## The central contract

**The build is a pure function of committed state.** `build-image.yaml` never asks a
unit repo for its latest release; it reads `manifest.json` and fetches exactly those tags,
verifying every recorded sha256 before assembling the image. That single rule makes the rest
work:

- the image contents are reviewable and byte-pinned before they exist (the pin is a commit);
- `sha-<commit>` is a truthful tag, so it is a rollback target;
- a hand edit, a rollback, a Keycloak bump and a unit release all take the same code path;
- the build workflow knows nothing about `repository_dispatch`, so it can be run, copied or
  reused on its own.

## Unit, not repo or JAR

A manifest entry is a **unit**: one repository released as a set of artifacts that must move
together. The reason is not tidiness. In `keycloak-customize-login` the FTL template names are
Java constants in `SmsLoginForm` and the keycloakify theme provides the pages with those exact
names. Pinned independently, the builder could assemble an image where the authenticator asks
for a template the theme no longer ships — a broken login page only a human would notice.
`spi-login-common` and `spi-login-sms` have the same coupling: one runtime classloader, one
version.

So the unit boundary follows the runtime dependency, and the unit boundary is the repository
boundary. Artifacts a unit does not need to move together (another tenant's theme, an
unrelated mapper) stay in their own repos.

## Two phase model

**`pin-unit.yaml`** reacts to `repository_dispatch`. It verifies the release exists, is
published, is not a prerelease, and contains every declared artifact, then downloads each
artifact, hashes it and commits the version and sha256 into `manifest.json`. Failures happen
before the commit, so the manifest never records something the build could not fetch. The
digests are captured at pin time: a re-uploaded release asset no longer matches the manifest
and the build refuses it.

**`build-image.yaml`** only reads the manifest. It is triggered by:

| Trigger | Purpose |
| --- | --- |
| `push` to `main` touching `manifest.json`, `manifest.schema.json`, `Dockerfile`, `.dockerignore`, `scripts/**` or the workflow | hand edits, rollbacks, image recipe changes |
| `workflow_call` from `pin-unit.yaml` | the automated path, after a pin commit |
| `workflow_dispatch` | explicit rebuild of whatever is currently pinned |

The build then: validates the manifest, downloads and digest-checks every artifact, builds
the image, **boots it** in `smoke.sh` (Keycloak must become ready and every provider id declared
by a unit must be registered), and only then pushes with provenance and an SBOM. A JAR that
loads but fails to register its provider passes file-level checks and fails here.

## Why `workflow_call` instead of "just let the push trigger it"

A commit pushed with the default `GITHUB_TOKEN` does not trigger workflows. So a pin committed
by `pin-unit.yaml` would land on `main` and fire nothing: the manifest would say one thing and
the registry another. `workflow_call` runs the build against the pin commit in the same run,
with no extra credential.

## Tags, ordering and rollbacks

Images are tagged `sha-<full manifest commit>` only. There is no mutable `latest` and no
concurrency group. Because every tag is unique to its commit:

- concurrent builds cannot overwrite each other, and none needs to be queued or cancelled;
- two pins that arrive together are resolved by the retry/rebase in `pin-release.sh`;
- a rollback is a manifest edit or a revert, and the registry keeps every old tag as a
  rollback target;
- deployments should reference the image **by digest**.

An earlier design used a workflow-level concurrency group. GitHub keeps at most one running
and one pending run per group; a third arrival cancels the pending one, which could silently
drop a pin. Removing the mutable tag removes the reason for the queue.

## Supply chain

- Artifacts are pinned by tag **and** sha256 in the manifest, and re-verified at build time.
- The Keycloak base image is pinned by tag and digest in the manifest.
- The pushed image carries build provenance (`mode=max`) and an SBOM attestation.
- The registry tag is the full manifest commit, so identical inputs are identifiable and
  different inputs cannot collide.
- `scripts/manifest.sh validate` rejects duplicates and floating refs before anything is
  downloaded.

## Separation of concerns

Unit repos own source, tests, the version number and the release contract for their artifacts.
The builder owns assembling verified artifacts into an image, smoke-testing it and publishing
it. Deployment owns which digest runs where.

## Why not a monorepo?

Units may be owned by different teams and release on different schedules. Separate repos give
natural access control boundaries. What must not be duplicated is the release contract, and
that lives once in `release-unit.yaml`; unit repos call it instead of copying it.

## Scripts

Workflow files hold orchestration; anything that needs a decision lives in `scripts/`, so the
same rules apply to CI and to a local run.

| File | Used by | Responsibility |
| --- | --- | --- |
| `scripts/manifest.sh` | all | the only place that knows the manifest's shape |
| `scripts/pin-release.sh` | `pin-unit.yaml` | verify a release, hash artifacts, commit the pin |
| `scripts/smoke.sh` | `build-image.yaml` | boot the image, assert provider registration |
| `scripts/summary.sh` | `build-image.yaml` | render the version/checksum table |

All are invoked as `bash scripts/...` so they do not depend on the executable bit surviving a
Windows checkout.
