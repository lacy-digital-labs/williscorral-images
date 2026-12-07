#!/usr/bin/env bash
# build.sh --pen-hand FILE [--out DIR] [--kernel-tarball FILE]
#
# Builds the whole ldl-pen-base image on an arm64 Linux machine: kernel,
# root file system, the userland's sources (for the source offer), then
# pack.sh. Run as root (sudo -E), because the root file system's files must be
# owned by root. See pen/README.md.
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

pen_hand=""
out="$PEN_DIR/out"
kernel_args=()
while [ $# -gt 0 ]; do
	case "$1" in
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
[ -n "$pen_hand" ] || die "usage: $0 --pen-hand FILE [--out DIR] [--kernel-tarball FILE]"
[ "$(id -u)" -eq 0 ] || die "run as root: sudo -E $0 ..."

load_versions
# Fail on missing pins before spending time on anything.
need_pin KERNEL_VERSION KERNEL_SHA256 DEBIAN_SUITE DEBIAN_SNAPSHOT \
	NODE_VERSION NODE_SHA256 NODE_SRC_SHA256
SOURCE_DATE_EPOCH="$(default_source_date_epoch)"
PEN_BUILD_COMMIT="$(build_commit)"
export SOURCE_DATE_EPOCH PEN_BUILD_COMMIT
log "$IMAGE_NAME $IMAGE_VERSION: linux $KERNEL_VERSION, debian $DEBIAN_SUITE ($DEBIAN_SNAPSHOT), node $NODE_VERSION, commit $PEN_BUILD_COMMIT"

"$PEN_DIR/scripts/build-kernel.sh" "${kernel_args[@]}"
"$PEN_DIR/scripts/build-rootfs.sh" --pen-hand "$pen_hand"
"$PEN_DIR/scripts/fetch-sources.sh"
"$PEN_DIR/scripts/pack.sh" --out "$out"
