# Sourced by /init. Try Wi-Fi only when wired DHCP did not get a lease.
# WIFI_MODE is normal, off (si.nowifi), or debug (si.wifidebug).

# Whole Wi-Fi attempt, including every interface. Then the shell starts.
WIFI_BUDGET=40

wifi_now() {
	date +%s 2>/dev/null || echo 0
}

wifi_time_left() {
	now=$(wifi_now)
	[ "$now" != 0 ] && [ "$now" -lt "$WIFI_DEADLINE" ]
}

wifi_unblock() {
	for dev in /sys/class/rfkill/rfkill*; do
		[ -d "$dev" ] || continue
		if [ -e "$dev/soft" ]; then
			echo 0 > "$dev/soft" 2>/dev/null || true
		fi
	done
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

wifi_stop_all() {
	killall wpa_supplicant 2>/dev/null || true
	killall wpa_cli 2>/dev/null || true
	rm -f /run/wpa-*.pid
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
	if grep -q -E 'deauth|DEAUTH' "$log" 2>/dev/null; then
		printf '%s' "deauthenticated"
		return
	fi
	printf '%s' "association failed"
}

# On-screen lines only. Passphrases and psk= lines are dropped.
wifi_relevant() {
	log=$1
	limit=$2
	if [ ! -f "$log" ]; then
		return 0
	fi
	grep -E 'CTRL-EVENT|WPA:|handshake|deauth|DEAUTH|reason' "$log" 2>/dev/null \
		| grep -v -i -E 'psk=|passphrase|password' \
		| tail -n "$limit"
}

wifi_save_debug() {
	mkdir -p /run/si-booter
	{
		echo "=== cmdline ==="
		cat /proc/cmdline 2>/dev/null || true
		echo "=== wpa config (secrets removed) ==="
		if [ -f /etc/si-booter/wpa_supplicant.conf ]; then
			grep -v -i -E 'psk=|passphrase|password' /etc/si-booter/wpa_supplicant.conf
		fi
		echo "=== wpa logs ==="
		for log in /run/wpa-*.log; do
			[ -f "$log" ] || continue
			echo "-- $log --"
			grep -v -i -E 'psk=|passphrase|password' "$log"
		done
		echo "=== dmesg ==="
		dmesg 2>/dev/null | grep -i -E 'ath10k|ath11k|ath9k|iwlwifi|brcmfmac|rtw88|rtw89|mt76|firmware|board.file|failed to|timed out|cfg80211|regulatory' || true
		echo "=== rfkill ==="
		for dev in /sys/class/rfkill/rfkill*; do
			[ -e "$dev/type" ] || continue
			echo "$(cat "$dev/name" 2>/dev/null) type $(cat "$dev/type" 2>/dev/null) soft $(cat "$dev/soft" 2>/dev/null) hard $(cat "$dev/hard" 2>/dev/null)"
		done
	} > /run/si-booter/wifi-debug.txt 2>/dev/null || true
}

wifi_show_debug() {
	name=$1
	echo "si-booter: Wi-Fi diagnosis"
	lines=20
	if [ "$WIFI_MODE" = debug ]; then
		lines=40
	fi
	if [ -n "$name" ] && [ -f "/run/wpa-$name.log" ]; then
		echo "  wpa log ($name):"
		wifi_relevant "/run/wpa-$name.log" "$lines" | sed 's/^/  /'
	fi
	echo "  firmware / ath10k:"
	dmesg 2>/dev/null | grep -i -E 'ath10k|firmware|board.file|failed to|timed out' | tail -n 20 | sed 's/^/  /' || true
	wifi_save_debug
	echo "si-booter: full log is /run/si-booter/wifi-debug.txt"
	echo "si-booter: the boot image cannot be written, so that file is gone after reboot"
	echo "si-booter: pick 'si-booter (no Wi-Fi)' at the boot menu to skip this"
}

wifi_try_iface() {
	name=$1
	if ! wifi_time_left; then
		return 1
	fi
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
	debug_flag=""
	if [ "$WIFI_MODE" = debug ]; then
		debug_flag=-dd
	fi
	# -f sends the log to a file. -B daemonizes. No -d unless si.wifidebug, and never -K.
	if ! wpa_supplicant -B -D nl80211 -i "$name" -c /etc/si-booter/wpa_supplicant.conf \
		-f "/run/wpa-$name.log" -P "/run/wpa-$name.pid" $debug_flag >/dev/null 2>&1; then
		echo "si-booter: Wi-Fi failed"
		echo "  iface: $name"
		echo "  reason: wpa_supplicant failed to start"
		wifi_stop_all
		return 1
	fi
	state=""
	ssid_now=""
	while wifi_time_left; do
		state=$(wpa_cli -i "$name" status 2>/dev/null | sed -n 's/^wpa_state=//p')
		ssid_now=$(wpa_cli -i "$name" status 2>/dev/null | sed -n 's/^ssid=//p')
		if [ "$state" = "COMPLETED" ]; then
			break
		fi
		sleep 1
	done
	if [ "$state" != "COMPLETED" ]; then
		echo "si-booter: Wi-Fi failed"
		echo "  iface: $name"
		echo "  driver: $IFACE_DRIVER"
		echo "  pci: $IFACE_PCI $IFACE_IDS"
		if wifi_time_left; then
			echo "  reason: $(wifi_fail_reason "/run/wpa-$name.log")"
		else
			echo "  reason: timed out"
		fi
		wifi_stop_all
		return 1
	fi
	echo "si-booter: Wi-Fi associated"
	echo "  iface: $name"
	echo "  ssid: $ssid_now"
	if ! wifi_time_left; then
		echo "si-booter: Wi-Fi failed"
		echo "  iface: $name"
		echo "  reason: timed out before DHCP"
		wifi_stop_all
		return 1
	fi
	saved_retries=$DHCP_RETRIES
	saved_timeout=$DHCP_TIMEOUT
	DHCP_RETRIES=3
	DHCP_TIMEOUT=2
	if dhcp_iface "$name"; then
		DHCP_RETRIES=$saved_retries
		DHCP_TIMEOUT=$saved_timeout
		return 0
	fi
	DHCP_RETRIES=$saved_retries
	DHCP_TIMEOUT=$saved_timeout
	wifi_stop_all
	return 1
}

try_wifi() {
	if [ "$WIFI_MODE" = off ]; then
		echo "si-booter: Wi-Fi skipped (si.nowifi)"
		return 0
	fi
	echo "si-booter: trying Wi-Fi (up to ${WIFI_BUDGET}s), then a shell"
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
	if command -v iw >/dev/null 2>&1; then
		iw reg set "${WIFI_COUNTRY:-US}" >/dev/null 2>&1 || true
	fi
	WIFI_DEADLINE=$(( $(wifi_now) + WIFI_BUDGET ))
	have=0
	i=0
	while [ "$i" -lt 8 ]; do
		if wifi_any; then
			have=1
			break
		fi
		if ! wifi_time_left; then
			break
		fi
		i=$((i + 1))
		sleep 1
	done
	if [ "$have" = 0 ]; then
		echo "si-booter: Wi-Fi failed"
		fw=$(dmesg 2>/dev/null | grep -i -E 'Direct firmware load|Failed to load firmware|failed to load firmware|ath10k' | head -5 || true)
		if [ -n "$fw" ]; then
			echo "  reason: firmware missing"
			printf '%s\n' "$fw" | sed 's/^/  /'
		else
			echo "  reason: no wifi interface"
		fi
		wifi_show_debug ""
		return 0
	fi
	last=""
	for path in /sys/class/net/*; do
		name=$(basename "$path")
		if [ ! -d "$path/wireless" ] && [ ! -d "$path/phy80211" ]; then
			continue
		fi
		if [ -f /run/si-booter/wifi-skip ] && grep -qx "$name" /run/si-booter/wifi-skip; then
			continue
		fi
		if ! wifi_time_left; then
			echo "si-booter: Wi-Fi failed"
			echo "  reason: timed out"
			break
		fi
		last=$name
		if wifi_try_iface "$name"; then
			return 0
		fi
	done
	wifi_stop_all
	wifi_show_debug "$last"
}
