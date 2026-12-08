#!/usr/bin/env bash
# test.sh: checks of the build scripts that need no network and run on any
# Linux machine, for both architectures (arm64 and amd64). Run before
# committing changes under pen/. As root it also packs dummy root trees (an
# arm64 one twice, to check that root.img and image.json come out the same,
# and an amd64 one) and turns them into release files with
# release-files.sh.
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
cc() { "$PEN_DIR/scripts/check-config.sh" "$@"; }
if cc "$tmp/good" "$tmp/frag" >/dev/null; then
	ok "check-config passes a config that has every option"
else bad "check-config rejected a good config"; fi

sed 's/^CONFIG_A=y$/# CONFIG_A is not set/' "$tmp/good" >"$tmp/dropped"
if out="$(cc "$tmp/dropped" "$tmp/frag" 2>&1)"; then
	bad "check-config missed a dropped option"
elif grep -q 'MISSING: CONFIG_A' <<<"$out"; then
	ok "check-config names an option Kconfig dropped"
else bad "check-config failed without naming CONFIG_A: $out"; fi

grep -v '^CONFIG_A=' "$tmp/good" >"$tmp/absent"
if cc "$tmp/absent" "$tmp/frag" >/dev/null 2>&1; then
	bad "check-config missed an option missing from .config"
else ok "check-config fails on an option absent from .config"; fi

printf 'CONFIG_OFF=y\n' >>"$tmp/good"
if cc "$tmp/good" "$tmp/frag" >/dev/null 2>&1; then
	bad "check-config missed an option that should be off"
else ok "check-config fails when an off option is on"; fi

printf 'CONFIG_A=y\nCONFIG_S="pen"\nCONFIG_MOD=m\n' >"$tmp/mod"
if cc "$tmp/mod" "$tmp/frag" >/dev/null 2>&1; then
	bad "check-config allowed a module"
else ok "check-config fails on =m"; fi

printf 'CONFIG_A=y\nCONFIG_S="other"\n' >"$tmp/str"
if cc "$tmp/str" "$tmp/frag" >/dev/null 2>&1; then
	bad "check-config missed a changed string"
else ok "check-config compares string values"; fi

printf 'CONFIG_B=y\n' >"$tmp/frag2"
if cc "$tmp/good" "$tmp/frag" "$tmp/frag2" >/dev/null 2>&1; then
	bad "check-config missed an option of the second fragment"
else ok "check-config checks every fragment"; fi
printf 'CONFIG_A=n\n' >"$tmp/frag3"
rc=0
cc "$tmp/good" "$tmp/frag" "$tmp/frag3" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then
	ok "check-config refuses an option two fragments disagree on"
else bad "check-config let two fragments disagree (exit $rc)"; fi

# The real fragments: each architecture's set parses (every line is an
# option, an "is not set" or a comment), names everything check-config.sh
# requires of a pen of that architecture (a .config with exactly the
# fragments' lines passes), and the requirement holds without the fragments.
printf '' >"$tmp/empty"
for arch in "${PEN_ARCHES[@]}"; do
	mapfile -t frags < <(PEN_ARCH="$arch" && kernel_fragments)
	names="kernel/common.config + kernel/$arch.config"
	rc=0
	cc --arch "$arch" "$tmp/empty" "${frags[@]}" >/dev/null 2>&1 || rc=$?
	# Exit 1 is "options missing" (expected against an empty .config); 2 is a parse error.
	if [ "$rc" -eq 1 ]; then
		ok "$names parse"
	else bad "$names did not parse (exit $rc)"; fi
	cat "${frags[@]}" >"$tmp/$arch.config"
	if out="$(cc --arch "$arch" "$tmp/$arch.config" "${frags[@]}" 2>&1)"; then
		ok "$names name everything an $arch pen needs"
	else bad "$names miss what an $arch pen needs: $out"; fi
	grep -v '^CONFIG_VIRTIO_VSOCKETS=' "$tmp/$arch.config" >"$tmp/$arch-novsock.config"
	if out="$(cc --arch "$arch" "$tmp/$arch-novsock.config" "$tmp/frag" 2>&1)"; then
		bad "check-config --arch $arch missed CONFIG_VIRTIO_VSOCKETS without a fragment naming it"
	elif grep -q "MISSING: CONFIG_VIRTIO_VSOCKETS: an $arch pen wants y" <<<"$out"; then
		ok "check-config --arch $arch requires vsock even when no fragment names it"
	else bad "check-config --arch $arch: $out"; fi
done
if grep -qxF 'CONFIG_ACPI=y' "$PEN_DIR/kernel/amd64.config" && grep -qxF '# CONFIG_ACPI is not set' "$PEN_DIR/kernel/arm64.config" &&
	! grep -q 'CONFIG_ACPI' "$PEN_DIR/kernel/common.config"; then
	ok "ACPI is on for amd64 (q35) and off for arm64 (device tree)"
else bad "ACPI should be on for amd64 only"; fi

# --- architectures -------------------------------------------------------------------
if (arch_setup arm64 && [ "$KERNEL_ARCH/$KERNEL_TARGET/$NODE_PLATFORM/$RUST_TARGET/$NODE_SHA256_VAR" = \
	arm64/Image/linux-arm64/aarch64-unknown-linux-musl/NODE_SHA256_ARM64 ]) &&
	(arch_setup amd64 && [ "$KERNEL_ARCH/$KERNEL_TARGET/$KERNEL_BOOT_FILE/$NODE_PLATFORM/$RUST_TARGET/$NODE_SHA256_VAR" = \
		x86_64/bzImage/arch/x86/boot/bzImage/linux-x64/x86_64-unknown-linux-musl/NODE_SHA256_AMD64 ]); then
	ok "arch_setup: kernel, Node and Rust names for arm64 and amd64"
else bad "arch_setup gives the wrong names"; fi
if (arch_setup x86_64) 2>/dev/null || (arch_setup aarch64) 2>/dev/null; then
	bad "arch_setup took a name that isn't Debian's"
else ok "arch_setup takes only arm64 and amd64"; fi
if (
	unset PEN_BUILD_DIR
	arch_setup amd64 && [ "$PEN_BUILD_DIR" = "$PEN_DIR/build/amd64" ]
); then
	ok "each architecture builds in its own build/ARCH"
else bad "PEN_BUILD_DIR is not per architecture"; fi
other=arm64
[ "$(host_arch)" != arm64 ] || other=amd64
if (arch_setup "$other" && need_native_arch) 2>/dev/null; then
	bad "need_native_arch let a $(uname -m) machine build $other"
elif (arch_setup "$(host_arch)" && need_native_arch) 2>/dev/null || ! [[ "$(host_arch)" =~ ^(arm64|amd64)$ ]]; then
	ok "need_native_arch refuses $other on $(uname -m)"
else bad "need_native_arch refused this machine's own architecture"; fi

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
if grep -qE '^NODE_SHA256=' "$PEN_DIR/versions.env"; then
	bad "versions.env still has the single NODE_SHA256 (it is per architecture now)"
elif (load_versions "$PEN_DIR/versions.env" &&
	for v in NODE_SHA256_ARM64 NODE_SHA256_AMD64 NODE_SRC_SHA256; do
		[[ "${!v}" =~ ^([0-9a-f]{64})?$ ]] || exit 1
	done); then
	ok "versions.env pins Node's tarball per architecture (NODE_SHA256_ARM64, NODE_SHA256_AMD64)"
else bad "versions.env: NODE_SHA256_ARM64, NODE_SHA256_AMD64 or NODE_SRC_SHA256 is not a sha256"; fi
if (load_versions "$PEN_DIR/versions.env" && [[ "$WILLISCORRAL_REF" =~ ^[0-9a-f]{40}$ ]]); then
	ok "versions.env pins pen-hand's williscorral commit (WILLISCORRAL_REF)"
else bad "WILLISCORRAL_REF in versions.env is not a full commit hash"; fi
pkgs="$(read_packages | tr '\n' ' ')"
missing=""
for p in bash coreutils git curl ca-certificates openssh-client python3 ripgrep libatomic1; do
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

# --- pack.sh and release-files.sh (root only) -----------------------------------------
if [ "$(id -u)" -ne 0 ]; then
	printf 'skip pack.sh and release-files.sh (need root)\n'
else
	version="$(load_versions && echo "$IMAGE_VERSION")"
	# fake_build DIR ARCH fwd|rev: a tiny kernel, root tree and manifest, as
	# build-kernel.sh, build-rootfs.sh and fetch-sources.sh leave them.
	fake_build() {
		local b="$1" arch="$2"
		mkdir -p "$b/kernel-out" "$b/rootfs/sbin" "$b/rootfs/etc" "$b/rootfs/home/pen" "$b/manifest"
		{
			printf '%s kernel\n' "$arch"
			head -c 65536 /dev/zero
		} >"$b/kernel-out/kernel"
		printf 'CONFIG_A=y\n' >"$b/kernel-out/config"
		cat "$PEN_DIR/kernel/common.config" "$PEN_DIR/kernel/$arch.config" >"$b/kernel-out/fragment.config"
		printf '6.0.0\n' >"$b/kernel-out/version"
		printf '#!/bin/sh\n' >"$b/rootfs/sbin/pen-hand"
		chmod 755 "$b/rootfs/sbin/pen-hand"
		# Create files in a different order each time: the image must not care.
		local i
		for i in $(seq 1 200 | if [ "$3" = rev ]; then sort -rn; else cat; fi); do
			printf '%s\n' "$i" >"$b/rootfs/etc/f$i"
		done
		printf 'root:*:0:\n' >"$b/rootfs/etc/shadow"
		chmod 600 "$b/rootfs/etc/shadow"
		chown -R 1000:1000 "$b/rootfs/home/pen"
		find "$b/rootfs" -exec touch -h -d @1700000000 {} +
		printf 'name\tversion\tlicense\tsource\tsource_version\n' >"$b/manifest/packages.tsv"
		printf '{"distro":"test","arch":"%s"}\n' "$arch" >"$b/manifest/userland.json"
		printf '{"version":"1.0.0","source":{"file":"node-v1.0.0.tar.xz","sha256":"%s"}}\n' \
			"$(sha256_of "$tmp/dl/node-v1.0.0.tar.xz")" >"$b/manifest/node.json"
		printf 'source\tversion\ndemo\t1.0-1\n' >"$b/manifest/sources.tsv"
		printf 'debian-src/demo_1.0-1.dsc\t%s\tdebian source demo 1.0-1\nnode-v1.0.0.tar.xz\t%s\tnode source 1.0.0\n' \
			"$(sha256_of "$tmp/dl/debian-src/demo_1.0-1.dsc")" "$(sha256_of "$tmp/dl/node-v1.0.0.tar.xz")" \
			>"$b/manifest/source-files.tsv"
	}
	mkdir -p "$tmp/dl/debian-src"
	printf 'Format: 3.0 (quilt)\nSource: demo\n' >"$tmp/dl/debian-src/demo_1.0-1.dsc"
	printf 'node source\n' >"$tmp/dl/node-v1.0.0.tar.xz"
	printf 'kernel source\n' >"$tmp/dl/linux-6.0.0.tar.xz"
	export PEN_DOWNLOADS="$tmp/dl"
	# pack.sh checks the fake downloads against the pins, so give it pins of
	# its own that match them: the real versions.env may be pinned already.
	sed -e "s/^KERNEL_VERSION=.*/KERNEL_VERSION=\"6.0.0\"/" \
		-e "s/^KERNEL_SHA256=.*/KERNEL_SHA256=\"$(sha256_of "$tmp/dl/linux-6.0.0.tar.xz")\"/" \
		-e "s/^NODE_VERSION=.*/NODE_VERSION=\"1.0.0\"/" \
		-e "s/^NODE_SRC_SHA256=.*/NODE_SRC_SHA256=\"$(sha256_of "$tmp/dl/node-v1.0.0.tar.xz")\"/" \
		"$PEN_DIR/versions.env" >"$tmp/versions.env"
	export PEN_VERSIONS="$tmp/versions.env"
	fake_build "$tmp/b1" arm64 fwd
	fake_build "$tmp/b2" arm64 rev
	fake_build "$tmp/b3" amd64 fwd
	export SOURCE_DATE_EPOCH=1700000000
	PEN_HAND_COMMIT=0123456789abcdef0123456789abcdef01234567 \
		PEN_BUILD_DIR="$tmp/b1" "$PEN_DIR/scripts/pack.sh" --arch arm64 --out "$tmp/o1" 2>/dev/null
	sleep 1
	PEN_BUILD_DIR="$tmp/b2" "$PEN_DIR/scripts/pack.sh" --arch arm64 --out "$tmp/o2" 2>/dev/null
	PEN_BUILD_DIR="$tmp/b3" "$PEN_DIR/scripts/pack.sh" --arch amd64 --out "$tmp/o3" 2>/dev/null
	if cmp "$tmp/o1/root.img" "$tmp/o2/root.img" && cmp "$tmp/o1/image.json" "$tmp/o2/image.json"; then
		ok "pack.sh: same root.img and image.json from two builds"
	else bad "pack.sh output differs between two builds"; fi
	for o in o1:arm64 o3:amd64; do
		d="$tmp/${o%%:*}"
		a="${o#*:}"
		if jq -e --arg a "$a" '.name == "ldl-pen-base" and .arch == $a and .cmdline == "rootfstype=ext4"
			and (.sha256 | keys == ["kernel", "root.img"]) and (.sources | type == "string")' \
			"$d/image.json" >/dev/null; then
			ok "$a image.json has the ImageInfo shape, arch $a, sha256 keys kernel and root.img"
		else bad "$a image.json: $(cat "$d/image.json")"; fi
		if [ "$(jq -r '.sha256["root.img"]' "$d/image.json")" = "$(sha256_of "$d/root.img")" ] &&
			[ "$(jq -r .sha256.kernel "$d/image.json")" = "$(sha256_of "$d/kernel")" ]; then
			ok "$a image.json carries the sha256 of kernel and root.img"
		else bad "$a image.json sha256 is wrong"; fi
		debtar="sources/ldl-pen-base-$version-$a-debian-sources.tar"
		bundle="$d/sources/ldl-pen-base-$version-$a-sources.tar.gz"
		if [ -f "$d/$debtar" ] && tar -tf "$d/$debtar" | grep -qx 'debian-sources/demo_1.0-1.dsc' &&
			[ -f "$bundle" ] && [ -f "$d/sources/node-v1.0.0.tar.xz" ] && [ -f "$d/sources/linux-6.0.0.tar.xz" ]; then
			ok "pack.sh: $a sources named with the architecture, kernel and Node source tarballs"
		else bad "pack.sh: $a sources missing or misnamed: $(ls "$d/sources")"; fi
		if tar -xzOf "$bundle" "ldl-pen-base-$version-$a-sources/manifest.json" |
			jq -e --arg a "$a" '.image.arch == $a and .node.version == "1.0.0"
				and (.debian_sources.archive | endswith("-" + $a + "-debian-sources.tar"))
				and (.kernel.built_from | startswith("make ARCH=" + (if $a == "amd64" then "x86_64" else "arm64" end) + " "))' >/dev/null &&
			tar -xzOf "$bundle" "ldl-pen-base-$version-$a-sources/kernel-fragment.config" | grep -qxF '# CONFIG_MODULES is not set'; then
			ok "the $a sources bundle's manifest.json names its arch, Node and Debian sources, and the fragments"
		else bad "$a manifest.json: $(tar -xzOf "$bundle" --wildcards '*/manifest.json')"; fi
	done
	if [ "$(sha256_of "$tmp/o1/root.img")" != "$(sha256_of "$tmp/o3/root.img")" ]; then
		ok "the two architectures' root.img differ"
	else bad "arm64 and amd64 root.img are the same file"; fi
	bundle="$(find "$tmp/o1/sources" -name '*-sources.tar.gz')"
	if tar -xzOf "$bundle" --wildcards '*/manifest.json' |
		jq -e '.pen_hand.built_from | endswith("pen-hand source at commit 0123456789abcdef0123456789abcdef01234567")' >/dev/null; then
		ok "manifest.json names the williscorral commit pen-hand was built from"
	else bad "manifest.json: pen_hand.built_from is missing or wrong"; fi
	cp -a "$tmp/b1" "$tmp/b4"
	rm "$tmp/b4/manifest/source-files.tsv"
	if PEN_BUILD_DIR="$tmp/b4" "$PEN_DIR/scripts/pack.sh" --arch arm64 --out "$tmp/o4" >/dev/null 2>&1; then
		bad "pack.sh packed without the userland's sources"
	else ok "pack.sh refuses to pack without the userland's sources"; fi
	if (cd "$tmp/o1" && sha256sum -c --quiet SHA256SUMS); then
		ok "SHA256SUMS checks"
	else bad "SHA256SUMS does not check"; fi
	if debugfs -R 'stat /etc/shadow' "$tmp/o1/root.img" 2>/dev/null | grep -q 'Mode:  0600' &&
		debugfs -R 'stat /home/pen' "$tmp/o1/root.img" 2>/dev/null | grep -q 'User:  1000'; then
		ok "root.img keeps owners and modes"
	else bad "root.img lost owners or modes"; fi

	# --- release-files.sh: the release's file names (the contract with the app)
	rel="$tmp/release"
	rf() { "$PEN_DIR/scripts/release-files.sh" "$@"; }
	if rf --arch arm64 --version "$version" "$tmp/o1" "$rel" 2>/dev/null &&
		rf --arch amd64 --version "$version" "$tmp/o3" "$rel" 2>/dev/null; then
		ok "release-files.sh takes both architectures"
	else bad "release-files.sh failed: $(rf --arch arm64 "$tmp/o1" "$rel" 2>&1 | tail -n1)"; fi
	want="SHA256SUMS.amd64 SHA256SUMS.arm64 image.amd64.json image.arm64.json kernel.amd64 kernel.arm64 \
ldl-pen-base-$version-amd64-debian-sources.tar ldl-pen-base-$version-amd64-sources.tar.gz \
ldl-pen-base-$version-arm64-debian-sources.tar ldl-pen-base-$version-arm64-sources.tar.gz \
linux-6.0.0.tar.xz node-v1.0.0.tar.xz root.amd64.img root.arm64.img"
	got="$(cd "$rel" && find . -type f -printf '%f\n' | LC_ALL=C sort | xargs)"
	if [ "$got" = "$want" ]; then
		ok "release file names: $got"
	else bad "release file names: $got"; fi
	sums_ok=1
	for a in arm64 amd64; do
		exp="$(printf '%s  kernel.%s\n%s  root.%s.img\n%s  image.%s.json' \
			"$(sha256_of "$rel/kernel.$a")" "$a" "$(sha256_of "$rel/root.$a.img")" "$a" "$(sha256_of "$rel/image.$a.json")" "$a")"
		[ "$(cat "$rel/SHA256SUMS.$a")" = "$exp" ] || sums_ok=0
		[ "$(jq -r .arch "$rel/image.$a.json")" = "$a" ] || sums_ok=0
		[ "$(jq -r .sha256.kernel "$rel/image.$a.json")" = "$(sha256_of "$rel/kernel.$a")" ] || sums_ok=0
	done
	if [ "$sums_ok" -eq 1 ]; then
		ok "SHA256SUMS.ARCH lists kernel.ARCH, root.ARCH.img and image.ARCH.json; image.ARCH.json matches"
	else bad "SHA256SUMS.ARCH or image.ARCH.json is wrong: $(cat "$rel"/SHA256SUMS.*)"; fi
	if rf --check --version "$version" "$rel" 2>/dev/null; then
		ok "release-files.sh --check passes a complete release"
	else bad "release-files.sh --check refused a complete release"; fi
	cp -a "$rel" "$tmp/rel-partial"
	rm "$tmp/rel-partial/ldl-pen-base-$version-amd64-debian-sources.tar"
	if rf --check "$tmp/rel-partial" >/dev/null 2>&1; then
		bad "release-files.sh --check passed a release without the amd64 Debian sources"
	else ok "release-files.sh --check refuses a release missing a source file"; fi
	rm -rf "$tmp/rel-partial"
	cp -a "$rel" "$tmp/rel-partial"
	rm "$tmp/rel-partial/kernel.amd64"
	if rf --check "$tmp/rel-partial" >/dev/null 2>&1; then
		bad "release-files.sh --check passed a release without kernel.amd64"
	else ok "release-files.sh --check refuses a release missing an image file"; fi
	if rf --arch amd64 "$tmp/o1" "$tmp/rel-wrong" >/dev/null 2>&1; then
		bad "release-files.sh took an arm64 image as amd64"
	else ok "release-files.sh refuses an image of the other architecture"; fi
	if rf --arch arm64 --version 9.9.9 "$tmp/o1" "$tmp/rel-wrong" >/dev/null 2>&1; then
		bad "release-files.sh took an image of another version"
	else ok "release-files.sh refuses an image of another version"; fi
	cp -a "$tmp/o3" "$tmp/o5"
	printf 'other kernel source\n' >"$tmp/o5/sources/linux-6.0.0.tar.xz"
	if rf --arch amd64 "$tmp/o5" "$tmp/release" >/dev/null 2>&1; then
		bad "release-files.sh accepted a kernel tarball that differs from the manifest and the other arch"
	else ok "release-files.sh refuses a shared source file that differs"; fi
fi

if [ "$fails" -ne 0 ]; then
	echo "test.sh: $fails failure(s)"
	exit 1
fi
echo "test.sh: all passed"
