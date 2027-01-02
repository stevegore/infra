# Portainer Configuration on pico

**Endpoint:** pico-docker (Local Docker Engine)  
**Docker Version:** 29.0.1  
**Portainer Version:** portainer-ee 2.45.2<br>
**Portainer Compose:** `pico/portainer/compose.yaml` (host network mode; deployed directly on pico)<br>
**Total Containers:** 31<br>
**Total Volumes:** 48  
**Total Images:** 114  
**Total Stacks:** 14 (all git-backed from `pico/` in this repo)<br>
**System CPU:** 12 cores  
**System Memory:** ~31 GB

> **Stacks are git-backed.** Every stack is defined by `pico/<name>/compose.yaml`
> in this repo, not by the Portainer file editor. Portainer polls the repo every
> 5 minutes and redeploys. **Edit the compose file and push — do not edit the
> stack in the Portainer UI**, or the next poll reverts you. Image versions are
> bumped automatically by Renovate. See [`AUTO_UPDATES.md`](AUTO_UPDATES.md).
>
> **Portainer itself is the exception:** it cannot safely use its own Git polling
> to replace its control-plane container. `pico/portainer/compose.yaml` is
> deployed by the `portainer-auto-update` timer instead (backup-first, refuses
> downgrades, pages on failure) — see *Portainer itself* in
> [`AUTO_UPDATES.md`](AUTO_UPDATES.md).
>
> **Deploy it only from `pico/portainer/compose.yaml`.** A stale copy pinning
> 2.33.6 was still sitting in `/opt/portainer/docker-compose.yml` — the
> pre-2026-08-01 deploy location — and running `docker compose up -d` there on
> 2026-09-05 downgraded the control plane against a 2.39.x database. Portainer
> crash-looped on `The database schema version does not align with the server
> version` and the UI returned 502 until it was redeployed at 2.39.7. Nothing
> was lost: Portainer fails closed at the schema check rather than migrating
> backwards. That file is now renamed to `docker-compose.yml.superseded-20260905`
> with a README pointing here, so the old path errors instead of deploying.
>
> **Last control-plane upgrade:** 2.33.6 → 2.39.5 LTS on 2026-08-01. The
> database migration completed cleanly, the instance ID and `pico-docker`
> endpoint were preserved, and all 14 stack names/statuses matched the
> pre-upgrade inventory. Both Portainer Uptime Kuma monitors returned to green.
>
> **Version drift corrected 2026-09-05:** the host had been moved to 2.39.7
> out of band while this repo still pinned 2.39.5, so a deploy from the tracked
> compose file would have *downgraded* the binary against an already-migrated
> `portainer_data`. `pico/portainer/compose.yaml` was pinned to 2.39.7 by tag
> and digest to match the running image.
>
> **The drift had a cause: Portainer EE auto-patches itself.**
> `AutoPatchSettings` was `{Enabled: true, PatchCron: "0 4 * * *"}` — a daily
> 04:00 in-place upgrade that never touches git. **Disabled 2026-09-28**; the
> reconciler timer is now the only writer. That setting is almost certainly the
> unrecorded 2.39.5 -> 2.39.7 move.
> Two writers to one database with no shared record is what turned an ordinary
> `docker compose up -d` into an outage.
> If the pin and the host ever disagree again, check it has not been re-enabled:
>
> ```bash
> curl -s http://pico.local:9000/api/settings \
>   -H "X-API-Key: $(cat ~/code/infra/portainer.token)" \
>   | python3 -c 'import sys,json;print(json.load(sys.stdin)["AutoPatchSettings"])'
> ```
>
> **Moved to STS 2026-09-05: 2.39.7 -> 2.45.0.** Renovate had proposed this
> since 2026-08-01 (PR #45) and `renovate.json` held all Portainer updates for
> manual review at the time. 2.39.x was the LTS train and 2.43/2.44/2.45 the STS train, so
> the six-minor gap was a train jump, not neglect. Procedure followed: cold
> `portainer_data` backup to
> `/opt/portainer/backups/portainer_data-2.39.7-pre-2.45.0-20260905.tar.gz`
> (25M, gzip- and content-verified), then `docker compose up -d` from
> `pico/portainer/compose.yaml`. The migrator logged `DB migrated
> to_version=2.45.0`; InstanceID `6fea906c-7c38-42d1-bc12-06124ea2b264` and the
> `pico-docker` endpoint were preserved, and all 14 stacks kept their IDs
> (66-80) and statuses. Note the API reports `VersionSupport: LTS` for 2.45.0.
>
> **First automated upgrade 2026-09-28: 2.45.0 -> 2.45.1**, by
> `scripts/portainer-auto-update.sh` (run by hand to supervise it). Pull, cold backup
> (`/opt/portainer/backups/portainer_data-2.45.0-pre-2.45.1-20260928-185655.tar.gz`),
> redeploy and health gate took 15s; `DB migrated to_version=2.45.1`, same
> InstanceID, all 14 stacks unchanged.
>
> **The timer was not actually installed until 2026-10-23.** The 2026-09-28
> run was manual and `install-portainer-auto-update.sh` (needs sudo) was never
> run, so Renovate's 2.45.2 bump merged on 2026-10-22 and sat undeployed. Once
> installed, the first timer-driven run did 2.45.1 -> 2.45.2 (backup
> `portainer_data-2.45.1-pre-2.45.2-20261023-155414.tar.gz`, 1 endpoint, 14
> stacks). If Portainer lags the pin, check
> `systemctl list-timers portainer-auto-update.timer` first.
>
> **This repo is public.** The compose snippets below use `${VAR}` for every
> credential; the real values live in each stack's Portainer Env, never in git.
> Anything shown as `<REDACTED>` belongs to a decommissioned stack and should be
> treated as compromised — it was committed in plaintext before 2026-07-31 and
> is still recoverable from git history.
>
> **Timezone convention.** Do **not** bind `/etc/timezone`. Ubuntu 26.04's
> `tzdata` stopped shipping that file, so the 2026-09-04 release upgrade deleted
> it, Docker recreated the path as an empty *directory*, and all seven services
> binding it died with exit 127 — a directory cannot be bind-mounted onto a file.
>
> Which replacement is correct depends on whether the **image** ships zoneinfo:
>
> - **Ships zoneinfo** (`huginn`, `nuraspace`, `goldenboards` — verified): set
>   `TZ=Australia/Sydney`. It resolves, and it is what applications read.
> - **Ships no zoneinfo** (`portainer-ee` — verified by exporting the image):
>   set **no** `TZ` and bind `/etc/localtime` read-only. A named zone the image
>   cannot resolve falls back to UTC *and takes precedence over the bind*, so
>   setting `TZ` actively breaks it. Portainer had `TZ=Australia/Sydney` set and
>   was timestamping in UTC for exactly this reason — fixed 2026-09-05.
> - **Dormant stacks** (`gymbooking2`, `stravakeeper` — both migrated to OKE,
>   neither image still on pico): bind `/etc/localtime` read-only and set no
>   `TZ`. Their zoneinfo cannot be checked, so this keeps behaviour identical
>   to the old two-bind setup, minus the broken bind.
>
> A POSIX `TZ` string (`AEST-10AEDT,M10.1.0,M4.1.0/3`) also works without
> zoneinfo, but hardcodes the DST rules; the bind follows the host instead.

---

## API Access

**Token file:** `~/code/infra/portainer.token`  
**Endpoint ID:** `1` (pico-docker)  
**Base URL:** `http://pico.local:9000/api`

> **Stack IDs are not stable.** The 2.33.6 → 2.39.5 upgrade on 2026-08-01
> renumbered every stack (they now run 66–80; every ID recorded here before
> 2026-08-08 was a pre-upgrade value). Resolve a stack by **name**:
>
> ```bash
> curl -s http://pico.local:9000/api/stacks \
>   -H "X-API-Key: $(cat ~/code/infra/portainer.token)" \
>   | python3 -c "import sys,json;print({s['Name']:s['Id'] for s in json.load(sys.stdin)})"
> ```

```bash
# Authenticate all requests with:
-H "X-API-Key: $(cat ~/code/infra/portainer.token)"

# Example — list containers:
curl -s http://pico.local:9000/api/endpoints/1/docker/containers/json \
  -H "X-API-Key: $(cat ~/code/infra/portainer.token)"

# Example — exec a command in a container:
EXEC_ID=$(curl -s -X POST http://pico.local:9000/api/endpoints/1/docker/containers/<name>/exec \
  -H "X-API-Key: $(cat ~/code/infra/portainer.token)" \
  -H "Content-Type: application/json" \
  -d '{"AttachStdout":true,"AttachStderr":true,"Cmd":["sh","-c","<command>"]}' \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['Id'])")
curl -s -X POST http://pico.local:9000/api/endpoints/1/docker/exec/$EXEC_ID/start \
  -H "X-API-Key: $(cat ~/code/infra/portainer.token)" \
  -H "Content-Type: application/json" \
  -d '{"Detach":false}' | cat
```

---

## Table of Contents

### Stacks

1. [transmission](#transmission) - OpenVPN-based torrent downloader  
2. [sonarrradarrjackett](#sonarrradarrjackett) - Media automation (TV/Movies/Indexers)  
3. [plex](#plex) - Media server  
4. [owncloud](#owncloud) - Cloud storage (stopped)  
5. [stevegore-au](#stevegore-au) - Web terminal (**removed 2026-08-01** — runs only on OKE now)  
6. [photoprism](#photoprism) - Photo management with AI (**decommissioned** — superseded by Immich)  
7. [huggin](#huggin) - Task automation  
8. [nuraspace2](#nuraspace2) - NuraSpace application  
9. [pdf](#pdf) - Stirling PDF document processor  
10. [gymmaster-rest](#gymmaster-rest) - Gym booking system (**migrated to OKE 2026-07-05**)  
11. [goldenboards](#goldenboards) - Golden Boards application  
12. [stravakeeper](#stravakeeper) - Strava data keeper (**migrated to OKE 2026-06-06**)  
13. [transmission-wg](#transmission-wg) - WireGuard-based torrent (stopped)  
14. [stravabot-rs](#stravabot-rs) - Strava bot in Rust  
15. [immich](#immich) - Photo management (Portainer-managed)  
16. [icloudpd](#icloudpd) - iCloud photo downloader  
17. [homepage](#homepage) - Application dashboard (Portainer-managed)  
18. [uptime-kuma](#uptime-kuma) - Uptime/status monitoring (**migrated to OKE** — see [`apps/uptime-kuma/README.md`](apps/uptime-kuma/README.md))  
19. [ig-gallery](#ig-gallery) - Static Instagram collection grid (nginx)

### Standalone Containers

1. [Portainer](#portainer) - Container management UI  
2. [Home Assistant](#home-assistant) - Smart home automation (**HA Container**, `docker compose` at `/opt/ha-container`)  
3. [Bitwarden (Vaultwarden)](#bitwarden-vaultwarden) - Password manager  
4. [Duplicati](#duplicati) - Backup and disaster recovery

### Reference

1. [Networks](#networks) - Docker network topology  
2. [Named Volumes](#named-volumes) - Persistent storage inventory  
3. [Ports in Use](#ports-in-use) - Port allocation map  
4. [Container Health Status](#container-health-status) - Healthcheck summary  
5. [Bind Mount Paths](#bind-mount-paths) - Host filesystem mappings  
6. [Custom-Built Images](#custom-built-images) - Locally built containers

---

## Active Stacks

### transmission

**Status:** Running (healthy)  
**Stack ID:** 80 (git-backed from this repo, `pico/transmission/compose.yaml`)  
**Project Path:** `/data/compose/80`  
**Compose Version:** v6  
**Last Updated:** 2026-08-08  
**Created:** 2021-06-14

**Containers:**

| Container                         | Image                                  | Status               |
| --------------------------------- | -------------------------------------- | -------------------- |
| transmission-transmission-1       | haugene/transmission-openvpn:5.5       | Up (healthy)         |
| transmission-transmission-proxy-1 | haugene/transmission-openvpn-proxy:5.5 | Up                   |

**Docker Compose:**

```yaml
version: "3.3"
services:
  transmission:
    restart: unless-stopped
    cap_add:
      - NET_ADMIN
    volumes:
      - "/var/lib/transmission/:/data"
      - "transmission-config:/config"
    environment:
      - OPENVPN_PROVIDER=WINDSCRIBE
      - OPENVPN_CONFIG=Sydney-Squidney-udp
      - OPENVPN_USERNAME=${OPENVPN_USERNAME}
      - OPENVPN_PASSWORD=${OPENVPN_PASSWORD}
      - LOCAL_NETWORK=10.20.30.0/24
      - TRANSMISSION_DOWNLOAD_QUEUE_SIZE=50
    logging:
      driver: json-file
      options:
        max-size: 10m
    networks:
      - transmission
    image: haugene/transmission-openvpn:5.5
    sysctls:
      - "net.ipv6.conf.all.disable_ipv6=0"
    security_opt:
      - seccomp:unconfined
  transmission-proxy:
    image: haugene/transmission-openvpn-proxy:5.5
    restart: unless-stopped
    networks:
      - transmission
    ports:
      - "9092:8080"

networks:
  transmission:
    external: true
    name: transmission_net

volumes:
  transmission-config:
```

**Purpose:** BitTorrent client with Windscribe VPN integration (Sydney node). The proxy container provides an nginx reverse proxy to the Transmission web UI.  
**Ports:** 9092 -> 8080 (nginx proxy in front of the web UI)  
**Login:** `steve`, password in Vault `kv/homelab/transmission`  
**Network:** Uses external `transmission_net` bridge network, shared with sonarrradarrjackett stack  
**VPN:** Windscribe OpenVPN via Sydney-Squidney endpoint. Windscribe renames endpoints periodically and the container re-pulls [vpn-configs-contrib](https://github.com/haugene/vpn-configs-contrib) on every start, so a removed endpoint name breaks startup on the next restart (this happened 2026-08-04 when `Sydney-OperaHouse` was deleted upstream).  
**Config:** `transmission-home` (settings, torrents, resume state) lives in the `transmission-config` named volume at `/config/transmission-home`. It was migrated off the deprecated `/data/transmission-home` path on 2026-08-08; the old copy is retained at `/var/lib/transmission/transmission-home.migrated-20260808`. Note the named volume is also covered by Duplicati (which backs up `/var/lib/docker/volumes`) whereas `/var/lib/transmission` is not.  
**Health:** Transmission container has autoheal label enabled  
**Command:** `dumb-init /etc/openvpn/start.sh`

---

### sonarrradarrjackett

**Status:** Running  
**Stack ID:** 76  
**Project Path:** `/data/compose/76`  
**Compose Version:** v4  
**Last Updated:** 2026-06-03  
**Created:** 2021-10-04

**Containers:**

| Container    | Image                                      | Status     |
| ------------ | ------------------------------------------ | ---------- |
| radarr       | linuxserver/radarr:6.1.1                   | Up 1 min   |
| sonarr       | linuxserver/sonarr:4.0.17                  | Up 2 weeks |
| jackett      | linuxserver/jackett:0.24.1985              | Up 2 weeks |
| flaresolverr | ghcr.io/flaresolverr/flaresolverr:latest   | Up 2 weeks |

**Docker Compose:**

```yaml
version: '3'
services:
  radarr:
    container_name: radarr
    restart: unless-stopped
    networks:
      - transmission_net
    ports:
      - 7878:7878
    volumes:
      - radarr-config:/config
      - /var/lib/transmission:/data
      - /srv/movies:/movies
    environment:
      - TZ=Australia/Sydney
    image: linuxserver/radarr:6.1.1

  sonarr:
    container_name: sonarr
    restart: unless-stopped
    networks:
      - transmission_net
    ports:
      - 8989:8989
    volumes:
      - sonarr-config:/config
      - /var/lib/transmission:/data
      - /srv/tv:/tv
    environment:
      - TZ=Australia/Sydney
    image: linuxserver/sonarr:4.0.17

  jackett:
    container_name: jackett
    restart: unless-stopped
    networks:
      - transmission_net
    ports:
      - 9117:9117
    volumes:
      - jackett-config:/config
    environment:
      - TZ=Australia/Sydney
    image: linuxserver/jackett:0.24.1985

  flaresolverr:
    container_name: flaresolverr
    restart: unless-stopped
    networks:
      - transmission_net
    environment:
      - LOG_LEVEL=info
      - LOG_HTML=false
      - CAPTCHA_SOLVER=none
      - TZ=Australia/Sydney
    image: ghcr.io/flaresolverr/flaresolverr:latest

volumes:
  radarr-config:
  sonarr-config:
  jackett-config:

networks:
  transmission_net:
    external: true
```

**Purpose:** Media automation - Sonarr for TV shows, Radarr for movies, Jackett for torrent indexing, FlareSolverr for Cloudflare bypass  
**Jackett login:** password in Vault `kv/homelab/jackett`  
**Ports:** 7878 (Radarr), 8989 (Sonarr), 9117 (Jackett). FlareSolverr is not published  
**Network:** Uses external `transmission_net` to communicate with Transmission VPN container  
**Storage:** Radarr accesses `/srv/movies`, Sonarr accesses `/srv/tv`, both share `/var/lib/transmission` for download access  
**Volumes:** `sonarrradarrjackett_radarr-config`, `sonarrradarrjackett_sonarr-config`, `sonarrradarrjackett_jackett-config`

**Download client categories:** Radarr uses category `radarr`, Sonarr uses category `sonarr` — completed downloads land in `/var/lib/transmission/completed/<category>/`

**Jackett indexers:** 1337x, EZTV (configured but Cloudflare-blocked — see below), TPB, kickasstorrents-to, kickasstorrents-ws, YTS, TorrentGalaxy, Nyaa.si, torrentproject2  
**FlareSolverr URL:** `http://flaresolverr:8191` (configured in Jackett ServerConfig.json)

> **LimeTorrents was removed 2026-07-31** (Jackett + Sonarr) after it served six
> fake torrents carrying Windows malware — see [Fake-torrent malware incident](#fake-torrent-malware-incident-2026-07-31).
> Do not re-add it. BitSearch was also dropped from Sonarr: it had been deleted
> from Jackett at some point, so every query returned `500 Unknown indexer`.

**Radarr indexers (8):** 1337x, ETTV, TPB, kickasstorrents.to, kickasstorrents.ws, YTS, TorrentGalaxy, Nyaa.si  
**Sonarr indexers (7):** 1337x, ~~EZTV~~ (disabled 2026-08-01), TPB, kickasstorrents.to, kickasstorrents.ws, TorrentGalaxy, Nyaa.si

> **EZTV was disabled in Sonarr 2026-08-01** (indexer id 4 — `enableRss`,
> `enableAutomaticSearch` and `enableInteractiveSearch` all set to `false`; the
> indexer is retained, not deleted, so it can be re-enabled with one API call).
> See [EZTV Cloudflare lockout](#eztv-cloudflare-lockout-2026-08-01).

**Indexer hygiene (set 2026-07-31, both Sonarr and Radarr):**

| Setting | Value | Why |
| --- | --- | --- |
| `minimumSeeders` | `5` on every indexer | Fake torrents are seeded by a handful of the uploader's own hosts; real releases of anything current have hundreds. Several indexers were previously at `0`. Lower it per-indexer if an old back-catalogue grab starts failing. |
| `priority` | `10` for EZTV / TorrentGalaxy / 1337x / TPB (and YTS / ETTV in Radarr), `40` for the kickasstorrents mirrors and Nyaa.si | Every good import in the library's history came from the first group; the mirrors are where the fakes came from. |

Note that indexer edits via the API need `?forceSave=true` — otherwise Sonarr
live-tests the indexer on save and rejects the `PUT` with a 400 if the tracker
is momentarily unreachable.

#### Fake-torrent malware incident (2026-07-31)

**What happened.** Rick and Morty S09E04, E06–E10 were grabbed from **LimeTorrents**
between June and July 2026. Each "release" was a ~1.2–1.4 GB Windows PE32 binary
named `Rick.and.Morty.S09Exx.1080p.WEB.H264-SYLiX.exe` / `.scr` — padded to that
size to push it past the scan limits of most AV engines. A matching `.lnk`
dropper (invoking `%ComSpec%` with arguments) had also arrived in June 2025
disguised as `Rick.and.Morty.S08E04...mkv/`.

**What saved us.** Sonarr refuses to import files with executable extensions, so
**nothing malicious ever reached `/srv/tv`** and nothing could run on pico
(they're Windows binaries on a Linux host regardless). The failure was
*operational*, not a breach.

**The real problem.** The blocked items parked in the Sonarr queue as
`importPending` warnings and nobody looked at the queue for two months, so
Transmission kept **seeding the malware to other peers** the whole time
(ratios had reached 0.47–1.07).

**Root cause.** LimeTorrents, and only LimeTorrents. Of its nine Rick and Morty
S09 grabs: six were the malware payloads above (E04, E06–E10), two just failed to
download (E02, E03), and exactly one — the HiggsBoson `S09E06 MULTI` release —
was genuine. Every other legitimate import in the series came from EZTV,
TorrentGalaxy or 1337x/TPB. LimeTorrents' torznab feed also reported
`seeders: null`, so the `minimumSeeders` filter could never fire on it.

**Remediation applied:**

1. Malware removed from disk and from Transmission; the six queue items were
   deleted with `removeFromClient=true&blocklist=true` so the same releases can
   never be re-grabbed.
2. LimeTorrents deleted from **both** Jackett and Sonarr.
3. `minimumSeeders` / `priority` hardening in the table above.
4. `scripts/arr-malware-watchdog.sh` added (see below) so a recurrence is caught
   within the hour instead of in two months.

**How to spot a fake before grabbing.** Cross-check the advertised size against
other indexers — real releases show the same byte size (±1%) on three or four
trackers, while the fakes matched nothing else. Size sanity also works: a 22-min
1080p Rick and Morty episode is ~350–900 MB, so the 1.3 GB "releases" were
implausible on their face.

**`scripts/arr-malware-watchdog.sh`** runs hourly from steve's crontab
(`15 * * * *`, log at `~/.local/log/arr-malware-watchdog.log`). Each run it:

- purges any Sonarr/Radarr queue item whose import warnings name a dangerous
  extension — removed from the client, blocklisted, and re-searched; and
- sweeps `/var/lib/transmission/completed` with `file(1)` for PE binaries and
  LNK droppers, **including payloads renamed to `.mkv`/`.mp4`/`.avi`**, which
  Sonarr's own extension check would not catch.

Matching `arr-malware-watchdog.{service,timer}` units live alongside it if you'd
rather run it from systemd — `sudo cp` both into `/etc/systemd/system/`,
`systemctl enable --now arr-malware-watchdog.timer`, then drop the cron line.
Cron was used initially only because enabling the timer needs sudo and
`Linger=no` rules out a user-level timer.

#### EZTV Cloudflare lockout (2026-08-01)

**Symptom.** Every Jackett search touching EZTV stalled ~60s and returned
nothing: `Exception (eztv): TaskCanceledException ... HttpClient.Timeout of 60
seconds elapsing`. Six occurrences in 24h.

**The error is misleading.** The bottom frame of the stack trace is
`FlareSolverrSharp.Solvers.FlareSolverr.SendFlareSolverrRequest` — the timeout is
Jackett waiting on **FlareSolverr**, not on EZTV. FlareSolverr reaches EZTV fine,
detects `Just a moment...`, and gives up after its 55s `FlareSolverrMaxTimeout`.

**It is EZTV-specific, not a broken FlareSolverr.** Over 24h FlareSolverr solved
72 of 76 challenges; 4 of the 5 failures were `eztvx.to` and EZTV was at a **100%
failure rate (4/4)**. Every mirror in the Jackett definition — `eztvx.to`,
`eztv.wf`, `eztv.tf`, plus `eztv1.xyz` — returns `HTTP 403` with
`cf-mitigated: challenge`, so changing the Site Link does not help.

**Byparr was evaluated and rejected (2026-08-01).** `ghcr.io/thephaseless/byparr`
2.1.0, run as a throwaway container on `:8192`:

| Target | reported | HTTP | body | `cf-mitigated` |
| --- | --- | --- | --- | --- |
| `eztvx.to/home` ×4 | `ok` / "Success" | 200 | **0 bytes** | `challenge` |
| `1337x.to/home` | `ok` | 200 | real HTML | — |
| `example.com` | `ok` | 200 | real HTML | — |

Byparr reports `status: ok` on EZTV but the body is empty every time and
`cf-mitigated: challenge` persists — a **false positive**. It does hand back a
`cf_clearance` cookie scoped to `.eztvx.to`, but replaying it with curl still
gets a 403 (weak evidence on its own, since `cf_clearance` is TLS-fingerprint
bound — the empty body is the hard blocker; Jackett has nothing to parse). The
1337x control is what makes this conclusive: **Byparr returns real HTML from
1337x under the same `content-encoding: zstd`**, so this is not a deployment
fault or a zstd decoding bug. EZTV defeats both solvers. `compose.yaml` was left
unchanged.

**EZTV's API and RSS are not behind Cloudflare at all.** Plain curl, no solver:

```
/api/get-torrents?limit=10  -> HTTP 200, 8.3 KB JSON, torrents_count 1069599
/ezrss.xml                  -> HTTP 200, 49 KB, 30 items
/home                       -> HTTP 403, cf-mitigated: challenge   <- what Jackett scrapes
```

Only the HTML site is gated. Jackett's bundled `eztv.yml` is an HTML scraper
(`paths: search/{{ .Keywords }}` else `home`, parsing `table.forum_header_border`),
so it hits the one protected surface. **The catch:** the API has no free-text
search — `?imdb_id=11280740` works (140 Severance results) but `?query=severance`
is silently ignored and returns the global latest list. A custom API-backed
definition would only serve IMDb-ID lookups; `ezrss.xml` gives the latest 30 and
nothing else. Not attempted yet.

**Applied 2026-08-01:**

1. EZTV **disabled in Sonarr** (indexer id 4, all three enable flags `false`).
   Retained rather than deleted so it is one API call to restore.
2. Jackett `eztv.json` cleaned — a dead `cf_clearance` cookie dated **2026-07-18**
   (568 chars) and a 4,844-char stale `lasterror` stack trace were cleared.
   Jackett was stopped for the edit so it could not rewrite the file on shutdown.
   Backup at `/tmp/eztv.json.bak` on pico; note Jackett also keeps its own
   `eztv.json.bak`, which still holds the old cookie until Jackett rotates it.
3. Radarr needed no change — it carries **ETTV**, a different site, not EZTV.

**Do not** re-enable EZTV expecting it to work until either Cloudflare is relaxed
upstream or an API-backed definition is built.

#### Pushover alerting

Added 2026-07-31 — the incident above went unnoticed for two months purely
because **neither Sonarr nor Radarr had a single notification configured**.

Both now have two Pushover connections against the "Homelab notification" app
(credentials in Vault at `kv/homelab/pushover`, never on disk):

| Connection | Events | Pushover priority |
| --- | --- | --- |
| `Pushover — Import blocked (check Activity → Queue)` | `onManualInteractionRequired` | 1 (High) |
| `Pushover — Health` | `onHealthIssue`, `onHealthRestored` | 0 (Normal) |

`onManualInteractionRequired` is the exact event this incident was silently
raising — Sonarr blocked an import and was waiting on a human. Split into two
connections because priority is a per-connection setting, and "health restored"
does not deserve to bypass quiet hours. Grab/import success notifications are
deliberately **off** to keep the channel actionable.

Sonarr v4's Pushover connection has no separate `onDownloadFailure` /
`onImportFailure` — those are folded into `onManualInteractionRequired`.

**What "Manual Interaction Required" means:** a download finished but Sonarr/Radarr
won't import it into `/srv` until someone decides. Go to Activity → Queue, hover
over the warning for the reason, then either Manual Import it or remove it from
the client and blocklist it. The push title is hard-coded in both apps; the
connection name (renamed 2026-12-26 from `Pushover — Action Required`) only shows
in their settings.

`arr-malware-watchdog.sh` also pushes its own findings, batched into one message
per run. That overlaps slightly with the Sonarr connection for blocked imports,
but the watchdog is the *only* thing that can alert on the disk sweep — a
payload renamed to `.mkv` never triggers a Sonarr import warning at all. If
Vault is unreachable the watchdog logs the finding and carries on rather than
aborting the sweep.

Creating notifications via the API needs `?forceSave=true`, same as indexers.

---

### plex

**Status:** Running (healthy)  
**Stack ID:** 75  
**Project Path:** `/data/compose/75`  
**Compose Version:** v3  
**Last Updated:** 2026-06-03  
**Created:** 2021-11-27

**Containers:**

| Container | Image                                     | Status               |
| --------- | ----------------------------------------- | -------------------- |
| plex      | plexinc/pms-docker:1.43.5.11079-b3b13e506 | Up 2 weeks (healthy) |

**Docker Compose:**

```yaml
version: '2'
services:
  plex:
    container_name: plex
    image: plexinc/pms-docker:1.43.5.11079-b3b13e506
    restart: unless-stopped
    ports:
      - 32400:32400/tcp
      - 3005:3005/tcp
      - 8324:8324/tcp
      - 32469:32469/tcp
      - 32410:32410/udp
      - 32412:32412/udp
      - 32413:32413/udp
      - 32414:32414/udp
    environment:
      - TZ=Australia/Sydney
      - PLEX_CLAIM=${PLEX_CLAIM}
      - ADVERTISE_IP=https://plex.stevegore.au:443
      - ALLOWED_NETWORKS=192.168.0.0/16,10.0.0.0/8
      # - NVIDIA_VISIBLE_DEVICES=all
    hostname: PlexOnPico
    volumes:
      - plex-config:/config
      - plex-temp:/transcode
      - /srv/tv:/data/tv
      - /srv/movies:/data/movies
      - /dev/bus/usb:/dev/bus/usb

volumes:
  plex-config:
  plex-temp:
```

**Purpose:** Plex Media Server - streaming movies and TV shows  
**Ports:** 32400 (primary web UI), 3005 (Plex Companion), 8324 (Roku), 32469 (DLNA), 32410-32414/udp (GDM network discovery)  
**External URL:** https://plex.stevegore.au:443  
**Hostname:** PlexOnPico  
**Storage:** Media from `/srv/tv` and `/srv/movies`, USB passthrough via `/dev/bus/usb`  
**Volumes:** `plex_plex-config`, `plex_plex-temp`  
**Note:** NVIDIA GPU passthrough is commented out but available  
**Internet exposure:** none directly. `plex-wan-block.service` drops TCP 32400/3005/8324/32469 arriving on
`enp3s0` from outside the LAN, because the eero still forwards 32400 (it has no API, so that forward is
removed by hand in the eero app). Remote clients use `plex.stevegore.au` (Caddy → Tailscale). Compromised
via that forward in Oct 2026: [pico/plex/INCIDENT-2026-10-27.md](pico/plex/INCIDENT-2026-10-27.md).

---


### owncloud

**Status:** Stopped  
**Stack ID:** 24  
**Project Path:** `/data/compose/24`  
**Compose Version:** v1  
**Last Updated:** 2023-06-07  
**Created:** 2023-01-04

**Services:**  

- `owncloud` - owncloud/server:10.12  
- `mariadb` - mariadb:10.5  
- `redis` - redis:6

**Docker Compose:**

```yaml
version: "3"
volumes:
  files:
    driver: local
  mysql:
    driver: local
  redis:
    driver: local

services:
  owncloud:
    image: owncloud/server:10.12
    container_name: owncloud_server
    restart: always
    ports:
      - 8844:8080
    depends_on:
      - mariadb
      - redis
    environment:
      - OWNCLOUD_DOMAIN=oc.stevegore.au
      - OWNCLOUD_DB_TYPE=mysql
      - OWNCLOUD_DB_NAME=owncloud
      - OWNCLOUD_DB_USERNAME=owncloud
      - OWNCLOUD_DB_PASSWORD=<REDACTED>
      - OWNCLOUD_DB_HOST=mariadb
      - OWNCLOUD_ADMIN_USERNAME=steve
      - OWNCLOUD_ADMIN_PASSWORD=<REDACTED>
      - OWNCLOUD_MYSQL_UTF8MB4=true
      - OWNCLOUD_REDIS_ENABLED=true
      - OWNCLOUD_REDIS_HOST=redis
    healthcheck:
      test: ["CMD", "/usr/bin/healthcheck"]
      interval: 30s
      timeout: 10s
      retries: 5
    volumes:
      - files:/mnt/data

  mariadb:
    image: mariadb:10.5
    container_name: owncloud_mariadb
    restart: always
    environment:
      - MYSQL_ROOT_PASSWORD=<REDACTED>
      - MYSQL_USER=owncloud
      - MYSQL_PASSWORD=<REDACTED>
      - MYSQL_DATABASE=owncloud
    command: ["--max-allowed-packet=128M", "--innodb-log-file-size=64M"]
    healthcheck:
      test: ["CMD", "mysqladmin", "ping", "-u", "root", "--password=owncloud"]
      interval: 10s
      timeout: 5s
      retries: 5
    volumes:
      - mysql:/var/lib/mysql

  redis:
    image: redis:6
    container_name: owncloud_redis
    restart: always
    command: ["--databases", "1"]
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 5
    volumes:
      - redis:/data
```

**Purpose:** OwnCloud - self-hosted cloud storage solution (decommissioned)  
**Ports:** 8844 -> 8080 (web)  
**Domain:** oc.stevegore.au  
**Database:** MariaDB 10.5 with utf8mb4, max-allowed-packet=128M  
**Cache:** Redis 6 (single database)  
**Volumes:** `owncloud_files`, `owncloud_mysql`, `owncloud_redis` (still present on disk)  
**Note:** Stack is stopped but volumes remain. Could be cleaned up if no longer needed.

---

### stevegore-au

> **REMOVED 2026-08-01.** The stack is deleted from Portainer and its
> `pico/stevegore-au/` directory is gone from the repo. ttyd now runs **only on
> OKE** (`apps/ttyd`), where it has the CiliumNetworkPolicy, the egress-lockdown
> init container and dropped capabilities that this copy never had.
>
> It was previously only *stopped*, which turned out not to be enough: its
> containers were `restart: always`, so a host reboot brought the writable shell
> back up on `:8788`. Deleting the stack is what makes it stick. The section
> below is kept for history — do not redeploy it.

**Status:** Removed (was stopped 2026-06-03 on migration to OKE; deleted 2026-08-01)  
**Stack ID:** 29 (later 77 after the git conversion; now gone)  
**Compose Version:** v2  
**Created:** 2023-07-06

**Containers:**

| Container                | Image                   | Status                     |
| ------------------------ | ----------------------- | -------------------------- |
| stevegore-au-ttyd-1      | stevegore/ttyd (custom) | Up ~30 min (auto-restarts) |
| stevegore-au-restarter-1 | docker:cli              | Up 2 weeks                 |

**Docker Compose:**

```yaml
services:
  ttyd:
    image: stevegore/ttyd
    labels:
      - ttyd
    entrypoint: ["/bin/sh", "-c"]
    command:
      - "touch /home/visitor/.zshrc && exec /usr/bin/tini -- ttyd --writable -t fontSize=16 -t 'fontFamily=Consolas, Monaco, Courier New, monospace' -p 8788 zsh"
    volumes:
      - homedir:/home/visitor
      - tmpdir:/tmp
      - tmpdir:/var/tmp
    ports:
      - 8788:8788
    restart: always
    deploy:
      resources:
        limits:
          cpus: '0.5'
          memory: 250M
    ulimits:
      nproc: 250
      nofile:
        soft: 500
        hard: 500

  restarter:
    image: docker:cli
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
    command: ["/bin/sh", "-c", "while true; do sleep 1800; for container in $$(docker ps -f label=ttyd -q); do docker restart $$container; done; done"]
    restart: unless-stopped

volumes:
  homedir:
    driver: local
    driver_opts:
      o: "size=500m,uid=222,gid=222"
      device: tmpfs
      type: tmpfs
  tmpdir:
    driver: local
    driver_opts:
      o: "size=500m"
      device: tmpfs
      type: tmpfs
```

**Purpose:** Web-based terminal (ttyd) with automatic restart management for public access  
**Ports:** 8788 (terminal web UI)  
**Resource Limits:** 0.5 CPU cores, 250M memory, 250 max processes, 500 file descriptors  
**Storage:** All tmpfs-backed (ephemeral) - homedir 500M (uid/gid 222), tmpdir 500M  
**Restarter:** Sidecar container restarts ttyd every 30 minutes via Docker socket  
**Volumes:** `stevegore-au_homedir` (tmpfs), `stevegore-au_tmpdir` (tmpfs)  
**Note:** ttyd uses `restart: always` (not `unless-stopped`) because on 2026-05-24 the host rebooted while ttyd was in an `exited` state — `unless-stopped` skips containers exited at daemon shutdown, leaving the public site 502 for ~14h until the container was manually started.  
**Note:** The entrypoint runs `touch /home/visitor/.zshrc` before launching ttyd. Without this, the tmpfs homedir starts empty on every container start and zsh triggers the `zsh-newuser-install` wizard instead of launching a shell.

---

### photoprism

> **⚠️ DECOMMISSIONED 2026-07-25.** Sunset per the decision recorded in
> `architecture-proposal.md` §13 ("Immich covers the use case"). Containers and
> images removed from pico; `photoprism.stevegore.au` removed from the Caddy
> vhosts, the Homepage dashboard, and the Uptime Kuma monitors.
>
> **Data retained, not deleted — but it is large.** `/media/m2/photoprism/`
> holds **455 GB**, on the 3.6 TB M.2 (not the root disk):
>
> | Path | Size | Value now PhotoPrism is gone |
> | --- | --- | --- |
> | `storage/cache` | 266 GB | **None** — regenerable thumbnails |
> | `storage/sidecar` | 181 GB | Low — derived `.yml` + converted RAW/HEIC |
> | `storage/backup` | 8.6 GB | Index backups |
> | `database/` | 173 MB | MariaDB index — labels, faces |
> | `storage/albums` | 46 MB | **Album definitions — the one thing worth keeping** |
>
> Deleting `storage/cache` + `storage/sidecar` reclaims ~447 GB and keeps
> everything meaningful. `/media/m2/photos` is the **shared originals directory
> and is also Immich's source — never delete it.**
>
> Config below is kept for reference / rollback.

**Status:** Decommissioned (was: Running)  
**Stack ID:** 30  
**Project Path:** `/data/compose/30`  
**Compose Version:** v4  
**Last Updated:** 2026-04-27  
**Created:** 2023-08-06

**Containers:**

| Container               | Image                        | Status     |
| ----------------------- | ---------------------------- | ---------- |
| photoprism-photoprism-1 | photoprism/photoprism:260601 | Up 1 min   |
| photoprism-mariadb-1    | mariadb:10.11                | Up 2 weeks |
| photoprism-chadburn-1   | premoweb/chadburn:latest     | Up 2 weeks |

**Docker Compose:**

```yaml
version: '3.5'
services:
  chadburn:
    image: premoweb/chadburn:latest
    restart: unless-stopped
    depends_on:
      - photoprism
    command: daemon
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro

  photoprism:
    image: photoprism/photoprism:260601
    restart: unless-stopped
    stop_grace_period: 10s
    depends_on:
      - mariadb
    security_opt:
      - seccomp:unconfined
      - apparmor:unconfined
    ports:
      - "2342:2342"
    env_file:
      - stack.env
    working_dir: "/photoprism"
    volumes:
      - "/media/m2/photos:/photoprism/originals"
      - "/media/m2/photoprism/storage:/photoprism/storage"
    labels:
      chadburn.enabled: "true"
      chadburn.job-exec.indexjob.schedule: "0 2 * * *"
      chadburn.job-exec.indexjob.command: "photoprism index --cleanup"

  mariadb:
    image: mariadb:10.11
    restart: unless-stopped
    stop_grace_period: 5s
    security_opt:
      - seccomp:unconfined
      - apparmor:unconfined
    command: >-
      mariadbd
      --innodb-buffer-pool-size=512M
      --transaction-isolation=READ-COMMITTED
      --character-set-server=utf8mb4
      --collation-server=utf8mb4_unicode_ci
      --max-connections=512
      --innodb-rollback-on-timeout=OFF
      --innodb-lock-wait-timeout=120
    volumes:
      - "/media/m2/photoprism/database:/var/lib/mysql"
    env_file:
      - stack.env
```

**stack.env:**

```text
MARIADB_AUTO_UPGRADE=1
MARIADB_INITDB_SKIP_TZINFO=1
MARIADB_DATABASE=photoprism
MARIADB_USER=photoprism
MARIADB_PASSWORD=<REDACTED>
MARIADB_ROOT_PASSWORD=<REDACTED>
PHOTOPRISM_DATABASE_DRIVER=mysql
PHOTOPRISM_DATABASE_SERVER=mariadb:3306
PHOTOPRISM_DATABASE_NAME=photoprism
PHOTOPRISM_DATABASE_USER=photoprism
PHOTOPRISM_DATABASE_PASSWORD=<REDACTED>
PHOTOPRISM_ADMIN_USER=steve
PHOTOPRISM_ADMIN_PASSWORD=<REDACTED>
PHOTOPRISM_AUTH_MODE=password
PHOTOPRISM_SITE_URL=<http://localhost:2342/>
PHOTOPRISM_DISABLE_TLS=false
PHOTOPRISM_DEFAULT_TLS=true
PHOTOPRISM_ORIGINALS_LIMIT=5000
PHOTOPRISM_HTTP_COMPRESSION=gzip
PHOTOPRISM_LOG_LEVEL=info
PHOTOPRISM_READONLY=false
PHOTOPRISM_EXPERIMENTAL=false
PHOTOPRISM_DISABLE_CHOWN=false
PHOTOPRISM_DISABLE_WEBDAV=false
PHOTOPRISM_DISABLE_SETTINGS=false
PHOTOPRISM_DISABLE_TENSORFLOW=false
PHOTOPRISM_DISABLE_FACES=false
PHOTOPRISM_DISABLE_CLASSIFICATION=false
PHOTOPRISM_DISABLE_VECTORS=false
PHOTOPRISM_DISABLE_RAW=false
PHOTOPRISM_RAW_PRESETS=false
PHOTOPRISM_JPEG_QUALITY=85
PHOTOPRISM_DETECT_NSFW=false
PHOTOPRISM_UPLOAD_NSFW=true
PHOTOPRISM_SITE_CAPTION=The Gore's Photos
PHOTOPRISM_SITE_DESCRIPTION=
PHOTOPRISM_SITE_AUTHOR=Steve Gore
PHOTOPRISM_INIT=ffmpeg
```

**Purpose:** AI-powered photo management with facial recognition and classification  
**Ports:** 2342 (web UI, also exposes 2442/2443 internally for TLS)  
**Storage:** Originals on `/media/m2/photos`, cache/sidecar on `/media/m2/photoprism/storage`, database on `/media/m2/photoprism/database` (all on M.2 SSD)  
**Database:** MariaDB 10.11 with 512M InnoDB buffer pool, utf8mb4  
**Scheduler:** Chadburn runs `photoprism index --cleanup` daily at 2:00 AM  
**Features:** Face detection, ML classification, WebDAV, FFmpeg, gzip compression, JPEG quality 85  
**Admin:** User `steve`, password auth mode

---

### huggin

**Status:** Stopped on purpose, 2026-12-26 (no longer wanted; `huginn.stevegore.au` removed). The `huggin_mysqldata` volume is kept. Redeploying the stack starts it again.  
**Stack ID:** 68  
**Project Path:** `/data/compose/68`  
**Compose Version:** v2  
**Last Updated:** 2024-05-20  
**Created:** 2023-12-26

**Containers:**

| Container           | Image                                | Status     |
| ------------------- | ------------------------------------ | ---------- |
| huggin-web-1        | ghcr.io/huginn/huginn-single-process | Up 2 weeks |
| huggin-threaded-1   | ghcr.io/huginn/huginn-single-process | Up 2 weeks |
| huggin-mysql-1      | mysql:5.7                            | Up 2 weeks |
| huggin-mysqladmin-1 | phpmyadmin                           | Up 2 weeks |

**Docker Compose:**

```yaml
version: '3'
services:
  mysql:
    image: mysql:5.7
    restart: always
    environment:
      - MYSQL_PORT_3306_TCP_ADDR=mysql
      - MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}
    volumes:
      - mysqldata:/var/lib/mysql

  web:
    image: ghcr.io/huginn/huginn-single-process
    restart: always
    ports:
      - "3000:3000"
    environment:
      - MYSQL_PORT_3306_TCP_ADDR=mysql
      - MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}
      - HUGINN_DATABASE_PASSWORD=${MYSQL_ROOT_PASSWORD}
      - HUGINN_DATABASE_USERNAME=root
      - HUGINN_DATABASE_NAME=huginn
      - APP_SECRET_TOKEN=${APP_SECRET_TOKEN}
      - TZ=Australia/Sydney
    depends_on:
      - mysql
    volumes:
      - /etc/localtime:/etc/localtime:ro

  threaded:
    image: ghcr.io/huginn/huginn-single-process
    command: /scripts/init bin/threaded.rb
    restart: always
    environment:
      - MYSQL_PORT_3306_TCP_ADDR=mysql
      - MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}
      - HUGINN_DATABASE_PASSWORD=${MYSQL_ROOT_PASSWORD}
      - HUGINN_DATABASE_USERNAME=root
      - HUGINN_DATABASE_NAME=huginn
      - APP_SECRET_TOKEN=${APP_SECRET_TOKEN}
      - TZ=Australia/Sydney
    depends_on:
      - mysql
      - web
    volumes:
      - /etc/localtime:/etc/localtime:ro

  mysqladmin:
    image: phpmyadmin
    restart: always
    ports:
      - "127.0.0.1:3011:80"
    depends_on:
      - mysql
    environment:
      - PMA_HOST=mysql
      - MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}

volumes:
  mysqldata:
```

**Purpose:** Huginn - workflow automation and task scheduling platform  
**Ports:** 3000 (Huginn web UI), 3011 (phpMyAdmin, loopback only: `ssh -L 3011:localhost:3011 pico.local`)  
**Services:**  

- `web` - Main Huginn web process (handles UI and web requests)  
- `threaded` - Background worker process (`bin/threaded.rb`) for running scheduled agents  
- `mysql` - MySQL 5.7 database backend  
- `mysqladmin` - phpMyAdmin for database administration  
**Database:** MySQL 5.7, database name `huginn`  
**Volumes:** `huggin_mysqldata`

**Agents:**

| Agent ID | Name | Type | Schedule | Notes |
| --- | --- | --- | --- | --- |
| 8 | Nike Running Shoe Sales | WebsiteAgent | 8am | Scrapes `www.nike.com/au/w/mens-sale-road-running-shoes-…` via CSS selectors. Switched from `api.nike.com/cic/browse/v2` (deprecated 2024) to HTML mode after Nike moved to Kasada-protected GraphQL. Extracts: `div.product-card__title`, `div[data-testid="product-price-reduced"]`, `div[data-testid="product-price"]`, `a[data-testid="product-card__img-link-overlay"]`. |
| 10 | Send shoes | PushoverAgent | — | Receives events from agent 8, sends Pushover notification with shoe name, sale price, and link. |

---

### nuraspace2

**Status:** Running  
**Stack ID:** 73  
**Project Path:** `/data/compose/73`  
**Compose Version:** v2  
**Source:** Git — `stevegore/infra`, `refs/heads/main`, `pico/nuraspace2/compose.yaml` (auto-update poll 5m)  
**Last Updated:** 2026-08-08  
**Created:** 2024-01-04

**Containers:**

| Container              | Image              | Status  |
| ---------------------- | ------------------ | ------- |
| nuraspace2-nuraspace-1 | ghcr.io/stevegore/nuraspace (private) | Running |

**Docker Compose:**

```yaml
version: '3.5'
services:
  nuraspace:
    image: ghcr.io/stevegore/nuraspace:latest@sha256:…   # Renovate-pinned
    ports:
      - 8111:5000
    environment:
      TZ: Australia/Sydney
      PUSHOVER_API_TOKEN: ${PUSHOVER_API_TOKEN}     # Portainer stack env
      PUSHOVER_USER_TOKEN: ${PUSHOVER_USER_TOKEN}
    restart: unless-stopped
    volumes:
      - /var/nura:/var/nura
      - /etc/localtime:/etc/localtime:ro
```

**Purpose:** NuraSpace application (custom Python deployment)  
**Ports:** 8111 -> 5000  
**Command:** `poetry run python app.py`  
**Storage:** `/var/nura` (bind mount) — holds `access.token` / `refresh.token`, the only
copy of the credentials, and not recreatable by the app (see Auth below)

**Image pipeline (since 2026-11-06):** built by the app repo's own CI and pushed
to **private** GHCR; nothing is built on pico any more.

1. Push to `main` in the app repo → `docker-publish.yml` runs the tests, then
   builds `linux/amd64` and pushes `ghcr.io/stevegore/nuraspace:latest` + `:<sha>`
   (keeps the newest 5 versions).
2. Dependabot (weekly, Monday 03:00) bumps the app's dependencies, the
   digest-pinned base image and Actions; non-major PRs self-merge once the
   tests and build pass (`dependabot-automerge.yml`), which triggers step 1.
3. This repo's Renovate sees the new `:latest` digest (rule 2a, via the
   `GHCR_READ_TOKEN` host rule) and its digest PR self-merges.
4. Portainer's 5-minute git poll redeploys with `ForcePullImage` on, pulling
   through the `ghcr-stevegore` registry credential (classic PAT,
   `read:packages`; origin Vault `kv/homelab/ghcr-read`).

Source: `stevegore/deskbooking` (private; checked out on pico as
`~/code/nuraspacepy`). The Pushover credentials are no longer baked into the
image: `config_secrets.py` is in `.dockerignore` and the app reads
`PUSHOVER_API_TOKEN` / `PUSHOVER_USER_TOKEN` from the stack env.

**Deploy timing:** Renovate rule 2b only automerges nuraspace digest bumps
before 05:00, 07:00–18:00 and after 21:00 Sydney, keeping redeploys out of the
05:50–06:00 booking race and the 19:00–20:00 advance window.

Force a redeploy and verify health now (on pico): `~/code/nuraspacepy/deploy.sh`
— it re-pulls the pinned image and preserves the stack env. Roll back by
reverting the digest bump in `pico/nuraspace2/compose.yaml`. To change the
stack's git/auto-update settings the route is `POST /api/stacks/{id}/git` —
`PUT` there returns 405; it also resets the displayed `JobID`.

**Auth:** the NuraSpace API rotates refresh tokens — each is single-use, and
replaying a consumed one revokes the whole family. The app cannot mint tokens
(the PingFed SSO login was removed in Mar 2026), so recovery means capturing a
fresh pair from the NuraSpace app by hand and writing them into `/var/nura`. A
revoked token still decodes as valid locally for weeks, so the nightly 20:00
`check_token_health` job probes the API and alerts via Pushover.

---

### pdf

**Status:** Running  
**Stack ID:** 74  
**Project Path:** `/data/compose/74`  
**Last Updated:** 2026-05-17 (added `restart: unless-stopped` + `container_name`)  
**Created:** 2024-05-06

**Containers:**

| Container          | Image                 | Status  |
| ------------------ | --------------------- | ------- |
| pdf-stirling-pdf-1 | frooodle/s-pdf:latest | Running |

**Docker Compose:**

```yaml
services:
  stirling-pdf:
    image: frooodle/s-pdf:latest
    container_name: pdf-stirling-pdf-1
    restart: unless-stopped
    ports:
      - "8083:8080"
    environment:
      DOCKER_ENABLE_SECURITY: "false"
      INSTALL_BOOK_AND_ADVANCED_HTML_OPS: "false"
      LANGS: en_GB
    volumes:
      - stirling-pdf-config:/configs

volumes:
  stirling-pdf-config:
```

**Purpose:** Stirling PDF — PDF manipulation and conversion tool  
**Ports:** 8083 → 8080  
**Volumes:** `pdf_stirling-pdf-config`  
**Note:** Original compose had no `restart` policy, which caused the container to stay dead for ~2 months after a host restart on 2026-03-07. Same root cause as `photoprism-chadburn-1`. Audit confirmed no other stacks have this issue (HA Supervisor's `restart: no` is intentional and managed externally).

---

### gymmaster-rest

> **Migrated to OKE 2026-07-05** — now runs as `apps/gym-booker` (namespace
> `gym-booker`), image built/deployed by GitHub Actions in
> `stevegore/gym-booker`, secrets in Vault `kv/gym-booker/config`. The pico
> container is stopped and kept only as a rollback path.

**Status:** Stopped (migrated to OKE)  
**Stack ID:** 67  
**Project Path:** `/data/compose/67`  
**Compose Version:** v1  
**Created:** 2024-11-02

**Containers:**

| Container                   | Image                | Status               |
| --------------------------- | -------------------- | -------------------- |
| gymmaster-rest-gymbooking-1 | gymbooking2 (custom) | Up 2 weeks (healthy) |

**Docker Compose:**

```yaml
version: '3.5'
services:
  gymbooking:
    image: gymbooking2
    ports:
      - 8112:5000
    restart: unless-stopped
    volumes:
      - /var/elixr:/var/elixr
      - /etc/localtime:/etc/localtime:ro
```

**Purpose:** Gym booking system (Elixr gym)  
**Ports:** 8112 -> 5000  
**Command:** `poetry run python main.py`  
**Storage:** `/var/elixr` (bind mount)  
**Note:** Locally built Python image, has healthcheck configured

---

### goldenboards

**Status:** Running  
**Stack ID:** 66  
**Project Path:** `/data/compose/66`  
**Compose Version:** v1  
**Created:** 2025-01-06

**Containers:**

| Container                   | Image                 | Status     |
| --------------------------- | --------------------- | ---------- |
| goldenboards-goldenboards-1 | ghcr.io/stevegore/goldenboards (private) | Running |

**Docker Compose:**

```yaml
version: '3.5'
services:
  goldenboards:
    image: ghcr.io/stevegore/goldenboards:latest@sha256:…   # Renovate-pinned
    environment:
      TZ: Australia/Sydney
      PUSHOVER_TOKEN: ${PUSHOVER_TOKEN}
      PUSHOVER_USER: ${PUSHOVER_USER}
    restart: unless-stopped
    volumes:
      - /var/goldenboards:/var/goldenboards
      - /etc/localtime:/etc/localtime:ro
```

**Image pipeline (since 2026-11-06):** built by the app repo's own CI and pushed
to **private** GHCR; nothing is built on pico any more.

1. Push to `main` in the app repo → `docker-publish.yml` runs the tests, then
   builds `linux/amd64` and pushes `ghcr.io/stevegore/goldenboards:latest` + `:<sha>`
   (keeps the newest 5 versions).
2. Dependabot (weekly, Monday 03:00) bumps the app's dependencies, the
   digest-pinned base image and Actions; non-major PRs self-merge once the
   tests and build pass (`dependabot-automerge.yml`), which triggers step 1.
3. This repo's Renovate sees the new `:latest` digest (rule 2a, via the
   `GHCR_READ_TOKEN` host rule) and its digest PR self-merges.
4. Portainer's 5-minute git poll redeploys with `ForcePullImage` on, pulling
   through the `ghcr-stevegore` registry credential (classic PAT,
   `read:packages`; origin Vault `kv/homelab/ghcr-read`).

Source: `stevegore/goldenboards` (private). The image that ran until 2026-11-06
had been built on 2025-02-14 from **uncommitted** changes in pico's
`~/code/goldenboards`; those were committed as `6303188` so CI builds what was
deployed. The Pushover credentials
are stack environment variables in Portainer (`PUSHOVER_TOKEN`, `PUSHOVER_USER`).

**Purpose:** Golden Boards application (custom Go binary)  
**Ports:** None exposed  
**Command:** `/app/goldenboards`  
**Storage:** `/var/goldenboards` (bind mount; WhatsApp session `syncstore.db`)

---

### stravakeeper

> **Migrated to OKE 2026-06-06** (`731442e`) — now runs as `apps/strava-keeper`
> (namespace `strava-keeper`), image `docker.io/stevegore/stravakeeper` pinned
> by git-SHA tag in `values.yaml`, secrets in Vault `kv/strava-keeper/config`,
> served at `strava.stevegore.au`. The pico stack is stopped.
>
> Unlike [gymmaster-rest](#gymmaster-rest), this is **not** a working rollback
> path: the local-only `stravakeeper` image is no longer on pico, so falling
> back here would need a rebuild first. The OKE image is arm64-only and will
> not run on pico.

**Status:** Stopped (migrated to OKE)  
**Stack ID:** 79  
**Project Path:** `/data/compose/79`  
**Compose Version:** v1  
**Created:** 2025-02-23

**Containers:**

| Container                   | Image                 | Status     |
| --------------------------- | --------------------- | ---------- |
| stravakeeper-stravakeeper-1 | stravakeeper (custom) | Not present (OKE) |

**Docker Compose:**

```yaml
services:
  stravakeeper:
    image: stravakeeper
    ports:
      - 8180:8180
    restart: unless-stopped
    volumes:
      - /var/stravakeeper:/var/stravakeeper
      - /etc/localtime:/etc/localtime:ro
```

**Purpose:** Strava data keeper and archiver (custom Go binary)  
**Ports:** 8180  
**Command:** `./main`  
**Storage:** `/var/stravakeeper` (bind mount)  
**Note:** Locally built image

---

### transmission-wg

**Status:** Stopped  
**Stack ID:** 53  
**Project Path:** `/data/compose/53`  
**Compose Version:** v2  
**Last Updated:** 2025-05-05  
**Created:** 2025-05-05

**Services:**  

- `gluetun` - qmcgaw/gluetun (WireGuard VPN)  
- `transmission` - linuxserver/transmission

**Docker Compose:**

```yaml
version: "3.7"
services:
  gluetun:
    image: qmcgaw/gluetun
    container_name: gluetun
    cap_add:
      - NET_ADMIN
    devices:
      - /dev/net/tun
    environment:
      - VPN_SERVICE_PROVIDER=windscribe
      - VPN_TYPE=wireguard
      - WIREGUARD_PRIVATE_KEY=<REDACTED-WG-PRIVATE-KEY>
      - WIREGUARD_ADDRESSES=100.103.223.63/32
      - WIREGUARD_PUBLIC_KEY=<REDACTED-WG-PRIVATE-KEY>
      - WIREGUARD_ENDPOINT=syd-243-wg.whiskergalaxy.com:65142
      - FIREWALL=on
      - TZ=Australia/Sydney
    ports:
      - "9092:9091"
    restart: unless-stopped

  transmission:
    image: linuxserver/transmission
    container_name: transmission
    network_mode: "service:gluetun"
    depends_on:
      - gluetun
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Australia/Sydney
      - TRANSMISSION_WEB_UI=combustion
    volumes:
      - "/var/lib/transmission/:/data"
      - transmission_config:/config
    restart: unless-stopped

volumes:
  transmission_config:
```

**Purpose:** Alternative Transmission setup using WireGuard VPN via Gluetun (currently stopped in favour of OpenVPN stack)  
**Ports:** 9092 -> 9091 (web UI via gluetun)  
**VPN:** Windscribe WireGuard via Sydney endpoint (syd-243-wg.whiskergalaxy.com:65142)  
**Web UI:** Combustion theme  
**Volumes:** `transmission-wg_transmission_config`  
**Note:** Port 9092 conflicts with the OpenVPN transmission proxy when both are running

---

### stravabot-rs

**Status:** Running  
**Stack ID:** 78  
**Project Path:** `/data/compose/78`  
**Compose Version:** v3  
**Last Updated:** 2026-01-26  
**Created:** 2026-01-26

**Containers:**

| Container    | Image                        | Status    |
| ------------ | ---------------------------- | --------- |
| stravabot-rs | ghcr.io/stevegore/stravabot-rs (private) | Running |

**Docker Compose:**

```yaml
services:
  stravabot-rs:
    image: ghcr.io/stevegore/stravabot-rs:latest@sha256:…   # Renovate-pinned
    container_name: stravabot-rs
    restart: unless-stopped
    ports:
      - "8082:8082"
    environment:
      - AUTH_TOKEN_PATH=/var/stravabot-rs/.strava-auth-token
      - PROGRESS_MARKER_PATH=/app/data/.stravabot_progress.json
      - DEBUG=false
      - RUN_ON_STARTUP=false
    volumes:
      - stravabot-rs-data:/app/data
      - /var/stravabot-rs/.strava-auth-token:/var/stravabot-rs/.strava-auth-token:ro

volumes:
  stravabot-rs-data:
```

**Purpose:** Strava bot written in Rust for Strava activity automation  
**Ports:** 8082  
**Command:** `/app/stravabot`  
**Storage:** Auth token mounted read-only from `/var/stravabot-rs/.strava-auth-token`, progress data in `stravabot-rs_stravabot-rs-data` volume  
**Note:** Does not run on startup (triggered via API)

**Image pipeline (since 2026-11-06):** built by the app repo's own CI and pushed
to **private** GHCR; nothing is built on pico any more.

1. Push to `main` in the app repo → `docker-publish.yml` runs the tests, then
   builds `linux/amd64` and pushes `ghcr.io/stevegore/stravabot-rs:latest` + `:<sha>`
   (keeps the newest 5 versions).
2. Dependabot (weekly, Monday 03:00) bumps the app's dependencies, the
   digest-pinned base image and Actions; non-major PRs self-merge once the
   tests and build pass (`dependabot-automerge.yml`), which triggers step 1.
3. This repo's Renovate sees the new `:latest` digest (rule 2a, via the
   `GHCR_READ_TOKEN` host rule) and its digest PR self-merges.
4. Portainer's 5-minute git poll redeploys with `ForcePullImage` on, pulling
   through the `ghcr-stevegore` registry credential (classic PAT,
   `read:packages`; origin Vault `kv/homelab/ghcr-read`).

**2026-11-06 outage:** the stack could not be restarted. The image had only
ever existed in pico's Docker daemon; the container disappeared around
2026-10-23 and the weekly `docker-prune.timer` (Sun 04:30, unused images older
than 7 days) then deleted the image on 2026-11-01. With `ForcePullImage` on,
every redeploy tried `docker.io/library/stravabot-rs` and failed. Moving the
image to GHCR is the fix: a prune can no longer strand it.

---

### immich

**Status:** Running  
**Stack ID:** 72  
**Created:** 2026-05-17 (migrated from manual compose at `/home/steve/immich` to Portainer-managed)

**Containers:**

| Container                        | Image                                                          | Status  |
| -------------------------------- | -------------------------------------------------------------- | ------- |
| immich-immich-server-1           | ghcr.io/immich-app/immich-server:release                       | Running |
| immich-immich-machine-learning-1 | ghcr.io/immich-app/immich-machine-learning:release             | Running |
| immich-immich-database-1         | ghcr.io/immich-app/postgres:16-vectorchord1.5.0                | Running |
| immich-immich-redis-1            | redis:7.2-alpine                                               | Running |

**Docker Compose:** managed by Portainer (env inlined; no separate stack.env)

```yaml
services:
  immich-server:
    image: ghcr.io/immich-app/immich-server:release
    container_name: immich-immich-server-1
    restart: unless-stopped
    ports:
      - "2283:2283"
    environment:
      DB_HOSTNAME: immich-database
      DB_DATABASE_NAME: immich
      DB_USERNAME: immich
      DB_PASSWORD: <redacted>
      REDIS_HOSTNAME: immich-redis
      TZ: Australia/Sydney
    volumes:
      - /media/m2/immich/uploads:/usr/src/app/upload
      - /media/m2/photos:/mnt/media/photos:ro
    devices:
      - /dev/dri:/dev/dri          # iGPU passthrough for VAAPI transcoding
    group_add:
      - "109"                      # render (host gid, owns renderD128)
      - "44"                       # video
    depends_on:
      - immich-redis
      - immich-database
    healthcheck:
      disable: false

  immich-machine-learning:
    image: ghcr.io/immich-app/immich-machine-learning:release
    container_name: immich-immich-machine-learning-1
    restart: unless-stopped
    environment:
      TZ: Australia/Sydney
    volumes:
      - /media/m2/immich/ml-cache:/cache

  immich-redis:
    image: redis:7.2-alpine
    container_name: immich-immich-redis-1
    restart: unless-stopped
    environment:
      TZ: Australia/Sydney
    healthcheck:
      test: redis-cli ping || exit 1

  immich-database:
    image: ghcr.io/immich-app/postgres:16-vectorchord1.5.0
    container_name: immich-immich-database-1
    restart: unless-stopped
    shm_size: 128mb
    environment:
      POSTGRES_DB: immich
      POSTGRES_USER: immich
      POSTGRES_PASSWORD: <redacted>
      POSTGRES_INITDB_ARGS: --data-checksums
      TZ: Australia/Sydney
    volumes:
      - /media/m2/immich/database:/var/lib/postgresql/data
    healthcheck:
      test: pg_isready --dbname=$${POSTGRES_DB} --username=$${POSTGRES_USER} || exit 1
      interval: 15s
      timeout: 5s
      retries: 5
```

**Purpose:** Photo management app (Immich) serving the same originals as PhotoPrism  
**Ports:** 2283 (HTTP)  
**Domain:** `photos.stevegore.au` (primary), `immich.stevegore.au` (alias) — via Caddy → 10.20.30.1:2283  
**Storage:**

| Host Path                   | Container Path             | Notes                               |
| --------------------------- | -------------------------- | ----------------------------------- |
| `/media/m2/immich/uploads`  | `/usr/src/app/upload`      | Immich-generated data/thumbs        |
| `/media/m2/immich/database` | `/var/lib/postgresql/data` | PostgreSQL data                     |
| `/media/m2/immich/ml-cache` | `/cache`                   | ML model cache (CLIP, faces)        |
| `/media/m2/photos`          | `/mnt/media/photos`        | PhotoPrism originals, **read-only** |

**Note:** `/media/m2/photos` is configured as an External Library in Immich (path: `/mnt/media/photos`). PhotoPrism and Immich coexist with zero interference — all Immich data stays under `/media/m2/immich/`. Credentials (`DB_PASSWORD`/`POSTGRES_PASSWORD`) are stored in the Portainer stack config; the legacy `/home/steve/immich/stack.env` is no longer used.

**Hardware transcoding (VAAPI):** The external library is large (~295k assets, ~62k videos). Video transcoding originally ran in software, pegging all 12 cores (load ~17) and exhausting swap whenever the library scan (`library.scan.cronExpression: 0 */6 * * *`) re-queued missing jobs. Fixed 2026-06-08 by passing the AMD Ryzen 5600G iGPU into `immich-server` (`devices: /dev/dri`, `group_add: 109 render / 44 video`) and setting hardware acceleration to VAAPI. The accel setting is **DB-based** (no config file): `system_metadata` key `system-config` → `ffmpeg.accel = "vaapi"`, `accelDecode = false` (HW decode left off — VCN HEVC decode can be flaky). After a direct DB edit, restart `immich-immich-server-1` to reload. Verify via server logs: `Transcoding video … with VAAPI-accelerated encoding`. Result: load ~17 → ~10, server CPU 800%+ → ~450%.

**Host inotify limit:** The external-library filesystem watcher (`library.watch.enabled: true`) watches ~268k files, exceeding the default `fs.inotify.max_user_watches = 65536` and spamming `ENOSPC` (500k+ errors, server restart loop). Raised on the pico host 2026-06-08 to `524288` watches / `512` instances, persisted in `/etc/sysctl.d/99-inotify.conf`. This is a **host kernel sysctl** — it cannot live in the compose stack (`fs.inotify.*` is non-namespaced and rejected by Docker `sysctls:`).

**Immich v4 needs a newer VectorChord:** the v4.0.0 digest bump (#271) self-merged on 2026-12-20 and crash-looped ~1,400 times: v4 rebuilds `clip_index`/`face_index` at startup with options VectorChord 0.3.0 rejects (`residual_quantization can be enabled only if distance type is L2`), rewriting the tables each time. Fixed by moving the database image to `16-vectorchord1.5.0` (Postgres stays on 16). Immich updates the extension and reindexes itself on first start; don't interrupt it. Rollback needs the pre-upgrade data directory `/media/m2/immich/database.pre-vchord1.5-20261220` together with the old database image and a v3 server, because VectorChord has no downgrade path.

---

### icloudpd

> **Suspended 2026-12-27** (this and `icloudpd-kellesi`): both need an Apple
> sign-in. New iCloud photos are not downloaded until then. To resume: start the
> stacks in Portainer, `docker attach` to each and sign in, then take them out of
> `SUSPENDED` in `scripts/smoke.py` and the list in `images/caretaker/CARETAKER.md`.

**Status:** Running  
**Stack ID:** 69  
**Created:** 2026-05-17

**Containers:**

| Container | Image                     | Status  |
| --------- | ------------------------- | ------- |
| icloudpd  | icloudpd/icloudpd:1.36.2  | Running |

**Docker Compose:**

```yaml
services:
  icloudpd:
    image: icloudpd/icloudpd:1.36.2@sha256:…   # Renovate-pinned
    container_name: icloudpd
    restart: unless-stopped
    stdin_open: true
    tty: true
    environment:
      TZ: Australia/Sydney
    volumes:
      - /media/m2/photos/iphone/steve:/data
      - icloudpd_cookies:/cookies
    command: icloudpd --directory /data --username steve.gore@me.com --watch-with-interval 3600 --cookie-directory /cookies

volumes:
  icloudpd_cookies:
```

**Purpose:** Downloads new photos/videos from iCloud Photos for `steve.gore@me.com` into `/media/m2/photos/iphone/steve/YYYY/MM/DD/`. Runs continuously (`--watch-with-interval 3600`, polling hourly).  
**Storage:**

| Host Path                          | Container Path | Notes                                              |
| ---------------------------------- | -------------- | -------------------------------------------------- |
| `/media/m2/photos/iphone/steve`    | `/data`        | iCloud photo destination, organized by date        |
| `icloudpd_cookies` (named volume)  | `/cookies`     | Apple auth session (survives container recreate)   |

**Auth:** First run (or after Apple session expires, ~monthly) requires interactive 2FA. Attach via `docker attach icloudpd` on pico, enter password + code, then detach with `Ctrl+P` `Ctrl+Q`.

---

### homepage

**Status:** Running  
**Stack ID:** 82 (git-backed, `pico/homepage/compose.yaml`, since 2026-10-28)  
**Created:** 2026-05-17 as stack 60; that stack was later lost and the container ran
unmanaged on `:latest` (stuck on v1.13.1) until it was re-created from git on 2026-10-28.

**Containers:**

| Container | Image                                  | Status  |
| --------- | -------------------------------------- | ------- |
| homepage  | ghcr.io/gethomepage/homepage:v2.7.0 (digest-pinned) | Running |

**Docker Compose:** (source of truth is `pico/homepage/compose.yaml`)

```yaml
services:
  homepage:
    image: ghcr.io/gethomepage/homepage:v2.7.0@sha256:…
    container_name: homepage
    restart: unless-stopped
    ports:
      - "8080:3000"
    environment:
      HOMEPAGE_ALLOWED_HOSTS: "pico:8080,pico.local:8080,192.168.4.120:8080"
      HOMEPAGE_VAR_PORTAINER_TOKEN: ${HOMEPAGE_VAR_PORTAINER_TOKEN}
    extra_hosts:
      - "pico.local:192.168.4.120"
    volumes:
      - /home/steve/dashboards/homepage/config:/app/config
      - /media/m2:/media/m2:ro
```

**Docker access:** through the `homepage-docker-proxy` sidecar (read-only container listing); `config/docker.yaml` points at `docker-proxy:2375`. Never mount `docker.sock` here: Homepage has no login on the LAN.

**Purpose:** Application dashboard with Docker widget integration.  
**Ports:** 8080 → 3000  
**LAN:** closed. `pico-lan-guard` keeps 8080, 8111 (NuraSpace) and 8001 (stats) tailnet-only, because they have no login.  
**Domain:** `homepage.stevegore.au` (via Caddy → 10.20.30.1:8080, behind GitHub OAuth `adminonly`)  
**Storage:**

| Host Path                                | Container Path         | Notes                                       |
| ---------------------------------------- | ---------------------- | ------------------------------------------- |
| `/home/steve/dashboards/homepage/config` | `/app/config`          | Dashboard config (services/widgets/etc)     |
| `/var/run/docker.sock`                   | `/var/run/docker.sock` | Docker widget (read-only)                   |
| `/media/m2`                              | `/media/m2`            | Disk space widget targets (read-only)       |

**Config files:** `services.yaml`, `settings.yaml`, `widgets.yaml`, `bookmarks.yaml`, `docker.yaml`, `kubernetes.yaml`, `proxmox.yaml` under `/home/steve/dashboards/homepage/config/`. The legacy `/home/steve/dashboards/docker-compose.yml` is no longer used for homepage (it still defines a `homarr` service that is not running).  
**Env:** `HOMEPAGE_VAR_PORTAINER_TOKEN` is injected via the Portainer stack env so the Portainer widget can show container counts.

---

### uptime-kuma

> [!IMPORTANT]
> **Migrated to OKE — this stack no longer exists on pico.** Uptime Kuma moved to
> Kubernetes on 2026-05-24/25 and switched from SQLite to a **MySQL HeatWave**
> backend on 2026-06-06. The Portainer stack (was ID 61) has been deleted; nothing
> listens on pico:3001.
>
> **Authoritative docs: [`apps/uptime-kuma/README.md`](apps/uptime-kuma/README.md).**
>
> The provisioning runbook that used to live here — stop the container, mount
> `uptime-kuma_uptime-kuma_data`, run python against `/app/data/kuma.db` — **does not
> work and will fail with "No such container".** Monitor config now lives in MySQL
> inside the OCI VCN and is written by a short-lived pod in the cluster; see the
> README. The Docker volume `uptime-kuma_uptime-kuma_data` is still on pico but is
> orphaned, holding the pre-migration SQLite DB that nothing reads.
>
> Config below is kept for reference only.

**Status:** Decommissioned on pico (was: Running)  
**Stack ID:** 61 (deleted)  
**Created:** 2026-05-17

**Containers:**

| Container   | Image                       | Status              |
| ----------- | --------------------------- | ------------------- |
| uptime-kuma | louislam/uptime-kuma:1      | Gone (now on OKE)   |

**Docker Compose:**

```yaml
services:
  uptime-kuma:
    image: louislam/uptime-kuma:1
    container_name: uptime-kuma
    restart: unless-stopped
    ports:
      - "3001:3001"
    environment:
      TZ: Australia/Sydney
    volumes:
      - uptime-kuma_data:/app/data

volumes:
  uptime-kuma_data:
```

**Purpose:** Uptime/status monitoring (pings + heartbeat checks). **Now at
`https://uptime.stevegore.au`** (Authentik-protected), not `pico.local:3001`.  
**Status page:** **`https://status.stevegore.au`** (slug `homelab`). Wired into Homepage as
the `uptimekuma` widget, which correctly points at the in-cluster Service.  
**Monitor set:** 40 managed monitors as of 2026-07-26 (42 rows in the DB). Still covers pings,
TCP ports, Caddy-fronted public URLs, and pico's internal ports — but pico is now reached over
the Tailscale egress Service (`http://pico:9092`, …), not `extra_hosts`.  
**Notifications:** Pushover, provisioned by `scripts/setup_uptime_kuma.py` (creds from
`kv/homelab/pushover`) and linked to every managed monitor. **Not** UI-configured: from the
2026-06-06 MySQL switch until 2026-10-22 there was no notification at all, so Kuma alerted on
nothing (e.g. the 38h Vaultwarden crashloop in October).  
**Config provisioning:** see [`apps/uptime-kuma/README.md`](apps/uptime-kuma/README.md). Short
version: monitors live in MySQL on OCI HeatWave, which is only reachable from inside the
cluster, so `scripts/setup_uptime_kuma.py` runs from a short-lived pod in the `uptime-kuma`
namespace — **not** from a container on pico.

---

### ig-gallery

**Status:** Running (public gallery + hide-list admin)

**Stack ID:** 71  
**Created:** 2026-07-26

**Containers:**

| Container     | Image                | Status  |
| ------------- | -------------------- | ------- |
| ig-gallery    | nginx:1.31.3-alpine  | Running |
| gallery-admin | python:3.13.14-alpine | Running |

**Docker Compose:**

```yaml
services:
  ig-gallery:
    image: nginx:1.31.3-alpine
    container_name: ig-gallery
    restart: unless-stopped
    ports:
      - "8090:80"
    volumes:
      # Static output of build-gallery.py. Read-only: nginx never writes here.
      - /media/m2/ig-gallery:/usr/share/nginx/html:ro
      - /media/m2/ig-gallery-state:/state:ro
      - /media/m2/ig-gallery-admin/nginx.conf.template:/etc/nginx/templates/default.conf.template:ro
    environment:
      TZ: Australia/Sydney
      NGINX_ENVSUBST_FILTER: "^GALLERY_"
      GALLERY_ADMIN_KEY: ${GALLERY_ADMIN_KEY}
    depends_on:
      - gallery-admin
    healthcheck:
      test: ["CMD", "wget", "-q", "--spider", "http://localhost/index.html"]
      interval: 30s
      timeout: 5s
      retries: 3

  gallery-admin:
    image: python:3.13.14-alpine
    container_name: gallery-admin
    restart: unless-stopped
    user: "1000:1000"
    # No published port: nginx is the authenticated route to this service.
    volumes:
      - /media/m2/ig-gallery-admin/gallery-admin.py:/app/gallery-admin.py:ro
      - /media/m2/ig-gallery-state:/state
    environment:
      TZ: Australia/Sydney
      GALLERY_STATE_DIR: /state
      PYTHONUNBUFFERED: "1"
    command: ["python3", "/app/gallery-admin.py"]
    healthcheck:
      test: ["CMD", "python3", "-c", "import urllib.request; urllib.request.urlopen('http://localhost:8080/healthz', timeout=3)"]
      interval: 30s
      timeout: 5s
      retries: 3
```

**Purpose:** Serves a static masonry grid of a saved Instagram collection. The
public path stays static; a stdlib-only Python sidecar manages the admin hide
list. There is no database or JS framework.

**Ports:** 8090 (HTTP)  
**Domain:** `gallery.stevegore.au` — via Caddy → `pico:8090`. **Public, no
Authentik.** Caddy sets `X-Robots-Tag: noindex, nofollow` because the content is
a rehost of other accounts' photos; each tile credits the original account and
links back to its post.  
**Storage:**

| Host Path              | Container Path          | Notes                          |
| ---------------------- | ----------------------- | ------------------------------ |
| `/media/m2/ig-gallery` | `/usr/share/nginx/html` | Generated site, **read-only**  |
| `/media/m2/ig-gallery-state` | `/state` | `hidden.txt` + generated `hidden.css`; nginx RO, sidecar RW |
| `/media/m2/ig-gallery-admin` | `/app` and nginx template | Sidecar/config source, **read-only** |

**Content as of 2026-07-26:** 2,572 photos + 538 videos across 1,256 posts =
3,110 tiles. 137 MB of thumbnails, 3.0 MB `index.html`.

**Regenerating.** Two stages, both re-runnable:

```sh
# 1. Download/refresh originals (on the Mac -- needs Chrome's Instagram cookies,
#    which must come from a NORMAL window; incognito cookies are memory-only and
#    never hit the on-disk store that --cookies-from-browser reads).
gallery-dl --config scripts/ig-gallery.conf.json --cookies-from-browser chrome \
  -d ~/Pictures/ig-export \
  "https://www.instagram.com/kellesi/saved/renovation/17857060859295814/"

# 2. Rebuild the site, then ship it. Existing thumbnails are skipped, so a
#    rebuild after adding photos only processes the new ones.
python3 scripts/build-gallery.py ~/Pictures/ig-export ~/Pictures/ig-gallery \
  --title "Renovation"
rsync -a ~/Pictures/ig-gallery/ pico.local:/media/m2/ig-gallery/
```

To bake the current curation out of the public HTML while keeping every tile in
the admin view, copy the authoritative list from pico and pass it to the build:

```sh
scp pico.local:/media/m2/ig-gallery-state/hidden.txt \
  ~/Pictures/ig-gallery-hidden.txt
python3 scripts/build-gallery.py ~/Pictures/ig-export ~/Pictures/ig-gallery \
  --title "Renovation" --hidden-list ~/Pictures/ig-gallery-hidden.txt
rsync -a ~/Pictures/ig-gallery/ pico.local:/media/m2/ig-gallery/
```

**Hide-list administration.** `/admin.html` is available without a key from the
home public IP and from direct LAN/tailnet requests to pico. From elsewhere, use
`https://gallery.stevegore.au/admin.html?key=<key>`. The key is generated with
`openssl rand -hex 24`, stored in Vaultwarden, and configured only as the
Portainer stack environment variable `GALLERY_ADMIN_KEY`; it is never committed.
The home public IP is likewise supplied as `GALLERY_ADMIN_IP` rather than being
baked into the template.
nginx returns 404 for unauthenticated admin/API requests. The sidecar has no
published port and also requires nginx's `X-Gallery-Auth: ok` header.

The authoritative state is `/media/m2/ig-gallery-state/hidden.txt`, one media ID
per line. It is deliberately outside the rsync target. Hand edits are supported:
`gallery-admin` notices them within about five seconds and atomically regenerates
`hidden.css`. To deploy the admin components:

```sh
ssh pico.local 'mkdir -p /media/m2/ig-gallery-state /media/m2/ig-gallery-admin'
scp scripts/gallery-admin.py pico.local:/media/m2/ig-gallery-admin/
scp scripts/ig-gallery-nginx.conf.template \
  pico.local:/media/m2/ig-gallery-admin/nginx.conf.template
```

Then redeploy Portainer stack 64 with the compose above. On first deployment,
temporarily leave `GALLERY_ADMIN_KEY` empty and verify in `docker logs
ig-gallery` that nginx rejects the duplicate empty map key and refuses to start;
then restore the real key. This is the fail-closed check that prevents an empty
key from authenticating every keyless request. After deployment, verify public,
home-IP, LAN, and keyed access independently before curating images.

The `metadata` post-processor in `scripts/ig-gallery.conf.json` is **load-bearing**
— it writes the `<media>.json` sidecars that `build-gallery.py` reads for
`post_url`, `description`, and `width`/`height`. Without them there is no link
back to Instagram and no reflow-free layout.

**Note:** originals live at `~/Pictures/ig-export` on the Mac, deliberately
**not** under `/media/m2/photos` — that path is Immich's external library with a
filesystem watcher, and putting them there would index 3,110 scraped files into
the personal photo library.

---

## Standalone Containers (Not in Stacks)

### Portainer

**Container:** portainer-portainer-1  
**Image:** portainer/portainer-ee:2.45.2 (digest-pinned)<br>
**Status:** Running<br>
**Network:** host (all ports exposed directly)  
**Compose Config:** `~/code/infra/pico/portainer/compose.yaml`<br>
**Command:** `/portainer`  
**Mounts:**  

- `portainer_data` volume -> `/data`  
- `/etc/localtime` bind -> `/etc/localtime` (read-only)  
- `/run/docker.sock` bind -> `/var/run/docker.sock`

**Timezone:** no `TZ` env var by design — the image ships no zoneinfo, so the
`/etc/localtime` bind is what supplies the zone. See the timezone convention at
the top of this file before adding one back.

**Purpose:** Container management UI (Enterprise Edition)

**Upgrade policy:** automatic, majors included, after a 3-day soak.
`scripts/portainer-auto-update.sh` takes the cold `portainer_data` backup, deploys
and verifies. See *Portainer itself* in [`AUTO_UPDATES.md`](AUTO_UPDATES.md).

**Backup:** Portainer backs itself up to AWS S3 every night at 02:00 (Settings >
General > Back up Portainer; set in the UI, not in git). The file is password
protected, and a restore needs that password. It holds the Portainer database,
so also the stack env vars that are not in git. It does not include containers
or their volumes. To check the last run:

```bash
curl -s http://pico.local:9000/api/backup/s3/status   # want "Failed":false and a recent TimestampUTC
```

Duplicati also covers the `portainer_data` volume, but skips `portainer.db`
because Portainer keeps it locked. That is expected: the S3 backup is the
off-site copy.

---

### Home Assistant

**Migrated from HA Supervised to HA Container on 2026-08-01.** Full detail,
rationale and rollback in [`home-assistant.md`](home-assistant.md).

**Stack dir:** `/opt/ha-container` (`docker compose`, project name `homeassistant`)  
**Not Portainer-managed.** It is operated with `docker compose` directly on the
host, but its reviewed source is now `pico/homeassistant/compose.yaml`.

> Why it's the exception: it was stood up as a live migration off Supervised and
> kept outside Portainer so a poll cannot restart Home Assistant mid-cutover.
> `scripts/ha-auto-update.sh` deploys `pico/homeassistant/compose.yaml` daily at
> 06:45 with a backup first and a smoke check after. Secrets stay in
> `/opt/ha-container/.env`; never commit that file.

| Container | Image | Network | Restart |
| --------- | ----- | ------- | ------- |
| homeassistant-app    | ghcr.io/home-assistant/home-assistant (tag in Git)    | host                   | unless-stopped |
| homeassistant-db     | mariadb (tag in Git)                                  | homeassistant_default  | unless-stopped |
| homeassistant-matter | python-matter-server:stable (digest-pinned in Git)     | host                   | unless-stopped |

**homeassistant-app mounts:**

- `/opt/ha-container/config` -> `/config`  
- `/run/dbus` -> `/run/dbus` (**read-write** — required, connecting to the socket needs write access)  
- `/etc/localtime` -> `/etc/localtime` (read-only)

**homeassistant-app security:** `cap_add: NET_ADMIN, NET_RAW` and
`apparmor=unconfined`. All three are **required for Bluetooth** — the old
Supervised container got them implicitly by running privileged. Without them
BlueZ fails with `AttributeError: 'NoneType' object has no attribute 'send'`.

**homeassistant-matter command:** `--storage-path /data --paa-root-cert-dir /data/credentials --fabricid 2 --vendorid 4939`

> ⚠️ The `--fabricid 2 --vendorid 4939` args are **mandatory**. Defaults are
> fabricid 1 / vendorid 65521; with the defaults the server silently allocates a
> brand-new empty fabric and every commissioned device disappears with no error.
> Fabric data lives in `/opt/ha-container/matter-data/server-2-134b`.

**Ports:** 8123 (HA), 21063 (HomeKit bridge), 5580 (Matter), 127.0.0.1:3307 (MariaDB, loopback only)

**Storage:** `/opt/ha-container/{config,dbdata,matter-data}`; secrets in
`/opt/ha-container/.env` (mode 600). Recorder uses `!env_var HA_DB_URL` so no
password sits in `configuration.yaml`.

#### Decommissioned Supervised install

Both `hassio-supervisor.service` and `hassio-apparmor.service` are **disabled and
inactive**. Disabling only the Supervisor was insufficient: the enabled AppArmor
unit declared `Wants=hassio-supervisor.service` and resurrected the entire stack
at boot.

All seven legacy containers (`hassio_supervisor`, five `hassio_*` plugins, and
the old `homeassistant` Core) plus the `hassio` bridge network were removed on
2026-08-01. A subsequent reboot confirmed they remain absent; port 4357 is now
free. Old config remains read-only at `/usr/share/hassio/homeassistant`, and the
unreferenced Supervisor images plus `os-agent` package remain for rollback.

---

### Bitwarden (Vaultwarden) — warm standby

**Container:** bitwarden  
**Image:** vaultwarden/server:1.37.4-alpine (keep in step with `apps/vaultwarden`)  
**Stack:** `vaultwarden-standby` (id 81, git-backed `pico/vaultwarden-standby/compose.yaml`, since 2026-10-28 — before that a hand-made container on 1.36.0)  
**Status:** Running (warm standby — primary is OKE `vaultwarden` namespace)  
**Network:** bridge  
**Ports:** 8081 -> 80 (web UI and notifications)  
**Sign-ups:** disabled, like the primary (open until 2026-12-26)  
**Command:** `/start.sh`  
**Restart Policy:** always  
**Healthcheck:** `/healthcheck.sh` (interval 60s, timeout 10s)  
**Mounts:** `/usr/share/bitwarden` bind -> `/data`  
**Domain:** <https://bw2.stevegore.au> (Cloudflare Tunnel; standby only — primary is `bw.stevegore.au` on OKE)

**Sync:** Hourly systemd timer (`vw-mysql-to-sqlite.timer`) pulls MySQL HeatWave → `/usr/share/bitwarden/db.sqlite3`. Script source: `~/code/infra/scripts/vw-mysql-to-sqlite.sh` (Python/pymysql). Installed at `~/.local/bin/vw-mysql-to-sqlite.sh` (the unit's `ExecStart`). MySQL reachable at `10.0.1.51:3306` via Tailscale (oke-connector advertises `10.0.1.0/24`). Password in `~/.vw-mysql-sync.pass`.

**To install or reinstall the timer:**
```bash
# Copy script
install -m 755 ~/code/infra/scripts/vw-mysql-to-sqlite.sh ~/.local/bin/vw-mysql-to-sqlite.sh

# Copy and enable systemd units (service + timer files live in ~/code/infra/scripts/)
sudo cp ~/code/infra/scripts/vw-mysql-to-sqlite.service /etc/systemd/system/
sudo cp ~/code/infra/scripts/vw-mysql-to-sqlite.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now vw-mysql-to-sqlite.timer

# Run a one-shot sync and check logs
sudo systemctl start vw-mysql-to-sqlite.service
journalctl -u vw-mysql-to-sqlite.service -n 20 --no-pager
```

**Run sync manually (no sudo, from any user):**
```bash
bash ~/code/infra/scripts/vw-mysql-to-sqlite.sh
```

**Known issue — Diesel migration record gap (fixed 2026-05-26):** After a sync, Vaultwarden 1.36.0 may crash with `no such column: "key"` on startup. This happens because the MySQL source DB was missing migration record `20210315163412` (`rename_send_key`) — the `sends.key` column was already renamed to `akey` historically but the migration table entry was absent, so Diesel tried to re-run it and panicked. Fixed by inserting the record into both MySQL and the SQLite replica. If this recurs after a future Vaultwarden upgrade, check `__diesel_schema_migrations` for gaps against the container's expected migration list.

**Purpose:** Failover replica for `bw.stevegore.au`. Completely independent ingress path (Cloudflare Tunnel → pico-local sqlite) — survives any OKE or OCI NLB failure. Clients re-auth on failover (separate RSA keys).

---

### Duplicati

**Container:** duplicati  
**Image:** duplicati/duplicati:2.4.0.1 (digest-pinned)  
**Stack:** `duplicati` (id 83, git-backed `pico/duplicati/compose.yaml`, since 2026-10-28 — before that a hand-made `:latest` container stuck on 2.3.0.1)  
**Network:** bridge  
**Port:** 8200  
**Secrets:** `DUPLICATI__WEBSERVICE_PASSWORD` in the stack's Portainer env  
**Mounts:**  

- `/usr/share/duplicati` bind -> `/data` (Duplicati config/database)  
- `/var/lib/docker/volumes` bind -> `/docker_vols` (read-only, backs up Docker volumes)  
- `/media` bind -> `/media` (access to M.2 SSD media)  
- `/usr/share` bind -> `/usr_share` (read-only, backs up system share data)

**Purpose:** Backup and disaster recovery utility. Has read access to all Docker volumes and media storage for comprehensive backup coverage.

**Jobs** (set in Duplicati, not in git; daily from 02:00 AEDT; retention `1W:1D,4W:1W,12M:1M`):

| Job | Sources | Destination |
| --- | --- | --- |
| Docker Volumes | `/var/lib/docker/volumes` | OneDrive |
| Home Assistant | `/usr/share/hassio` | OneDrive |
| Bitwarden | `/usr/share/bitwarden` | OneDrive |
| Photos | `/media/m2/photoprism`, `/media/m2/photos/other`, and in `/media/m2/immich/uploads`: `upload`, `library`, `profile`, `backups` | Backblaze B2 |

The Immich folders were added 2026-12-27; until then its uploads and database
dumps (`backups`, written 02:00, 3 kept) were in no backup. `thumbs` and
`encoded-video` are left out because Immich can regenerate them. A folder that is
not under one of these sources is not backed up.

The Docker Volumes job always skips Portainer's locked `portainer.db`. Portainer
backs that up itself, see [Portainer](#portainer).

---

## Networks

| Network                     | Driver | Subnet          | Project             | Purpose                                      |
| --------------------------- | ------ | --------------- | ------------------- | -------------------------------------------- |
| bridge                      | bridge | 172.17.0.0/16   | (system)            | Default Docker bridge                        |
| host                        | host   | -               | (system)            | Host network (Portainer, HA, Matter)         |
| none                        | null   | -               | (system)            | No networking                                |
| hassio                      | bridge | 172.30.32.0/23  | Home Assistant      | HA supervisor and addon communication        |
| transmission_net            | bridge | 172.29.0.0/16   | (standalone)        | Shared by transmission + sonarrradarrjackett |
| transmission_transmission   | bridge | 172.23.0.0/16   | transmission        | Internal transmission stack network          |
| sonarrradarrjackett_default | bridge | 172.18.0.0/16   | sonarrradarrjackett | Default network for arr stack                |
| photoprism_default          | bridge | 172.19.0.0/16   | photoprism          | PhotoPrism + MariaDB                         |
| huggin_default              | bridge | 172.21.0.0/16   | huggin              | Huginn services                              |
| nuraspace2_default          | bridge | 172.22.0.0/16   | nuraspace2          | NuraSpace                                    |
| plex_default                | bridge | 172.24.0.0/16   | plex                | Plex                                         |
| stevegore-au_default        | bridge | 172.25.0.0/16   | stevegore-au        | ttyd terminal                                |
| gymmaster-rest_default      | bridge | 172.26.0.0/16   | gymmaster-rest      | Gym booking                                  |
| goldenboards_default        | bridge | 172.27.0.0/16   | goldenboards        | Golden Boards                                |
| stravakeeper_default        | bridge | 172.28.0.0/16   | stravakeeper        | StravaKeeper                                 |
| stravabot-rs_default        | bridge | 192.168.16.0/20 | stravabot-rs        | Strava bot                                   |
| vault_default               | bridge | 172.31.0.0/16   | vault               | Vault                                        |
| pdf_default                 | bridge | 192.168.32.0/20 | pdf                 | Stirling PDF                                 |
| immich_default              | bridge | -               | immich              | Immich server/redis/db/ML                    |
| icloudpd_default            | bridge | -               | icloudpd            | iCloud downloader (single container)         |
| homepage_default            | bridge | -               | homepage            | Homepage dashboard                           |
| uptime-kuma_default         | bridge | -               | uptime-kuma         | Uptime Kuma monitoring                       |

**Key:** The `transmission_net` network is shared across the `transmission` and `sonarrradarrjackett` stacks, allowing Sonarr/Radarr/Jackett to route traffic through the VPN-protected Transmission container.

---

## Named Volumes

### Stack Volumes

| Volume                              | Stack               | Created    | Notes                             |
| ----------------------------------- | ------------------- | ---------- | --------------------------------- |
| plex_plex-config                    | plex                | 2021-11-27 | Plex server configuration         |
| plex_plex-temp                      | plex                | 2021-11-27 | Plex transcoding temp             |
| sonarrradarrjackett_radarr-config   | sonarrradarrjackett | 2021-10-04 | Radarr configuration              |
| sonarrradarrjackett_sonarr-config   | sonarrradarrjackett | 2021-10-04 | Sonarr configuration              |
| sonarrradarrjackett_jackett-config  | sonarrradarrjackett | 2021-10-04 | Jackett configuration             |
| owncloud_files                      | owncloud            | 2021-05-22 | OwnCloud file storage (orphaned)  |
| owncloud_mysql                      | owncloud            | 2021-05-22 | OwnCloud MariaDB data (orphaned)  |
| owncloud_redis                      | owncloud            | 2021-05-22 | OwnCloud Redis data (orphaned)    |
| huggin_mysqldata                    | huggin              | 2023-12-16 | Huginn MySQL data                 |
| stevegore-au_homedir                | stevegore-au        | 2023-07-06 | tmpfs, 500M, uid/gid 222          |
| stevegore-au_tmpdir                 | stevegore-au        | 2023-07-06 | tmpfs, 500M                       |
| pdf_stirling-pdf-config             | pdf                 | 2024-05-06 | Stirling PDF configuration        |
| transmission-wg_transmission_config | transmission-wg     | 2025-05-05 | WG Transmission config (orphaned) |
| stravabot-rs_stravabot-rs-data      | stravabot-rs        | 2026-01-26 | Strava bot progress data          |
| icloudpd_icloudpd_cookies           | icloudpd            | 2026-05-17 | iCloud auth session cookies       |
| uptime-kuma_uptime-kuma_data        | *(none — orphaned)* | 2026-05-17 | **Orphaned.** Pre-2026-06-06 SQLite DB from before the OKE/MySQL migration. Nothing reads it; safe to delete once you're satisfied the OKE history is intact |

### Standalone Volumes

| Volume         | Created    | Notes                     |
| -------------- | ---------- | ------------------------- |
| portainer_data | 2021-05-29 | Portainer data/config     |

### Legacy Volumes

| Volume                        | Created    | Notes                           |
| ----------------------------- | ---------- | ------------------------------- |
| stirling-pdf_pdf-logs         | 2024-05-06 | From older PDF deployment       |
| stirling-pdf_pdf-config       | 2024-05-06 | From older PDF deployment       |
| stravabot-rs_stravakudos-data | 2026-01-26 | From previous stravabot version |

**Note:** There are also 24 anonymous volumes (SHA256 hash names) that are likely orphaned from container recreations and could be cleaned up with `docker volume prune`.

---

## Ports in Use

| Port  | Service               | Container                         | Protocol |
| ----- | --------------------- | --------------------------------- | -------- |
| 2283  | Immich                | immich-immich-server-1            | TCP      |
| 2342  | PhotoPrism            | photoprism-photoprism-1           | TCP      |
| 3005  | Plex Companion        | plex                              | TCP      |
| 3012  | Vaultwarden WebSocket | bitwarden                         | TCP      |
| 3307  | HA MariaDB            | homeassistant-db (127.0.0.1 only) | TCP      |
| ~~4357~~ | ~~HA Observer~~     | *(removed — port free)*           | —        |
| 5580  | Matter Server         | homeassistant-matter              | TCP      |
| 7878  | Radarr                | radarr                            | TCP      |
| ~~3001~~ | ~~Uptime Kuma~~    | *(migrated to OKE — port free)*   | —        |
| 8080  | Homepage              | homepage                          | TCP      |
| 8081  | Vaultwarden HTTP      | bitwarden                         | TCP      |
| 8082  | Strava Bot            | stravabot-rs                      | TCP      |
| 8083  | Stirling PDF          | pdf-stirling-pdf-1                | TCP      |
| 8090  | Instagram Gallery     | ig-gallery                        | TCP      |
| 8111  | NuraSpace             | nuraspace2-nuraspace-1            | TCP      |
| ~~8112~~ | ~~GymBooking~~     | *(migrated to OKE — port free)*   | —        |
| 8123  | Home Assistant        | homeassistant-app                 | TCP      |
| ~~8180~~ | ~~StravaKeeper~~   | *(migrated to OKE — port free)*   | —        |
| 8200  | Duplicati             | duplicati                         | TCP      |
| 8324  | Plex Roku             | plex                              | TCP      |
| 8788  | ttyd Terminal         | stevegore-au-ttyd-1               | TCP      |
| 8844  | OwnCloud (stopped)    | owncloud_server                   | TCP      |
| 8989  | Sonarr                | sonarr                            | TCP      |
| 9092  | Transmission Proxy    | transmission-transmission-proxy-1 | TCP      |
| 9117  | Jackett               | jackett                           | TCP      |
| 21063 | HomeKit Bridge        | homeassistant-app                 | TCP      |
| 32400 | Plex Primary          | plex                              | TCP      |
| 32410 | Plex GDM              | plex                              | UDP      |
| 32412 | Plex GDM              | plex                              | UDP      |
| 32413 | Plex GDM              | plex                              | UDP      |
| 32414 | Plex GDM              | plex                              | UDP      |
| 32469 | Plex DLNA             | plex                              | TCP      |

**Host network mode** (all ports on host): Portainer, homeassistant-app,
homeassistant-matter

---

## Container Health Status

| Container                   | Health  | Method                          |
| --------------------------- | ------- | ------------------------------- |
| bitwarden                   | healthy | Built-in healthcheck            |
| plex                        | healthy | Built-in healthcheck            |
| gymmaster-rest-gymbooking-1 | healthy | Built-in healthcheck            |
| transmission-transmission-1 | healthy | Built-in healthcheck (autoheal) |
| addon_a0d7b954_vscode       | healthy | Built-in healthcheck            |
| homepage                    | healthy | Built-in healthcheck            |
| immich-immich-server-1      | healthy | Built-in healthcheck            |
| immich-immich-redis-1       | healthy | Built-in healthcheck            |
| immich-immich-database-1    | healthy | Built-in healthcheck            |
| All others                  | none    | No healthcheck configured       |

---

## Bind Mount Paths

Summary of all host filesystem paths used by containers:

| Host Path                              | Container(s)                 | Purpose                                 |
| -------------------------------------- | ---------------------------- | --------------------------------------- |
| `/srv/movies`                          | radarr, plex                 | Movie library                           |
| `/srv/tv`                              | sonarr, plex                 | TV show library                         |
| `/var/lib/transmission`                | transmission, radarr, sonarr | Torrent download directory              |
| `/media/m2/photos`                     | photoprism, immich-server    | Photo originals (M.2 SSD); read-only into immich |
| `/media/m2/photoprism/storage`         | photoprism                   | PhotoPrism cache/sidecar (M.2 SSD)      |
| `/media/m2/photoprism/database`        | photoprism-mariadb           | PhotoPrism MariaDB data (M.2 SSD)       |
| `/media/m2/immich/uploads`             | immich-server                | Immich-generated data/thumbnails        |
| `/media/m2/immich/database`            | immich-database              | Immich Postgres data (M.2 SSD)          |
| `/media/m2/immich/ml-cache`            | immich-machine-learning      | Immich ML model cache (CLIP, faces)     |
| `/media/m2/photos/iphone/steve`        | icloudpd                     | iCloud photo download destination       |
| `/var/nura`                            | nuraspace                    | NuraSpace app data                      |
| `/var/elixr`                           | gymbooking                   | Gym booking data                        |
| `/var/goldenboards`                    | goldenboards                 | Golden Boards data                      |
| `/var/stravakeeper`                    | stravakeeper                 | StravaKeeper data                       |
| `/var/stravabot-rs/.strava-auth-token` | stravabot-rs                 | Strava OAuth token (read-only)          |
| `/usr/share/bitwarden`                 | bitwarden                    | Vaultwarden data                        |
| `/usr/share/duplicati`                 | duplicati                    | Duplicati config/database               |
| `/opt/ha-container`                    | Home Assistant (all)         | HA Container stack: config, dbdata, matter-data |
| `/usr/share/hassio`                    | *(decommissioned)*           | Old HA Supervised root — read-only reference, kept for rollback |
| `/var/lib/docker/volumes`              | duplicati                    | Docker volume backup source (read-only) |
| `/dev/bus/usb`                                  | plex                         | USB device passthrough                  |
| `/dev/net/tun`                                  | gluetun                      | TUN device for VPN                      |
| `/home/steve/dashboards/homepage/config`         | homepage                     | Homepage dashboard config               |

---

## Custom-Built Images

These images are built locally on pico and are not available from any registry:

| Image               | Stack          | Language/Runtime    | Command                     |
| ------------------- | -------------- | ------------------- | --------------------------- |
| stravabot-rs:latest | stravabot-rs   | Rust                | `/app/stravabot`            |
| gymbooking2         | gymmaster-rest | Python (Poetry)     | `poetry run python main.py` |
| stravakeeper        | stravakeeper   | Go                  | `./main`                    |
| nuraspace           | nuraspace2     | Python (Poetry)     | `poetry run python app.py`  |
| goldenboards        | goldenboards   | Go                  | `/app/goldenboards`         |
| stevegore/ttyd      | stevegore-au   | Custom (ttyd + zsh) | `ttyd ... zsh`              |

---

## Summary

This Portainer instance manages a comprehensive home infrastructure on pico:

### Media & Entertainment

- **Plex** - Media streaming server (healthy, M.2 storage)  
- **Transmission** (OpenVPN) - Torrent downloading with Windscribe VPN (healthy)  
- **Sonarr/Radarr** - TV and movie automation via transmission_net (10 and 8 indexers respectively)  
- **Jackett** - Torrent indexer aggregation with FlareSolverr for Cloudflare bypass  
- **FlareSolverr** - Cloudflare challenge solver for Jackett indexers

### Smart Home

- **Home Assistant** - HA Container (`docker compose` at `/opt/ha-container`) with its own MariaDB and Matter server. Migrated from Supervised 2026-08-01; add-ons dropped.

### Cloud & Storage

- **OwnCloud** - Cloud storage (stopped, volumes retained)  
- **PhotoPrism** - Photo library with AI features, nightly auto-indexing via Chadburn  
- **Immich** - Photo library (alternative to PhotoPrism), shares `/media/m2/photos` read-only as external library  
- **icloudpd** - Continuous iCloud Photos sync to `/media/m2/photos/iphone/steve` (hourly poll)  
- **Uptime Kuma** - Uptime/heartbeat monitoring on port 3001  
- **Duplicati** - Backup utility with access to all Docker volumes and media

### Security & Access

- **Vaultwarden** - Warm standby at `bw2.stevegore.au`; primary is OKE (`bw.stevegore.au`). Hourly sync from MySQL HeatWave via `vw-mysql-to-sqlite.timer`. Was broken 2026-06-06 → 2026-08-01 (stale Tailscale route approval; the timer fired fine but the service could not reach `10.0.1.51`) — fixed 2026-08-01, first successful sync that day. See architecture-proposal.md §7.1.1 for the failure mode, which recurs on every cluster rebuild unless the ACL `autoApprovers` entry is in place.
- **Homepage** - Application dashboard at `homepage.stevegore.au` (port 8080, GitHub OAuth)

### Automation & Utilities

- **Huginn** - Workflow automation with threaded worker and phpMyAdmin  
- **Stirling PDF** - PDF manipulation and conversion

### Custom Applications

- **GymBooking** - Gym reservation system (Python, healthy)  
- **StravaKeeper** - Strava data archiver (Go)  
- **StravaBot-rs** - Strava automation (Rust)  
- **NuraSpace** - Custom application (Python)  
- **GoldenBoards** - Custom application (Go, no ports)  
- **ttyd** - Web terminal access — migrated to OKE (`apps/ttyd`); pico stack stopped 2026-06-03

**Last Updated:** 2026-06-03
