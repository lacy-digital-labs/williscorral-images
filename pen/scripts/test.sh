#!/usr/bin/env bash
# test.sh: checks of the build scripts that need no network and no arm64
# machine. Run before committing changes under pen/. As root it also
# packs a dummy root tree twice and checks that root.img and image.json come
# out the same (reproducibility of the pack step).
set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

tmp="$(mktemp -d)"
trap '[ -n "${KEEP_TMP:-}" ] || rm -rf "$tmp"' EXIT
fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() {
	printf 'FAIL %s\n' "$1"
	fails=$((fails + 1))
}

# --- check-config.sh ------------------------------------------------------------
cat >"$tmp/frag" <<'X'
# comment
CONFIG_A=y
CONFIG_S="pen"
# CONFIG_OFF is not set
# CONFIG_GONE is not set
X
cat >"$tmp/good" <<'X'
CONFIG_A=y
CONFIG_S="pen"
# CONFIG_OFF is not set
CONFIG_OTHER=y
X
if "$PEN_DIR/scripts/check-config.sh" "$tmp/frag" "$tmp/good" >/dev/null; then
	ok "check-config passes a config that has every option"
else bad "check-config rejected a good config"; fi

sed 's/^CONFIG_A=y$/# CONFIG_A is not set/' "$tmp/good" >"$tmp/dropped"
if out="$("$PEN_DIR/scripts/check-config.sh" "$tmp/frag" "$tmp/dropped" 2>&1)"; then
	bad "check-config missed a dropped option"
elif grep -q 'MISSING: CONFIG_A' <<<"$out"; then
	ok "check-config names an option Kconfig dropped"
else bad "check-config failed without naming CONFIG_A: $out"; fi

grep -v '^CONFIG_A=' "$tmp/good" >"$tmp/absent"
if "$PEN_DIR/scripts/check-config.sh" "$tmp/frag" "$tmp/absent" >/dev/null 2>&1; then
	bad "check-config missed an option missing from .config"
else ok "check-config fails on an option absent from .config"; fi

printf 'CONFIG_OFF=y\n' >>"$tmp/good"
if "$PEN_DIR/scripts/check-config.sh" "$tmp/frag" "$tmp/good" >/dev/null 2>&1; then
	bad "check-config missed an option that should be off"
else ok "check-config fails when an off option is on"; fi

printf 'CONFIG_A=y\nCONFIG_S="pen"\nCONFIG_MOD=m\n' >"$tmp/mod"
if "$PEN_DIR/scripts/check-config.sh" "$tmp/frag" "$tmp/mod" >/dev/null 2>&1; then
	bad "check-config allowed a module"
else ok "check-config fails on =m"; fi

printf 'CONFIG_A=y\nCONFIG_S="other"\n' >"$tmp/str"
if "$PEN_DIR/scripts/check-config.sh" "$tmp/frag" "$tmp/str" >/dev/null 2>&1; then
	bad "check-config missed a changed string"
else ok "check-config compares string values"; fi

# The real fragment parses (every line is an option, an "is not set" or a comment).
printf '' >"$tmp/empty"
rc=0
"$PEN_DIR/scripts/check-config.sh" "$PEN_DIR/kernel/pen.config" "$tmp/empty" >/dev/null 2>&1 || rc=$?
# Exit 1 is "options missing" (expected against an empty .config); 2 is a parse error.
if [ "$rc" -eq 1 ]; then
	ok "kernel/pen.config parses"
else bad "kernel/pen.config did not parse"; fi

# --- versions.env reader ------------------------------------------------------------
if (load_versions "$PEN_DIR/versions.env") 2>/dev/null; then
	ok "versions.env is plain KEY=\"value\" lines"
else bad "versions.env has a line load_versions refuses"; fi
# shellcheck disable=SC2016 # the $(...) must stay literal
printf 'A="ok"\nB="$(touch %s/ran)"\n' "$tmp" >"$tmp/evil.env"
if (load_versions "$tmp/evil.env") 2>/dev/null || [ -e "$tmp/ran" ]; then
	bad "load_versions ran a command substitution"
else ok "load_versions refuses expansions"; fi

# --- uuid_from ------------------------------------------------------------------------
u1="$(uuid_from x)"
u2="$(uuid_from x)"
if [ "$u1" = "$u2" ] && [[ "$u1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$ ]] &&
	[ "$(uuid_from y)" != "$u1" ]; then
	ok "uuid_from is stable and well formed ($u1)"
else bad "uuid_from: $u1 / $u2"; fi

# --- scripts are executable -------------------------------------------------------------
for f in "$PEN_DIR"/scripts/*.sh "$PEN_DIR"/rootfs/*.sh; do
	case "$f" in */lib.sh) continue ;; esac
	[ -x "$f" ] || bad "$(basename "$f") is not executable"
done
ok "build scripts are executable"

# --- the Debian userland's inputs -----------------------------------------------------------
if grep -qE '^(ALPINE_|PEN_DISTRO=)' "$PEN_DIR/versions.env"; then
	bad "versions.env still has Alpine pins"
elif (load_versions "$PEN_DIR/versions.env" && [ "$DEBIAN_SUITE" = trixie ] && [ -n "$NODE_MAJOR" ]); then
	ok "versions.env pins Debian $(load_versions "$PEN_DIR/versions.env" && echo "$DEBIAN_SUITE") and a Node LTS line"
else bad "versions.env lacks DEBIAN_SUITE or NODE_MAJOR"; fi
if (load_versions "$PEN_DIR/versions.env" && [[ "$WILLISCORRAL_REF" =~ ^[0-9a-f]{40}$ ]]); then
	ok "versions.env pins pen-hand's williscorral commit (WILLISCORRAL_REF)"
else bad "WILLISCORRAL_REF in versions.env is not a full commit hash"; fi
pkgs="$(read_packages | tr '\n' ' ')"
missing=""
for p in bash coreutils git curl ca-certificates openssh-client python3 ripgrep; do
	read_packages | grep -qx "$p" || missing+=" $p"
done
if read_packages | grep -qxE 'nodejs|npm|libgcc|libstdc\+\+|busybox|systemd|openssh-server'; then
	bad "packages.txt has a package the image must not get: $pkgs"
elif [ -n "$missing" ]; then
	bad "packages.txt misses$missing"
else ok "packages.txt: $pkgs"; fi
if grep -qx 'path-include=/usr/share/doc/\*/copyright' "$PEN_DIR/rootfs/dpkg-minimal.cfg"; then
	ok "dpkg-minimal.cfg keeps the copyright files"
else bad "dpkg-minimal.cfg would drop the copyright files"; fi

# --- apply_dpkg_excludes ----------------------------------------------------------------------
r="$tmp/exroot"
mkdir -p "$r/usr/share/doc/a/examples" "$r/usr/share/doc/b" "$r/usr/share/man/man1" \
	"$r/usr/share/locale/de/LC_MESSAGES" "$r/usr/bin" "$r/usr/lib/locale/C.utf8"
for f in usr/share/doc/a/copyright usr/share/doc/a/changelog.gz usr/share/doc/a/examples/x \
	usr/share/doc/b/README usr/share/man/man1/ls.1.gz usr/share/locale/locale.alias \
	usr/share/locale/de/LC_MESSAGES/ls.mo usr/bin/ls usr/lib/locale/C.utf8/LC_CTYPE; do
	printf 'x\n' >"$r/$f"
done
ln -s a "$r/usr/share/doc/c"
apply_dpkg_excludes "$r" "$PEN_DIR/rootfs/dpkg-minimal.cfg"
left="$(cd "$r" && find . \( -type f -o -type l \) | LC_ALL=C sort | tr '\n' ' ')"
want="./usr/bin/ls ./usr/lib/locale/C.utf8/LC_CTYPE ./usr/share/doc/a/copyright ./usr/share/locale/locale.alias "
if [ "$left" = "$want" ] && [ -d "$r/usr/share/man" ] && ! [ -e "$r/usr/share/doc/b" ]; then
	ok "apply_dpkg_excludes keeps copyright, locale.alias and programs only"
else bad "apply_dpkg_excludes left: $left"; fi

# --- copyright_licenses ---------------------------------------------------------------------
cat >"$tmp/dep5" <<'X'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: demo

Files: *
Copyright: 2020 Someone
License: GPL-2+

Files: lib/*
Copyright: 2021 Other
License: LGPL-2.1+ or  MIT

License: GPL-2+
 This program is free software...

license: Zlib
X
printf 'This is demo, written by Someone.\nIt is under the GPL.\n' >"$tmp/plain"
if [ "$(copyright_licenses "$tmp/dep5")" = "GPL-2+, LGPL-2.1+ or MIT, Zlib" ] &&
	[ "$(copyright_licenses "$tmp/plain")" = "see copyright" ] &&
	[ "$(copyright_licenses "$tmp/nothing")" = "unknown (no copyright file)" ]; then
	ok "copyright_licenses reads DEP-5 License: fields"
else bad "copyright_licenses: '$(copyright_licenses "$tmp/dep5")'"; fi

# --- write_package_lists ---------------------------------------------------------------------
r="$tmp/plroot"
mkdir -p "$r/usr/share/doc/libdemo1" "$r/usr/share/doc/demo" "$tmp/plman"
cp "$tmp/dep5" "$r/usr/share/doc/libdemo1/copyright"
# libdemo-bin's doc folder was a link to libdemo1's, which the dpkg excludes
# removed: its licence comes through its source package.
printf 'free-form\n' >"$r/usr/share/doc/demo/copyright"
printf 'demo\t1.0-1\tdemo\t1.0-1\nlibdemo-bin\t2.0-1+b1\tlibdemo\t2.0-1\nlibdemo1\t2.0-1+b1\tlibdemo\t2.0-1\nnodoc\t3\tnodoc\t3\n' >"$tmp/pl.tsv"
write_package_lists "$r" "$tmp/pl.tsv" "$tmp/plman"
want="name	version	license	source	source_version
demo	1.0-1	see copyright	demo	1.0-1
libdemo-bin	2.0-1+b1	GPL-2+, LGPL-2.1+ or MIT, Zlib	libdemo	2.0-1
libdemo1	2.0-1+b1	GPL-2+, LGPL-2.1+ or MIT, Zlib	libdemo	2.0-1
nodoc	3	unknown (no copyright file)	nodoc	3"
if [ "$(cat "$tmp/plman/packages.tsv")" = "$want" ] &&
	[ "$(cat "$tmp/plman/sources.tsv")" = "$(printf 'source\tversion\ndemo\t1.0-1\nlibdemo\t2.0-1\nnodoc\t3')" ] &&
	[ -f "$tmp/plman/copyright/libdemo-bin" ] && ! [ -e "$tmp/plman/copyright/nodoc" ] &&
	grep -qx 'libdemo1=2.0-1+b1' "$tmp/plman/installed.txt"; then
	ok "write_package_lists: licences (also through the source), sources and copyright files"
else bad "write_package_lists: $(cat "$tmp/plman/packages.tsv" "$tmp/plman/sources.tsv")"; fi

# --- srcfiles_from_json (snapshot.debian.org's answer) ----------------------------------------
cat >"$tmp/srcfiles.json" <<'X'
{"_comment": "test", "package": "demo", "version": "1:1.0-1",
 "result": [{"hash": "1111111111111111111111111111111111111111"}, {"hash": "2222222222222222222222222222222222222222"}, {"hash": "3333333333333333333333333333333333333333"}],
 "fileinfo": {
  "1111111111111111111111111111111111111111": [{"name": "demo_1.0-1.dsc", "archive_name": "debian", "path": "/pool/main/d/demo"}],
  "2222222222222222222222222222222222222222": [{"name": "other_1.0.orig.tar.gz", "archive_name": "debian", "path": "/pool/main/o/other"}, {"name": "demo_1.0.orig.tar.gz", "archive_name": "debian", "path": "/pool/main/d/demo"}],
  "3333333333333333333333333333333333333333": [{"name": "../evil", "archive_name": "debian", "path": "/"}]}}
X
got="$(srcfiles_from_json demo "$tmp/srcfiles.json" | tr '\t\n' ' |')"
if [ "$got" = "1111111111111111111111111111111111111111 demo_1.0-1.dsc|2222222222222222222222222222222222222222 demo_1.0.orig.tar.gz|" ]; then
	ok "srcfiles_from_json picks the package's own file names and drops unsafe ones"
else bad "srcfiles_from_json: $got"; fi

# --- pack.sh reproducibility (root only) --------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
	printf 'skip pack.sh reproducibility (needs root)\n'
else
	fake_build() {
		local b="$1"
		mkdir -p "$b/kernel-out" "$b/rootfs/sbin" "$b/rootfs/etc" "$b/rootfs/home/pen" "$b/manifest"
		head -c 65536 /dev/zero >"$b/kernel-out/Image"
		printf 'CONFIG_A=y\n' >"$b/kernel-out/config"
		printf '6.0.0\n' >"$b/kernel-out/version"
		printf '#!/bin/sh\n' >"$b/rootfs/sbin/pen-hand"
		chmod 755 "$b/rootfs/sbin/pen-hand"
		# Create files in a different order each time: the image must not care.
		local i
		for i in $(seq 1 200 | if [ "$2" = rev ]; then sort -rn; else cat; fi); do
			printf '%s\n' "$i" >"$b/rootfs/etc/f$i"
		done
		printf 'root:*:0:\n' >"$b/rootfs/etc/shadow"
		chmod 600 "$b/rootfs/etc/shadow"
		chown -R 1000:1000 "$b/rootfs/home/pen"
		find "$b/rootfs" -exec touch -h -d @1700000000 {} +
		printf 'name\tversion\tlicense\tsource\tsource_version\n' >"$b/manifest/packages.tsv"
		printf '{"distro":"test"}\n' >"$b/manifest/userland.json"
		printf '{"version":"1.0.0"}\n' >"$b/manifest/node.json"
		printf 'source\tversion\ndemo\t1.0-1\n' >"$b/manifest/sources.tsv"
		printf 'debian-src/demo_1.0-1.dsc\t%s\tdebian source demo 1.0-1\nnode-v1.0.0.tar.xz\t%s\tnode source 1.0.0\n' \
			"$(sha256_of "$tmp/dl/debian-src/demo_1.0-1.dsc")" "$(sha256_of "$tmp/dl/node-v1.0.0.tar.xz")" \
			>"$b/manifest/source-files.tsv"
	}
	mkdir -p "$tmp/dl/debian-src"
	printf 'Format: 3.0 (quilt)\nSource: demo\n' >"$tmp/dl/debian-src/demo_1.0-1.dsc"
	printf 'node source\n' >"$tmp/dl/node-v1.0.0.tar.xz"
	export PEN_DOWNLOADS="$tmp/dl"
	fake_build "$tmp/b1" fwd
	fake_build "$tmp/b2" rev
	export SOURCE_DATE_EPOCH=1700000000 KERNEL_SHA256=0
	PEN_HAND_COMMIT=0123456789abcdef0123456789abcdef01234567 \
		PEN_BUILD_DIR="$tmp/b1" "$PEN_DIR/scripts/pack.sh" --out "$tmp/o1" 2>/dev/null
	sleep 1
	PEN_BUILD_DIR="$tmp/b2" "$PEN_DIR/scripts/pack.sh" --out "$tmp/o2" 2>/dev/null
	if cmp "$tmp/o1/root.img" "$tmp/o2/root.img" && cmp "$tmp/o1/image.json" "$tmp/o2/image.json"; then
		ok "pack.sh: same root.img and image.json from two builds"
	else bad "pack.sh output differs between two builds"; fi
	if jq -e '.name == "ldl-pen-base" and .arch == "arm64" and (.sha256 | has("kernel") and has("root.img")) and (.sources | type == "string")' \
		"$tmp/o1/image.json" >/dev/null; then
		ok "image.json has the ImageInfo shape"
	else bad "image.json: $(cat "$tmp/o1/image.json")"; fi
	if [ "$(jq -r '.sha256["root.img"]' "$tmp/o1/image.json")" = "$(sha256_of "$tmp/o1/root.img")" ]; then
		ok "image.json carries root.img's sha256"
	else bad "image.json sha256 of root.img is wrong"; fi
	debtar="sources/ldl-pen-base-$(load_versions && echo "$IMAGE_VERSION")-debian-sources.tar"
	if [ -f "$tmp/o1/$debtar" ] && cmp -s "$tmp/o1/$debtar" "$tmp/o2/$debtar" &&
		tar -tf "$tmp/o1/$debtar" | grep -qx 'debian-sources/demo_1.0-1.dsc' &&
		[ -f "$tmp/o1/sources/node-v1.0.0.tar.xz" ]; then
		ok "pack.sh: Debian sources tar (same twice) and Node source tarball in sources/"
	else bad "pack.sh: userland sources missing or not reproducible"; fi
	bundle="$(find "$tmp/o1/sources" -name '*-sources.tar.gz')"
	if tar -xzOf "$bundle" --wildcards '*/manifest.json' | jq -e '.node.version == "1.0.0" and (.debian_sources.archive | endswith("-debian-sources.tar"))' >/dev/null; then
		ok "the sources bundle's manifest.json names Node and the Debian sources"
	else bad "manifest.json: $(tar -xzOf "$bundle" --wildcards '*/manifest.json')"; fi
	if tar -xzOf "$bundle" --wildcards '*/manifest.json' |
		jq -e '.pen_hand.built_from | endswith("crates/pen-hand at commit 0123456789abcdef0123456789abcdef01234567")' >/dev/null; then
		ok "manifest.json names the williscorral commit pen-hand was built from"
	else bad "manifest.json: pen_hand.built_from is missing or wrong"; fi
	rm "$tmp/b1/manifest/source-files.tsv"
	if PEN_BUILD_DIR="$tmp/b1" "$PEN_DIR/scripts/pack.sh" --out "$tmp/o3" >/dev/null 2>&1; then
		bad "pack.sh packed without the userland's sources"
	else ok "pack.sh refuses to pack without the userland's sources"; fi
	if (cd "$tmp/o1" && sha256sum -c --quiet SHA256SUMS); then
		ok "SHA256SUMS checks"
	else bad "SHA256SUMS does not check"; fi
	if debugfs -R 'stat /etc/shadow' "$tmp/o1/root.img" 2>/dev/null | grep -q 'Mode:  0600' &&
		debugfs -R 'stat /home/pen' "$tmp/o1/root.img" 2>/dev/null | grep -q 'User:  1000'; then
		ok "root.img keeps owners and modes"
	else bad "root.img lost owners or modes"; fi
fi

if [ "$fails" -ne 0 ]; then
	echo "test.sh: $fails failure(s)"
	exit 1
fi
echo "test.sh: all passed"
