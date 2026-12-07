#!/usr/bin/env bash
# pin.sh [--write] [kernel] [debian] [node]
#
# Looks up new pins for versions.env and prints the lines; with --write it
# updates versions.env in place (review the diff and commit it). Builds never
# call this: they only use what is committed. With no part named, all three
# are looked up:
#
#   kernel  the newest release of KERNEL_SERIES on kernel.org and the
#           tarball's sha256 from sha256sums.asc. If gpg can fetch the
#           kernel.org checksum autosigner's key (WKD), the file's signature
#           is checked too; otherwise the script says it wasn't.
#   debian  the newest snapshot.debian.org timestamp of the Debian archive,
#           after checking that DEBIAN_SUITE is there for arm64 and amd64. The
#           packages
#           themselves are checked at build time against the archive's signed
#           Release files.
#   node    the newest release of the NODE_MAJOR line from nodejs.org that
#           has both Linux tarballs (it must be an LTS release), with the
#           sha256 of its linux-arm64 tarball (NODE_SHA256_ARM64), its
#           linux-x64 tarball (NODE_SHA256_AMD64) and its source tarball
#           (NODE_SRC_SHA256) from SHASUMS256.txt.
#
# The kernel tarball, the Debian snapshot and Node's source tarball are the
# same for both architectures; only Node's binary tarball has a pin per
# architecture.
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

write=0
parts=()
for arg in "$@"; do
	case "$arg" in
	--write) write=1 ;;
	kernel | debian | node) parts+=("$arg") ;;
	*) die "usage: $0 [--write] [kernel] [debian] [node]" ;;
	esac
done
[ "${#parts[@]}" -gt 0 ] || parts=(kernel debian node)
load_versions
command -v jq >/dev/null || die "jq not found"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
get() { curl --fail --location --silent --show-error --retry 3 --proto '=https' --tlsv1.2 -o "$2" "$1"; }
lines=""
add() { lines+="$1=\"$2\""$'\n'; }

pin_kernel() {
	local kv newest_lt major ksha
	get https://www.kernel.org/releases.json "$tmp/releases.json"
	kv="$(jq -r --arg s "$KERNEL_SERIES" \
		'.releases[] | select(.moniker == "longterm" and (.version | startswith($s + "."))) | .version' \
		"$tmp/releases.json" | head -n1)"
	[ -n "$kv" ] || die "no longterm release in series $KERNEL_SERIES on kernel.org; is it still longterm?"
	newest_lt="$(jq -r '[.releases[] | select(.moniker == "longterm") | .version] | first' "$tmp/releases.json")"
	case "$newest_lt" in
	"$KERNEL_SERIES".*) ;;
	*) warn "a newer longterm series exists ($newest_lt); consider moving KERNEL_SERIES" ;;
	esac
	major="${kv%%.*}"
	get "https://cdn.kernel.org/pub/linux/kernel/v${major}.x/sha256sums.asc" "$tmp/sha256sums.asc"
	ksha="$(awk -v f="linux-$kv.tar.xz" '$2 == f { print $1 }' "$tmp/sha256sums.asc")"
	[[ "$ksha" =~ ^[0-9a-f]{64}$ ]] || die "no sha256 for linux-$kv.tar.xz in sha256sums.asc"
	if command -v gpg >/dev/null &&
		GNUPGHOME="$tmp/gpg" gpg --batch --quiet --auto-key-locate clear,wkd --locate-keys autosigner@kernel.org >/dev/null 2>&1 &&
		GNUPGHOME="$tmp/gpg" gpg --batch --quiet --verify "$tmp/sha256sums.asc" >/dev/null 2>&1; then
		log "sha256sums.asc: signature good (kernel.org checksum autosigner)"
	else
		warn "sha256sums.asc signature NOT checked (no gpg or no key); compare the hash by hand if it matters"
	fi
	add KERNEL_VERSION "$kv"
	add KERNEL_SHA256 "$ksha"
}

pin_debian() {
	local now loc ts codename version
	# snapshot.debian.org answers a timestamp between two snapshots with a
	# redirect to the one before it, so asking for "now" finds the newest.
	now="$(date -u +%Y%m%dT%H%M%SZ)"
	loc="$(curl --silent --show-error --proto '=https' --tlsv1.2 -o /dev/null -w '%{redirect_url}' \
		"https://snapshot.debian.org/archive/debian/$now/")" || die "snapshot.debian.org can't be reached"
	ts="$(grep -oE '[0-9]{8}T[0-9]{6}Z' <<<"$loc" | tail -n1 || true)"
	[ -n "$ts" ] || ts="$now"
	DEBIAN_SNAPSHOT="$ts"
	get "$(snapshot_url debian)dists/$DEBIAN_SUITE/Release" "$tmp/Release"
	codename="$(sed -n 's/^Codename: //p' "$tmp/Release")"
	version="$(sed -n 's/^Version: //p' "$tmp/Release")"
	[ "$codename" = "$DEBIAN_SUITE" ] || die "snapshot $ts has no suite $DEBIAN_SUITE (Codename '$codename')"
	for a in "${PEN_ARCHES[@]}"; do
		grep -qE "^Architectures:.* $a( |\$)" "$tmp/Release" || die "snapshot $ts: $DEBIAN_SUITE has no $a"
	done
	log "debian: $DEBIAN_SUITE $version at snapshot $ts"
	add DEBIAN_SNAPSHOT "$ts"
}

pin_node() {
	local nv lts newest sha_arm64 sha_amd64 src_sha
	get https://nodejs.org/dist/index.json "$tmp/node-index.json"
	# index.json lists releases newest first.
	read -r nv lts < <(jq -r --arg p "v$NODE_MAJOR." \
		'[.[] | select((.version | startswith($p)) and (.files | index("linux-arm64")) and (.files | index("linux-x64")))] | first
		 | "\(.version) \(.lts)"' "$tmp/node-index.json")
	[[ "${nv:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "no release of Node $NODE_MAJOR with linux-arm64 and linux-x64 tarballs on nodejs.org"
	[ "$lts" != false ] || die "Node $nv is not an LTS release; NODE_MAJOR must name an LTS line"
	newest="$(jq -r '[.[] | select(.lts != false)] | first | .version' "$tmp/node-index.json")"
	newest="${newest#v}"
	newest="${newest%%.*}"
	if [ "$newest" -gt "$NODE_MAJOR" ]; then
		warn "a newer LTS line exists (Node $newest); consider moving NODE_MAJOR"
	fi
	nv="${nv#v}"
	get "https://nodejs.org/dist/v$nv/SHASUMS256.txt" "$tmp/SHASUMS256.txt"
	sha_arm64="$(awk -v f="node-v$nv-linux-arm64.tar.xz" '$2 == f { print $1 }' "$tmp/SHASUMS256.txt")"
	sha_amd64="$(awk -v f="node-v$nv-linux-x64.tar.xz" '$2 == f { print $1 }' "$tmp/SHASUMS256.txt")"
	src_sha="$(awk -v f="node-v$nv.tar.xz" '$2 == f { print $1 }' "$tmp/SHASUMS256.txt")"
	[[ "$sha_arm64" =~ ^[0-9a-f]{64}$ && "$sha_amd64" =~ ^[0-9a-f]{64}$ && "$src_sha" =~ ^[0-9a-f]{64}$ ]] ||
		die "no sha256 for the Node $nv tarballs (linux-arm64, linux-x64, source) in SHASUMS256.txt"
	warn "SHASUMS256.txt signature NOT checked (Node's release keys are not fetched); compare by hand if it matters"
	log "node: $nv (LTS $lts)"
	add NODE_VERSION "$nv"
	add NODE_SHA256_ARM64 "$sha_arm64"
	add NODE_SHA256_AMD64 "$sha_amd64"
	add NODE_SRC_SHA256 "$src_sha"
}

for part in "${parts[@]}"; do
	"pin_$part"
done
printf '%s' "$lines"

if [ "$write" -eq 1 ]; then
	f="$PEN_DIR/versions.env"
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		key="${line%%=*}"
		grep -q "^${key}=" "$f" || die "$key is not in $f"
		sed -i -E "s|^${key}=.*$|${line}|" "$f"
	done <<<"$lines"
	load_versions "$f"
	log "updated $f; review with git diff and commit"
fi
