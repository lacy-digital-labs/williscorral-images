#!/usr/bin/env bash
# rootfs/node.sh ROOT MANIFEST_DIR
#
# Node.js for ldl-pen-base: the pinned release from nodejs.org (NODE_VERSION,
# an LTS release of NODE_MAJOR) for $PEN_ARCH, nodejs.org's linux-arm64 or
# linux-x64 tarball (checked against NODE_SHA256_ARM64 or NODE_SHA256_AMD64),
# unpacked into ROOT/usr/local with the npm it ships. Debian's own nodejs is
# too old for the agent kits (Claude Code needs Node >= 22) and pulls in
# hundreds of node-* packages.
# Called by scripts/build-rootfs.sh as root, after rootfs/debian.sh.
#
# npm's global prefix is /usr/local (npm's default for a Node in
# /usr/local/bin), so `npm install -g` run as root, as kit setup is, puts
# agents in /usr/local/bin, which is on every pen command's PATH.
#
# Appends Node to MANIFEST_DIR/packages.tsv and writes:
#   node.json             version, tarball URLs and sha256, licence
#   licenses/node/LICENSE Node's licence file (it lists the licences of
#                         everything bundled in Node and npm)
set -euo pipefail
# shellcheck source=SCRIPTDIR/../scripts/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"

[ $# -eq 2 ] || die "usage: $0 ROOT MANIFEST_DIR"
root="$1"
manifest="$2"
arch_setup "${PEN_ARCH:-}"
load_versions
need_pin NODE_VERSION "$NODE_SHA256_VAR" NODE_SRC_SHA256
node_sha="${!NODE_SHA256_VAR}"
[ -f "$manifest/packages.tsv" ] || die "run rootfs/debian.sh first (no $manifest/packages.tsv)"
[ -d "$root/usr/local" ] || die "no $root/usr/local"

top="node-v$NODE_VERSION-$NODE_PLATFORM"
file="$top.tar.xz"
url="https://nodejs.org/dist/v$NODE_VERSION/$file"
src_file="node-v$NODE_VERSION.tar.xz"
src_url="https://nodejs.org/dist/v$NODE_VERSION/$src_file"
fetch_verified "$url" "$node_sha" "$PEN_DOWNLOADS/$file"

log "unpacking $file into /usr/local"
# Left out: C headers (for building native addons; a pen has no compiler),
# manual pages, documentation and the changelog. Files are owned by root.
tar -xJf "$PEN_DOWNLOADS/$file" -C "$root/usr/local" --strip-components=1 \
	--no-same-owner --anchored \
	--exclude="$top/include" --exclude="$top/share" \
	--exclude="$top/CHANGELOG.md" --exclude="$top/README.md" --exclude="$top/LICENSE"
rm -rf "$root/usr/local/lib/node_modules/npm/docs" "$root/usr/local/lib/node_modules/npm/man"
if ! [ -x "$root/usr/local/bin/node" ] || ! [ -e "$root/usr/local/bin/npm" ]; then
	die "$file did not give /usr/local/bin/node and npm"
fi

mkdir -p "$manifest/licenses/node"
tar -xJf "$PEN_DOWNLOADS/$file" -O "$top/LICENSE" >"$manifest/licenses/node/LICENSE"

# npm settings for every user (npm's global config, $prefix/etc/npmrc): no
# update or funding notices and no audit requests, which only add traffic
# through the gate.
install -D -m 0644 /dev/stdin "$root/usr/local/etc/npmrc" <<'EOF'
# ldl-pen-base: npm settings for every user in a pen.
update-notifier=false
fund=false
audit=false
EOF
# Root's npm cache (kit setup runs `npm install -g` as root) goes to /run, a
# tmpfs that only root can write: the downloaded tarballs then never take room
# on the root disk, and the pen user can't plant anything in it. The pen user
# keeps npm's default cache, ~/.npm.
install -D -m 0644 /dev/stdin "$root/root/.npmrc" <<'EOF'
# ldl-pen-base: root's npm cache lives in memory (/run is a root-only tmpfs).
cache=/run/npm-cache
EOF

printf '%s\t%s\t%s\t%s\t%s\n' node "$NODE_VERSION" \
	"MIT; bundled parts under their own licences (see node/LICENSE)" \
	"node (nodejs.org $src_file)" "$NODE_VERSION" >>"$manifest/packages.tsv"
jq -n --arg v "$NODE_VERSION" --arg major "$NODE_MAJOR" --arg url "$url" --arg sha "$node_sha" \
	--arg src_url "$src_url" --arg src_sha "$NODE_SRC_SHA256" --arg src_file "$src_file" \
	'{version: $v, lts_major: $major, installed_in: "/usr/local",
	  binary: {url: $url, sha256: $sha},
	  source: {url: $src_url, sha256: $src_sha, file: $src_file},
	  license: "MIT; bundled dependencies under their own licences, listed in LICENSE"}' \
	>"$manifest/node.json"
log "node $NODE_VERSION in /usr/local"
