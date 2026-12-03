#!/bin/sh
# Temporary instrument: times firn's builds in two trees at different paths.
# A copy of the sources is built cold at one path; the whole tree is then
# copied to a second path, and the same docstring-only edit is rebuilt in each,
# so that the time at the other path can be set against the time at the
# built path. The run reports by failing, so that the numbers reach the
# results: it is a measurement, not a verdict.
set -eu
root=$1
tmp=$(mktemp -d "${RUNNER_TEMP:-/tmp}/path-probe.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cd "$root"
mkdir -p "$tmp/a/deps" "$tmp/a/build"
cp -a Makefile whitefoot.pin whitefoot-kit firn "$tmp/a/"
cp -a deps/halo-wf "$tmp/a/deps/"
cp -a build/whitefoot "$tmp/a/build/"

seconds() { date +%s.%N; }
report() { awk -v a="$2" -v b="$3" -v n="$1" 'BEGIN { printf "path-probe: %s %.1f s\n", n, b - a }'; }

t0=$(seconds)
(cd "$tmp/a" && make firn)
t1=$(seconds)
report "cold build at the first path" "$t0" "$t1"

cp -a "$tmp/a" "$tmp/b"
probe() {
  sed -i 's/guarded wait when this connection stops first\./guarded wait when this connection stops first (probe)./' "$1/firn/server/promoted.wf"
  grep -qF '(probe)' "$1/firn/server/promoted.wf" || { echo "path-probe: the docstring edit changed nothing" >&2; exit 2; }
}
probe "$tmp/b"
t2=$(seconds)
(cd "$tmp/b" && make firn)
t3=$(seconds)
report "docstring rebuild at the second path" "$t2" "$t3"

probe "$tmp/a"
t4=$(seconds)
(cd "$tmp/a" && make firn)
t5=$(seconds)
report "docstring rebuild at the first path" "$t4" "$t5"

for dir in a b; do
  for path in "$tmp/a" "$tmp/b" "$root"; do
    if grep -aqF -- "$path" "$tmp/$dir/build/firn"; then echo "path-probe: the binary at $dir holds $path"; fi
  done
done
echo "path-probe: measurement only; failing so that the numbers are shown"
exit 1
