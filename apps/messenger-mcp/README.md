# messenger-mcp

Archive of all Facebook Messenger chats served as an MCP server for Claude (Desktop,
claude.ai, iOS) and ChatGPT. The Messenger twin of `apps/whatsapp-mcp`. Source and full
docs: [stevegore/messenger-mcp](https://github.com/stevegore/messenger-mcp).

- **What it does:** logs in with facebook.com cookies (messagix from mautrix-meta),
  registers an encrypted-chat device (whatsmeow), stores every message from plain and
  end-to-end encrypted chats, every edit (all versions) and deletion (content kept) in
  Postgres, backfills the inbox and each chat's history, optionally restores the
  PIN-protected encrypted history backup, downloads images/documents to the PVC, OCRs them
  (tesseract / pdftotext), and optionally asks Claude to describe images. MCP tools:
  `search`, `search_media`, `fetch`, `read_chat`, `list_chats`, `list_deleted`,
  `list_edited`, `get_media`, `archive_status`.
- **Image:** `syd.ocir.io/sdajdczqv0qo/messenger-mcp` (linux/arm64), built by the app
  repo's `build-deploy.yml`. While that repo's `DEPLOY_ENABLED` variable is `false`, bump
  `values.yaml`'s tag by hand (the full commit SHA).
- **Database:** `messenger-mcp` role + database on pg-shared (`apps/databases` consumer).
  Its own database, never whatsapp-mcp's: both keep keys in `whatsmeow_*` tables. The
  login cookies and the encrypted-chat keys live there too, so the database **is** a
  credential for the Facebook account. pg-shared backups go to private object storage.
- **Exposure:** Caddy serves `messenger.stevegore.au` and proxies only
  `/{$MESSENGER_MCP_PATH_SECRET}/*` (404 otherwise); the secret is
  `kv/caddy/config → messenger_mcp_path_secret`. Connector URL:
  `https://messenger.stevegore.au/<secret>/mcp`. Treat it as a credential: anyone with it
  can read every chat, and `/login` under it accepts new cookies.
- **Home IP egress:** all traffic to Meta goes through the `fb-proxy` SOCKS5 stack on
  pico (`pico/fb-proxy`), reached over the tailnet via the `pico` egress Service, because
  Facebook logged out the session within two minutes of it appearing from the OKE IP.
  `FB_PROXY` in Vault holds the URL; its password is also the stack's Portainer Env
  `FB_PROXY_PASSWORD`. If pico is down, Messenger sync pauses (no direct fallback).
- **Single replica, Recreate:** one Messenger session per login (see `values.yaml`).

## Bootstrap (once)

```bash
# 1. Vault: config + DB password (username must match the consumer name)
vault kv put kv/messenger-mcp/config \
  username=messenger-mcp password="$(openssl rand -hex 24)" \
  ANTHROPIC_API_KEY=sk-ant-...        # optional: enables image descriptions
vault kv patch kv/caddy/config messenger_mcp_path_secret="$(openssl rand -hex 24)"

# 2. Vault policy + add the namespace to the shared VSO role (vault.md → Roles)
vault policy write messenger-mcp - <<EOF
path "kv/data/messenger-mcp/*" { capabilities = ["read"] }
EOF
vault write auth/kubernetes/role/vault-secrets-operator \
  bound_service_account_names=vault-secrets-operator-controller-manager,default \
  bound_service_account_namespaces=<existing list>,messenger-mcp \
  policies=<existing list>,messenger-mcp ttl=1h
# (the VSO role rejects PATCH: rewrite it with the full field set)

# 3. pg-shared role: ArgoCD ignores /spec/managed/roles, so add it by hand
#    (same as email-mcp; copy the whatsapp-mcp entry and rename it)
kubectl -n databases edit cluster pg-shared

# 4. After the namespace first syncs: OCIR pull secret
kubectl -n messenger-mcp create secret docker-registry ocir-creds \
  --docker-server=syd.ocir.io \
  --docker-username="$(vault kv get -field=username kv/oci/ocir)" \
  --docker-password="$(vault kv get -field=auth_token kv/oci/ocir)"

# 5. Restart Caddy so it picks up the new env var
kubectl -n caddy rollout restart deploy/caddy
```

## Login (first run, or when `archive_status` shows `login_error`)

1. In a **private browser window**, log in to facebook.com, open DevTools → Application →
   Cookies → `https://www.facebook.com` and copy `c_user`, `xs` and `datr`. Close the window
   without logging out (logging out invalidates the cookies).
2. Send them to the server:
   ```bash
   URL="https://messenger.stevegore.au/$(vault kv get -field=messenger_mcp_path_secret kv/caddy/config)"
   curl -X POST --data 'c_user=…; xs=…; datr=…' "$URL/login"
   curl "$URL/login"     # status: messenger_connected, encrypted_chats_connected
   ```
   Or put them in Vault as `FB_COOKIES` (imported once per new value).
3. Encrypted chats only arrive from now on. To pull older ones from Messenger's
   encrypted-chat backup, send its 6-digit PIN once:
   ```bash
   curl -X POST --data '123456' "$URL/history-pin"
   ```
   Meta locks the backup after a few wrong attempts, so a PIN that fails is never retried.

Backfill progress shows in `archive_status` (`chats_history_backfilled`,
`restored_from_encrypted_backup`) and as `listed more chats` / `chat history complete` /
`restored encrypted history` log lines.

## Claude / ChatGPT hookup

```bash
echo "https://messenger.stevegore.au/$(vault kv get -field=messenger_mcp_path_secret kv/caddy/config)/mcp"
```

- Claude: Settings → Connectors → Add custom connector → paste the URL (syncs to iOS).
- ChatGPT: turn on Developer mode (Settings → Apps / Connectors → Advanced), then create a
  connector with the URL and no authentication.

## Operations

- Health: `kubectl -n messenger-mcp logs deploy/messenger-mcp | grep -E 'level=(WARN|ERROR)'`
- Monitoring: Uptime Kuma "Messenger MCP (in-cluster)" checks `/healthz` for
  `messenger_connected=true encrypted_connected=true logged_in=true vision_ok=true`, so it alerts when
  Facebook expires the cookie login (POST fresh cookies to `/login`), not just when the pod
  dies. `vision_ok` turns false after 5 image-description calls fail in a row (e.g. the
  Anthropic credit ran out); after fixing it, re-describe with `messenger-mcp requeue-media
  --missing-descriptions` (`scripts/setup_uptime_kuma.py`).
- Facebook checkpoint or expired cookies: `login_error` in `GET /login`. Clear the
  checkpoint in a browser, then POST fresh cookies.
- Re-describe old images after adding an API key:
  `kubectl -n messenger-mcp exec deploy/messenger-mcp -- messenger-mcp requeue-media --missing-descriptions`
- Messages missing from normal (unencrypted) chats: fetch a period again with
  `kubectl -n messenger-mcp exec deploy/messenger-mcp -- messenger-mcp refill-history --since 2026-12-22`.
  `/healthz` only shows that the sockets are up: from 22 to 28 December 2026 it was green while
  normal chats weren't arriving, because Meta had changed how it delivers them. The fix is
  usually a newer mautrix-meta.
- Rotating the URL secret: same as whatsapp-mcp (new value in `kv/caddy/config`, force VSO
  resync, restart Caddy, update connectors).
