#!/bin/sh

###################################################################
# Copyright (C) 2026  linic@hotmail.ca Subject to GPL-3.0 license.#
# https://github.com/linic/rust-i486                              #
###################################################################

##################################################################
# Build the rust i486 toolchain in COMPILE_DIR, in a 32-bit Tiny
# Core user space: on a Tiny Core machine (make build-locally), or
# in the builder container (make build, see tools/build.sh).
# COMPILE_DIR defaults to /home/tc/rust-$RUST_VERSION-i486 and can
# be set in the environment.
# Running it again with the same COMPILE_DIR resumes the build: the
# clone is kept and x.py dist continues where it stopped.
# Upstream Rust has no i486 Linux target: add-i486-target.sh adds
# i486-unknown-linux-gnu to the clone before the build.
##################################################################

usage()
{
  echo "usage"
  REQUIRED_ARGUMENTS="RUST_VERSION CHANGE_ID CPU_CORES (see Makefile)"
  CALL_EXAMPLE="./build-locally.sh 1.99.1 160100 6"
  echo "$REQUIRED_ARGUMENTS"
  echo "For example: $CALL_EXAMPLE"
  echo "Note: consider running this in tmux to easily fix issues."
  return 2
}

git_clone_rust()
{
  # Keep an existing clone, so that running this script again resumes the build.
  if [ ! -d "$RUST_GIT_DIR/.git" ]; then
    git clone --depth 1 --branch $RUST_VERSION https://github.com/rust-lang/rust
  fi
  cd "$RUST_GIT_DIR" || return 1
  git submodule update --init --recursive || return 1
  # The only change to the upstream source. It changes nothing when run again on a resumed build.
  "$COMPILE_DIR/add-i486-target.sh" "$RUST_GIT_DIR"
}

# Fail in seconds rather than hours if the CA bundle cannot validate the hosts that
# x.py dist downloads from. No -f: only TLS or connection errors should fail, not HTTP
# status codes. See "If the TLS check fails" in README.md.
tls_check()
{
  for URL in https://index.crates.io/config.json https://static.crates.io/ https://static.rust-lang.org/; do
    if ! curl -sS -o /dev/null --cacert "$CARGO_HTTP_CAINFO" "$URL"; then
      echo "TLS check failed for $URL"
      return 4
    fi
  done
}

build()
{
  cd "$RUST_GIT_DIR" || return 1
  # Tiny Core's gcc already defaults to -march=i486; this keeps it so if the default changes.
  export CFLAGS="-march=i486"
  export CXXFLAGS="-march=i486"
  export RUST_BACKTRACE=full
  # See the comment in config.additional_settings.toml for more details about why tools is set.
  # dist.src-tarball=false: skip the rustc-src and rustc-src-gpl source archives, which are not
  # published (the Rust project publishes the same source) and cost a long, disk-bound step.
  # -latomic: LLVM is C++, and with -march=i486 gcc turns its 64-bit std::atomic operations into
  # calls to libatomic (gcc_libs.tcz), since the i486 has no CMPXCHG8B. bootstrap passes the -l
  # flags of llvm.ldflags on to the link of rustc_llvm (LLVM_LINKER_FLAGS), which is how -lz
  # already gets there.
  ./configure --set change-id=$CHANGE_ID \
    --set build.extended=true --set build.build=i686-unknown-linux-gnu \
    --set build.host=i486-unknown-linux-gnu --set build.target=i486-unknown-linux-gnu \
    --set build.tools=cargo,clippy,rustdoc \
    --set llvm.cflags='-lz -fcf-protection=none' --set llvm.cxxflags='-lz -fcf-protection=none' \
    --set llvm.ldflags='-lz -latomic -fcf-protection=none' --set llvm.targets=X86 \
    --set llvm.download-ci-llvm=false --set dist.src-tarball=false
  # Crates that recognize 32-bit x86 by name, or assume it has 64-bit atomics, need cfgs that
  # their build scripts would set for i586/i686. bootstrap passes target.<triple>.rustflags to
  # every crate built for that target (std, rustc, tools), not to build scripts.
  # - portable_atomic_no_asm: rustc_data_structures takes AtomicU64 from portable-atomic on
  #   targets without 64-bit atomics, and portable-atomic's x86 module imports core's AtomicU64
  #   unconditionally (1.13.1 to 1.15.0 at least). This cfg, which its build script sets for
  #   old compilers, leaves that module out: 64-bit atomics then use its lock-based fallback.
  # - blake3_sse2_rust, blake3_sse41_rust, blake3_avx2_rust: blake3 (rustc_span) only knows
  #   32-bit x86 as i386, i586 or i686, so for i486 its build script sets none of the cfgs its
  #   x86 code needs. These are what it sets for i586: SIMD versions picked at run time after a
  #   CPUID check, so a 486 uses the portable one.
  # configure drops target rustflags, so the line goes into bootstrap.toml, under the
  # [target.i486-unknown-linux-gnu] table configure writes. configure only writes bootstrap.toml
  # when there is none: on a resumed build it exits with "Existing 'bootstrap.toml' detected"
  # and the first run's file is kept, hence the check.
  RUSTFLAGS_LINE='rustflags = ["--cfg", "portable_atomic_no_asm", "--cfg", "blake3_sse2_rust", "--cfg", "blake3_sse41_rust", "--cfg", "blake3_avx2_rust"]'
  if ! grep -qxF "$RUSTFLAGS_LINE" bootstrap.toml; then
    grep -qx '\[target\.i486-unknown-linux-gnu\]' bootstrap.toml \
      || printf '\n[target.i486-unknown-linux-gnu]\n' >> bootstrap.toml
    sed -i "/^\[target\.i486-unknown-linux-gnu\]\$/a\\
$RUSTFLAGS_LINE" bootstrap.toml
  fi
  [ "$(grep -cxF "$RUSTFLAGS_LINE" bootstrap.toml)" = 1 ] && [ "$(grep -c '^rustflags = ' bootstrap.toml)" = 1 ] \
    || { echo "bootstrap.toml must have exactly one rustflags line, the one for i486-unknown-linux-gnu"; return 1; }
  # Check the configuration.
  cat bootstrap.toml
  # Tiny Core keeps its CA bundle under /usr/local/etc/ssl and cargo does not look there
  # on its own, so point cargo, curl and Python at it explicitly (same as Dockerfile.builder).
  export CARGO_HTTP_CAINFO=/usr/local/etc/ssl/certs/ca-certificates.crt
  export SSL_CERT_FILE=/usr/local/etc/ssl/certs/ca-certificates.crt
  export SSL_CERT_DIR=/usr/local/etc/ssl/certs
  tls_check || return $?

  # I deactivated the RUN ./x.py check because of memory allocation of 131072 bytes failed error with rust 1.78
  # RUN ./x.py check
  # Build the rust tools and the full installer. dist.sh keeps the complete output in
  # the log and returns the exit status of x.py, so a failed build stops here.
  BUILD_LOG="rust-$RUST_VERSION-i486.build.log"
  "$COMPILE_DIR/dist.sh" "$BUILD_LOG" "$CPU_CORES" || return $?

  # Creating the release dir and copying the files in it (same names as tools/copy-artifacts.sh).
  RELEASE_DIR="$COMPILE_DIR/release"
  RUST_TAR_GZ="rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz"
  mkdir -pv "$RELEASE_DIR"
  cp "$RUST_GIT_DIR/build/dist/$RUST_TAR_GZ"  "$RELEASE_DIR/"
  cp "$RUST_GIT_DIR/$BUILD_LOG" "$RELEASE_DIR/"
  cp "$RUST_GIT_DIR/bootstrap.toml" "$RELEASE_DIR/rust-$RUST_VERSION-i486.bootstrap.toml"
  # The changes made to the upstream source (add-i486-target.sh), as one patch for the release
  # tag: the rust tree (--intent-to-add makes git diff include the new target file), then cargo's
  # Cargo.toml in the src/tools/cargo submodule. git apply ignores the text before the first diff.
  SOURCE_PATCH="$RELEASE_DIR/rust-$RUST_VERSION-i486.source.patch"
  git -C "$RUST_GIT_DIR" add --intent-to-add compiler/rustc_target/src/spec/targets/i486_unknown_linux_gnu.rs
  {
    echo "Changes made by rust-i486's tools/add-i486-target.sh to rust $RUST_VERSION."
    echo "The [patch.crates-io] entry for cargo points to i486-patches/heapless-<version>: heapless"
    echo "from crates.io, with its pool gated on target_has_atomic = \"64\" and #![allow(warnings)]."
    echo "Run add-i486-target.sh on a checkout of the tag to recreate it."
    echo
    git -C "$RUST_GIT_DIR" diff --ignore-submodules
    git -C "$RUST_GIT_DIR/src/tools/cargo" diff --src-prefix=a/src/tools/cargo/ --dst-prefix=b/src/tools/cargo/ -- Cargo.toml
  } > "$SOURCE_PATCH"
  cd "$RELEASE_DIR" || return 1
  sha512sum "$RUST_TAR_GZ" > "$RUST_TAR_GZ.sha512.txt"
  md5sum "$RUST_TAR_GZ" > "$RUST_TAR_GZ.md5.txt"
}

main()
{
  if [ ! $# -eq 3 ]; then
    usage "$@"
    exit "$?"
  fi
  
  RUST_VERSION="$1"
  CHANGE_ID="$2"
  CPU_CORES="$3"
  COMPILE_DIR="${COMPILE_DIR:-/home/tc/rust-$RUST_VERSION-i486}"
  RUST_GIT_DIR="$COMPILE_DIR/rust"
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  mkdir -pv "$COMPILE_DIR"

  # Copy the tools next to the build, unless this script already runs from there (retry.sh).
  if [ "$SCRIPT_DIR" != "$COMPILE_DIR" ]; then
    cp -rv "$SCRIPT_DIR"/* "$COMPILE_DIR/"
    sudo chown tc:staff "$COMPILE_DIR"/*
    echo "Required files have been copied to $COMPILE_DIR"
    echo "#!/bin/sh" > "$COMPILE_DIR/retry.sh"
    echo "cd \"\$(dirname \"\$0\")\" && COMPILE_DIR=\"$COMPILE_DIR\" ./build-locally.sh $RUST_VERSION $CHANGE_ID $CPU_CORES" >> "$COMPILE_DIR/retry.sh"
    chmod +x "$COMPILE_DIR/retry.sh"
    echo "If the build was to fail, retry it running $COMPILE_DIR/retry.sh"
  fi

  cd "$COMPILE_DIR" || exit 1
  ./tce-load-build-requirements.sh
  git_clone_rust || exit 1

  build
  exit "$?"
}

main "$@"
