# Automatic Updates

Everything in the homelab that can update itself, does. This file is the map of
what updates what, how each upgrade is checked, and how to stop it.

Set up 2026-07-31. **Policy since 2026-12-27: nothing waits for Steve.** Every
update merges and deploys on its own, [`scripts/smoke.py`](scripts/smoke.py)
checks the service afterwards, and a failure pages. Failures are **fixed
forward** (newer version or config change through git), never rolled back.

---

## The three pipelines

| Surface | Mechanism | Cadence | Lands via |
| --- | --- | --- | --- |
| OKE apps, Helm charts, Terraform providers, GitHub Actions | **Renovate** (`renovate.json`) | nightly 01:00–06:00 AEST | PR → automerge → `argocd-sync.yml` |
| pico Docker stacks | **Renovate** + git-backed Portainer stacks | nightly, then Portainer polls every 5 min | PR → automerge → Portainer redeploy |
| Portainer control plane | **Renovate** + `portainer-auto-update` timer on pico | nightly scan, 3-day soak, deploy 06:30 | PR → automerge → cold backup → Compose redeploy |
| Home Assistant HACS integrations/cards/themes | HA automation `Auto-update: HA core, Apps and HACS` | nightly 04:00 | `update.install` |
| Home Assistant Core, Matter and MariaDB containers | **Renovate** + `scripts/ha-auto-update.sh` on pico | nightly scan, deploy 06:45 | PR → automerge → pull → verified backup → Compose deploy → smoke check |
| pico OS packages (incl. Docker CE, Tailscale, cloudflared, Vault CLI) | `unattended-upgrades` | daily 05:30–06:00, reboot 05:00 | apt |

Everything routes through this repo except the HACS automation and apt.

When a check fails, the [caretaker](pico/caretaker/README.md) on pico starts Claude
Code to find the cause and fix it, and messages Steve with the result.

---

## 1. Renovate

Config: [`renovate.json`](renovate.json) · Workflow: [`.github/workflows/renovate.yml`](.github/workflows/renovate.yml)

Covers Helm, containers, Terraform providers, Actions, and the pinned ArgoCD
upstream release via built-in and custom managers:

| Manager | Files |
| --- | --- |
| `helmv3` | `apps/*/Chart.yaml`, `cilium/Chart.yaml` — upstream chart versions |
| `helm-values` | `apps/*/values.yaml` — image repository/tag pairs |
| `docker-compose` | `pico/*/compose.yaml` — every pico stack image |
| `dockerfile` | `apps/caddy/Dockerfile` |
| `github-actions` | `.github/workflows/*` |
| `terraform` | `terraform/*.tf` — provider constraints |
| `regex` (custom) | bare template images plus `ARGOCD_VERSION` in `bootstrap/argocd-init.sh` |

Routine updates self-merge only after `.github/workflows/validate.yml` proves
that Renovate config, Helm dependencies/rendering, Compose definitions, and
Terraform configuration are valid.

### What does NOT self-merge

One thing, because merging it deploys nothing:

| Held | Why | What would remove the hold |
| --- | --- | --- |
| ArgoCD | Applied by `bootstrap/argocd-init.sh`, which needs `kubectl` (home IP only) | ArgoCD managing its own install manifest |

The custom `caddy` and `garmin-mcp` images are not held:
[`build-images.yml`](.github/workflows/build-images.yml) rebuilds them when their
Dockerfile changes on `main`, tests the image, pushes it to OCIR and commits the
new tag, which ArgoCD then deploys. Its `OCIR_USERNAME` / `OCIR_TOKEN` repo
secrets are copies of Vault `kv/oci/ocir`; rotating that means updating both.

### Version limits

`allowedVersions` where a tag bump cannot work because the new version refuses
the existing data or database. Renovate offers nothing past the limit.

| Limit | Why | To lift it |
| --- | --- | --- |
| Immich Postgres stays on 16 | Plain container on a raw data directory; 17+ will not start on it | Dump and reload into a new directory |
| Home Assistant `<2027.3` | 2027.3 drops non-LTS MariaDB and the recorder is on 13.x | Move the database to a version HA lists as supported |
| Huginn MySQL stays on 5.7 | 5.7 data directory (stack retired) | n/a |
| Helm in CI `<4.4` | Must stay on the Helm minor ArgoCD bundles (3.5.x = 4.2.1, 3.6.7 = 4.3.3) | Raise when an ArgoCD upgrade brings a newer Helm minor |

pg-shared has no limit: CloudNativePG runs `pg_upgrade` in place, and
`apps/databases/templates/_helpers.tpl` gives each new major its own backup path
and an immediate base backup.

### Soaks and windows

These are timers, not approvals: Portainer 3 days, deCONZ 7 days, and
nuraspace merges only outside its booking windows.

### What is ignored entirely

- **Self-built images** — `syd.ocir.io/**`, `docker.io/stevegore/**`, and the
  bare local images of the deliberately stopped stacks (`stravakeeper`,
  `gymbooking2`). These are tagged with git SHAs or exist in no registry at
  all; the GitHub Actions that build them own their versioning.
- **Not ignored: `ghcr.io/stevegore/**`** (stravabot-rs, goldenboards,
  nuraspace). Those are private GHCR images built by each app repo's CI, with
  Dependabot keeping the app current; Renovate's digest PR is what deploys a
  new build. See "Self-built pico apps" below.
- **No floating tags are ignored.** Renovate pins their registry digest, then
  opens digest PRs. That creates the Git change Portainer/ArgoCD need to deploy
  a new immutable image instead of silently drifting behind a mutable tag.

### Auth

Done — `RENOVATE_TOKEN` is set on the repo. It is a fine-grained PAT scoped to
`stevegore/infra` only, with Contents, Pull requests and Workflows read+write.
(`GITHUB_TOKEN` cannot be used: PRs opened with it cannot self-merge.)

**Vault holds the origin copy** at `kv/homelab/renovate`, field `token`. Nothing
reads it automatically — on rotation, push it back to GitHub by hand:

```bash
export VAULT_ADDR=https://vault.stevegore.au
export VAULT_TOKEN=$(cat vault-root.token)
vault kv get -field=token kv/homelab/renovate | gh secret set RENOVATE_TOKEN --repo stevegore/infra
```

`platformAutomerge` also needs **Allow auto-merge** on the repo, which is now
enabled (along with delete-branch-on-merge, since Renovate creates a lot of
branches). It *also* needs a required status check on `main`: GitHub refuses to
enable auto-merge on a PR with nothing pending. The **`main: require CI`**
ruleset (2026-10-28) requires `Helm and Compose` and `Terraform`; the admin role
bypasses it, so direct pushes to `main` still work. Before it existed, every
auto-merge request was refused silently and only Renovate's in-run merge worked,
which stops after about 2 merges per run. Vault 2.2.1 sat green for a week
because of that.

Renovate is scheduled four times a night (`renovate.yml`) because GitHub starts
scheduled runs hours late. There is no `automergeSchedule`: a PR created
overnight merges whenever its CI passes.

Alternatively install the [Mend Renovate app](https://github.com/apps/renovate)
and delete the workflow; `renovate.json` is read identically either way.

`rebaseWhen: conflicted` stops Renovate rebasing the whole queue after every
merge. Real conflicts still rebase.

### Watching it

- Dependency dashboard: the repo issue titled **"Renovate: homelab update dashboard"**
- Dry run without opening PRs: `gh workflow run renovate.yml -f dryRun=true -f logLevel=debug`
- Validate a config change before pushing:
  `npx --package renovate@44.4.5 -- renovate-config-validator --strict`
- **A dashboard entry whose only "update" is its current value means Renovate can't compare that tag.**
  `plexinc/pms-docker` sat like that from July to October because Docker versioning reads its `-<githash>`
  suffix as a compatibility marker. The unpatched server was then compromised
  ([pico/plex/INCIDENT-2026-10-27.md](pico/plex/INCIDENT-2026-10-27.md)). Package rule 10 now gives it regex
  versioning; do the same for any other image whose dashboard entry looks like this.

---

## 2. pico stacks are git-backed

All 14 existing Portainer stacks were converted from inline file-editor stacks to
**git-backed stacks** pointing at [`pico/`](pico/) in this repo, polling every
5 minutes with `forcePullImage` on.

That gives three things the file-editor stacks did not have: Renovate can see
and bump the images, every change has a commit, and a pinned digest change
causes Portainer to redeploy an immutable image.

```
pico/
  transmission/compose.yaml
  sonarrradarrjackett/compose.yaml
  immich/compose.yaml
  ... 17 stacks
```

**Three containers sat outside this until 2026-10-28** — the Vaultwarden bw2
standby (`bitwarden`), `duplicati` and the pico-local `homepage` were plain
`docker run` containers with no stack and no compose file in git, so Renovate
never saw them and nothing re-pulled them (1.36.0, 2.3.0.1 and v1.13.1 when
found). They are now the git-backed stacks `vaultwarden-standby`, `duplicati`
and `homepage` (`pico/<name>/compose.yaml`). The pre-cutover containers were
left stopped as `<name>-pregit` with `restart=no`, and their data/inspect
backups are in `/media/m2/backups/pre-git-stacks-20261028/`. When auditing,
`docker ps` entries with no `com.docker.compose.project` label are the ones no
pipeline updates.

### Secrets

**This repo is public.** No compose file here may contain a credential.

Secrets are `${VAR}` placeholders in the committed compose file; the real values
live in the stack's Portainer Env, which is stored in Portainer's own database
and never leaves pico. Stacks with placeholders:

| Stack | Vars |
| --- | --- |
| `transmission` | `OPENVPN_USERNAME`, `OPENVPN_PASSWORD` |
| `huggin` | `MYSQL_ROOT_PASSWORD`, `APP_SECRET_TOKEN` |
| `immich` | `DB_PASSWORD` |
| `stravakeeper` | `MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `STRAVA_CLIENT_SECRET`, `STRAVA_VERIFY_TOKEN` |
| `plex` | `PLEX_CLAIM` |
| `icloudpd`, `icloudpd-kellesi` | `ICLOUD_USERNAME` |
| `ig-gallery` | `GALLERY_ADMIN_KEY`, `GALLERY_ADMIN_IP` |
| `duplicati` | `DUPLICATI__WEBSERVICE_PASSWORD` |
| `homepage` | `HOMEPAGE_VAR_PORTAINER_TOKEN` (empty — the Portainer widget has never had a token) |
| `nuraspace2` | `PUSHOVER_API_TOKEN`, `PUSHOVER_USER_TOKEN` (copied from pico `~/code/nuraspacepy/config_secrets.py`) |

### Self-built pico apps

`stravabot-rs`, `goldenboards` and `nuraspace2` run images built by their own
private repos (`stevegore/stravabot-rs`, `stevegore/goldenboards`,
`stevegore/deskbooking`) — never on pico. Each repo has:

| File | Does |
| --- | --- |
| `.github/workflows/docker-publish.yml` | tests → build `linux/amd64` → push `ghcr.io/stevegore/<img>:latest` + `:<sha>` on `main` (build-only on PRs); keeps 5 versions |
| `.github/dependabot.yml` | weekly (Mon 03:00) app deps, digest-pinned base image, Actions |
| `.github/workflows/dependabot-automerge.yml` | squash-merges non-major Dependabot PRs after the build passes, then dispatches the `main` build |

The packages are **private**. One classic PAT with only `read:packages`
(Vault `kv/homelab/ghcr-read`) is used twice: as Portainer registry
`ghcr-stevegore` (pulls) and as this repo's `GHCR_READ_TOKEN` secret (Renovate
host rule). Rotating it means updating both.

Private packages count against the GitHub account's Packages storage and
transfer quota — keep images small (goldenboards went 1.1 GB → slim
multi-stage) and the 5-version cleanup in place.

To change one: Portainer → Stacks → *stack* → Environment variables → Update.
Do **not** put the value in the compose file.

### Converting / re-converting a stack

[`scripts/portainer-stacks-to-git.py`](scripts/portainer-stacks-to-git.py).
Portainer has no in-place "convert to git" operation, so the script deletes and
recreates each stack. That removes **containers only** — named volumes, external
volumes and bind mounts (where all pico data lives) are untouched.

```bash
./scripts/portainer-stacks-to-git.py --dump-env > /tmp/stack-env.json   # fill in values
./scripts/portainer-stacks-to-git.py --env-file /tmp/stack-env.json --stack pdf   # dry run
./scripts/portainer-stacks-to-git.py --env-file /tmp/stack-env.json --stack pdf --apply
```

Dry run is the default. Every stack is snapshotted to `/tmp/portainer-rollback/`
before deletion; restore one with `--rollback /tmp/portainer-rollback/pdf.json --apply`.
Those snapshots contain the pre-migration inline secrets and are written `0600` —
keep them out of the repo, and note `/tmp` does not survive the 05:00 reboot.

**Stopped stacks stay stopped.** Creating a stack from a repo deploys it, so the
script records each stack's Portainer `Status` and re-stops anything that was
not running. Two stacks are deliberately stopped and should stay that way:

| Stack | Why it is off | Stays down? |
| --- | --- | --- |
| `stravakeeper` | `strava.stevegore.au` is served by the OKE `strava-keeper` app. | Yes — `restart: unless-stopped` |
| `gymmaster-rest` | Superseded by the OKE `gym-booker` app. | Yes — `restart: unless-stopped` |
| `icloudpd`, `icloudpd-kellesi` | Suspended 2026-12-27: both need an Apple sign-in. How to resume: `portainer.md`. | Yes — `restart: unless-stopped` |

Both were verified on 2026-08-01: their composes use `restart: unless-stopped`,
their containers no longer exist on the host, and they stayed down across the
reboot that morning. Ports `8180` and `8112` are closed.

> **Stopping a stack is not permanent if its containers are `restart: always`.**
> Docker restarts those on boot regardless of the Portainer stack's status — a
> reboot brought the ttyd stack back up, listening on `:8788`, after it had been
> stopped. For something that must never run again, **delete the stack and remove
> its `pico/<name>/` directory**, which is what was done to `stevegore-au`
> (ttyd now runs only on OKE, where it has the CiliumNetworkPolicy, the
> egress-lockdown init container and dropped capabilities). Check
> `restart:` in the compose file before relying on a stop.

If a future run brings something unexpected up,
`POST /api/stacks/<id>/stop?endpointId=1`.

### Portainer itself

Portainer is intentionally **not** one of the stacks it manages — it cannot
safely replace its own container through its own git polling. Its source is
[`pico/portainer/compose.yaml`](pico/portainer/compose.yaml), and since
2026-10-23 it is deployed automatically (the pipeline was written 2026-09-28,
but the systemd units weren't installed until 2026-10-23; if Portainer lags the
pin, check the timer exists first):

1. Renovate opens the bump; it automerges, majors included, after CI and a
   **3-day `minimumReleaseAge` soak**.
2. [`scripts/portainer-auto-update.sh`](scripts/portainer-auto-update.sh) runs
   daily at 06:30 as `steve` from `portainer-auto-update.timer`. It syncs a
   dedicated clone (`~/.local/state/portainer-auto-update/infra`, never the
   working copy), and if the pin differs from the running image it:
   - **refuses to downgrade** (exits non-zero → Pushover);
   - **pulls first**, so a registry failure leaves Portainer running;
   - stops Portainer and writes a verified cold backup of `portainer_data` to
     `/opt/portainer/backups/` (keeps the newest 5);
   - runs `docker compose up -d`, waits for the API to report the new version,
     and checks endpoints and stacks are still visible.
3. Any failure exits non-zero and `OnFailure=pushover-failure@%n.service` pages.

Portainer's own `AutoPatchSettings` is **disabled** (2026-09-28). It upgraded
the control plane in place without touching git, which produced the drift
behind the 2026-09-05 downgrade outage. Keep it off: two writers to one
database is the failure mode this pipeline exists to remove.

Useful commands:

```bash
~/.local/bin/portainer-auto-update --dry-run      # what would happen now
journalctl -u portainer-auto-update.service -n 50  # last runs
sudo bash scripts/install-portainer-auto-update.sh # (re)install script + units
```

Rollback after a bad upgrade is manual, because the new binary has already
migrated the database and the old one refuses to start against it: stop
Portainer, restore the newest `/opt/portainer/backups/portainer_data-*` tarball
into the volume, set the old tag/digest in the compose file, and deploy with
`docker compose -p portainer -f pico/portainer/compose.yaml up -d`. Commit the
pin in the same breath, or the next timer run (correctly) refuses the
"downgrade" and pages.

The verified 2.33.6 rollback set created before the 2026-08-01 upgrade to
2.39.5 LTS is:

- `~/.local/state/infra/portainer-backups/portainer_data-pre-2.39.5-20260801T165103+1000.tar.gz`
- `~/.local/state/infra/portainer-backups/compose-pre-2.39.5-20260801T165103+1000.yaml`
- archive SHA-256: `153fb008e8fd5991470cc87f0a444d48f7cc3bd44936fdef5e0e39601f3f9731`

The archive is mode `0600`; `gzip -t` passed and `./portainer.db` was confirmed
inside it before the new container was started. The upgrade preserved the
instance ID, endpoint, and all 14 stack names/statuses; the public and direct
Uptime Kuma monitors both returned to green.

---

## 3. Home Assistant

> **HA moved from Supervised to Container on 2026-08-01.** That splits its
> updates across two mechanisms — the automation below no longer covers core.

Automation: **`automation.auto_update_ha_core_apps_and_hacs`**, nightly at 04:00.
It installs every pending `update.*` entity, which in Container mode means
**HACS only** — integrations, Lovelace cards and themes.

### What Container mode removed

Without a Supervisor these entities no longer exist, so nothing installs them:

| Gone | Now handled by |
| --- | --- |
| `update.home_assistant_core_update` | the image tag in the compose file (see below) |
| `update.home_assistant_supervisor_update` | n/a — no Supervisor |
| add-on entities (mariadb, phpmyadmin, matter_server, studio_code_server) | plain compose services; add-ons do not exist in Container mode |

Core, Matter Server and MariaDB are now defined in
`pico/homeassistant/compose.yaml`, with the deployed copy at
`/opt/ha-container/compose.yaml`. It is not a Portainer stack, so
[`scripts/ha-auto-update.sh`](scripts/ha-auto-update.sh) deploys it, daily at
06:45 from steve's crontab on pico. When git differs from the host it:

1. refuses to go backwards (HA and MariaDB cannot read newer data);
2. pulls every image before touching anything;
3. records which integrations are loaded, then runs
   `scripts/backup-ha-container.sh` (MariaDB dump, config, Matter; verified);
4. stops HA first if MariaDB is changing, then runs `docker compose up -d`;
5. smoke-checks for up to 15 minutes, including that every integration loaded
   before is loaded again.

Any failure pages through Pushover and leaves the new version in place. Log:
`~/.local/state/ha-auto-update.log`. Before this existed, merging a PR deployed
nothing: HA sat on 2026.10.4 until 2026-12-27, which also blocked HACS updates
that needed a newer HA.

### The backup bit

`update.install` takes `backup: true` only where the entity advertises
`UpdateEntityFeature.BACKUP`, which is **bit 8** — not bit 1 (that is `INSTALL`,
set on every update entity). Passing `backup: true` to an entity that lacks it
errors. Every current entity is `sf=23`, so backup is always false in practice.

### Held back

**`device_class: firmware`** — currently the three eero mesh nodes. Flashing
every router in the house unattended has no remote recovery path if it goes
wrong, and firmware cannot be rolled back. The exclusion is by device class, so
any future firmware entity is caught automatically.

To pause: turn the automation off.

---

## 4. pico OS packages

`unattended-upgrades`, configured by
[`scripts/setup-host-auto-updates.sh`](scripts/setup-host-auto-updates.sh) via a
drop-in at `/etc/apt/apt.conf.d/52homelab-auto-upgrades`.

The stock config only allowed the release and `-security` pockets, which meant
ordinary package updates in `-updates` were never applied. The drop-in adds
`-updates` plus the signed Tailscale stable origin, enables unused-kernel and
unused-dependency removal, pins the upgrade window to **05:30–06:00** (timer
drop-ins `homelab-window.conf` on `apt-daily-upgrade.timer`, plus
`apt-daily.timer` at 05:00/17:00 + ≤20m so lists are fresh; stock is
06:00–07:00 with lists up to 12h stale), and turns on
automatic reboot at 05:00 (verified safe — pico has no LUKS, so an unattended
boot cannot hang on a passphrase prompt).

**Third-party apt repos are managed by the same script**, as deb822 `.sources`:
Tailscale (`pkgs.tailscale.com`, suite = release codename), Docker CE
(`download.docker.com`, suite = release codename), cloudflared
(`pkg.cloudflare.com`, suite `any`) and HashiCorp (`apt.releases.hashicorp.com`,
suite = codename; the `vault` CLI the token-sync and Pushover scripts use). All
four origins are allowed unattended; HashiCorp's is matched on `site=` because
its Release file only says "Artifactory".
cloudflared's package doesn't restart its own service, so a `DPkg::Post-Invoke`
hook (`/usr/local/sbin/homelab-restart-replaced`) restarts `cloudflared.service`
whenever its running binary has been replaced on disk.

> **Re-run the script after every `do-release-upgrade`.** The 24.04→26.04
> upgrade disabled `tailscale.list`, so the allowed Tailscale origin matched
> nothing and tailscaled silently stopped updating (stuck on 1.102.3). Until
> 2026-10-27 cloudflared had no repo at all: a 2023.8.2 one-off `.deb` with
> `--no-autoupdate` and a disabled `cloudflared-update.timer` (now removed).
> Docker's repo was disabled by the same upgrade (engine stuck on noble's
> 29.0.1); since 2026-10-27 it is a managed `docker.sources` too.

**Docker CE is auto-updated** (decided 2026-10-27). Every engine upgrade
restarts `dockerd` and therefore every container on pico, in the unattended-upgrades
window (05:30–06:00), and brings back any `restart: always` container that was
only stopped — which is why stacks that must stay down are deleted, not stopped.
Docker's Release file has no `Codename`, so its origin is matched on
`archive=` (the suite), not `codename=`.

Major Ubuntu release upgrades remain reviewed operations. The current
24.04→26.04 preparation, private baseline capture, rollback, and verification
steps are in [`pico/UPGRADE-26.04.md`](pico/UPGRADE-26.04.md).

`sudo` on pico requires a password, so this cannot be applied remotely:

```bash
scp scripts/setup-host-auto-updates.sh pico.local:/tmp/
ssh -t pico.local 'sudo bash /tmp/setup-host-auto-updates.sh'
```

### Disk

The same script installs a **weekly Docker prune** (`docker-prune.timer`,
Sundays 04:30). This exists because of the rest of the pipeline: Renovate bumps
tags and Portainer force-pulls, so every update leaves the old image behind. At
setup time pico held 20.6 GB of reclaimable images and 2.8 GB of build cache
with 55 GB free on a root filesystem at 88%.

It prunes **images and build cache only**, keeping the last 7 days so a
rollback does not need a re-pull. It never touches volumes —
`docker system prune --volumes` on pico would destroy live application data.

---

## 5. raspberrypi (deCONZ)

Rebuilt 2026-11-06 on Raspberry Pi OS Lite 64-bit; see
[`raspberrypi/README.md`](raspberrypi/README.md). Everything is set up by
`raspberrypi/bootstrap.sh`:

- **OS, Raspberry Pi firmware, Docker CE:** unattended-upgrades (Debian release,
  `-updates`, `-security`, the Raspberry Pi archive, Docker CE), upgrade window
  04:00–04:20, automatic reboot at 04:30 when one is needed.
- **deCONZ:** `raspberrypi/deconz/compose.yaml`, digest-pinned. Renovate automerges
  bumps after a 7-day soak; `deconz-gitops.timer` on the Pi fast-forwards a sparse
  clone of this repo and runs `docker compose up -d` every 5 minutes. Not Portainer.
- **Failure alerting:** `deconz-gitops` and `apt-daily-upgrade` failures mark the
  Uptime Kuma push monitor **deCONZ (raspberrypi)** down → Pushover; the next
  heartbeat turns it green again.

---

## 6. Smoke checks

[`scripts/smoke.py`](scripts/smoke.py): read-only, no dependencies, retries
until `--wait` runs out so slow starts and migrations are not failures.

| Where | Runs | Checks | Alert |
| --- | --- | --- | --- |
| pico | cron every 5 min: `smoke.py pico --changed` | Services whose container was replaced, plus any still failing | Pushover, once on failure and once on recovery |
| Home Assistant | `ha-auto-update.sh`, after each deploy | HA, MariaDB, Matter, compared with before the upgrade | Pushover |
| OKE | `argocd-sync.yml`, after each sync | ArgoCD Synced + Healthy for the changed apps, plus a public request where there is one. A shared layer (Caddy, Cilium, Vault, databases…) checks every app | Failed workflow run |
| OKE apps behind Authentik | Uptime Kuma `(in-cluster)` monitors, every 60 s | The backend itself; from outside only the login redirect is visible | Pushover |

"Container is Up" does not count as a pass. Examples: Immich counts assets and
pings its ML service, Transmission proves its traffic does not leave from the
home IP, HA proves the recorder wrote in the last 10 minutes, and the versions
of HA, Plex, MariaDB and Portainer must match the image tag.

```bash
ssh pico '~/.local/bin/smoke.py pico'                 # everything, a few seconds
ssh pico '~/.local/bin/smoke.py pico --only plex'     # one service
gh workflow run argocd-sync.yml -f app=all            # every OKE app (also syncs)
```

Adding a pico service means adding it to `PICO` in the script. For an OKE app,
ArgoCD health is automatic; add a probe to `OKE` if it has a public endpoint, or
an in-cluster monitor in `scripts/setup_uptime_kuma.py` if it does not.

Installed on pico as `~/.local/bin/smoke.py`; the daily HA job refreshes that
copy from `main`. Crontab:

```
*/5 * * * * flock -n /tmp/smoke.lock ~/.local/bin/smoke.py pico --changed --wait 240 --settle 15 >> ~/.local/state/smoke.log 2>&1
45 6 * * * ~/.local/bin/ha-auto-update.sh >> ~/.local/state/ha-auto-update.log 2>&1
```

---

## Not covered

- **OKE Kubernetes version and node replacement** — owned by the `homelab-tf`
  ORM stack and deliberately manual. The control plane is pinned at
  `v1.36.4` (2026-10-28); the node-pool definition is pinned to the 2026-09-18
  OL 8.10 OKE image. v1.37.0 is offered but held until Cilium supports it.
  Applying the Terraform change updates future-node configuration; cycle the two
  workers one at a time only after reviewing the ORM plan and workload health.
- **ArgoCD rollout** — Renovate opens a held PR for the pinned release. After
  merge, re-run `bootstrap/argocd-init.sh`; it rewrites the Cilium/Flannel-safe
  probes into the upstream manifest with `yq`, server-side applies it and waits
  for every ArgoCD workload (the old apply-then-patch flow broke the 3.5 upgrade).
- **The ArgoCD ApplicationSet** — not self-managed. Editing
  `argocd/applicationset.yaml` still needs a manual
  `kubectl apply --server-side --force-conflicts`.

---

## Turning it off

| Stop | How |
| --- | --- |
| All Renovate PRs | Set `"enabled": false` at the top of `renovate.json` |
| One package | Add a `packageRules` entry with `"enabled": false` |
| Automerge only (still get PRs) | Set `"automerge": false` at the top of `renovate.json` |
| pico stack redeploys | Portainer → Stacks → *stack* → turn off GitOps updates |
| Portainer control-plane upgrades | `sudo systemctl disable --now portainer-auto-update.timer` |
| HACS updates | Turn off `automation.auto_update_ha_core_apps_and_hacs` |
| HA Core, Matter and MariaDB deploys | Remove the `ha-auto-update.sh` line from steve's crontab on pico |
| apt updates | `sudo rm /etc/apt/apt.conf.d/52homelab-auto-upgrades` |
| Just the auto-reboot | Set `Unattended-Upgrade::Automatic-Reboot "false";` in that drop-in |
