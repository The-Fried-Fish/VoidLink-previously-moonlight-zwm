#pragma once

#include <stdbool.h>
#include <stdint.h>

// Owned by one StreamFrameViewController on the main thread. Rates are Kbps.
typedef struct {
    uint64_t generation;
    bool active;
    int accepted;
    int inFlight;
    int queued;
} VLRuntimeBitrateState;

typedef struct {
    bool current;
    int nextBitrate;
    bool showFailure;
} VLRuntimeBitrateCompletion;

// A zero launch rate retires the current connection and its pending work.
static inline void VLResetRuntimeBitrate(VLRuntimeBitrateState *state, int launchBitrate) {
    *state = (VLRuntimeBitrateState){
        .generation = state->generation + 1,
        .active = launchBitrate > 0,
        .accepted = launchBitrate
    };
}

// A nonzero return asks the caller to start one request.
static inline int VLSubmitRuntimeBitrate(VLRuntimeBitrateState *state, int bitrate) {
    if (!state->active || bitrate <= 0) return 0;
    if (state->inFlight) {
        state->queued = bitrate == state->inFlight ? 0 : bitrate;
        return 0;
    }
    if (bitrate == state->accepted) return 0;
    state->inFlight = bitrate;
    ++state->generation;
    return bitrate;
}

static inline VLRuntimeBitrateCompletion VLCompleteRuntimeBitrate(
    VLRuntimeBitrateState *state, uint64_t generation, bool accepted
) {
    if (!state->active || !state->inFlight || generation != state->generation) {
        return (VLRuntimeBitrateCompletion){0};
    }
    // A transport failure can leave the host's last accepted value uncertain.
    state->accepted = accepted ? state->inFlight : 0;
    state->inFlight = 0;
    int queued = state->queued;
    state->queued = 0;
    int next = VLSubmitRuntimeBitrate(state, queued);
    return (VLRuntimeBitrateCompletion){
        .current = true,
        .nextBitrate = next,
        .showFailure = !accepted && !next
    };
}
