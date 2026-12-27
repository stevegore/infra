# Home Assistant Container stack

This is the Git source of truth for the Compose definition running from
`/opt/ha-container` on pico. Persistent data remains in that host directory;
only the Compose definition belongs in Git. Secrets stay in
`/opt/ha-container/.env` or, after Portainer conversion, in the stack's
Portainer environment. Never commit `.env`.

Merging to `main` deploys: `scripts/ha-auto-update.sh` runs daily at 06:45 on
pico, takes a verified backup, applies this file and smoke-checks the result.
Nothing is rolled back; fix forward. Details: section 3 of
[`AUTO_UPDATES.md`](../../AUTO_UPDATES.md). To deploy now:

```bash
ssh pico '~/.local/bin/ha-auto-update.sh --dry-run'
ssh pico '~/.local/bin/ha-auto-update.sh'
```

The nightly backup is installed in Steve's crontab on pico at 00:30, before the
existing 01:00 Duplicati Home Assistant job and the 04:00 HACS automation:

```bash
install -m 700 scripts/backup-ha-container.sh /home/steve/.local/bin/backup-ha-container
crontab -e
# 30 0 * * * /home/steve/.local/bin/backup-ha-container >> /home/steve/.local/state/ha-container-backup.log 2>&1
```
