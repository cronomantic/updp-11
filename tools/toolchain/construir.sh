#!/bin/sh
# construir.sh - Construye la toolchain GCC para el uPDP-11 (destino pdp11-aout)
#
# Ver docs/c.md. En Linux o en WSL (Ubuntu):
#
#   sh tools/toolchain/construir.sh deps        # qué paquetes faltan (instalar con apt)
#   sh tools/toolchain/construir.sh fuentes     # baja binutils y GCC de ftp.gnu.org y aplica
#                                               # los parches de tools/toolchain/parches
#   sh tools/toolchain/construir.sh binutils
#   sh tools/toolchain/construir.sh gcc         # solo C, con libgcc (sin libc: la nuestra va aparte)
#   sh tools/toolchain/construir.sh todo        # fuentes, binutils y gcc
#
# Variables (con valores por defecto):
#   PDP11_PREFIX  dónde se instala            ($HOME/opt/pdp11)
#   PDP11_SRC     fuentes y compilación       ($HOME/pdp11-src)
#   BINUTILS_VER  versión de binutils         (ver abajo)
#   GCC_VER       versión de GCC              (ver abajo)
#
# Al terminar, $PDP11_PREFIX/bin tiene pdp11-aout-as, -ld, -gcc, -objcopy...

set -eu

PREFIX="${PDP11_PREFIX:-$HOME/opt/pdp11}"
SRC="${PDP11_SRC:-$HOME/pdp11-src}"
BINUTILS_VER="${BINUTILS_VER:-2.47}"
GCC_VER="${GCC_VER:-16.2.0}"
TARGET=pdp11-aout
JOBS="$(nproc 2>/dev/null || echo 4)"
GNU=https://ftp.gnu.org/gnu
PARCHES="$(cd "$(dirname "$0")" && pwd)/parches"
PKGS="build-essential libgmp-dev libmpfr-dev libmpc-dev flex bison texinfo xz-utils curl"

deps() {
    falta=""
    for p in $PKGS; do
        if ! dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed"; then
            falta="$falta $p"
        fi
    done
    if [ -n "$falta" ]; then
        echo "Faltan paquetes:$falta"
        echo "Instalar con:  sudo apt-get install -y$falta"
        return 1
    fi
    echo "Paquetes: todo instalado"
}

fuentes() {
    mkdir -p "$SRC"
    cd "$SRC"
    for f in "binutils/binutils-$BINUTILS_VER.tar.xz" "gcc/gcc-$GCC_VER/gcc-$GCC_VER.tar.xz"; do
        n="$(basename "$f")"
        if [ ! -f "$n" ]; then
            echo "Bajando $GNU/$f"
            curl -fL --retry 3 -o "$n.part" "$GNU/$f"
            mv "$n.part" "$n"
        fi
        d="${n%.tar.xz}"
        [ -d "$d" ] || tar xJf "$n"
    done
    # Parches propios (gcc-*.patch, binutils-*.patch), una vez cada uno
    for f in "$PARCHES"/*.patch; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in
            gcc-*) d="gcc-$GCC_VER" ;;
            binutils-*) d="binutils-$BINUTILS_VER" ;;
            *) continue ;;
        esac
        marca="$d/.parche-$(basename "$f" .patch)"
        if [ ! -f "$marca" ]; then
            echo "Parche $(basename "$f")"
            patch -d "$d" -p1 < "$f"
            touch "$marca"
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
    rm -rf "$TARGET"                    # libgcc se recompila siempre con el GCC nuevo
    "../gcc-$GCC_VER/configure" --target=$TARGET --prefix="$PREFIX" \
        --enable-languages=c --disable-nls --without-headers --with-newlib \
        --disable-shared --disable-threads --disable-libssp --disable-libgomp \
        --disable-libquadmath --disable-libatomic --disable-decimal-float
    make -j"$JOBS" all-gcc all-target-libgcc
    make install-gcc install-target-libgcc
    "$PREFIX/bin/$TARGET-gcc" --version | head -1
    echo "Variantes de libgcc:"
    "$PREFIX/bin/$TARGET-gcc" -print-multi-lib
}

case "${1:-}" in
    deps) deps ;;
    fuentes) fuentes ;;
    binutils) binutils ;;
    gcc) gcc ;;
    todo) deps && fuentes && binutils && gcc ;;
    *) sed -n '2,20p' "$0"; exit 2 ;;
esac
