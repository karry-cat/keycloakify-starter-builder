#!/usr/bin/env bash
#
# Boot the freshly built image in dev mode and check that:
#   1. Keycloak reaches a ready state, and
#   2. every provider id the manifest expects is actually registered.
#
# A JAR that loads but fails to register its provider passes every file-level
# check and fails here — which is the point.
#
# Usage: bash scripts/smoke.sh <image-ref>
# Env:   EXPECTED_PROVIDERS  provider ids, separated by commas, spaces or newlines (may be empty)
set -euo pipefail

image=${1:?usage: smoke.sh <image-ref>}
# Callers pass a comma-separated list (EXPECTED_PROVIDERS: a,b,c); accept
# newlines and spaces too. One id per line from here on.
expected=$(printf '%s' "${EXPECTED_PROVIDERS:-}" | tr ', ' '\n\n' | sed '/^[[:space:]]*$/d')
base=http://127.0.0.1:18080
container=kc-smoke-$$

cleanup() { docker rm -f "$container" > /dev/null 2>&1 || true; }
trap cleanup EXIT

echo "starting $image"
docker run -d --name "$container" -p 18080:8080 \
    -e KC_BOOTSTRAP_ADMIN_USERNAME=admin \
    -e KC_BOOTSTRAP_ADMIN_PASSWORD=smoke-admin-only \
    "$image" start-dev --http-enabled=true --hostname-strict=false > /dev/null

# Wait for the master realm to answer, then for the admin token endpoint.
ready=false
for _ in $(seq 1 90); do
    if curl -fsS "$base/realms/master/.well-known/openid-configuration" > /dev/null 2>&1; then
        ready=true
        break
    fi
    sleep 2
done
if [ "$ready" != "true" ]; then
    docker logs "$container" || true
    echo "::error::Keycloak did not become ready within 180s" >&2
    exit 1
fi

if [ -z "$expected" ]; then
    echo "image boots — no expected provider ids declared, skipping registration check"
    exit 0
fi

token=$(curl -fsS -X POST "$base/realms/master/protocol/openid-connect/token" \
    -d grant_type=password -d client_id=admin-cli \
    -d username=admin -d password=smoke-admin-only | jq -r .access_token)

# serverinfo shape: providers[<spi>] = { internal, providers: { <provider id>: {...} } }.
# The provider id is the map key; the entry object only carries order/operationalInfo.
registered=$(curl -fsS -H "Authorization: Bearer $token" "$base/admin/serverinfo" \
    | jq -r '(.providers // {}) | to_entries[] | (.value.providers // {}) | keys[]' | sort -u)

missing=0
while IFS= read -r id; do
    [ -n "$id" ] || continue
    if grep -qxF "$id" <<< "$registered"; then
        echo "provider registered: $id"
    else
        printf '::error::provider not registered: %s\n' "$id" >&2
        missing=$((missing + 1))
    fi
done <<< "$expected"

if [ "$missing" -gt 0 ]; then
    docker logs "$container" 2>&1 | tail -50 || true
    exit 1
fi
echo "smoke passed"
