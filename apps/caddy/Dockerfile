# Custom Caddy build for OKE deployment.
# - certmagic-s3:  ACME storage backed by OCI Object Storage S3-compat endpoint,
#                  so both replicas share cert state without a PVC.
# - caddy-dns/cloudflare: DNS-01 ACME challenge.
# (caddy-security removed 2026-06-02 — auth moved to Authentik forward_auth,
#  which uses Caddy's built-in forward_auth directive, no plugin needed.)
#
# .github/workflows/build-images.yml builds, tests and pushes this on every change
# to main, then bumps the tag in values.yaml. Nothing to do by hand.
#
# Base images are pinned to the exact Caddy patch, not the floating `2.11-*`
# tags: Renovate cannot compare a floating tag, so 2.11.4–2.11.7 shipped with no
# PR and the deployed image sat on 2.11.3. A Renovate PR on this file now
# triggers the rebuild.

FROM caddy:2.11.7-builder@sha256:c4cd20eaa0b69112fd5d4f721ffc9671687e1d5d0b155c8620cf7546dbef94c0 AS builder

RUN xcaddy build \
    --with github.com/ss098/certmagic-s3 \
    --with github.com/caddy-dns/cloudflare

FROM caddy:2.11.7-alpine@sha256:e70b164da81ef698b3ad19af799ea6086ce6d9e48ed4079eb9fe26f6fbf14ee5

COPY --from=builder /usr/bin/caddy /usr/bin/caddy
