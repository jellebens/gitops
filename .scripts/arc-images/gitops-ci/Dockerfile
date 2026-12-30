# gitops-ci: the job image of this repository's own checks
# (.github/workflows/ci.yml) on the scale set arc-gitops. Built and pushed by
# ../build.sh to harbor.lab.local/actions/gitops-ci:<VERSION>.
# Docs: landingzones/arc-runners/README.md ("Job image", "A third scale set:
# gitops").
#
# ci-build's base and user (see ../ci-build/Dockerfile for why each is there),
# with what ci.yml runs baked in, because the job's egress reaches GitHub
# alone: no PyPI, no get.helm.sh at run time.
# - jq: the dashboard JSON check.
# - python3 + python3-yaml: the YAML lint.
# - helm: the template check, pinned by version and checksum.

ARG BASE=harbor.lab.local/dockerhub/library/debian:trixie-slim@sha256:a29215f6a35e51e22adffa17f89e9d2ef06214e64a2bad10d765c46aea49f11f
FROM ${BASE}

ARG VERSION=dev
# helm v3.22.2, linux/arm64; checksum from get.helm.sh/<tarball>.sha256sum.
ARG HELM_VERSION=v3.22.2
ARG HELM_SHA256=1206981b10ab2ec836a94c9b9041712baf465d58bf89841d57366d4e04c80e7d

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      git \
      jq \
      libstdc++6 \
      python3 \
      python3-yaml \
      tar \
      gzip \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/helm.tgz "https://get.helm.sh/helm-${HELM_VERSION}-linux-arm64.tar.gz" \
 && echo "${HELM_SHA256}  /tmp/helm.tgz" | sha256sum -c - \
 && tar -xzf /tmp/helm.tgz -C /tmp linux-arm64/helm \
 && install -m 0755 /tmp/linux-arm64/helm /usr/local/bin/helm \
 && rm -rf /tmp/helm.tgz /tmp/linux-arm64

RUN groupadd --gid 123 ci \
 && useradd --uid 1001 --gid 123 --create-home --home-dir /home/runner --shell /bin/bash runner \
 && git config --system --add safe.directory '*'

LABEL org.opencontainers.image.title="gitops-ci" \
      org.opencontainers.image.description="ARC kubernetes-mode job container for the gitops checks (git, jq, python3-yaml, helm)" \
      org.opencontainers.image.source="https://github.com/jellebens/gitops/tree/master/.scripts/arc-images/gitops-ci" \
      org.opencontainers.image.version="${VERSION}"

USER 1001:123
WORKDIR /home/runner
