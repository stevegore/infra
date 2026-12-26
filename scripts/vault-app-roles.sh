#!/usr/bin/env bash
# vault-app-roles.sh — one Vault Kubernetes-auth role per app namespace.
#
# Each namespace's VaultAuth logs in as the `default` ServiceAccount of that
# namespace, against a role of the same name that carries only that app's policy.
# Before 2026-12-26 every namespace shared the `vault-secrets-operator` role, so
# any one of them could read all the others' secrets.
#
# Idempotent. Needs an admin token (vault login -method=oidc role=default).
# To add an app: write its policy, add it to APPS, run this, and set
# `authRole: <namespace>` in the chart.

set -euo pipefail
: "${VAULT_ADDR:=https://vault.stevegore.au}"; export VAULT_ADDR

# CNPG's bootstrap/managed-role passwords live in each consumer's own path.
vault policy write databases - <<'EOF'
path "kv/data/oci/pg-backups"       { capabilities = ["read"] }
path "kv/data/authentik/config"     { capabilities = ["read"] }
path "kv/data/email-mcp/config"     { capabilities = ["read"] }
path "kv/data/messenger-mcp/config" { capabilities = ["read"] }
path "kv/data/whatsapp-mcp/config"  { capabilities = ["read"] }
EOF

# namespace == role == policy
APPS=(adminer argocd authentik caddy databases email-mcp garmin-mcp gym-booker
      homepage messenger-mcp schoolbytes-mcp strava-keeper tailscale-operator
      uptime-kuma vaultwarden whatsapp-mcp)

role() {  # role <name> <namespace> <policy>
  vault write "auth/kubernetes/role/$1" \
    bound_service_account_names=default \
    bound_service_account_namespaces="$2" \
    token_policies="$3" token_ttl=1h token_max_ttl=24h >/dev/null
  echo "role $1: $2/default -> $3"
}

for app in "${APPS[@]}"; do role "$app" "$app" "$app"; done
# The plain name belongs to the export job's own ServiceAccount, which reads all
# of kv/ (scripts/vault-kv-export-setup.sh). Never reuse it here.
role vault-kv-export-vso vault-kv-export vault-kv-export
