#!/usr/bin/env bash
# install-tools.sh: install the pinned proof tools without root, and print the PATH line to use
# usage: install-tools.sh <prefix>
# Runs on x86-64 Linux.  Needs curl, git, make and a C++ compiler.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -euo pipefail
[ $# = 1 ] || { echo "usage: install-tools.sh <prefix>" >&2; exit 1; }
[ "$(uname -sm)" = "Linux x86_64" ] || { echo "install-tools.sh: only x86-64 Linux is supported" >&2; exit 1; }
mkdir -p "$1/bin"
prefix=$(realpath "$1")
tmp=$(mktemp -d "$prefix/tmp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'echo "install-tools.sh: FAILED at line $LINENO" >&2' ERR

archive() { # directory, url, sha256
  [ -d "$prefix/$1" ] && return
  echo "Downloading $1"
  curl -fsSL --retry 3 -o "$tmp/archive" "$2"
  echo "$3  $tmp/archive" | sha256sum --check --quiet
  mkdir "$tmp/$1"
  tar -xf "$tmp/archive" -C "$tmp/$1" --strip-components=1
  mv "$tmp/$1" "$prefix/$1"
}

checkout() { # directory, url, commit, optional tag, optional build command
  [ -d "$prefix/$1" ] && return
  echo "Cloning $1"
  git init -q "$tmp/$1"
  git -C "$tmp/$1" fetch -q --depth 1 "$2" "$3" ${4:+"refs/tags/$4:refs/tags/$4"}
  git -C "$tmp/$1" -c advice.detachedHead=false checkout -q "$3"
  (cd "$tmp/$1" && eval "${5:-true}") > "$tmp/build.log" 2>&1 || { cat "$tmp/build.log" >&2; false; }
  mv "$tmp/$1" "$prefix/$1"
}

archive oss-cad-suite-20261116 \
  https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2026-11-16/oss-cad-suite-linux-x64-20261116.tgz \
  ce7ae7e795440f7709025b589bd907950a409b4155b0be5828afb82d41e32d22
archive sail-0.20.3 \
  https://github.com/rems-project/sail/releases/download/0.20.3-binary/sail-Linux-x86_64.tar.gz \
  8d7cd75624ece407d7001ad32905a13ae111d5cc1a055404f21510e113207e3f
archive sail-riscv-sim-0.17.1 \
  https://github.com/riscv/sail-riscv/releases/download/0.17.1/sail-riscv-Linux-x86_64.tar.gz \
  840cc6e51834ad9ef2906bb96f948aee6d5e18ddbe6d40fc30310c58b9d8893d
checkout cadical-2.1.3 https://github.com/arminbiere/cadical \
  f13d74439a5b5c963ac5b02d05ce93a8098018b8 rel-2.1.3 './configure && make -j "$(nproc)"'
checkout cake_lpr-2f20b14 https://github.com/tanyongkiam/cake_lpr \
  2f20b1486c7c22d9e78417c6e956004b3f0bf1f2 "" 'make cake_lpr'
checkout sail-riscv-0.17.1 https://github.com/riscv/sail-riscv \
  23337e32c831e3cb569f5c3ffd7e3bfea1c62524 0.17.1

# The OSS CAD Suite scripts find their files from their own path, so they need wrappers instead of links
for tool in sby yosys yosys-smtbmc bitwuzla yices-smt2 cvc5; do
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$prefix/oss-cad-suite-20261116/bin/$tool" > "$prefix/bin/$tool"
  chmod +x "$prefix/bin/$tool"
done
ln -sfn ../sail-0.20.3/bin/sail ../sail-0.20.3/bin/z3 ../cadical-2.1.3/build/cadical ../cake_lpr-2f20b14/cake_lpr \
  ../sail-riscv-sim-0.17.1/bin/sail_riscv_sim "$prefix/bin/"
ln -sfn sail-riscv-0.17.1 "$prefix/sail-riscv"
for tool in sby yosys yosys-smtbmc bitwuzla yices-smt2 cvc5 sail z3 cadical cake_lpr sail_riscv_sim; do
  [ -x "$prefix/bin/$tool" ] || { echo "install-tools.sh: $tool is missing from $prefix/bin" >&2; exit 1; }
done

echo "Installed.  Run formal-wally --tools $prefix, or to run the scripts by hand:"
echo "export PATH=$prefix/bin:\$PATH"
