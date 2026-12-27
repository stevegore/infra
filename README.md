# Homelab

This is the infrastructure I run for my household and my own projects: a Kubernetes cluster on
Oracle Cloud, a home server and a Raspberry Pi, joined by a private network. It is one person's
system, run to production habits. Changes go through git, updates ship themselves, every app is
isolated from the others, and failures page me.

![Internet traffic enters a Kubernetes cluster through Caddy and Authentik. Tailscale links the cluster to a home server and a Raspberry Pi. A Cloudflare Tunnel is a second way in.](docs/images/overview.svg)

**See it running:** [status.stevegore.au](https://status.stevegore.au) is the live status page.
[stevegore.au](https://stevegore.au) is a real shell in a locked-down container, open to anyone.
[How it is contained](#a-public-shell-on-purpose) is described below.

| At a glance | December 2026 |
| --- | --- |
| Kubernetes | 2 ARM nodes in separate fault domains, on free-tier compute |
| Applications in the cluster | 29, all deployed by Argo CD |
| Containers at home | 27, all defined in this repo |
| Dependency updates merged by pull request | More than 280 since May 2026 |

## What it does

- **Smart home:** Home Assistant, with Matter and a Zigbee mesh, and a second route in if the cluster is down.
- **Passwords:** Vaultwarden in the cloud, with a standby copy at home that syncs every hour.
- **Photos, media and files:** Immich, Plex, and file sharing with links that expire.
- **My own software:** a training-stats site, a gym-class booker, bots, and MCP servers that let
  Claude work with my own data.
- **Platform services:** single sign-on, secrets management, PostgreSQL, monitoring and network-flow visibility.

## Security

The design assumes that any one layer can fail. An attacker who gets past one control should meet
another that doesn't depend on it.

![Five layers between the internet and a secret: Caddy, Authentik, Cilium, Pod Security and Vault, and what each one stops.](docs/images/security.svg)

| Layer | What is in place | Where |
| --- | --- | --- |
| **Edge** | Only ports 80 and 443 are open to the internet. The Kubernetes API accepts my home address and the cluster's own nodes. Unpublished names get a 404. | [`apps/caddy`](apps/caddy), [`terraform`](terraform) |
| **Identity** | Admin tools without a strong login of their own sit behind Authentik, which admits one GitHub identity. Vault and Argo CD use single sign-on directly. | [`apps/authentik`](apps/authentik) |
| **Network** | App namespaces are default-deny in both directions. One reviewed table lists who may talk to whom, and Cilium enforces it. | [`network-policies.md`](network-policies.md) |
| **Workload** | Pod Security levels are enforced per namespace. App pods can't reach the cloud metadata service, so a compromised app can't borrow the node's identity. | [`apps/network-policies`](apps/network-policies), [`cilium`](cilium) |
| **Secrets** | Vault gives each app a role that reads only its own paths. An HSM-held key unseals it, traffic to it is encrypted inside the cluster, and every request is audited for 180 days. | [`vault.md`](vault.md) |
| **Cloud access** | Caddy and PostgreSQL backups each use a storage account that can reach only its own bucket. | [`terraform/service-users.tf`](terraform/service-users.tf) |
| **Home** | The server's firewall accepts new connections only from the local network and the private tailnet. | [`scripts/pico-lan-guard.sh`](scripts/pico-lan-guard.sh) |
| **Supply chain** | GitHub Actions are pinned to commits and home-server images to digests. CI has to pass before an update merges. | [`renovate.json`](renovate.json) |

### A public shell, on purpose

Anyone can open a terminal at [stevegore.au](https://stevegore.au). It is the most hostile workload
I could host, so it has the tightest box:

- It runs as an unprivileged user with a read-only filesystem and no Linux capabilities.
- It can reach the public internet, but not the cluster, the cloud metadata service or my home network.
- Those network blocks exist twice, in Cilium and in the pod's own firewall, so losing one doesn't open it.

[`verify-ttyd-hardening.py`](scripts/verify-ttyd-hardening.py) connects the way a visitor would and
tests 13 controls from inside the shell.

### An AI operator with limits

When a service fails twice in a row, the [caretaker](pico/caretaker/README.md) starts Claude Code to
find the cause and open a fix. It reads logs, and outsiders can write to logs, so it is treated as
something that could be tricked:

- In the cluster it can read everything except Secrets, delete a pod, restart a workload, or sync an app.
- RBAC can't express "restart but don't edit", so [admission policies](apps/caretaker/templates) reject anything else.
- Lasting changes go through a pull request, with CI.
- At home it has much wider access. Its rules there are guardrails, not a barrier, and its README says so.

## Engineering

### Changes ship themselves

![A release becomes a pull request, passes CI, merges, deploys and is smoke-tested. A failed check alerts and starts the caretaker, which opens a fix as another pull request.](docs/images/delivery.svg)

Updates don't wait for me, including major versions and databases. That is safe only because of what
comes after the merge: [`smoke.py`](scripts/smoke.py) asks each service to do something only a working
instance can. "The container is up" doesn't count. Failures are fixed forward instead of rolled back.

The exceptions are deliberate. Argo CD's own upgrade is applied by hand, and version limits hold back
updates that an existing database would refuse. [`AUTO_UPDATES.md`](AUTO_UPDATES.md) has the full map.

### Built to be recovered

- **PostgreSQL** archives its write-ahead log continuously and takes a daily base backup, kept for 14 days.
- **Vault** depends on an HSM key that can't be exported, so a nightly job writes a second copy of its
  secrets. The job holds only a public encryption key, so it can't read its own backups.
- **Passwords** have a standby on different hardware, with a different database and a different route in.
- **Home data**, including photo uploads, goes to off-site storage every day.

### Small budget, real constraints

The cluster has 4 ARM cores and 24 GB of memory in total. That shapes the design: one shared
PostgreSQL instance, one Vault replica, and no service mesh. Caddy, the front door, runs one replica
in each fault domain. Cilium runs on top of the provider's network instead of replacing it, and a
canary checks on each sync that policies are still enforced.

## When it goes wrong

In October 2026 an unpatched Plex server at home was compromised and ran a cryptominer for at least
nine days. The [write-up](pico/plex/INCIDENT-2026-10-27.md) covers the attack chain and the two
reasons it lasted: the update bot had silently misread Plex's version numbers, and nothing alerted
on CPU load. Both are fixed, and the host now drops outside traffic to Plex's ports.

I keep notes like that next to the configuration they changed, so the comments and docs here
often explain why something is the way it is.

## Find your way around

| Path | Contents |
| --- | --- |
| [`apps/`](apps) | One Helm chart per cluster app. Adding a folder deploys it. |
| [`argocd/`](argocd), [`bootstrap/`](bootstrap) | What Argo CD needs to start and to find everything else |
| [`cilium/`](cilium) | Network enforcement, metadata block and canary |
| [`terraform/`](terraform) | Oracle Cloud: cluster, network, keys, storage, IAM |
| [`pico/`](pico) | Docker Compose stacks for the home server |
| [`raspberrypi/`](raspberrypi) | Zigbee gateway build and recovery |
| [`images/`](images) | Container images built here |
| [`scripts/`](scripts) | Smoke checks, host hardening, provisioning, backups |

Built with Kubernetes, Argo CD, Helm, Terraform, Cilium, Caddy, Authentik, HashiCorp Vault,
CloudNativePG, Tailscale, Renovate, GitHub Actions, Docker and Home Assistant.
