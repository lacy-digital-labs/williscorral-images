#!/usr/bin/env bash
# build.sh [--arch ARCH] --pen-hand FILE [--out DIR] [--kernel-tarball FILE]
#
# Builds the whole ldl-pen-base image for ARCH (arm64 or amd64, Debian's
# names; default: this machine's) on a Linux machine of that architecture:
# kernel, root file system, the userland's sources (for the source offer),
# then pack.sh. Builds are native only: an amd64 machine can't build the arm64
# image and the other way round. Run as root (sudo -E), because the root file
# system's files must be owned by root. See pen/README.md.
#
# Output (default out/ARCH): kernel, root.img, image.json, SHA256SUMS and
# sources/, under the plain names `williscorral pen image add` takes;
# scripts/release-files.sh gives them their release names.
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

arch="${PEN_ARCH:-}"
pen_hand=""
out=""
kernel_args=()
while [ $# -gt 0 ]; do
	case "$1" in
	--arch)
		arch="$2"
		shift
		;;
	--pen-hand)
		pen_hand="$2"
		shift
		;;
	--out)
		out="$2"
		shift
		;;
	--kernel-tarball)
		kernel_args+=(--tarball "$2")
		shift
		;;
	*) die "unknown argument $1" ;;
	esac
	shift
done
[ -n "$pen_hand" ] || die "usage: $0 [--arch arm64|amd64] --pen-hand FILE [--out DIR] [--kernel-tarball FILE]"
arch_setup "$arch"
need_native_arch
[ "$(id -u)" -eq 0 ] || die "run as root: sudo -E $0 ..."
out="${out:-$PEN_DIR/out/$PEN_ARCH}"

load_versions
# Fail on missing pins before spending time on anything.
need_pin KERNEL_VERSION KERNEL_SHA256 DEBIAN_SUITE DEBIAN_SNAPSHOT \
	NODE_VERSION "$NODE_SHA256_VAR" NODE_SRC_SHA256
SOURCE_DATE_EPOCH="$(default_source_date_epoch)"
PEN_BUILD_COMMIT="$(build_commit)"
export SOURCE_DATE_EPOCH PEN_BUILD_COMMIT
log "$IMAGE_NAME $IMAGE_VERSION ($PEN_ARCH): linux $KERNEL_VERSION, debian $DEBIAN_SUITE ($DEBIAN_SNAPSHOT), node $NODE_VERSION, commit $PEN_BUILD_COMMIT"

# PEN_ARCH (exported by arch_setup) tells every step the architecture.
"$PEN_DIR/scripts/build-kernel.sh" "${kernel_args[@]}"
"$PEN_DIR/scripts/build-rootfs.sh" --pen-hand "$pen_hand"
"$PEN_DIR/scripts/fetch-sources.sh"
"$PEN_DIR/scripts/pack.sh" --out "$out"
