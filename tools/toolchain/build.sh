#!/bin/sh
# build.sh - Builds the GCC toolchain for the uPDP-11 (target pdp11-aout)
#
# See docs/c.md. On Linux or in WSL (Ubuntu):
#
#   sh tools/toolchain/build.sh deps        # which packages are missing (install with apt)
#   sh tools/toolchain/build.sh sources     # downloads binutils and GCC from ftp.gnu.org and
#                                               # applies the patches in tools/toolchain/patches
#   sh tools/toolchain/build.sh binutils
#   sh tools/toolchain/build.sh gcc         # C only, with libgcc (no libc: ours is separate)
#   sh tools/toolchain/build.sh all         # sources, binutils and gcc
#
# Variables (with default values):
#   PDP11_PREFIX  install location            ($HOME/opt/pdp11)
#   PDP11_SRC     sources and build tree      ($HOME/pdp11-src)
#   BINUTILS_VER  binutils version            (see below)
#   GCC_VER       GCC version                 (see below)
#
# When done, $PDP11_PREFIX/bin holds pdp11-aout-as, -ld, -gcc, -objcopy...

set -eu

PREFIX="${PDP11_PREFIX:-$HOME/opt/pdp11}"
SRC="${PDP11_SRC:-$HOME/pdp11-src}"
BINUTILS_VER="${BINUTILS_VER:-2.47}"
GCC_VER="${GCC_VER:-16.2.0}"
TARGET=pdp11-aout
JOBS="$(nproc 2>/dev/null || echo 4)"
GNU=https://ftp.gnu.org/gnu
PATCHES="$(cd "$(dirname "$0")" && pwd)/patches"
PKGS="build-essential libgmp-dev libmpfr-dev libmpc-dev flex bison texinfo xz-utils curl"

deps() {
    missing=""
    for p in $PKGS; do
        if ! dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed"; then
            missing="$missing $p"
        fi
    done
    if [ -n "$missing" ]; then
        echo "Missing packages:$missing"
        echo "Install with:  sudo apt-get install -y$missing"
        return 1
    fi
    echo "Packages: all installed"
}

sources() {
    mkdir -p "$SRC"
    cd "$SRC"
    for f in "binutils/binutils-$BINUTILS_VER.tar.xz" "gcc/gcc-$GCC_VER/gcc-$GCC_VER.tar.xz"; do
        n="$(basename "$f")"
        if [ ! -f "$n" ]; then
            echo "Downloading $GNU/$f"
            curl -fL --retry 3 -o "$n.part" "$GNU/$f"
            mv "$n.part" "$n"
        fi
        d="${n%.tar.xz}"
        [ -d "$d" ] || tar xJf "$n"
    done
    # Our own patches (gcc-*.patch, binutils-*.patch), once each. The marker
    # file keeps its original name (.parche-*) so that trees patched before
    # are not patched twice.
    for f in "$PATCHES"/*.patch; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in
            gcc-*) d="gcc-$GCC_VER" ;;
            binutils-*) d="binutils-$BINUTILS_VER" ;;
            *) continue ;;
        esac
        mark="$d/.parche-$(basename "$f" .patch)"
        if [ ! -f "$mark" ]; then
            echo "Patch $(basename "$f")"
            patch -d "$d" -p1 < "$f"
            touch "$mark"
        fi
    done
}

binutils() {
    mkdir -p "$SRC/build-binutils"
    cd "$SRC/build-binutils"
    "../binutils-$BINUTILS_VER/configure" --target=$TARGET --prefix="$PREFIX" \
        --disable-nls --disable-werror --disable-gdb --disable-sim
    make -j"$JOBS"
    make install
}

gcc() {
    export PATH="$PREFIX/bin:$PATH"
    mkdir -p "$SRC/build-gcc"
    cd "$SRC/build-gcc"
    rm -rf "$TARGET"                    # libgcc is always rebuilt with the new GCC
    "../gcc-$GCC_VER/configure" --target=$TARGET --prefix="$PREFIX" \
        --enable-languages=c --disable-nls --without-headers --with-newlib \
        --disable-shared --disable-threads --disable-libssp --disable-libgomp \
        --disable-libquadmath --disable-libatomic --disable-decimal-float
    make -j"$JOBS" all-gcc all-target-libgcc
    make install-gcc install-target-libgcc
    "$PREFIX/bin/$TARGET-gcc" --version | head -1
    echo "libgcc variants:"
    "$PREFIX/bin/$TARGET-gcc" -print-multi-lib
}

case "${1:-}" in
    deps) deps ;;
    sources|fuentes) sources ;;          # old Spanish names kept as aliases
    binutils) binutils ;;
    gcc) gcc ;;
    all|todo) deps && sources && binutils && gcc ;;
    *) sed -n '2,20p' "$0"; exit 2 ;;
esac
