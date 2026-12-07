#!/usr/bin/env bash
# build-kernel.sh [--config-only] [--tarball FILE] [--jobs N]
#
# Builds the pen kernel: the pinned kernel.org tarball, `allnoconfig` plus
# kernel/pen.config, `olddefconfig`, the "options stuck" check, then the
# uncompressed arm64 `Image` (VZLinuxBootLoader can't boot a compressed one).
#
# Output in build/kernel-out/: Image, config (the final .config) and
# version. On an x86_64 host it cross-compiles with aarch64-linux-gnu-
# (Ubuntu: apt install gcc-aarch64-linux-gnu); override with CROSS_COMPILE.
#
#   --config-only   stop after the config check (quick; no compile)
#   --tarball FILE  use this linux-*.tar.xz instead of downloading it (still
#                   checked against the pinned sha256)
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

config_only=0
tarball=""
jobs="$(nproc)"
while [ $# -gt 0 ]; do
	case "$1" in
	--config-only) config_only=1 ;;
	--tarball)
		tarball="$2"
		shift
		;;
	--jobs)
		jobs="$2"
		shift
		;;
	*) die "unknown argument $1" ;;
	esac
	shift
done

load_versions
need_pin KERNEL_VERSION KERNEL_SHA256

build="$PEN_BUILD_DIR"
downloads="$PEN_DOWNLOADS"
src="$build/linux-$KERNEL_VERSION"
out="$build/kernel-out"
major="${KERNEL_VERSION%%.*}"
url="https://cdn.kernel.org/pub/linux/kernel/v${major}.x/linux-${KERNEL_VERSION}.tar.xz"

if [ -n "$tarball" ]; then
	[ "$(sha256_of "$tarball")" = "$KERNEL_SHA256" ] || die "$tarball does not match KERNEL_SHA256"
	mkdir -p "$downloads"
	cp -f "$tarball" "$downloads/linux-$KERNEL_VERSION.tar.xz"
else
	fetch_verified "$url" "$KERNEL_SHA256" "$downloads/linux-$KERNEL_VERSION.tar.xz"
fi

# Always start from a fresh tree, so nothing from an earlier build leaks in.
rm -rf "$src"
mkdir -p "$build"
log "unpacking linux-$KERNEL_VERSION"
tar -xJf "$downloads/linux-$KERNEL_VERSION.tar.xz" -C "$build"

make_args=(ARCH=arm64 -C "$src")
if ! host_is_arm64; then
	cross="${CROSS_COMPILE:-aarch64-linux-gnu-}"
	command -v "${cross}gcc" >/dev/null || die "${cross}gcc not found (apt install gcc-aarch64-linux-gnu)"
	make_args+=("CROSS_COMPILE=$cross")
elif [ -n "${CROSS_COMPILE:-}" ]; then
	make_args+=("CROSS_COMPILE=$CROSS_COMPILE")
fi

# Reproducible build stamps (see the kernel's Documentation/kbuild/reproducible-builds.rst).
sde="$(default_source_date_epoch)"
export KBUILD_BUILD_TIMESTAMP
KBUILD_BUILD_TIMESTAMP="$(date -u -d "@$sde" '+%Y-%m-%d %H:%M:%S UTC')"
export KBUILD_BUILD_USER="ldl" KBUILD_BUILD_HOST="ldl-pen-build" KBUILD_BUILD_VERSION="1"

log "config: allnoconfig + kernel/pen.config"
# KCONFIG_ALLCONFIG makes allnoconfig start from our fragment's values; every
# option we don't name stays off.
make "${make_args[@]}" KCONFIG_ALLCONFIG="$PEN_DIR/kernel/pen.config" allnoconfig >/dev/null
make "${make_args[@]}" olddefconfig >/dev/null
"$PEN_DIR/scripts/check-config.sh" "$PEN_DIR/kernel/pen.config" "$src/.config"

mkdir -p "$out"
cp "$src/.config" "$out/config"
printf '%s\n' "$KERNEL_VERSION" >"$out/version"
if [ "$config_only" -eq 1 ]; then
	log "config only: final config in $out/config"
	exit 0
fi

log "building Image with $jobs jobs"
make "${make_args[@]}" -j"$jobs" Image
cp "$src/arch/arm64/boot/Image" "$out/Image"
log "kernel: $out/Image ($(du -h "$out/Image" | cut -f1))"
