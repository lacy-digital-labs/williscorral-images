#!/usr/bin/env bash
# pack.sh [--arch ARCH] [--out DIR]
#
# Packs a built kernel and root tree of ARCH (arm64 or amd64; default: this
# machine's) into a pen image folder that `williscorral pen image add DIR`
# takes, plus the sources bundle. DIR defaults to out/ARCH:
#
#   kernel        arm64: the uncompressed Image; amd64: the bzImage
#   root.img      raw ext4, made with `mkfs.ext4 -d` (no root or loop device
#                 needed for this step; reading the tree needs root because
#                 some files in it are root-only)
#   image.json    corral_pen::store::ImageInfo, with arch ARCH
#   SHA256SUMS    every file here, sources/ included
#   sources/      $IMAGE_NAME-$IMAGE_VERSION-ARCH-sources.tar.gz (manifest,
#                 kernel config, package list, build scripts, licences and
#                 copyright files), $IMAGE_NAME-$IMAGE_VERSION-ARCH-debian-sources.tar
#                 (every Debian source package the userland was built from),
#                 the Node.js source tarball and the kernel tarball (these two
#                 are the same for both architectures)
#
# A release carries both architectures under other names (kernel.ARCH,
# root.ARCH.img, ...); scripts/release-files.sh makes them from this folder.
#
# Reads build/ARCH/kernel-out, build/ARCH/rootfs and build/ARCH/manifest (and
# the files build/ARCH/manifest/source-files.tsv lists, from downloads/).
# Packing needs no particular machine: an amd64 machine can pack an arm64
# tree.
#
# Environment:
#   SOURCES_URL        where the sources are published (the image's release
#                      page); goes into image.json. The workflow sets it for a
#                      release; a local build gets a placeholder.
#   PEN_HAND_COMMIT    the williscorral commit pen-hand was built from (the
#                      workflow sets it to WILLISCORRAL_REF); goes into the
#                      sources bundle's manifest.json, "unknown" if unset
#   ROOT_MAX_USED_MB   fail if the root tree is bigger than this (default 512;
#                      the Debian userland is about 230 MB and Node about 160 MB)
#   ROOT_ROOM_MB       free room added to the file system (default 512)
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

arch="${PEN_ARCH:-}"
out=""
while [ $# -gt 0 ]; do
	case "$1" in
	--arch)
		arch="$2"
		shift
		;;
	--out)
		out="$2"
		shift
		;;
	*) die "unknown argument $1" ;;
	esac
	shift
done

arch_setup "$arch"
out="${out:-$PEN_DIR/out/$PEN_ARCH}"
load_versions
build="$PEN_BUILD_DIR"
kout="$build/kernel-out"
root="$build/rootfs"
manifest="$build/manifest"
for f in "$kout/kernel" "$kout/config" "$kout/fragment.config" "$kout/version" "$manifest/packages.tsv" "$manifest/userland.json"; do
	[ -f "$f" ] || die "missing $f (run build-kernel.sh and build-rootfs.sh first)"
done
[ -x "$root/sbin/pen-hand" ] || die "missing $root/sbin/pen-hand (run build-rootfs.sh first)"
command -v jq >/dev/null || die "jq not found"
command -v mkfs.ext4 >/dev/null || die "mkfs.ext4 not found (e2fsprogs)"

kernel_version="$(cat "$kout/version")"
sde="$(default_source_date_epoch)"
commit="$(build_commit)"
max_used="${ROOT_MAX_USED_MB:-512}"
room="${ROOT_ROOM_MB:-512}"
sources_url="${SOURCES_URL:-not yet published: see SOURCE-OFFER.md in the sources bundle}"

rm -rf "$out"
mkdir -p "$out/sources"

# mkfs.ext4 -d copies each file's ctime from the build tree, and ctime can't be
# set from user space (touch moves it to now), so set every used inode's times
# to SOURCE_DATE_EPOCH afterwards with debugfs. Used inodes are read from the
# inode bitmaps: everything in a group that dumpe2fs doesn't list as free.
normalize_inode_times() {
	local img="$1" t="$2" cmds
	cmds="$(mktemp)"
	dumpe2fs "$img" 2>/dev/null | awk -v t="$t" '
		/^Inodes per group:/ { ipg = $4 }
		/^Group [0-9]+:/ { g = $2 + 0 }
		/^  Free inodes:/ {
			delete free
			line = $0; sub(/^  Free inodes: */, "", line)
			n = split(line, parts, /, */)
			for (i = 1; i <= n; i++) {
				if (parts[i] == "") continue
				if (split(parts[i], r, "-") == 2) { for (j = r[1]; j <= r[2]; j++) free[j] = 1 }
				else free[parts[i] + 0] = 1
			}
			for (ino = g * ipg + 1; ino <= (g + 1) * ipg; ino++) {
				if (ino in free) continue
				if (ino < 11 && ino != 2) continue
				for (f = 1; f <= 4; f++) {
					split("atime ctime mtime crtime", names, " ")
					printf "sif <%d> %s @%s\nsif <%d> %s_extra 0\n", ino, names[f], t, ino, names[f]
				}
			}
		}' >"$cmds"
	E2FSPROGS_FAKE_TIME="$t" debugfs -w -f "$cmds" "$img" >/dev/null 2>&1 || die "debugfs could not set inode times"
	rm -f "$cmds"
}

# --- kernel -------------------------------------------------------------------
cp "$kout/kernel" "$out/kernel"

# --- root.img -----------------------------------------------------------------
# Size: what the tree uses, plus 30% and ROOT_ROOM_MB of room, rounded up to
# 64 MB. The room has to hold one kit's agent: `npm install -g` of Claude Code
# or Codex unpacks about 420 MB (their native binaries), while npm's download
# cache goes to a tmpfs (/run, see rootfs/node.sh). A pen's spec asks for
# root_gb; once the runner grows the clone to that, the room can go back to
# 256 MB and the download gets smaller.
used_mb="$(du -sxm "$root" | cut -f1)"
[ "$used_mb" -le "$max_used" ] || die "root tree uses $used_mb MB, more than the $max_used MB budget"
size_mb=$(((used_mb * 13 / 10 + room + 63) / 64 * 64))
uuid="$(uuid_from "$IMAGE_NAME-$IMAGE_VERSION-$PEN_ARCH-root")"
seed="$(uuid_from "$IMAGE_NAME-$IMAGE_VERSION-$PEN_ARCH-hash-seed")"
log "root.img ($PEN_ARCH): $used_mb MB used, $size_mb MB file system, UUID $uuid"
# Deterministic: fixed UUID and directory hash seed, fixed time stamps
# (E2FSPROGS_FAKE_TIME for older e2fsprogs, SOURCE_DATE_EPOCH for newer), and
# every inode table and the journal written out now rather than lazily by the
# guest. -i 8192: one inode per 8 KB, since node_modules is many small files.
# -m 0: no blocks reserved for root.
E2FSPROGS_FAKE_TIME="$sde" SOURCE_DATE_EPOCH="$sde" \
	mkfs.ext4 -q -F -t ext4 -b 4096 -i 8192 -I 256 -m 0 -L pen-root -U "$uuid" \
	-E "hash_seed=$seed,root_owner=0:0,lazy_itable_init=0,lazy_journal_init=0,nodiscard" \
	-d "$root" "$out/root.img" "${size_mb}M" >/dev/null
normalize_inode_times "$out/root.img" "$sde"
e2fsck -fn "$out/root.img" >/dev/null || die "e2fsck found problems in root.img"

# --- image.json (corral_pen::store::ImageInfo) ----------------------------------
# The runner's own command line is
#   console=hvc0 root=/dev/vda rw init=/sbin/pen-hand quiet pen.config=pen-config
# and this cmdline is appended to it.
# The sha256 keys stay "kernel" and "root.img" for both architectures: the
# app stores the files under those names, whatever the release calls them.
jq -n --arg name "$IMAGE_NAME" --arg version "$IMAGE_VERSION" --arg arch "$PEN_ARCH" \
	--arg kernel "$(sha256_of "$out/kernel")" --arg root "$(sha256_of "$out/root.img")" \
	--arg sources "$sources_url" \
	'{name: $name, version: $version, arch: $arch, cmdline: "rootfstype=ext4",
	  sha256: {kernel: $kernel, "root.img": $root}, sources: $sources}' >"$out/image.json"

# --- sources bundle ---------------------------------------------------------------
stage="$build/sources-stage/$IMAGE_NAME-$IMAGE_VERSION-$PEN_ARCH-sources"
rm -rf "$build/sources-stage"
mkdir -p "$stage"
major="${kernel_version%%.*}"
kernel_url="https://cdn.kernel.org/pub/linux/kernel/v${major}.x/linux-${kernel_version}.tar.xz"
kernel_tar="$PEN_DOWNLOADS/linux-$kernel_version.tar.xz"
# The tarball's sha256 as it is published next to the image: the pinned one,
# which build-kernel.sh checked the download against.
ksha="$KERNEL_SHA256"
if [ -f "$kernel_tar" ]; then
	got="$(sha256_of "$kernel_tar")"
	[ -z "$ksha" ] || [ "$got" = "$ksha" ] || die "$kernel_tar does not match KERNEL_SHA256"
	ksha="$got"
fi

cp "$kout/config" "$stage/kernel.config"
# The fragments as applied: kernel/common.config, then kernel/ARCH.config.
cp "$kout/fragment.config" "$stage/kernel-fragment.config"
cp "$manifest/packages.tsv" "$manifest/userland.json" "$stage/"
for f in installed.txt sources.tsv source-files.tsv node.json; do
	if [ -f "$manifest/$f" ]; then cp "$manifest/$f" "$stage/"; fi
done
cp -a "$PEN_DIR/LICENSES" "$stage/LICENSES"
if [ -d "$manifest/licenses" ] && [ -n "$(ls -A "$manifest/licenses")" ]; then
	cp -a "$manifest/licenses" "$stage/LICENSES/packages"
fi
# Each Debian package's copyright file (the image keeps them in
# /usr/share/doc/<package>/copyright).
if [ -d "$manifest/copyright" ] && [ -n "$(ls -A "$manifest/copyright")" ]; then
	cp -a "$manifest/copyright" "$stage/LICENSES/debian"
fi
cp "$PEN_DIR/SOURCE-OFFER.md" "$stage/"
# The build scripts themselves (the "scripts used to control compilation and
# installation" the GPL asks for), without downloads or build output.
mkdir -p "$stage/build-scripts"
tar -C "$PEN_DIR" --exclude=./downloads --exclude=./build --exclude=./out -cf - . |
	tar -C "$stage/build-scripts" -xf -

# The userland's sources: Debian source packages in one tar (their files are
# compressed already) and Node's source tarball, as fetch-sources.sh listed
# them. Each file is checked again here.
debian_tar_name=""
node_json="$manifest/node.json"
[ -f "$node_json" ] || node_json=/dev/null
if [ -f "$manifest/source-files.tsv" ]; then
	debian_tar_name="$IMAGE_NAME-$IMAGE_VERSION-$PEN_ARCH-debian-sources.tar"
	dsrc="$build/sources-stage/debian-sources"
	mkdir -p "$dsrc"
	while IFS=$'\t' read -r path sha what; do
		case "/$path/" in */../* | *//*) die "odd path in source-files.tsv: $path" ;; esac
		[ -f "$PEN_DOWNLOADS/$path" ] || die "missing downloads/$path ($what); run fetch-sources.sh"
		[ "$(sha256_of "$PEN_DOWNLOADS/$path")" = "$sha" ] || die "downloads/$path changed since fetch-sources.sh"
		case "$path" in
		debian-src/*) ln "$PEN_DOWNLOADS/$path" "$dsrc/${path#debian-src/}" 2>/dev/null ||
			cp "$PEN_DOWNLOADS/$path" "$dsrc/" ;;
		*) cp "$PEN_DOWNLOADS/$path" "$out/sources/" ;;
		esac
	done <"$manifest/source-files.tsv"
	tar -C "$build/sources-stage" --sort=name --mtime="@$sde" --owner=0 --group=0 --numeric-owner \
		--mode=u=rwX,go=rX -cf "$out/sources/$debian_tar_name" debian-sources
	rm -rf "$dsrc"
elif [ -f "$manifest/sources.tsv" ]; then
	die "$manifest/source-files.tsv is missing: run fetch-sources.sh (the sources must ship with the image)"
else
	warn "no userland sources listed ($manifest/source-files.tsv); the sources folder is incomplete"
fi

jq -n --arg name "$IMAGE_NAME" --arg version "$IMAGE_VERSION" --arg arch "$PEN_ARCH" --arg commit "$commit" \
	--arg karch "$KERNEL_ARCH" --arg kboot "$KERNEL_TARGET" \
	--arg sde "$sde" --arg kv "$kernel_version" --arg kurl "$kernel_url" \
	--arg ksha "$ksha" --arg kimg "$(sha256_of "$out/kernel")" \
	--arg rimg "$(sha256_of "$out/root.img")" --arg hand "$(sha256_of "$root/sbin/pen-hand")" \
	--arg handcommit "${PEN_HAND_COMMIT:-unknown}" \
	--slurpfile userland "$manifest/userland.json" --slurpfile node "$node_json" \
	--arg debsrc "$debian_tar_name" \
	'{image: {name: $name, version: $version, arch: $arch,
	          built_from: ("lacy-digital-labs/williscorral-images, pen/ at commit " + $commit),
	          source_date_epoch: ($sde | tonumber),
	          sha256: {kernel: $kimg, "root.img": $rimg}},
	  kernel: {version: $kv, tarball: $kurl, tarball_sha256: $ksha,
	           tarball_file: ("linux-" + $kv + ".tar.xz"),
	           config: "kernel.config", boot_file: $kboot,
	           built_from: ("make ARCH=" + $karch + " allnoconfig with kernel-fragment.config, then olddefconfig, then make " + $kboot),
	           license: "GPL-2.0-only WITH Linux-syscall-note"},
	  userland: $userland[0],
	  node: ($node[0] // null),
	  debian_sources: ($debsrc | if . == "" then null else {archive: ., contents: "sources.tsv lists each source package and version; source-files.tsv lists each file with its sha256. Unpack one with: dpkg-source -x NAME_VERSION.dsc"} end),
	  packages: "packages.tsv",
	  pen_hand: {path: "/sbin/pen-hand", sha256: $hand,
	             built_from: ("lacy-digital-labs/williscorral, crates/pen-hand at commit " + $handcommit),
	             license: "Proprietary (Lacy Digital Labs); a separate program, not part of the GPL source offer"}}' \
	>"$stage/manifest.json"

# Kernel licence texts from the tree it was built from, when it is still there.
ksrc="$build/linux-$kernel_version"
if [ -d "$ksrc/LICENSES" ]; then
	mkdir -p "$stage/LICENSES/linux"
	cp "$ksrc/COPYING" "$stage/LICENSES/linux/COPYING"
	cp -a "$ksrc/LICENSES/preferred" "$ksrc/LICENSES/exceptions" "$stage/LICENSES/linux/"
fi

find "$stage" -exec touch -h -d "@$sde" {} +
bundle="$out/sources/$IMAGE_NAME-$IMAGE_VERSION-$PEN_ARCH-sources.tar.gz"
tar -C "$build/sources-stage" --sort=name --mtime="@$sde" --owner=0 --group=0 --numeric-owner \
	-cf - "$(basename "$stage")" | gzip -n -9 >"$bundle"
if [ -f "$kernel_tar" ]; then
	cp "$kernel_tar" "$out/sources/"
else
	warn "kernel tarball $kernel_tar is gone; the sources folder is incomplete"
fi

sums="$(cd "$out" && find . -type f -printf '%P\n' | LC_ALL=C sort | xargs sha256sum)"
printf '%s\n' "$sums" >"$out/SHA256SUMS"
log "$PEN_ARCH image in $out:"
(cd "$out" && ls -l kernel root.img image.json sources) >&2
