#!/bin/sh
# Runs the tests of every package that has any, or of the packages given.
#   scripts/test.sh [package...] [odin flag...]
#   scripts/test.sh kai/hub -define:ODIN_TEST_NAMES=hub.<test>
# HOME is a folder of its own, removed at the end: no test reads or writes yours.
. "$(dirname -- "$0")/common.sh"

packages=
for argument in "$@"; do
    shift
    case "$argument" in
        -*) set -- "$@" "$argument" ;;
        *) [ -d "$argument" ] || die "$argument is no package"; packages="$packages ${argument%/}" ;;
    esac
done
if [ -z "$packages" ]; then
    packages=$(find transport kai std store tools -name '*_test.odin' -exec dirname {} \; | sort -u)
fi

odin_find
sqlite_build
mkdir -p bin/tests
scratch=$(mktemp -d "${TMPDIR:-/tmp}/kai-test-XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 130' INT TERM
export HOME="$scratch"
unset KAI_HOME KAI_SERVER KAI_TOKEN XDG_DATA_HOME XDG_CONFIG_HOME XDG_CACHE_HOME

# Darwin can retain a full allocation round in libmalloc's large-block
# cache. Keep freed blocks out of tests that measure the process footprint.
if [ "$(uname -s)" = Darwin ]; then export MallocLargeCache=0; fi

failed=
for package in $packages; do
    echo "== $package"
    "$ODIN" test "$package" -collection:kai=. -out:"bin/tests/$(echo "$package" | tr / -)" "$@" ||
        failed="$failed $package"
done
[ -z "$failed" ] || die "failed:$failed"
echo "All packages passed."
