// Standalone on any C11 toolchain:
// cc -std=c11 -Wall -Wextra -Werror tests/runtime_bitrate_state_test.c -o runtime_bitrate_state_test
#include "../VoidLink/Network/RuntimeBitrateState.h"

#include <assert.h>
#include <stdio.h>

static void test_same_value_can_retry_after_failure(void) {
    VLRuntimeBitrateState state = {0};
    VLResetRuntimeBitrate(&state, 25000);
    assert(VLSubmitRuntimeBitrate(&state, 25000) == 0);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 10000);
    VLRuntimeBitrateCompletion failed = VLCompleteRuntimeBitrate(&state, state.generation, false);
    assert(failed.current && failed.showFailure && !failed.nextBitrate);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 10000);
    VLRuntimeBitrateCompletion succeeded = VLCompleteRuntimeBitrate(&state, state.generation, true);
    assert(succeeded.current && !succeeded.showFailure && !succeeded.nextBitrate);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 0);
}

static void test_send_only_the_latest_queued_change(void) {
    VLRuntimeBitrateState state = {0};
    VLResetRuntimeBitrate(&state, 25000);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 10000);
    uint64_t first = state.generation;
    assert(VLSubmitRuntimeBitrate(&state, 15000) == 0);
    assert(VLSubmitRuntimeBitrate(&state, 25000) == 0);
    VLRuntimeBitrateCompletion next = VLCompleteRuntimeBitrate(&state, first, false);
    assert(next.current && !next.showFailure && next.nextBitrate == 25000);
    assert(!VLCompleteRuntimeBitrate(&state, first, false).current);
    assert(state.inFlight == 25000);
    assert(VLCompleteRuntimeBitrate(&state, state.generation, true).current);
}

static void test_reselecting_in_flight_value_supersedes_queue(void) {
    VLRuntimeBitrateState state = {0};
    VLResetRuntimeBitrate(&state, 25000);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 10000);
    assert(VLSubmitRuntimeBitrate(&state, 15000) == 0);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 0);
    VLRuntimeBitrateCompletion completed = VLCompleteRuntimeBitrate(&state, state.generation, true);
    assert(completed.current && !completed.showFailure && completed.nextBitrate == 0);
    assert(state.accepted == 10000);
}

static void test_disconnect_and_reconnect_discard_old_work(void) {
    VLRuntimeBitrateState state = {0};
    VLResetRuntimeBitrate(&state, 25000);
    assert(VLSubmitRuntimeBitrate(&state, 10000) == 10000);
    uint64_t old = state.generation;
    assert(VLSubmitRuntimeBitrate(&state, 15000) == 0);
    VLResetRuntimeBitrate(&state, 0);
    assert(VLSubmitRuntimeBitrate(&state, 15000) == 0);
    assert(!VLCompleteRuntimeBitrate(&state, old, false).current);
    VLResetRuntimeBitrate(&state, 10000);
    assert(VLSubmitRuntimeBitrate(&state, 25000) == 25000);
    assert(!VLCompleteRuntimeBitrate(&state, old, true).current);
    assert(state.inFlight == 25000 && !state.queued);
    assert(VLCompleteRuntimeBitrate(&state, state.generation, true).current);
}

int main(void) {
    test_same_value_can_retry_after_failure();
    test_send_only_the_latest_queued_change();
    test_reselecting_in_flight_value_supersedes_queue();
    test_disconnect_and_reconnect_discard_old_work();
    puts("4 runtime bitrate state cases passed");
}
