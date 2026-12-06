#!/bin/sh

###################################################################
# Copyright (C) 2026  linic@hotmail.ca Subject to GPL-3.0 license.#
# https://github.com/linic/rust-i486                              #
###################################################################

##################################################################
# Add the i486-unknown-linux-gnu target to a rust-lang/rust
# checkout. Upstream Rust has no i486 Linux target, so this is the
# only change made to the upstream source. It touches three files:
#   1. compiler/rustc_target/src/spec/targets/i486_unknown_linux_gnu.rs
#      (new, copied from i486_unknown_linux_gnu.rs next to this script)
#   2. compiler/rustc_target/src/spec/mod.rs: register the target,
#      on the line after i586-unknown-linux-gnu
#   3. src/bootstrap/src/core/sanity.rs: add the target to
#      STAGE0_MISSING_TARGETS, because the stage0 compiler
#      (the previous stable Rust) does not know it
# Running it again on the same checkout changes nothing, so a
# resumed build can call it every time. It stops with an error if
# an anchor line is missing (the upstream source changed).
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

# 1. The target specification.
cp "$SCRIPT_DIR/i486_unknown_linux_gnu.rs" "$SPEC_DIR/targets/i486_unknown_linux_gnu.rs"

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
