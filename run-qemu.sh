#!/bin/bash
# Boot dist/si-booter.iso.
#   ./run-qemu.sh                     BIOS, CD-ROM, Intel igb
#   ./run-qemu.sh e1000
#   ./run-qemu.sh --uefi              OVMF UEFI, CD-ROM
#   ./run-qemu.sh --uefi --usb        OVMF, ISO attached as a USB disk
#   ./run-qemu.sh --disk              BIOS, ISO attached as a hard disk
# Serial is the console. Ctrl-C goes to the guest. Quit QEMU with Ctrl-A then x.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ISO="$ROOT/dist/si-booter.iso"
NIC=igb
UEFI=0
USB=0
DISK=0

usage() {
	cat <<EOF
usage: ./run-qemu.sh [--uefi] [--usb|--disk] [igb|e1000|e1000e|virtio-net-pci]

  --uefi   boot with OVMF instead of legacy BIOS
  --usb    attach the ISO as a USB disk (hybrid image)
  --disk   attach the ISO as a hard disk (-hda)
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--uefi) UEFI=1; shift ;;
	--usb) USB=1; shift ;;
	--disk) DISK=1; shift ;;
	-h|--help) usage; exit 0 ;;
	igb|e1000|e1000e|virtio-net-pci) NIC=$1; shift ;;
	*)
		echo "run-qemu.sh: unknown argument: $1" >&2
		usage >&2
		exit 2
		;;
	esac
done

if [ "$USB" = 1 ] && [ "$DISK" = 1 ]; then
	echo "run-qemu.sh: use only one of --usb and --disk" >&2
	exit 2
fi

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

how="BIOS CD-ROM"
args=(
	-machine "q35,accel=${ACCEL}"
	-m 768
	-nic none
	-netdev user,id=net0
	-device "${NIC},netdev=net0"
	-display none
	-serial mon:stdio
	-no-reboot
)

if [ "$UEFI" = 1 ]; then
	CODE=""
	for cand in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd /usr/share/ovmf/OVMF_CODE.fd; do
		if [ -f "$cand" ]; then
			CODE=$cand
			break
		fi
	done
	if [ -z "$CODE" ]; then
		echo "run-qemu.sh: OVMF firmware is missing." >&2
		echo "On Pop!_OS: sudo apt install ovmf" >&2
		exit 1
	fi
	VARS_SRC=${CODE/OVMF_CODE/OVMF_VARS}
	if [ ! -f "$VARS_SRC" ]; then
		echo "run-qemu.sh: OVMF variable store not found next to $CODE" >&2
		echo "  looked for $VARS_SRC" >&2
		exit 1
	fi
	mkdir -p "$ROOT/build"
	VARS="$ROOT/build/OVMF_VARS.fd"
	cp -f "$VARS_SRC" "$VARS"
	args+=(
		-drive "if=pflash,format=raw,readonly=on,file=${CODE}"
		-drive "if=pflash,format=raw,file=${VARS}"
	)
	how="UEFI CD-ROM"
fi

if [ "$USB" = 1 ]; then
	args+=(
		-drive "if=none,id=stick,format=raw,readonly=on,file=${ISO}"
		-device qemu-xhci,id=xhci
		-device usb-storage,drive=stick,bootindex=1
	)
	if [ "$UEFI" = 1 ]; then
		how="UEFI USB disk"
	else
		how="BIOS USB disk"
	fi
elif [ "$DISK" = 1 ]; then
	args+=(-hda "$ISO" -boot order=c)
	if [ "$UEFI" = 1 ]; then
		how="UEFI hard disk"
	else
		how="BIOS hard disk"
	fi
else
	args+=(-cdrom "$ISO" -boot order=d)
fi

echo "run-qemu.sh: ${how}, NIC=${NIC}, accel=${ACCEL}"
echo "run-qemu.sh: the shell is on the VGA console. Serial still shows kernel messages. Ctrl-C goes to the guest. Quit QEMU with Ctrl-A then x."
exec qemu-system-x86_64 "${args[@]}"
