#!/bin/sh
# Build the redact-docs unit from this folder into your local nexus store.
#
#   redact-docs/build.sh          # manifest-only (~2 MB): models downloaded by nexus install
#   redact-docs/build.sh --seal   # sealed (~2.9 GB): models and Python wheels bundled for offline use
#
# The classifier's weights come from `nexus install` (or are embedded by `--seal`),
# while its tokenizer and config sit inside the unit. This script downloads those three
# files at the pinned model revision, checks each against its sha256, then runs
# `nexus build`. With `--seal`, it also bundles hash-locked Python wheels for macOS arm64
# and Linux x86_64 (Python 3.12 to 3.14) into a temporary staging copy, drops the
# `network` capability, tags the version `<version>-sealed`, and runs `nexus build --seal`.
# NEXUS=/path/to/nexus picks a nexus binary other than the one on your PATH.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
NEXUS=${NEXUS:-nexus}
SEAL=0

case "${1:-}" in
  "") ;;
  --seal) SEAL=1 ;;
  *) echo "usage: redact-docs/build.sh [--seal]" >&2; exit 2 ;;
esac

REV=61726e0ad791dcab3e29339bbec3ad42ded65641
URL=https://huggingface.co/knowledgator/gliner-pii-base-v1.0/resolve/$REV
DIR="$HERE/unit/models/gliner"

sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  else sha256sum "$1" | cut -d' ' -f1; fi
}

fetch() {
  _file=$1 _want=$2
  if [ -f "$DIR/$_file" ] && [ "$(sha256 "$DIR/$_file")" = "$_want" ]; then return 0; fi
  echo "build: downloading $_file" >&2
  curl -fsSL --retry 3 --connect-timeout 20 --max-time 600 -o "$DIR/$_file.part" "$URL/$_file"
  if [ "$(sha256 "$DIR/$_file.part")" != "$_want" ]; then
    rm -f "$DIR/$_file.part"
    echo "build: sha256 mismatch for $_file; stopping" >&2
    exit 1
  fi
  mv "$DIR/$_file.part" "$DIR/$_file"
}

find_python() {
  for c in python3.14 python3.13 python3.12 python3; do
    p=$(command -v "$c" 2>/dev/null) || continue
    if "$p" -c 'import sys; sys.exit(0 if (3, 12) <= sys.version_info[:2] <= (3, 14) else 1)' 2>/dev/null; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  echo "build: Python 3.12, 3.13 or 3.14 is required for --seal" >&2
  return 1
}

fetch_wheels() {
  _py=$1 _lock=$2 _dest=$3
  _key=$(sha256 "$_lock" | cut -c1-12)
  _cache="${REDACT_CACHE_DIR:-$HOME/.cache/nexus-redact}/build-wheels-$_key"
  if [ ! -f "$_cache/.complete" ]; then
    _tmp="${_cache}.tmp.$$"
    rm -rf "$_tmp"
    mkdir -p "$_tmp"
    echo "build: downloading hash-locked wheels (macOS arm64 + Linux x86_64, Python 3.12-3.14)" >&2
    for _pyv in 3.12 3.13 3.14; do
      "$_py" -m pip download -q --disable-pip-version-check --no-deps --only-binary=:all: --require-hashes \
        --python-version "$_pyv" --implementation cp \
        --platform macosx_14_0_arm64 --platform macosx_11_0_arm64 --platform macosx_10_15_arm64 \
        -d "$_tmp" -r "$_lock"
      "$_py" -m pip download -q --disable-pip-version-check --no-deps --only-binary=:all: --require-hashes \
        --python-version "$_pyv" --implementation cp \
        --platform manylinux_2_28_x86_64 --platform manylinux_2_17_x86_64 --platform manylinux2014_x86_64 \
        -d "$_tmp" -r "$_lock"
    done
    : > "$_tmp/.complete"
    rm -rf "$_cache"
    mkdir -p "$(dirname "$_cache")"
    mv "$_tmp" "$_cache"
  fi
  mkdir -p "$_dest"
  cp "$_cache"/*.whl "$_dest/"
  # Verify every staged wheel matches a sha256 pin in requirements.lock.
  "$_py" - "$_lock" "$_dest" <<'PYEOF'
import glob, hashlib, os, re, sys
lock_path, wheel_dir = sys.argv[1], sys.argv[2]
allowed = set(re.findall(r"--hash=sha256:([0-9a-f]{64})", open(lock_path, encoding="utf-8").read()))
wheels = sorted(glob.glob(os.path.join(wheel_dir, "*.whl")))
if not wheels:
    sys.exit("build: no wheels staged")
for whl in wheels:
    with open(whl, "rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    if digest not in allowed:
        sys.exit(f"build: wheel sha256 not in requirements.lock: {os.path.basename(whl)}")
PYEOF
}

command -v "$NEXUS" >/dev/null 2>&1 || [ -x "$NEXUS" ] || { echo "build: nexus not found (install nexus v0.1.0, or set NEXUS)" >&2; exit 1; }
mkdir -p "$DIR"
fetch tokenizer.json ee028763434d18611c1c36356ea1d050e90a9fa94ede57fac48b39f85f818ad1
fetch tokenizer_config.json 3ec8a90d8758fbc56d50831990c3a3a65660f020c5b06534adf43b04091ffa9e
fetch gliner_config.json e33d3da38e0d369fa7574668d3798ca6c7d2b23cba7d628507112eeb426aaccb

if [ "$SEAL" -eq 0 ]; then
  # nexus build packs the folder as it is, so build from inside it.
  cd "$HERE/unit"
  "$NEXUS" build .
  exit 0
fi

PY=$(find_python)
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/redact-seal.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT HUP INT TERM

# Stage a clean copy of unit/ so vendor/wheels and sealed manifest edits never dirty the repo.
cp -R "$HERE/unit/." "$STAGE/"
find "$STAGE" \( -name '__pycache__' -o -name '*.pyc' -o -name '.DS_Store' \) -exec rm -rf {} +
fetch_wheels "$PY" "$STAGE/requirements.lock" "$STAGE/vendor/wheels"

"$PY" - "$STAGE/nexus.yaml" <<'PYEOF'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text, n_ver = re.subn(r"^(version:\s*)(\S+)", lambda m: m.group(1) + m.group(2) + "-sealed", text, count=1, flags=re.M)
text, n_cap = re.subn(
    r"^capabilities:.*$",
    "capabilities: [storage]   # sealed: models and Python wheels are bundled; no network needed",
    text,
    count=1,
    flags=re.M,
)
if n_ver != 1 or n_cap != 1:
    sys.exit("build: could not patch staged nexus.yaml for --seal")
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
PYEOF

cd "$STAGE"
"$NEXUS" build --seal .
