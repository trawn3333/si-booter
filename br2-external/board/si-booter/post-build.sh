#!/bin/sh
# Copy the owner's config and prebuilt binaries into the rootfs.
# Buildroot calls this with the target directory as $1.
set -eu

TARGET=${1:?target directory}
BOARD=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$BOARD/../../.." && pwd)

# shellcheck disable=SC1091
. "$ROOT/config/si-booter.conf"

: "${HOSTNAME:=si-booter}"
: "${DHCP_RETRIES:=6}"
: "${DHCP_TIMEOUT:=3}"
: "${STARTUP:=config/startup.conf}"

printf '%s\n' "$HOSTNAME" > "$TARGET/etc/hostname"

mkdir -p "$TARGET/etc/si-booter" "$TARGET/opt/prebuilt/bin" "$TARGET/opt/prebuilt/lib" "$TARGET/run"

cat > "$TARGET/etc/si-booter/network.conf" <<EOF
DHCP_RETRIES=$DHCP_RETRIES
DHCP_TIMEOUT=$DHCP_TIMEOUT
EOF

if [ ! -f "$ROOT/$STARTUP" ]; then
	echo "post-build: startup file not found: $ROOT/$STARTUP" >&2
	exit 1
fi
cp "$ROOT/$STARTUP" "$TARGET/etc/si-booter/startup"

# Dropped-in binaries and libraries. The example static program is built
# below and can be replaced by a file of the same name in user/prebuilt/bin.
if [ -d "$ROOT/user/prebuilt/bin" ]; then
	find "$ROOT/user/prebuilt/bin" -mindepth 1 -maxdepth 1 ! -name '.gitkeep' -exec cp -a {} "$TARGET/opt/prebuilt/bin/" \;
fi
if [ -d "$ROOT/user/prebuilt/lib" ]; then
	find "$ROOT/user/prebuilt/lib" -mindepth 1 -maxdepth 1 ! -name '.gitkeep' -exec cp -a {} "$TARGET/opt/prebuilt/lib/" \;
fi

gcc=$(find "$HOST_DIR/bin" -name '*-buildroot-linux-*-gcc' \( -type f -o -type l \) | head -n 1)
if [ -z "$gcc" ]; then
	echo "post-build: target gcc not found under $HOST_DIR/bin" >&2
	exit 1
fi
"$gcc" -static -O2 -Wall -o "$TARGET/opt/prebuilt/hello-prebuilt" \
	"$ROOT/user/prebuilt/hello-prebuilt.c"
chmod 755 "$TARGET/opt/prebuilt/hello-prebuilt"

# If the owner dropped a binary of the same name, that copy wins.
if [ -f "$ROOT/user/prebuilt/bin/hello-prebuilt" ]; then
	cp -a "$ROOT/user/prebuilt/bin/hello-prebuilt" "$TARGET/opt/prebuilt/hello-prebuilt"
	chmod 755 "$TARGET/opt/prebuilt/hello-prebuilt"
fi

cat > "$TARGET/opt/prebuilt/run-with-libs" <<'EOF'
#!/bin/sh
# Run a dynamic binary with libraries shipped in /opt/prebuilt/lib.
# If a glibc loader was copied there, use it. Otherwise LD_LIBRARY_PATH.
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
chmod 755 "$TARGET/opt/prebuilt/run-with-libs"

# Buildroot's generic ifup script prints "Starting network: OK" even when
# it configures nothing. DHCP is handled by S40si-booter.
rm -f "$TARGET/etc/init.d/S40network"

chmod 755 "$TARGET/etc/init.d/S40si-booter" "$TARGET/etc/si-booter/udhcpc.script"
