// Linux release build: bind the wireguard-go timer and UDP socket APIs to Rust.
package device

/*
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
typedef struct { int64_t handshake, previous_ms, rotated_ms; } wp_state;
bool wp_retry(wp_state *, int64_t, int64_t, bool, size_t);
bool wp_bind_again(uint16_t, uint16_t, uint32_t);
*/
import "C"

import "time"

type retryState = C.wp_state

var rebindEpoch = time.Now()

func (peer *Peer) onRetry() {
	d := peer.device
	// Close and IPC can stop a peer and wait for this very timer to finish.
	// Never wait for either lock in the timer callback.
	if !d.state.TryLock() {
		return
	}
	defer d.state.Unlock()
	if !d.ipcMutex.TryLock() {
		return
	}
	defer d.ipcMutex.Unlock()
	if !peer.timersActive() {
		return
	}
	d.peers.RLock()
	count := len(d.peers.keyMap)
	d.peers.RUnlock()
	d.net.RLock()
	old, pinned := d.net.port, d.net.pinned
	d.net.RUnlock()
	handshake := peer.lastHandshakeNano.Load()
	if !bool(C.wp_retry(&d.retry, C.int64_t(time.Since(rebindEpoch).Milliseconds()),
		C.int64_t(handshake), C.bool(pinned), C.size_t(count))) ||
		handshake != peer.lastHandshakeNano.Load() {
		return
	}

	for attempt := C.uint32_t(1); ; attempt++ {
		err := d.handleDeviceLine("listen_port", "0")
		d.net.RLock()
		port := d.net.port
		d.net.RUnlock()
		if bool(C.wp_bind_again(C.uint16_t(old), C.uint16_t(port), attempt)) {
			continue
		}
		if err != nil {
			d.log.Errorf("UDP rebind failed: %v", err)
		} else {
			d.log.Verbosef("Handshake retries: UDP source port %d -> %d", old, port)
		}
		return
	}
}
