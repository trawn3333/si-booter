# si-booter

A small Linux you build yourself. It is not a desktop. It boots, brings up wired ethernet with IPv4 DHCP, and if that gets no lease it tries the Wi-Fi networks in `config/wifi.conf`. Then it runs the programs you list and gives you a shell. If both fail, it still reaches the shell and says why.

The image is an ISO made from software already on your machine. `./build-iso.sh` does not compile Linux and does not compile BusyBox. It takes the kernel you are running (`/boot/vmlinuz-$(uname -r)` and `/lib/modules/$(uname -r)`) and the distro's static BusyBox, packs an initramfs, and wraps that in a CD image with isolinux. The first build is seconds, not a toolchain build.

The ISO is tied to that kernel. QEMU and a real Intel I211 both need the kernel to include `igb`. A normal Pop!_OS kernel does. `e1000`, `e1000e`, and `virtio_net` are packed the same way when the kernel provides them.

## On your machine

```bash
sudo apt install busybox-static isolinux syslinux-common xorriso cpio gzip gcc libc6-dev kmod zstd file qemu-system-x86 wpasupplicant binutils grub-efi-amd64-bin grub-common mtools ovmf
git clone https://github.com/trawn3333/si-booter
cd si-booter
# edit config/si-booter.conf and config/startup.conf
./build-iso.sh --boot both
./run-qemu.sh
```

`qemu-system-x86` is only for the test boot. `wpasupplicant` is only required when `config/wifi.conf` exists. The script checks for the build tools and prints the install line if something is missing. It does not install packages for you.

The running kernel has to be installed as a bootable image and a module tree. If `/boot/vmlinuz-$(uname -r)` or `/lib/modules/$(uname -r)` is missing, the script stops and tells you what to install. On some Ubuntu and Pop!_OS installs the kernel image is mode 600. If this user cannot read it, the script tries `sudo -n` and otherwise asks you to run:

```bash
sudo chmod a+r /boot/vmlinuz-$(uname -r)
```

If `LD_LIBRARY_PATH` contains the current directory (a `.` or an empty colon field), the script removes those entries, keeps any real directories, and prints a one-line note.

The ISO is `dist/si-booter.iso`. That directory is not part of the git checkout. A leftover `build/` from an older Buildroot attempt is not used. You can delete it.

## BIOS, UEFI, and a USB stick

`./build-iso.sh --boot bios` is legacy CSM only. `--boot uefi` is UEFI only. `--boot both` (the default when you do not choose) is a hybrid image: isolinux plus an EFI System Partition, so the same file can be written to a USB stick and boot on BIOS or UEFI. A Dell XPS 13 9370 is UEFI-only and has no CSM, so `bios` alone will not start there. Secure Boot must be off.

From a terminal, if you pass no `--boot` and `BOOT_MODE` is not set in `config/si-booter.conf`, the script asks:

```text
1) bios
2) uefi
3) both   (default; press Enter)
```

`BOOT_MODE=both` in the config skips the question. A script or any run whose stdin is not a terminal uses `both` and prints that.

Find the stick with `lsblk` before you write. The target is the whole USB disk, not a partition, and it must not be the disk the machine boots from.

```bash
lsblk
sudo dd if=dist/si-booter.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

On a Dell, F12 opens the one-time boot menu. Pick the USB entry under UEFI. Secure Boot has to be off; this image is not signed.

## What to edit

`config/si-booter.conf` sets the hostname and how long to wait for DHCP.

`config/startup.conf` is the list of commands to run after DHCP is attempted, one per line. A program that does not exit holds off the shell. Ctrl-C on the serial console sends SIGINT to that program. If it exits from that (status 130), the shell starts. A program that ignores SIGINT keeps running; Ctrl-\ sends SIGQUIT, which stops a program that does not ignore that either. The shell still starts after the last command exits. Set `SHELL=no` in `config/si-booter.conf` to skip the shell. The default is `SHELL=yes`.

To boot one program you already have, instead of the hello examples:

```bash
./scripts/set-binary.sh /path/to/full/binary
./build-iso.sh
```

That copies the ELF into `user/prebuilt/bin/` and, with `readelf`, every shared library it needs (including `ld-linux-x86-64.so.2`) into `user/prebuilt/lib/`. It rewrites `config/startup.conf` so that one program is what runs. A dynamic binary is started as `/opt/prebuilt/run-with-libs /opt/prebuilt/bin/<name>`. A static binary is started directly, and the script says no libraries were needed. The hello-si and hello-prebuilt examples stay in the tree and are no longer the startup list. `readelf` comes from `binutils` (`sudo apt install binutils`) if it is not already installed.

| What | Where you change it | Where it lands in the image |
| --- | --- | --- |
| Program compiled from source | `user/src/hello-si/hello-si.c` | `/usr/bin/hello-si`, built with the host `gcc -static` |
| Prebuilt binary | `user/prebuilt/bin/` and `user/prebuilt/lib/` | `/opt/prebuilt/bin` and `/opt/prebuilt/lib` |

Host `gcc -static` is required for programs compiled from `user/src/`. BusyBox in the image is the static distro binary and there is no dynamic libc unless you ship one. The example `user/prebuilt/hello-prebuilt.c` is also static-linked at build time and installed as `/opt/prebuilt/hello-prebuilt`. A file of that name in `user/prebuilt/bin/` replaces it.

A static binary you built on Pop!_OS (`gcc -static -O2 -o user/prebuilt/bin/myprog myprog.c`) does not need extra libraries. A dynamic binary needs its libraries in `user/prebuilt/lib/`. `./scripts/set-binary.sh` copies those for you. Run a dynamic one with `/opt/prebuilt/run-with-libs /opt/prebuilt/bin/myprog`. If `user/prebuilt/lib/ld-linux-x86-64.so.2` is present, that wrapper uses it.

The startup list is copied into the initramfs. The root filesystem is RAM-only. A FAT partition you can edit without rebuilding fits a later USB image, not this CD.

## Wi-Fi

Wired DHCP runs first. Wi-Fi is used only when no wired interface gets a lease. Copy the example, edit it, and rebuild:

```bash
cp config/wifi.conf.example config/wifi.conf
# edit config/wifi.conf
./build-iso.sh
```

`config/wifi.conf` is gitignored. Do not commit it. The networks are tried in the order listed; the first is preferred. An `ssid` or `psk` line takes the rest of the line as the value, so spaces and characters such as `^` are literal. The build runs `wpa_passphrase` and stores only the PSK hash. It does not print the passphrase. If `config/wifi.conf` is absent, the build still works and Wi-Fi is skipped. `wpasupplicant` is required only in that case (`sudo apt install wpasupplicant`). `iw` is optional.

The image packs the laptop Wi-Fi drivers this kernel actually has (`iwlwifi`, `ath9k`, `ath10k`, `ath11k`, PCIe `rtw88`/`rtw89`, `brcmfmac`, PCIe `mt76`) and the firmware those modules name. For Intel, the newest `iwlwifi-*.ucode` for each device family is packed, plus the `pnvm` files, not every older API blob. From the shell, `si-netinfo` lists interfaces, PCI network devices (including ones with no driver), rfkill, and firmware messages. Boot also prints PCI network devices that have no driver bound.

QEMU has no real Wi-Fi. A wired `./run-qemu.sh` boot does not exercise association.

The boot menu shows three entries for a few seconds: `si-booter`, `si-booter (no Wi-Fi)`, and `si-booter (Wi-Fi debug)`. Editing the command line is turned off. On a Dell, F12 then the USB device gets you to that menu. `no Wi-Fi` adds `si.nowifi` and skips association. The shell is on the laptop screen (`console=tty0` is last). `Wi-Fi debug` adds `si.wifidebug` and keeps a longer supplicant log in a file, not on the console.

Wi-Fi prints that it is starting, runs for about 40 seconds, then stops and the shell starts either way. The full text is `/run/si-booter/wifi-debug.txt`. The ISO itself is not writable, so that file disappears on reboot; read it before you power off. `WIFI_COUNTRY` in `config/si-booter.conf` defaults to `US`.

A Killer 1435 is a QCA6174. The build packs `ath10k/QCA6174/hw3.0` (`firmware-6.bin`, `board-2.bin`, `board.bin`) and hw2.1 when this machine has those files, plus `regulatory.db`. If the console used to scroll ath10k messages forever, rebuild and pick `si-booter (no Wi-Fi)` once so you can look around, or use the normal entry and wait for the shell.

## Boot it in QEMU

```bash
./run-qemu.sh
./run-qemu.sh e1000
./run-qemu.sh --uefi
./run-qemu.sh --uefi --usb
./run-qemu.sh --disk
```

`--uefi` uses OVMF (`ovmf` package). `--usb` attaches the ISO as a USB disk. `--disk` attaches it as a hard disk. Those last two check the hybrid layout.

`./run-qemu.sh` uses `-device igb`. That is QEMU's 82576. Linux drives it with `igb`, the same driver as an Intel I211 `[8086:1539]`. It is not the I211, and a lease in QEMU does not prove the Gigabyte board `[1458:e000]` works. The ISO will only see that board if the kernel you packed was built with `igb`, which a Pop!_OS kernel is. Do not use a daily desktop as the first real-hardware trial.

```bash
qemu-system-x86_64 \
  -machine q35 \
  -m 512 \
  -cdrom dist/si-booter.iso \
  -boot order=d \
  -nic none \
  -netdev user,id=net0 \
  -device igb,netdev=net0 \
  -display none \
  -serial mon:stdio
```

The serial port is the console. Ctrl-C goes to the guest program, not to QEMU. Quit QEMU with Ctrl-A, then x (QEMU's own help shows `ctrl-a x`). Ctrl-A then h prints the other multiplex keys. User-mode networking should offer `10.0.2.15/24` via `10.0.2.2`. Its DHCP reply also includes a DNS server (usually `10.0.2.3`). `/etc/resolv.conf` lists `8.8.8.8` first, then any DNS servers from the lease, skipping a second copy of `8.8.8.8`. Change the first server with `DNS=` in `config/si-booter.conf`. The default is already `8.8.8.8`. The `DHCP ok` line still prints the servers the lease itself provided.

QEMU's user network often drops ICMP, so `ping` can fail even when the guest can resolve names and open TCP connections. From the shell, check it this way:

```sh
cat /etc/resolv.conf
nslookup example.com
wget -O- http://example.com/
```

`nslookup` and `wget` are applets of the static BusyBox already in the image. BusyBox `wget` speaks HTTP, not HTTPS. `http://example.com/` answers in plain HTTP.

## License

GPL-2.0-only. See `LICENSE`.
