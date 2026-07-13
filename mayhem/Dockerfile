# syntax=docker/dockerfile:1.7
#
# Commit-image Dockerfile (SMALL form) — builds on the org C/C++ base image.
# Build (from the repo root):
#   DOCKER_BUILDKIT=1 docker build -f mayhem/Dockerfile \
#       --build-arg COMMIT=$(git rev-parse HEAD) -t cryptofuzz-commit:test .
FROM ghcr.io/mayhemheroes/base:20260621

ARG COMMIT
ARG REPO_URL
ARG SOURCE_DATE_EPOCH
ARG SANITIZER_FLAGS
ARG COVERAGE_FLAGS=
ARG MAYHEM_JOBS=

# All crypto libraries cryptofuzz differentially fuzzes are vendored into the image
# at PINNED revisions so mayhem/build.sh is air-gapped (no network at build-script
# time). BoringSSL is pinned to a Jan 2024 revision: cryptofuzz's openssl/BoringSSL
# module links BoringSSL-internal bignum symbols (bn_div_consttime, bn_jacobi, ...)
# that later BoringSSL folded into bcm.cc, so newer tips no longer link.
ARG BORINGSSL_COMMIT=b628f8721e7e67302b0e26c92e0108a31066194e
ARG OPENSSL_COMMIT=441a2c105c7074502b0dc4ccd4aa2ed11d305556
ARG NSPR_REV=3fa8e4d81657
ARG NSS_REV=0f67c59a9f1e

USER root
RUN [ -n "$SOURCE_DATE_EPOCH" ] && repro-sources-list.sh || true ; \
    apt-get update && apt-get install -yq --no-install-recommends \
        libboost-dev golang-go ninja-build mercurial gyp \
        zlib1g-dev libsqlite3-dev python3-pip \
 && rm -rf /var/lib/apt/lists/*
RUN git clone https://boringssl.googlesource.com/boringssl /opt/boringssl \
 && git -C /opt/boringssl checkout "$BORINGSSL_COMMIT"
RUN git clone https://github.com/openssl/openssl.git /opt/openssl \
 && git -C /opt/openssl checkout "$OPENSSL_COMMIT" \
 && cp -r /opt/openssl /opt/openssl-noasm
RUN mkdir -p /opt/nsswork \
 && hg clone -r "$NSPR_REV" https://hg.mozilla.org/projects/nspr /opt/nsswork/nspr \
 && hg clone -r "$NSS_REV"  https://hg.mozilla.org/projects/nss  /opt/nsswork/nss
RUN chown -R 2000:2000 /opt/boringssl /opt/openssl /opt/openssl-noasm /opt/nsswork

USER mayhem
WORKDIR /mayhem
COPY --chown=2000:2000 . /mayhem

RUN bash mayhem/build.sh

RUN if [ -f mayhem/test.sh ]; then bash mayhem/test.sh; else echo "no mayhem/test.sh — repo ships no functional tests"; fi

LABEL org.opencontainers.image.source="${REPO_URL}" \
      org.opencontainers.image.revision="${COMMIT}" \
      rlenv.tier="commit" \
      rlenv.source_date_epoch="${SOURCE_DATE_EPOCH}" \
      rlenv.user="mayhem"

USER mayhem
WORKDIR /mayhem
