# SSH Hosts

## Local Network

| Host                   | Description          |
| ---------------------- | -------------------- |
| pico                    | Mac SSH alias → Tailscale `100.98.212.71` |
| pico.local             | Pico (192.168.4.120) |
| `nuc`                  | Windows NUC (192.168.4.89), RDP only (3389). Tailscale `100.104.220.2` / `nuc.chipmunk-fir.ts.net`, node key expires 2027-06-23 unless key expiry is disabled |
| `raspberrypi` / `pi@raspberrypi.local` | Raspberry Pi 3B+ (192.168.4.61), deCONZ Zigbee gateway, key auth via `~/.ssh/raspberrypi_ed25519` — see details below |

## Cloud / Remote Servers

| Host                  | Notes                                                                                              |
| --------------------- | -------------------------------------------------------------------------------------------------- |
| OKE cluster `homelab` | `KUBECONFIG=~/.kube/oke-homelab.config kubectl get nodes` (home-IP only; details in oracle-cloud.md) |

---

## Server Details

### pico (192.168.4.120 / 10.20.30.1)

**Hardware:** ASRock B550M-ITX/ac (Mini-ITX desktop), AMD Ryzen 5 5600G (6c/12t, integrated Radeon), 30 GB RAM
**OS:** Ubuntu 26.04.1 LTS (kernel 7.0.0-38-generic), x86-64
**Storage:**
- `/` — 456 GB LVM (`/dev/mapper/ubuntu--vg-ubuntu--lv`), ~88% full
- `/media/m2` — 3.6 TB NVMe, ~78% used

**Purpose:** Home server running Home Assistant and Docker services

**GitHub checkout:** `~/code/infra` tracks this repository over HTTPS. Git
credentials come from `gh auth git-credential` in `~/.gitconfig`; pico has no
GitHub-authorized SSH key, so do not change `origin` back to a
`git@github.com:...` URL without registering one first.

**Key Services:**

- **Home Assistant** — **HA Container** via `docker compose` (migrated from Supervised 2026-08-01)
  - Stack: `/opt/ha-container` (`homeassistant-app`, `homeassistant-db`, `homeassistant-matter`)
  - Config: `/opt/ha-container/config/`
  - DB: own MariaDB 13 container on `127.0.0.1:3307` (data in `/opt/ha-container/dbdata`)
  - External access: `hass2.stevegore.au` (Cloudflare Tunnel, direct) and `hass.stevegore.au` (via Tailscale egress in OKE → Caddy → pico:8123)
  - `trusted_proxies` includes `10.0.0.0/8` (covers OKE pod CIDR) and `100.64.0.0/10` (Tailscale) so Caddy pods are trusted for X-Forwarded-For
  - Custom components: `tuya_local`, `eero` (new), `eero_tracker` (legacy — kept for now, `interval_seconds: 30` set to avoid scan overrun)
  - No Supervisor, no add-ons. Core upgrades are an image tag bump. See [`home-assistant.md`](home-assistant.md).
- **Tailscale** — `tailscaled.service`
  - Tailnet IP: `100.98.212.71` (also `fd7a:115c:a1e0::f039:d447`), MagicDNS `pico.chipmunk-fir.ts.net`
  - Hostname in admin: `pico`
  - `--accept-routes` enabled (receives `10.0.1.0/24` OCI subnet route from `oke-connector` for MySQL HeatWave access)
  - Subnet routes: `192.168.4.0/24` can be advertised if OKE ever needs to reach home LAN devices (not currently required)
  - **Exit node:** set up by [`scripts/setup-pico-network.sh`](scripts/setup-pico-network.sh) (forwarding, IPv6
    FORWARD firewall, `--advertise-exit-node`). Approve it once per device in the admin console:
    Machines → pico → Edit route settings → Use as exit node.
  - **Node key expiry: disabled** (since 2026-11-20; admin console → Machines → pico). If
    pico is ever re-registered as a new device, disable it again on the new one.
    On 2026-11-20 at 12:40 the key expired: tailscaled logged `netmap expiry timer triggered`
    → `Switching ipn state Running -> NeedsLogin` and zeroed its private key. pico dropped
    off the tailnet, so OKE Caddy's `ts-pico-*` egress proxies returned 502s/timeouts for
    every pico service — ~24 Uptime Kuma monitors (Plex, Immich, HA via Caddy, Portainer,
    *arrs, ping/SSH, …) went DOWN at once. Outage ran until ~13:35, when pico was re-authed.
    Tell-tale: OKE-hosted monitors and `hass2` (Cloudflare Tunnel) stay green while every
    Caddy→pico route fails; `tailscale status` on pico prints `Logged out.` and the journal
    repeats `no private key`. The `10.0.1.0/24` route is lost too, so the hourly
    `vw-mysql-to-sqlite` sync fails for the duration.

    Fix (sudo needs a password, so run it interactively), then open the printed login URL:
    ```bash
    ssh -t pico.local sudo tailscale up --accept-routes --advertise-exit-node
    ```
    Re-auth keeps the same device, so no route re-approval is needed. `AdvertiseRoutes` in
    `tailscale debug prefs` should hold only the exit node routes, `0.0.0.0/0` and `::/0`.
  - **Known fault: MagicDNS dies host-wide, intermittently.** NetworkManager is set
    `dns=default` + `rc-manager=file`, and `/etc/resolv.conf` is a symlink into
    systemd-resolved's runtime dir — so NM follows the symlink and overwrites
    `/run/systemd/resolve/stub-resolv.conf` with the router (`192.168.4.1`). That
    cuts out systemd-resolved, which is where tailscaled installs the split-DNS
    route for `chipmunk-fir.ts.net`. Public DNS keeps working, so it presents as
    "only tailnet names are broken" — every `*-pico` / `vault-oke` / `macbook`
    lookup fails with `no such host on 192.168.4.1:53`. Observed 2026-07-31 and
    again 2026-08-01 immediately after a tailscaled DNS reconfig, and on
    2026-08-02 after the device renames triggered another reconfig.

    Diagnose: `head -3 /run/systemd/resolve/stub-resolv.conf` — should be
    `nameserver 127.0.0.53`; if it says "Generated by NetworkManager", this is it.

    Fix (needs root; NM must stop managing resolv.conf):
    ```bash
    sudo tee /etc/NetworkManager/conf.d/99-dns-systemd-resolved.conf >/dev/null <<'EOF'
    [main]
    dns=systemd-resolved
    rc-manager=unmanaged
    EOF
    sudo systemctl reload NetworkManager
    sudo systemctl restart systemd-resolved
    sudo systemctl restart tailscaled   # re-pushes the split-DNS route into resolved
    ```
    Roll back by deleting that drop-in and repeating the three restarts.

    `scripts/vault-token-sync.sh` no longer depends on any of this — it resolves
    through `tailscale ip -4` instead — but everything else on pico still does.
- **Cloudflare Tunnel** — `cloudflared.service`, exposes HA at `hass2.stevegore.au`. Package from Cloudflare's apt repo, auto-updated by unattended-upgrades (see [`AUTO_UPDATES.md`](AUTO_UPDATES.md) §4)
- **Docker services** — managed via Portainer (`port.stevegore.au`)
- **Stats Server** — Python HTTP server (systemd `stats-server.service`)
  - Port: 8001 (HTTP)
  - Endpoints:
    - `/` — HTML dashboard with real-time resource metrics (pico disk, memory, CPU)
    - `/api/stats` — JSON API returning pico + OKE cluster stats
  - Public access: `https://stats.stevegore.au` (via Caddy reverse proxy)
  - Dashboard integration: embedded as iframe widget in `https://homepage.stevegore.au`
  - Deployment: `~/code/infra/scripts/stats-server.py` + systemd service
  - See `scripts/STATS_SERVER.md` for setup and troubleshooting
- **Plex WAN block** — `plex-wan-block.service` (root, `/usr/local/sbin/plex-wan-block`). Drops TCP
  32400/3005/8324/32469 arriving on `enp3s0` from outside `192.168.0.0/16` (IPv4 in `DOCKER-USER`, IPv6
  in `INPUT` with the LAN /64, link-local and ULA allowed). `PartOf=docker.service`, so it reapplies after
  every Docker restart. `plex-wan-block status` shows the rules. Added after
  [the Plex compromise](pico/plex/INCIDENT-2026-10-27.md).
- **Load watch** — `pico-load-watch.timer` runs every 5 min. It sends a Pushover alert (priority 1) when the
  15-min load is > 6, repeats every 6 h while it stays high, and sends one on recovery. The alert lists the
  top processes with their container names.
  - Both are installed by `sudo ~/code/infra/scripts/install-pico-guards.sh`. Re-run it after editing
    `plex-wan-block.sh`, because the unit runs a root-owned copy.

**Network:**

| Interface  | Address                                       | DNS                         |
| ---------- | --------------------------------------------- | --------------------------- |
| enp3s0     | 192.168.4.120                                 | 192.168.4.1 (router)        |
| tailscale0 | 100.98.212.71 / fd7a:115c:a1e0::f039:d447     | 100.100.100.100 (MagicDNS)  |

**Resource Usage (current):**

| Resource | Total | Used | Available | % Used |
|----------|-------|------|-----------|--------|
| RAM | 30 GB | 9.7 GB | 21 GB available | 32% |
| CPU | 12 cores | varies | idle most of time | <20% sustained |
| `/` root | 456 GB | 382 GB | 54 GB | **88%** |
| `/media/m2` NVMe | 3.6 TB | 2.7 TB | 796 GB | 78% |

**Storage Alert:** Root filesystem at 88% — prepare cleanup before the 26.04
release upgrade; see [`pico/UPGRADE-26.04.md`](pico/UPGRADE-26.04.md):
- Docker images: `docker image prune`
- Unused volumes: `docker volume prune`
- Duplicati backups: check `/var/lib/docker/volumes/` size
- Home Assistant: recorder DB is MariaDB at `/opt/ha-container/dbdata` (~316 MB). Also
  `/usr/share/hassio/homeassistant/home-assistant_v2.db.corrupt.2024-09-21…` — a **714 MB
  orphaned corrupt DB** from 2024, safe to delete
- Old Supervised install `/usr/share/hassio` — kept for rollback since 2026-08-01, can go once confident

**Monitoring & Observability:**

| Component | Purpose | Access | Status |
|-----------|---------|--------|--------|
| Stats Server | Real-time resource metrics (disk, memory, CPU, OKE cluster) | `https://stats.stevegore.au` | ✅ Running on pico:8001 |
| Homepage Dashboard | Live stats widget (embedded iframe) | `https://homepage.stevegore.au` | ✅ Integrated via Caddy |
| Uptime Kuma | Service health monitoring | `https://uptime.stevegore.au` | ✅ OKE cluster |
| Home Assistant | Smart home platform + history | `https://hass.stevegore.au` | ✅ pico:8123 |

**Stats Server Details:**
- Deployed as: systemd service (`stats-server.service`) on pico
- Port: 8001 (HTTP)
- Metrics provided:
  - **Pico**: root disk (`/`), media disk (`/media/m2`), RAM, CPU cores
  - **OKE cluster**: node status, capacity (OCPU/GB), version
- JSON endpoint: `/api/stats` (for API integrations)
- HTML dashboard: `/` (styled with color-coded resource alerts)
- Color coding: ⚠️ orange >70%, 🔴 red >85%
- Refresh: real-time (no caching, queries on each request)
- Public access: via Caddy reverse proxy at `https://stats.stevegore.au`

**OCI CLI & Kubeconfig Setup (on pico):**
- **OCI CLI**: installed via pipx (available at `~/.local/bin/oci`)
- **OCI credentials**: copied from local machine (`~/.oci/config`, `~/oci.pem`)
- **Kubeconfig**: generated via `oci ce cluster create-kubeconfig` command
- **Kubectl wrapper**: custom shell script (`~/code/infra/scripts/kubectl-wrapper.sh`) that provides PATH for oci credential plugin
- **Setup**: automated via `bash ~/code/infra/scripts/setup-pico-stats.sh`

See `scripts/STATS_SERVER.md` for detailed setup and troubleshooting.

---

---

### raspberrypi (192.168.4.61)

**Purpose:** Zigbee gateway only — deCONZ + ConBee II for the light switches. It stays on the Pi because pico is out of range of the Zigbee mesh. Build, update and recovery runbook: [`raspberrypi/README.md`](raspberrypi/README.md).
**Hardware:** Raspberry Pi 3 Model B Plus Rev 1.3, 1 GB RAM
**OS:** Raspberry Pi OS Lite 64-bit (Debian 13 trixie), kernel 6.18 `rpt-rpi-v8`, rebuilt 2026-11-06. No desktop.
**Storage:** `/` — new 64 GB microSD (rebuilt 2026-11-06), ~5% used. The old 128 GB SanDisk consumer card (`SH128`, 10/2020, Buster + deCONZ 2.12.06) is kept as a rollback; `deconz.service` was **disabled** on it before shutdown, so re-enable it (`sudo systemctl enable --now deconz deconz-update`) if you ever boot it. Full steps: *Rollback* in [`raspberrypi/README.md`](raspberrypi/README.md#rollback).
**Phoscon (deCONZ web UI):** `http://192.168.4.61:8080` (or `http://raspberrypi.local:8080`), LAN only, existing Phoscon password.
**Network:** wired only (`eth0`). Imager joined Wi-Fi too (`192.168.4.43`); the radio is now off (`nmcli radio wifi off`, persists), which also keeps 2.4 GHz Wi-Fi off the Zigbee band (channel 15).

**Access:**
- SSH alias: `ssh raspberrypi` (or `ssh pi@raspberrypi.local`), from `~/.ssh/config`
- Auth: ed25519 key `~/.ssh/raspberrypi_ed25519` only. Password SSH login is **off** (`PasswordAuthentication no`).
- `pi` has passwordless `sudo` via `/etc/sudoers.d/010_pi-nopasswd` (current Pi OS images don't ship it). The `pi` password set in Imager belongs in Vaultwarden; `pi.creds` holds the old Buster password and can be deleted.

**Running (checked 2026-11-06):**

| Service | Version | Port(s) | Notes |
| --- | --- | --- | --- |
| deCONZ (container `deconz`) | 2.33.2, ConBee II firmware `0x26780700` (flashed 2026-11-06; see README *ConBee II firmware*) | `:8080` REST/Phoscon, `:443` websocket | `raspberrypi/deconz/compose.yaml`, data in `/opt/deconz/data`. ConBee II at `/dev/serial/by-id/usb-dresden_elektronik_ingenieurtechnik_GmbH_ConBee_II_DE2131647-if00` (USB, not the GPIO UART). 12 devices / 11 sensors. Home Assistant's `deconz` integration (bridge `00212EFFFF05015F`, which HA stores as `00212E05015F`) points at `192.168.4.61:8080` |
| Docker CE | 29.9.3 | — | Docker's Debian repo |
| `sshd` | OpenSSH 10.0p2 | `:22` | Key only |

**Updates and monitoring:**
- OS, Raspberry Pi firmware and Docker: unattended-upgrades, upgrade window 04:00–04:20, automatic reboot 04:30 when needed.
- deCONZ: Renovate bumps the pinned digest after a 7-day soak; `deconz-gitops.timer` applies `main` within 5 minutes.
- `deconz-heartbeat.timer` pushes to Uptime Kuma's **deCONZ (raspberrypi)** push monitor every minute (down if the API or ConBee drops). Failures of `deconz-gitops` or `apt-daily-upgrade` also mark it down → Pushover.

**Gone with the rebuild:** Pi-hole (on 2026-10-28 it answered 422 queries all day, none from a LAN client), lighttpd, dnsmasq, RealVNC, the desktop.

**Known quirk:** during the 2026-11-06 bootstrap the Pi rebooted once by itself under load (apt + image pull + restore on 1 GB). The journal from before the reboot was not kept, so the cause is unconfirmed. The likeliest is systemd's 1-minute hardware watchdog (`bcm2835-wdt`); `vcgencmd get_throttled` also shows a past soft temperature-limit event (`0x80000`). If it recurs outside heavy work, look at power and cooling first.

---

### OKE Cluster `homelab`

**KUBECONFIG:** `~/.kube/oke-homelab.config`  
**Access:** `export KUBECONFIG=~/.kube/oke-homelab.config` (or set per-command)  
**Nodes:** 2× ARM workers across 2 fault domains (AD-1 FD-1, AD-1 FD-2)  
**NLB public IP:** `dig +short stevegore.au` (reserved, survives NLB recreation, defined in `terraform/nlb.tf`)

**Namespaces and key workloads:**

| Namespace          | Workload                        | Notes                                      |
| ------------------ | ------------------------------- | ------------------------------------------ |
| caddy              | Caddy (2 replicas)              | NLB → Caddy; DNS-01 ACME via Cloudflare; certmagic-s3 on OCI Object Storage. Stateless auth (Authentik forward_auth) so HA across both fault domains (see dns.md). |
| authentik          | Authentik IdP                   | GitHub-federated SSO + domain-level forward-auth outpost for `*.stevegore.au`; Postgres on `pg-shared`, no Redis (2026.5 is Postgres-backed). `auth.stevegore.au` |
| cloudnative-pg     | CloudNativePG operator          | Cluster-wide Postgres operator (CRDs + controller); apps declare Cluster/Database CRs |
| databases          | `pg-shared` Postgres (CNPG)     | Shared PG16 instance on 50 GB `oci-bv`; WAL backups to OCI Object Storage; hosts the `authentik` DB |
| argocd             | ArgoCD                          | `--insecure` mode (Caddy terminates TLS); Git source: `stevegore/infra` |
| vault              | HashiCorp Vault                 | OCI KMS auto-unseal; VSO syncs secrets to k8s |
| vault-secrets-operator | VSO                        | Syncs Vault secrets → k8s Secrets          |
| metrics-server     | metrics-server                  | `kubectl top` / HPA metrics (`--kubelet-insecure-tls`) |
| vaultwarden        | Vaultwarden 1.37.4              | Primary at `bw.stevegore.au`; MySQL HeatWave Free backend (`/data` is `emptyDir`) |
| homepage           | Homepage dashboard              | Gated by Authentik forward-auth            |
| tailscale          | Tailscale operator              | Manages Egress Service for pico reachability |
| garmin-mcp         | Garmin MCP server               | Garmin Connect data for Claude (remote MCP connector); secret-path URL via Caddy at `garmin.stevegore.au`; tokens on `oci-bv` PVC (see `apps/garmin-mcp/README.md`) |

**Useful commands:**

```bash
export KUBECONFIG=~/.kube/oke-homelab.config
kubectl get nodes
kubectl get pods -A
kubectl get pods -n caddy
kubectl logs -n caddy -l app.kubernetes.io/name=caddy -f
# Force VSO secret resync:
kubectl annotate -n caddy vaultstaticsecret caddy-config \
  vault.hashicorp.com/requestID=$(date +%s) --overwrite
```
