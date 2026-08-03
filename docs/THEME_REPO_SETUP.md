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

Add your theme to `themes.json` in the builder repo:

```json
{
  "repo": "your-org/keycloakify-theme-your-tenant",
  "artifact_id": "keycloak-theme-your-tenant"
}
```

## Naming Convention

| Item | Pattern | Example |
|------|---------|---------|
| Theme repo name | `keycloakify-theme-{tenant}` | `keycloakify-theme-acme` |
| `themeName` | `{tenant}` | `acme` |
| `artifactId` | `keycloak-theme-{tenant}` | `keycloak-theme-acme` |
| JAR output | `keycloak-theme-{tenant}.jar` | `keycloak-theme-acme.jar` |
