#!/bin/sh

###################################################################
# Copyright (C) 2026  linic@hotmail.ca Subject to GPL-3.0 license.#
# https://github.com/linic/rust-i486                              #
###################################################################

##################################################################
# Add the i486-unknown-linux-gnu target to a rust-lang/rust
# checkout (with its submodules). Upstream Rust has no i486 Linux
# target. Together with the rustflags in build-locally.sh, these
# are the only changes made to the upstream source:
#   1. compiler/rustc_target/src/spec/targets/i486_unknown_linux_gnu.rs
#      (new, copied from i486_unknown_linux_gnu.rs next to this script)
#   2. compiler/rustc_target/src/spec/mod.rs: register the target,
#      on the line after i586-unknown-linux-gnu
#   3. src/bootstrap/src/core/sanity.rs: add the target to
#      STAGE0_MISSING_TARGETS, because the stage0 compiler
#      (the previous stable Rust) does not know it
#   4. cargo: a patched heapless 0.8 in i486-patches/, used through
#      [patch.crates-io] in src/tools/cargo/Cargo.toml (see below)
# Running it again on the same checkout changes nothing (no file
# that is already right is rewritten, so cargo does not rebuild),
# so a resumed build can call it every time. It stops with an
# error if an anchor line is missing (the upstream source changed).
##################################################################

set -e

if [ ! $# -eq 1 ]; then
  echo "RUST_GIT_DIR is required. For example: ./add-i486-target.sh /home/tc/rust-1.99.1-i486/rust"
  exit 1
fi
RUST_GIT_DIR="$1"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SPEC_DIR="$RUST_GIT_DIR/compiler/rustc_target/src/spec"
MOD_RS="$SPEC_DIR/mod.rs"
SANITY_RS="$RUST_GIT_DIR/src/bootstrap/src/core/sanity.rs"

# 1. The target specification. Copied only when different: a new modification time would make
#    cargo rebuild rustc_target and the whole compiler on a resumed build.
cmp -s "$SCRIPT_DIR/i486_unknown_linux_gnu.rs" "$SPEC_DIR/targets/i486_unknown_linux_gnu.rs" \
  || cp "$SCRIPT_DIR/i486_unknown_linux_gnu.rs" "$SPEC_DIR/targets/i486_unknown_linux_gnu.rs"

# 2. Register it in supported_targets!.
I586_LINE='    ("i586-unknown-linux-gnu", i586_unknown_linux_gnu),'
I486_LINE='    ("i486-unknown-linux-gnu", i486_unknown_linux_gnu),'
if ! grep -qF "$I486_LINE" "$MOD_RS"; then
  grep -qF "$I586_LINE" "$MOD_RS" || { echo "add-i486-target.sh: anchor not found in $MOD_RS"; exit 3; }
  sed -i "/^    (\"i586-unknown-linux-gnu\", i586_unknown_linux_gnu),\$/a\\
$I486_LINE" "$MOD_RS"
fi

# 3. Tell bootstrap that the stage0 compiler does not know this target.
if ! grep -qF '"i486-unknown-linux-gnu",' "$SANITY_RS"; then
  grep -q '^const STAGE0_MISSING_TARGETS: &\[&str\] = &\[$' "$SANITY_RS" \
    || { echo "add-i486-target.sh: STAGE0_MISSING_TARGETS not found in $SANITY_RS"; exit 4; }
  sed -i '/^const STAGE0_MISSING_TARGETS: &\[&str\] = &\[$/a\
    "i486-unknown-linux-gnu",' "$SANITY_RS"
fi

# Each change must be there exactly once.
[ "$(grep -cF "$I486_LINE" "$MOD_RS")" = 1 ] || { echo "add-i486-target.sh: check $MOD_RS"; exit 5; }
[ "$(grep -cF '"i486-unknown-linux-gnu",' "$SANITY_RS")" = 1 ] || { echo "add-i486-target.sh: check $SANITY_RS"; exit 6; }
echo "i486-unknown-linux-gnu added to $RUST_GIT_DIR"

# 4. cargo: heapless 0.8 compiles its lock-free pool on every x86 target, and the pool needs
#    AtomicU64. faster-hex 0.10 (used by gitoxide, used by cargo) always pulls heapless 0.8 in:
#    it declares it under cfg(not(feature = "alloc")), which cargo cannot evaluate. heapless 0.9
#    gates the pool on target_has_atomic = "64"; this gives cargo's heapless 0.8.x the same gate,
#    through [patch.crates-io] in src/tools/cargo/Cargo.toml (cargo updates its Cargo.lock).
#    The crate is downloaded from crates.io and checked against the sha256 in that Cargo.lock.
#    Each change below is checked separately, so a resumed build gets the ones it misses.
CARGO_DIR="$RUST_GIT_DIR/src/tools/cargo"
# "VERSION CHECKSUM" of heapless 0.8.x in cargo's Cargo.lock. Once the patch is in use, cargo
# rewrites the entry without a checksum (it is a path dependency then).
HEAPLESS="$(awk '
  /^\[\[package\]\]$/ { if (found && version != "") { print version, checksum; done = 1; exit }
                       found = 0; version = ""; checksum = "" }
  /^name = "heapless"$/ { found = 1 }
  found && /^version = "0\.8\./ { version = $3 }
  found && /^checksum = / { checksum = $3 }
  END { if (!done && found && version != "") print version, checksum }' "$CARGO_DIR/Cargo.lock" | tr -d '"')"
if [ -z "$HEAPLESS" ]; then
  echo "cargo's Cargo.lock has no heapless 0.8: nothing to patch"
  exit 0
fi
HEAPLESS_VERSION="${HEAPLESS%% *}"
HEAPLESS_SHA256="$(echo "$HEAPLESS" | cut -s -d ' ' -f 2)"
PATCH_DIR="$RUST_GIT_DIR/i486-patches"
HEAPLESS_DIR="$PATCH_DIR/heapless-$HEAPLESS_VERSION"
LIB_RS="$HEAPLESS_DIR/src/lib.rs"
X86_GATE='any(arm_llsc, target_arch = "x86")'
X86_GATE_FIXED='any(arm_llsc, all(target_arch = "x86", target_has_atomic = "64"))'
if [ ! -f "$LIB_RS" ]; then
  [ -n "$HEAPLESS_SHA256" ] \
    || { echo "add-i486-target.sh: no checksum for heapless $HEAPLESS_VERSION in $CARGO_DIR/Cargo.lock"; exit 7; }
  mkdir -p "$PATCH_DIR"
  CRATE="$PATCH_DIR/heapless-$HEAPLESS_VERSION.crate"
  # Tiny Core's CA bundle (ca-certificates.tcz), as in build-locally.sh; this runs before it
  # exports SSL_CERT_FILE.
  CA_BUNDLE=/usr/local/etc/ssl/certs/ca-certificates.crt
  if [ -f "$CA_BUNDLE" ]; then
    curl -sSfL --cacert "$CA_BUNDLE" -o "$CRATE" "https://static.crates.io/crates/heapless/heapless-$HEAPLESS_VERSION.crate"
  else
    curl -sSfL -o "$CRATE" "https://static.crates.io/crates/heapless/heapless-$HEAPLESS_VERSION.crate"
  fi
  echo "$HEAPLESS_SHA256  $CRATE" | sha256sum -c - || { echo "add-i486-target.sh: heapless checksum mismatch"; exit 7; }
  tar -xzf "$CRATE" -C "$PATCH_DIR"
  rm "$CRATE"
fi
if grep -qF "$X86_GATE" "$LIB_RS"; then
  sed -i "s/any(arm_llsc, target_arch = \"x86\")/$X86_GATE_FIXED/" "$LIB_RS"
fi
grep -qF "$X86_GATE_FIXED" "$LIB_RS" && ! grep -qF "$X86_GATE" "$LIB_RS" \
  || { echo "add-i486-target.sh: could not gate heapless's pool in $LIB_RS"; exit 8; }
# As a path dependency, heapless loses the --cap-lints allow cargo gives crates.io crates, so
# its own #![deny(warnings)] (and bootstrap's -D warnings) would turn its old warnings
# (unexpected cfgs) into errors. Allow them instead, as --cap-lints would.
if grep -qx '#!\[deny(warnings)\]' "$LIB_RS"; then
  sed -i 's/^#!\[deny(warnings)\]$/#![allow(warnings)]/' "$LIB_RS"
fi
if ! grep -qx '#!\[allow(warnings)\]' "$LIB_RS"; then
  sed -i '1i\
#![allow(warnings)]' "$LIB_RS"
fi
! grep -qx '#!\[deny(warnings)\]' "$LIB_RS" || { echo "add-i486-target.sh: $LIB_RS still denies warnings"; exit 8; }
if ! grep -q 'heapless = { path = ' "$CARGO_DIR/Cargo.toml"; then
  grep -q '^\[patch\.crates-io\]$' "$CARGO_DIR/Cargo.toml" \
    && { echo "add-i486-target.sh: $CARGO_DIR/Cargo.toml already has [patch.crates-io]"; exit 9; }
  printf '\n# Added by rust-i486 (tools/add-i486-target.sh): heapless without its pool on x86 targets\n# that have no 64-bit atomics.\n[patch.crates-io]\nheapless = { path = "../../../i486-patches/heapless-%s" }\n' \
    "$HEAPLESS_VERSION" >> "$CARGO_DIR/Cargo.toml"
fi
echo "heapless $HEAPLESS_VERSION patched for cargo"
