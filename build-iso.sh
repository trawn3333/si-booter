#!/bin/bash
# Build dist/si-booter.iso from the config in this repo.
# Edit config/si-booter.conf and config/startup.conf, then run this script.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
cd "$ROOT"

BUILDROOT_VERSION=2025.02.20
BUILDROOT_SHA256=44904ee44ac6750e06135454ed5cbcb8ea9354e6d5b7e2b2668581bd8b6ba1b6
BUILDROOT_URL="https://buildroot.org/downloads/buildroot-${BUILDROOT_VERSION}.tar.gz"

SRC="$ROOT/build/buildroot-${BUILDROOT_VERSION}"
OUT="$ROOT/build/output"
DL="$ROOT/build/dl"
TARBALL="$DL/buildroot-${BUILDROOT_VERSION}.tar.gz"
ISO="$ROOT/dist/si-booter.iso"

APT_LINE="sudo apt install build-essential bash patch gzip bzip2 perl tar cpio unzip rsync file bc wget python3 flex bison libssl-dev libelf-dev"

missing=()
need() {
	if ! command -v "$1" >/dev/null 2>&1; then
		missing+=("$1")
	fi
}

for cmd in gcc g++ make bash patch gzip bzip2 perl tar cpio unzip rsync file bc wget python3 flex bison install find sed awk; do
	need "$cmd"
done

dev_missing=()
if ! printf '#include <libelf.h>\n' | gcc -E - >/dev/null 2>&1; then
	dev_missing+=("libelf-dev (header libelf.h)")
fi
if ! printf '#include <openssl/ssl.h>\n' | gcc -E - >/dev/null 2>&1; then
	dev_missing+=("libssl-dev (header openssl/ssl.h)")
fi

if [ "${#missing[@]}" -ne 0 ] || [ "${#dev_missing[@]}" -ne 0 ]; then
	echo "build-iso.sh: required host tools are missing." >&2
	if [ "${#missing[@]}" -ne 0 ]; then
		echo "  commands:" >&2
		printf '    %s\n' "${missing[@]}" >&2
	fi
	if [ "${#dev_missing[@]}" -ne 0 ]; then
		echo "  development files:" >&2
		printf '    %s\n' "${dev_missing[@]}" >&2
	fi
	echo >&2
	echo "On Pop!_OS, install them with:" >&2
	echo "  $APT_LINE" >&2
	exit 1
fi

if [ ! -f "$ROOT/config/si-booter.conf" ]; then
	echo "build-iso.sh: missing $ROOT/config/si-booter.conf" >&2
	exit 1
fi
# shellcheck disable=SC1091
. "$ROOT/config/si-booter.conf"
if [ ! -f "$ROOT/${STARTUP:-config/startup.conf}" ]; then
	echo "build-iso.sh: startup list not found: $ROOT/${STARTUP:-config/startup.conf}" >&2
	exit 1
fi

mkdir -p "$DL" "$ROOT/dist" "$OUT"

if [ ! -d "$SRC" ]; then
	if [ ! -f "$TARBALL" ]; then
		echo "build-iso.sh: downloading Buildroot ${BUILDROOT_VERSION}"
		curl -fL --retry 3 -o "$TARBALL.partial" "$BUILDROOT_URL"
		mv "$TARBALL.partial" "$TARBALL"
	fi
	echo "build-iso.sh: checking Buildroot tarball"
	echo "${BUILDROOT_SHA256}  ${TARBALL}" | sha256sum -c -
	echo "build-iso.sh: extracting Buildroot"
	tar -C "$ROOT/build" -xzf "$TARBALL"
fi

jobs=$(nproc)
echo "build-iso.sh: configuring (Buildroot ${BUILDROOT_VERSION}, ${jobs} jobs)"
make -C "$SRC" O="$OUT" BR2_EXTERNAL="$ROOT/br2-external" si_booter_defconfig

echo "build-iso.sh: building the ISO. The first build downloads and compiles the toolchain and kernel."
echo "build-iso.sh: on a 4-core machine that is often 20 to 45 minutes. Later builds are shorter."
start=$SECONDS
set +e
make -C "$SRC" O="$OUT" BR2_EXTERNAL="$ROOT/br2-external" -j"$jobs"
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
	echo "build-iso.sh: build failed (make exit ${rc})." >&2
	echo "The Buildroot tree is $SRC and the output is $OUT." >&2
	exit "$rc"
fi

img="$OUT/images/rootfs.iso9660"
if [ ! -f "$img" ]; then
	echo "build-iso.sh: build finished but $img is missing." >&2
	exit 1
fi
cp -f "$img" "$ISO"
elapsed=$((SECONDS - start))
echo "build-iso.sh: wrote $ISO (${elapsed}s this run)"
echo "Test it with:  ./run-qemu.sh"
echo "Other NIC:     ./run-qemu.sh e1000"
