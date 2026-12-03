#!/bin/sh
# Temporary instrument: rebuilds firn after a docstring-only edit in a copy of
# the build files at another path, and fails if the binary holds a path of
# either tree. Its time in the test results is the copy plus the rebuild.
set -eu
root=$1
tmp=$(mktemp -d "${RUNNER_TEMP:-/tmp}/path-probe.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cd "$root"
mkdir -p "$tmp/deps" "$tmp/build"
cp -a Makefile whitefoot.pin whitefoot-kit firn "$tmp/"
cp -a deps/halo-wf "$tmp/deps/"
cp -a build/whitefoot build/firn build/firn-cache "$tmp/build/"
cp "$tmp/firn/server/promoted.wf" "$tmp/promoted.before"
sed -i 's/guarded wait when this connection stops first\./guarded wait when this connection stops first (probe)./' "$tmp/firn/server/promoted.wf"
if cmp -s "$tmp/promoted.before" "$tmp/firn/server/promoted.wf"; then echo "path-probe: the docstring edit changed nothing" >&2; exit 2; fi
start=$(date +%s.%N)
(cd "$tmp" && make firn)
end=$(date +%s.%N)
awk -v a="$start" -v b="$end" 'BEGIN { printf "path-probe: rebuild %.1f s\n", b - a }'
for path in "$root" "$tmp"; do
  if grep -aqF -- "$path" "$tmp/build/firn"; then echo "path-probe: the binary holds $path" >&2; exit 1; fi
done
echo "path-probe: the binary holds no path of either tree"
