# Sourced by build.sh and test.sh: the root of the repository and the compiler.
set -eu
CDPATH=
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

ODIN_RELEASE=dev-2026-12a # the version Kai is developed with
ODIN_COMMIT=0cb00f8 # its commit: the second release of a month names itself as the first

die() { echo "$(basename -- "$0"): $*" >&2; exit 1; }

# ODIN, or odin in PATH.
odin_find() {
    ODIN=${ODIN:-odin}
    command -v "$ODIN" >/dev/null 2>&1 ||
        die "Odin was not found: install $ODIN_RELEASE (https://odin-lang.org) in PATH, or set ODIN to its executable"
    version=$("$ODIN" version)
    case "$version" in
        *"$ODIN_COMMIT"*) ;;
        *) echo "warning: Kai is developed with Odin $ODIN_RELEASE; this is $version" >&2 ;;
    esac
}
