#!/bin/bash
# Boot dist/si-booter.iso from the CD-ROM.
#   ./run-qemu.sh                  Intel igb (QEMU's 82576; same driver as an I211)
#   ./run-qemu.sh e1000
#   ./run-qemu.sh e1000e
#   ./run-qemu.sh virtio-net-pci
# Serial is the console. Ctrl-C goes to the guest. Quit QEMU with Ctrl-A then x.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ISO="$ROOT/dist/si-booter.iso"
NIC=${1:-igb}

case "$NIC" in
igb|e1000|e1000e|virtio-net-pci) ;;
*)
	echo "usage: $0 [igb|e1000|e1000e|virtio-net-pci]" >&2
	exit 2
	;;
esac

if ! command -v qemu-system-x86_64 >/dev/null 2>&1; then
	echo "run-qemu.sh: qemu-system-x86_64 is not installed." >&2
	echo "On Pop!_OS: sudo apt install qemu-system-x86" >&2
	exit 1
fi
if [ ! -f "$ISO" ]; then
	echo "run-qemu.sh: $ISO does not exist. Run ./build-iso.sh first." >&2
	exit 1
fi

ACCEL=tcg
if [ -w /dev/kvm ]; then
	ACCEL=kvm
fi

echo "run-qemu.sh: CD-ROM boot, NIC=${NIC}, accel=${ACCEL}"
echo "run-qemu.sh: serial console. Ctrl-C goes to the guest. Quit QEMU with Ctrl-A then x."
exec qemu-system-x86_64 \
	-machine "q35,accel=${ACCEL}" \
	-m 512 \
	-cdrom "$ISO" \
	-boot order=d \
	-nic none \
	-netdev user,id=net0 \
	-device "${NIC},netdev=net0" \
	-display none \
	-serial mon:stdio \
	-no-reboot
