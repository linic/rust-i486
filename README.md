# rust-i486

Builds a full Rust toolchain targeting `i486-unknown-linux-gnu` for 486-class PCs running Tiny Core Linux 17.x/x86. It is [rust-i586](https://github.com/linic/rust-i586) lowered by one CPU generation: same build, same Docker layout, same release files, plus one change to the Rust source.

Status: the full toolchain has not been built yet. The first `make build` of 1.99.1 stopped after 2 h 29 min on portable-atomic, which assumes every x86 target has 64-bit atomics. Checking the rest in a sandbox found two more crates with the same kind of assumption, blake3 and heapless (in cargo); all three are fixed (see "The build flags" and step 4 of `add-i486-target.sh`). What has been checked so far is listed in "What was verified" below.

## Why rust-i586 does not run on a 486

Rust's `i586-unknown-linux-gnu` target tells LLVM the CPU is a `pentium`. For code generation, the difference that matters between LLVM's `pentium` and `i486` CPUs is `CMPXCHG8B`, the instruction an x86 CPU uses for any 64-bit atomic operation. The Pentium has it; the 486 does not. The standard library uses 64-bit atomics (thread IDs, for example), and LLVM itself, compiled with `-march=pentium`, inlines `CMPXCHG8B` for its 64-bit `std::atomic`s. Measured with QEMU's 486 model (see `tools/qemu-486-check.sh`):

- `rustc -vV` from rust-i586 1.99.1 stops with "Illegal instruction" as a 486, and runs as a Pentium II;
- a test program built for `i586-unknown-linux-gnu` dies before its first `println!`; built for `i486-unknown-linux-gnu`, it runs.

## What is different from rust-i586

### 1. The target

Upstream Rust has no i486 Linux target (Rust 1.51 briefly listed tier 3 `i386`/`i486-unknown-linux-gnu` targets; today's target list has neither). `tools/add-i486-target.sh` adds one to the clone before the build. It touches three files:

- `compiler/rustc_target/src/spec/targets/i486_unknown_linux_gnu.rs`, copied from `tools/i486_unknown_linux_gnu.rs`: the `i586-unknown-linux-gnu` target with `cpu = "i486"` and `max_atomic_width = 32`;
- `compiler/rustc_target/src/spec/mod.rs`: registers the target, on the line after `i586-unknown-linux-gnu`;
- `src/bootstrap/src/core/sanity.rs`: adds it to `STAGE0_MISSING_TARGETS`, because the stage0 compiler (the previous stable Rust) does not know it.

It also patches one crate for cargo (step 4): heapless 0.8 compiles its lock-free pool on every x86 target, and that pool needs `AtomicU64`. faster-hex 0.10, used by gitoxide, used by cargo, always pulls it in (it declares heapless under `cfg(not(feature = "alloc"))`, which cargo cannot evaluate). heapless 0.9 gates the pool on `target_has_atomic = "64"`, but faster-hex 0.10 needs heapless 0.8. The script downloads the heapless version named in cargo's `Cargo.lock`, checks it against the lock's sha256, applies heapless 0.9's gate and `#![allow(warnings)]` (as a path dependency it loses cargo's `--cap-lints allow`), puts it in `i486-patches/`, and adds a `[patch.crates-io]` entry to `src/tools/cargo/Cargo.toml`.

The script can run again on a resumed build without changing anything (it rewrites no file that is already right, so cargo does not rebuild the compiler), and stops with an error if the lines it looks for are gone (the upstream source changed). Each release publishes the resulting diff as `rust-$V-i486.source.patch`.

`max_atomic_width = 32` means `AtomicU64` and `AtomicI64` do not exist on this target (`target_has_atomic = "64"` is false), as on `powerpc-unknown-linux-gnu`. Upstream builds rustc, cargo, clippy and rustdoc for that target, so the toolchain's own crates have fallbacks. See "Writing programs for this target".

### 2. The build flags

```sh
CFLAGS="-march=i486"
CXXFLAGS="-march=i486"
./configure \
    --set change-id=<CHANGE_ID> \
    --set build.extended=true \
    --set build.build=i686-unknown-linux-gnu \
    --set build.host=i486-unknown-linux-gnu \
    --set build.target=i486-unknown-linux-gnu \
    --set build.tools=cargo,clippy,rustdoc \
    --set llvm.cflags='-lz -fcf-protection=none' \
    --set llvm.cxxflags='-lz -fcf-protection=none' \
    --set llvm.ldflags='-lz -latomic -fcf-protection=none' \
    --set llvm.targets=X86 \
    --set llvm.download-ci-llvm=false \
    --set dist.src-tarball=false
```

- `-march=i486` is already Tiny Core's default (its gcc is configured as `i486-pc-linux-gnu`); setting it keeps the build right if that default changes.
- `-latomic`: with `-march=i486`, gcc compiles LLVM's 64-bit `std::atomic` operations into calls to libatomic (in `gcc_libs.tcz`), which picks a lock-based version on a 486. bootstrap passes the `-l` flags of `llvm.ldflags` on to the link of `rustc_llvm`, the same way `-lz` gets there.

After configure, `build-locally.sh` adds one line to `bootstrap.toml` (configure drops target `rustflags`):

```toml
[target.i486-unknown-linux-gnu]
rustflags = ["--cfg", "portable_atomic_no_asm", "--cfg", "blake3_sse2_rust", "--cfg", "blake3_sse41_rust", "--cfg", "blake3_avx2_rust"]
```

bootstrap passes `target.<triple>.rustflags` to every crate built for that target (std, rustc, the tools), not to build scripts. Two crates need them:

- portable-atomic: `rustc_data_structures` takes `AtomicU64` from it on targets without 64-bit atomics, and its x86 module imports `core`'s `AtomicU64` unconditionally (1.13.1 through 1.15.0), because every upstream x86 target has 64-bit atomics. `portable_atomic_no_asm`, a cfg its build script sets for old compilers, leaves that module out, and 64-bit atomics use its lock-based fallback.
- blake3 (`rustc_span`): its build script only knows 32-bit x86 as `i386`, `i586` or `i686`, so for `i486` it sets none of the cfgs its x86 code needs. The three `blake3_*_rust` cfgs are what it sets for i586: SIMD versions chosen at run time after a CPUID check, so a 486 uses the portable one.

The proper fixes belong upstream: portable-atomic should gate the 64-bit part of its x86 module on `target_has_atomic = "64"`, and blake3's build script could use `CARGO_CFG_TARGET_ARCH` instead of the triple's name.

`tools/dist.sh` runs `./x.py dist --set 'dist.compression-formats=["gz"]'`, as in rust-i586.

### 3. Checks for instructions a 486 lacks

- `tools/check-i486.sh FILE...` disassembles ELF files with objdump and lists `cmpxchg8b`, `rdtsc`, `cmov`, `fcomi`, multi-byte NOPs, `endbr32`, MMX/SSE and a few others. The published image runs it on a test program and on `libstd-*.so`, and its build fails if they are not clean.
- `tools/qemu-486-check.sh IMAGE` exports the image and runs rustc and cargo, a compile of `tools/i486-smoke.rs`, and the compiled program, all under `qemu-i386-static -cpu 486`.

The two complement each other. QEMU's 486 model traps `cmov`, `cmpxchg8b`, `fcomi` and SSE, but runs multi-byte NOPs, `endbr32` and `rdtsc` as if a 486 had them. The static scan cannot tell code that checks the CPU first from code that doesn't: rustc and cargo contain thousands of SSE instructions (crates like memchr pick an SSE version at run time, only after CPUID says the CPU has it), so on the compiler itself `check-i486.sh` is a report to read, and `qemu-486-check.sh` is the test.

## What was verified

In a sandbox, before any full build:

- Tiny Core 17.1/x86 itself targets the 486. Its 6.18 kernel is built with `CONFIG_M486=y` (minimum CPU family 4); its gcc is `i486-pc-linux-gnu` and defaults to `-march=i486`; glibc is compiled with `-march=i486 -mtune=i686`. Its gcc, git, openssl and curl run under QEMU as a 486.
- C++ 64-bit atomics compiled with Tiny Core's gcc and `-march=i486` fail to link without `-latomic`, and with it they run correctly as a 486.
- A target spec identical to `i486-unknown-linux-gnu` (JSON, with `-Zbuild-std` on Rust 1.99.1): the standard library builds; a test program with threads, locks, channels, a caught panic, floats through libm and i128 runs as a 486, a Pentium and a Pentium II. The same program built for `i586-unknown-linux-gnu` contains 6 `cmpxchg8b` and stops as a 486.
- With the `rustflags` above and the heapless patch, for an i486 host: the whole compiler, clippy and rustdoc type-check (`x.py check --stage 2 --host i486-unknown-linux-gnu`), and cargo builds, links with its C dependencies (curl, nghttp2, libgit2, sqlite, ssh2, zlib, OpenSSL, all compiled by Tiny Core's gcc) without needing libatomic, and runs as a 486: `cargo -V`, and a 486-emulated cargo driving a build of a crate that uses portable-atomic's `AtomicU64`.
- `tools/add-i486-target.sh` applies to the 1.99.1 tag, a second run changes nothing, and bootstrap accepts the new target: `./x.py build --stage 1 library --target i486-unknown-linux-gnu` (on x86_64, with CI LLVM) builds the patched compiler and the i486 standard library. With that compiler, `tools/i486-smoke.rs` built for the built-in `i486-unknown-linux-gnu` target runs as a 486, a Pentium and a Pentium II, and its `libstd-*.so` passes `check-i486.sh` (only `cpuid`, from std_detect).
- `tools/qemu-486-check.sh` on the rust-i586 1.99.1 toolchain: everything passes as a Pentium II; `rustc -vV` fails as a 486.
- `tools/check-i486.sh` runs in Tiny Core with GNU grep and sed (compiletc) and with busybox's.

Not verified: the full `make build`, in particular LLVM compiled for the i486 host and `librustc_driver` linked with `-latomic`, rustc running as a 486, and real 486 hardware.

## Limits

- **Running rustc on a 486.** The toolchain is built to run there, but rust-i586 1.99.1's `librustc_driver` alone is 240 MB, and compiling takes far more RAM than most 486 machines have. As with the 560Z, the practical way is the Docker image on a fast machine, copying the binaries to the 486.
- **486DX.** Tiny Core 17.1's kernel has no FPU emulation, and Rust's x87 floating point needs an FPU: a 486DX, or a 486SX with a 487.
- **Kernel support is ending.** Linux 7.1 starts removing i486 support. Tiny Core 17.x uses 6.18, so it still boots on a 486; a later Tiny Core with a 7.x kernel will not.
- **Tiny Core's own libraries are not entirely 486-clean.** `check-i486.sh` finds a few P6 instructions (`cmov`, `fcmov`, `fucomi`) in Tiny Core's `libc.so.6`, `libm.so.6` and `libgcc_s.so.1`, outside the paths tested: 70 common libm functions ran fine as a 486. If a program dies with "Illegal instruction" on real hardware, check those libraries too.
- **x87 floating point**, as with rust-i586: see the comment in upstream's `i686_unknown_linux_gnu.rs` about precision issues without SSE2.

### Writing programs for this target

`AtomicU64` and `AtomicI64` are missing, so a crate that uses them without a fallback does not compile. Many crates already check `target_has_atomic = "64"` because of mips and powerpc (tokio and crossbeam, for example); for the others, `portable-atomic` provides a lock-based `AtomicU64` that works here.

portable-atomic and blake3 need the same cfgs as the toolchain build. The image sets them in `/.cargo/config.toml`, which cargo reads for every project below `/`. Elsewhere (a `.tcz` install), put the same two lines in `~/.cargo/config.toml`:

```toml
[target.i486-unknown-linux-gnu]
rustflags = ["--cfg", "portable_atomic_no_asm", "--cfg", "blake3_sse2_rust", "--cfg", "blake3_sse41_rust", "--cfg", "blake3_avx2_rust"]
```

A `RUSTFLAGS` environment variable replaces those `rustflags`; add the cfgs to it if you set one. heapless 0.8 cannot be fixed with a cfg: a program that depends on it needs heapless 0.9, or the same patch as cargo (`[patch.crates-io]`, see `add-i486-target.sh`).

### If the build fails

A resumed build keeps the first run's `bootstrap.toml`: configure exits with "Existing 'bootstrap.toml' detected". `build-locally.sh` still adds the portable-atomic `rustflags` line if it is missing, but any other change to the configure flags only applies after you delete `WORK_DIR/rust/bootstrap.toml`.

Likely places, in order:

1. Undefined `__atomic_*_8` symbols when linking `librustc_driver`: LLVM did not get `-latomic` (check `llvm.ldflags` in `bootstrap.toml`). If another tool needs it, add `"-Clink-arg=-latomic"` to the `rustflags` line (in `build-locally.sh`, and in the work directory's `bootstrap.toml` if you resume). Do not pass `--set target.i486-unknown-linux-gnu.rustflags=...` to x.py: it replaces the whole line.
2. Another crate that recognizes 32-bit x86 by name or assumes it has 64-bit atomics, as portable-atomic, blake3 and heapless did: the error names it. The compiler, clippy, rustdoc and cargo of 1.99.1 got past these in the sandbox; a newer Rust may bring new ones.
3. `add-i486-target.sh` stops on a newer Rust: look at the files it changes and move the anchors.

## Rebuilding from source

The toolchain is built from the upstream source at the version's tag, plus the change from `tools/add-i486-target.sh`. To rebuild it, you need:

- the source: the git tag (`https://github.com/rust-lang/rust`) with its submodules, then `tools/add-i486-target.sh` from this repo on the checkout. `rust-$V-i486.source.patch` in the GitHub release shows what it changes (`git apply` reproduces all of it except the patched heapless, which only the script downloads);
- the configuration: `rust-$V-i486.bootstrap.toml`, published in each GitHub release;
- the environment: Tiny Core 17.1/x86 with the packages in `tools/tce-load-build-requirements.sh`.

The build also downloads the previous stable Rust as its bootstrap compiler (listed with sha256 checksums in `src/stage0`). A rebuild gives the same toolchain functionally, but not byte for byte: Rust builds are not fully reproducible by default, and Tiny Core's 17.x packages change over time.

## Artifacts

### Downloading from GitHub releases

```sh
./tools/github-release-download.sh 1.99.1
```

### Docker Images

Published as `linichotmailca/rust-i486:<version>`. The image is Tiny Core with the toolchain installed in `/usr/local` (without the documentation), `compiletc` to link, `check-i486`, and the portable-atomic cfg in `/.cargo/config.toml`:

```sh
docker run --rm -v "$PWD":/home/tc/src -w /home/tc/src linichotmailca/rust-i486:1.99.1 cargo build --release
docker run --rm -v "$PWD":/home/tc/src -w /home/tc/src linichotmailca/rust-i486:1.99.1 check-i486 target/release/<program>
```

The container runs as the image's `tc` user. If your project belongs to another uid, add `--user "$(id -u):$(id -g)" -e HOME=/tmp`. The tarball is not in the image; get it from the GitHub release.

## Building

`make build` — builds using Docker (default).
`make build-locally` — works inside a 32-bit Tiny Core Linux user space.
`make image` — only rebuilds the published image from `release/$RUST_VERSION`.

No build time measured yet. The amount of code is the same as rust-i586 (3 h 11 min for 1.99.1 on an AMD Phenom II X6), so expect about the same.

The `CHANGE_ID` build arg maps to Rust's `change-id` in `bootstrap.toml`. The correct value for each release appears near the end of the build log (no error is thrown if it's wrong — the build just prints it). Update it in the `Makefile`; `tools/build.sh` writes `docker-compose.yml` from the Makefile values.

`make build` (`tools/build.sh`):

1. builds a local builder image (`Dockerfile.builder`): Tiny Core with the build requirements and the scripts;
2. runs `tools/build-locally.sh` in a container from it: clone, `add-i486-target.sh`, configure, `x.py dist`. The source checkout and the build tree go in `WORK_ROOT/RUST_VERSION` on the host (`WORK_ROOT` in the Makefile), not in an image. The directory is never deleted, and running `make build` again for the same version resumes the build;
3. `tools/copy-artifacts.sh` copies the tarball, its checksums, the build log (`rust-$V-i486.build.log`), `rust-$V-i486.bootstrap.toml` and `rust-$V-i486.source.patch` into `release/$V/`, and signs the tarball;
4. builds the published image (`Dockerfile`, through `docker-compose.yml`) with the toolchain installed from `release/$V/`.

See `runbook/BUILD_AND_RELEASE.md` for the full procedure, including the checks with `check-i486.sh` and `qemu-486-check.sh`.

## Certificate management

During `x.py dist`, the build downloads from three hosts:

- cargo fetches crates from index.crates.io and static.crates.io;
- bootstrap downloads the stage0 toolchain from static.rust-lang.org, using curl.

`ca-certificates.tcz` installs Tiny Core's CA bundle at `/usr/local/etc/ssl/certs/ca-certificates.crt`. cargo does not find it there on its own, so `Dockerfile.builder` and `build-locally.sh` point `CARGO_HTTP_CAINFO`, `SSL_CERT_FILE` and `SSL_CERT_DIR` at it. Before the long build starts, `build-locally.sh` checks the three hosts against that bundle with curl, so a missing root CA fails the build in seconds instead of hours.

What gets downloaded is protected by hashes, not by certificate pinning. cargo checks every crate against the checksum in `Cargo.lock`, and bootstrap checks the stage0 tarballs against the sha256 values in `src/stage0`. Those hashes come from the `rust-lang/rust` clone at the release tag.

### If the TLS check fails

1. Save what each host presents: `tools/get-certificate.sh /tmp/certificates`.
2. Inspect a chain. `tools/show-cert-info.sh /tmp/certificates/<host>.crt` shows the first certificate, and `openssl crl2pkcs7 -nocrl -certfile /tmp/certificates/<host>.crt | openssl pkcs7 -print_certs -noout` lists them all.
3. If the chain ends in a root CA that is missing from `ca-certificates.tcz`, add that root in `Dockerfile.builder`: copy its PEM file into `/usr/local/share/ca-certificates/` and run `sudo update-ca-certificates`.

## Related projects

- [linic/rust-i586](https://github.com/linic/rust-i586) — the same toolchain for the Pentium (`i586-unknown-linux-gnu`), which this repo comes from
- [linic/docker-tcl-core-x86](https://github.com/linic/docker-tcl-core-x86) — base TCL Docker image
- [linic/tcl-core-rust-i586](https://github.com/linic/tcl-core-rust-i586) — repackages rust-i586 into `.tcz` extensions; an i486 toolchain would need the same, and its `.tcz` must depend on `gcc_libs.tcz` for libatomic

## Context

- [Tiny Core Linux Forum — ThinkPad 560Z Core Project](http://forum.tinycorelinux.net/index.php/topic,26359.msg170383.html#msg170383)
- [Linux 7.1 Expected To Begin Removing i486 CPU Support](https://phoronix.com/news/linux-7.1-phasing-out-i486) (Phoronix)
