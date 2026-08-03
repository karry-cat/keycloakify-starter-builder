# syntax=docker/dockerfile:1

ARG KEYCLOAK_VERSION=26.0

# ---------------------------------------------------------------------------
# Stage 1: Build optimized Keycloak with all theme providers
# ---------------------------------------------------------------------------
FROM quay.io/keycloak/keycloak:${KEYCLOAK_VERSION} AS builder

COPY themes/ /opt/keycloak/providers/

RUN /opt/keycloak/bin/kc.sh build

# ---------------------------------------------------------------------------
# Stage 2: Production image
# ---------------------------------------------------------------------------
FROM quay.io/keycloak/keycloak:${KEYCLOAK_VERSION}

COPY --from=builder /opt/keycloak/ /opt/keycloak/

ENTRYPOINT ["/opt/keycloak/bin/kc.sh"]
