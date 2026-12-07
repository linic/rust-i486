# Published image (linichotmailca/rust-i486:$RUST_VERSION): Tiny Core with the i486 Rust
# toolchain installed in /usr/local and a C toolchain to link with, ready to compile Rust
# programs. The toolchain comes from release/$RUST_VERSION, passed as the "release" build
# context (see docker-compose.yml). The tarball itself is not in the image: it is published
# in the GitHub release.
ARG ARCHITECTURE
ARG TCL_VERSION
FROM linichotmailca/tcl-core-x86:$TCL_VERSION-$ARCHITECTURE
ARG RUST_VERSION
# compiletc: rustc links programs with cc (gcc and binutils). Its gcc_libs has libatomic, which
# rustc needs (see -latomic in tools/build-locally.sh), and its binutils has objdump for check-i486.
# openssl: cargo needs libssl.so.3 and libcrypto.so.3.
# ca-certificates: the CA bundle cargo uses to download crates (openssl.tcz does not pull it).
RUN tce-load -wi compiletc.tcz openssl.tcz ca-certificates.tcz
# Install from the tarball through a bind mount, so that the ~230 MB archive never becomes
# a layer. The documentation (rust-docs, rust-docs-json-preview, ~850 MB) is left out.
RUN --mount=type=bind,from=release,target=/tmp/release \
    tar -xzf /tmp/release/rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz -C /tmp \
    && sudo sh /tmp/rust-$RUST_VERSION-i486-unknown-linux-gnu/install.sh --prefix=/usr/local \
       --without=rust-docs,rust-docs-json-preview \
    && rm -rf /tmp/rust-$RUST_VERSION-i486-unknown-linux-gnu
# Same CA bundle settings as the builder, for cargo downloading crates in this image.
ENV CARGO_HTTP_CAINFO=/usr/local/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_FILE=/usr/local/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/usr/local/etc/ssl/certs
# check-i486 lists instructions a 486 does not have; see the comments in the script.
COPY tools/check-i486.sh /usr/local/bin/check-i486
# Programs that depend on portable-atomic or blake3 need the cfgs the toolchain itself is built
# with (see tools/build-locally.sh). Cargo reads /.cargo/config.toml for every project below /,
# whoever runs it. A RUSTFLAGS environment variable replaces it: add the cfgs there too.
RUN sudo mkdir -p /.cargo \
    && printf '%s\n' '[target.i486-unknown-linux-gnu]' \
       'rustflags = ["--cfg", "portable_atomic_no_asm", "--cfg", "blake3_sse2_rust", "--cfg", "blake3_sse41_rust", "--cfg", "blake3_avx2_rust"]' \
       | sudo tee /.cargo/config.toml > /dev/null
# Check that the toolchain runs, can link a program, and that what ends up in programs (the
# standard library and the program itself) has no instruction a 486 lacks. Every build of the
# toolchain should pass this; a failure here means the target or the C flags are wrong.
RUN rustc -vV && cargo -V && rustdoc -V && cargo clippy -V \
    && rustc --print cfg | grep -qx 'target_has_atomic="32"' \
    && ! rustc --print cfg | grep -qx 'target_has_atomic="64"' \
    && cd /tmp && cargo new --vcs none hello && cd hello \
    && cargo build --offline && ./target/debug/hello \
    && cargo build --offline --release && ./target/release/hello \
    && check-i486 target/debug/hello target/release/hello \
       /usr/local/lib/rustlib/i486-unknown-linux-gnu/lib/libstd-*.so \
    && cd /tmp && rm -rf hello
WORKDIR /home/tc
