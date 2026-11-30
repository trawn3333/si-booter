# si-booter

si-booter is a tiny, special-purpose kernel. It is not a general-purpose
Linux and it does not try to become one.

This milestone only:

1. Boots on x86_64.
2. Enumerates PCI and reports network controllers.
3. If the NIC is one this tree knows how to drive, brings up IPv4 with DHCP. There is no IPv6.
4. Drops to a shell either way, and says whether DHCP got an address (address, mask, router, interface, MAC, PCI id) or why it did not.

Later milestones can register extra commands (serve a site, an appliance action). The hook is the command table in `src/shell.c`, marked `APPLIANCE HOOK`. The boot path does not load a model and does not grow a userspace.

## What works, and what does not

Observed on QEMU 8.2.2 with `-device igb` (both TCG and KVM), user-mode networking, MAC `52:54:00:12:34:56`:

- The kernel boots and prints PCI devices.
- The NIC is `00:02.0 8086:10c9` subsystem `1af4:1100`. That device id is the 82576EB. QEMU's `igb` device emulates that chip. It is not an I211.
- Link comes up. DHCP gets `10.0.2.15/24` via `10.0.2.2`.
- The serial console reaches `si-booter>`. `ip` reprints the lease. `help` lists commands.
- With an unsupported NIC (`-device e1000`, `8086:100e`) the scan still lists it, DHCP is not attempted, the reason is printed, and the shell prompt still appears.

Not done:

- **I211 `[8086:1539]`** (the owner's desktop NIC, subsystem Gigabyte `[1458:e000]`) is recognized by name only. Linux drives it with `igb`, but the flashless iNVM MAC read and the i210 PHY/reset path in `e1000_i210.c` are not ported. If the receive-address registers already contain a MAC, the 82576 queue programming is attempted and the boot log says that this is unvalidated. A passing QEMU `igb` test is not evidence the I211 works.
- No interrupts, no multi-queue, no checksum offload, no jumbo frames. One queue, polled, 1500-byte MTU.
- No disk image, no USB stick, no installer. The bootable file is a multiboot ELF for `qemu-system-x86_64 -kernel`.
- `e1000`, `e1000e`, and virtio-net are different register sets. They show up in the PCI list and are not driven. They also will not drive an I211.

Do not boot this on a daily desktop, and do not treat the I211 machine as the first real-hardware trial. There is no procedure here for bare metal.

## License

GPL-2.0-only (`LICENSE`). The igb register definitions are taken from Linux and stay under Intel's GPL-2.0 copyright. Details are in `ATTRIBUTION.md`.

## Host packages

Pop!_OS / Ubuntu:

```bash
sudo apt install build-essential gcc-multilib qemu-system-x86
```

`gcc-multilib` is required because QEMU's `-kernel` loader rejects a 64-bit ELF (`Cannot load x86-64 image, give a 32bit one`). The image is a 32-bit multiboot stub that switches to long mode and jumps to the 64-bit kernel. `build-essential` supplies gcc, binutils, and make. `qemu-system-x86` supplies `qemu-system-x86_64`.

KVM is used when `/dev/kvm` is writable. Otherwise the script uses TCG. Both were observed to DHCP successfully on QEMU 8.2.2.

## Build and run

```bash
git clone https://github.com/trawn3333/si-booter
cd si-booter
./scripts/run-qemu.sh test
./scripts/run-qemu.sh
```

`test` builds, boots with `-append autotest`, and exits 0 only if the guest prints `SI-BOOTER-RESULT dhcp=ok`. The interactive command builds and leaves you at the serial shell. Ctrl-C stops QEMU.

`make` builds `build/si-booter.elf`. `make test` is the same as the test script.

### What success looks like

`./scripts/run-qemu.sh test` prints a log like this (the kernel path in `cmdline` depends on where you cloned):

```
si-booter: milestone 1 (boot, PCI ethernet, DHCPv4, shell)
cmdline: build/si-booter.elf autotest
pci 00:02.0 8086:10c9 class 020000 subsystem 1af4:1100 network
igb0: 82576EB at 00:02.0 mmio e0000000
igb0: mac 52:54:00:12:34:56
igb0: link up STATUS=80080483
dhcp: DISCOVER (try 1)
dhcp: OFFER 10.0.2.15
dhcp: REQUEST
dhcp: ACK 10.0.2.15
network: DHCP got an address
  ip: 10.0.2.15  mask: 255.255.255.0  router: 10.0.2.2
  interface: igb0
  mac: 52:54:00:12:34:56
  pci: 00:02.0 8086:10c9 subsystem 1af4:1100 (82576EB)
  link: up
SI-BOOTER-RESULT dhcp=ok ip=10.0.2.15 mask=255.255.255.0 router=10.0.2.2 mac=52:54:00:12:34:56 pci=8086:10c9 loc=00:02.0
```

That address is QEMU's user-mode (SLIRP) default. Subsystem `1af4:1100` is QEMU's PCI subsystem id, not a Gigabyte board.

Interactive success is the same report, then:

```
shell ready. Ctrl-C on the host stops QEMU.
si-booter>
```

`help`, `ip`, `nic`, `dhcp`, `echo`, `reboot`, and `halt` are the built-in commands.

## Other QEMU NIC models

```bash
NIC_MODEL=e1000 ./scripts/run-qemu.sh
NIC_MODEL=e1000e ./scripts/run-qemu.sh
NIC_MODEL=virtio-net-pci ./scripts/run-qemu.sh
```

Those are for looking at PCI detection later. Only `igb` is driven. `e1000` and `e1000e` are different Intel register blocks from the 82576 and from the I211.

## Layout

| Path | Role |
| --- | --- |
| `src/boot32.S` | Multiboot stub, identity map, long mode |
| `src/entry64.S` | 64-bit entry, exception stubs |
| `src/pci.c` | PCI scan and BAR0 assignment |
| `src/nic.h` | `init`, `read_mac`, `tx`, `rx_poll` |
| `src/igb.c` | Single-queue igb-style driver |
| `src/igb_regs.h` | Stripped Linux igb registers |
| `src/net.c` | IPv4 / UDP / DHCP |
| `src/shell.c` | Shell and the appliance-command hook |
| `scripts/run-qemu.sh` | Build and boot |

The NIC interface is the four operations on `struct nic_ops` in `src/nic.h`. A later command should send and receive frames through that, not by growing a second driver.
