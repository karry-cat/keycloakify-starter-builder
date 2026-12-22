# Unit Repo Setup Guide

A **unit** is one repository released as a set of artifacts that must move together
(`provider`, `theme`, or `bundle`). This guide covers connecting a unit repo to the builder.

## 1. Version and build rules

- `kind: provider` — Maven module(s) compiled against the exact `keycloak.version` pinned in
  the builder's `manifest.json`, with Keycloak APIs in `provided` scope. Release one fixed-name
  JAR.
- `kind: theme` — a keycloakify theme. `keycloakVersionTargets` must produce exactly the JAR
  filename listed in the manifest.
- `kind: bundle` — provider and theme in one repo with **one version**, because the template
  names the authenticator asks for and the pages the theme ships are one contract. Examples:
  `keycloak-customize-login` releases `spi-login-common.jar`, `spi-login-sms.jar` and
  `iot-campus-login-theme.jar` under a single `vX.Y.Z` tag.

The version lives in the project (`pom.xml`, `package.json`). The release tag is `v` + that
version; CI rejects a tag that disagrees with either. Do not release by diffing the previous
commit — bump the version and push the tag.

## 2. CI workflow shape

The repo needs one root `.github/workflows/ci.yaml` (workflows inside subdirectories are
never run). It has two jobs:

```yaml
jobs:
  build:
    # checkout, build, test, assert the JAR contents (services entry present,
    # no org/keycloak classes shaded in), verify tag == version, upload artifact

  release:
    needs: build
    if: startsWith(github.ref, 'refs/tags/v')
    permissions:
      contents: write
    uses: karry-cat/keycloakify-starter-builder/.github/workflows/release-unit.yaml@main
    with:
      tag: ${{ github.ref_name }}
      artifact_name: unit-artifacts
      files: keycloak-group-role-mapper.jar
      builder_repo: ${{ vars.BUILDER_REPO || 'karry-cat/keycloakify-starter-builder' }}
    secrets:
      DISPATCH_TOKEN: ${{ secrets.BUILDER_DISPATCH_TOKEN }}
```

`release-unit.yaml` is owned by the builder: it creates the GitHub release from the uploaded
artifact and dispatches `unit-released` with `{ repo, version }`. Unit repos do not copy that
logic. Pin the `uses:` ref to a builder tag once one exists.

Reference implementations: `keycloak-group-role-mapper/.github/workflows/ci.yaml` and
`keycloak-customize-login/.github/workflows/ci.yaml`.

## 3. Secrets and variables

| Name | Type | Value |
|------|------|-------|
| `BUILDER_DISPATCH_TOKEN` | Secret | A PAT with `repo` scope that can dispatch to the builder repo |
| `BUILDER_REPO` | Variable (optional) | `owner/repo` of the builder; defaults to `karry-cat/keycloakify-starter-builder` |

## 4. Register in the builder manifest

Add the unit to `manifest.json`:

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

- `artifacts[].name` is the exact release asset filename. The builder downloads it by that
  name and copies it into `providers/` under that name; two units may not share a filename.
- `providers` lists the provider ids the unit registers. The build boots the image and fails
  if one is missing.
- `sha256` may be omitted when onboarding; the next pin (or `scripts/pin-release.sh` run
  locally) fills it in. The build verifies it whenever it is present.

After that, every release dispatch updates `version` and `sha256` automatically. Edit them by
hand only to roll back.

## 5. Dispatch contract

`release-unit.yaml` sends:

```json
{
  "event_type": "unit-released",
  "client_payload": {
    "repo": "owner/repo",
    "version": "v1.2.0"
  }
}
```

| Field | Required | Builder behaviour |
|-------|----------|-------------------|
| `repo` | yes | Must exist in `manifest.json`, otherwise the run fails naming the repo |
| `version` | yes | Must match a published, non-draft release that contains every declared artifact; prereleases are skipped |

Consequences worth knowing:

- **Only dispatch from a real release.** The builder never looks at "latest".
- **A repeated release is a no-op.** If the manifest already pins that tag with the same
  digests, nothing is committed and no image is built.
- **`SNAPSHOT` releases are skipped.** Publish a real version to roll a unit into the image.
- The manifest pin is committed by `github-actions[bot]`; if `main` is protected, allow the
  bot to bypass it or the pin fails after three push attempts.

## Naming convention

| Item | Pattern | Example |
|------|---------|---------|
| Unit repo (provider) | `keycloak-{name}` | `keycloak-group-role-mapper` |
| Unit repo (bundle) | `keycloak-customize-{area}` | `keycloak-customize-login` |
| Release tag | `vX.Y.Z` | `v1.0.0` |
| Release asset | fixed filename, `.jar` | `keycloak-group-role-mapper.jar` |
