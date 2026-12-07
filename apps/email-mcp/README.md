# email-mcp

Multi-account Gmail MCP server for Claude (claude.ai, Desktop, iOS). It mirrors the
claude.ai Gmail connector's 31 tools, adds an `account` selector, and adds `list_accounts`.
A web UI connects any number of Google accounts through OAuth. Source and full docs:
[stevegore/email-mcp](https://github.com/stevegore/email-mcp).

- **Image:** `syd.ocir.io/sdajdczqv0qo/email-mcp` (linux/arm64), built by the app repo's
  `build-deploy.yml`. On a green `main` build, that workflow bumps `image.tag` in
  `values.yaml` here and waits for the ArgoCD sync (needs the repo secret
  `INFRA_PUSH_TOKEN` and the repo variable `DEPLOY_ENABLED=true`, as in gym-booker and
  markets-primer).
- **Database:** `email-mcp` role + database on pg-shared (`apps/databases` consumer). It
  holds the connected accounts, with Google refresh tokens AES-GCM encrypted under
  `TOKEN_ENCRYPTION_KEY`, plus OAuth state nonces.
- **Exposure:** Caddy serves `gmail.stevegore.au`:
  - `/{$EMAIL_MCP_PATH_SECRET}/*` → the app, prefix stripped, prefix passed in
    `X-Forwarded-Prefix`. `/<secret>/` is the account UI; `/<secret>/mcp` is the connector.
  - `/privacy` → the app (public privacy policy linked from the Google consent screen).
  - `/oauth/callback` → the app (public). This is Google's redirect target. It only
    accepts a single-use state nonce minted by the UI, so the secret is never registered
    with Google.
  - Everything else → 404.
  - The secret is `kv/caddy/config → email_mcp_path_secret`. Treat the URL as a credential:
    anyone holding it can read and send mail as every connected account.
- **Vault:** `kv/email-mcp/config` holds `username`, `password`, `TOKEN_ENCRYPTION_KEY`,
  `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`. Policy `email-mcp`; the namespace is on
  the shared `vault-secrets-operator` role. VSO restarts the deployment when the secret
  changes.

## Google OAuth client

Project `steve-nebula` → Google Auth Platform (set up 2026-12-07; client
"email-mcp (gmail.stevegore.au)"; home page https://stevegore.au, privacy
https://gmail.stevegore.au/privacy, authorised domain stevegore.au):

- Gmail API enabled.
- Audience **External** and **In production**. In *Testing*, refresh tokens die after
  7 days. The app is unverified, so Google shows an "unverified app" warning on consent
  (Advanced → Go to …). That's fine for personal use, up to 100 users.
- Web client, authorised redirect URI `https://gmail.stevegore.au/oauth/callback`.

```bash
vault kv patch kv/email-mcp/config GOOGLE_CLIENT_ID=… GOOGLE_CLIENT_SECRET=…
# VSO picks it up within refreshAfter (1h), or force it (vault.md); the deployment restarts itself.
```

## Bootstrap (done 2026-12-07)

```bash
vault kv put kv/email-mcp/config username=email-mcp password="$(openssl rand -hex 24)" \
  TOKEN_ENCRYPTION_KEY="$(openssl rand -hex 32)"
vault kv patch kv/caddy/config email_mcp_path_secret="$(openssl rand -hex 24)"
vault policy write email-mcp - <<EOF
path "kv/data/email-mcp/*" { capabilities = ["read"] }
EOF
# + email-mcp appended to the vault-secrets-operator role's namespaces and policies
#   (vault write with the full field set — the role doesn't support PATCH).
# Force a VSO resync so caddy-config has email_mcp_path_secret before Caddy rolls.
# pg-shared's /spec/managed/roles is in ArgoCD ignoreDifferences with
# RespectIgnoreDifferences=true, so a new consumer role is never applied by sync.
# Apply the role that apps/databases/values.yaml declares by hand (the Database CR
# then succeeds on its next retry):
kubectl -n databases patch cluster pg-shared --type json -p '[{"op":"add","path":"/spec/managed/roles/-",
  "value":{"name":"email-mcp","ensure":"present","login":true,"passwordSecret":{"name":"email-mcp-pg-credentials"}}}]'
kubectl -n email-mcp create secret docker-registry ocir-creds \
  --docker-server=syd.ocir.io \
  --docker-username="$(vault kv get -field=username kv/oci/ocir)" \
  --docker-password="$(vault kv get -field=auth_token kv/oci/ocir)"
```

## Status

Live since 2026-12-07. Three accounts connected; added to claude.ai as a custom connector.
Every tool family was verified against real Gmail; see the app repo README.

## Use

```bash
echo "https://gmail.stevegore.au/$(vault kv get -field=email_mcp_path_secret kv/caddy/config)/"     # account UI
echo "https://gmail.stevegore.au/$(vault kv get -field=email_mcp_path_secret kv/caddy/config)/mcp"  # connector
```

Claude → Settings → Connectors → Add custom connector → paste the connector URL, with no
authentication.

## Operations

- Logs: one `msg=mcp` line per MCP request (JSON-RPC method, tool, status, ms, user agent;
  no arguments): `kubectl -n email-mcp logs deploy/email-mcp | grep msg=mcp`.
- Monitoring: Uptime Kuma "Email MCP (in-cluster)" checks `/healthz` for `ok`
  (`scripts/setup_uptime_kuma.py`).

- Health: `kubectl -n email-mcp logs deploy/email-mcp`. The UI shows each account's live
  status. An account whose grant was revoked shows the Google error and a Reconnect button.
- Rotating the URL secret: same as garmin-mcp (new value in `kv/caddy/config`, force a
  VSO resync, restart Caddy, update the connector).
- Never rotate `TOKEN_ENCRYPTION_KEY` casually: every account would need reconnecting.
