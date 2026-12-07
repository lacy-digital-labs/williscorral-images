#!/usr/bin/env bash
# release-files.sh --arch ARCH [--version V] [--sources DIR] IMAGE_DIR DEST
# release-files.sh --check [--version V] DEST
#
# One GitHub release (tag pen-image-v<version>) carries the image of every
# architecture. The app downloads the files by these names, so they are a
# contract with WillisCorral:
#
#   kernel.ARCH        the kernel (arm64: uncompressed Image; amd64: bzImage)
#   root.ARCH.img      the root file system (raw ext4)
#   image.ARCH.json    corral_pen::store::ImageInfo, "arch": ARCH; its sha256
#                      keys stay "kernel" and "root.img", the names the app
#                      stores the files under
#   SHA256SUMS.ARCH    sha256 of those three, under those names
#                      (sha256sum format: hash, two spaces, name)
#
# for ARCH arm64 and amd64, next to the sources of both:
#
#   ldl-pen-base-VERSION-ARCH-sources.tar.gz         bundle with manifest.json
#   ldl-pen-base-VERSION-ARCH-debian-sources.tar     Debian source packages
#   linux-KERNEL_VERSION.tar.xz                      shared by both
#   node-vNODE_VERSION.tar.xz                        shared by both
#
# The first form copies one architecture's image folder (what build.sh and
# pack.sh make: kernel, root.img, image.json, under the names
# `williscorral pen image add` takes) into DEST under the release names and
# writes SHA256SUMS.ARCH. With --sources (default: IMAGE_DIR/sources, if it
# exists) it also copies that architecture's source files into DEST; a file
# that is already there (the kernel and Node tarballs, from the other
# architecture) must be byte for byte the same. It checks everything it
# copies: the arch, name and version in image.json, the image's sha256 in
# image.json, and that the sources bundle's manifest.json names exactly this
# image, this Debian sources archive and these kernel and Node tarballs.
#
# The second form checks that DEST holds a complete release: every
# architecture's four image files (SHA256SUMS.ARCH checking) and its two
# source files, and one kernel and one Node source tarball. The publish job
# runs it before it creates the release.
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
	die "usage: $0 --arch arm64|amd64 [--version V] [--sources DIR] IMAGE_DIR DEST
       $0 --check [--version V] DEST"
}
arch=""
version=""
sources=""
check=0
args=()
while [ $# -gt 0 ]; do
	case "$1" in
	--arch)
		arch="$2"
		shift
		;;
	--version)
		version="$2"
		shift
		;;
	--sources)
		sources="$2"
		shift
		;;
	--check) check=1 ;;
	-*) usage ;;
	*) args+=("$1") ;;
	esac
	shift
done
command -v jq >/dev/null || die "jq not found"
load_versions
name="$IMAGE_NAME"

# put SRC DEST_FILE: a hard link where it can (root.img is large), else a copy.
put() {
	rm -f "$2"
	ln "$1" "$2" 2>/dev/null || cp "$1" "$2"
}

if [ "$check" -eq 1 ]; then
	if [ "${#args[@]}" -ne 1 ] || [ -n "$arch" ] || [ -n "$sources" ]; then usage; fi
	dest="${args[0]}"
	[ -d "$dest" ] || die "no folder $dest"
	missing=()
	for a in "${PEN_ARCHES[@]}"; do
		for f in "kernel.$a" "root.$a.img" "image.$a.json" "SHA256SUMS.$a"; do
			[ -f "$dest/$f" ] || missing+=("$f")
		done
		v="$version"
		if [ -f "$dest/image.$a.json" ]; then
			[ -n "$v" ] || v="$(jq -r .version "$dest/image.$a.json")"
			[ "$(jq -r .arch "$dest/image.$a.json")" = "$a" ] || die "image.$a.json is not for $a"
			[ "$(jq -r .version "$dest/image.$a.json")" = "$v" ] || die "image.$a.json is not version $v"
		fi
		for f in "$name-$v-$a-sources.tar.gz" "$name-$v-$a-debian-sources.tar"; do
			[ -f "$dest/$f" ] || missing+=("$f")
		done
		if [ -f "$dest/SHA256SUMS.$a" ]; then
			[ "$(wc -l <"$dest/SHA256SUMS.$a")" -eq 3 ] || die "SHA256SUMS.$a does not list exactly three files"
			(cd "$dest" && sha256sum --quiet --strict -c "SHA256SUMS.$a") || die "SHA256SUMS.$a does not check"
		fi
	done
	shopt -s nullglob
	kernels=("$dest"/linux-*.tar.xz)
	nodes=("$dest"/node-v*.tar.xz)
	shopt -u nullglob
	[ "${#kernels[@]}" -eq 1 ] || missing+=("one linux-*.tar.xz (found ${#kernels[@]})")
	[ "${#nodes[@]}" -eq 1 ] || missing+=("one node-v*.tar.xz (found ${#nodes[@]})")
	if [ "${#missing[@]}" -gt 0 ]; then
		die "the release in $dest is incomplete; missing: ${missing[*]}"
	fi
	log "release in $dest is complete: ${PEN_ARCHES[*]}, image files and sources"
	exit 0
fi

[ "${#args[@]}" -eq 2 ] || usage
[ -n "$arch" ] || usage
arch_setup "$arch"
src="${args[0]}"
dest="${args[1]}"
for f in kernel root.img image.json; do
	[ -f "$src/$f" ] || die "missing $src/$f"
done
if [ -z "$sources" ] && [ -d "$src/sources" ]; then sources="$src/sources"; fi

# --- the image -------------------------------------------------------------------
info="$src/image.json"
v="$(jq -r .version "$info")"
[ -n "$version" ] || version="$v"
[ "$v" = "$version" ] || die "$info is version $v, not $version"
[ "$(jq -r .name "$info")" = "$name" ] || die "$info is not $name"
[ "$(jq -r .arch "$info")" = "$PEN_ARCH" ] || die "$info is for $(jq -r .arch "$info"), not $PEN_ARCH"
ksha="$(sha256_of "$src/kernel")"
rsha="$(sha256_of "$src/root.img")"
[ "$(jq -r .sha256.kernel "$info")" = "$ksha" ] || die "$info: the kernel's sha256 is not that of $src/kernel"
[ "$(jq -r '.sha256["root.img"]' "$info")" = "$rsha" ] || die "$info: root.img's sha256 is not that of $src/root.img"

mkdir -p "$dest"
put "$src/kernel" "$dest/kernel.$PEN_ARCH"
put "$src/root.img" "$dest/root.$PEN_ARCH.img"
cp "$info" "$dest/image.$PEN_ARCH.json"
(cd "$dest" && sha256sum "kernel.$PEN_ARCH" "root.$PEN_ARCH.img" "image.$PEN_ARCH.json") >"$dest/SHA256SUMS.$PEN_ARCH"
log "$PEN_ARCH image: kernel.$PEN_ARCH, root.$PEN_ARCH.img, image.$PEN_ARCH.json, SHA256SUMS.$PEN_ARCH"

# --- the sources -------------------------------------------------------------------
if [ -z "$sources" ]; then
	warn "no sources for $PEN_ARCH given; a release needs them (--sources)"
	exit 0
fi
[ -d "$sources" ] || die "no folder $sources"
bundle="$name-$version-$PEN_ARCH-sources.tar.gz"
debtar="$name-$version-$PEN_ARCH-debian-sources.tar"
[ -f "$sources/$bundle" ] || die "missing $sources/$bundle"
[ -f "$sources/$debtar" ] || die "missing $sources/$debtar"
manifest="$(tar -xzOf "$sources/$bundle" "$name-$version-$PEN_ARCH-sources/manifest.json")" ||
	die "$bundle has no $name-$version-$PEN_ARCH-sources/manifest.json"
jq -e --arg arch "$PEN_ARCH" --arg v "$version" --arg k "$ksha" --arg r "$rsha" --arg d "$debtar" \
	'.image.arch == $arch and .image.version == $v and .image.sha256.kernel == $k
	 and .image.sha256["root.img"] == $r and .debian_sources.archive == $d' <<<"$manifest" >/dev/null ||
	die "$bundle's manifest.json does not describe this $PEN_ARCH image ($version, $debtar)"
# The kernel and Node source tarballs the manifest names, with their sha256.
while IFS=$'\t' read -r file sha; do
	[[ "$file" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || die "odd file name in manifest.json: $file"
	[ -f "$sources/$file" ] || die "missing $sources/$file, named in $bundle's manifest.json"
	[ "$(sha256_of "$sources/$file")" = "$sha" ] || die "$sources/$file does not match the sha256 in manifest.json"
done < <(jq -r '[.kernel.tarball_file, .kernel.tarball_sha256], [.node.source.file, .node.source.sha256] | @tsv' <<<"$manifest")

for f in "$sources"/*; do
	[ -f "$f" ] || die "$f is not a file"
	b="$(basename "$f")"
	case "$b" in
	kernel.* | root.*.img | image.*.json | SHA256SUMS*) die "a source file may not be called $b" ;;
	esac
	if [ -e "$dest/$b" ]; then
		cmp -s "$f" "$dest/$b" || die "$b differs between the architectures' sources"
		continue
	fi
	put "$f" "$dest/$b"
done
log "$PEN_ARCH sources: $(find "$sources" -maxdepth 1 -type f -printf '%f ')"
