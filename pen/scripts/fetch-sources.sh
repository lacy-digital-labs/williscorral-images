#!/usr/bin/env bash
# fetch-sources.sh [--arch ARCH]
#
# Downloads the corresponding sources of the userland for the GPL source
# offer, after build-rootfs.sh for the same ARCH (default: this machine's):
#
#   - every Debian source package in build/ARCH/manifest/sources.tsv (the
#     .dsc and the files it names), at exactly the version the binaries were
#     built from, from snapshot.debian.org's file store, each file checked
#     against the SHA-1 snapshot.debian.org files it under and against the
#     sha256 in its .dsc;
#   - the Node.js source tarball of NODE_VERSION, checked against
#     NODE_SRC_SHA256.
#
# Downloads are kept in downloads/ (debian-src/ for the Debian files), so a
# second build (also of the other architecture, which shares most source
# packages) fetches nothing new. Writes build/ARCH/manifest/source-files.tsv
# (path under downloads/, sha256, what it is), which pack.sh packs.
# The kernel tarball is fetched by build-kernel.sh.
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

arch="${PEN_ARCH:-}"
case "$#:${1:-}" in
0:) ;;
2:--arch) arch="$2" ;;
*) die "usage: $0 [--arch arm64|amd64]" ;;
esac
arch_setup "$arch"
load_versions
need_pin NODE_VERSION NODE_SRC_SHA256
manifest="$PEN_BUILD_DIR/manifest"
[ -f "$manifest/sources.tsv" ] || die "missing $manifest/sources.tsv (run build-rootfs.sh first)"
command -v jq >/dev/null || die "jq not found"
dl="$PEN_DOWNLOADS"
srcdir="$dl/debian-src"
mkdir -p "$srcdir"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

get() {
	curl --fail --location --silent --show-error --retry 5 --retry-delay 5 \
		--proto '=https' --tlsv1.2 -o "$2" "$1"
}
sha1_of() { sha1sum "$1" | cut -d' ' -f1; }

list="$tmp/source-files.tsv"
: >"$list"
n=0
while IFS=$'\t' read -r src ver; do
	[ "$src" = source ] && continue
	[[ "$src" =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || die "odd source package name '$src'"
	[[ "$ver" =~ ^[A-Za-z0-9.+~:-]+$ ]] || die "odd version '$ver' of $src"
	n=$((n + 1))
	# The epoch's colon is the only character in a Debian version that needs
	# escaping in the URL path.
	get "https://snapshot.debian.org/mr/package/$src/${ver//:/%3A}/srcfiles?fileinfo=1" "$tmp/files.json" ||
		die "snapshot.debian.org does not know source package $src $ver"
	dsc=""
	while IFS=$'\t' read -r sha1 name; do
		dest="$srcdir/$name"
		if ! [ -f "$dest" ] || [ "$(sha1_of "$dest")" != "$sha1" ]; then
			get "https://snapshot.debian.org/file/$sha1" "$dest.part" || die "download failed: $name ($src $ver)"
			[ "$(sha1_of "$dest.part")" = "$sha1" ] || {
				rm -f "$dest.part"
				die "SHA-1 mismatch for $name ($src $ver)"
			}
			mv "$dest.part" "$dest"
		fi
		case "$name" in *.dsc) dsc="$dest" ;; esac
		printf 'debian-src/%s\t%s\tdebian source %s %s\n' "$name" "$(sha256_of "$dest")" "$src" "$ver" >>"$list"
	done < <(srcfiles_from_json "$src" "$tmp/files.json")
	[ -n "$dsc" ] || die "no .dsc for $src $ver on snapshot.debian.org"
	# The .dsc names every other file of the source package with its sha256.
	while read -r sha size name; do
		: "$size"
		[ -f "$srcdir/$name" ] || die "$src $ver: $name, named in its .dsc, was not fetched"
		[ "$(sha256_of "$srcdir/$name")" = "$sha" ] || die "$src $ver: $name does not match its .dsc"
	done < <(awk '/^Checksums-Sha256:/ { on = 1; next } /^[^ ]/ { on = 0 } on && NF == 3 { print }' "$dsc")
done <"$manifest/sources.tsv"
log "debian: $n source packages in $srcdir"

node_src="node-v$NODE_VERSION.tar.xz"
fetch_verified "https://nodejs.org/dist/v$NODE_VERSION/$node_src" "$NODE_SRC_SHA256" "$dl/$node_src"
printf '%s\t%s\tnode source %s\n' "$node_src" "$NODE_SRC_SHA256" "$NODE_VERSION" >>"$list"

LC_ALL=C sort -u "$list" >"$manifest/source-files.tsv"
log "sources: $(wc -l <"$manifest/source-files.tsv") files, $(cut -f1 "$manifest/source-files.tsv" | (cd "$dl" && xargs du -cm | tail -n1 | cut -f1)) MB"
