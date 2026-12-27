#!/usr/bin/env bash
# Deploy pico/homeassistant/compose.yaml from stevegore/infra@main to pico.
#
#   ha-auto-update.sh            back up, deploy and smoke-check if git moved
#   ha-auto-update.sh --dry-run  say what would happen
#
# Home Assistant, Matter and MariaDB are not a Portainer stack, so merging a
# Renovate PR used to deploy nothing: HA sat on 2026.10.4 until 2026-12-27
# with 2026.12.3 (including a critical security fix) waiting in PR #200.
#
# Policy: no approval and no rollback. HA and MariaDB migrate their data on
# first start, so the old version may not run against it. A failed check pages
# and the next version or a config fix goes out through git. The backup taken
# here is for data loss, not for going back.
#
# Runs from steve's crontab (docker group, no root). See AUTO_UPDATES.md.
set -euo pipefail

DRY_RUN=0; [[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1
BIN="$HOME/.local/bin"
STATE_DIR="$HOME/.local/state/ha-auto-update"
CLONE="$STATE_DIR/infra"
HA_ROOT=/opt/ha-container
SRC="$CLONE/pico/homeassistant/compose.yaml"
STAGE=starting

log() { printf '%s %s\n' "$(date -Is)" "$*"; }
on_exit() {
  local rc=$?
  (( rc == 0 || DRY_RUN )) && return
  log "FAILED while $STAGE"
  "$BIN/pushover-notify.sh" "Home Assistant update failed" \
    "Failed while $STAGE. Not rolled back. Log: ~/.local/state/ha-auto-update.log" || true
}
trap on_exit EXIT

mkdir -p "$STATE_DIR"
exec 9>"$STATE_DIR/lock"
flock -n 9 || { log "another run is active"; exit 0; }

STAGE="fetching git"
[[ -d "$CLONE/.git" ]] || git clone --quiet --depth 1 --branch main https://github.com/stevegore/infra.git "$CLONE"
git -C "$CLONE" fetch --quiet --depth 1 origin main
git -C "$CLONE" reset --quiet --hard FETCH_HEAD

# Keep the installed checker current; the 5-minute cron job runs this copy.
cmp -s "$CLONE/scripts/smoke.py" "$BIN/smoke.py" || install -m 700 "$CLONE/scripts/smoke.py" "$BIN/smoke.py"

if cmp -s "$SRC" "$HA_ROOT/compose.yaml"; then exit 0; fi
log "git $(git -C "$CLONE" rev-parse --short HEAD) differs from the host:"
diff -u "$HA_ROOT/compose.yaml" "$SRC" || true

compose() { docker compose --project-directory "$HA_ROOT" -f "$SRC" "$@"; }

# HA and MariaDB refuse data written by a newer version, so never go backwards.
STAGE="comparing versions"
image() { grep -oP "^\s*image:\s*\K$2:[^@\s]+" "$1" | cut -d: -f2; }
for repo in ghcr.io/home-assistant/home-assistant mariadb; do
  old=$(image "$HA_ROOT/compose.yaml" "$repo"); new=$(image "$SRC" "$repo")
  [[ "$(printf '%s\n%s\n' "$old" "$new" | sort -V | tail -1)" == "$new" ]] \
    || { STAGE="refusing to downgrade $repo $old -> $new"; exit 1; }
done
(( DRY_RUN )) && { log "dry run: would back up and deploy"; exit 0; }

STAGE="pulling images"   # before touching anything that is running
compose config --quiet
compose pull --quiet

STAGE="backing up"
"$BIN/smoke.py" ha-baseline "$STATE_DIR/baseline.json"
"$BIN/backup-ha-container"

STAGE="deploying"
db_old=$(grep -oP 'image:\s*\Kmariadb:\S+' "$HA_ROOT/compose.yaml"); db_new=$(grep -oP 'image:\s*\Kmariadb:\S+' "$SRC")
# Let MariaDB shut down and upgrade with nothing writing to it.
[[ "$db_old" == "$db_new" ]] || docker stop homeassistant-app >/dev/null
cp "$HA_ROOT/compose.yaml" "$STATE_DIR/compose.previous.yaml"
cp "$SRC" "$HA_ROOT/compose.yaml"
( cd "$HA_ROOT" && docker compose up -d )

STAGE="smoke-checking the new version"
"$BIN/smoke.py" pico --only homeassistant homeassistant-db homeassistant-matter \
  --ha-baseline "$STATE_DIR/baseline.json" --wait 900 --settle 60
log "deployed and healthy"
