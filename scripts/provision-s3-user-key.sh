#!/usr/bin/env bash
# provision-s3-user-key.sh <caddy-acme|pg-backups>
#
# Mint a Customer Secret Key on the bucket's own IAM user (terraform/
# service-users.tf) and store it in Vault, where Caddy or CNPG picks it up.
# The secret goes straight from OCI to Vault and is never printed.
#
# Re-run to rotate. OCI allows two keys per user, so the previous one keeps
# working until you delete it; the script prints its id.
# Needs: oci CLI as a tenancy admin, vault CLI logged in, terraform applied.
set -euo pipefail

name=${1:-}
case "$name" in
  caddy-acme|pg-backups) ;;
  *) echo "usage: $0 caddy-acme|pg-backups" >&2; exit 2 ;;
esac
path="kv/oci/$name"

uid=$(oci iam user list --name "svc-$name" --query 'data[0].id' --raw-output)
[[ $uid == ocid1.user.* ]] || { echo "user svc-$name not found; apply terraform first" >&2; exit 1; }
vault kv get "$path" >/dev/null || { echo "can't read $path in Vault" >&2; exit 1; }

old=$(oci iam customer-secret-key list --user-id "$uid" --query 'data[].id' --raw-output)

# `patch` keeps any other fields. Values go over stdin, never argv.
new=$(oci iam customer-secret-key create --user-id "$uid" --display-name "$name-$(date +%Y%m%d)")
jq '{access_key: .data.id, secret_key: .data.key, customer_secret_key_id: .data.id}' <<<"$new" | vault kv patch "$path" - >/dev/null
echo "stored a new key in $path: $(jq -r .data.id <<<"$new" | cut -c1-8)..."
echo "earlier keys on svc-$name, delete once the new one is in use:"
echo "${old:-none}"
