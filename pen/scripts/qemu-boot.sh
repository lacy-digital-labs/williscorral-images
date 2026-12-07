#!/usr/bin/env bash
# qemu-boot.sh KERNEL ROOT_IMG [EXTRA_CMDLINE]
#
# Boot test for a pen image on any Linux machine with qemu-system-aarch64,
# with the same command line the pen runner uses, but the console on QEMU's
# PL011 serial port (ttyAMA0). The disk is a throwaway copy. Without a real
# pen-hand the kernel stops at "No working init found", which still shows that
# it found its virtio disk and mounted the ext4 root. Quit with Ctrl-A X.
#
# A smoke test only: Apple's Virtualization framework is the real target and
# has to be tested on a Mac (see README.md).
set -euo pipefail
[ $# -ge 2 ] || {
	echo "usage: $0 KERNEL ROOT_IMG [EXTRA_CMDLINE]" >&2
	exit 2
}
kernel="$1"
disk="$(mktemp --suffix=.img)"
trap 'rm -f "$disk"' EXIT
cp --sparse=always "$2" "$disk"
cmdline="console=ttyAMA0 root=/dev/vda rw init=/sbin/pen-hand pen.config=pen-config rootfstype=ext4 ${3:-}"
accel=(-accel tcg)
if [ "$(uname -m)" = aarch64 ] && [ -w /dev/kvm ]; then
	accel=(-accel kvm -cpu host)
else
	accel+=(-cpu max)
fi
exec qemu-system-aarch64 -M virt "${accel[@]}" -smp 2 -m 1024 -nographic -no-reboot \
	-kernel "$kernel" -append "$cmdline" \
	-drive "if=none,id=root,format=raw,file=$disk" -device virtio-blk-pci,drive=root \
	-device virtio-rng-pci -nic none
