#!/bin/bash
# Build si-booter (if needed) and boot it under qemu-system-x86_64.
#
#   ./scripts/run-qemu.sh        interactive serial shell
#   ./scripts/run-qemu.sh test   boot, DHCP, exit; non-zero if no address
#
# NIC_MODEL selects the QEMU device (default igb). Other models are detected
# on PCI and are not driven:
#   NIC_MODEL=e1000e ./scripts/run-qemu.sh
#   NIC_MODEL=e1000 ./scripts/run-qemu.sh
#   NIC_MODEL=virtio-net-pci ./scripts/run-qemu.sh
set -euo pipefail
cd "$(dirname "$0")/.."

make

ACCEL=tcg
if [[ -w /dev/kvm ]]; then
    ACCEL=kvm
fi

MODE="${1:-shell}"
APPEND=""
if [[ "$MODE" == "test" ]]; then
    APPEND="autotest"
elif [[ "$MODE" != "shell" ]]; then
    echo "usage: $0 [shell|test]" >&2
    exit 2
fi

NIC="${NIC_MODEL:-igb}"

python3 - <<'PY'
import pathlib
blob = pathlib.Path("build/si-booter.elf").read_bytes()[:8192]
if b"\x02\xb0\xad\x1b" not in blob:
    raise SystemExit("multiboot header is not in the first 8 KiB of the ELF")
PY

QEMU=(
    qemu-system-x86_64
    -machine "q35,accel=${ACCEL}"
    -cpu qemu64
    -m 256M
    -nic none
    -netdev user,id=net0
    -device "${NIC},netdev=net0,mac=52:54:00:12:34:56"
    -device isa-debug-exit,iobase=0xf4,iosize=0x04
    -kernel build/si-booter.elf
    -append "$APPEND"
    -serial stdio
    -display none
    -monitor none
    -no-reboot
)

if [[ "$MODE" == "test" ]]; then
    set +e
    timeout --foreground 45 "${QEMU[@]}" > build/qemu-test.log 2>&1
    rc=$?
    set -e
    cat build/qemu-test.log
    if grep -q "SI-BOOTER-RESULT dhcp=ok" build/qemu-test.log; then
        echo "si-booter test: DHCP succeeded (accel=${ACCEL}, nic=${NIC})"
        exit 0
    fi
    echo "si-booter test: DHCP did not succeed (qemu status ${rc}, accel=${ACCEL}, nic=${NIC})"
    exit 1
fi

echo "boot accel=${ACCEL} nic=${NIC} (Ctrl-C stops QEMU; serial is the shell)"
exec "${QEMU[@]}"
