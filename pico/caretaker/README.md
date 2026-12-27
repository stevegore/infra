# Caretaker

A container on pico that watches the homelab and fixes what breaks, using Claude
Code. Set up 2026-12-27 under the policy in [AUTO_UPDATES.md](../../AUTO_UPDATES.md):
nothing waits for Steve, failures are fixed forward.

## How it works

| Step | What happens |
| --- | --- |
| Every 5 min | Runs `scripts/smoke.py pico` and `oke` from `main`. No Claude usage |
| Docker reports a crash, OOM or failed healthcheck | Runs the checks early |
| A service fails two rounds in a row | Starts Claude Code with the failing checks |
| 07:30 daily | Starts Claude Code for a sweep: disk, restart loops, certificates, backups, stuck PRs, GitHub security alerts on all of Steve's own repos |
| A run ends | Pushover message; an uneventful sweep sends nothing |

A failure is investigated once, then left until it recovers. Limits: 6 incident
runs a day, 2 per service per day, 40 minutes per run. They count towards
the Claude subscription's usage.

Uptime Kuma (on OKE) still covers pico being down. The 5-minute smoke cron on
pico pages if the caretaker itself stops.

## Access

| Area | Access | Enforced by |
| --- | --- | --- |
| Docker on pico | Full, so in effect root on pico | - |
| Home Assistant, Portainer | Full API | - |
| OKE | Read all but Secrets; delete pods; restart workloads; sync apps | RBAC and admission policies in [`apps/caretaker`](../../apps/caretaker) |
| This repo | Auto-merging PRs | The GitHub token's scope |
| Steve's other repos | PRs it merges once their CI passes (allowed 2026-12-27) | The GitHub token's scope |
| Vault, Terraform, deleting volumes, databases or backups | None | Its instructions and [`guard.py`](../../images/caretaker/guard.py), which is a firm rule, not a barrier: root on pico could get round it |

It reads logs, and outsiders can write into logs. That is why the last row
exists and why the cluster limits are enforced by the cluster.

The commands Claude runs can see its own tokens (Claude, GitHub, Home Assistant,
Portainer, cluster). If one may have leaked, rotate all five.

## Credentials

Files in `~/.config/caretaker` on pico, mode 0600, read at each use:

| File | What | Rotate |
| --- | --- | --- |
| `claude.token` | From `claude setup-token` | Yearly |
| `github.token` | Fine-grained PAT for all of Steve's repos: Contents, Pull requests, Workflows read+write; Actions, Dependabot alerts, Code scanning alerts, Secret scanning alerts read | On expiry |
| `kubeconfig` | ServiceAccount `caretaker/caretaker` | Delete Secret `caretaker-token` in ns `caretaker`, rebuild the file |
| `pushover.token`, `pushover.user` | Copies of Vault `kv/homelab/pushover` | With Vault |

Without `claude.token` it only runs the checks.

## Operating it

```bash
docker logs -f caretaker          # what it sees and does
docker stop caretaker             # pause it (a redeploy starts it again)
rm ~/.config/caretaker/claude.token   # keep the checks, stop Claude
```

Full output of the last 60 runs is in `/state/runs` in the container.
Instructions to Claude: [`CARETAKER.md`](../../images/caretaker/CARETAKER.md).
A change under `images/caretaker` is built by `build-caretaker.yml` and deployed
by Renovate's digest PR.
The image is public, like this repo: never bake a credential into it.
