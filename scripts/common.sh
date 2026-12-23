# Sourced by build.sh and test.sh: the compiler, the collection and SQLite.
set -eu
CDPATH=
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

ODIN_RELEASE=dev-2026-12 # the version Kai is developed with

die() { echo "$(basename -- "$0"): $*" >&2; exit 1; }

# ODIN, or odin in PATH.
odin_find() {
    ODIN=${ODIN:-odin}
    command -v "$ODIN" >/dev/null 2>&1 ||
        die "Odin was not found: install $ODIN_RELEASE (https://odin-lang.org) in PATH, or set ODIN to its executable"
    version=$("$ODIN" version)
    case "$version" in
        *"$ODIN_RELEASE"*) ;;
        *) echo "warning: Kai is developed with Odin $ODIN_RELEASE; this is $version" >&2 ;;
    esac
}

SQLITE_FLAGS="-O2 -DSQLITE_ENABLE_FTS5 -DSQLITE_THREADSAFE=2 -DSQLITE_DQS=0
    -DSQLITE_DEFAULT_MEMSTATUS=0 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_OMIT_DEPRECATED
    -DSQLITE_OMIT_SHARED_CACHE"

# Builds the static library third_party/sqlite/sqlite.odin links, unless it is newer than what it
# is built from.
sqlite_build() {
    source=third_party/sqlite/sqlite3.c
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) folder=macos-arm64; flags=-mmacosx-version-min=13.0 ;;
        Darwin-*) folder=macos; flags=-mmacosx-version-min=13.0 ;;
        Linux-*) folder=linux; flags=-fPIC ;;
        *) die "no build of SQLite for $(uname -s)" ;;
    esac
    folder=third_party/sqlite/$folder
    library=$folder/sqlite.a
    if [ "$library" -nt "$source" ] && [ "$library" -nt scripts/common.sh ]; then return; fi
    echo "Building SQLite"
    mkdir -p "$folder"
    # shellcheck disable=SC2086 # the flags are words
    "${CC:-cc}" -std=c99 $SQLITE_FLAGS $flags -c "$source" -o "$folder/sqlite.o"
    rm -f "$library"
    ar rcs "$library" "$folder/sqlite.o"
}
