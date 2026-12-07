#!/usr/bin/env bash
# build-kernel.sh [--arch ARCH] [--config-only] [--tarball FILE] [--jobs N]
#
# Builds the pen kernel for ARCH (arm64 or amd64; default: this machine's):
# the pinned kernel.org tarball, `allnoconfig` plus kernel/common.config and
# kernel/ARCH.config, `olddefconfig`, the "options stuck" check, then the boot
# file: for arm64 the uncompressed `Image` (VZLinuxBootLoader can't boot a
# compressed one), for amd64 the `bzImage` that QEMU's -kernel takes.
#
# Output in build/ARCH/kernel-out/: kernel (the boot file), config (the final
# .config), fragment.config (the fragments as applied) and version.
#
# The image itself is built natively (build.sh), but this script also
# cross-compiles, so either kernel's config can be checked on any Linux
# machine: on the other architecture it uses CROSS_COMPILE, by default
# aarch64-linux-gnu- or x86_64-linux-gnu- (Ubuntu: apt install
# gcc-aarch64-linux-gnu or gcc-x86-64-linux-gnu).
#
#   --config-only   stop after the config check (quick; no compile)
#   --tarball FILE  use this linux-*.tar.xz instead of downloading it (still
#                   checked against the pinned sha256)
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

arch="${PEN_ARCH:-}"
config_only=0
tarball=""
jobs="$(nproc)"
while [ $# -gt 0 ]; do
	case "$1" in
	--arch)
		arch="$2"
		shift
		;;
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

arch_setup "$arch"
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

make_args=(ARCH="$KERNEL_ARCH" -C "$src")
if [ "$(host_arch)" != "$PEN_ARCH" ]; then
	cross="${CROSS_COMPILE:-$KERNEL_CROSS_DEFAULT}"
	command -v "${cross}gcc" >/dev/null || die "${cross}gcc not found (a cross compiler for $PEN_ARCH, or set CROSS_COMPILE)"
	make_args+=("CROSS_COMPILE=$cross")
elif [ -n "${CROSS_COMPILE:-}" ]; then
	make_args+=("CROSS_COMPILE=$CROSS_COMPILE")
fi

# Reproducible build stamps (see the kernel's Documentation/kbuild/reproducible-builds.rst).
sde="$(default_source_date_epoch)"
export KBUILD_BUILD_TIMESTAMP
KBUILD_BUILD_TIMESTAMP="$(date -u -d "@$sde" '+%Y-%m-%d %H:%M:%S UTC')"
export KBUILD_BUILD_USER="ldl" KBUILD_BUILD_HOST="ldl-pen-build" KBUILD_BUILD_VERSION="1"

rm -rf "$out"
mkdir -p "$out"
# The fragments as one file: common first, then the architecture's.
mapfile -t fragments < <(kernel_fragments)
cat "${fragments[@]}" >"$out/fragment.config"
log "config ($PEN_ARCH): ARCH=$KERNEL_ARCH allnoconfig + kernel/common.config + kernel/$PEN_ARCH.config"
# KCONFIG_ALLCONFIG makes allnoconfig start from our fragments' values; every
# option we don't name stays off.
make "${make_args[@]}" KCONFIG_ALLCONFIG="$out/fragment.config" allnoconfig >/dev/null
make "${make_args[@]}" olddefconfig >/dev/null
"$PEN_DIR/scripts/check-config.sh" --arch "$PEN_ARCH" "$src/.config" "${fragments[@]}"

cp "$src/.config" "$out/config"
printf '%s\n' "$KERNEL_VERSION" >"$out/version"
if [ "$config_only" -eq 1 ]; then
	log "config only: final config in $out/config"
	exit 0
fi

log "building $KERNEL_TARGET with $jobs jobs"
make "${make_args[@]}" -j"$jobs" "$KERNEL_TARGET"
cp "$src/$KERNEL_BOOT_FILE" "$out/kernel"
log "kernel: $out/kernel, $KERNEL_TARGET ($(du -h "$out/kernel" | cut -f1))"
