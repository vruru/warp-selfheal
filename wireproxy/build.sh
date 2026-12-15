#!/usr/bin/env bash

set -euo pipefail

VERSION=${VERSION:-1.1.3-selfheal.3}
export GOTOOLCHAIN=go1.27.5
GOVULNCHECK=${GOVULNCHECK:-govulncheck}
command -v "$GOVULNCHECK" >/dev/null || { echo "govulncheck is required before publishing" >&2; exit 1; }
command -v upx >/dev/null || { echo "upx is required for supported Linux architectures" >&2; exit 1; }
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
OUTPUT_DIR=${OUTPUT_DIR:-"$SCRIPT_DIR"}
STAGE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/wireproxy-build.XXXXXXXX")
trap 'rm -rf "$STAGE_DIR"' EXIT
mkdir -p "$OUTPUT_DIR"
cp -R "$SCRIPT_DIR/source" "$STAGE_DIR/source"
SOURCE_DIR="$STAGE_DIR/source"
# Integrate only in the temporary build tree. Never edit the shared module cache.
(
  cd "$SOURCE_DIR"
  go mod vendor
  cd vendor/golang.zx2c4.com/wireguard
  git apply --no-index --unidiff-zero "$SCRIPT_DIR/rebind/events.diff"
  cp "$SCRIPT_DIR/rebind/bridge.go" device/wp_bridge.go
)

for arch in ${ARCHES:-amd64 arm64 s390x}; do
  case $arch in
    amd64) cpu=x86_64; rust_target=x86_64-unknown-linux-musl ;;
    arm64) cpu=aarch64; rust_target=aarch64-unknown-linux-musl ;;
    s390x) cpu=s390x; rust_target=s390x-unknown-linux-gnu ;;
    *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
  esac
  output_dir="$STAGE_DIR/$arch"
  mkdir -p "$output_dir"
  (
    cd "$SOURCE_DIR"
    # Freestanding Rust object: no libc, allocation or dynamic runtime.
    rustc +stable --edition=2024 --target "$rust_target" --crate-type=lib \
      --emit=obj -C panic=abort -C opt-level=3 "$SCRIPT_DIR/rebind/retry.rs" \
      -o "vendor/golang.zx2c4.com/wireguard/device/retry_linux_${arch}.syso"
    export CC="zig cc -target $cpu-linux-musl"
    CGO_ENABLED=1 GOOS=linux GOARCH="$arch" go build -mod=vendor -tags=netgo,osusergo \
      -buildvcs=false \
      -trimpath \
      -ldflags "-linkmode=external -extldflags=-static -X main.version=$VERSION" \
      -o "$output_dir/wireproxy" \
      ./cmd/wireproxy
  )
  "$GOVULNCHECK" -mode=binary "$output_dir/wireproxy"
  # UPX does not support s390x; keep that architecture's verified ELF intact.
  if [ "$arch" != s390x ]; then
    upx -q "$output_dir/wireproxy"
    upx -t "$output_dir/wireproxy"
  fi
  python3 - "$output_dir/wireproxy" "$OUTPUT_DIR/wireproxy_linux_${arch}.tar.gz" <<'PY'
import gzip
import os
import sys
import tarfile

binary, archive = sys.argv[1:]
with open(archive, "wb") as raw:
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            info = tarfile.TarInfo("wireproxy")
            info.size = os.path.getsize(binary)
            info.mode = 0o755
            info.uid = 0
            info.gid = 0
            info.uname = "root"
            info.gname = "root"
            info.mtime = 0
            with open(binary, "rb") as source:
                tar.addfile(info, source)
PY
done

(
  cd "$OUTPUT_DIR"
  shasum -a 256 wireproxy_linux_*.tar.gz > SHA256SUMS
)
