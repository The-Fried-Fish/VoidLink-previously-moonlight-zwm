// Retained diagnostic methods, included inside Connection implementation.
// The startup call is commented out in normal builds.
#if !TARGET_OS_TV
- (void)startDiagnosticSampling {
    __weak Connection *weakSelf = self;
    _diagnosticTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
        dispatch_queue_create("com.voidlink.stream.diagnostics", DISPATCH_QUEUE_SERIAL));
    dispatch_source_set_timer(_diagnosticTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), 5 * NSEC_PER_SEC, 200 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_diagnosticTimer, ^{ [weakSelf recordDiagnosticSample]; });
    dispatch_resume(_diagnosticTimer);
}
#endif
#if !TARGET_OS_TV
- (void)recordDiagnosticSample {
    if (![initLock tryLock]) {
        [VLEasyTierStabilityLog recordEvent:@"SAMPLE_SKIPPED" details:@"reason=connection_transition"];
        return;
    }
    @try {
        if (!_diagnosticRunning) {
            [VLEasyTierStabilityLog recordEvent:@"VIDEO_SAMPLE" details:@"ready=false reason=connection_not_started"];
            return;
        }
        video_stats_t stats;
        if (![self getVideoStats:&stats]) {
            [VLEasyTierStabilityLog recordEvent:@"VIDEO_SAMPLE" details:@"ready=true stats_available=false"];
            return;
        }
        uint32_t rtt = 0, variance = 0;
        BOOL hasRtt = LiGetEstimatedRttInfo(&rtt, &variance);
        float interval = stats.endTime - stats.startTime;
        [VLEasyTierStabilityLog recordEvent:@"VIDEO_SAMPLE" details:[NSString stringWithFormat:
            @"window_s=%.3f sample_age_s=%.3f total_frames=%d received_frames=%d network_dropped_frames=%d network_frame_loss_pct=%.3f received_fps=%.2f decode_avg_ms=%.3f renderer_drops=%.0f rtt_available=%@ rtt_ms=%u rtt_variance_ms=%u pending_audio_ms=%d thermal=%ld low_power=%@",
            interval, MAX(0, CACurrentMediaTime() - stats.endTime), stats.totalFrames, stats.receivedFrames,
            stats.networkDroppedFrames, stats.totalFrames > 0 ? 100.0 * stats.networkDroppedFrames / stats.totalFrames : 0,
            interval > 0 ? stats.receivedFrames / interval : 0, stats.decodeMetrics.avg, stats.frameDropMetrics.total,
            hasRtt ? @"true" : @"false", rtt, variance, LiGetPendingAudioDuration(),
            (long)NSProcessInfo.processInfo.thermalState, NSProcessInfo.processInfo.lowPowerModeEnabled ? @"true" : @"false"]];
    } @finally { [initLock unlock]; }
}
#endif
