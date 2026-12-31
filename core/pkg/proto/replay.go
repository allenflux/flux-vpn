package proto

import "sync"

const (
	replayWindowWords = 32 // 32 * 64 = 2048 packets sliding window
	replayWindowBits  = replayWindowWords * 64
	replayWordMask    = replayWindowWords - 1
)

// ReplayWindow implements a 2048-packet RFC 6479 sliding-window anti-replay filter.
// Zero allocations on hot path; accepts out-of-order UDP delivery within 2048 packets.
type ReplayWindow struct {
	mu      sync.Mutex
	maxSeq  uint64
	bitmap  [replayWindowWords]uint64
}

// CheckAndAccept checks whether seq is fresh and records it if valid.
// Returns false if seq == 0, duplicate, or older than the sliding window.
// Call ONLY AFTER AEAD authentication succeeds to prevent DoS window shifting.
func (w *ReplayWindow) CheckAndAccept(seq uint64) bool {
	if seq == 0 {
		return false
	}

	w.mu.Lock()
	defer w.mu.Unlock()

	if seq > w.maxSeq {
		diff := seq - w.maxSeq
		if diff >= replayWindowBits {
			// Jumped past entire window; clear bitmap.
			for i := range w.bitmap {
				w.bitmap[i] = 0
			}
		} else {
			// Clear bits strictly between old maxSeq and new seq.
			oldWord := w.maxSeq >> 6
			newWord := seq >> 6
			for word := oldWord + 1; word <= newWord; word++ {
				w.bitmap[word&replayWordMask] = 0
			}
		}
		w.maxSeq = seq
		w.bitmap[(seq>>6)&replayWordMask] |= uint64(1) << (seq & 63)
		return true
	}

	diff := w.maxSeq - seq
	if diff >= replayWindowBits {
		return false
	}

	wordIdx := (seq >> 6) & replayWordMask
	bit := uint64(1) << (seq & 63)
	if w.bitmap[wordIdx]&bit != 0 {
		return false
	}
	w.bitmap[wordIdx] |= bit
	return true
}

// CheckPreAuth performs a read-only fast pre-check before AEAD decryption
// to reject obviously stale or duplicate counters without updating state.
func (w *ReplayWindow) CheckPreAuth(seq uint64) bool {
	if seq == 0 {
		return false
	}

	w.mu.Lock()
	defer w.mu.Unlock()

	if seq > w.maxSeq {
		return true
	}
	diff := w.maxSeq - seq
	if diff >= replayWindowBits {
		return false
	}
	wordIdx := (seq >> 6) & replayWordMask
	bit := uint64(1) << (seq & 63)
	return (w.bitmap[wordIdx] & bit) == 0
}
