# Build and Release Runbook

Step-by-step commands for building and releasing `rust-i486`.

`make build` (`tools/build.sh`) does four things in order:

1. builds the builder image;
2. compiles Rust in a container, with the work directory mounted from the host;
3. copies and signs the release files;
4. builds the published image.

The sections below say how to start it, watch it, and finish by hand when needed.

---

## 0. Pre-flight checks

`tools/build.sh` writes `docker-compose.yml` from the Makefile values, so the Makefile is the one to edit.

```sh
# Confirm the versions match the target release
grep "RUST_VERSION\|CHANGE_ID\|TCL_VERSION\|WORK_ROOT" Makefile

# Confirm CHANGE_ID for this Rust version: the last change_id in the file is the right value
RUST_VERSION=1.99.1
gh api "repos/rust-lang/rust/contents/src/bootstrap/src/utils/change_tracker.rs?ref=$RUST_VERSION" \
    --jq '.content' | base64 -d | grep "change_id:" | tail -3

# Confirm you are on a feature branch, not main
git branch --show-current

# Disk space: each version keeps a work directory of 20+ GB under WORK_ROOT, never deleted
df -h /mnt/sdb1
du -sh /mnt/sdb1/rust-i486-work/* 2>/dev/null

# The work directory's filesystem must allow running programs (no "noexec")
findmnt -no OPTIONS --target /mnt/sdb1
```

Optional: keep writes in RAM longer during the build, see `runbook/RAM_WRITEBACK.md`.

---

## 1. Start the build

Run it in tmux: `make build` blocks for the whole build (rust-i486 took 3 h 11 min for 1.99.1 on the Phenom II X6; expect about the same).

```sh
make build
```

Docker prints this warning when it builds the builder image, and again for the published image:

```
InvalidDefaultArgInFrom: Default value for ARG linichotmailca/tcl-core-x86:$TCL_VERSION-$ARCHITECTURE
results in empty or invalid base image name
```

It's harmless. The `ARG`s used in `FROM` have no default values, so a build run without `--build-arg`
would ask for the image `tcl-core-x86:-`. `tools/build.sh` always passes both values. Giving the `ARG`s
defaults (`ARG ARCHITECTURE=x86`, `ARG TCL_VERSION=17.1`) would silence it, at the cost of repeating the
Makefile values in the Dockerfiles.

If the terminal closes, the build container keeps running; finish with step 3.

The work directory is `WORK_ROOT/RUST_VERSION`, by default `/mnt/sdb1/rust-i486-work/1.99.1`. It holds:

- the clone (`rust/`), with the i486 target added by `tools/add-i486-target.sh`;
- the build tree (`rust/build/`);
- the complete log (`rust/rust-$RUST_VERSION-i486.build.log`);
- the release files (`release/`).

Running `make build` again for the same version **resumes**: the clone is kept and `x.py dist`
continues where it stopped. For a clean build of the same version, delete the work directory first.

---

## 2. Monitor the build

```sh
WORK=/mnt/sdb1/rust-i486-work/$RUST_VERSION

# Everything the container prints (tce-load, clone, configure, TLS check, x.py)
sudo docker logs -f rust-i486-build

# The complete x.py output, never clipped
tail -f $WORK/rust/rust-$RUST_VERSION-i486.build.log

# Still running?
sudo docker ps --filter name=rust-i486-build
```

`runbook/OBSERVING_A_BUILD.md` explains what each phase looks like in `top` (the clone, LLVM, the Rust
compile) and what limits it: the speed of one core, the number of cores, or the disk.

To see whether the build waits for the disk or for the CPU, see "Measure" in `runbook/RAM_WRITEBACK.md`.

---

## 3. If the build fails, or the terminal closed

If the build fails, `make build` stops with exit status 3 and keeps the container so its logs can be read:

```sh
sudo docker logs rust-i486-build 2>&1 | tail -50
```

Fix the problem, then run `make build` again: it removes the old container and resumes.

If the terminal closed while the build was running, finish by hand:

```sh
sudo docker wait rust-i486-build          # waits, then prints the exit status
# If it printed 0:
sudo docker rm rust-i486-build
tools/copy-artifacts.sh $RUST_VERSION /mnt/sdb1/rust-i486-work/$RUST_VERSION
make image
```

---

## 4. Release files

`tools/copy-artifacts.sh` (step 3 of `make build`) copies these files from the work directory into
`release/$RUST_VERSION/`, checks the checksums and signs the tarball (GPG asks for your key passphrase):

- `rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz`
- `rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.sha512.txt` and `….md5.txt`
- `rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.sig`
- `rust-$RUST_VERSION-i486.build.log`
- `rust-$RUST_VERSION-i486.bootstrap.toml`
- `rust-$RUST_VERSION-i486.source.patch` (the change made to the upstream source)

---

## 5. Verify the release files and the image

```sh
cd release/$RUST_VERSION
ls -lh
sha512sum -c rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.sha512.txt
md5sum -c rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.md5.txt
gpg --verify rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.sig rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz
grep "^tools" rust-$RUST_VERSION-i486.bootstrap.toml   # expect ["cargo", "clippy", "rustdoc"], no spaces
grep '^+++' rust-$RUST_VERSION-i486.source.patch      # expect mod.rs, i486_unknown_linux_gnu.rs, sanity.rs
tail -5 rust-$RUST_VERSION-i486.build.log
cd -

# The image: toolchain present, rustdoc and clippy included, size in the hundreds of MB
sudo docker run --rm linichotmailca/rust-i486:$RUST_VERSION sh -c 'rustc -vV && rustdoc -V && cargo clippy -V'
sudo docker images linichotmailca/rust-i486
```

---

## 5b. Check that it runs as a 486

The image build already ran `check-i486` on a test program and on `libstd-*.so` (step 4 fails if they
contain an instruction the 486 lacks). Two more checks, on the build machine:

```sh
# Run rustc and cargo, compile tools/i486-smoke.rs and run it, all as a 486 (QEMU user mode).
# Needs qemu-user-static (Debian: sudo apt install qemu-user-static). Takes a few minutes.
sudo tools/qemu-486-check.sh linichotmailca/rust-i486:$RUST_VERSION
# For comparison, the same as a Pentium II:
sudo CPU=pentium2 tools/qemu-486-check.sh linichotmailca/rust-i486:$RUST_VERSION

# Static scan of the whole toolchain (about 2 minutes). Read it, don't expect "ok":
# rustc and cargo contain SSE code that crates like memchr only run after CPUID says the CPU
# has SSE. Look at cmpxchg8b: with 64-bit atomics disabled, Rust code should not contain it,
# so if some shows up, find where it comes from (C/C++ code compiled without -march=i486 is
# the likely cause) and confirm with qemu-486-check.sh above.
sudo docker run --rm linichotmailca/rust-i486:$RUST_VERSION sh -c \
  'check-i486 /usr/local/bin/rustc /usr/local/bin/cargo /usr/local/lib/librustc_driver-*.so'
```

QEMU traps `cmov`, `cmpxchg8b`, `fcomi` and SSE but not multi-byte NOPs, `endbr32` or `rdtsc`, which is
why both checks exist. Neither replaces a run on real hardware.

---

## 6. If the image build fails

Step 4 of `make build` can fail on its own. One example is BuildKit's
`failed to prepare extraction snapshot … parent snapshot … does not exist`, a known BuildKit bug with
the containerd image store; retrying usually works. The release files are already in
`release/$RUST_VERSION/`, so only the image needs rebuilding, which takes minutes:

```sh
make image
```

---

## 7. Push the Docker image

Docker Hub credentials must be active (`docker login`).
Pushing an existing version tag replaces it. Its digest changes, so mention that in the release notes.

```sh
docker push linichotmailca/rust-i486:$RUST_VERSION
docker push linichotmailca/rust-i486:latest
```

---

## 8. Publish the GitHub release

Release files go to GitHub Releases, not into git: `release/` is in `.gitignore`, and the tarball is
larger than GitHub's 100 MB file limit. The public key is the tracked `linic.asc` at the root of the repo.

```sh
cd release/$RUST_VERSION
gh release create "$RUST_VERSION" --title "$RUST_VERSION" \
    rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz \
    rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.sha512.txt \
    rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.md5.txt \
    rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz.sig \
    rust-$RUST_VERSION-i486.build.log \
    rust-$RUST_VERSION-i486.bootstrap.toml \
    rust-$RUST_VERSION-i486.source.patch \
    ../../linic.asc
cd -
```

`tools/gh-release-create.sh $RUST_VERSION`, run from the root of the repo, does the same.
Without `gh`, create the release on github.com and upload the same eight files.
If the key ever changes, export only your own key (`gpg --armor --export <your key id> > linic.asc`):
a plain `gpg --armor --export` writes every key in the keyring.

Then check the download script from an empty directory:

```sh
mkdir /tmp/release-check && cd /tmp/release-check && ~/path/to/rust-i486/tools/github-release-download.sh $RUST_VERSION
```

---

## If the TLS check before `x.py dist` fails

`tools/build-locally.sh` checks index.crates.io, static.crates.io and static.rust-lang.org against
Tiny Core's CA bundle and stops with exit status 4 if one fails. See "If the TLS check fails" in `README.md`:

```sh
./tools/get-certificate.sh /tmp/certificates
./tools/show-cert-info.sh /tmp/certificates/index.crates.io.crt
```
