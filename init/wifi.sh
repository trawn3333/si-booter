# Sourced by /init. Try Wi-Fi only when wired DHCP did not get a lease.

wifi_unblock() {
	for dev in /sys/class/rfkill/rfkill*; do
		[ -d "$dev" ] || continue
		# soft=1 means software-blocked. A hardware block stays.
		if [ -e "$dev/soft" ]; then
			echo 0 > "$dev/soft" 2>/dev/null || true
		fi
	done
	# Also the rfkill(7) ioctl, which updates the default for radios that
	# appear later. si-rfkill is a tiny static helper installed by the build.
	if [ -x /usr/sbin/si-rfkill ]; then
		/usr/sbin/si-rfkill 2>/dev/null || true
	fi
}

wifi_any() {
	for path in /sys/class/net/*; do
		name=$(basename "$path")
		if [ -d "$path/wireless" ] || [ -d "$path/phy80211" ]; then
			return 0
		fi
	done
	return 1
}

wifi_stop() {
	iface=$1
	if [ -f "/run/wpa-$iface.pid" ]; then
		kill "$(cat "/run/wpa-$iface.pid")" 2>/dev/null || true
		rm -f "/run/wpa-$iface.pid"
	fi
}

wifi_fail_reason() {
	log=$1
	if grep -q 'WRONG_KEY' "$log" 2>/dev/null; then
		printf '%s' "auth failed"
		return
	fi
	if grep -q 'NETWORK-NOT-FOUND' "$log" 2>/dev/null; then
		printf '%s' "no configured network visible"
		return
	fi
	printf '%s' "association failed"
}

wifi_try_iface() {
	name=$1
	describe_iface "$name"
	wifi_unblock
	ip link set dev "$name" up || {
		echo "si-booter: Wi-Fi failed"
		echo "  iface: $name"
		echo "  reason: could not bring the interface up"
		return 1
	}
	mkdir -p /run/wpa_supplicant
	rm -f "/run/wpa-$name.log"
	if ! wpa_supplicant -B -i "$name" -c /etc/si-booter/wpa_supplicant.conf \
		-f "/run/wpa-$name.log" -P "/run/wpa-$name.pid"; then
		echo "si-booter: Wi-Fi failed"
		echo "  iface: $name"
		echo "  reason: wpa_supplicant failed to start"
		return 1
	fi
	state=""
	ssid_now=""
	i=0
	while [ "$i" -lt 25 ]; do
		state=$(wpa_cli -i "$name" status 2>/dev/null | sed -n 's/^wpa_state=//p')
		ssid_now=$(wpa_cli -i "$name" status 2>/dev/null | sed -n 's/^ssid=//p')
		if [ "$state" = "COMPLETED" ]; then
			break
		fi
		i=$((i + 1))
		sleep 1
	done
	if [ "$state" != "COMPLETED" ]; then
		echo "si-booter: Wi-Fi failed"
		echo "  iface: $name"
		echo "  driver: $IFACE_DRIVER"
		echo "  pci: $IFACE_PCI $IFACE_IDS"
		echo "  reason: $(wifi_fail_reason "/run/wpa-$name.log")"
		wifi_stop "$name"
		return 1
	fi
	echo "si-booter: Wi-Fi associated"
	echo "  iface: $name"
	echo "  ssid: $ssid_now"
	if dhcp_iface "$name"; then
		return 0
	fi
	wifi_stop "$name"
	return 1
}

try_wifi() {
	if [ ! -f /etc/si-booter/wpa_supplicant.conf ]; then
		if wifi_any; then
			echo "si-booter: Wi-Fi skipped (no config/wifi.conf when the ISO was built)"
		fi
		return 0
	fi
	if ! command -v wpa_supplicant >/dev/null 2>&1 || ! command -v wpa_cli >/dev/null 2>&1; then
		echo "si-booter: Wi-Fi failed"
		echo "  reason: wpa_supplicant is not in the image"
		return 0
	fi
	if [ -x /etc/si-booter/pre-wifi ]; then
		/etc/si-booter/pre-wifi || true
	fi
	wifi_unblock
	have=0
	i=0
	while [ "$i" -lt 8 ]; do
		if wifi_any; then
			have=1
			break
		fi
		i=$((i + 1))
		sleep 1
	done
	if [ "$have" = 0 ]; then
		echo "si-booter: Wi-Fi failed"
		fw=$(dmesg 2>/dev/null | grep -i -E 'Direct firmware load|Failed to load firmware|failed to load firmware' | head -5 || true)
		if [ -n "$fw" ]; then
			echo "  reason: firmware missing"
			printf '%s\n' "$fw" | sed 's/^/  /'
		else
			echo "  reason: no wifi interface"
		fi
		return 0
	fi
	for path in /sys/class/net/*; do
		name=$(basename "$path")
		if [ ! -d "$path/wireless" ] && [ ! -d "$path/phy80211" ]; then
			continue
		fi
		if [ -f /run/si-booter/wifi-skip ] && grep -qx "$name" /run/si-booter/wifi-skip; then
			continue
		fi
		if wifi_try_iface "$name"; then
			return 0
		fi
	done
}
