# Theme Repo Setup Guide

Instructions for configuring a keycloakify theme repo to integrate with the builder pipeline.

## 1. Configure `vite.config.ts`

Set a unique `themeName`, `artifactId`, and `keycloakVersionTargets`:

```ts
keycloakify({
    themeName: "your-tenant",                    // Name shown in Keycloak Admin → Realm → Themes
    artifactId: "keycloak-theme-your-tenant",    // Maven artifact ID (internal)
    accountThemeImplementation: "none",
    keycloakVersionTargets: {
        "22-to-25": false,                       // Disable if not targeting KC < 26
        "all-other-versions": "keycloak-theme-your-tenant.jar"  // Output JAR filename
    }
})
```

> **Key point:** `keycloakVersionTargets` controls the output JAR filename. The `artifactId` is only used internally by Maven.

## 2. CI Workflow Requirements

Your `.github/workflows/ci.yaml` must:

1. Define `ARTIFACT_ID` env var matching the JAR filename (without `.jar` extension).
2. Upload release asset `${ARTIFACT_ID}.jar`.
3. Include a `notify_builder` job that dispatches to the builder repo.

See [keycloakify-starter-new ci.yaml](../../keycloakify-starter-new/.github/workflows/ci.yaml) as the reference implementation.

## 3. Secrets & Variables

Configure these in your theme repo's GitHub Settings:

| Name | Type | Value |
|------|------|-------|
| `BUILDER_DISPATCH_TOKEN` | Secret | A PAT with `repo` scope that can dispatch to the builder repo |
| `BUILDER_REPO` | Variable | `owner/repo` of the builder (e.g., `your-org/keycloakify-starter-builder`) |

## 4. Register in Builder Manifest

Add your theme to `themes.json` in the builder repo, with the release tag to bake in:

```json
{
  "repo": "your-org/keycloakify-theme-your-tenant",
  "artifact_id": "keycloak-theme-your-tenant",
  "version": "v1.0.0"
}
```

After that, every release dispatch moves `version` forward automatically (the pin job commits it).
Edit the field by hand only to roll back or to adopt a repo that has never dispatched — a manual
commit to `themes.json` builds on its own, no dispatch needed.

## 5. Dispatch Payload Contract

The `notify_builder` job must send all three fields:

```json
{
  "repo": "${{ github.repository }}",
  "version": "v${{ needs.check_if_version_upgraded.outputs.to_version }}",
  "artifact_id": "${{ env.ARTIFACT_ID }}"
}
```

| Field | Required | Builder behaviour |
|-------|----------|-------------------|
| `repo` | yes | Must exist in `themes.json`, otherwise the run fails with a message naming the repo |
| `version` | yes | Must match an existing non-draft release that contains `{artifact_id}.jar`; prereleases are skipped |
| `artifact_id` | no (falls back to the manifest) | Must match the `artifact_id` in `themes.json` |

Consequences worth knowing:

- **Only dispatch from a real release.** The builder never looks at "latest", so an event that fires before the release asset is uploaded fails rather than fetching whatever exists.
- **A repeated version is a no-op.** If `themes.json` already pins that tag, nothing is committed and no image is built. Re-sending the event is safe.
- **`SNAPSHOT` versions are skipped.** Publish a real version to roll a theme into the image.
- The release asset must be named exactly `{artifact_id}.jar` — the builder requests that filename by pattern.
- The dispatch token must belong to an identity that can push to the builder's default branch, or the pin job fails after three push attempts. If that branch is protected, allow the bot to bypass it.

## Naming Convention

| Item | Pattern | Example |
|------|---------|---------|
| Theme repo name | `keycloakify-theme-{tenant}` | `keycloakify-theme-acme` |
| `themeName` | `{tenant}` | `acme` |
| `artifactId` | `keycloak-theme-{tenant}` | `keycloak-theme-acme` |
| JAR output | `keycloak-theme-{tenant}.jar` | `keycloak-theme-acme.jar` |
