//
 // Connection.m
 // Moonlight
//
 // Created by Diego Waxemberg on 1/19/14.
 // Copyright (c) 2015 Moonlight Stream. All rights reserved.
//
 // Modified by True砖家 since 2025.9
 // Copyright © 2025 True砖家 on Bilibili. All rights reserved.
//

#import "Connection.h"
#import "Plot.h"
#import "Utils.h"
#import "AppDelegate.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "VoidLink-Swift.h"

#import <VideoToolbox/VideoToolbox.h>

#define SDL_MAIN_HANDLED
#import <SDL.h>

#include "Limelight.h"
#include "opus_multistream.h"
#include <stdatomic.h>
#include "VoidLink-Swift.h"

@implementation Connection {
    SERVER_INFORMATION _serverInfo;
    STREAM_CONFIGURATION _streamConfig;
    CONNECTION_LISTENER_CALLBACKS _clCallbacks;
    DECODER_RENDERER_CALLBACKS _drCallbacks;
    AUDIO_RENDERER_CALLBACKS _arCallbacks;
    char _hostString[256];
    char _appVersionString[32];
    char _gfeVersionString[32];
    char _rtspSessionUrl[128];
#if !TARGET_OS_TV
    USBStreamVideoChannel *_directUSBVideoChannel;
    NSString *_easyTierEndpoint;
    NSUUID *_etRecoveryActivity;
    NSString *_diagnosticSessionID;
    dispatch_source_t _diagnosticTimer;
    BOOL _diagnosticRunning; // Protected by initLock.
    FoundationClipboardSession *_clipboardSession;
#endif
#if TARGET_OS_TV
    BOOL _audioPlaybackTerminated;
#endif
}

static NSLock* initLock;
#if !TARGET_OS_TV
static FoundationClipboardSession *activeClipboardSession;

#if !TARGET_OS_TV
static unsigned short ETMapRemotePort(void* context, unsigned short port, int isTcp) {
    return [[EasyTierNetworkManager shared] mapPortForAddress:(__bridge NSString*)context remotePort:port tcp:isTcp != 0];
}
#endif

static void ClClipboardData(const unsigned char *data, int length) {
    @autoreleasepool {
        [activeClipboardSession receiveData:[NSData dataWithBytes:data length:(NSUInteger)length]];
    }
}
#endif
static OpusMSDecoder* opusDecoder;
static id<ConnectionCallbacks> _callbacks;
static int lastFrameNumber;
static int activeVideoFormat;
static video_stats_t currentVideoStats;
static video_stats_t lastVideoStats;
static NSLock* videoStatsLock;
static uint64_t lastRenderedInterpolatedFrameCount;

static SDL_AudioDeviceID audioDevice;
static OPUS_MULTISTREAM_CONFIGURATION audioConfig;
static void* audioBuffer;
static float volume = 1.0;
static int audioFrameSize;

static bool useSystemAudioEngine;
static bool audioSessionInterrupted;
static atomic_int audioBufferLimitMs = 80;
// Protected by the Connection class lock; reset on foreground/background events.
static BOOL hasTriggeredPlaybackRecovery;
static CFTimeInterval lastPlaybackRecoveryTime;
// Protected by playbackQueueLock; preserves muting until admission resumes.
static bool audioPlaybackBackpressure;
static AVAudioEngine *audioEngine;
static AVAudioPlayerNode *audioPlayerNode;
static AVAudioPCMBuffer *pcmBuffer;
static AVAudioFormat *audioFormat;
static NSObject *playbackQueueLock;
static uint64_t playbackGeneration;
static AVAudioFramePosition playbackQueuedFrames;
static uint64_t playbackDroppedBuffers;
static CFTimeInterval playbackBackpressureLastLogTime;
static CFTimeInterval playbackQueueLastLogTime;
static uint64_t playbackReportedDroppedBuffers;

static bool muteInBackground;
static bool fullColorRange;
static bool useDualSenseAuthoredPCM = false;

static VideoDecoderRenderer* renderer;

static BandwidthTracker *bwTracker;

int DrDecoderSetup(int videoFormat, int width, int height, int redrawRate, void* context, int drFlags)
{
    [renderer setupWithVideoFormat:videoFormat width:width height:height frameRate:redrawRate fullRange:fullColorRange];
    lastFrameNumber = 0;
    activeVideoFormat = videoFormat;
    Log(LOG_I, @"Active video format: 0x%x", activeVideoFormat);
    memset(&currentVideoStats, 0, sizeof(currentVideoStats));
    memset(&lastVideoStats, 0, sizeof(lastVideoStats));
    lastRenderedInterpolatedFrameCount = [renderer renderedInterpolatedFrameCount];
    bwTracker = [[BandwidthTracker alloc] initWithWindowSeconds:10 bucketIntervalMs:250];
    return 0;
}

void DrCleanup(void)
{
    [renderer cleanup];
    // Drop the static reference so the old renderer (and its decoder resources)
    // doesn't outlive the session; otherwise it stays alive until the next
    // Connection init overwrites it, which can interleave with a new session.
    renderer = nil;
}

-(BandwidthTracker *) getBwTracker
{
    return bwTracker;
}

-(BOOL) getVideoStats:(video_stats_t*)stats
{
    // We return lastVideoStats because it is a complete 1 second window
    [videoStatsLock lock];
    if (lastVideoStats.endTime != 0) {
        memcpy(stats, &lastVideoStats, sizeof(*stats));
        [videoStatsLock unlock];

        // Pull in the separately-collected renderer stats
        [renderer getAllStats:stats];

        return YES;
    }
    [videoStatsLock unlock];
    return NO;
}

-(NSString*) getActiveCodecName
{
    VideoDecoderOutputFormat output = renderer.decoderOutputFormat;
    // Before renderer setup (or during cleanup), preserve the negotiated fallback.
    if (output.bitDepth == 0) {
        output.bitDepth = (activeVideoFormat & VIDEO_FORMAT_MASK_10BIT) ? 10 : 8;
        output.yuv444 = (activeVideoFormat & VIDEO_FORMAT_MASK_YUV444) != 0;
    }

    NSString *codec;
    if (activeVideoFormat & VIDEO_FORMAT_MASK_H264) {
        codec = output.bitDepth == 10 ? @"H.264 10-bit" : @"H.264";
    } else if (activeVideoFormat & VIDEO_FORMAT_MASK_H265) {
        codec = output.bitDepth == 10 ? @"HEVC Main 10" : @"HEVC";
    } else if (activeVideoFormat & VIDEO_FORMAT_MASK_AV1) {
        codec = output.bitDepth == 10 ? @"AV1 10-bit" : @"AV1";
    } else {
        return @"UNKNOWN";
    }

    if (output.yuv444) {
        codec = [codec stringByAppendingString:@" YUV444"];
    }
    if (output.bitDepth == 10) {
        codec = [codec stringByAppendingString:LiGetCurrentHostDisplayHdrMode() ? @" HDR" : @" SDR"];
    }
    return codec;
}

int DrSubmitDecodeUnit(PDECODE_UNIT decodeUnit)
{
    int offset = 0;
    int ret;
    CFTimeInterval decodeStartTime = CACurrentMediaTime();

    unsigned char* data = (unsigned char*) malloc(decodeUnit->fullLength);
    if (data == NULL) {
        // A frame was lost due to OOM condition
        return DR_NEED_IDR;
    }
    
    CFTimeInterval now = CACurrentMediaTime();
    if (!lastFrameNumber) {
        currentVideoStats.startTime = now;
        lastFrameNumber = decodeUnit->frameNumber;
    }
    else {
        // Flip stats roughly every second
        if (now - currentVideoStats.startTime >= 1.0f) {
            currentVideoStats.endTime = now;
// #if !TARGET_OS_TV
            // if (currentVideoStats.networkDroppedFrames > 0) {
                // [VLEasyTierStabilityLog recordEvent:@"VIDEO_LOSS_WINDOW" details:[NSString stringWithFormat:
                    // @"window_s=%.3f total_frames=%d network_dropped_frames=%d network_frame_loss_pct=%.3f",
                    // now - currentVideoStats.startTime, currentVideoStats.totalFrames, currentVideoStats.networkDroppedFrames,
                    // currentVideoStats.totalFrames > 0 ? 100.0 * currentVideoStats.networkDroppedFrames / currentVideoStats.totalFrames : 0]];
            // }
// #endif
            uint64_t renderedInterpolatedFrameCount = [renderer renderedInterpolatedFrameCount];
            currentVideoStats.interpolatedFrames = (int)(renderedInterpolatedFrameCount - lastRenderedInterpolatedFrameCount);
            lastRenderedInterpolatedFrameCount = renderedInterpolatedFrameCount;
            
            [videoStatsLock lock];
            lastVideoStats = currentVideoStats;
            [videoStatsLock unlock];
            
            memset(&currentVideoStats, 0, sizeof(currentVideoStats));
            currentVideoStats.startTime = now;
        }
        
        // Any frame number greater than m_LastFrameNumber + 1 represents a dropped frame
        int droppedFrames = decodeUnit->frameNumber - (lastFrameNumber + 1);
        if (droppedFrames > 0) {
            currentVideoStats.networkDroppedFrames += droppedFrames;
            currentVideoStats.totalFrames += droppedFrames;

            Log(LOG_W, @"Network dropped %d frame(s): %d - %d", droppedFrames, lastFrameNumber + 1, decodeUnit->frameNumber - 1);
        }
        lastFrameNumber = decodeUnit->frameNumber;
    }
    
    if (decodeUnit->frameHostProcessingLatency != 0) {
        if (currentVideoStats.minHostProcessingLatency == 0 || decodeUnit->frameHostProcessingLatency < currentVideoStats.minHostProcessingLatency) {
            currentVideoStats.minHostProcessingLatency = decodeUnit->frameHostProcessingLatency;
        }
        
        if (decodeUnit->frameHostProcessingLatency > currentVideoStats.maxHostProcessingLatency) {
            currentVideoStats.maxHostProcessingLatency = decodeUnit->frameHostProcessingLatency;
        }
        
        currentVideoStats.framesWithHostProcessingLatency++;
        currentVideoStats.totalHostProcessingLatency += decodeUnit->frameHostProcessingLatency;
    }
    
    currentVideoStats.receivedFrames++;
    currentVideoStats.totalFrames++;

    [bwTracker addBytes:decodeUnit->fullLength];

    PLENTRY entry = decodeUnit->bufferList;
    while (entry != NULL) {
        // Submit parameter set NALUs directly since no copy is required by the decoder
        if (entry->bufferType != BUFFER_TYPE_PICDATA) {
            ret = [renderer submitDecodeBuffer:(unsigned char*)entry->data
                                        length:entry->length
                                    bufferType:entry->bufferType
                                    decodeUnit:decodeUnit
                               decodeStartTime:decodeStartTime];
            if (ret != DR_OK) {
                free(data);
                return ret;
            }
        }
        else {
            memcpy(&data[offset], entry->data, entry->length);
            offset += entry->length;
        }

        entry = entry->next;
    }

    // This function will take our picture data buffer
    return [renderer submitDecodeBuffer:data
                                 length:offset
                             bufferType:BUFFER_TYPE_PICDATA
                             decodeUnit:decodeUnit
                        decodeStartTime:decodeStartTime];
}

int ArInit(int audioConfiguration, POPUS_MULTISTREAM_CONFIGURATION opusConfig, void* context, int flags)
{
    int err;
    SDL_AudioSpec want, have;
    
    if (SDL_InitSubSystem(SDL_INIT_AUDIO) < 0) {
        Log(LOG_E, @"Failed to initialize audio subsystem: %s\n", SDL_GetError());
        return -1;
    }
        
    SDL_zero(want);
    want.freq = opusConfig->sampleRate;
    want.format = AUDIO_F32;
    want.channels = opusConfig->channelCount;
    want.samples = opusConfig->samplesPerFrame;

#if TARGET_OS_TV
    // A dormant SDL device still owns playback I/O and changes the shared session.
    // Only open it when it is the selected playback backend.
    if (!useSystemAudioEngine) {
#endif
    audioDevice = SDL_OpenAudioDevice(NULL, 0, &want, &have, 0);
    if (audioDevice == 0) {
        Log(LOG_E, @"Failed to open audio device: %s\n", SDL_GetError());
        ArCleanup();
        return -1;
    }
#if TARGET_OS_TV
    }
#endif
    
    audioConfig = *opusConfig;
    audioFrameSize = opusConfig->samplesPerFrame * sizeof(float) * opusConfig->channelCount;
    audioBuffer = SDL_malloc(audioFrameSize);
    if (audioBuffer == NULL) {
        Log(LOG_E, @"Failed to allocate audio frame buffer");
        ArCleanup();
        return -1;
    }
    
    opusDecoder = opus_multistream_decoder_create(opusConfig->sampleRate,
                                                  opusConfig->channelCount,
                                                  opusConfig->streams,
                                                  opusConfig->coupledStreams,
                                                  opusConfig->mapping,
                                                  &err);
    if (opusDecoder == NULL) {
        Log(LOG_E, @"Failed to create Opus decoder");
        ArCleanup();
        return -1;
    }
    
    // Start playback
#if TARGET_OS_TV
    if (audioDevice != 0)
#endif
    SDL_PauseAudioDevice(audioDevice, 0);
    
    // [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];

    // return 0;
    
    // System audio engine initialization
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* tempSettings = [dataMan getSettings];
    [Connection setAudioBufferLimitMs:tempSettings.audioBufferLimitMs.intValue];
#if TARGET_OS_TV
    AVAudioSession *session = [AVAudioSession sharedInstance];
    // NSLog(@"[TVAudio] before playback setup: category=%@, mode=%@, options=%lu, outputVolume=%.3f, inputAvailable=%d, inputs=%@, outputs=%@",
          // session.category, session.mode, (unsigned long)session.categoryOptions, session.outputVolume,
          // session.isInputAvailable, session.currentRoute.inputs, session.currentRoute.outputs);
    AVAudioSessionCategory category = AVAudioSessionCategoryPlayback;
    AVAudioSessionCategoryOptions options = 0;
    if (@available(tvOS 17.0, *)) {
        if (tempSettings.redirectMic && [MicHandler permissionGranted]) {
            // Continuity may not be paired yet. Keep desktop playback available
            // until MicHandler can activate the connected phone's input.
            if (!tempSettings.useBuiltinMic || session.isInputAvailable) {
                category = AVAudioSessionCategoryPlayAndRecord;
                options = (tempSettings.useBuiltinMic ? AVAudioSessionCategoryOptionAllowBluetoothA2DP : AVAudioSessionCategoryOptionAllowBluetoothHFP)
                        | AVAudioSessionCategoryOptionMixWithOthers;
            }
        }
    }
    NSError *sessionError = nil;
    [session setCategory:category mode:AVAudioSessionModeDefault options:options error:&sessionError];
    if (sessionError != nil) {
        Log(LOG_W, @"[TVMic] audio session category failed; keeping playback until input is ready: %@", sessionError);
        sessionError = nil;
        [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:&sessionError];
        if (sessionError != nil) Log(LOG_W, @"[TVMic] playback fallback failed: %@", sessionError);
    }
    sessionError = nil;
    [session setActive:YES error:&sessionError];
    if (sessionError != nil) Log(LOG_W, @"[TVMic] audio session activation failed: %@", sessionError);
#else
    // Playback already supports A2DP. Explicit Bluetooth options apply only to recording.
    AVAudioSessionCategoryOptions bluetoothAudioOption = tempSettings.redirectMic
        ? (tempSettings.useBuiltinMic ? AVAudioSessionCategoryOptionAllowBluetoothA2DP : AVAudioSessionCategoryOptionAllowBluetooth)
        : 0;
    AVAudioSessionCategoryOptions volumeMixOption = tempSettings.duckOtherApps ? AVAudioSessionCategoryOptionDuckOthers : AVAudioSessionCategoryOptionMixWithOthers;
    // With microphone redirection, default to the loudspeaker instead of the receiver.
    // External headphone/Bluetooth routes still take precedence.
    AVAudioSessionCategoryOptions speakerOption = tempSettings.redirectMic ? AVAudioSessionCategoryOptionDefaultToSpeaker : 0;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:tempSettings.redirectMic ? AVAudioSessionCategoryPlayAndRecord : AVAudioSessionCategoryPlayback
                    mode:AVAudioSessionModeDefault
                 options:volumeMixOption|bluetoothAudioOption|speakerOption
                   error:nil];
    if(tempSettings.redirectMic) if(@available(iOS 13.0, *)) [session setAllowHapticsAndSystemSoundsDuringRecording:YES error:nil];
    [session setActive:YES error:nil];
#endif
    audioSessionInterrupted = false;

    AudioEngineInit(audioConfig.sampleRate, audioConfig.channelCount);
#if TARGET_OS_TV
    NSLog(@"[TVMic] playback ready: systemEngine=%d, category=%@, options=%lu, inputs=%@", useSystemAudioEngine, session.category, (unsigned long)session.categoryOptions, session.currentRoute.inputs);
#endif

    return 0;
}

void ArCleanup(void)
{
    @synchronized (playbackQueueLock) {
        playbackGeneration++;
        audioPlaybackBackpressure = false;
    }
    if (opusDecoder != NULL) {
        opus_multistream_decoder_destroy(opusDecoder);
        opusDecoder = NULL;
    }
    
    if (audioDevice != 0) {
        SDL_CloseAudioDevice(audioDevice);
        audioDevice = 0;
    }
    
    if (audioBuffer != NULL) {
        SDL_free(audioBuffer);
        audioBuffer = NULL;
    }
    
    SDL_QuitSubSystem(SDL_INIT_AUDIO);
}

+ (void)setVolume:(float)linearVolume{
    if (linearVolume <= 0.0f) linearVolume = 0.0f;
    if (linearVolume >= 1.0f) linearVolume = 1.0f;
    CGFloat exponent = 2.5;
    volume = powf(linearVolume, exponent);
}

+ (void)setAudioBufferLimitMs:(int)milliseconds {
    atomic_store_explicit(&audioBufferLimitMs, MIN(300, MAX(35, milliseconds)), memory_order_relaxed);
}

+ (void)setMuteInBackground:(bool)mute {
    muteInBackground = mute;
}

+ (void)setUseSystemAudioEngine:(bool)useSysAudioEngine{
    useSystemAudioEngine = useSysAudioEngine;
}

+ (bool)useDualSenseAuthoredPCM {
    return useDualSenseAuthoredPCM;
}

+ (void)setuseDualSenseAuthoredPCM:(bool)use {
    useDualSenseAuthoredPCM = use;
}

static void ResetPlaybackQueue(void) {
    static dispatch_once_t queueLockOnce;
    dispatch_once(&queueLockOnce, ^{ playbackQueueLock = [[NSObject alloc] init]; });
    @synchronized (playbackQueueLock) {
        playbackGeneration++;
        audioPlaybackBackpressure = false;
        playbackQueuedFrames = 0;
        playbackDroppedBuffers = 0;
        playbackBackpressureLastLogTime = 0;
        playbackQueueLastLogTime = 0;
        playbackReportedDroppedBuffers = 0;
    }
}

void AudioEngineInit(int sampleRate, int channelCount) {
    ResetPlaybackQueue();
    
    audioEngine = [[AVAudioEngine alloc] init];
    audioPlayerNode = [[AVAudioPlayerNode alloc] init];
    
    [audioEngine attachNode:audioPlayerNode];
        
    AVAudioChannelLayout *layout;
    
    switch (channelCount) {
        case 2:
        default:
            audioFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                           sampleRate:sampleRate
                                                             channels:channelCount
                                                          interleaved:NO];
            break;
        case 6:
            layout =
                [[AVAudioChannelLayout alloc] initWithLayoutTag:kAudioChannelLayoutTag_MPEG_5_1_A];
            audioFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                           sampleRate:sampleRate
                                                          interleaved:NO
                                                        channelLayout:layout];
            break;
        case 8:
            layout =
                [[AVAudioChannelLayout alloc] initWithLayoutTag:kAudioChannelLayoutTag_MPEG_7_1_A];
            audioFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                           sampleRate:sampleRate
                                                          interleaved:NO
                                                        channelLayout:layout];
            break;
    }
    
    if(!audioFormat) return;
    
    AVAudioFormat *mixerFormat = [audioEngine.mainMixerNode outputFormatForBus:0];
    AVAudioFormat *outputFormat = [audioEngine.outputNode inputFormatForBus:0];
    NSLog(@"Mixer: %dch, Output: %dch",
          (int)mixerFormat.channelCount,
          (int)outputFormat.channelCount);
    
    [audioEngine connect:audioPlayerNode to:audioEngine.mainMixerNode format:audioFormat];
    
    NSError *err = nil;
    if (![audioEngine startAndReturnError:&err]) {
        NSLog(@"AudioEngine start error: %@", err);
    }
    
    [audioPlayerNode play];
}

+ (void)logSysAudioPlaybackLatency {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    double queuedMs;
    uint64_t dropped;
    @synchronized (playbackQueueLock) {
        queuedMs = audioConfig.sampleRate > 0 ? 1000.0 * playbackQueuedFrames / audioConfig.sampleRate : 0;
        dropped = playbackDroppedBuffers;
    }
    /* NSLog(@"[AudioPlayback] latency: actualIO=%.4f, sessionOutput=%.4f, player=%.4f, outputNode=%.4f, outputRate=%.0f, queuedMs=%.1f, dropped=%llu",
          session.IOBufferDuration, session.outputLatency, audioPlayerNode.outputPresentationLatency,
          audioEngine.outputNode.presentationLatency, [audioEngine.outputNode inputFormatForBus:0].sampleRate,
          queuedMs, (unsigned long long)dropped); */
// #if TARGET_OS_TV
    // NSLog(@"[TVAudio] playback state: category=%@, mode=%@, options=%lu, outputVolume=%.3f, softwareVolume=%.3f, playerVolume=%.3f, mixerVolume=%.3f, running=%d, playing=%d, inputs=%@, outputs=%@",
          // session.category, session.mode, (unsigned long)session.categoryOptions, session.outputVolume,
          // volume, audioPlayerNode.volume, audioEngine.mainMixerNode.outputVolume, audioEngine.isRunning,
          // audioPlayerNode.isPlaying, session.currentRoute.inputs, session.currentRoute.outputs);
// #endif
}

#if TARGET_OS_TV
+ (BOOL)resumeSysAudioPlaybackBeforeMicWithError:(NSError **)error {
    if (!useSystemAudioEngine) return YES;
    if (!audioEngine || !audioPlayerNode || audioBuffer == NULL || audioSessionInterrupted) {
        if (error) *error = [NSError errorWithDomain:@"TVAudio" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Playback is not ready for microphone startup"}];
        return NO;
    }
    if (audioEngine.isRunning && audioPlayerNode.isPlaying) return YES;

    // Run on the same main queue as tvOS route recovery. Restore playback before
    // enabling VPIO, without resetting the session or notifying the microphone.
    audioSessionInterrupted = true;
    [audioPlayerNode stop];
    ResetPlaybackQueue();
    BOOL started = audioEngine.isRunning || [audioEngine startAndReturnError:error];
    if (started) [audioPlayerNode play];
    audioSessionInterrupted = false;
    // NSLog(@"[TVAudio] playback before mic: started=%d, running=%d, playing=%d, mode=%@",
          // started, audioEngine.isRunning, audioPlayerNode.isPlaying, [AVAudioSession sharedInstance].mode);
    return started;
}
#endif

+ (void)resetSysAudioPlaybackCooldown {
    @synchronized ([Connection class]) {
        hasTriggeredPlaybackRecovery = NO;
        lastPlaybackRecoveryTime = 0;
    }
}

// Shared by explicit engine resets and the start of a backpressure episode.
// Do not reset this timestamp when the engine or playback queue is rebuilt.
static BOOL TryBeginPlaybackRecovery(void) {
    @synchronized ([Connection class]) {
        CFTimeInterval now = CACurrentMediaTime();
        if (hasTriggeredPlaybackRecovery && now - lastPlaybackRecoveryTime <= 20.0) return NO;
        hasTriggeredPlaybackRecovery = YES;
        lastPlaybackRecoveryTime = now;
        return YES;
    }
}

+ (void)resetSysAudioPlayback {
    if (!TryBeginPlaybackRecovery()) return;
    audioSessionInterrupted = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0),
                   dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"VoidLinkAudioPlaybackWillReset" object:nil];
        @try {
            if (audioPlayerNode) {
                [audioPlayerNode stop];
            }

            if (audioEngine) {
                [audioEngine stop];
                [audioEngine reset];

                if (audioPlayerNode) {
                    [audioEngine disconnectNodeInput:audioPlayerNode];
                    [audioEngine disconnectNodeOutput:audioPlayerNode];
                    [audioEngine detachNode:audioPlayerNode];
                }
            }

            audioEngine = nil;
            audioPlayerNode = nil;

            AudioEngineInit(audioConfig.sampleRate, audioConfig.channelCount);
        }
        @catch (NSException *exception) {
            NSLog(@"resetSysAudioPlayback failed: %@, reason: %@",
                  exception.name,
                  exception.reason);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            audioSessionInterrupted = false;
            [[NSNotificationCenter defaultCenter] postNotificationName:@"VoidLinkAudioPlaybackDidReset" object:nil];
        });
    });
}


void ArDecodeAndPlaySample(char* sampleData, int sampleLength)
{
    if(appDidEnterBackgroundWithoutPip && muteInBackground) return;
    
    int decodeLen;
    
    // Don't queue if there's already more than 30 ms of audio data waiting
    // in Moonlight's audio queue.
    if (LiGetPendingAudioDuration() > 30) {
        return;
    }

    decodeLen = opus_multistream_decode_float(opusDecoder,
                                              (unsigned char*)sampleData,
                                              sampleLength,
                                              (float*)audioBuffer,
                                              audioConfig.samplesPerFrame,
                                              0);
    
    if (decodeLen > 0) {
        // Provide backpressure on the queue to ensure too many frames don't build up
        // in SDL's audio queue.
        
        float* fbuf = (float*)audioBuffer;
        
        if(useSystemAudioEngine){
            // 创建 AVAudioPCMBuffer
            AVAudioFrameCount frameCount = decodeLen;
            AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:audioFormat frameCapacity:frameCount];
            buffer.frameLength = frameCount;
            
            // 拷贝数据到 buffer
            for (int ch = 0; ch < audioConfig.channelCount; ch++) {
                float *dst = buffer.floatChannelData[ch];
                for (int i = 0; i < decodeLen; i++) {
                    dst[i] = fbuf[i * audioConfig.channelCount + ch] * (audioPlaybackBackpressure ? 0 : volume); // 非交错数据
                }
            }
            // 播放
            if(!audioSessionInterrupted) {
                // Network backpressure does not cover buffers already submitted to
                // AVAudioPlayerNode. Bound them during stalls and route changes.
                AVAudioPlayerNode *player = audioPlayerNode;
                uint64_t generation;
                double queuedMsToLog = -1;
                @synchronized (playbackQueueLock) {
                    double foregroundLimitSeconds = atomic_load_explicit(&audioBufferLimitMs, memory_order_relaxed) / 1000.0;
                    AVAudioFramePosition triggerLimit = MAX(frameCount, audioConfig.sampleRate * (PublicUtils.appDidEnterBackground ? 100.0 : foregroundLimitSeconds));
                    // Drain an active episode to 25 ms including the next buffer.
                    // Permit one oversized buffer so playback cannot remain blocked.
                    AVAudioFramePosition resumeLimit = MIN(triggerLimit, MAX(frameCount, audioConfig.sampleRate * 0.025));
                    AVAudioFramePosition limit = audioPlaybackBackpressure ? resumeLimit : triggerLimit;
                    // Only the start of a new episode consumes the cooldown interval.
                    if (playbackQueuedFrames + frameCount > limit &&
                        (audioPlaybackBackpressure || TryBeginPlaybackRecovery())) {
                        audioPlaybackBackpressure = true;
                        playbackDroppedBuffers++;
                        CFTimeInterval now = CACurrentMediaTime();
                        // Log the first rejection immediately, then at most once per second.
                        if (playbackReportedDroppedBuffers == 0 || now - playbackBackpressureLastLogTime >= 1.0) {
                            // double msPerFrame = 1000.0 / audioConfig.sampleRate;
                            /* NSLog(@"[AudioPlayback] backpressure: queuedMs=%.1f, incomingMs=%.1f, limitMs=%.1f, droppedSinceLastLog=%llu, droppedTotal=%llu",
                                  playbackQueuedFrames * msPerFrame, frameCount * msPerFrame, limit * msPerFrame,
                                  (unsigned long long)(playbackDroppedBuffers - playbackReportedDroppedBuffers),
                                  (unsigned long long)playbackDroppedBuffers); */
                            playbackBackpressureLastLogTime = now;
                            playbackReportedDroppedBuffers = playbackDroppedBuffers;
                        }
                        return;
                    }
                    audioPlaybackBackpressure = false;
                    generation = playbackGeneration;
                    playbackQueuedFrames += frameCount;
                    /* CFTimeInterval now = CACurrentMediaTime();
                    if (now - playbackQueueLastLogTime >= 1.0) {
                        // Snapshot includes the buffer being submitted below.
                        queuedMsToLog = 1000.0 * playbackQueuedFrames / audioConfig.sampleRate;
                        playbackQueueLastLogTime = now;
                    } */
                }
                [player scheduleBuffer:buffer completionCallbackType:AVAudioPlayerNodeCompletionDataRendered completionHandler:^(AVAudioPlayerNodeCompletionCallbackType callbackType) {
                    @synchronized (playbackQueueLock) {
                        if (generation == playbackGeneration) {
                            playbackQueuedFrames = MAX(0, playbackQueuedFrames - frameCount);
                        }
                    }
                }];
                if (queuedMsToLog >= 0) {
                    // NSLog(@"[AudioPlayback] queue: queuedMs=%.1f", queuedMsToLog);
                }
            }
        }
        
        else{
            if(volume != 1.0){
                int totalSamples = decodeLen * audioConfig.channelCount;
                for (int i = 0; i < totalSamples; i++) {
                    fbuf[i] *= volume;
                }
            }
            
            while (SDL_GetQueuedAudioSize(audioDevice) / audioFrameSize > 10) {
                [NSThread sleepForTimeInterval:0.001f];
            }
            
            if (SDL_QueueAudio(audioDevice,
                               audioBuffer,
                               sizeof(float) * decodeLen * audioConfig.channelCount) < 0) {
                Log(LOG_E, @"Failed to queue audio sample: %s\n", SDL_GetError());
            }
        }
        
    }
}

void ClStageStarting(int stage)
{
#if !TARGET_OS_TV
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"STAGE_BEGIN" details:[NSString stringWithFormat:@"stage=%s id=%d", LiGetStageName(stage), stage]] */;
#endif
    [_callbacks stageStarting:LiGetStageName(stage)];
}

void ClStageComplete(int stage)
{
#if !TARGET_OS_TV
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"STAGE_COMPLETE" details:[NSString stringWithFormat:@"stage=%s id=%d", LiGetStageName(stage), stage]] */;
#endif
    [_callbacks stageComplete:LiGetStageName(stage)];
}

void ClStageFailed(int stage, int errorCode)
{
#if !TARGET_OS_TV
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"STAGE_FAILED" details:[NSString stringWithFormat:@"stage=%s error=%d ports=%u", LiGetStageName(stage), errorCode, LiGetPortFlagsFromStage(stage)]] */;
#endif
    [_callbacks stageFailed:LiGetStageName(stage) withError:errorCode portTestFlags:LiGetPortFlagsFromStage(stage)];
}

void ClConnectionStarted(void)
{
#if !TARGET_OS_TV
    [activeClipboardSession start];
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"CONNECTED" details:@"source=moonlight"] */;

#endif
    [_callbacks connectionStarted];
}

void ClConnectionTerminated(int errorCode)
{
#if !TARGET_OS_TV
    // Queue clipboard/UI cleanup without delaying the stream's termination callback.
    [activeClipboardSession stopWithCompletion:nil];
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"TERMINATED" details:[NSString stringWithFormat:@"error=%d auto_resume=false", errorCode]] */;

#endif
    [_callbacks connectionTerminated: errorCode];
}

void ClLogMessage(const char* format, ...)
{
    va_list va;
    va_start(va, format);
// #if !TARGET_OS_TV
    // if (strstr(format, "first video packet") || strstr(format, "first audio packet") ||
        // strstr(format, "Terminating connection") || strstr(format, "No video traffic")) {
        // va_list copy;
        // va_copy(copy, va);
        // NSString *message = [[NSString alloc] initWithFormat:[NSString stringWithUTF8String:format] arguments:copy];
        // va_end(copy);
        // [VLEasyTierStabilityLog recordEvent:@"TRANSPORT_MESSAGE" details:message];
    // }
// #endif
    vfprintf(stderr, format, va);
    va_end(va);
}

void ClRumble(unsigned short controllerNumber, unsigned short lowFreqMotor, unsigned short highFreqMotor)
{
    [_callbacks rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

void ClConnectionStatusUpdate(int status)
{
#if !TARGET_OS_TV
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"QUALITY_CHANGE" details:[NSString stringWithFormat:@"status=%d quality=%@ source=moonlight_frame_loss_signal", status, status == CONN_STATUS_POOR ? @"poor" : @"okay"]] */;
#endif
    [_callbacks connectionStatusUpdate:status];
}

void ClSetHdrMode(bool enabled)
{
    [renderer setHdrMode:enabled];
    [_callbacks setHdrMode:enabled];
}

void ClRumbleTriggers(uint16_t controllerNumber, uint16_t leftTriggerMotor, uint16_t rightTriggerMotor)
{
    [_callbacks rumbleTriggers:controllerNumber leftTrigger:leftTriggerMotor rightTrigger:rightTriggerMotor];
}

void ClSetMotionEventState(uint16_t controllerNumber, uint8_t motionType, uint16_t reportRateHz)
{
    [_callbacks setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

void ClSetControllerLED(uint16_t controllerNumber, uint8_t r, uint8_t g, uint8_t b)
{
    [_callbacks setControllerLed:controllerNumber r:r g:g b:b];
}

void ClSetAdaptiveTriggers(uint16_t controllerNumber, uint8_t eventFlags,
                           uint8_t typeLeft, uint8_t typeRight,
                           uint8_t* left, uint8_t* right)
{
    [_callbacks setAdaptiveTriggers:controllerNumber
                         eventFlags:eventFlags
                           typeLeft:typeLeft
                          typeRight:typeRight
                               left:left
                              right:right];
}

void ClDs5HapticsPcm(const LI_DS5_HAPTICS_PCM_FRAME* frame)
{
    if (frame == NULL || frame->pcmData == NULL) {
        return;
    }

    // common-c owns pcmData only for this callback, so copy before returning.
    NSData* pcmData = [NSData dataWithBytes:frame->pcmData length:frame->pcmDataLength];
    [ControllerUtil enqueueDualSenseHapticsPCMWithControllerNumber:frame->controllerNumber
                                                             flags:frame->flags
                                                    sequenceNumber:frame->sequenceNumber
                                                presentationTimeUs:frame->presentationTimeUs
                                                        frameCount:frame->frameCount
                                                           pcmData:pcmData];
}

void ClDs5HapticsIrV2(const LI_DS5_HAPTICS_IR_FRAME_V2* frame)
{
    if (frame == NULL) {
        return;
    }

    [ControllerUtil enqueueDualSenseHapticsIRV2WithControllerNumber:frame->controllerNumber
                                                              flags:frame->flags
                                               sourceSequenceNumber:frame->sourceSequenceNumber
                                                        timestampUs:frame->timestampUs
                                                   sourceFrameCount:frame->sourceFrameCount
                                                            leftRms:frame->lanes[0].rmsAmplitude
                                                           leftPeak:frame->lanes[0].peakAmplitude
                                                      leftTransient:frame->lanes[0].transientStrength
                                                       leftLowRatio:frame->lanes[0].lowBandRatio
                                                    leftZeroCrossHz:frame->lanes[0].zeroCrossingRateHz
                                                           rightRms:frame->lanes[1].rmsAmplitude
                                                          rightPeak:frame->lanes[1].peakAmplitude
                                                     rightTransient:frame->lanes[1].transientStrength
                                                      rightLowRatio:frame->lanes[1].lowBandRatio
                                                   rightZeroCrossHz:frame->lanes[1].zeroCrossingRateHz
                                                    laneCorrelation:frame->laneCorrelation];
}

-(void) terminate
{
#if !TARGET_OS_TV
    if (_diagnosticTimer) { dispatch_source_cancel(_diagnosticTimer); _diagnosticTimer = nil; }
    /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"CLEANUP_BEGIN" details:@"waiting_for=LiStopConnection"] */;
#endif
#if TARGET_OS_TV
    _audioPlaybackTerminated = YES;
#endif
    // Interrupt any action blocking LiStartConnection(). This is
    // thread-safe and done outside initLock on purpose, since we
    // won't be able to acquire it if LiStartConnection is in
    // progress.
    LiInterruptConnection();
#if !TARGET_OS_TV
    if (_directUSBVideoChannel) {
        [self cancel];
    }
#endif
    @synchronized (playbackQueueLock) {
        // Invalidate completions belonging to the terminated connection.
        playbackGeneration++;
    }
    [audioPlayerNode stop];
    [audioEngine stop];
    [ControllerUtil stopAllDualSenseHaptics];
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    // We dispatch this async to get out because this can be invoked
    // on a thread inside common and we don't want to deadlock. It also avoids
    // blocking on the caller's thread waiting to acquire initLock.
    dispatch_block_t finishNativeTeardown = ^{
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            [initLock lock];
#if !TARGET_OS_TV
            self->_diagnosticRunning = NO;
#endif
            LiStopConnection();
#if !TARGET_OS_TV
            // The read callback borrows its Swift context until common-c joins the receive thread.
            [self->_directUSBVideoChannel close];
            [[EasyTierNetworkManager shared] endCriticalActivity:self->_etRecoveryActivity];
            self->_etRecoveryActivity = nil;
            /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"CLEANUP_COMPLETE" details:@"source=LiStopConnection"] */;
            /* Diagnostics disabled: [VLEasyTierStabilityLog endSession:self->_diagnosticSessionID reason:@"connection_cleanup_complete"] */;
#endif
            [initLock unlock];
        });
    };
#if !TARGET_OS_TV
    if (_clipboardSession) {
        // Run cleanup on main without blocking this callback thread. Only
        // schedule common-c destruction once clipboard senders have stopped.
        [_clipboardSession stopWithCompletion:finishNativeTeardown];
    } else {
        finishNativeTeardown();
    }
#else
    finishNativeTeardown();
#endif
}

#if TARGET_OS_TV
- (void)handlePlaybackConfigurationChange:(NSNotification *)notification {
    AVAudioEngine *changedEngine = audioEngine;
    if ([notification.name isEqualToString:AVAudioEngineConfigurationChangeNotification]
        && notification.object != changedEngine) return;
    __weak Connection *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        Connection *self = weakSelf;
        if (!self || self->_audioPlaybackTerminated || !useSystemAudioEngine || audioSessionInterrupted
            || !changedEngine || changedEngine != audioEngine) return;
        if (audioEngine.isRunning && audioPlayerNode.isPlaying) return;
        // A device/rate change stops the engine and invalidates scheduled buffers.
        // Restart this graph without resetting the independently running microphone.
        audioSessionInterrupted = true;
        [audioPlayerNode stop];
        ResetPlaybackQueue();
        NSError *error = nil;
        BOOL started = audioEngine.isRunning || [audioEngine startAndReturnError:&error];
        if (started) [audioPlayerNode play];
        audioSessionInterrupted = false;
        // NSLog(@"[AudioPlayback] route recovery: started=%d, error=%@, outputs=%@", started, error,
              // [AVAudioSession sharedInstance].currentRoute.outputs);
        if (!started) {
            NSLog(@"[AudioPlayback] route recovery failed: error=%@, outputs=%@", error,
                  [AVAudioSession sharedInstance].currentRoute.outputs);
        }
    });
}
#endif

- (void)handleAudioSessionInterruption:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    AVAudioSessionInterruptionType type =
        [info[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    
    switch (type) {
        case AVAudioSessionInterruptionTypeBegan:
            audioSessionInterrupted = true;
            [audioPlayerNode stop];
            [audioEngine stop];
            break;
        case AVAudioSessionInterruptionTypeEnded:
            AudioEngineInit(audioConfig.sampleRate, audioConfig.channelCount);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.5*NSEC_PER_SEC), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                audioSessionInterrupted = false;
            });
        default:
            break;
    }
}

-(id) initWithConfig:(StreamConfiguration*)config renderer:(VideoDecoderRenderer*)myRenderer connectionCallbacks:(id<ConnectionCallbacks>)callbacks
{
    self = [super init];
#if !TARGET_OS_TV
    _directUSBVideoChannel = config.directUSBVideoChannel;
    // _diagnosticSessionID = [config.diagnosticSessionID copy];
    _etRecoveryActivity = [[EasyTierNetworkManager shared] beginCriticalActivity:@"stream_connection"];
    _clipboardSession = [[FoundationClipboardSession alloc] initWithConfig:config];
#endif

    // Use a lock to ensure that only one thread is initializing
    // or deinitializing a connection at a time.
    if (initLock == nil) {
        initLock = [[NSLock alloc] init];
    }
    
    if (videoStatsLock == nil) {
        videoStatsLock = [[NSLock alloc] init];
    }
    
    NSString *rawAddress = [Utils addressPortStringToAddress:config.host];
    strncpy(_hostString,
            [rawAddress cStringUsingEncoding:NSUTF8StringEncoding],
            sizeof(_hostString) - 1);
    strncpy(_appVersionString,
            [config.appVersion cStringUsingEncoding:NSUTF8StringEncoding],
            sizeof(_appVersionString) - 1);
    if (config.gfeVersion != nil) {
        strncpy(_gfeVersionString,
                [config.gfeVersion cStringUsingEncoding:NSUTF8StringEncoding],
                sizeof(_gfeVersionString) - 1);
    }
    if (config.rtspSessionUrl != nil) {
        strncpy(_rtspSessionUrl,
                [config.rtspSessionUrl cStringUsingEncoding:NSUTF8StringEncoding],
                sizeof(_rtspSessionUrl) - 1);
    }

    LiInitializeServerInformation(&_serverInfo);
    _serverInfo.address = _hostString;
    _serverInfo.serverInfoAppVersion = _appVersionString;
    if (config.gfeVersion != nil) {
        _serverInfo.serverInfoGfeVersion = _gfeVersionString;
    }
    if (config.rtspSessionUrl != nil) {
        _serverInfo.rtspSessionUrl = _rtspSessionUrl;
    }
    _serverInfo.serverCodecModeSupport = config.serverCodecModeSupport;

    renderer = myRenderer;
    _callbacks = callbacks;

    LiInitializeStreamConfiguration(&_streamConfig);
    _streamConfig.colorSpace = COLORSPACE_REC_709;
    _streamConfig.colorRange = config.fullColorRange ? 1 : 0;
    fullColorRange = config.fullColorRange;
    _streamConfig.width = config.width;
    _streamConfig.height = config.height;
    _streamConfig.fps = config.frameRate;
    _streamConfig.bitrate = config.bitRate;
    _streamConfig.supportedVideoFormats = config.supportedVideoFormats;
    _streamConfig.audioConfiguration = config.audioConfiguration;
    // Negotiate the channel for in-session push-to-talk; local capture remains opt-in.
    _streamConfig.redirectMic = true;
    [Connection setVolume:config.localVolume];
    
    // Since we require iOS 12 or above, we're guaranteed to be running
    // on a 64-bit device with ARMv8 crypto instructions, so we don't
    // need to check for that here.
    _streamConfig.encryptionFlags = ENCFLG_ALL;
    
#if !TARGET_OS_TV
    if (config.easyTierEndpoint.length) {
        _easyTierEndpoint = [config.easyTierEndpoint copy];
        _streamConfig.mapRemotePort = ETMapRemotePort;
        _streamConfig.portMappingContext = (__bridge void*)_easyTierEndpoint;
        _streamConfig.streamingRemotely = STREAM_CFG_REMOTE;
        _streamConfig.packetSize = 1024;
        /* Diagnostics disabled: [VLEasyTierStabilityLog recordEvent:@"TRANSPORT" details:[NSString stringWithFormat:@"uuid=%@ endpoint=%@ packet_size=%d bitrate_kbps=%d", config.hostUUID, _easyTierEndpoint, _streamConfig.packetSize, _streamConfig.bitrate]] */;
    }
    else
#endif
    if (config.usesUSBStreamTunnel) {
        _streamConfig.streamingRemotely = STREAM_CFG_LOCAL;
        _streamConfig.packetSize = 1392;
    }
    else if ([Utils isActiveNetworkVPN]) {
        // Force remote streaming mode when a VPN is connected
        _streamConfig.streamingRemotely = STREAM_CFG_REMOTE;
        _streamConfig.packetSize = 1024;
    }
    else {
        // Detect remote streaming automatically based on the IP address of the target
        _streamConfig.streamingRemotely = STREAM_CFG_AUTO;
        _streamConfig.packetSize = 1392;
    }

    memcpy(_streamConfig.remoteInputAesKey, [config.riKey bytes], [config.riKey length]);
    memset(_streamConfig.remoteInputAesIv, 0, 16);
    int riKeyId = htonl(config.riKeyId);
    memcpy(_streamConfig.remoteInputAesIv, &riKeyId, sizeof(riKeyId));

    LiInitializeVideoCallbacks(&_drCallbacks);
    _drCallbacks.setup = DrDecoderSetup;
    _drCallbacks.cleanup = DrCleanup;
    // Use pull renderer for legacy and off frame pacing, direct submit for queue-based frame pacing
    DataManager* dataMan = [[DataManager alloc] init];
    FramePacingMode framePacingMode = [[dataMan getSettings].framePacingMode integerValue];
    if (framePacingMode == FramePacingModeLegacy || framePacingMode == FramePacingModeOff) {
        _drCallbacks.capabilities = CAPABILITY_PULL_RENDERER |
                                    CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC |
                                    CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1;
        _drCallbacks.submitDecodeUnit = NULL;
    } else {
        _drCallbacks.capabilities = CAPABILITY_DIRECT_SUBMIT |
                                    CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC |
                                    CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1;
        _drCallbacks.submitDecodeUnit = DrSubmitDecodeUnit;
    }

    LiInitializeAudioCallbacks(&_arCallbacks);
    _arCallbacks.init = ArInit;
    _arCallbacks.cleanup = ArCleanup;
    _arCallbacks.decodeAndPlaySample = ArDecodeAndPlaySample;
    _arCallbacks.capabilities = CAPABILITY_SUPPORTS_ARBITRARY_AUDIO_DURATION;

    LiInitializeConnectionCallbacks(&_clCallbacks);
    _clCallbacks.stageStarting = ClStageStarting;
    _clCallbacks.stageComplete = ClStageComplete;
    _clCallbacks.stageFailed = ClStageFailed;
    _clCallbacks.connectionStarted = ClConnectionStarted;
#if !TARGET_OS_TV
    _clCallbacks.clipboardData = ClClipboardData;
#endif
    _clCallbacks.connectionTerminated = ClConnectionTerminated;
#ifdef DEBUG
    _clCallbacks.logMessage = ClLogMessage;
#endif
    _clCallbacks.rumble = ClRumble;
    _clCallbacks.connectionStatusUpdate = ClConnectionStatusUpdate;
    _clCallbacks.setHdrMode = ClSetHdrMode;
    _clCallbacks.rumbleTriggers = ClRumbleTriggers;
    _clCallbacks.setMotionEventState = ClSetMotionEventState;
    _clCallbacks.setControllerLED = ClSetControllerLED;
    _clCallbacks.setAdaptiveTriggers = ClSetAdaptiveTriggers;
    useDualSenseAuthoredPCM = (config.emulatedControllerType == ControllerEmulationPsEnhancedHaptic
                               && ControllerUtil.hasDualSenseController) || config.hapticEngine == HapticEnginePreferenceRumbleDevice;
    if (useDualSenseAuthoredPCM) {
        _clCallbacks.ds5HapticsPcm = ClDs5HapticsPcm;
        // _clCallbacks.ds5HapticsIrV2 = ClDs5HapticsIrV2;
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
           selector:@selector(handleAudioSessionInterruption:)
               name:AVAudioSessionInterruptionNotification
             object:nil];
#if TARGET_OS_TV
    for (NSNotificationName name in @[AVAudioEngineConfigurationChangeNotification, AVAudioSessionRouteChangeNotification]) {
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handlePlaybackConfigurationChange:) name:name object:nil];
    }
#endif
    
#if !TARGET_OS_TV
    // [self startDiagnosticSampling];
#endif
    return self;
}

-(void) main
{
    [initLock lock];
#if !TARGET_OS_TV
    activeClipboardSession = _clipboardSession;
    if (_directUSBVideoChannel) {
        LI_VIDEO_TRANSPORT transport = [_directUSBVideoChannel videoTransport];
        int result = self.cancelled ? -1 : LiStartConnectionWithVideoTransport(&_serverInfo, &_streamConfig, &_clCallbacks, &_drCallbacks,
                                               &_arCallbacks, NULL, 0, NULL, 0, &transport);
        _diagnosticRunning = result == 0;
        if (result != 0) {
            [_directUSBVideoChannel close];
        }
        [initLock unlock];
        return;
    }
#endif
    int result = LiStartConnection(&_serverInfo,
                      &_streamConfig,
                      &_clCallbacks,
                      &_drCallbacks,
                      &_arCallbacks,
                      NULL, 0,
                      NULL, 0);
#if !TARGET_OS_TV
    _diagnosticRunning = result == 0;
#else
    (void)result;
#endif
    [initLock unlock];
}

#include "../../Integrations/EasyTier/Diagnostics/StreamDiagnostics.inc"

- (void)dealloc {
#if !TARGET_OS_TV
    if (_diagnosticTimer) dispatch_source_cancel(_diagnosticTimer);
    /* Diagnostics disabled: [VLEasyTierStabilityLog endSession:_diagnosticSessionID reason:@"connection_released"] */;
    [[EasyTierNetworkManager shared] endCriticalActivity:_etRecoveryActivity];
#endif
}

@end
