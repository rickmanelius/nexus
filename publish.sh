#!/bin/sh
# Maintainer: build one unit from this repo, run its selftest, and push it to ghcr.io/rickmanelius.
#
#   ./publish.sh redact-docs 1.1.0          # manifest-only: ghcr.io/rickmanelius/redact-docs:1.1.0
#   ./publish.sh redact-docs 1.1.0 --seal   # sealed:        ghcr.io/rickmanelius/redact-docs:1.1.0-sealed
#
# Needs nexus v0.1.0 on PATH (or NEXUS=/path/to/nexus) and a GitHub token that can write
# packages: run `gh auth refresh -h github.com -s write:packages` once, or set GITHUB_TOKEN.
# Stops at the first failure. A newly pushed package is private until you make it public on
# GitHub; the last line prints the settings page for that.
set -eu
if [ $# -lt 2 ] || [ $# -gt 3 ]; then
  echo "usage: ./publish.sh <unit-folder> <version> [--seal]" >&2
  exit 2
fi
UNIT=$1 VERSION=$2 SEAL=0
if [ $# -eq 3 ]; then
  [ "$3" = "--seal" ] || { echo "usage: ./publish.sh <unit-folder> <version> [--seal]" >&2; exit 2; }
  SEAL=1
fi
HERE=$(cd "$(dirname "$0")" && pwd)
NEXUS=${NEXUS:-nexus}
TAG=$VERSION
[ "$SEAL" -eq 1 ] && TAG="$VERSION-sealed"
REF="$UNIT:$TAG"
TARGET="ghcr.io/rickmanelius/$UNIT:$TAG"

"$NEXUS" --version 2>/dev/null | grep -q 'v0\.1\.0' \
  || { echo "publish: needs nexus v0.1.0 (see README.md, Quickstart step 1), or set NEXUS" >&2; exit 1; }
MANIFEST="$HERE/$UNIT/unit/nexus.yaml"
[ -f "$MANIFEST" ] || { echo "publish: no unit at $UNIT/unit/" >&2; exit 1; }
grep -q "^name: $UNIT$" "$MANIFEST" && grep -q "^version: $VERSION$" "$MANIFEST" \
  || { echo "publish: $UNIT/unit/nexus.yaml does not say name $UNIT, version $VERSION" >&2; exit 1; }

echo "== build $REF"
if [ "$SEAL" -eq 1 ]; then
  NEXUS="$NEXUS" "$HERE/$UNIT/build.sh" --seal
else
  NEXUS="$NEXUS" "$HERE/$UNIT/build.sh"
fi
echo "== install / verify $REF"
"$NEXUS" install --yes "$REF"
echo "== selftest $REF"
if [ "$SEAL" -eq 1 ]; then
  # Use a fresh cache dir so selftest proves bundled vendor/wheels install offline.
  TMP_CACHE=$(mktemp -d "${TMPDIR:-/tmp}/publish-cache.XXXXXX")
  trap 'rm -rf "$TMP_CACHE"' EXIT HUP INT TERM
  OUT=$(REDACT_CACHE_DIR="$TMP_CACHE" "$NEXUS" run --no-daemon --no-sandbox "$REF" -p "[selftest]" 2>&1) \
    || { printf '%s\n' "$OUT" | tail -n 10 >&2; exit 1; }
else
  OUT=$("$NEXUS" run --no-daemon --no-sandbox "$REF" -p "[selftest]" 2>&1) \
    || { printf '%s\n' "$OUT" | tail -n 10 >&2; exit 1; }
fi
printf '%s\n' "$OUT" | tail -n 1
echo "== push to $TARGET"
GITHUB_TOKEN=${GITHUB_TOKEN:-$(gh auth token)} "$NEXUS" push "$REF" "$TARGET"

echo
echo "Pushed $TARGET. If this is the first push of $UNIT, make it public:"
echo "  https://github.com/users/rickmanelius/packages/container/$UNIT/settings  (Change visibility: Public)"
