# Shared helpers for the ldl-pen-base build scripts. Sourced, not run.
# shellcheck shell=bash

# The image's folder (pen/ in the williscorral-images repository), wherever the scripts are called from.
PEN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PEN_DIR
# Intermediate build output (kernel tree, root tree, manifest) goes to
# PEN_BUILD_DIR, by default build/<arch>; arch_setup sets it.
# Downloads are kept between builds in PEN_DOWNLOADS (all checked against
# versions.env, and shared by both architectures).
PEN_DOWNLOADS="${PEN_DOWNLOADS:-$PEN_DIR/downloads}"

log() { printf '==> %s\n' "$*" >&2; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

# Reads versions.env after checking that every line is a comment, blank, or a
# plain KEY="value" with no expansion characters, so sourcing it cannot run
# anything.
# shellcheck disable=SC2120 # the file argument is optional
# PEN_VERSIONS names another versions file (test.sh uses one of its own).
load_versions() {
	local file="${1:-${PEN_VERSIONS:-$PEN_DIR/versions.env}}" n=0 line
	[ -f "$file" ] || die "missing $file"
	while IFS= read -r line || [ -n "$line" ]; do
		n=$((n + 1))
		case "$line" in
		'' | '#'*) continue ;;
		esac
		if ! [[ "$line" =~ ^[A-Z][A-Z0-9_]*=\"[^\"\$\`\\]*\"$ ]]; then
			die "$file:$n: not a plain KEY=\"value\" line"
		fi
	done <"$file"
	# shellcheck disable=SC1090
	. "$file"
}

# Fails with a pointer to pin.sh when a pinned value is empty.
need_pin() {
	local name
	for name in "$@"; do
		[ -n "${!name:-}" ] || die "$name is not pinned in versions.env; run scripts/pin.sh --write on a machine that can reach the download sites, review the diff and commit it"
	done
}

sha256_of() { sha256sum "$1" | cut -d' ' -f1; }

# fetch_verified URL SHA256 DEST: downloads URL to DEST unless DEST already
# holds a file with the expected hash, then checks the hash. A mismatch is
# fatal and the bad file is removed.
fetch_verified() {
	local url="$1" want="$2" dest="$3" got
	[[ "$want" =~ ^[0-9a-f]{64}$ ]] || die "bad sha256 for $url: '$want'"
	if [ -f "$dest" ] && [ "$(sha256_of "$dest")" = "$want" ]; then
		log "have $(basename "$dest")"
		return 0
	fi
	mkdir -p "$(dirname "$dest")"
	log "downloading $url"
	curl --fail --location --silent --show-error --retry 3 --proto '=https' --tlsv1.2 \
		-o "$dest.part" "$url" || die "download failed: $url"
	got="$(sha256_of "$dest.part")"
	if [ "$got" != "$want" ]; then
		rm -f "$dest.part"
		die "sha256 mismatch for $url: expected $want, got $got"
	fi
	mv "$dest.part" "$dest"
}

# git in the checkout, also when run as root through sudo on a checkout owned
# by another user (git would otherwise refuse it as "dubious ownership"). Only
# reads metadata.
pen_git() { git -c safe.directory='*' -C "$PEN_DIR" "$@"; }

# The commit being built, or "unknown" outside a checkout.
build_commit() {
	if [ -n "${PEN_BUILD_COMMIT:-}" ]; then
		printf '%s\n' "$PEN_BUILD_COMMIT"
	else
		pen_git rev-parse HEAD 2>/dev/null || printf 'unknown\n'
	fi
}

# Commit time of the checkout, so two builds of one commit stamp the same
# times everywhere (kernel build stamp, file times in root.img, tarballs).
default_source_date_epoch() {
	if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then
		printf '%s\n' "$SOURCE_DATE_EPOCH"
	elif pen_git rev-parse --git-dir >/dev/null 2>&1; then
		pen_git log -1 --format=%ct
	else
		die "set SOURCE_DATE_EPOCH (not in a git checkout)"
	fi
}

# A UUID derived from a string, so the root file system's UUID and directory
# hash seed are fixed for a given image version.
uuid_from() {
	local h
	h="$(printf '%s' "$1" | sha256sum | cut -c1-32)"
	# Mark it as a version 4 (random) UUID with the RFC 4122 variant bits.
	printf '%s-%s-4%s-%x%s-%s\n' "${h:0:8}" "${h:8:4}" "${h:13:3}" \
		$(((0x${h:16:1} & 0x3) | 0x8)) "${h:17:3}" "${h:20:12}"
}

# The architectures an image is built for, in Debian's names.
# shellcheck disable=SC2034 # used by the scripts that source this file
PEN_ARCHES=(arm64 amd64)

# This machine's architecture in Debian's names (arm64, amd64), or what
# uname -m says when it is neither.
host_arch() {
	local m
	m="$(uname -m)"
	case "$m" in
	aarch64 | arm64) printf 'arm64\n' ;;
	x86_64 | amd64) printf 'amd64\n' ;;
	*) printf '%s\n' "$m" ;;
	esac
}

# arch_setup ARCH: checks ARCH (arm64 or amd64; empty means this machine's)
# and sets what differs between the two:
#
#   PEN_ARCH              arm64 or amd64 (exported, for the scripts it starts)
#   KERNEL_ARCH           the kernel's ARCH= (arm64, x86_64)
#   KERNEL_TARGET         the make target of the boot file (Image, bzImage)
#   KERNEL_BOOT_FILE      where the build leaves it, under the kernel tree
#   KERNEL_CROSS_DEFAULT  CROSS_COMPILE prefix when the host is the other arch
#   NODE_PLATFORM         nodejs.org's name for the tarball (linux-arm64, linux-x64)
#   NODE_SHA256_VAR       the versions.env pin of that tarball
#   RUST_TARGET           pen-hand's Rust target (static, musl)
#   ELF_MACHINE           what file(1) calls the machine of its executables
#   PEN_BUILD_DIR         build/<arch> unless set in the environment
#
# arm64 boots on Apple's Virtualization framework (VZLinuxBootLoader, which
# needs the uncompressed Image) and QEMU's virt machine; amd64 boots on QEMU's
# q35 machine with KVM, whose -kernel takes a bzImage.
# shellcheck disable=SC2034 # the names are used by the scripts that source this file
arch_setup() {
	PEN_ARCH="${1:-$(host_arch)}"
	case "$PEN_ARCH" in
	arm64)
		KERNEL_ARCH=arm64
		KERNEL_TARGET=Image
		KERNEL_BOOT_FILE=arch/arm64/boot/Image
		KERNEL_CROSS_DEFAULT=aarch64-linux-gnu-
		NODE_PLATFORM=linux-arm64
		NODE_SHA256_VAR=NODE_SHA256_ARM64
		RUST_TARGET=aarch64-unknown-linux-musl
		ELF_MACHINE='ARM aarch64'
		;;
	amd64)
		KERNEL_ARCH=x86_64
		KERNEL_TARGET=bzImage
		KERNEL_BOOT_FILE=arch/x86/boot/bzImage
		KERNEL_CROSS_DEFAULT=x86_64-linux-gnu-
		NODE_PLATFORM=linux-x64
		NODE_SHA256_VAR=NODE_SHA256_AMD64
		RUST_TARGET=x86_64-unknown-linux-musl
		ELF_MACHINE='x86-64'
		;;
	*) die "unknown architecture '$PEN_ARCH': use arm64 or amd64 (Debian's names)" ;;
	esac
	PEN_BUILD_DIR="${PEN_BUILD_DIR:-$PEN_DIR/build/$PEN_ARCH}"
	export PEN_ARCH
}

# Fails unless this machine is PEN_ARCH. The root file system and pen-hand are
# built natively only: each architecture on its own machine.
need_native_arch() {
	local host
	host="$(host_arch)"
	[ "$host" = "$PEN_ARCH" ] ||
		die "the $PEN_ARCH image must be built on an $PEN_ARCH machine, and this one is $(uname -m) ($host); build each architecture natively (the workflow uses ubuntu-24.04-arm for arm64 and ubuntu-24.04 for amd64)"
}

# The kernel fragments for PEN_ARCH, in the order they are applied: the
# common options, then the architecture's own.
kernel_fragments() {
	printf '%s\n' "$PEN_DIR/kernel/common.config" "$PEN_DIR/kernel/$PEN_ARCH.config"
}

# Running commands inside the root file system being built: a plain chroot,
# so the build machine must be the image's architecture.
CHROOT_MOUNTS=()

chroot_check() {
	local root="$1"
	[ "$(id -u)" -eq 0 ] || die "building the root file system needs root (file owners must be root in the image); run with sudo"
	need_native_arch
	[ -d "$root" ] || die "no root at $root"
}

# Mounts /proc and /dev into ROOT for package scripts; chroot_cleanup undoes it.
chroot_prepare() {
	local root="$1"
	mkdir -p "$root/proc" "$root/dev"
	mount -t proc proc "$root/proc"
	CHROOT_MOUNTS+=("$root/proc")
	mount --bind /dev "$root/dev"
	CHROOT_MOUNTS+=("$root/dev")
	# Name resolution for the package manager while building only; the image
	# itself gets an empty resolv.conf (a pen has no DNS).
	cp -L /etc/resolv.conf "$root/etc/resolv.conf"
}

chroot_cleanup() {
	local i
	for ((i = ${#CHROOT_MOUNTS[@]} - 1; i >= 0; i--)); do
		umount "${CHROOT_MOUNTS[$i]}" 2>/dev/null || umount -l "${CHROOT_MOUNTS[$i]}" || true
	done
	CHROOT_MOUNTS=()
}

# Reads the package list (comments and blank lines dropped).
read_packages() {
	grep -vE '^[[:space:]]*(#|$)' "$PEN_DIR/rootfs/packages.txt"
}

# The Debian archives on snapshot.debian.org at the pinned timestamp. A
# timestamp between two snapshots is served from the one before it, so the
# security archive can share the main archive's timestamp.
snapshot_url() { printf 'https://snapshot.debian.org/archive/%s/%s/\n' "$1" "$DEBIAN_SNAPSHOT"; }

# apply_dpkg_excludes ROOT CFG: removes from ROOT what dpkg's path-exclude and
# path-include lines in CFG would have kept out (the last matching line wins,
# and `*` also matches `/`, as with dpkg's fnmatch). For the packages
# debootstrap installed before CFG was in place. Only folders that an exclude
# pattern starts in are walked; folders left empty under them are removed.
apply_dpkg_excludes() {
	local root="$1" cfg="$2" line d f p i keep
	local -a kinds=() pats=() dirs=()
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in
		path-exclude=*)
			kinds+=(x)
			pats+=("${line#path-exclude=}")
			;;
		path-include=*)
			kinds+=(i)
			pats+=("${line#path-include=}")
			;;
		esac
	done <"$cfg"
	for i in "${!pats[@]}"; do
		[ "${kinds[$i]}" = x ] || continue
		d="${pats[$i]%%[*?[]*}"
		dirs+=("${d%/*}")
	done
	[ "${#dirs[@]}" -gt 0 ] || return 0
	while IFS= read -r -d '' f; do
		p="/${f#"$root"/}"
		keep=1
		for i in "${!pats[@]}"; do
			# shellcheck disable=SC2053 # a glob match on purpose
			if [[ "$p" == ${pats[$i]} ]]; then
				if [ "${kinds[$i]}" = x ]; then keep=0; else keep=1; fi
			fi
		done
		[ "$keep" -eq 1 ] || rm -f "$f"
	done < <(for d in "${dirs[@]}"; do
		[ -d "$root$d" ] && find "$root$d" -mindepth 1 \( -type f -o -type l \) -print0
	done)
	for d in "${dirs[@]}"; do
		[ -d "$root$d" ] && find "$root$d" -mindepth 1 -depth -type d -empty -delete
	done
	return 0
}

# copyright_licenses FILE: the licences a Debian copyright file names, for
# packages.tsv. A machine-readable (DEP-5) file gives the values of its
# License: fields, in order and without repeats, joined by ", ". Any other
# file gives "see copyright".
copyright_licenses() {
	local f="$1" out
	if [ ! -f "$f" ]; then
		printf 'unknown (no copyright file)\n'
		return 0
	fi
	if ! head -n 5 "$f" | grep -qiE '^Format:.*copyright-format'; then
		printf 'see copyright\n'
		return 0
	fi
	out="$(awk '
		tolower($0) ~ /^license:/ {
			v = $0
			sub(/^[^:]*:[ \t]*/, "", v)
			gsub(/[ \t]+/, " ", v)
			sub(/ $/, "", v)
			if (v != "" && !(v in seen)) { seen[v] = 1; out = (out == "" ? v : out ", " v) }
		}
		END { print out }' "$f")"
	printf '%s\n' "${out:-see copyright}"
}

# srcfiles_from_json SOURCE JSON_FILE: reads snapshot.debian.org's answer to
# /mr/package/SOURCE/VERSION/srcfiles?fileinfo=1 and prints one
# "sha1<TAB>file name" line per file of the source package (.dsc, tarballs).
srcfiles_from_json() {
	jq -r --arg src "$1" '
		.fileinfo as $fi | .result[] | .hash as $h
		| ([$fi[$h][] | .name | select(startswith($src + "_"))] + [$fi[$h][0].name]) | first
		| select(test("^[A-Za-z0-9][A-Za-z0-9.+~_-]*$")) | "\($h)\t\(.)"' "$2"
}

# write_package_lists ROOT DPKG_TSV MANIFEST_DIR: from DPKG_TSV (one
# "package<TAB>version<TAB>source<TAB>source version" line per installed
# package, from dpkg-query) writes MANIFEST_DIR/packages.tsv (with each
# package's licences), sources.tsv, installed.txt and copyright/<package>.
# Licences come from ROOT/usr/share/doc/<package>/copyright. A package whose
# doc folder is a link to another package's (allowed in Debian for packages of
# one source) uses the copyright file of a package with the same source.
write_package_lists() {
	local root="$1" tsv="$2" manifest="$3" pkg ver src srcver from cr lic
	local -A by_source=()
	while IFS=$'\t' read -r pkg _ src _; do
		if [ -f "$root/usr/share/doc/$pkg/copyright" ] && [ -z "${by_source[$src]:-}" ]; then
			by_source[$src]="$pkg"
		fi
	done <"$tsv"
	mkdir -p "$manifest/copyright"
	{
		printf 'name\tversion\tlicense\tsource\tsource_version\n'
		while IFS=$'\t' read -r pkg ver src srcver; do
			from="$pkg"
			[ -f "$root/usr/share/doc/$pkg/copyright" ] || from="${by_source[$src]:-$pkg}"
			cr="$root/usr/share/doc/$from/copyright"
			lic="$(copyright_licenses "$cr")"
			if [ -f "$cr" ]; then cp "$cr" "$manifest/copyright/$pkg"; fi
			printf '%s\t%s\t%s\t%s\t%s\n' "$pkg" "$ver" "$lic" "$src" "$srcver"
		done <"$tsv"
	} >"$manifest/packages.tsv"
	{
		printf 'source\tversion\n'
		cut -f3,4 "$tsv" | LC_ALL=C sort -u
	} >"$manifest/sources.tsv"
	cut -f1,2 "$tsv" | tr '\t' '=' >"$manifest/installed.txt"
}
