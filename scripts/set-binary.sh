#!/bin/bash
# Copy one ELF into user/prebuilt and point config/startup.conf at it.
#   ./scripts/set-binary.sh /path/to/full/binary
# Then run ./build-iso.sh.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
BIN_DIR="$ROOT/user/prebuilt/bin"
LIB_DIR="$ROOT/user/prebuilt/lib"
STARTUP="$ROOT/config/startup.conf"

usage() {
	cat <<EOF
usage: ./scripts/set-binary.sh /path/to/full/binary

Copy that ELF into user/prebuilt/bin. Read its program headers with
readelf. Copy every shared library it needs, including the dynamic
linker, into user/prebuilt/lib. Then rewrite config/startup.conf so
the image runs this program after DHCP.

A dynamic binary is started with /opt/prebuilt/run-with-libs. A static
binary is started directly and no libraries are copied. This replaces
the hello-si and hello-prebuilt example lines. Those examples stay in
the tree; they are just not the startup program.

The shell still starts if the program exits. A program that does not
exit holds the shell off. To skip the shell, set SHELL=no in
config/si-booter.conf and run ./build-iso.sh. The default is SHELL=yes.

Libraries already in user/prebuilt/lib are replaced so they match this
binary. Other files in user/prebuilt/bin are left in place.
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	usage
	exit 0
fi
if [ "$#" -ne 1 ]; then
	usage >&2
	exit 2
fi

src=$1
if [ ! -e "$src" ]; then
	echo "set-binary.sh: no such file: $src" >&2
	exit 1
fi
if [ ! -f "$src" ]; then
	echo "set-binary.sh: not a regular file: $src" >&2
	exit 1
fi
if [ ! -r "$src" ]; then
	echo "set-binary.sh: cannot read: $src" >&2
	exit 1
fi

if ! command -v readelf >/dev/null 2>&1; then
	echo "set-binary.sh: readelf is missing." >&2
	echo "On Pop!_OS: sudo apt install binutils" >&2
	exit 1
fi

die() {
	echo "set-binary.sh: $*" >&2
	exit 1
}

elf_header() {
	readelf -h "$1" 2>/dev/null || true
}

require_x86_64() {
	local file=$1 what=$2 hdr class machine
	hdr=$(elf_header "$file")
	if ! printf '%s\n' "$hdr" | grep -q 'Class:'; then
		die "not an ELF: $file"
	fi
	class=$(printf '%s\n' "$hdr" | awk '/Class:/ {print $2; exit}')
	machine=$(printf '%s\n' "$hdr" | awk -F: '/Machine:/ {sub(/^[[:space:]]+/, "", $2); print $2; exit}')
	if [ "$class" != "ELF64" ] || ! printf '%s\n' "$machine" | grep -q 'X86-64'; then
		die "$what is ${class} (${machine}); the image runs x86_64 ELF only"
	fi
}

needed_of() {
	local out
	out=$(readelf -d "$1" 2>/dev/null || true)
	printf '%s\n' "$out" | awk -F'[][]' '/\(NEEDED\)/ {print $2}'
}

runpath_of() {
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

interp_of() {
	readelf -l "$1" 2>/dev/null | sed -n 's/.*program interpreter: \([^]]*\).*/\1/p' | head -n 1
}

# Print the file that provides soname for the ELF that needs it.
find_lib() {
	local soname=$1 from=$2
	local origin rp search dir hit oldifs
	origin=$(dirname "$(readlink -f "$from")")
	rp=$(runpath_of "$from")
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

skip_soname() {
	case "$1" in
	linux-vdso.so.*|linux-gate.so.*|linux-vvar.so.*) return 0 ;;
	*) return 1 ;;
	esac
}

declare -A SEEN=()
SONAMES=()
SOURCES=()

add_needed() {
	local elf=$1 soname found real
	while IFS= read -r soname; do
		[ -n "$soname" ] || continue
		if skip_soname "$soname"; then
			continue
		fi
		if [ -n "${SEEN[$soname]+x}" ]; then
			continue
		fi
		SEEN[$soname]=1
		if ! found=$(find_lib "$soname" "$elf"); then
			die "cannot find shared library $soname needed by $elf"
		fi
		real=$(readlink -f "$found")
		if [ ! -f "$real" ]; then
			die "cannot find shared library $soname (resolved to $found, which is not a file)"
		fi
		require_x86_64 "$real" "library $soname"
		SONAMES+=("$soname")
		SOURCES+=("$real")
		add_needed "$real"
	done < <(needed_of "$elf")
}

real_src=$(readlink -f "$src")
require_x86_64 "$real_src" "$src"

name=$(basename "$src")
case "$name" in
""|.|..) die "cannot use '$name' as the program name" ;;
esac

interp=$(interp_of "$real_src")
dynamic=0
if [ -n "$interp" ]; then
	dynamic=1
	case "$(basename "$interp")" in
	ld-linux-x86-64.so.2|ld-musl-x86_64.so.1) ;;
	*)
		die "interpreter $interp will not run on the x86_64 image (expected ld-linux-x86-64.so.2, or a static binary)"
		;;
	esac
	if [ ! -e "$interp" ]; then
		die "interpreter $interp does not exist"
	fi
	linker_real=$(readlink -f "$interp")
	if [ ! -f "$linker_real" ]; then
		die "interpreter $interp is not a file"
	fi
	require_x86_64 "$linker_real" "interpreter $interp"
	linker_name=$(basename "$interp")
	SEEN[$linker_name]=1
	SONAMES+=("$linker_name")
	SOURCES+=("$linker_real")
	add_needed "$linker_real"
	add_needed "$real_src"
else
	extra=$(needed_of "$real_src" | awk 'NF && $0 !~ /^linux-vdso\.so\./ && $0 !~ /^linux-gate\.so\./ && $0 !~ /^linux-vvar\.so\./' || true)
	if [ -n "$extra" ]; then
		die "$src lists shared libraries but has no dynamic linker"
	fi
fi

mkdir -p "$BIN_DIR" "$LIB_DIR"
install -m 0755 "$real_src" "$BIN_DIR/$name"
if [ "$dynamic" -eq 1 ]; then
	echo "set-binary.sh: copied binary $BIN_DIR/$name (dynamic)"
else
	echo "set-binary.sh: copied binary $BIN_DIR/$name (static)"
fi

# Replace the library set so a later image does not keep another program's libs.
find "$LIB_DIR" -mindepth 1 -maxdepth 1 ! -name '.gitkeep' -exec rm -rf {} +

if [ "${#SONAMES[@]}" -eq 0 ]; then
	echo "set-binary.sh: no shared libraries were needed"
else
	i=0
	while [ "$i" -lt "${#SONAMES[@]}" ]; do
		# The dynamic linker is executed, so it has to be executable.
		# Shared objects are executable on a normal system too.
		install -m 0755 "${SOURCES[$i]}" "$LIB_DIR/${SONAMES[$i]}"
		echo "set-binary.sh: copied library $LIB_DIR/${SONAMES[$i]}"
		i=$((i + 1))
	done
fi

if [ "$dynamic" -eq 1 ]; then
	cmd="/opt/prebuilt/run-with-libs /opt/prebuilt/bin/$name"
else
	cmd="/opt/prebuilt/bin/$name"
fi

cat > "$STARTUP" <<EOF
# Commands run after DHCP is attempted, whether or not a lease arrived.
# One command per line. Blank lines and # comments are ignored.
# A program that does not exit holds off the shell. The shell still starts
# after this program exits, unless config/si-booter.conf sets SHELL=no.
# Written by scripts/set-binary.sh from $src
$cmd
EOF

echo "set-binary.sh: wrote $STARTUP"
echo "  $cmd"
echo "The shell still starts after this program exits. Set SHELL=no in config/si-booter.conf to skip it."
echo "Next: ./build-iso.sh"
