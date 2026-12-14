#!/usr/bin/env bash
# Builds livekit (the Python package) 1.3.0 with fantom's patch: a Linux x86_64 wheel in dist/.
#
#   bash fantom/build.sh            # on an x86_64 Linux host with Docker (the workflow runs this)
#
# 1. Applies fantom/*.patch to the rust-sdks submodule (the commit livekit 1.3.0 pins).
# 2. Builds liblivekit_ffi.so exactly as LiveKit's own release does (rust-sdks .github/workflows/ffi-builds.yml):
#    in sameli/manylinux_2_28_x86_64_cuda_12.3 (glibc 2.28, NVENC compiled in), so it loads wherever the official
#    wheel does.
# 3. Takes the official ffi zip's header and LICENSE, puts our .so in their place, regenerates livekit/rtc/_proto from
#    the patched .proto files (protoc 25.1, as the official 1.3.0 wheel), and builds the wheel as 1.3.0+fantom.N.
# 4. Checks the wheel: the patched field is there and the library is ours.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
FANTOM_BUILD="${FANTOM_BUILD:?set FANTOM_BUILD to the build number (the N of 1.3.0+fantom.N)}"
BASE_VERSION="1.3.0"
RUST="$ROOT/livekit-rtc/rust-sdks"
IMAGE="sameli/manylinux_2_28_x86_64_cuda_12.3"
PROTOC_VERSION="25.1"

[ "$(git -C "$RUST" rev-parse HEAD)" = "c0de3bc4c1c129b1e5a420f80bbffa0b4595396c" ] \
    || { echo "FAILED: rust-sdks is not at the commit livekit $BASE_VERSION pins"; exit 1; }
grep -q "__version__ = \"$BASE_VERSION\"" livekit-rtc/livekit/rtc/version.py \
    || { echo "FAILED: livekit-rtc is not $BASE_VERSION"; exit 1; }

echo "== 1. patch rust-sdks"
for patch in "$ROOT"/fantom/*.patch; do
    if git -C "$RUST" apply --reverse --check "$patch" 2>/dev/null; then
        echo "already applied: $(basename "$patch")"
    else
        git -C "$RUST" apply "$patch"
        echo "applied: $(basename "$patch")"
    fi
done

echo "== 2. build liblivekit_ffi.so in $IMAGE"
docker run --rm -v "$RUST":/workspace -w /workspace "$IMAGE" bash -c '
    set -euo pipefail
    yum install -y -q clang clang-devel lld protobuf-compiler openssl-devel libX11-devel mesa-libGL-devel \
        libXext-devel libva-devel libdrm-devel libgbm-devel libXdamage-devel libXrandr-devel libXfixes-devel \
        libXcomposite-devel
    yum groupinstall -y -q "Development Tools"
    export LIBCLANG_PATH=/usr/lib64 CC=clang CXX=clang++ PATH=/root/.cargo/bin:$PATH
    curl --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
    cd livekit-ffi
    cargo rustc --lib --crate-type cdylib --release --target x86_64-unknown-linux-gnu
'
SO="$RUST/target/x86_64-unknown-linux-gnu/release/liblivekit_ffi.so"
sudo chown -R "$(id -u):$(id -g)" "$RUST/target" 2>/dev/null || true
[ -s "$SO" ] || { echo "FAILED: no $SO"; exit 1; }

echo "== 3. package"
RES="$ROOT/livekit-rtc/livekit/rtc/resources"
python -m pip install -q requests build wheel setuptools "mypy-protobuf==3.6.0"
python "$RUST/download_ffi.py" --platform linux --arch x86_64 --output "$RES"
cp "$SO" "$RES/liblivekit_ffi.so"

PROTOC_DIR="$(mktemp -d)"
curl -sSfL -o "$PROTOC_DIR/protoc.zip" \
    "https://github.com/protocolbuffers/protobuf/releases/download/v$PROTOC_VERSION/protoc-$PROTOC_VERSION-linux-x86_64.zip"
unzip -q "$PROTOC_DIR/protoc.zip" -d "$PROTOC_DIR"
export PATH="$PROTOC_DIR/bin:$PATH"
protoc --version
(cd livekit-rtc && bash generate_proto.sh)

sed -i "s/__version__ = \"$BASE_VERSION\"/__version__ = \"$BASE_VERSION+fantom.$FANTOM_BUILD\"/" \
    livekit-rtc/livekit/rtc/version.py
rm -rf livekit-rtc/dist livekit-rtc/build dist
(cd livekit-rtc && python -m build --wheel --no-isolation --outdir "$ROOT/dist")
ls -l dist/

echo "== 4. check"
python -m venv /tmp/fantom-check
/tmp/fantom-check/bin/pip install -q dist/*.whl
/tmp/fantom-check/bin/python - <<'EOF'
import hashlib, os
from livekit import rtc
from livekit.rtc.version import __version__

options = rtc.TrackPublishOptions(simulcast=True)
layer = options.simulcast_layers.add(width=512, height=512)
layer.encoding.max_bitrate = 1_000_000
layer.encoding.max_framerate = 25.0
assert options.simulcast_layers[0].width == 512
lib = os.path.join(os.path.dirname(rtc.__file__), "resources", "liblivekit_ffi.so")
print("livekit", __version__, "simulcast_layers: ok", "so sha256", hashlib.sha256(open(lib, "rb").read()).hexdigest())
EOF
git -C "$RUST" checkout -- . # leave the submodule clean
