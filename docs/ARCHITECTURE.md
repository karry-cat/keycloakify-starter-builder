# Architecture

## System Overview

```
┌─────────────────────────────────────────────────────────────────────┐
│                        Theme Repos (N repos)                         │
│                                                                     │
│  keycloakify-theme-acme/     keycloakify-theme-beta/     ...        │
│  ├── src/login/              ├── src/login/                         │
│  ├── vite.config.ts          ├── vite.config.ts                     │
│  └── .github/workflows/      └── .github/workflows/                 │
│       ci.yaml                     ci.yaml                           │
│         │                           │                               │
│         └──── release ──────────────┘                               │
└─────────────────────┬───────────────────────────────────────────────┘
                      │ repository_dispatch (theme-released)
                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│                   keycloakify-starter-builder                        │
│                                                                     │
│  themes.json          ← manifest of all theme repos                 │
│  Dockerfile           ← multi-stage KC image build                  │
│  .github/workflows/                                                 │
│    build-image.yaml   ← downloads JARs, builds & pushes image       │
└─────────────────────┬───────────────────────────────────────────────┘
                      │ docker push
                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│                      GHCR (Container Registry)                       │
│                                                                     │
│  ghcr.io/your-org/keycloakify-starter-builder:abc1234               │
│  ghcr.io/your-org/keycloakify-starter-builder:latest                │
└─────────────────────┬───────────────────────────────────────────────┘
                      │ deploy (your choice: docker-compose / k3s)
                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│                      Environments                                    │
│                                                                     │
│  dev ──── deploy :latest or :sha (auto)                             │
│  staging ─ promote tested image tag                                 │
│  prod ──── promote validated tag                                    │
└─────────────────────────────────────────────────────────────────────┘
```

## Key Design Decisions

### One image for all environments
The same Docker image (same SHA tag) is promoted through dev → staging → prod.
Environment differences are handled by Keycloak runtime config (env vars, realm imports), not different images.

### Latest-release strategy
The builder always fetches the latest release from each theme repo.
There is no per-theme version pinning in the builder — version control is achieved by:
- Only releasing themes when they are ready
- Promoting tested image tags (not "latest") to staging/prod

### Separation of concerns
- **Theme repos** own: UI design, Keycloakify config, building the JAR
- **Builder repo** owns: assembling JARs into a Docker image, registry push
- **Deployment** (external) owns: which image tag to run in each environment

### Why not a monorepo?
Each tenant's theme may be maintained by a different team or external contractor.
Separate repos provide natural access control boundaries.
