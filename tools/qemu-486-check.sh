#!/bin/sh

###################################################################
# Copyright (C) 2026  linic@hotmail.ca Subject to GPL-3.0 license.#
# https://github.com/linic/rust-i486                              #
###################################################################

##################################################################
# Run the toolchain of a published image as if on an i486, with
# QEMU's user-mode emulator, on the build machine (not in Docker).
#   1. export the image's file system into a temporary directory;
#   2. in a chroot of it, run rustc and cargo under
#      "qemu-i386-static -cpu 486": rustc -vV, cargo -V, and rustc
#      compiling tools/i486-smoke.rs (LLVM runs emulated, the linker
#      cc runs natively);
#   3. run the compiled smoke test under the same emulation.
# QEMU's 486 model stops with "Illegal instruction" on cmov,
# cmpxchg8b, fcomi and SSE, but it runs multi-byte NOPs, endbr32
# and rdtsc as if a 486 had them: tools/check-i486.sh covers those.
# The emulation is slow: compiling the smoke test takes minutes.
#
# Needs: docker, root (chroot), and qemu-i386-static (Debian
# package qemu-user-static). CPU can be set to compare, for example
# CPU=pentium2 tools/qemu-486-check.sh ...
##################################################################

set -e

if [ ! $# -eq 1 ]; then
  echo "IMAGE is required. For example: sudo tools/qemu-486-check.sh linichotmailca/rust-i486:1.99.1"
  exit 1
fi
IMAGE="$1"
CPU="${CPU:-486}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
QEMU="$(command -v qemu-i386-static || true)"
if [ -z "$QEMU" ]; then
  echo "qemu-i386-static not found. On Debian: sudo apt install qemu-user-static"
  exit 2
fi

ROOT="$(mktemp -d /tmp/qemu-486-check.XXXXXX)"
cleanup()
{
  umount "$ROOT/proc" 2> /dev/null || true
  umount "$ROOT/dev" 2> /dev/null || true
  rm -rf "$ROOT"
}
trap cleanup EXIT

echo "Exporting $IMAGE into $ROOT"
CONTAINER="$(docker create "$IMAGE")"
docker export "$CONTAINER" | tar -x -C "$ROOT"
docker rm "$CONTAINER" > /dev/null
cp "$QEMU" "$ROOT/qemu-i386-static"
cp "$SCRIPT_DIR/i486-smoke.rs" "$ROOT/tmp/i486-smoke.rs"
mkdir -p "$ROOT/proc" "$ROOT/dev"
mount -t proc proc "$ROOT/proc"
mount --bind /dev "$ROOT/dev"
# The image has no /etc/ld.so.cache entries for extensions until ldconfig runs.
chroot "$ROOT" /sbin/ldconfig 2> /dev/null || true

run()
{
  echo "+ qemu -cpu $CPU $*"
  chroot "$ROOT" /usr/bin/env PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp \
    /qemu-i386-static -cpu "$CPU" "$@"
}

STATUS=0
run /usr/local/bin/rustc -vV || STATUS=1
run /usr/local/bin/cargo -V || STATUS=1
if run /usr/local/bin/rustc -O -o /tmp/i486-smoke /tmp/i486-smoke.rs; then
  run /tmp/i486-smoke || STATUS=1
else
  STATUS=1
fi
if [ $STATUS -eq 0 ]; then
  echo "qemu-486-check: $IMAGE ran as a $CPU"
else
  echo "qemu-486-check: $IMAGE FAILED as a $CPU (an 'Illegal instruction' means a missing instruction)"
fi
exit $STATUS
