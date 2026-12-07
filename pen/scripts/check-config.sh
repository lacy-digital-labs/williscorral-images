#!/usr/bin/env bash
# check-config.sh [--arch ARCH] DOTCONFIG FRAGMENT...
#
# Checks that every option in our kernel config fragments survived
# `make olddefconfig`. Kconfig drops an option without a word when its
# dependencies aren't met or a new kernel renamed it, which leaves a kernel
# that builds fine and then can't find its root disk. This script turns that
# into a build failure.
#
#   CONFIG_X=value         the final .config must have exactly this line
#   # CONFIG_X is not set  the final .config must not turn X on (absent is fine)
#
# The fragments are applied in the order given; an option that two fragments
# set to different values is an error (say it once, in the right file).
#
# With --arch (arm64 or amd64) the final .config must also have what a pen of
# that architecture can't boot or work without (the lists below), whether or
# not a fragment still names it: the runner's devices (virtio-pci block disk,
# console on hvc0, vsock to the host, virtiofs shares, entropy) and what
# pen-hand relies on as init (devtmpfs, tmpfs, overlayfs, no modules, a
# reboot on panic).
#
# Also fails if anything is built as a module (=m): the image has no modules.
set -euo pipefail

usage() {
	echo "usage: $0 [--arch arm64|amd64] DOTCONFIG FRAGMENT..." >&2
	exit 2
}
arch=""
if [ "${1:-}" = --arch ]; then
	[ $# -ge 2 ] || usage
	arch="$2"
	shift 2
fi
[ $# -ge 2 ] || usage
dotconfig="$1"
shift
[ -f "$dotconfig" ] || {
	echo "error: no config $dotconfig" >&2
	exit 2
}

# What every pen kernel needs, and what each architecture adds. Values as in a
# fragment; "n" means it must be off.
required_common=(
	# The runner's devices, all virtio on PCI.
	CONFIG_PCI=y CONFIG_PCI_MSI=y CONFIG_VIRTIO_PCI=y
	CONFIG_BLK_DEV=y CONFIG_VIRTIO_BLK=y CONFIG_EXT4_FS=y
	CONFIG_TTY=y CONFIG_VIRTIO_CONSOLE=y CONFIG_HVC_DRIVER=y
	CONFIG_NET=y CONFIG_UNIX=y CONFIG_VSOCKETS=y CONFIG_VIRTIO_VSOCKETS=y
	CONFIG_FUSE_FS=y CONFIG_VIRTIO_FS=y
	CONFIG_HW_RANDOM=y CONFIG_HW_RANDOM_VIRTIO=y
	# pen-hand as init: /dev, /run and /tmp, the share's scratch layer,
	# programs and scripts, more than one CPU, no initrd or modules to load,
	# and a reboot (which ends the machine) on panic.
	CONFIG_DEVTMPFS=y CONFIG_DEVTMPFS_MOUNT=y CONFIG_TMPFS=y CONFIG_PROC_FS=y
	CONFIG_SYSFS=y CONFIG_OVERLAY_FS=y CONFIG_BINFMT_ELF=y CONFIG_BINFMT_SCRIPT=y
	CONFIG_SMP=y CONFIG_PANIC_TIMEOUT=1
	CONFIG_MODULES=n
	# No network card: the gate on the host is the only way out.
	CONFIG_NETDEVICES=n
)
required_arm64=(CONFIG_64BIT=y CONFIG_PCI_HOST_GENERIC=y)
required_amd64=(CONFIG_64BIT=y CONFIG_ACPI=y CONFIG_PCI_MMCONFIG=y CONFIG_KVM_GUEST=y)

# Prints the value X has in the final .config: its value, or "n" when it is
# "is not set" or missing.
actual() {
	local sym="$1" line
	line="$(grep -E "^${sym}=" "$dotconfig" | tail -n1 || true)"
	if [ -n "$line" ]; then
		printf '%s\n' "${line#*=}"
	else
		printf 'n\n'
	fi
}

checked=0
bad=0
declare -A wanted=() where=()

# check SYM WANT ORIGIN: compares one option with the final .config.
check() {
	local sym="$1" want="$2" origin="$3" got
	checked=$((checked + 1))
	got="$(actual "$sym")"
	if [ "$got" != "$want" ]; then
		echo "MISSING: $sym: $origin wants $want, final .config has $got"
		bad=$((bad + 1))
	fi
}

for fragment in "$@"; do
	[ -f "$fragment" ] || {
		echo "error: no fragment $fragment" >&2
		exit 2
	}
	n=0
	while IFS= read -r line || [ -n "$line" ]; do
		n=$((n + 1))
		case "$line" in
		CONFIG_*=*)
			sym="${line%%=*}"
			want="${line#*=}"
			;;
		'# CONFIG_'*' is not set')
			sym="${line#\# }"
			sym="${sym%% *}"
			want=n
			;;
		'' | '#'*) continue ;;
		*)
			echo "error: $fragment:$n: can't read this line: $line" >&2
			exit 2
			;;
		esac
		[[ "$sym" =~ ^CONFIG_[A-Za-z0-9_]+$ ]] || {
			echo "error: $fragment:$n: bad symbol $sym" >&2
			exit 2
		}
		if [ -n "${wanted[$sym]:-}" ] && [ "${wanted[$sym]}" != "$want" ]; then
			echo "error: $fragment:$n: $sym=$want, but ${where[$sym]} says ${wanted[$sym]}" >&2
			exit 2
		fi
		wanted[$sym]="$want"
		where[$sym]="$fragment:$n"
		check "$sym" "$want" "$fragment:$n"
	done <"$fragment"
done

if [ -n "$arch" ]; then
	case "$arch" in
	arm64) required=("${required_common[@]}" "${required_arm64[@]}") ;;
	amd64) required=("${required_common[@]}" "${required_amd64[@]}") ;;
	*)
		echo "error: unknown architecture $arch (arm64 or amd64)" >&2
		exit 2
		;;
	esac
	for item in "${required[@]}"; do
		check "${item%%=*}" "${item#*=}" "an $arch pen"
	done
fi

modules="$(grep -E '^CONFIG_[A-Za-z0-9_]+=m$' "$dotconfig" || true)"
if [ -n "$modules" ]; then
	echo "MODULE: options built as modules (the image has none):"
	# shellcheck disable=SC2086 # one option per word
	printf '  %s\n' $modules
	bad=$((bad + 1))
fi

names="$(for f in "$@"; do basename "$f"; done | paste -sd+ -)"
if [ "$bad" -ne 0 ]; then
	echo "check-config: $bad problem(s) in $checked checks of $names${arch:+ for $arch}" >&2
	exit 1
fi
echo "check-config: all $checked checks of $names${arch:+ for $arch} are in effect"
