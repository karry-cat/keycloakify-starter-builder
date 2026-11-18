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
# For cloudpirates-keycloak helm chart. Adding custom themes and providers with an initContainer,
# the 0.8.2 version does not support the preserveThemes and preserveProviders flags, so we need to copy the themes and providers from the builder image to the final image.
COPY --from=builder /opt/keycloak/themes/ /themes/
COPY --from=builder /opt/keycloak/providers/ /providers/

ENTRYPOINT ["/opt/keycloak/bin/kc.sh"]
