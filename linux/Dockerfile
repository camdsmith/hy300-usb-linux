# Build environment for HY300 unit 2 mainline Linux (cross-built on a build server).
# The base image is pinned by digest in build-on-bench.sh (docker build --build-arg).
ARG BASE=debian:trixie-slim
FROM ${BASE}

ENV DEBIAN_FRONTEND=noninteractive
RUN dpkg --add-architecture arm64 \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
      bc bison flex libssl-dev libelf-dev cpio xz-utils wget ca-certificates \
      u-boot-tools device-tree-compiler python3 gnupg dirmngr kmod file \
 && cd /opt && apt-get download busybox-static:arm64 \
 && dpkg-deb -x /opt/busybox-static_*_arm64.deb /opt/busybox-arm64 \
 && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /src
WORKDIR /build
