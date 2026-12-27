#!/usr/bin/env python3
"""Post-upgrade smoke checks. Read-only, stdlib only.

    smoke.py pico                     every pico service (run on pico)
    smoke.py pico --only plex immich  just these
    smoke.py pico --changed           services whose container was replaced since
                                      the last pass (cron, every 5 min) + alerts
    smoke.py oke --only authentik     ArgoCD health + public probe (runs in CI)
    smoke.py ha-baseline FILE         record which HA integrations are loaded
    smoke.py pico --only homeassistant --ha-baseline FILE

Policy (AUTO_UPDATES.md): upgrades never wait for a human and are never rolled
back. A failure pages, and the fix is a newer version or a config change.

"Container is Up" is not a check: goldenboards and both icloudpd containers
were Up on 2026-12-27 while none of them could log in. Each check asks the
service to do something only a working instance can. Every check retries until
--wait expires, so a slow start or a migration is not a failure.
"""
import argparse
import concurrent.futures as cf
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

HOME = pathlib.Path.home()
TOKENS = pathlib.Path(os.environ.get("SMOKE_TOKEN_DIR", HOME / "code/infra"))
STATE = pathlib.Path(os.environ.get("SMOKE_STATE", HOME / ".local/state/smoke/state.json"))
NOTIFY = HOME / ".local/bin/pushover-notify.sh"


class Fail(Exception):
    pass


def need(ok, msg):
    if not ok:
        raise Fail(msg)


# ---------------------------------------------------------------- primitives
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def get(url, headers=None, timeout=10):
    """(status, body). HTTP errors are a status, not an exception."""
    req = urllib.request.Request(url, headers={"User-Agent": "smoke-check", **(headers or {})})
    try:
        with OPENER.open(req, timeout=timeout) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def http(url, status=200, contains=None, headers=None):
    code, body = get(url, headers)
    need(code == status, f"{url}: HTTP {code}, expected {status}")
    if contains:
        need(contains in body, f"{url}: response lacks {contains!r}")
    return body


def http_json(url, headers=None):
    return json.loads(http(url, headers=headers))


def sh(*cmd, timeout=30):
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    need(p.returncode == 0, f"{' '.join(cmd[:4])}…: {(p.stderr or p.stdout).strip()[-200:]}")
    return p.stdout.strip()


def dexec(container, script):
    return sh("docker", "exec", container, "sh", "-c", script)


def log_tail(container, lines=60):
    # Only this run's logs: errors from before the last start are history.
    since = json.loads(sh("docker", "inspect", container))[0]["State"]["StartedAt"]
    p = subprocess.run(["docker", "logs", "--since", since, "--tail", str(lines), container],
                       capture_output=True, text=True, timeout=30)
    return p.stdout + p.stderr


def token(name):
    path = TOKENS / name
    need(path.is_file(), f"{path} missing")
    return path.read_text().strip()


def running(container):
    """Up, not restarting, and healthy when the image defines a healthcheck."""
    info = json.loads(sh("docker", "inspect", container))[0]
    st = info["State"]
    need(st["Running"] and not st["Restarting"], f"{container}: {st['Status']}")
    health = st.get("Health", {}).get("Status")
    need(health in (None, "healthy"), f"{container}: health={health}")
    return info


def tag_of(container):
    """1.2.3 from repo:1.2.3-alpine@sha256:…; None for floating tags."""
    ref = running(container)["Config"]["Image"].split("@")[0].rsplit(":", 1)[-1]
    m = re.match(r"v?(\d+(?:\.\d+)+)", ref)
    return m.group(1) if m else None


def same_version(container, reported):
    want = tag_of(container)
    need(not want or reported.lstrip("v").startswith(want),
         f"{container}: running {reported}, image tag is {want}")


# --------------------------------------------------------------- pico checks
L = "http://localhost"
HA_BASELINE = None


def ha_api(path):
    return http_json(f"{L}:8123{path}", {"Authorization": f"Bearer {token('home-assistant.token')}"})


def ha_loaded():
    return {e["entry_id"]: f"{e['domain']} ({e['title']})"
            for e in ha_api("/api/config/config_entries/entry") if e["state"] == "loaded"}


def check_homeassistant():
    cfg = ha_api("/api/config")
    need(cfg["state"] == "RUNNING", f"state is {cfg['state']}")
    need(not cfg.get("recovery_mode") and not cfg.get("safe_mode"), "started in recovery/safe mode")
    same_version("homeassistant-app", cfg["version"])
    # setup_retry is a device that is off or away; these three are breakage.
    bad = [f"{e['domain']} ({e['title']}): {e['state']}"
           for e in ha_api("/api/config/config_entries/entry")
           if e["state"] in ("setup_error", "migration_error", "failed_unload")]
    need(not bad, "integrations failed: " + "; ".join(bad))
    if HA_BASELINE:
        # By entry id: labels change (2026.12 renamed hacs to marketplace).
        now = ha_loaded()
        lost = sorted(n for i, n in json.loads(pathlib.Path(HA_BASELINE).read_text()).items() if i not in now)
        need(not lost, "loaded before the upgrade, not now: " + "; ".join(lost))
    # The recorder can die on a bad migration while the UI looks fine.
    age = dexec("homeassistant-db",
                'mariadb -N -uroot -p"$MARIADB_ROOT_PASSWORD" homeassistant -e '
                '"SELECT ROUND(UNIX_TIMESTAMP()-MAX(last_updated_ts)) FROM states"')
    need(age.lstrip("-").isdigit() and int(age) < 600, f"recorder last wrote {age}s ago")


def check_ha_db():
    running("homeassistant-db")
    same_version("homeassistant-db", dexec(
        "homeassistant-db", 'mariadb -N -uroot -p"$MARIADB_ROOT_PASSWORD" -e "SELECT VERSION()"'))


def check_matter():
    running("homeassistant-matter")
    # The server's HTTP listener answers on / once storage has loaded.
    code, _ = get(f"{L}:5580/")
    need(code < 500, f"matter server HTTP {code}")


def check_immich():
    http(f"{L}:2283/api/server/ping", contains="pong")
    http_json(f"{L}:2283/api/server/version")
    need("pong" in dexec("immich-immich-server-1",
                         "curl -fsS -m 5 http://immich-machine-learning:3003/ping"), "ML not answering")


def check_immich_db():
    running("immich-immich-database-1")
    n = dexec("immich-immich-database-1",
              'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "SELECT count(*) FROM asset"')
    need(n.isdigit() and int(n) > 0, f"asset table count is {n!r}")


def check_plex():
    body = http(f"{L}:32400/identity", contains='claimed="1"')
    same_version("plex", re.search(r'<MediaContainer[^>]* version="([^"]+)"', body).group(1))


def check_arr(name, port):
    http(f"{L}:{port}/ping", contains="OK")
    running(name)


def check_transmission():
    running("transmission-transmission-1")  # its healthcheck covers the VPN
    http(f"{L}:9092/transmission/web/", status=401)
    # The point of this stack: its traffic must not leave from the home IP.
    home = get("https://api.ipify.org")[1].strip()
    vpn = dexec("transmission-transmission-1", "curl -fsS -m 10 https://api.ipify.org")
    need(vpn and vpn != home, "torrent traffic is NOT going through the VPN")


def check_flaresolverr():
    running("flaresolverr")
    dexec("flaresolverr", "python -c \"import urllib.request as u;"
                          "assert b'ready' in u.urlopen('http://localhost:8191/',timeout=5).read()\"")


def check_portainer():
    v = http_json(f"{L}:9000/api/system/status")["Version"]
    same_version("portainer-portainer-1", v)
    h = {"X-API-Key": token("portainer.token")}
    need(any(e["Status"] == 1 for e in http_json(f"{L}:9000/api/endpoints", h)), "docker endpoint down")
    need(http_json(f"{L}:9000/api/stacks", h), "no stacks visible")


def check_homepage():
    # It answers 400 to any Host missing from HOMEPAGE_ALLOWED_HOSTS.
    http(f"{L}:8080/", headers={"Host": "pico:8080"})
    running("homepage")
    running("homepage-docker-proxy")


def check_gallery():
    http(f"{L}:8090/", contains="<img")
    running("gallery-admin")


def check_pdf():
    need(http_json(f"{L}:8083/api/v1/info/status")["status"] == "UP", "status is not UP")


def check_fb_proxy():
    running("fb-proxy")
    # Port open + SOCKS5 greeting. It must demand a password (method 2).
    import socket
    with socket.create_connection(("localhost", 1080), 5) as s:
        s.sendall(b"\x05\x01\x02")
        need(s.recv(2) == b"\x05\x02", "no SOCKS5 password handshake")


def check_stravabot():
    running("stravabot-rs")
    code, _ = get(f"{L}:8082/")
    need(code == 404, f"HTTP {code}, expected 404 from its webhook server")


def check_login(container, *bad):
    running(container)
    tail = log_tail(container)
    hit = next((b for b in bad if b in tail), None)
    need(not hit, f"logs say {hit!r}: needs a new login or a newer client")


def check_goldenboards():
    # Up says nothing: it waits forever for a QR scan. The newest message wins,
    # because the pairing prompt stays in the log after a successful scan.
    name = "goldenboards-goldenboards-1"
    running(name)
    seen = re.findall(r"PAIRING|connected to WhatsApp|disconnected from WhatsApp|logged out by WhatsApp"
                      r"|err-client-outdated", log_tail(name, 1000))
    need(not seen or seen[-1] == "connected to WhatsApp",
         f"last WhatsApp state is {(seen or [''])[-1]!r}: PAIRING means scan the QR code in its logs")


def check_caretaker():
    # Healthy = its loop has run recently. It cannot report its own death.
    running("caretaker")


# name -> (containers whose replacement triggers it, check)
PICO = {
    "homeassistant": (["homeassistant-app"], check_homeassistant),
    "homeassistant-db": (["homeassistant-db"], check_ha_db),
    "homeassistant-matter": (["homeassistant-matter"], check_matter),
    "immich": (["immich-immich-server-1", "immich-immich-machine-learning-1",
                "immich-immich-redis-1", "immich-immich-database-1"], check_immich),
    "immich-db": (["immich-immich-database-1"], check_immich_db),
    "plex": (["plex"], check_plex),
    "radarr": (["radarr"], lambda: check_arr("radarr", 7878)),
    "sonarr": (["sonarr"], lambda: check_arr("sonarr", 8989)),
    "jackett": (["jackett"], lambda: http(f"{L}:9117/UI/Dashboard", status=302)),
    "flaresolverr": (["flaresolverr"], check_flaresolverr),
    "transmission": (["transmission-transmission-1", "transmission-transmission-proxy-1"], check_transmission),
    "portainer": (["portainer-portainer-1"], check_portainer),
    "homepage": (["homepage", "homepage-docker-proxy"], check_homepage),
    "ig-gallery": (["ig-gallery", "gallery-admin"], check_gallery),
    "stirling-pdf": (["pdf-stirling-pdf-1"], check_pdf),
    "duplicati": (["duplicati"], lambda: (running("duplicati"), http(f"{L}:8200/ngclient/"))),
    "vaultwarden-standby": (["bitwarden"], lambda: (running("bitwarden"), http(f"{L}:8081/alive"),
                                                    http_json(f"{L}:8081/api/config"))),
    "nuraspace": (["nuraspace2-nuraspace-1"], lambda: http(f"{L}:8111/livez")),
    "stravabot": (["stravabot-rs"], check_stravabot),
    "fb-proxy": (["fb-proxy"], check_fb_proxy),
    "goldenboards": (["goldenboards-goldenboards-1"], check_goldenboards),
    "icloudpd": (["icloudpd"], lambda: check_login("icloudpd", "Authentication required")),
    "icloudpd-kellesi": (["icloudpd-kellesi"],
                         lambda: check_login("icloudpd-kellesi", "Authentication required")),
    "caretaker": (["caretaker"], check_caretaker),
}
# Stacks stopped on purpose. Skipped unless named with --only.
SUSPENDED = {"icloudpd", "icloudpd-kellesi"}  # 2026-12-27, until Steve signs in again
# Checked by every --changed run, not only after a deploy.
ALWAYS = {"caretaker"}

# ---------------------------------------------------------------- OKE checks
def check_vault():
    h = http_json("https://vault.stevegore.au/v1/sys/health")
    need(h["sealed"] is False, "vault is sealed")
    # Bumps once sat unapplied because the StatefulSet never restarted the pod.
    values = pathlib.Path(__file__).resolve().parent.parent / "apps/vault/values.yaml"
    if values.is_file():
        want = re.search(r'tag:\s*"?([\d.]+)', values.read_text()).group(1)
        need(h["version"] == want, f"running {h['version']}, git pins {want}")


# Public, functional endpoints. A 302 to Authentik proves only that Caddy is
# up, so gated apps have no probe here: ArgoCD health covers the rollout and
# Uptime Kuma's "(in-cluster)" monitors probe the backend and page.
OKE = {
    "argocd": lambda: http("https://argocd.stevegore.au/healthz", contains="ok"),
    "authentik": lambda: (http("https://auth.stevegore.au/-/health/ready/"),
                          http_json("https://auth.stevegore.au/api/v3/root/config/")),
    # Any 302 to Authentik exercises TLS, routing and forward_auth together.
    "caddy": lambda: (http("https://send.stevegore.au/index"),
                      http("https://headlamp.stevegore.au/", status=302)),
    "gokapi": lambda: http("https://send.stevegore.au/index"),
    "strava-keeper": lambda: http("https://strava.stevegore.au/", contains="chartWrap"),
    "ttyd": lambda: http("https://stevegore.au/", contains="<script"),
    "uptime-kuma": lambda: http("https://status.stevegore.au/api/status-page/homelab",
                                contains="publicGroupList"),
    "vault": lambda: check_vault(),
    "vaultwarden": lambda: (http("https://bw.stevegore.au/alive"),
                            http_json("https://bw.stevegore.au/api/config")),
}
# Shared layers: a change here can break any app, so check everything.
SHARED = {"caddy", "cilium", "cloudnative-pg", "databases", "network-policies",
          "tailscale-operator", "vault", "vault-secrets-operator", "authentik"}


def argo(app=""):
    base = os.environ.get("ARGOCD", "https://argocd.stevegore.au")
    tok = os.environ.get("ARGOCD_AUTH_TOKEN")
    if not tok:  # the caretaker on pico has a kubeconfig instead
        return json.loads(sh("kubectl", "--request-timeout=15s", "-n", "argocd", "get", "applications",
                             *([app] if app else []), "-o", "json"))
    return http_json(f"{base}/api/v1/applications{'/' + app if app else ''}",
                     {"Authorization": f"Bearer {tok}"})


def check_oke(app):
    st = argo(app)["status"]
    need(st["health"]["status"] == "Healthy", f"ArgoCD health {st['health']['status']}")
    need(st["sync"]["status"] == "Synced", f"ArgoCD sync {st['sync']['status']}")
    if app in OKE:
        OKE[app]()


# -------------------------------------------------------------------- runner
def argo_names(wait):
    """App names, retried: in CI this goes through Caddy, which may be restarting."""
    deadline = time.time() + wait
    while True:
        try:
            return {i["metadata"]["name"] for i in argo()["items"]}
        except OSError:  # URLError and timeouts
            if time.time() >= deadline:
                raise
        time.sleep(10)


def run_one(fn, wait, settle):
    """Pass = two passes `settle` seconds apart, so a crash loop can't sneak by."""
    deadline, last = time.time() + wait, "?"
    while True:
        try:
            fn()
            if settle:
                time.sleep(settle)
                fn()
            return None
        except Exception as e:  # noqa: BLE001 - any error is a failed check
            last = str(e) if isinstance(e, Fail) else f"{type(e).__name__}: {e}"
        if time.time() >= deadline:
            return last
        time.sleep(min(10, max(1, deadline - time.time())))


def run(checks, wait, settle):
    failed = {}
    with cf.ThreadPoolExecutor(max_workers=16) as ex:
        futs = {ex.submit(run_one, fn, wait, settle): name for name, fn in checks.items()}
        for fut in cf.as_completed(futs):
            name, err = futs[fut], fut.result()
            print(f"{'FAIL' if err else 'ok  '} {name}{': ' + err if err else ''}", flush=True)
            if err:
                failed[name] = err
    return failed


def notify(title, msg):
    if NOTIFY.is_file():
        subprocess.run([str(NOTIFY), title, msg[:900]], timeout=60, check=False)


def container_ids():
    out = sh("docker", "ps", "-a", "--no-trunc", "--format", "{{.Names}} {{.ID}}")
    return dict(line.split() for line in out.splitlines())


def run_changed(wait, settle):
    """Check services whose container was replaced, plus any still failing.
    Pages once when a service starts failing and once when it recovers."""
    STATE.parent.mkdir(parents=True, exist_ok=True)
    state = json.loads(STATE.read_text()) if STATE.exists() else {}
    seen, failing, now = state.get("ids", {}), state.get("failing", {}), container_ids()
    failing = {n: e for n, e in failing.items() if n not in SUSPENDED}
    todo = {n: fn for n, (cs, fn) in PICO.items() if n not in SUSPENDED
            and (n in failing or n in ALWAYS or any(now.get(c) != seen.get(c) for c in cs))}
    if not todo:
        return 0
    if set(todo) != ALWAYS:
        print(time.strftime("%F %T"), "checking", ", ".join(todo), flush=True)
    failed = run(todo, wait, settle)
    new = {n: e for n, e in failed.items() if n not in failing}
    fixed = [n for n in failing if n not in failed]
    # Written before paging: a hung notifier must not cause repeat pages.
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps({"ids": now, "failing": failed}))
    tmp.replace(STATE)
    if new:
        notify("Smoke check failed on pico", "\n".join(f"{n}: {e}" for n, e in new.items())
               + "\nNot rolled back. Fix forward.")
    if fixed:
        notify("Smoke check recovered on pico", ", ".join(fixed))
    return 1 if failed else 0


def main():
    global HA_BASELINE
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("target", choices=["pico", "oke", "ha-baseline"])
    p.add_argument("file", nargs="?")
    p.add_argument("--only", nargs="+", default=[])
    p.add_argument("--changed", action="store_true")
    p.add_argument("--wait", type=int, default=0, help="keep retrying a failing check this long (s)")
    p.add_argument("--settle", type=int, default=0, help="re-check after this long (s)")
    p.add_argument("--ha-baseline")
    a = p.parse_args()
    HA_BASELINE = a.ha_baseline

    if a.target == "ha-baseline":
        pathlib.Path(a.file).write_text(json.dumps(ha_loaded()))
        return 0
    if a.target == "pico":
        if a.changed:
            return run_changed(a.wait, a.settle)
        unknown = set(a.only) - set(PICO)
        checks = {n: fn for n, (_, fn) in PICO.items() if (n in a.only if a.only else n not in SUSPENDED)}
    else:
        apps = argo_names(a.wait)
        want = set(a.only) if a.only and not SHARED & set(a.only) else apps
        unknown = set(a.only) - apps
        checks = {n: (lambda n=n: check_oke(n)) for n in sorted(want & apps)}
    if unknown:
        print("no such service: " + ", ".join(sorted(unknown)), file=sys.stderr)
        return 2
    failed = run(checks, a.wait, a.settle)
    print(f"{len(checks) - len(failed)}/{len(checks)} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
