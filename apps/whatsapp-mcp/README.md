# whatsapp-mcp

Archive of all WhatsApp chats served as an MCP server for Claude (Desktop, claude.ai,
iOS) and ChatGPT. Source and full docs: [stevegore/whatsapp-mcp](https://github.com/stevegore/whatsapp-mcp).

- **What it does:** links to WhatsApp as a companion device (whatsmeow), stores every
  message, edit (all versions) and deletion (content kept) in Postgres, downloads
  images/documents to the PVC, OCRs them (tesseract / pdftotext), and optionally asks
  Claude to describe images. MCP tools: `search`, `search_media`, `fetch`, `read_chat`,
  `list_chats`, `list_deleted`, `list_edited`, `get_media`, `archive_status`.
- **Image:** `syd.ocir.io/sdajdczqv0qo/whatsapp-mcp` (linux/arm64), built and tag-bumped
  here by the app repo's `build-deploy.yml`.
- **Database:** `whatsapp-mcp` role + database on pg-shared (`apps/databases` consumer).
  whatsmeow's session keys (`whatsmeow_*` tables) live there too, so the database **is**
  a credential for the WhatsApp account. Keep it that way: pg-shared backups go to
  private object storage.
- **Exposure:** Caddy serves `whatsapp.stevegore.au` and proxies only
  `/{$WHATSAPP_MCP_PATH_SECRET}/*` (404 otherwise); the secret is
  `kv/caddy/config → whatsapp_mcp_path_secret`. Connector URL:
  `https://whatsapp.stevegore.au/<secret>/mcp`. Treat it as a credential: anyone with it
  can read every chat.
- **Single replica, Recreate:** one WhatsApp connection per session (see `values.yaml`).

## Bootstrap (once)

```bash
# 1. Vault: config + DB password (username must match the consumer name)
vault kv put kv/whatsapp-mcp/config \
  username=whatsapp-mcp password="$(openssl rand -hex 24)" \
  ANTHROPIC_API_KEY=sk-ant-...        # optional: enables image descriptions
vault kv patch kv/caddy/config whatsapp_mcp_path_secret="$(openssl rand -hex 24)"

# 2. Vault policy + add the namespace to the shared VSO role (vault.md → Roles)
vault policy write whatsapp-mcp - <<EOF
path "kv/data/whatsapp-mcp/*" { capabilities = ["read"] }
EOF
vault write auth/kubernetes/role/vault-secrets-operator \
  bound_service_account_names=vault-secrets-operator-controller-manager,default \
  bound_service_account_namespaces=<existing list>,whatsapp-mcp \
  policies=<existing list>,whatsapp-mcp ttl=1h
# (databases ns reads the same path to create the role — the shared role covers it)

# 3. After the namespace first syncs: OCIR pull secret
kubectl -n whatsapp-mcp create secret docker-registry ocir-creds \
  --docker-server=syd.ocir.io \
  --docker-username="$(vault kv get -field=username kv/oci/ocir)" \
  --docker-password="$(vault kv get -field=auth_token kv/oci/ocir)"

# 4. Restart Caddy so it picks up the new env var
kubectl -n caddy rollout restart deploy/caddy
```

## Pairing (first run, or after "LOGGED OUT" in the logs)

Open `https://whatsapp.stevegore.au/<secret>/pair` and scan the QR with WhatsApp →
Settings → Linked devices → Link a device (refresh if it expires, ~20 s). Or watch
`kubectl -n whatsapp-mcp logs deploy/whatsapp-mcp -f`, which prints the QR too.
History sync starts straight after; progress shows as `history sync chunk stored` lines
and in the `archive_status` tool. Keep the phone online and on Wi-Fi for the first hour.

## Claude / ChatGPT hookup

```bash
echo "https://whatsapp.stevegore.au/$(vault kv get -field=whatsapp_mcp_path_secret kv/caddy/config)/mcp"
```

- Claude: Settings → Connectors → Add custom connector → paste the URL (syncs to iOS).
- ChatGPT: turn on Developer mode (Settings → Apps / Connectors → Advanced), then create a
  connector with the URL and no authentication.
  The tools are named `search` and `fetch` so ChatGPT's search-style flows pick them up.

## Operations

- Health: `kubectl -n whatsapp-mcp logs deploy/whatsapp-mcp | grep -E 'level=(WARN|ERROR)'`
- Monitoring: Uptime Kuma "WhatsApp MCP (in-cluster)" checks `/healthz` for
  `whatsapp_connected=true logged_in=true vision_ok=true`, so it also alerts when the device is logged
  out and needs re-pairing. `vision_ok` turns false after 5 image-description calls fail in a row (e.g. the
  Anthropic credit ran out); after fixing it, re-describe with `whatsapp-mcp requeue-media
  --missing-descriptions` (`scripts/setup_uptime_kuma.py`).
- Re-describe old images after adding an API key:
  `kubectl -n whatsapp-mcp exec deploy/whatsapp-mcp -- whatsapp-mcp requeue-media --missing-descriptions`
- Rotating the URL secret: same as garmin-mcp (new value in `kv/caddy/config`, force VSO
  resync, restart Caddy, update connectors).
