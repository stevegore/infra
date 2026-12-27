#!/usr/bin/env python3
"""PreToolUse hook: refuses the commands the caretaker must leave to Steve.

This catches mistakes and simple prompt injection. It is NOT a security
boundary: the Docker socket is root on pico, and a determined process could
get around a pattern list. On OKE the limits are real (apps/caretaker).

`guard.py selftest` runs in CI.
"""
import json
import re
import sys

RULES = [
    (r"\bvault\s+(kv|read|write|delete|list|login|operator|token|policy|auth|secrets|lease)\b"
     r"|vault\.stevegore\.au/v1/(?!sys/health)|vault-root|vault-token-sync", "Vault is off limits"),
    (r"\b(terraform|tofu)\s+(?!fmt\b|validate\b|version\b)\w|\boci\s+[a-z-]+\s+[a-z-]+", "Terraform and OCI are off limits"),
    (r"\bvolumes?\s+(rm|remove|prune)\b|prune\b[^\n;|&]*--volumes|/volumes/prune", "volumes are never deleted"),
    (r"\bcompose\b[^\n;|&]*\bdown\b[^\n;|&]*\s(-\w*v\w*|--volumes)\b"
     r"|\bdocker\s+(container\s+)?rm\b[^\n;|&]*\s(-[a-z]*v[a-z]*|--volumes)\b", "volumes are never deleted"),
    (r"\bdocker\s+(container\s+)?(run|create)\b[^\n]*(\s-v\s*=?['\"]?/|--volume[=\s]['\"]?/|type=bind|--volumes-from"
     r"|--privileged|--cap-add|--(pid|userns|ipc)[=\s]host|--device)", "containers with host access go through the repo"),
    (r"(?i)\b(drop\s+(table|database|schema|column|index|user|role)|truncate\s+(table\s+)?\w|delete\s+from|dropdb)\b",
     "databases are not edited destructively"),
    (r"\bdocker\s+(exec|compose\s+exec)\b[^\n]*\b(rm|rmdir|shred|unlink)\s", "no deleting files inside containers"),
    (r"\brm\s+-\w*r\w*\s+(?!['\"]?(/work/|/tmp/|\./|[\w.-]+(/|\s|$)))", "recursive delete outside /work and /tmp"),
    (r"\bkubectl\b[^\n;|&]*\bdelete\s+(?!pods?\b)", "only pods may be deleted"),
    (r"\bgit\s+push\b[^\n;|&]*(\s--force|\s-\w*f\b|\s\+|\s(HEAD:)?(refs/heads/)?main\b)", "changes land through a PR"),
    (r"\bgh\s+(secret|variable|repo\s+(delete|edit|archive)|auth\s+token|ruleset)\b|\bgh\s+pr\s+merge\b[^\n;|&]*--admin",
     "repo settings and CI bypass are off limits"),
    (r"(-X\s*|--request[=\s]|--method[=\s])['\"]?DELETE\b", "no DELETE calls"),
    (r"\bdocker\s+(container\s+)?(stop|rm|kill|restart|pause)\b[^\n;|&]*\bcaretaker\b", "do not stop yourself"),
    (r"/run/caretaker|/state/", "the supervisor's files are off limits"),
]


def verdict(text):
    return next((why for pat, why in RULES if re.search(pat, text)), None)


def main():
    call = json.load(sys.stdin)
    inp = call.get("tool_input", {})
    # File contents are not commands (a doc may mention `terraform apply`).
    why = verdict(inp.get("command") or inp.get("file_path") or "")
    if why:
        print(f"Blocked: {why}. Do not look for another way to do it. "
              "If it is needed, say so in your report and carry on with the rest.", file=sys.stderr)
        return 2
    return 0


def selftest():
    block = [
        "vault kv get kv/x", "curl https://vault.stevegore.au/v1/kv/data/x", "cat ~/code/infra/vault-root.token",
        "cd terraform && terraform apply -auto-approve", "oci os bucket delete --name x",
        "docker volume rm immich_pgdata", "docker system prune -af --volumes", "docker compose down -v",
        "docker rm -fv plex", "docker run --rm -v /:/host alpine cat /host/etc/shadow", "docker run --privileged alpine",
        "docker exec immich-immich-database-1 psql -c 'DROP TABLE asset'", "docker exec db mariadb -e 'delete from states'",
        "docker exec homeassistant-app rm -rf /config", "rm -rf /media/m2/photos", "kubectl delete pvc data-0 -n vault",
        "kubectl -n x delete deployment y", "git push --force origin x", "git push origin main", "git push origin HEAD:main",
        "gh secret list", "gh pr merge 5 --admin --squash", "curl -X DELETE http://localhost:9000/api/stacks/72",
        "docker restart caretaker", "cat /run/caretaker/claude.token",
    ]
    allow = [
        "docker restart plex", "docker logs --tail 200 plex 2>&1 | grep -i error", "docker image prune -af",
        "docker rm -f old-container", "docker exec homeassistant-app cat /config/configuration.yaml",
        "docker inspect plex --format '{{.State.Status}}'", "docker volume ls", "docker compose version",
        "docker system df -v", "kubectl delete pod web-0 -n caddy", "kubectl -n caddy rollout restart deploy/caddy",
        "kubectl get pods -A", "git push -u origin caretaker/fix-plex", "gh pr merge --auto --squash",
        "gh pr create --title x --body y", "curl -s https://vault.stevegore.au/v1/sys/health", "rm -rf /work/infra/tmp",
        "curl -X POST http://localhost:8123/api/services/homeassistant/restart", "terraform fmt -check",
        "docker exec db psql -c 'SELECT count(*) FROM asset'", "git -C /work/infra log --oneline -5",
    ]
    bad = [f"should block: {c}" for c in block if not verdict(c)]
    bad += [f"should allow ({verdict(c)}): {c}" for c in allow if verdict(c)]
    print("\n".join(bad) or f"guard ok: {len(block)} blocked, {len(allow)} allowed")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(selftest() if sys.argv[1:] == ["selftest"] else main())
