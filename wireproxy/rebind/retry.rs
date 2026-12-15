#![no_std]

// Called only by the serialized WireGuard retransmission timer, never on the
// packet path. A fresh initiation can reset WG's own retry counter mid-outage.
#[repr(C)]
#[derive(Default)]
pub struct Retry {
    handshake: i64,
    previous_ms: i64,
    rotated_ms: i64,
}

#[unsafe(no_mangle)]
pub extern "C" fn wp_retry(
    state: &mut Retry,
    now_ms: i64,
    handshake: i64,
    pinned: bool,
    peers: usize,
) -> bool {
    const STREAK_MS: i64 = 15_000;
    const COOLDOWN_MS: i64 = 30_000;
    if pinned || peers != 1 {
        *state = Retry::default();
        return false;
    }

    let gap = now_ms.saturating_sub(state.previous_ms);
    let consecutive =
        state.handshake == handshake && state.previous_ms != 0 && (1..=STREAK_MS).contains(&gap);
    state.handshake = handshake;
    state.previous_ms = now_ms;
    if !consecutive
        || (state.rotated_ms != 0 && now_ms.saturating_sub(state.rotated_ms) < COOLDOWN_MS)
    {
        return false;
    }
    state.rotated_ms = now_ms;
    state.previous_ms = 0;
    true
}

// A bind to port zero may pick the previous port again. Retry only a bounded
// number of times, keeping the last successful socket if the range is exhausted.
#[unsafe(no_mangle)]
pub extern "C" fn wp_bind_again(old: u16, current: u16, attempt: u32) -> bool {
    attempt < 3 && (current == 0 || current == old)
}
