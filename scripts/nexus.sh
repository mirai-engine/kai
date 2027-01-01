#!/bin/sh
# Checks the Nexus code of a commit against nxc itself: what nxc writes Kai
# commits, switches and merges, and nxc reads what Kai leaves.
#   NXC=/path/to/nxc scripts/nexus.sh [path/to/kai]
# HOME and the store are folders of its own, removed at the end.
. "$(dirname -- "$0")/common.sh"
KAI=$(realpath "${1:-bin/kai}")
NXC=$(realpath "${NXC:?set NXC to the nxc of Nexus}")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/kai-nexus-XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 130' INT TERM
export HOME="$scratch" KAI_HOME="$scratch/home"
unset KAI_SERVER KAI_TOKEN
work="$scratch/work"
mkdir -p "$work/os/quotes" "$work/tools"
cd "$work"
: > os/nexus.project
: > tools/sources.txt
printf 'pub fn tax(n: Int) -> Int { return n / 10 }\npub fn total(n: Int) -> Int { return n + tax(n) }\n' > os/quotes/tax.nx

kai() { "$KAI" "$@" >"$scratch/said" 2>&1 || { cat "$scratch/said"; die "kai $*"; }; }
says() { grep -qF -- "$1" "$scratch/said" || { cat "$scratch/said"; die "expected: $1"; }; }
shows() { "$NXC" kai show "$1" >"$scratch/said" 2>&1 || { cat "$scratch/said"; die "nxc show $1"; }; says "$2"; }
edit() { printf '%s' "$2" | "$NXC" kai edit -stdin "$1" >"$scratch/said" 2>&1 || { cat "$scratch/said"; die "nxc edit $1"; }; }

kai init
kai commit -m "text"
"$NXC" kai import . >/dev/null
kai status; says 'A .kai/nx'; says 'A nx:quotes'
rm os/quotes/tax.nx
kai commit -m "tree"
kai status; says 'no changes'
shows quotes.total 'n + tax(n)'

kai branch rate --here
edit quotes.tax 'pub fn tax(n: Int) -> Int { return n / 5 }'
kai status --json; says '"name":"tax"'
kai commit -m "rate"
kai switch main
shows quotes.tax 'n / 10'
edit quotes.total 'pub fn total(n: Int) -> Int { return tax(n) + n }'
kai commit -m "order"
kai merge rate
shows quotes.tax 'n / 5'
shows quotes.total 'tax(n) + n'
"$NXC" kai check >/dev/null || die "nxc does not check the merge"
cp .kai/nx "$scratch/merged"
kai undo; shows quotes.tax 'n / 10'
kai redo; cmp .kai/nx "$scratch/merged" || die "a redo gives another code"

kai branch one --here
edit quotes.tax 'pub fn tax(n: Int) -> Int { return n / 4 }'
kai commit -m "one"
kai switch main
edit quotes.tax 'pub fn tax(n: Int) -> Int { return n / 3 }'
kai commit -m "two"
"$KAI" merge one >"$scratch/said" 2>&1 && die "the merge has no conflict"
says 'nx:quotes.tax'
kai resolve nx:quotes.tax --theirs
shows quotes.tax 'n / 4'
kai commit -m "both"
kai branch folder --in "$scratch/folder"
cd "$scratch/folder"
shows quotes.tax 'n / 4'
edit quotes.tax 'pub fn tax(n: Int) -> Int { return n / 2 }'
kai commit -m "in a folder"
cd "$work"
kai land folder
shows quotes.tax 'n / 2'
"$NXC" kai check >/dev/null || die "nxc does not check what landed"
kai switch "$("$KAI" log --json | tr '{' '\n' | sed -n 's/.*"commit":"\([^"]*\)".*"description":"text".*/\1/p')"
[ ! -e .kai/nx ] && [ -e os/quotes/tax.nx ] || die "the commit from before the tree has its text and no .kai/nx"
echo "nxc and Kai agree."
