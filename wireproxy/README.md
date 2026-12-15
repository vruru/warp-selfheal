# Patched WireProxy

This directory contains reproducible Linux builds and the complete source used
to produce them. The base is upstream WireProxy v1.1.3, commit
`31a9a34498267d7fb8aeff05aba79d929b15eb39`, licensed under ISC.

The `selfheal.1` patch fixes an unbounded SOCKS CONNECT lifetime: after one TCP
direction ended, the old implementation could wait forever for the opposite
direction and retain goroutines, netstack state, and 256 KiB copy buffers. The
patched relay uses 32 KiB buffers and an inactivity-based drain window. Active
half-closed responses refresh the window and continue normally; only a silent
orphan is reclaimed after two minutes.

The `selfheal.3` Linux release build also rotates the **local UDP source
port** on consecutive WireGuard handshake timeouts. It does not change the
peer endpoint, SOCKS listener, keys or routes. Two retransmission events
within 15 seconds without a completed handshake trigger a rebind before
the next retry, with a 30-second minimum interval between rotations.
A successful handshake breaks the streak. A fixed nonzero `ListenPort` or
more than one peer disables rotation because all peers share the socket.
This deals with a stalled UDP path, not every possible egress failure.

The Rust retry policy in [`rebind/`](rebind/) runs inside WireProxy, not
as a timer or sidecar. The release builder wires it into the pinned
wireguard-go module in a disposable vendor tree. Plain `go build` in
`source/` builds the original transport **without** automatic rebinding.
No production config is needed at build time.

## Linux release build

Use Git, Go with toolchain download support, stable Rust via rustup,
Zig, govulncheck, UPX, Python 3 and shasum. From the repository root:

```bash
rustup target add --toolchain stable x86_64-unknown-linux-musl aarch64-unknown-linux-musl s390x-unknown-linux-gnu
OUTPUT_DIR="$(mktemp -d)" ./wireproxy/build.sh
```

Set `ARCHES=amd64` for a single architecture. The builder uses Go 1.27.5
and statically links a freestanding Rust object with Zig/musl. It checks
the binaries with govulncheck and UPX-packs amd64 and arm64. The s390x
ELF stays uncompressed. SHA256SUMS covers the final archives in OUTPUT_DIR.
Without OUTPUT_DIR, the builder writes into this directory. Updating the
source alone does not publish archives or change the installer's pinned hashes.
