#!/usr/bin/env bash
# build-rootfs.sh [--arch ARCH] --pen-hand FILE
#
# Builds the pen's root file system tree for ARCH (arm64 or amd64) in
# build/ARCH/rootfs. ARCH defaults to this machine's and must be this
# machine's: the package scripts run in a plain chroot. Run as root: the
# files must be owned by root in the image. The userland is Debian
# (rootfs/debian.sh) plus Node.js from nodejs.org (rootfs/node.sh); this
# script adds what every pen image has, then checks that the tools the kits
# rely on run:
#
#   /sbin/pen-hand        the guest's init and exec service (from --pen-hand,
#                         built for aarch64-unknown-linux-musl or
#                         x86_64-unknown-linux-musl, static)
#   /work                 default mount point for the project folder
#   /etc/hostname         placeholder; pen-hand sets the pen's name at boot
#   /etc/resolv.conf      empty: a pen has no DNS, the gate resolves on the host
#   /etc/ldl-pen-release  image name and version
#   /usr/share/licenses/ldl-pen-base/  licence texts and the package list
#
# Package lists and licences for the sources bundle go to build/ARCH/manifest.
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

arch="${PEN_ARCH:-}"
pen_hand=""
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
	*) die "unknown argument $1" ;;
	esac
	shift
done
[ -n "$pen_hand" ] || die "usage: $0 [--arch arm64|amd64] --pen-hand FILE"
[ -f "$pen_hand" ] || die "no pen-hand binary at $pen_hand"
arch_setup "$arch"
need_native_arch
# pen-hand is PID 1 in a guest with no dynamic loader guarantees: it must be a
# static executable for the image's architecture.
if command -v file >/dev/null; then
	desc="$(file -b "$pen_hand")"
	case "$desc" in
	*"$ELF_MACHINE"*) ;;
	*) die "pen-hand is not an $PEN_ARCH ($ELF_MACHINE) executable: $desc" ;;
	esac
	case "$desc" in
	*static*) ;;
	*) die "pen-hand must be statically linked ($RUST_TARGET): $desc" ;;
	esac
fi

load_versions
build="$PEN_BUILD_DIR"
root="$build/rootfs"
manifest="$build/manifest"

[ "$(id -u)" -eq 0 ] || die "run as root (sudo -E $0 ...)"
# Never leave a half-built tree from an earlier run, and never delete a tree
# that still has something mounted inside it.
if [ -d "$root" ]; then
	if grep -qF " $root/" /proc/mounts; then
		die "something is still mounted under $root; unmount it first"
	fi
	rm -rf "$root"
fi
rm -rf "$manifest"
mkdir -p "$root" "$manifest"
chmod 0755 "$root"

log "userland ($PEN_ARCH): debian $DEBIAN_SUITE, node $NODE_VERSION"
"$PEN_DIR/rootfs/debian.sh" "$root" "$manifest"
"$PEN_DIR/rootfs/node.sh" "$root" "$manifest"

log "adding pen-hand and the pen layout"
# Debian merges /sbin into /usr/sbin (/sbin is a link), so this lands in
# /usr/sbin/pen-hand and the kernel's init=/sbin/pen-hand still finds it.
install -D -m 0755 -o 0 -g 0 "$pen_hand" "$root/sbin/pen-hand"
# /work belongs to the pen user, so a pen with no project folder still has a
# place to work. A folder share mounted there hides it.
install -d -m 0755 -o 1000 -g 1000 "$root/work"
install -d -m 0755 -o 0 -g 0 "$root/run" "$root/tmp"
chmod 1777 "$root/tmp"
printf 'pen\n' >"$root/etc/hostname"
printf '127.0.0.1\tlocalhost pen\n::1\tlocalhost pen\n' >"$root/etc/hosts"
printf 'NAME="%s"\nVERSION="%s"\nARCH="%s"\nDISTRO="debian"\nDEBIAN_SUITE="%s"\nDEBIAN_SNAPSHOT="%s"\nNODE_VERSION="%s"\n' \
	"$IMAGE_NAME" "$IMAGE_VERSION" "$PEN_ARCH" "$DEBIAN_SUITE" "$DEBIAN_SNAPSHOT" "$NODE_VERSION" >"$root/etc/ldl-pen-release"

lic="$root/usr/share/licenses/$IMAGE_NAME"
install -d -m 0755 "$lic"
cp -a "$PEN_DIR/LICENSES/." "$lic/"
cp "$PEN_DIR/SOURCE-OFFER.md" "$lic/"
cp "$manifest/packages.tsv" "$lic/packages.tsv"
if [ -d "$manifest/licenses" ] && [ -n "$(ls -A "$manifest/licenses")" ]; then
	cp -a "$manifest/licenses" "$lic/packages"
fi

# --- Smoke test ------------------------------------------------------------------
# Run what pen-hand and the kits rely on, the way pen-hand starts commands: a
# clean environment with its PATH, as the pen user (uid 1000) or as root.
base_path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
in_root() {
	local user="$1" home="$2"
	shift 2
	chroot --userspec="$user:$user" "$root" /usr/bin/env -i PATH="$base_path" \
		HOME="$home" USER="$(if [ "$user" = 0 ]; then echo root; else echo pen; fi)" LANG=C.UTF-8 "$@"
}
log "smoke test"
trap chroot_cleanup EXIT
chroot_prepare "$root"
[ -x "$root/bin/sh" ] || die "no /bin/sh (kit setup runs /bin/sh -c)"
[ "$(in_root 1000 /home/pen /usr/bin/id -u)" = 1000 ] || die "the pen user is not uid 1000"
# shellcheck disable=SC2016 # expanded by the pen's bash, not here
[ "$(in_root 1000 /home/pen /bin/bash -c 'echo "$HOME"')" = /home/pen ] || die "bash does not run as pen"
for cmd in "git --version" "curl --version" "ssh -V" "python3 --version" "rg --version" \
	"node --version" "npm --version" "npx --version"; do
	# shellcheck disable=SC2086 # split on purpose
	out="$(in_root 1000 /home/pen $cmd 2>&1)" || die "$cmd failed: $out"
	log "  ${out%%$'\n'*}"
done
in_root 1000 /home/pen node -e 'require("https"); require("zlib"); require("crypto").createHash("sha256")' ||
	die "node can't load its core modules"
prefix="$(in_root 0 /root npm config get prefix)"
[ "$prefix" = /usr/local ] || die "npm's global prefix is $prefix, not /usr/local"
cache="$(in_root 0 /root npm config get cache)"
[ "$cache" = /run/npm-cache ] || die "root's npm cache is $cache, not /run/npm-cache"
chroot_cleanup
trap - EXIT
# Written after the smoke test, whose chroot borrowed the host's resolv.conf.
printf '# A pen has no DNS server: names are resolved on the host by the gate.\n' >"$root/etc/resolv.conf"

# Caches, logs and anything the smoke test left have no place in the image.
rm -rf "$root"/var/cache/apt/* "$root"/var/log/* "$root"/run/* \
	"$root"/root/.bash_history "$root"/root/.cache "$root"/root/.npm "$root"/home/pen/.npm \
	"$root"/tmp/* 2>/dev/null || true

# Same file times on every build of one commit.
sde="$(default_source_date_epoch)"
find "$root" -xdev -exec touch -h -d "@$sde" {} +

used_mb="$(du -sxm "$root" | cut -f1)"
log "root file system: $used_mb MB in $root"
