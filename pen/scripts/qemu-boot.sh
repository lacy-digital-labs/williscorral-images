#!/usr/bin/env bash
# qemu-boot.sh [--arch ARCH] KERNEL ROOT_IMG [EXTRA_CMDLINE]
#
# Boot test for a pen image on any Linux machine with QEMU, with the runner's
# command line and devices: a virtio-pci disk as /dev/vda, virtio entropy and
# no network card. The disk is a throwaway copy. Without a real pen-hand the
# kernel stops at "No working init found", which still shows that it found
# its virtio disk and mounted the ext4 root. Quit with Ctrl-A X.
#
# ARCH is arm64 or amd64; by default it is read from the kernel file (file(1)
# tells an arm64 Image from an x86 bzImage), else this machine's.
#
#   arm64  qemu-system-aarch64 -machine virt (apt install qemu-system-arm),
#          console on QEMU's PL011 serial port (ttyAMA0), so that a panic
#          before the virtio console starts is visible too.
#   amd64  qemu-system-x86_64 -machine q35 (apt install qemu-system-x86),
#          console on hvc0 (virtio-serial virtconsole) as in the runner; the
#          kernel's early boot messages go to the legacy serial port (no
#          driver needed: earlyprintk), on the same terminal.
#
# KVM is used when /dev/kvm is usable and the machine is the image's
# architecture; otherwise QEMU emulates the CPU (TCG), slowly but enough for
# this small kernel. A smoke test only: Apple's Virtualization framework
# (arm64) and the WillisCorral runner itself have to be tested with the app.
set -euo pipefail
usage() {
	echo "usage: $0 [--arch arm64|amd64] KERNEL ROOT_IMG [EXTRA_CMDLINE]" >&2
	exit 2
}
arch="${PEN_ARCH:-}"
if [ "${1:-}" = --arch ]; then
	[ $# -ge 2 ] || usage
	arch="$2"
	shift 2
fi
[ $# -ge 2 ] || usage
kernel="$1"
[ -f "$kernel" ] || {
	echo "error: no kernel $kernel" >&2
	exit 2
}
if [ -z "$arch" ] && command -v file >/dev/null; then
	case "$(file -b "$kernel")" in
	*ARM64*) arch=arm64 ;;
	*x86\ boot*) arch=amd64 ;;
	esac
fi
if [ -z "$arch" ]; then
	case "$(uname -m)" in
	aarch64 | arm64) arch=arm64 ;;
	x86_64 | amd64) arch=amd64 ;;
	esac
fi
case "$(uname -m):$arch" in
aarch64:arm64 | arm64:arm64 | x86_64:amd64 | amd64:amd64) native=1 ;;
*) native=0 ;;
esac

disk="$(mktemp --suffix=.img)"
trap 'rm -f "$disk"' EXIT
cp --sparse=always "$2" "$disk"
cmdline="root=/dev/vda rw init=/sbin/pen-hand pen.config=pen-config rootfstype=ext4 ${3:-}"
if [ "$native" -eq 1 ] && [ -w /dev/kvm ]; then
	accel=(-accel kvm -cpu host)
else
	accel=(-accel tcg -cpu max)
fi
# shellcheck disable=SC2054 # QEMU's commas, not array separators
devices=(-drive "if=none,id=root,format=raw,file=$disk" -device virtio-blk-pci,drive=root
	-device virtio-rng-pci -nic none)

case "$arch" in
arm64)
	qemu-system-aarch64 -M virt "${accel[@]}" -smp 2 -m 1024 -nographic -no-reboot \
		-kernel "$kernel" -append "console=ttyAMA0 $cmdline" "${devices[@]}"
	;;
amd64)
	qemu-system-x86_64 -M q35 "${accel[@]}" -smp 2 -m 1024 -nodefaults -display none -no-reboot \
		-chardev stdio,id=con,mux=on -serial chardev:con \
		-device virtio-serial-pci -device virtconsole,chardev=con \
		-kernel "$kernel" -append "console=hvc0 earlyprintk=serial,ttyS0,115200 $cmdline" "${devices[@]}"
	;;
*)
	echo "error: can't tell the kernel's architecture; pass --arch arm64 or --arch amd64" >&2
	exit 2
	;;
esac
