#!/usr/bin/env bash
# provision-vault-tls.sh — in-cluster TLS certificate for Vault.
#
# Makes a throwaway CA, signs one server certificate with it, stores the server
# key pair as the `vault-tls` Secret in the vault namespace (not in git, like
# the other bootstrap Secrets) and discards the CA key. Then writes the public
# CA certificate into the three charts whose pods verify Vault: commit those.
#
# Rotation (certificate lasts 5 years): run this, commit and push the CA, let
# ArgoCD sync, then restart vault-0. Clients fail between the two steps, but
# nothing polls Vault in a hot path.
set -euo pipefail
cd "$(dirname "$0")/.."
KUBECTL="${KUBECTL:-kubectl}"
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
umask 077

openssl ecparam -name prime256v1 -genkey -noout -out "$d/ca.key"
openssl req -x509 -new -sha256 -key "$d/ca.key" -days 1826 -out "$d/ca.crt" \
  -subj "/CN=homelab vault in-cluster CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign"
openssl ecparam -name prime256v1 -genkey -noout -out "$d/tls.key"
openssl req -new -key "$d/tls.key" -subj "/CN=vault.vault.svc.cluster.local" -out "$d/tls.csr"
cat > "$d/ext" <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=DNS:vault.vault.svc.cluster.local,DNS:vault.vault.svc,DNS:vault-tls.vault.svc.cluster.local,DNS:vault-internal.vault.svc.cluster.local,DNS:localhost,IP:127.0.0.1
EOF
openssl x509 -req -sha256 -in "$d/tls.csr" -CA "$d/ca.crt" -CAkey "$d/ca.key" -CAcreateserial \
  -days 1825 -extfile "$d/ext" -out "$d/tls.crt" 2>/dev/null
openssl verify -CAfile "$d/ca.crt" "$d/tls.crt"

$KUBECTL -n vault create secret tls vault-tls --cert="$d/tls.crt" --key="$d/tls.key" \
  --dry-run=client -o yaml | $KUBECTL apply -f -

for app in caddy vault-secrets-operator vault-kv-export; do
  mkdir -p "apps/$app/files"
  install -m 0644 "$d/ca.crt" "apps/$app/files/vault-ca.crt"
done
openssl x509 -in "$d/ca.crt" -noout -enddate
