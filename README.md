# si-booter

A small Linux you build yourself. It is not a desktop. It boots, brings up ethernet with IPv4 DHCP, runs the programs you list, and then gives you a shell. If DHCP fails, it still reaches the shell and says why.

The image is produced on your machine. Nothing here is a prebuilt ISO. [Buildroot](https://buildroot.org/) 2025.02.20 (supported until March 2028) builds a musl/BusyBox system and an ISO. The kernel is Linux 6.12 with the in-tree NIC drivers built in: `igb` (Intel I211 and the 82576 that QEMU's `-device igb` emulates), `e1000`, `e1000e`, and `virtio_net`.

An earlier from-scratch kernel is on another branch. It cannot run ordinary programs, so it is not the base of this image.

## On your machine

One install, then edit the config, then one script:

```bash
sudo apt install build-essential bash patch gzip bzip2 perl tar cpio unzip rsync file bc wget python3 flex bison libssl-dev libelf-dev qemu-system-x86
git clone https://github.com/trawn3333/si-booter
cd si-booter
# edit config/si-booter.conf and config/startup.conf
./build-iso.sh
./run-qemu.sh
```

`qemu-system-x86` is only for the test boot. `./build-iso.sh` does not need it. The script checks for the build tools and prints this install line if something is missing. It does not install packages for you. Buildroot rejects an `LD_LIBRARY_PATH` that includes the current directory. The script removes those entries (a `.` or an empty colon field) and leaves any other directories in place, then prints a one-line note when it did so.

The ISO is written to `dist/si-booter.iso`. That directory is not part of the git checkout. The first build downloads the toolchain and kernel sources and compiles them. On the 4-core machine used to check this tree, that first build took about 30 minutes. A later build that only changes the config or a program is much shorter.

## What to edit

`config/si-booter.conf` sets the hostname and how long to wait for DHCP.

`config/startup.conf` is the list of commands to run after DHCP is attempted, one per line. A program that does not exit holds off the shell; end it with `&` if it should stay running.

Two example programs are already wired up:

| What | Where you change it | Where it lands in the image |
| --- | --- | --- |
| Program compiled from source | `user/src/hello-si/hello-si.c` | `/usr/bin/hello-si`, built by the image toolchain as a Buildroot package |
| Prebuilt or static binary | `user/prebuilt/bin/` and `user/prebuilt/lib/` | `/opt/prebuilt/bin` and `/opt/prebuilt/lib` |

The example `user/prebuilt/hello-prebuilt.c` is compiled with the image toolchain as a static binary and installed at `/opt/prebuilt/hello-prebuilt` during `./build-iso.sh`. That is the same place a binary you drop in `user/prebuilt/bin/` is copied to. A file named `hello-prebuilt` in `user/prebuilt/bin/` replaces the example.

A static binary (for example `gcc -static -O2 -o user/prebuilt/bin/myprog myprog.c` on Pop!_OS) does not need extra libraries. A dynamic binary linked against this image can be built with the compiler left at `build/output/host/bin/` after a successful build, then dropped in `user/prebuilt/bin/`. A dynamic binary from another libc needs its libraries, including the dynamic linker if it is not musl, in `user/prebuilt/lib/`. Run it with `/opt/prebuilt/run-with-libs /opt/prebuilt/bin/myprog`. If `user/prebuilt/lib/ld-linux-x86-64.so.2` is present, that wrapper uses it.

The startup list and the network timeouts are copied into the image at build time (`/etc/si-booter/`). The ISO root is an initrd, so it is writable only until power-off. A FAT partition you can edit without rebuilding fits a later USB-image milestone, not this CD image.

Kernel and package choices that are not in the two config files live in `br2-external/` (`configs/si_booter_defconfig`, `board/si-booter/linux.config`). You do not need to run Buildroot or make yourself.

## Boot it in QEMU

```bash
./run-qemu.sh
./run-qemu.sh e1000
./run-qemu.sh e1000e
./run-qemu.sh virtio-net-pci
```

`./run-qemu.sh` uses `-device igb`. That is QEMU's 82576, which Linux drives with `igb`, the same driver as an Intel I211 `[8086:1539]`. It is not the I211. A lease in QEMU does not prove the I211 board (subsystem Gigabyte `[1458:e000]`) works. Do not use a daily desktop as the first real-hardware trial.

The same command by hand:

```bash
qemu-system-x86_64 \
  -machine q35 \
  -m 512 \
  -cdrom dist/si-booter.iso \
  -boot order=d \
  -nic none \
  -netdev user,id=net0 \
  -device igb,netdev=net0 \
  -serial stdio \
  -display none
```

Ctrl-C stops QEMU. The serial console is the shell. User-mode networking should offer `10.0.2.15/24` via `10.0.2.2`.

Success looks like:

```
si-booter: DHCP ok
  iface: eth0
  ip: 10.0.2.15
  mask: 255.255.255.0
  router: 10.0.2.2
  mac: ...
  driver: igb
  pci: 0000:00:02.0 8086:10c9 subsystem ...
si-booter: running: /usr/bin/hello-si
hello-si: compiled from user/src/hello-si into the image
si-booter: running: /opt/prebuilt/hello-prebuilt
hello-prebuilt: static binary installed under /opt/prebuilt
si-booter: starting shell
~ #
```

If DHCP fails, the same boot still prints the reason and starts the shell.

## License

GPL-2.0-only. See `LICENSE`.

