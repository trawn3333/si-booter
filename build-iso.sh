#!/bin/bash
# Build dist/si-booter.iso from the running machine's kernel and a static BusyBox.
# Edit config/si-booter.conf and config/startup.conf, then run this script.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
cd "$ROOT"

# Same line the BIOS menu and the UEFI GRUB menu pass to the kernel.
# The last console= is /dev/console. tty0 must be last or the laptop
# screen goes blank and the shell only exists on a serial port.
# si.nowifi and si.wifidebug are added by the boot-menu entries.
KERNEL_APPEND="console=ttyS0,115200 console=tty0"

usage() {
	cat <<EOF
usage: ./build-iso.sh [--boot bios|uefi|both]

  --boot bios   legacy CSM / isolinux only
  --boot uefi   UEFI only (Dell XPS 13 9370 and other machines with no CSM)
  --boot both   USB-bootable hybrid (default when nothing else is chosen)

BOOT_MODE= in config/si-booter.conf does the same thing. If neither the
flag nor the config sets a mode and stdin is a terminal, the script asks.
Otherwise it uses both.
EOF
}

BOOT_FLAG=""
while [ $# -gt 0 ]; do
	case "$1" in
	--boot)
		if [ $# -lt 2 ]; then
			echo "build-iso.sh: --boot needs bios, uefi, or both" >&2
			exit 2
		fi
		BOOT_FLAG=$2
		shift 2
		;;
	--boot=*)
		BOOT_FLAG=${1#--boot=}
		shift
		;;
	-h|--help)
		usage
		exit 0
		;;
	*)
		echo "build-iso.sh: unknown argument: $1" >&2
		usage >&2
		exit 2
		;;
	esac
done

APT_LINE="sudo apt install busybox-static isolinux syslinux-common xorriso cpio gzip gcc libc6-dev kmod zstd file wpasupplicant binutils grub-efi-amd64-bin grub-common mtools ovmf"

missing=()
need() {
	if ! command -v "$1" >/dev/null 2>&1; then
		missing+=("$1")
	fi
}

for cmd in gcc cpio gzip depmod modinfo xorriso zstd file install find sed awk; do
	need "$cmd"
done

if [ "${#missing[@]}" -ne 0 ]; then
	echo "build-iso.sh: required host tools are missing." >&2
	echo "  commands:" >&2
	printf '    %s\n' "${missing[@]}" >&2
	echo >&2
	echo "On Pop!_OS, install them with:" >&2
	echo "  $APT_LINE" >&2
	exit 1
fi

if [ ! -x /bin/busybox ]; then
	echo "build-iso.sh: /bin/busybox is missing." >&2
	echo "On Pop!_OS: sudo apt install busybox-static" >&2
	exit 1
fi
if ! file /bin/busybox | grep -q 'statically linked'; then
	echo "build-iso.sh: /bin/busybox is not a static binary." >&2
	echo "Install the static package, not the dynamic one:" >&2
	echo "  sudo apt install busybox-static" >&2
	exit 1
fi
for applet in sh udhcpc modprobe ip ifconfig route mount cat; do
	if ! /bin/busybox --list | grep -qx "$applet"; then
		echo "build-iso.sh: this BusyBox is missing the '$applet' applet." >&2
		echo "Install busybox-static from the distro packages." >&2
		exit 1
	fi
done

if [ ! -f "$ROOT/config/si-booter.conf" ]; then
	echo "build-iso.sh: missing $ROOT/config/si-booter.conf" >&2
	exit 1
fi

# Drop "." and empty colon fields (those mean the current directory) from a
# few path variables. Real directories are kept. Buildroot used to reject
# this; gcc can still be pointed at the wrong libraries by it.
strip_cwd_entries() {
	local value=$1 part rest out=
	rest="${value}:"
	while [ -n "$rest" ]; do
		part=${rest%%:*}
		rest=${rest#*:}
		case "$part" in
		""|.) ;;
		*)
			if [ -z "$out" ]; then
				out=$part
			else
				out=$out:$part
			fi
			;;
		esac
	done
	printf '%s' "$out"
}

sanitize_cwd_path() {
	local name=$1 old new
	if [ -z "${!name+x}" ]; then
		return 0
	fi
	old=${!name}
	new=$(strip_cwd_entries "$old")
	if [ "$new" = "$old" ]; then
		return 0
	fi
	if [ -z "$new" ]; then
		unset "$name"
	else
		export "$name=$new"
	fi
	if [ "$name" = "LD_LIBRARY_PATH" ]; then
		echo "build-iso.sh: removed current-directory entries from LD_LIBRARY_PATH."
	fi
}

sanitize_cwd_path LD_LIBRARY_PATH
sanitize_cwd_path LIBRARY_PATH
sanitize_cwd_path CPATH

# SHELL is the login shell in the environment. The config file owns that name.
# DNS may also be set in the environment; the config file owns it too.
unset SHELL
unset DNS
unset BOOT_MODE
unset WIFI_COUNTRY
# shellcheck disable=SC1091
. "$ROOT/config/si-booter.conf"
: "${HOSTNAME:=si-booter}"
: "${DHCP_RETRIES:=6}"
: "${DHCP_TIMEOUT:=3}"
: "${STARTUP:=config/startup.conf}"
: "${SHELL:=yes}"
: "${DNS:=8.8.8.8}"
: "${WIFI_COUNTRY:=US}"
WIFI_COUNTRY=$(printf '%s' "$WIFI_COUNTRY" | tr '[:lower:]' '[:upper:]')
case "$WIFI_COUNTRY" in
[A-Z][A-Z]) ;;
*)
	echo "build-iso.sh: WIFI_COUNTRY must be two letters (got: $WIFI_COUNTRY); using US." >&2
	WIFI_COUNTRY=US
	;;
esac
if [ -n "$BOOT_FLAG" ]; then
	BOOT_MODE=$BOOT_FLAG
elif [ -z "${BOOT_MODE:-}" ]; then
	if [ -t 0 ]; then
		echo "How should this ISO boot?"
		echo "  1) bios   legacy CSM"
		echo "  2) uefi   UEFI only (Dell XPS 13 9370 has no CSM)"
		echo "  3) both   USB stick for BIOS and UEFI (default)"
		printf "Choice [3]: "
		read -r boot_choice || boot_choice=3
		case ${boot_choice:-3} in
		1|bios) BOOT_MODE=bios ;;
		2|uefi) BOOT_MODE=uefi ;;
		3|both|"") BOOT_MODE=both ;;
		*)
			echo "build-iso.sh: pick 1, 2, or 3 (got: $boot_choice)." >&2
			exit 2
			;;
		esac
	else
		echo "build-iso.sh: no boot mode given and stdin is not a terminal; using both"
		BOOT_MODE=both
	fi
fi
case "$BOOT_MODE" in
bios|uefi|both) ;;
*)
	echo "build-iso.sh: boot mode must be bios, uefi, or both (got: $BOOT_MODE)." >&2
	exit 2
	;;
esac
echo "build-iso.sh: boot mode ${BOOT_MODE}"
case "$SHELL" in
yes|no) ;;
*)
	echo "build-iso.sh: SHELL in config/si-booter.conf must be yes or no (got: $SHELL)." >&2
	exit 1
	;;
esac
if [ ! -f "$ROOT/$STARTUP" ]; then
	echo "build-iso.sh: startup list not found: $ROOT/$STARTUP" >&2
	exit 1
fi

kver=$(uname -r)
vmlinuz="/boot/vmlinuz-${kver}"
moddir="/lib/modules/${kver}"

if [ ! -f "$vmlinuz" ] || [ ! -d "$moddir" ]; then
	echo "build-iso.sh: the running kernel (${kver}) is not usable for this image." >&2
	if [ ! -f "$vmlinuz" ]; then
		echo "  missing kernel image: $vmlinuz" >&2
	fi
	if [ ! -d "$moddir" ]; then
		echo "  missing modules:      $moddir" >&2
	fi
	echo "The ISO boots this machine's kernel. It is not compiled here." >&2
	echo "On Pop!_OS, install the image and modules that match the running kernel:" >&2
	echo "  sudo apt install linux-image-${kver} linux-modules-${kver} linux-modules-extra-${kver}" >&2
	echo "If those packages do not exist, install a generic kernel and reboot into it:" >&2
	echo "  sudo apt install linux-image-generic" >&2
	exit 1
fi

require_driver() {
	local name=$1
	if modinfo -k "$kver" "$name" >/dev/null 2>&1; then
		return 0
	fi
	if [ -f "$moddir/modules.builtin" ] && grep -q "/${name}.ko" "$moddir/modules.builtin"; then
		return 0
	fi
	echo "build-iso.sh: kernel ${kver} has no '${name}' driver (not a module and not built in)." >&2
	echo "That driver is required so the ISO can use common ethernet cards, including the Intel I211 (igb)." >&2
	echo "On Pop!_OS: sudo apt install linux-modules-${kver} linux-modules-extra-${kver}" >&2
	exit 1
}

for driver in igb e1000 e1000e virtio_net; do
	require_driver "$driver"
done

WORK="$ROOT/build/iso-work"
rm -rf "$WORK"
ROOTFS="$WORK/rootfs"
ISO_ROOT="$WORK/iso"
mkdir -p "$ROOTFS/bin" "$ROOTFS/sbin" "$ROOTFS/usr/bin" "$ROOTFS/dev" \
	"$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/etc/si-booter" \
	"$ROOTFS/opt/prebuilt/bin" "$ROOTFS/opt/prebuilt/lib" \
	"$ISO_ROOT/isolinux" "$ISO_ROOT/boot" "$ROOT/dist"

install -m 0755 /bin/busybox "$ROOTFS/bin/busybox"
while IFS= read -r applet; do
	# `busybox --list` includes "busybox". Linking that name onto itself
	# makes every applet a symlink loop (errno 40, ELOOP).
	[ "$applet" = "busybox" ] && continue
	ln -sf busybox "$ROOTFS/bin/$applet"
done < <(/bin/busybox --list)
ln -sf ../bin/busybox "$ROOTFS/sbin/modprobe"
ln -sf ../bin/busybox "$ROOTFS/sbin/udhcpc"

# Fallback device nodes. init mounts devtmpfs over /dev. Unprivileged
# builds cannot always mknod; the kernel still opens the console.
mknod -m 600 "$ROOTFS/dev/console" c 5 1 2>/dev/null || true
mknod -m 666 "$ROOTFS/dev/null" c 1 3 2>/dev/null || true
mknod -m 666 "$ROOTFS/dev/tty" c 5 0 2>/dev/null || true

install -m 0755 "$ROOT/init/init" "$ROOTFS/init"
install -m 0755 "$ROOT/init/udhcpc.script" "$ROOTFS/etc/si-booter/udhcpc.script"
cp "$ROOT/$STARTUP" "$ROOTFS/etc/si-booter/startup"
printf '%s\n' "$HOSTNAME" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/si-booter/network.conf" <<EOF
DHCP_RETRIES=$DHCP_RETRIES
DHCP_TIMEOUT=$DHCP_TIMEOUT
SHELL=$SHELL
DNS='$DNS'
WIFI_COUNTRY='$WIFI_COUNTRY'
EOF

# Ethernet drivers to load, plus whatever they depend on.
# virtio_pci/virtio_ring are the transport for QEMU virtio-net-pci when they
# are not already built into the kernel.
SEED_MODULES=(igb e1000 e1000e virtio_net virtio_pci virtio_ring)
declare -A SEEN=()
MODULE_NAMES=()
# shellcheck disable=SC1091
. "$ROOT/scripts/pack-wifi.sh"
KCONFIG="/boot/config-${kver}"
declare -A FW_DONE=()
FW_BYTES=0

add_module() {
	local name=$1 dep
	[ -n "$name" ] || return 0
	if [ -n "${SEEN[$name]+x}" ]; then
		return 0
	fi
	SEEN[$name]=1
	if ! modinfo -k "$kver" "$name" >/dev/null 2>&1; then
		return 0
	fi
	local depends
	depends=$(modinfo -k "$kver" -F depends "$name" 2>/dev/null || true)
	depends=${depends//,/ }
	for dep in $depends; do
		add_module "$dep"
	done
	MODULE_NAMES+=("$name")
}

for name in "${SEED_MODULES[@]}"; do
	add_module "$name"
done
wifi_collect_modules

install_ko() {
	local name=$1 ko dest rel
	ko=$(modinfo -k "$kver" -n "$name" 2>/dev/null || true)
	case "$ko" in
	""|"(builtin)") return 0 ;;
	esac
	if [ ! -f "$ko" ]; then
		echo "build-iso.sh: module '$name' was listed but '$ko' is missing." >&2
		exit 1
	fi
	rel=${ko#"/lib/modules/${kver}/"}
	rel=${rel%.zst}
	rel=${rel%.xz}
	rel=${rel%.gz}
	dest="$ROOTFS/lib/modules/${kver}/${rel}"
	mkdir -p "$(dirname "$dest")"
	case "$ko" in
	*.ko.zst) zstd -d -q -f -o "$dest" "$ko" ;;
	*.ko.xz)
		if ! command -v xz >/dev/null 2>&1; then
			echo "build-iso.sh: module '$ko' is xz-compressed and xz is not installed." >&2
			echo "On Pop!_OS: sudo apt install xz-utils" >&2
			exit 1
		fi
		xz -dc "$ko" > "$dest"
		;;
	*.ko.gz) gzip -dc "$ko" > "$dest" ;;
	*.ko) cp -a "$ko" "$dest" ;;
	*)
		echo "build-iso.sh: do not know how to unpack module '$ko'." >&2
		exit 1
		;;
	esac
	local fw
	while IFS= read -r fw; do
		[ -n "$fw" ] || continue
		copy_firmware_name "$fw" || true
	done < <(modinfo -k "$kver" -F firmware "$name" 2>/dev/null || true)
}

for name in "${MODULE_NAMES[@]}"; do
	install_ko "$name"
done
if [ -n "${SEEN[iwlwifi]+x}" ]; then
	wifi_copy_iwlwifi_firmware
fi
wifi_copy_extra_firmware
if [ "$FW_BYTES" -gt 0 ]; then
	echo "build-iso.sh: firmware packed: $((FW_BYTES / 1024 / 1024)) MB"
fi

mkdir -p "$ROOTFS/lib/modules/${kver}"
for meta in modules.builtin modules.builtin.modinfo modules.order; do
	if [ -f "$moddir/$meta" ]; then
		cp -a "$moddir/$meta" "$ROOTFS/lib/modules/${kver}/$meta"
	fi
done

if find "$ROOTFS/lib/modules/${kver}" -name '*.ko' -print -quit | grep -q .; then
	depmod -b "$ROOTFS" "$kver"
fi

{
	for name in "${SEED_MODULES[@]}"; do
		printf '%s\n' "$name"
	done
	for name in "${WIFI_LEAF[@]}"; do
		printf '%s\n' "$name"
	done
} > "$ROOTFS/etc/si-booter/modules"
install -m 0755 "$ROOT/init/si-netinfo" "$ROOTFS/usr/bin/si-netinfo"
mkdir -p "$ROOTFS/usr/sbin"
if ! gcc -static -O2 -o "$ROOTFS/usr/sbin/si-rfkill" "$ROOT/init/si-rfkill.c"; then
	echo "build-iso.sh: failed to build init/si-rfkill.c" >&2
	exit 1
fi
chmod 755 "$ROOTFS/usr/sbin/si-rfkill"
install -m 0644 "$ROOT/init/wifi.sh" "$ROOTFS/etc/si-booter/wifi.sh"
wifi_install_userspace

if [ -f "$ROOT/user/src/hello-si/hello-si.c" ]; then
	if ! gcc -static -O2 -Wall -o "$ROOTFS/usr/bin/hello-si" "$ROOT/user/src/hello-si/hello-si.c"; then
		echo "build-iso.sh: failed to static-link user/src/hello-si/hello-si.c" >&2
		echo "The image has a static BusyBox and no dynamic libc of its own." >&2
		echo "On Pop!_OS the static C library is in libc6-dev: sudo apt install libc6-dev" >&2
		exit 1
	fi
	chmod 755 "$ROOTFS/usr/bin/hello-si"
fi

if [ -f "$ROOT/user/prebuilt/hello-prebuilt.c" ]; then
	if ! gcc -static -O2 -Wall -o "$ROOTFS/opt/prebuilt/hello-prebuilt" "$ROOT/user/prebuilt/hello-prebuilt.c"; then
		echo "build-iso.sh: failed to static-link user/prebuilt/hello-prebuilt.c" >&2
		echo "On Pop!_OS: sudo apt install libc6-dev" >&2
		exit 1
	fi
	chmod 755 "$ROOTFS/opt/prebuilt/hello-prebuilt"
fi

if [ -d "$ROOT/user/prebuilt/bin" ]; then
	find "$ROOT/user/prebuilt/bin" -mindepth 1 -maxdepth 1 ! -name '.gitkeep' \
		-exec cp -a {} "$ROOTFS/opt/prebuilt/bin/" \;
fi
if [ -d "$ROOT/user/prebuilt/lib" ]; then
	find "$ROOT/user/prebuilt/lib" -mindepth 1 -maxdepth 1 ! -name '.gitkeep' \
		-exec cp -a {} "$ROOTFS/opt/prebuilt/lib/" \;
fi
# A dropped-in file of the same name replaces the example built above.
if [ -f "$ROOT/user/prebuilt/bin/hello-prebuilt" ]; then
	cp -a "$ROOT/user/prebuilt/bin/hello-prebuilt" "$ROOTFS/opt/prebuilt/hello-prebuilt"
	chmod 755 "$ROOTFS/opt/prebuilt/hello-prebuilt"
fi

cat > "$ROOTFS/opt/prebuilt/run-with-libs" <<'EOF'
#!/bin/sh
# Run a dynamic binary with libraries shipped in /opt/prebuilt/lib.
if [ "$#" -lt 1 ]; then
	echo "usage: run-with-libs PROGRAM [args...]" >&2
	exit 1
fi
prog=$1
shift
lib=/opt/prebuilt/lib
if [ -x "$lib/ld-linux-x86-64.so.2" ]; then
	exec "$lib/ld-linux-x86-64.so.2" --library-path "$lib" "$prog" "$@"
fi
LD_LIBRARY_PATH="$lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LD_LIBRARY_PATH
exec "$prog" "$@"
EOF
chmod 755 "$ROOTFS/opt/prebuilt/run-with-libs"

echo "build-iso.sh: packing initramfs (kernel ${kver})"
start=$SECONDS
initrd="$WORK/initrd.gz"
(
	cd "$ROOTFS"
	find . -print0 | cpio --null -o -H newc
) | gzip -9 > "$initrd"

kernel_dest="$ISO_ROOT/boot/vmlinuz"
if [ -r "$vmlinuz" ]; then
	cp -L "$vmlinuz" "$kernel_dest"
else
	if sudo -n cp -L "$vmlinuz" "$kernel_dest" 2>/dev/null && \
		sudo -n chown "$(id -u):$(id -g)" "$kernel_dest" && \
		sudo -n chmod a+r "$kernel_dest"; then
		echo "build-iso.sh: copied the kernel image with sudo because ${vmlinuz} is not readable by this user."
	else
		echo "build-iso.sh: cannot read ${vmlinuz}." >&2
		echo "The kernel image is installed but this user cannot read it." >&2
		echo "Make it readable, then rerun ./build-iso.sh:" >&2
		echo "  sudo chmod a+r ${vmlinuz}" >&2
		exit 1
	fi
fi
cp "$initrd" "$ISO_ROOT/boot/initrd.gz"

want_bios=0
want_uefi=0
case "$BOOT_MODE" in
bios) want_bios=1 ;;
uefi) want_uefi=1 ;;
both) want_bios=1; want_uefi=1 ;;
esac

if [ "$want_bios" = 1 ]; then
	ISOLINUX_BIN=""
	for cand in /usr/lib/ISOLINUX/isolinux.bin /usr/lib/isolinux/isolinux.bin; do
		if [ -f "$cand" ]; then
			ISOLINUX_BIN=$cand
			break
		fi
	done
	LDLINUX=""
	for cand in /usr/lib/syslinux/modules/bios/ldlinux.c32 /usr/lib/syslinux/ldlinux.c32; do
		if [ -f "$cand" ]; then
			LDLINUX=$cand
			break
		fi
	done
	ISOHDPFX=""
	for cand in /usr/lib/ISOLINUX/isohdpfx.bin /usr/lib/syslinux/mbr/isohdpfx.bin /usr/lib/syslinux/isohdpfx.bin; do
		if [ -f "$cand" ]; then
			ISOHDPFX=$cand
			break
		fi
	done
	if [ -z "$ISOLINUX_BIN" ] || [ -z "$LDLINUX" ] || [ -z "$ISOHDPFX" ]; then
		echo "build-iso.sh: BIOS boot files are missing (isolinux.bin, ldlinux.c32, isohdpfx.bin)." >&2
		echo "On Pop!_OS: sudo apt install isolinux syslinux-common" >&2
		exit 1
	fi
	cp "$ISOLINUX_BIN" "$ISO_ROOT/isolinux/isolinux.bin"
	cp "$LDLINUX" "$ISO_ROOT/isolinux/ldlinux.c32"
	for extra in menu.c32 libutil.c32 libcom32.c32; do
		if [ -f "/usr/lib/syslinux/modules/bios/$extra" ]; then
			cp "/usr/lib/syslinux/modules/bios/$extra" "$ISO_ROOT/isolinux/$extra"
		fi
	done
	chmod u+w "$ISO_ROOT/isolinux/isolinux.bin"
	cat > "$ISO_ROOT/isolinux/isolinux.cfg" <<EOF
serial 0 115200
default si-booter
timeout 50
ui menu.c32
prompt 0
noescape 1
menu tabmsg
menu title si-booter
label si-booter
	menu label si-booter
	kernel /boot/vmlinuz
	initrd /boot/initrd.gz
	append ${KERNEL_APPEND}
label nowifi
	menu label si-booter (no Wi-Fi)
	kernel /boot/vmlinuz
	initrd /boot/initrd.gz
	append ${KERNEL_APPEND} si.nowifi
label wifidebug
	menu label si-booter (Wi-Fi debug)
	kernel /boot/vmlinuz
	initrd /boot/initrd.gz
	append ${KERNEL_APPEND} si.wifidebug
EOF
fi

if [ "$want_uefi" = 1 ]; then
	if ! command -v grub-mkstandalone >/dev/null 2>&1 || [ ! -f /usr/lib/grub/x86_64-efi/modinfo.sh ]; then
		echo "build-iso.sh: grub-mkstandalone or the x86_64-efi modules are missing." >&2
		echo "On Pop!_OS: sudo apt install grub-efi-amd64-bin grub-common" >&2
		exit 1
	fi
	if ! command -v mformat >/dev/null 2>&1 || ! command -v mcopy >/dev/null 2>&1 || ! command -v mmd >/dev/null 2>&1; then
		echo "build-iso.sh: mtools is missing (mformat, mmd, mcopy)." >&2
		echo "On Pop!_OS: sudo apt install mtools" >&2
		exit 1
	fi
	grub_cfg="$WORK/grub.cfg"
	cat > "$grub_cfg" <<EOF
insmod all_video
set gfxpayload=text
terminal_input console
terminal_output console
set timeout_style=menu
set timeout=3
set default=0
set superusers="root"
search --file --set=root /boot/vmlinuz
menuentry "si-booter" --unrestricted {
	linux /boot/vmlinuz ${KERNEL_APPEND}
	initrd /boot/initrd.gz
}
menuentry "si-booter (no Wi-Fi)" --unrestricted {
	linux /boot/vmlinuz ${KERNEL_APPEND} si.nowifi
	initrd /boot/initrd.gz
}
menuentry "si-booter (Wi-Fi debug)" --unrestricted {
	linux /boot/vmlinuz ${KERNEL_APPEND} si.wifidebug
	initrd /boot/initrd.gz
}
EOF
	mkdir -p "$ISO_ROOT/EFI/BOOT" "$WORK"
	grub-mkstandalone -O x86_64-efi \
		--modules="part_gpt part_msdos fat iso9660 normal linux echo search search_fs_file all_video gfxterm video video_fb efi_gop" \
		-o "$ISO_ROOT/EFI/BOOT/BOOTX64.EFI" \
		"boot/grub/grub.cfg=$grub_cfg"
	efi_bytes=$(stat -c %s "$ISO_ROOT/EFI/BOOT/BOOTX64.EFI")
	img_mb=$(( (efi_bytes + 2 * 1024 * 1024 + 1048575) / 1048576 ))
	if [ "$img_mb" -lt 8 ]; then
		img_mb=8
	fi
	efi_img="$ISO_ROOT/boot/efiboot.img"
	dd if=/dev/zero of="$efi_img" bs=1M count="$img_mb" status=none
	mformat -i "$efi_img" ::
	mmd -i "$efi_img" ::/EFI ::/EFI/BOOT
	mcopy -i "$efi_img" "$ISO_ROOT/EFI/BOOT/BOOTX64.EFI" ::/EFI/BOOT/BOOTX64.EFI
fi

ISO="$ROOT/dist/si-booter.iso"
xorriso_args=(-as mkisofs -o "$ISO")
if [ "$want_bios" = 1 ]; then
	xorriso_args+=(
		-isohybrid-mbr "$ISOHDPFX"
		-c isolinux/boot.cat
		-b isolinux/isolinux.bin
		-no-emul-boot
		-boot-load-size 4
		-boot-info-table
	)
fi
if [ "$want_uefi" = 1 ]; then
	if [ "$want_bios" = 1 ]; then
		xorriso_args+=(-eltorito-alt-boot)
	fi
	xorriso_args+=(
		-e boot/efiboot.img
		-no-emul-boot
		-isohybrid-gpt-basdat
	)
fi
xorriso_args+=("$ISO_ROOT")
xorriso "${xorriso_args[@]}" >/dev/null 2>&1

elapsed=$((SECONDS - start))
iso_bytes=$(stat -c %s "$ISO")
echo "build-iso.sh: wrote $ISO (kernel ${kver}, boot ${BOOT_MODE}, ${iso_bytes} bytes, ${elapsed}s to pack the image)"
echo "This ISO boots the kernel from this machine. Another machine needs that kernel to include igb, e1000, e1000e, and virtio_net."
echo "Test it with:  ./run-qemu.sh"
echo "UEFI CD:       ./run-qemu.sh --uefi"
echo "UEFI USB:      ./run-qemu.sh --uefi --usb"
