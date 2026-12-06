#!/bin/sh

###################################################################
# Copyright (C) 2025  linic@hotmail.ca Subject to GPL-3.0 license.#
# https://github.com/linic/rust-i486                              #
###################################################################

##################################################################
# Download a rust-i486 release from GitHub into the current
# directory and verify its checksums and signature.
##################################################################

set -e

if [ ! $# -eq 1 ]; then
  echo "RUST_VERSION is required. For example: ./github-release-download.sh 1.99.1"
  exit 1
fi
RUST_VERSION="$1"
BASE_URL="https://github.com/linic/rust-i486/releases/download/$RUST_VERSION"
TAR_GZ="rust-$RUST_VERSION-i486-unknown-linux-gnu.tar.gz"

download()
{
  wget -q "$BASE_URL/$1" && echo "Downloaded $1"
}

for FILE in "$TAR_GZ" "$TAR_GZ.sha512.txt" "$TAR_GZ.md5.txt" "$TAR_GZ.sig" linic.asc \
    "rust-$RUST_VERSION-i486.build.log" "rust-$RUST_VERSION-i486.bootstrap.toml" \
    "rust-$RUST_VERSION-i486.source.patch"; do
  download "$FILE"
done

sha512sum -c "$TAR_GZ.sha512.txt"
md5sum -c "$TAR_GZ.md5.txt"

# linic.asc comes from the same release, so this only shows that the tarball matches
# the signature. To trust it, compare the key fingerprint with one obtained another way.
gpg --import linic.asc
gpg --verify "$TAR_GZ.sig" "$TAR_GZ"
