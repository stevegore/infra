# Caretaker: runs scripts/smoke.py on a loop and starts Claude Code when a check
# fails. Built by .github/workflows/build-caretaker.yml, deployed as the pico
# stack `caretaker`. See pico/caretaker/README.md.
FROM docker:29.10.2-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439 AS docker
FROM registry.k8s.io/kubectl:v1.38.0@sha256:7e9c684fa950b451d3e0a1a70f58ed5896873280819abdf83987bddbac65e9c5 AS kubectl

FROM node:24.24.0-trixie-slim@sha256:fc3d17e5f2086c620cceb5410af6a7b1e44e6e3079865fbd991101784c896fe6
# renovate: datasource=npm depName=@anthropic-ai/claude-code
ARG CLAUDE_CODE_VERSION=2.1.358
# renovate: datasource=github-releases depName=cli/cli
ARG GH_VERSION=2.108.0

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git jq python3 python3-yaml procps ripgrep \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz" \
    | tar xz -C /usr/local/bin --strip-components=2 "gh_${GH_VERSION}_linux_amd64/bin/gh" \
 && npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" \
 && npm cache clean --force \
 && useradd --uid 1001 --create-home --shell /bin/bash caretaker

COPY --from=docker /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker /usr/local/libexec/docker/cli-plugins/docker-compose /usr/local/libexec/docker/cli-plugins/docker-compose
COPY --from=kubectl /bin/kubectl /usr/local/bin/kubectl
COPY caretaker.py guard.py settings.json CARETAKER.md /app/

ENV DISABLE_AUTOUPDATER=1 PYTHONUNBUFFERED=1
HEALTHCHECK --interval=60s --timeout=10s --start-period=120s \
  CMD python3 /app/caretaker.py healthy
# Root only so it can read the token files; Claude itself runs as uid 1001.
CMD ["python3", "/app/caretaker.py"]
