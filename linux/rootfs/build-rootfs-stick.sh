#!/usr/bin/env bash
# The stick variant of build-rootfs.sh (same steps; read the top of that file): Linux's root
# filesystem on a USB stick (the TXCZ board, started by the projector's own U-Boot): ext4 labelled HY300LINUX, exactly
# the package list (packages-unit2-manual.txt), the desktop settings from
# overlay/, the Seekwave Wi-Fi modules and firmware if mounted at /wifi, content + ~1 GiB free, at
# most 3.8 GiB. Output in /out: root.ext4 (scripts/make-stick-image.sh puts it in the stick image's
# second partition), root.ext4.gz (gzip -n), SHA256SUMS, manifest.txt, apt.log.
# Runs inside the build container; AUTHKEY (one ssh public key line) is optional. From the repo root:
#   docker run --rm --privileged -v "$PWD/linux/rootfs:/src:ro" \
#     -v OUTDIR:/out -e AUTHKEY="$(cat KEY.pub)" -e SRC_REV="$(git rev-parse --short HEAD)" \
#     hy300-build:arm64 bash /src/build-rootfs-stick.sh
# SRC_REV (optional) is only written into manifest.txt.
VARIANT=stick exec bash "$(dirname "$0")/build-rootfs.sh" "$@"
