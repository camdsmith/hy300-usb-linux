# Build environment (x86-64 host, arm64 cross compiler). linux/build-docker.sh and build-all.sh use it.
# The base is Debian trixie-slim pinned by digest (a multi-arch index: amd64 and arm64 alike); zig
# (for the static reboot-recovery helper) is a pinned release checked by sha256.
ARG BASE=debian@sha256:a99cfc517144bc59b1978475ec53b46ecabec7e43635402ee5b77cc54cd1b20a
FROM ${BASE}

ENV DEBIAN_FRONTEND=noninteractive
RUN dpkg --add-architecture arm64 \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
      bc bison flex libssl-dev libelf-dev cpio xz-utils wget ca-certificates \
      u-boot-tools device-tree-compiler python3 gnupg dirmngr kmod file \
      xxd openssl mtools dosfstools e2fsprogs \
 && wget -q -O /tmp/zig.tar.xz https://ziglang.org/download/0.16.0/zig-x86_64-linux-0.16.0.tar.xz \
 && echo "70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00  /tmp/zig.tar.xz" | sha256sum -c - \
 && mkdir -p /opt/zig && tar -xJf /tmp/zig.tar.xz -C /opt/zig --strip-components=1 && rm /tmp/zig.tar.xz \
 && ln -s /opt/zig/zig /usr/local/bin/zig \
 && cd /opt && apt-get download busybox-static:arm64 \
 && dpkg-deb -x /opt/busybox-static_*_arm64.deb /opt/busybox-arm64 \
 && rm -rf /var/lib/apt/lists/*

# A BusyBox of this computer's own kind, for the desk tests. (The arm64 one above goes into the startup system. Emulated,
# its shell cannot start its own tools under an older QEMU.)
RUN apt-get update && apt-get install -y --no-install-recommends busybox-static && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /src
WORKDIR /build
