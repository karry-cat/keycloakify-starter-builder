# keycloakify-starter-builder

Builds a custom Keycloak Docker image containing all tenant theme JARs from their respective repos.

## How It Works

```
Theme Repo A ──release──▶ repository_dispatch ──▶ Builder ──▶ Docker Image (GHCR)
Theme Repo B ──release──▶ repository_dispatch ──┘
```

1. Each theme repo (keycloakify project) builds a `.jar` and publishes it as a GitHub Release asset.
2. On release, the theme repo dispatches a `theme-released` event to this builder.
3. This builder downloads the **latest release JAR** from every repo listed in `themes.json`, builds a Keycloak image with all themes baked in, and pushes it to GHCR.

## Adding a New Theme

1. Add an entry to `themes.json`:
   ```json
   {
     "repo": "your-org/keycloakify-theme-new-tenant",
     "artifact_id": "keycloak-theme-new-tenant"
   }
   ```
2. In the theme repo, ensure:
   - `vite.config.ts` sets `keycloakVersionTargets` with JAR name matching `{artifact_id}.jar`.
   - The CI workflow includes the `notify_builder` job (see `docs/THEME_REPO_SETUP.md`).
   - The repo has `BUILDER_DISPATCH_TOKEN` secret and `BUILDER_REPO` variable configured.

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

You can rebuild at any time via `workflow_dispatch` (Actions tab → "build-keycloak-image" → Run workflow).
Use `dry_run: true` to test the build without pushing.

## Updating Keycloak Version

Edit `keycloak_version` in `themes.json`, commit, and trigger a build.
