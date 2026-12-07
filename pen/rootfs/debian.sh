#!/usr/bin/env bash
# rootfs/debian.sh ROOT MANIFEST_DIR
#
# The Debian userland of ldl-pen-base: Debian $DEBIAN_SUITE for $PEN_ARCH
# (arm64 or amd64; this machine's) from `debootstrap --variant=minbase`, read from snapshot.debian.org at the pinned
# DEBIAN_SNAPSHOT (main, -updates and -security), the packages in
# rootfs/packages.txt without their Recommends, and the `pen` user. Node.js is
# added afterwards by rootfs/node.sh. Called by scripts/build-rootfs.sh as
# root; ROOT is an empty directory.
#
# What the image does NOT get: an init system (pen-hand is PID 1), a getty, an
# ssh server, network configuration or a DNS resolver, a compiler toolchain,
# documentation, manual pages, translations, apt's package lists or caches.
#
# Writes into MANIFEST_DIR:
#   userland.json   distribution, suite, snapshot and archive URLs
#   packages.tsv    name, version, licence, source package, source version
#   sources.tsv     every source package (and version) the binaries came from,
#                   for scripts/fetch-sources.sh
#   installed.txt   name=version of every installed package
#   copyright/      each package's /usr/share/doc/<pkg>/copyright (for the
#                   sources bundle; the image keeps them in place)
set -euo pipefail
# shellcheck source=SCRIPTDIR/../scripts/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"

[ $# -eq 2 ] || die "usage: $0 ROOT MANIFEST_DIR"
root="$1"
manifest="$2"
arch_setup "${PEN_ARCH:-}"
load_versions
need_pin DEBIAN_SUITE DEBIAN_SNAPSHOT
[[ "$DEBIAN_SNAPSHOT" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || die "DEBIAN_SNAPSHOT must look like 20261201T000000Z, not '$DEBIAN_SNAPSHOT'"
chroot_check "$root"
command -v debootstrap >/dev/null || die "debootstrap not found (apt install debootstrap)"
# debootstrap checks the archive's Release signature against this keyring and
# stops if it doesn't match. Without a keyring it would carry on unchecked, so
# insist on one.
keyring=/usr/share/keyrings/debian-archive-keyring.gpg
[ -f "$keyring" ] || die "missing $keyring (apt install debian-archive-keyring)"
mkdir -p "$manifest"

main_url="$(snapshot_url debian)"
security_url="$(snapshot_url debian-security)"
mapfile -t packages < <(read_packages)

# --- 1. The base system -------------------------------------------------------
# ca-certificates comes in this early so apt in the chroot can use https.
log "debootstrap $DEBIAN_SUITE $PEN_ARCH minbase from snapshot $DEBIAN_SNAPSHOT"
debootstrap --arch="$PEN_ARCH" --variant=minbase --keyring="$keyring" \
	--include=ca-certificates "$DEBIAN_SUITE" "$root" "$main_url"

# --- 2. Keep it small from here on ----------------------------------------------
install -D -m 0644 "$PEN_DIR/rootfs/dpkg-minimal.cfg" "$root/etc/dpkg/dpkg.cfg.d/ldl-pen-minimal"
cat >"$root/etc/apt/apt.conf.d/90ldl-pen" <<'EOF'
// ldl-pen-base: no Recommends or Suggests, no translated package descriptions.
APT::Install-Recommends "false";
APT::Install-Suggests "false";
Acquire::Languages "none";
EOF

# While building, apt reads the snapshot (Release files there are past their
# Valid-Until date, hence Check-Valid-Until: no; signatures are still checked
# against the keyring debootstrap installed).
rm -f "$root/etc/apt/sources.list"
mkdir -p "$root/etc/apt/sources.list.d"
cat >"$root/etc/apt/sources.list.d/ldl-pen-build.sources" <<EOF
Types: deb
URIs: $main_url
Suites: $DEBIAN_SUITE $DEBIAN_SUITE-updates
Components: main
Check-Valid-Until: no

Types: deb
URIs: $security_url
Suites: $DEBIAN_SUITE-security
Components: main
Check-Valid-Until: no
EOF
# snapshot.debian.org is sometimes slow to answer; retry rather than fail.
printf 'Acquire::Retries "5";\n' >"$root/etc/apt/apt.conf.d/89ldl-pen-build"
# No service may start during the build (there are none, but be sure).
printf '#!/bin/sh\nexit 101\n' >"$root/usr/sbin/policy-rc.d"
chmod 0755 "$root/usr/sbin/policy-rc.d"

trap chroot_cleanup EXIT
chroot_prepare "$root"
# Commands in the chroot are found through PATH, which chroot passes on from
# here; make it Debian's, whatever the build host uses.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
# SOURCE_DATE_EPOCH also makes Python's byte-compiled files hash-based, so
# they stay valid after build-rootfs.sh sets every file time to it.
SOURCE_DATE_EPOCH="$(default_source_date_epoch)"
export SOURCE_DATE_EPOCH

# --- 3. Updates and our packages -------------------------------------------------
log "apt: updates from -security and -updates, then ${packages[*]}"
chroot "$root" apt-get -q update
chroot "$root" apt-get -q -y dist-upgrade
chroot "$root" apt-get -q -y install "${packages[@]}"

# No init system and no login or remote shell service may slip in as a
# dependency: pen-hand is init and the only way in.
for p in systemd systemd-sysv sysvinit-core init runit openrc openssh-server dropbear; do
	# shellcheck disable=SC2016 # a dpkg-query format, not a shell expansion
	if chroot "$root" dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null | grep -q '^ii'; then
		die "package $p was installed; the image must not have it"
	fi
done

# --- 4. Users ----------------------------------------------------------------------
# The pen user: uid and gid 1000, home /home/pen, bash, no usable password
# (pen-hand starts commands as this user directly; nothing asks for one).
chroot "$root" groupadd -g 1000 pen
chroot "$root" useradd -m -u 1000 -g pen -d /home/pen -s /bin/bash -c pen pen
# Root's password is locked too.
chroot "$root" passwd -q -l root

# --- 5. The manifest -------------------------------------------------------------
# shellcheck disable=SC2016 # dpkg-query formats, not shell expansions
chroot "$root" dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\t${Version}\t${source:Package}\t${source:Version}\n' |
	awk -F'\t' -v OFS='\t' '$1 ~ /^ii/ { print $2, $3, $4, $5 }' | LC_ALL=C sort >"$manifest/dpkg.tsv"

chroot_cleanup
trap - EXIT

write_package_lists "$root" "$manifest/dpkg.tsv" "$manifest"
rm -f "$manifest/dpkg.tsv"

# --- 6. Clean up ---------------------------------------------------------------------
# The image's apt points at the ordinary Debian mirrors, for a user who opens
# the gate to them; the package lists themselves are not shipped.
rm -f "$root/etc/apt/sources.list.d/ldl-pen-build.sources" "$root/etc/apt/apt.conf.d/89ldl-pen-build" \
	"$root/usr/sbin/policy-rc.d"
cat >"$root/etc/apt/sources.list.d/debian.sources" <<EOF
Types: deb
URIs: https://deb.debian.org/debian
Suites: $DEBIAN_SUITE $DEBIAN_SUITE-updates
Components: main

Types: deb
URIs: https://security.debian.org/debian-security
Suites: $DEBIAN_SUITE-security
Components: main
EOF
apply_dpkg_excludes "$root" "$PEN_DIR/rootfs/dpkg-minimal.cfg"
rm -rf "$root"/var/lib/apt/lists/* "$root"/var/cache/apt/* \
	"$root"/var/cache/debconf/*-old "$root"/var/lib/dpkg/*-old \
	"$root"/var/cache/ldconfig/aux-cache "$root"/var/log/* \
	"$root"/var/lib/dbus/machine-id "$root"/root/.bash_history
mkdir -p "$root/var/lib/apt/lists/partial" "$root/var/cache/apt/archives/partial"
# No machine identity in a shared image (nothing in a pen reads one).
if [ -f "$root/etc/machine-id" ]; then : >"$root/etc/machine-id"; fi

jq -n --arg suite "$DEBIAN_SUITE" --arg snap "$DEBIAN_SNAPSHOT" --arg arch "$PEN_ARCH" \
	--arg main "$main_url" --arg security "$security_url" \
	'{distro: "debian", suite: $suite, arch: $arch, variant: "minbase", snapshot: $snap,
	  archives: [$main, $security],
	  package_sources: "Every source package in sources.tsv, at the version given there, is in the Debian sources archive published next to this bundle (fetched from snapshot.debian.org)"}' \
	>"$manifest/userland.json"
log "debian $DEBIAN_SUITE ($DEBIAN_SNAPSHOT): $(($(wc -l <"$manifest/packages.tsv") - 1)) packages from $(($(wc -l <"$manifest/sources.tsv") - 1)) source packages"
