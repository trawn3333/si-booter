# Sourced by build-iso.sh. Pack laptop Wi-Fi modules, firmware, and
# wpa_supplicant when config/wifi.conf exists.

wifi_die() {
	echo "build-iso.sh: $*" >&2
	exit 1
}

wifi_add_leaf() {
	local name=$1
	if modinfo -k "$kver" "$name" >/dev/null 2>&1; then
		WIFI_LEAF+=("$name")
		add_module "$name"
	fi
}

wifi_collect_modules() {
	WIFI_LEAF=()
	local name leaf
	for name in iwlwifi iwlmvm iwldvm ath9k ath10k_pci ath11k_pci brcmfmac; do
		wifi_add_leaf "$name"
	done
	local ko base
	while IFS= read -r ko; do
		base=$(basename "$ko")
		base=${base%.ko.zst}
		base=${base%.ko.xz}
		base=${base%.ko.gz}
		base=${base%.ko}
		case "$base" in
		*usb*|*sdio*) continue ;;
		esac
		case "$ko" in
		*/rtw88/*|*/rtw89/*)
			case "$base" in
			*_pci|*e) wifi_add_leaf "$base" ;;
			esac
			;;
		*/mt76/*)
			case "$base" in
			*e) wifi_add_leaf "$base" ;;
			esac
			;;
		esac
	done < <(find "$moddir/kernel/drivers/net/wireless" -type f -name '*.ko*' 2>/dev/null || true)
}

# Copy one firmware image the kernel asks for by its unsuffixed name.
# Ubuntu/Pop ship many of these as name.zst symlinks. This kernel loads
# .zst/.xz directly when configured to; otherwise the blob is decompressed.
copy_firmware_name() {
	local name=$1 src dest
	[ -n "$name" ] || return 0
	if [ -n "${FW_DONE[$name]+x}" ]; then
		return 0
	fi
	local zstd_ok=0 xz_ok=0
	if [ -f "$KCONFIG" ] && grep -q '^CONFIG_FW_LOADER_COMPRESS_ZSTD=y' "$KCONFIG"; then
		zstd_ok=1
	fi
	if [ -f "$KCONFIG" ] && grep -q '^CONFIG_FW_LOADER_COMPRESS_XZ=y' "$KCONFIG"; then
		xz_ok=1
	fi
	if [ "$zstd_ok" = 1 ] && [ -e "/lib/firmware/$name.zst" ]; then
		dest="$ROOTFS/lib/firmware/$name.zst"
		mkdir -p "$(dirname "$dest")"
		cp -L "/lib/firmware/$name.zst" "$dest"
	elif [ "$xz_ok" = 1 ] && [ -e "/lib/firmware/$name.xz" ]; then
		dest="$ROOTFS/lib/firmware/$name.xz"
		mkdir -p "$(dirname "$dest")"
		cp -L "/lib/firmware/$name.xz" "$dest"
	elif [ -e "/lib/firmware/$name" ] && [ ! -L "/lib/firmware/$name" ]; then
		dest="$ROOTFS/lib/firmware/$name"
		mkdir -p "$(dirname "$dest")"
		cp -L "/lib/firmware/$name" "$dest"
	elif [ -e "/lib/firmware/$name.zst" ]; then
		dest="$ROOTFS/lib/firmware/$name"
		mkdir -p "$(dirname "$dest")"
		zstd -d -q -f -c "/lib/firmware/$name.zst" > "$dest"
	elif [ -e "/lib/firmware/$name.xz" ]; then
		if ! command -v xz >/dev/null 2>&1; then
			return 1
		fi
		dest="$ROOTFS/lib/firmware/$name"
		mkdir -p "$(dirname "$dest")"
		xz -dc "/lib/firmware/$name.xz" > "$dest"
	elif [ -e "/lib/firmware/$name" ]; then
		dest="$ROOTFS/lib/firmware/$name"
		mkdir -p "$(dirname "$dest")"
		cp -L "/lib/firmware/$name" "$dest"
	else
		return 1
	fi
	FW_DONE[$name]=1
	if [ -f "$dest" ]; then
		FW_BYTES=$((FW_BYTES + $(stat -c %s "$dest")))
	fi
	return 0
}

# Newest iwlwifi API blob per device family, plus every pnvm file.
# The kernel asks for the highest API first, so older APIs for the same
# device are not packed.
wifi_copy_iwlwifi_firmware() {
	local f base api family ver
	declare -A best_ver=()
	declare -A best_name=()
	for f in /lib/firmware/iwlwifi-*.ucode /lib/firmware/iwlwifi-*.ucode.zst /lib/firmware/iwlwifi-*.ucode.xz; do
		[ -e "$f" ] || continue
		base=$(basename "$f")
		base=${base%.zst}
		base=${base%.xz}
		api=${base%.ucode}
		api=${api##*-}
		case "$api" in
		''|*[!0-9]*) continue ;;
		esac
		family=${base%-"$api".ucode}
		if [ -z "${best_ver[$family]+x}" ] || [ "$api" -gt "${best_ver[$family]}" ]; then
			best_ver[$family]=$api
			best_name[$family]=$base
		fi
	done
	for family in "${!best_name[@]}"; do
		copy_firmware_name "${best_name[$family]}" || true
	done
	for f in /lib/firmware/iwlwifi-*.pnvm /lib/firmware/iwlwifi-*.pnvm.zst /lib/firmware/iwlwifi-*.pnvm.xz; do
		[ -e "$f" ] || continue
		base=$(basename "$f")
		base=${base%.zst}
		base=${base%.xz}
		copy_firmware_name "$base" || true
	done
}

elf_header() {
	readelf -h "$1" 2>/dev/null || true
}

elf_require_x86_64() {
	local file=$1 what=$2 hdr class machine
	hdr=$(elf_header "$file")
	if ! printf '%s\n' "$hdr" | grep -q 'Class:'; then
		wifi_die "not an ELF: $file"
	fi
	class=$(printf '%s\n' "$hdr" | awk '/Class:/ {print $2; exit}')
	machine=$(printf '%s\n' "$hdr" | awk -F: '/Machine:/ {sub(/^[[:space:]]+/, "", $2); print $2; exit}')
	if [ "$class" != "ELF64" ] || ! printf '%s\n' "$machine" | grep -q 'X86-64'; then
		wifi_die "$what is ${class} (${machine}); the image runs x86_64 ELF only"
	fi
}

elf_needed_of() {
	local out
	out=$(readelf -d "$1" 2>/dev/null || true)
	printf '%s\n' "$out" | awk -F'[][]' '/\(NEEDED\)/ {print $2}'
}

elf_runpath_of() {
	local out runpath rpath
	out=$(readelf -d "$1" 2>/dev/null || true)
	runpath=$(printf '%s\n' "$out" | awk -F'[][]' '/\(RUNPATH\)/ {print $2; exit}')
	if [ -n "$runpath" ]; then
		printf '%s' "$runpath"
		return 0
	fi
	rpath=$(printf '%s\n' "$out" | awk -F'[][]' '/\(RPATH\)/ {print $2; exit}')
	printf '%s' "$rpath"
}

elf_interp_of() {
	readelf -l "$1" 2>/dev/null | sed -n 's/.*program interpreter: \([^]]*\).*/\1/p' | head -n 1
}

elf_skip_soname() {
	case "$1" in
	linux-vdso.so.*|linux-gate.so.*|linux-vvar.so.*) return 0 ;;
	*) return 1 ;;
	esac
}

elf_find_lib() {
	local soname=$1 from=$2
	local origin rp search dir hit oldifs
	origin=$(dirname "$(readlink -f "$from")")
	rp=$(elf_runpath_of "$from")
	rp=${rp//\$ORIGIN/$origin}
	rp=${rp//\$\{ORIGIN\}/$origin}
	search="${rp}:${LD_LIBRARY_PATH:-}"
	oldifs=$IFS
	IFS=:
	for dir in $search; do
		IFS=$oldifs
		if [ -n "$dir" ] && [ -e "$dir/$soname" ]; then
			printf '%s\n' "$dir/$soname"
			return 0
		fi
		IFS=:
	done
	IFS=$oldifs
	hit=$(ldconfig -p 2>/dev/null | awk -v s="$soname" '$1 == s && /x86-64/ {print $NF; exit}')
	if [ -n "$hit" ] && [ -e "$hit" ]; then
		printf '%s\n' "$hit"
		return 0
	fi
	for dir in /lib/x86_64-linux-gnu /usr/lib/x86_64-linux-gnu /lib64 /usr/lib64 /lib /usr/lib; do
		if [ -e "$dir/$soname" ]; then
			printf '%s\n' "$dir/$soname"
			return 0
		fi
	done
	return 1
}

declare -A ELF_SEEN=()

elf_add_needed() {
	local elf=$1 soname found real
	while IFS= read -r soname; do
		[ -n "$soname" ] || continue
		if elf_skip_soname "$soname"; then
			continue
		fi
		if [ -n "${ELF_SEEN[$soname]+x}" ]; then
			continue
		fi
		ELF_SEEN[$soname]=1
		if ! found=$(elf_find_lib "$soname" "$elf"); then
			wifi_die "cannot find shared library $soname needed by $elf"
		fi
		real=$(readlink -f "$found")
		if [ ! -f "$real" ]; then
			wifi_die "cannot find shared library $soname"
		fi
		elf_require_x86_64 "$real" "library $soname"
		install -m 0755 "$real" "$ROOTFS/usr/lib/si-booter/$soname"
		elf_add_needed "$real"
	done < <(elf_needed_of "$elf")
}

# Install a host ELF as /usr/sbin/$name, with its libraries beside a private linker.
wifi_install_elf() {
	local src=$1 name=$2 real interp linker
	[ -n "$src" ] || return 0
	if [ ! -f "$src" ]; then
		wifi_die "missing host program: $src"
	fi
	if ! command -v readelf >/dev/null 2>&1; then
		wifi_die "readelf is missing. On Pop!_OS: sudo apt install binutils"
	fi
	real=$(readlink -f "$src")
	elf_require_x86_64 "$real" "$src"
	mkdir -p "$ROOTFS/usr/lib/si-booter" "$ROOTFS/usr/sbin"
	interp=$(elf_interp_of "$real")
	if [ -z "$interp" ]; then
		install -m 0755 "$real" "$ROOTFS/usr/sbin/$name"
		return 0
	fi
	case "$(basename "$interp")" in
	ld-linux-x86-64.so.2|ld-musl-x86_64.so.1) ;;
	*) wifi_die "interpreter $interp will not run on the x86_64 image" ;;
	esac
	linker=$(readlink -f "$interp")
	[ -f "$linker" ] || wifi_die "interpreter $interp does not exist"
	install -m 0755 "$linker" "$ROOTFS/usr/lib/si-booter/$(basename "$interp")"
	elf_require_x86_64 "$real" "$src"
	install -m 0755 "$real" "$ROOTFS/usr/lib/si-booter/$name.bin"
	elf_add_needed "$real"
	cat > "$ROOTFS/usr/sbin/$name" <<EOF
#!/bin/sh
exec /usr/lib/si-booter/$(basename "$interp") --library-path /usr/lib/si-booter /usr/lib/si-booter/$name.bin "\$@"
EOF
	chmod 755 "$ROOTFS/usr/sbin/$name"
}

wifi_emit_network() {
	local ssid=$1 psk=$2 open=$3 prio=$4 block
	if [ -z "$ssid" ]; then
		wifi_die "a Wi-Fi network block has no ssid"
	fi
	if [ "${#ssid}" -gt 32 ]; then
		wifi_die "SSID '$ssid' is longer than 32 characters"
	fi
	if [ "$open" = 1 ] && [ -n "$psk" ]; then
		wifi_die "SSID '$ssid' has both a psk and open"
	fi
	if [ "$open" != 1 ] && [ -z "$psk" ]; then
		wifi_die "SSID '$ssid' needs a psk line or an open line"
	fi
	if [ "$open" = 1 ]; then
		# Escape quotes and backslashes for the wpa_supplicant quoted string.
		ssid=${ssid//\\/\\\\}
		ssid=${ssid//\"/\\\"}
		{
			echo 'network={'
			printf '\tssid="%s"\n' "$ssid"
			echo '	key_mgmt=NONE'
			printf '\tpriority=%s\n' "$prio"
			echo '}'
		} >> "$WIFI_CONF"
		echo "build-iso.sh: Wi-Fi network: $ssid (open)"
		return 0
	fi
	if [ "${#psk}" -lt 8 ] || [ "${#psk}" -gt 63 ]; then
		wifi_die "passphrase for SSID '$ssid' must be 8 to 63 characters"
	fi
	if ! block=$(printf '%s\n' "$psk" | wpa_passphrase "$ssid" 2>/dev/null); then
		wifi_die "wpa_passphrase failed for SSID '$ssid'"
	fi
	# Drop the plaintext #psk= comment and any "reading passphrase" note.
	# WPA2 first, plus SHA256 and SAE when this wpa_supplicant has them.
	# ieee80211w=1 is optional PMF, so a plain WPA2-PSK AP can still connect.
	key_mgmt="WPA-PSK WPA-PSK-SHA256"
	# grep -q closes the pipe early; without this, pipefail treats that as failure.
	set +o pipefail
	if strings "$(command -v wpa_supplicant)" | grep -q 'SAE: '; then
		key_mgmt="$key_mgmt SAE"
	fi
	set -o pipefail
	printf '%s\n' "$block" | awk -v p="$prio" -v km="$key_mgmt" '
		/^#/ { next }
		/#psk=/ { next }
		/^}/ {
			print "\tkey_mgmt=" km
			print "\tproto=RSN WPA"
			print "\tieee80211w=1"
			print "\tpriority=" p
			print
			next
		}
		{ print }
	' >> "$WIFI_CONF"
	echo "build-iso.sh: Wi-Fi network: $ssid"
}

wifi_write_supplicant_conf() {
	local line key rest in=0 ssid="" psk="" open=0 count=0 prio=1000
	WIFI_CONF="$ROOTFS/etc/si-booter/wpa_supplicant.conf"
	mkdir -p "$(dirname "$WIFI_CONF")"
	cat > "$WIFI_CONF" <<EOF
ctrl_interface=/run/wpa_supplicant
update_config=0
country=${WIFI_COUNTRY:-US}
ap_scan=1
EOF
	chmod 600 "$WIFI_CONF"
	while IFS= read -r line || [ -n "$line" ]; do
		line=${line%$'\r'}
		case "$line" in
		""|\#*) continue ;;
		esac
		key=${line%% *}
		if [ "$key" = "$line" ]; then
			rest=""
		else
			rest=${line#"$key "}
		fi
		case "$key" in
		network)
			in=1
			ssid=""
			psk=""
			open=0
			;;
		ssid)
			[ "$in" = 1 ] || wifi_die "ssid is outside a network block in config/wifi.conf"
			ssid=$rest
			;;
		psk)
			[ "$in" = 1 ] || wifi_die "psk is outside a network block in config/wifi.conf"
			psk=$rest
			;;
		open)
			[ "$in" = 1 ] || wifi_die "open is outside a network block in config/wifi.conf"
			open=1
			;;
		end)
			[ "$in" = 1 ] || wifi_die "end is outside a network block in config/wifi.conf"
			wifi_emit_network "$ssid" "$psk" "$open" "$prio"
			count=$((count + 1))
			prio=$((prio - 1))
			in=0
			ssid=""
			psk=""
			open=0
			;;
		*)
			wifi_die "unrecognized line in config/wifi.conf"
			;;
		esac
	done < "$ROOT/config/wifi.conf"
	[ "$in" = 0 ] || wifi_die "config/wifi.conf has a network block with no end"
	[ "$count" -gt 0 ] || wifi_die "config/wifi.conf has no network blocks"
	echo "build-iso.sh: Wi-Fi: $count network(s) baked in (passphrases not printed)"
}

# Killer 1435 is QCA6174. Pack both hardware revisions the driver asks for,
# plus the signed regulatory database cfg80211 needs for country=US.
wifi_copy_extra_firmware() {
	local name missing=0
	for name in \
		ath10k/QCA6174/hw3.0/firmware-6.bin \
		ath10k/QCA6174/hw3.0/board-2.bin \
		ath10k/QCA6174/hw3.0/board.bin \
		ath10k/QCA6174/hw2.1/firmware-5.bin \
		ath10k/QCA6174/hw2.1/firmware-6.bin \
		ath10k/QCA6174/hw2.1/board-2.bin \
		ath10k/QCA6174/hw2.1/board.bin \
		regulatory.db \
		regulatory.db.p7s
	do
		if ! copy_firmware_name "$name"; then
			case "$name" in
			ath10k/QCA6174/hw2.1/firmware-6.bin) ;;
			*)
				echo "build-iso.sh: firmware not on this machine: $name" >&2
				missing=1
				;;
			esac
		fi
	done
	if [ "$missing" = 1 ]; then
		echo "build-iso.sh: Wi-Fi may fail on a card whose firmware file was missing above." >&2
	fi
}

wifi_install_userspace() {
	if [ ! -f "$ROOT/config/wifi.conf" ]; then
		echo "build-iso.sh: no config/wifi.conf, Wi-Fi association will be skipped"
		return 0
	fi
	if ! command -v wpa_supplicant >/dev/null 2>&1 || ! command -v wpa_passphrase >/dev/null 2>&1 || ! command -v wpa_cli >/dev/null 2>&1; then
		wifi_die "config/wifi.conf is present but wpa_supplicant is missing. On Pop!_OS: sudo apt install wpasupplicant"
	fi
	wifi_write_supplicant_conf
	wifi_install_elf "$(command -v wpa_supplicant)" wpa_supplicant
	wifi_install_elf "$(command -v wpa_cli)" wpa_cli
	if command -v iw >/dev/null 2>&1; then
		wifi_install_elf "$(command -v iw)" iw
	else
		echo "build-iso.sh: iw is not installed, skipping it (optional)"
	fi
}
