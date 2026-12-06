#!/bin/sh

###################################################################
# Copyright (C) 2026  linic@hotmail.ca Subject to GPL-3.0 license.#
# https://github.com/linic/rust-i486                              #
###################################################################

##################################################################
# Look for instructions an i486 does not have in ELF files, by
# disassembling them with objdump (binutils, part of compiletc).
#
# Errors (the file cannot run on a 486 if this code is reached):
#   cmpxchg8b                 Pentium
#   rdtsc rdtscp rdpmc        Pentium and later
#   cmov* fcmov* fcomi fucomi Pentium Pro (P6)
#   multi-byte nop, endbr32   Pentium Pro (0F 1F hint-NOP space)
#   MMX/SSE/AVX registers     Pentium MMX and later
#   sysenter fxsave popcnt... Pentium II and later (see PATTERN)
# Notes (fine if guarded, like std_detect does):
#   cpuid                     only some late 486 models have it
#
# This complements running under "qemu-i386 -cpu 486", which traps
# cmov, cmpxchg8b, fcomi and SSE but runs multi-byte NOPs, endbr32
# and rdtsc as if a 486 had them.
#
# A static scan cannot tell guarded code from unguarded code:
# glibc, OpenSSL and libatomic contain SSE or cmpxchg8b paths that
# they only take after checking the CPU. Scan the files built by
# this project (rustc, cargo, std, your programs), not system libs.
#
# Exit status: 0 clean, 1 at least one error, 2 usage.
##################################################################

if [ $# -lt 1 ]; then
  echo "usage: $0 FILE..."
  echo "For example: $0 target/release/hello /usr/local/lib/librustc_driver-*.so"
  exit 2
fi

# Mnemonics as printed by objdump (AT&T syntax). "nop" followed by an operand is a
# multi-byte NOP (0F 1F or another 0F 18..1F hint); a plain one-byte nop has none.
PATTERN='[[:space:]](cmpxchg8b|rdtscp?|rdpmc|cmov[a-z]+|fcmov[a-z]+|f(u)?comip?|nop[lw]?[[:space:]]+[^[:space:]]|endbr(32|64)|prefetch[a-z0-9]*|emms|femms|fxsave|fxrstor|[slm]fence|clflush|movnti|sysenter|sysexit|fisttp[a-z]*|popcnt|lzcnt|movbe|crc32[a-z]*)([[:space:]]|$)|%[xyz]mm[0-9]+|%mm[0-7]'

STATUS=0
for FILE in "$@"; do
  if [ ! -f "$FILE" ]; then
    echo "$FILE: not a file"
    STATUS=1
    continue
  fi
  REPORT="$(objdump -d --no-show-raw-insn "$FILE" 2>/dev/null \
    | grep -oE "$PATTERN" \
    | sed -E 's/^[[:space:]]+//; s/[[:space:]].*//; s/^%[xyz]mm[0-9]+$/(SSE or AVX register)/; s/^%mm[0-7]$/(MMX register)/' \
    | sort | uniq -c | sort -rn)"
  CPUID="$(objdump -d --no-show-raw-insn "$FILE" 2>/dev/null | grep -cE '[[:space:]]cpuid([[:space:]]|$)')"
  if [ -z "$REPORT" ]; then
    echo "$FILE: ok (cpuid: $CPUID)"
  else
    echo "$FILE: NOT i486-clean (cpuid: $CPUID)"
    echo "$REPORT" | sed 's/^/    /'
    STATUS=1
  fi
done
exit $STATUS
