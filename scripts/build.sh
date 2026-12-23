#!/bin/sh
# Builds bin/kai, the client and the server in one executable.
#   scripts/build.sh [--release] [--target linux_arm64]
# --target linux_arm64 cross-builds one static file, bin/kai-linux-arm64. It needs clang and LLVM's
# ld.lld (macOS: brew install lld; Debian and Ubuntu: apt install lld).
. "$(dirname -- "$0")/common.sh"

usage() { echo "Usage: scripts/build.sh [--release] [--target linux_arm64]" >&2; exit 2; }

optimize=-o:minimal
target=
while [ $# -gt 0 ]; do
    case "$1" in
        --release) optimize=-o:speed ;;
        --target) [ $# -gt 1 ] || usage; shift; target=$1 ;;
        --target=*) target=${1#--target=} ;;
        *) usage ;;
    esac
    shift
done
case "$target" in ''|linux_arm64) ;; *) usage ;; esac

odin_find
mkdir -p bin
staging=$(mktemp -d "$ROOT/bin/.build-XXXXXX")
trap 'rm -rf "$staging"' EXIT
trap 'exit 130' INT TERM

if [ -z "$target" ]; then
    sqlite_build
    "$ODIN" build tools/kai -collection:kai=. "$optimize" -out:"$staging/kai"
    mv -f "$staging/kai" bin/kai
    echo "bin/kai ready."
    exit
fi

# The final packages of Alpine 3.20, whose files no longer change.
ALPINE=https://dl-cdn.alpinelinux.org/alpine/v3.20/main/aarch64
MUSL=musl-dev-1.2.5-r4
MUSL_SHA256=54c60103a486d0d54263289fd0bf89b490514e04b74d5228c346c78089d587e4
RT=compiler-rt-17.0.6-r1
RT_SHA256=f07da8ac6f70405d4faac9eca82efade203724b1d49d64294d6a44e6ec6d34bb

lld=$(command -v ld.lld || true)
for candidate in /opt/homebrew/opt/lld*/bin/ld.lld /usr/local/opt/lld*/bin/ld.lld; do
    if [ -z "$lld" ] && [ -x "$candidate" ]; then lld=$candidate; fi
done
[ -n "$lld" ] || die "ld.lld is not in PATH: install LLVM's lld (macOS: brew install lld; Debian and Ubuntu: apt install lld)"

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

# fetch <package> <sha256>: unpacks it once under .deps.
fetch() {
    if [ -d ".deps/$1" ]; then return; fi
    echo "Fetching $1"
    curl -fsSL -o "$staging/$1.apk" "$ALPINE/$1.apk"
    [ "$(sha256 "$staging/$1.apk")" = "$2" ] || die "$1.apk is not the file expected: its SHA-256 differs"
    mkdir -p "$staging/$1" .deps
    tar -xzf "$staging/$1.apk" -C "$staging/$1" 2>/dev/null || die "$1.apk could not be unpacked"
    mv "$staging/$1" ".deps/$1"
}
fetch "$MUSL" "$MUSL_SHA256"
fetch "$RT" "$RT_SHA256"
musl=.deps/$MUSL/usr/lib
builtins=.deps/$RT/usr/lib/llvm17/lib/clang/17/lib/linux/libclang_rt.builtins-aarch64.a

mkdir "$staging/objects"
"$ODIN" build tools/kai -collection:kai=. "$optimize" -target:linux_arm64 -build-mode:obj -out:"$staging/objects/kai.o"
# shellcheck disable=SC2086 # the flags are words
clang --target=aarch64-linux-musl -nostdlibinc -isystem ".deps/$MUSL/usr/include" $SQLITE_FLAGS \
    -c third_party/sqlite/sqlite3.c -o "$staging/objects/sqlite.o"
"$lld" -static --strip-all -o "$staging/kai" "$musl/crt1.o" "$musl/crti.o" "$staging"/objects/*.o \
    "$musl/libc.a" "$builtins" "$musl/crtn.o"
mv -f "$staging/kai" bin/kai-linux-arm64
echo "bin/kai-linux-arm64 ready."
