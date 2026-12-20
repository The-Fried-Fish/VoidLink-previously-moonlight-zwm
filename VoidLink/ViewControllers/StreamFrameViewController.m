//
//  StreamFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//
//  Modified by True砖家 since 2024.6.1
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

#import <AVKit/AVKit.h>
#import "StreamFrameViewController.h"
#import "MainFrameViewController.h"
#import "VideoDecoderRenderer.h"
#import "StreamManager.h"
#import "SceneDelegate.h"
#import "ControllerSupport.h"
#import "AppDelegate.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "PaddedLabel.h"
#import "ImGuiRenderer.h"
#import "MetalVideoRenderer.h"
#if !TARGET_OS_TV
#import "CustomEdgeSlideGestureRecognizer.h"
#import "CustomTapGestureRecognizer.h"
#endif
#import "LocalizationHelper.h"
#import "VoidLink-Swift.h"
#import "NativeTouchPointer.h"

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <errno.h>
#include <Limelight.h>

#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>
#endif

@interface AVDisplayCriteria()
@property(readonly) int videoDynamicRange;
@property(readonly, nonatomic) float refreshRate;

- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end

static NSString* VLTerminationHintForErrorCode(int errorCode) {
    switch (errorCode) {
        case ML_ERROR_CONTROL_DISCONNECT_TIMEOUT:
            return @"Timeout type: control disconnect timeout.\nThe control stream started disconnecting, but the final disconnect event never arrived before the timeout expired.";
        case ML_ERROR_CONTROL_UNEXPECTED_DISCONNECT:
            return @"Timeout type: enet peer timeout disconnect / unexpected control stream disconnect.\nThe established control stream was dropped by ENet or the host/network unexpectedly.";
        case -1:
            return @"Possible causes:\n- control disconnect timeout\n- enet peer timeout disconnect\n- unexpected control stream disconnect\n- video receive socket failure\n- audio receive socket failure\n- input send socket failure\n- control message send/ack failure\n- loss stats/control buffer malloc failure\n- video buffer malloc failure\n- audio packet malloc failure\n- unknown socket failure";
        case ETIMEDOUT:
            return @"Timeout type: socket or control channel timeout.";
        case ECONNRESET:
            return @"Possible cause: the host or network reset the connection.";
        case EPIPE:
            return @"Possible cause: write failed because the peer closed the connection.";
        case ECONNABORTED:
            return @"Possible cause: the local network stack aborted the connection.";
        case ENETDOWN:
            return @"Possible cause: the local network interface went down.";
        case ENETUNREACH:
            return @"Possible cause: the network became unreachable.";
        case EHOSTUNREACH:
            return @"Possible cause: the host became unreachable.";
        case ENOBUFS:
            return @"Possible cause: the network stack ran out of buffer space.";
        case ENOMEM:
            return @"Possible cause: memory allocation failed.";
        default:
            return nil;
    }
}


@interface StreamFrameViewController () <ToolboxSpecialEntryDelegate, OnScreenFunctionalWidgetDelegate
#if !TARGET_OS_TV
, AbstractGamepadOverlayCloseButtonDelegate
#endif
>
@end

static __weak StreamFrameViewController *VLSharedStreamFrameViewController = nil;

/// Scroll view hosting the stream view. When the stream view is moved or zoomed (magnifier, pinch zoom, portrait
/// stream position), parts of the screen are no longer covered by it; touches there are still given to the stream
/// view so touch input works across the whole screen.
@interface StreamContainerScrollView : UIScrollView
@end

@implementation StreamContainerScrollView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    if (hitView == self && [self.delegate respondsToSelector:@selector(viewForZoomingInScrollView:)]) {
        UIView *contentView = [self.delegate viewForZoomingInScrollView:self];
        if (contentView.superview == self && contentView.userInteractionEnabled && !contentView.hidden) return contentView;
    }
    return hitView;
}
@end

@implementation StreamFrameViewController {
    ControllerSupport *_controllerSupport;
    TemporarySettings *_settings;
    OSCProfile* _oscProfile;
    NSTimer *_inactivityTimer;
    NSTimer *_statsUpdateTimer;
    PaddedLabel *_overlayView;
    PaddedLabel *_transientHUDView;
    NSUInteger _transientHUDGeneration;
    NSArray<NSLayoutConstraint *> *_transientHUDPositionConstraints;
    ToolboxViewController* toolBoxViewController;
#if !TARGET_OS_TV
    FloatingKeyboardButton* _floatingKeyboardButton;
    BOOL _streamOrientationLockEnded;
    BOOL _streamConnected;
    StreamViewOnboarding *_streamOnboarding;
    NSString *_onboardingWidgetProfileName;
    BOOL _onboardingWidgetProfileEmbedsDefaultLayout;
    BOOL _onboardingStartRetryScheduled;
    BOOL _restartWidgetOnboardingRequested;
    BOOL _preparingWidgetOnboardingRestart;
    BOOL _onboardingWidgetProfileReloadPending;
    BOOL _pendingKeyboardMouseConnectionTip;
    BOOL _pendingKeyboardMouseStreamingTip;
#endif
    CGPoint _appliedRestingOffset; // last portrait stream position applied at 1x
    CGPoint _appliedVirtualStreamOffset; // virtual zero in unzoomed content coordinates
    BOOL _updatingVirtualStreamOffset;
    BOOL _streamViewportTransitioning;
    NSUInteger _magnifierRestoreGeneration;
    uint16_t overlayLevel;
    UILabel *_stageLabel;
    UILabel *_tipLabel;
    UIActivityIndicatorView *_spinner;
    BOOL _magnifierViewportInteractionActive;
    BOOL _userIsInteracting;
    bool viewIsBeingResized;
    WidgetCanvasView *_widgetCanvas;
    WidgetCanvasView *_embeddedWidgetCanvas;
    BOOL _independentLayoutSwitchPending;
    BOOL _independentLayoutReloadScheduled;
    bool previousOnScreenWidgetEnabled;
    CGSize _keyboardSize;
    PlotMetrics _decodeMetrics;
    PlotMetrics _frameDropMetrics;
    PlotMetrics _frameQueueMetrics;
    UIWindow *_extWindow;
    UIView *_streamVideoRenderView;
    BOOL _externalDisplayRoutingActive;
    /*
     * View architecture of this viewController:
     * self.view (named `streamFrameTopLayerView` in StreamView.m, where slide & tap gestures, and onScreenControls & OnScreenWidgetView buttons are registered)
     *   - streamView (where touchHandlers are registered)
     *     - streamVideoRenderView (where stream view is rendered)
     */
    UIWindow *_deviceWindow;
    NSUInteger _viewResizeGeneration;
    VideoDecoderRenderer *_videoRenderer;
    BOOL _isRestoringFromPiP;
    SafeTimer* safeTimer;
    MotionHandler *_motionHandler;

#if !TARGET_OS_TV
    CustomEdgeSlideGestureRecognizer *_slideToSettingsRecognizer;
    CustomEdgeSlideGestureRecognizer *_slideToToolboxRecognizer;
    CustomTapGestureRecognizer *_oscLayoutTapRecoginizer;
    LayoutOnScreenControlsViewController *_layoutOnScreenControlsVC;

#endif
    MicHandler* micHandler;
#if TARGET_OS_TV
    BOOL _tvMicStopped;
#endif

}

+ (StreamFrameViewController *)sharedInstance {
    return VLSharedStreamFrameViewController;
}

- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    _streamView.hidden = YES;
    if (self.imguiView) {
        self.imguiView.mtkView.hidden = YES;
        Log(LOG_I, @"Hiding ImGui view for PiP start.");
    }
}

- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController failedToStartPictureInPictureWithError:(NSError *)error {
    Log(LOG_E, @"PiP Failed to Start: %@", error);
    _streamView.hidden = NO;
}

- (void)pictureInPictureControllerWillStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    _streamView.hidden = NO;
    if (self.imguiView) {
        self.imguiView.mtkView.hidden = NO;
        Log(LOG_I, @"Showing ImGui view after PiP stop.");
    }

    if (!_isRestoringFromPiP) {
        [self returnToMainFrame];
    }
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL restored))completionHandler {
    _isRestoringFromPiP = YES;
    _streamView.hidden = NO;
    if (self.imguiView) {
        self.imguiView.mtkView.hidden = NO;
        Log(LOG_I, @"Showing ImGui view for PiP restore.");
    }
    completionHandler(YES);
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController
           didTransitionToRenderSize:(CMVideoDimensions)newRenderSize API_AVAILABLE(ios(15.0)){
    Log(LOG_I, @"PiP transitioned to size: %d x %d", newRenderSize.width, newRenderSize.height);
 }

// Indicate that playback is never paused for a live stream
- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)pictureInPictureController API_AVAILABLE(ios(14.0)) {
    return NO;
}

// Return an indefinite time range for a live stream
- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)pictureInPictureController API_AVAILABLE(ios(14.0)) {
    return CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity);
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController setPlaying:(BOOL)playing API_AVAILABLE(ios(14.0)) {
}

// Live streams typically can't skip, so just call the completion handler.
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController skipByInterval:(CMTime)skipInterval completionHandler:(void (^)(void))completionHandler API_AVAILABLE(ios(14.0)) {
    if (completionHandler) {
        completionHandler();
    }
}

- (BOOL)needsFirstStreamingTip {
    if(!PublicUtils.isRunningOnMacAsiPadApp) return false;
    NSString *key = @"hasStreamedBefore";
    BOOL streamedBefore = [[NSUserDefaults standardUserDefaults] boolForKey:key];

    if (!streamedBefore) {
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:key];
        [[NSUserDefaults standardUserDefaults] synchronize]; // iOS 12+ 可省略
        return YES;
    }
    return NO;
}


- (bool)isOnScreenWidgetEnabled{
    return _settings.onscreenControls.intValue == OnScreenControlsLevelCustom;
}

- (void)setupPiPControllerWithRenderer:(VideoDecoderRenderer *)videoRenderer {    // Ensure we have the renderer and its layer
    if (self.pipController) {
        return;
    }
    Log(LOG_I, @"Setting up PiP controller...");

    if (!videoRenderer || !videoRenderer.displayLayer) {
        Log(LOG_E, @"PiP setup failed: Video renderer or display layer not ready.");
        return;
    }

    AVSampleBufferDisplayLayer *streamLayer = videoRenderer.displayLayer;

    if ([AVPictureInPictureController isPictureInPictureSupported]) {
        if (@available(iOS 15.0, *)) {
            self.pipContentSource = [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:streamLayer playbackDelegate:(id<AVPictureInPictureSampleBufferPlaybackDelegate>)self];
            self.pipController = [[AVPictureInPictureController alloc] initWithContentSource:self.pipContentSource];
#if !TARGET_OS_TV
            self.pipController.canStartPictureInPictureAutomaticallyFromInline = YES;
#endif
        } else {
            Log(LOG_E, @"PiP not fully supported on this device.");
            return;
        }

        if (self.pipController) {
            self.pipController.delegate = self;
            Log(LOG_I, @"PiP controller created successfully.");
        } else {
            Log(LOG_E, @"Failed to create PiP controller.");
        }
    } else {
        Log(LOG_E, @"PiP not supported on this device.");
    }
}

- (void)cleanupPiPController {
    if (self.pipController) {
        self.pipController.delegate = nil;
        self.pipController = nil;
        if (@available(iOS 15.0, *)) {
            self.pipContentSource = nil;
        }

        Log(LOG_I, @"PiP controller cleaned up.");
    }
}

- (void)updateToolboxSpecialEntries{
    if([self isOnScreenWidgetEnabled]){
        if(![toolBoxViewController.specialEntries containsObject:@"widgetLayoutTool"]) [toolBoxViewController.specialEntries insertObject:@"widgetLayoutTool" atIndex:0];
        // if(![toolBoxViewController.specialEntries containsObject:@"widgetSwitchTool"]) [toolBoxViewController.specialEntries insertObject:@"widgetSwitchTool" atIndex:1];
    }
    else{
        [toolBoxViewController.specialEntries removeObject:@"widgetLayoutTool"];
        // [toolBoxViewController.specialEntries removeObject:@"widgetSwitchTool"];
    }
    if(_settings.enablePIP){
        if(![toolBoxViewController.specialEntries containsObject:@"enterPip"]) [toolBoxViewController.specialEntries addObject:@"enterPip"];
    }
    else [toolBoxViewController.specialEntries removeObject:@"enterPip"];
    
    NSLog(@"toolBoxViewController.specialEntries %@", toolBoxViewController.specialEntries);
}

- (void)prepareGameProfileSelector{
#if TARGET_OS_TV
    return;
#else
    if(true){
        /* sets a reference to the correct 'LayoutOnScreenControlsViewController' depending on whether the user is on an iPhone or iPad */
        // _layoutOnScreenControlsVC = [[LayoutOnScreenControlsViewController alloc] init];
        BOOL isIPhone = ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPhone);
        if (isIPhone) {
            UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"iPhone" bundle:nil];
            _layoutOnScreenControlsVC = [storyboard instantiateViewControllerWithIdentifier:@"LayoutOnScreenControlsViewController"];
        }
        else {
            UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"iPad" bundle:nil];
            _layoutOnScreenControlsVC = [storyboard instantiateViewControllerWithIdentifier:@"LayoutOnScreenControlsViewController"];
            _layoutOnScreenControlsVC.modalPresentationStyle = UIModalPresentationFullScreen;
        }
        _layoutOnScreenControlsVC.view.backgroundColor = UIColor.clearColor;
        _layoutOnScreenControlsVC.modalPresentationStyle = UIModalPresentationOverCurrentContext;
    }
#endif
    //NSLog(@"in osc frameview gestures: %d", (uint32_t)[self.view.gestureRecognizers count]);
    //NSLog(@"in osc streamview gestures: %d", (uint32_t)[_streamView.gestureRecognizers count]);
}

- (void)bringUpToolboxMenu{
    [self bringUpToolboxMenuWithoutWidgetLayoutTool:NO];
}

- (void)bringUpToolboxMenuWithoutWidgetLayoutTool{
    [self bringUpToolboxMenuWithoutWidgetLayoutTool:YES];
}

- (void)bringUpToolboxMenuWithoutWidgetLayoutTool:(BOOL)hideWidgetLayoutToolEntry{
    [self prepareGameProfileSelector];
    ToolboxViewController* oldToolboxVC = toolBoxViewController;
    toolBoxViewController = [[ToolboxViewController alloc] init];
    toolBoxViewController.specialEntryDelegate = self;
    toolBoxViewController.specialEntries = [oldToolboxVC.specialEntries mutableCopy];
    if(hideWidgetLayoutToolEntry) [toolBoxViewController.specialEntries removeObject:@"widgetLayoutTool"];
    toolBoxViewController.modalPresentationStyle = UIModalPresentationOverCurrentContext;
#if !TARGET_OS_TV
    StreamViewOnboarding *onboarding = _streamOnboarding.awaitingToolbox ? _streamOnboarding : nil;
    if (onboarding) {
        [self presentViewController:toolBoxViewController animated:YES completion:^{
            [onboarding toolboxDidOpen:self->toolBoxViewController];
        }];
        return;
    }
#endif
    [self presentViewController:toolBoxViewController animated:YES completion:^{}];
}

#pragma mark - StreamView Onboarding

#if !TARGET_OS_TV
- (void)restartStreamWidgetOnboarding {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self restartStreamWidgetOnboarding]; });
        return;
    }
    if (!_streamConnected || _preparingWidgetOnboardingRestart || _onboardingWidgetProfileReloadPending || !self.view.window ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        self.presentedViewController || self.mainFrameViewcontroller.settingsViewExpanded) return;

    [_streamView saveStreamingGameProfileChanges];
    OSCProfilesManager *manager = [OSCProfilesManager sharedManager:CGRectZero];
    NSArray *cachedProfiles = _layoutOnScreenControlsVC.profileSelectorViewController.profiles;
    if (cachedProfiles.count == 0) cachedProfiles = manager.currentProfiles;
    NSString *name = _onboardingWidgetProfileName ?: _oscProfile.name;
    BOOL switchToDefault = ![name isEqualToString:@"Default"] && ![name isEqualToString:@"Pencil Pro"];
    NSString *targetName = switchToDefault ? @"Default" : name;
    OSCProfile *target = nil;
    NSUInteger targetIndex = NSNotFound;
    for (NSUInteger index = 0; index < cachedProfiles.count; index++) {
        OSCProfile *candidate = cachedProfiles[index];
        if ([candidate.name isEqualToString:targetName]) { target = candidate; targetIndex = index; break; }
    }
    if (!target || ![StreamViewOnboarding prepareWidgetRestartForProfileName:target.name
                                                     embedWithDefaultLayout:target.embedWithDefaultLayout inView:self.view]) return;
    _streamOnboarding.dismissalHandler = nil;
    [_streamOnboarding dismiss];
    _streamOnboarding = nil;
    if (switchToDefault) {
        // Match selector activation, using the cached row rather than assuming Default is row zero.
        for (OSCProfile *profile in cachedProfiles) profile.isSelected = profile == target;
        [manager setProfileToSelected:(uint32_t)targetIndex];
    }
    _restartWidgetOnboardingRequested = YES;
    _preparingWidgetOnboardingRestart = YES;
    [OnScreenWidgetView disableFolderAnimationFor:2];
    [self reConfigStreamViewRealtimeAndReloadSettings:NO reloadOnscreenWidgets:YES cachedProfile:target];
}

- (void)startStreamOnboardingIfNeeded {
    [self updateGamepadOverlayVisibilityForOnboarding];
    if (PublicUtils.isRunningOnMacAsiPadApp || !_streamConnected ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        !self.view.window || _streamOnboarding.superview || _onboardingWidgetProfileReloadPending || _preparingWidgetOnboardingRestart) return;
    __weak typeof(self) weakSelf = self;
    if (self.presentedViewController || self.mainFrameViewcontroller.settingsViewExpanded) {
        // A profile picker/reveal animation can still be closing when reload finishes.
        if (!_onboardingStartRetryScheduled) {
            _onboardingStartRetryScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                typeof(self) strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf->_onboardingStartRetryScheduled = NO;
                [strongSelf startStreamOnboardingIfNeeded];
            });
        }
        return;
    }
    _streamOnboarding = [StreamViewOnboarding installOn:self.view
                                         settingsEdge:_slideToSettingsRecognizer.edges
                                             distance:_slideToSettingsRecognizer.normalizedThresholdDistance
                                            tolerance:_slideToSettingsRecognizer.edgeTolerance
                                    widgetProfileName:_onboardingWidgetProfileName
                       widgetProfileEmbedsDefaultLayout:_onboardingWidgetProfileEmbedsDefaultLayout
                                    restartingWidgets:_restartWidgetOnboardingRequested
                                        closeSettings:^{
        [weakSelf.mainFrameViewcontroller closeSettingViewAnimated:YES];
    }];
    _restartWidgetOnboardingRequested = NO;
    _streamOnboarding.widgetsCompletionHandler = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *completionText = [LocalizationHelper localizedStringForKey:@"Widget tutorial completed."];
        [strongSelf updateTransientHUDText:completionText position:TransientHUDPositionCenter];
        strongSelf->_transientHUDView.numberOfLines = 1;
        strongSelf->_transientHUDView.adjustsFontSizeToFitWidth = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            typeof(self) currentSelf = weakSelf;
            if (currentSelf && [currentSelf->_transientHUDView.text isEqualToString:completionText]) {
                [currentSelf updateTransientHUDText:nil];
            }
        });
    };
    _streamOnboarding.dismissalHandler = ^{
        // Profile reloads may replace this overlay in the same run-loop turn. Give
        // the next eligible touch lesson priority over any queued hardware tip.
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (!strongSelf->_streamOnboarding.superview) strongSelf->_streamOnboarding = nil;
            [strongSelf startStreamOnboardingIfNeeded];
            [strongSelf updateGamepadOverlayVisibilityForOnboarding];
        });
    };
    [self updateGamepadOverlayVisibilityForOnboarding];
    if (!_streamOnboarding.superview) [self presentPendingKeyboardMouseTipIfReady];
}

- (void)checkConnectedKeyboardMouseTip {
    if (PublicUtils.isRunningOnMacAsiPadApp) return;
    if ([ControllerSupport hasKeyboardOrMouse]) _pendingKeyboardMouseConnectionTip = YES;
}

- (void)presentPendingKeyboardMouseTipIfReady {
    if (!_streamConnected || _streamOnboarding.superview ||
        _onboardingWidgetProfileReloadPending || self.presentedViewController ||
        self.mainFrameViewcontroller.settingsViewExpanded || !self.view.window ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    BOOL connectionTip = _pendingKeyboardMouseConnectionTip;
    BOOL streamingTip = _pendingKeyboardMouseStreamingTip;
    _pendingKeyboardMouseConnectionTip = NO;
    _pendingKeyboardMouseStreamingTip = NO;
    if ((!connectionTip && !streamingTip) || ![ControllerSupport hasKeyboardOrMouse]) return;
    if (streamingTip) {
        // Both requests use the same message; showing one also satisfies first connection.
        if (connectionTip) (void)[GenericUtils isFirstHardwareKeyboardOrMouseConnection];
        [self showKeyboardAndMouseStreamingTip];
    } else if (connectionTip) {
        [GenericUtils handleKeyboardOrMouseConnectionTipIn:self];
    }
}

- (void)streamOnboardingWidgetProfileWillReload:(NSString *)profileName embedWithDefaultLayout:(BOOL)embedWithDefaultLayout widgetsReloaded:(BOOL)widgetsReloaded {
    _onboardingWidgetProfileReloadPending = YES;
    if (widgetsReloaded || ![profileName isEqualToString:@"Default"]) _onboardingWidgetProfileName = nil;
    // Stop the old widget lesson before its views/mapping are replaced.
    [_streamOnboarding updateWidgetProfileName:profileName embedWithDefaultLayout:embedWithDefaultLayout widgetsReloaded:widgetsReloaded];
}

- (void)streamOnboardingWidgetProfileDidReload:(NSString *)profileName embedWithDefaultLayout:(BOOL)embedWithDefaultLayout widgetsReloaded:(BOOL)widgetsReloaded {
    _onboardingWidgetProfileReloadPending = NO;
    _onboardingWidgetProfileName = [profileName copy];
    _onboardingWidgetProfileEmbedsDefaultLayout = embedWithDefaultLayout;
    [_streamOnboarding updateWidgetProfileName:profileName embedWithDefaultLayout:embedWithDefaultLayout widgetsReloaded:widgetsReloaded];
    if (_preparingWidgetOnboardingRestart) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_preparingWidgetOnboardingRestart ||
                strongSelf->_onboardingWidgetProfileReloadPending ||
                ![strongSelf->_onboardingWidgetProfileName isEqualToString:profileName]) return;
            BOOL ready = [StreamViewOnboarding prepareWidgetRestartLayoutInView:strongSelf.view];
            strongSelf->_preparingWidgetOnboardingRestart = NO;
            if (ready) [strongSelf startStreamOnboardingIfNeeded];
            else strongSelf->_restartWidgetOnboardingRequested = NO;
            [strongSelf updateGamepadOverlayVisibilityForOnboarding];
        });
        return;
    }
    [self startStreamOnboardingIfNeeded];
    [self updateGamepadOverlayVisibilityForOnboarding];
}

- (void)onboardingSettingsDidChangeExpanded:(BOOL)expanded {
    [_streamOnboarding settingsDidChangeWithExpanded:expanded];
}

- (void)toolboxEdgeSwiped {
    if (_streamOnboarding.superview && !_streamOnboarding.awaitingToolbox) return;
    [self bringUpToolboxMenu];
}
#endif

#pragma mark - Stream Gestures

- (void)configGestures{
#if !TARGET_OS_TV
    _slideToSettingsRecognizer = [[CustomEdgeSlideGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped)];
    _slideToSettingsRecognizer.excludePencilEvent = _oscProfile.disablePencilSlideGestures;
    _slideToSettingsRecognizer.edgeTolerance = _settings.edgeSlidingSensitivity.floatValue;
    _slideToSettingsRecognizer.edges = _settings.slideToSettingsScreenEdge.intValue;
    _slideToSettingsRecognizer.normalizedThresholdDistance = _settings.slideToSettingsDistance.floatValue;
    _slideToSettingsRecognizer.delaysTouchesBegan = NO;
    _slideToSettingsRecognizer.delaysTouchesEnded = NO;
    [self.view addGestureRecognizer:_slideToSettingsRecognizer];
    
    
    _slideToToolboxRecognizer = [[CustomEdgeSlideGestureRecognizer alloc] initWithTarget:self action:@selector(toolboxEdgeSwiped)];
    _slideToToolboxRecognizer.excludePencilEvent = _oscProfile.disablePencilSlideGestures;
    _slideToToolboxRecognizer.edgeTolerance = _settings.edgeSlidingSensitivity.floatValue;
    if(_settings.slideToSettingsScreenEdge.intValue == UIRectEdgeLeft) _slideToToolboxRecognizer.edges = UIRectEdgeRight;
    else _slideToToolboxRecognizer.edges = UIRectEdgeLeft;  // _commandManager triggered by sliding from another side.
    _slideToToolboxRecognizer.normalizedThresholdDistance = _settings.slideToSettingsDistance.floatValue;
    _slideToToolboxRecognizer.delaysTouchesBegan = NO;
    _slideToToolboxRecognizer.delaysTouchesEnded = NO;
    [self.view addGestureRecognizer:_slideToToolboxRecognizer];
    
    /*
    if([self isOnScreenWidgetEnabled]){
        _oscLayoutTapRecoginizer = [[CustomTapGestureRecognizer alloc] initWithTarget:self action:@selector(handleWidgetLayoutGesture)];
        _oscLayoutTapRecoginizer.numberOfTouchesRequired = _settings.oscLayoutToolFingers.intValue; //tap a predefined number of fingers to open osc layout tool
        _oscLayoutTapRecoginizer.tapDownTimeThreshold = 0.2;
        _oscLayoutTapRecoginizer.delaysTouchesBegan = NO;
        _oscLayoutTapRecoginizer.delaysTouchesEnded = NO;
        if(_settings.touchMode.intValue == TouchModeAbsolute) _oscLayoutTapRecoginizer.immediateTriggering = true; // make immediate triggering on for absolute touch mode
        [self.view addGestureRecognizer:_oscLayoutTapRecoginizer];
        _oscLayoutTapRecoginizer.touchCapturingView = _streamView;
    }
    */
#endif
}

- (BOOL)currentProfileContainsMagnifierWidget {
    OSCProfilesManager *profileManager = [OSCProfilesManager sharedManager:CGRectZero];
    for (NSData *buttonStateEncoded in _oscProfile.buttonStatesEncoded) {
        OnScreenButtonState *buttonState = [profileManager unarchiveButtonStateEncoded:buttonStateEncoded];
        if (buttonState.widgetType == CustomOnScreenWidget &&
            [buttonState.name containsString:@"MAGNIFIER"]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)shouldWrapStreamViewInScrollView {
    return YES;
}

- (UIView *)streamContentContainerView {
    if (_scrollView && _streamView.superview == _scrollView && _scrollView.superview == self.view) {
        return _scrollView;
    }
    return _streamView;
}

- (void)syncMagnifierStateFromScrollView {
    if (!_scrollView) {
        _streamViewMagnifierContentOffset = CGPointZero;
        _streamViewMagnifierZoomScale = 1.0f;
        return;
    }

    _streamViewMagnifierContentOffset = _scrollView.contentOffset;
    _streamViewMagnifierZoomScale = _scrollView.zoomScale;
}

- (UIEdgeInsets)magnifierViewportInsets {
    if (!_scrollView) {
        return UIEdgeInsetsZero;
    }

    CGSize contentSize = _scrollView.contentSize;
    CGSize boundsSize = _scrollView.bounds.size;
    CGFloat insetX = MAX(boundsSize.width - contentSize.width * 0.1f, 0.0f);
    CGFloat insetY = MAX(boundsSize.height - contentSize.height * 0.1f, 0.0f);
    return UIEdgeInsetsMake(insetY, insetX, insetY, insetX);
}

- (CGPoint)clampedMagnifierContentOffset:(CGPoint)candidateOffset {
    if (!_scrollView) {
        return CGPointZero;
    }

    UIEdgeInsets insets = _scrollView.contentInset;
    CGFloat minOffsetX = -insets.left;
    CGFloat minOffsetY = -insets.top;
    CGFloat maxOffsetX = MAX(_scrollView.contentSize.width - CGRectGetWidth(_scrollView.bounds) + insets.right, minOffsetX);
    CGFloat maxOffsetY = MAX(_scrollView.contentSize.height - CGRectGetHeight(_scrollView.bounds) + insets.bottom, minOffsetY);

    candidateOffset.x = MIN(MAX(candidateOffset.x, minOffsetX), maxOffsetX);
    candidateOffset.y = MIN(MAX(candidateOffset.y, minOffsetY), maxOffsetY);
    return candidateOffset;
}

- (void)updateMagnifierViewportMetrics {
    if (!_scrollView) {
        return;
    }

    _scrollView.contentInset = [self magnifierViewportInsets];
    _scrollView.contentOffset = [self clampedMagnifierContentOffset:_scrollView.contentOffset];
}

- (void)updateScrollViewInteractionState {
    if (!_scrollView) {
        return;
    }

    BOOL interactionEnabled = _magnifierViewportInteractionActive;
    if (@available(iOS 17.0, tvOS 17.0, *)) {
#if !TARGET_OS_TV
        _scrollView.allowsKeyboardScrolling = false;
#endif
    }
    _scrollView.scrollEnabled = interactionEnabled;
    _scrollView.panGestureRecognizer.enabled = interactionEnabled;
#if !TARGET_OS_TV
    _scrollView.pinchGestureRecognizer.enabled = interactionEnabled;
#endif
}

#pragma mark - Virtual stream offset and portrait position

- (BOOL)usesHalfFoldPortraitStreamOrigin {
#if TARGET_OS_TV
    return NO;
#else
    return PublicUtils.isIPhone && PublicUtils.isFoldableRAMCached &&
        PublicUtils.hingeStatus == VLHingeStatusPartiallyOpen &&
        UIInterfaceOrientationIsPortrait(self.view.window.windowScene.interfaceOrientation);
#endif
}

// Both portrait positioning and magnifier persistence are relative to this zero.
// UIScrollView itself still receives absolute content coordinates.
- (CGPoint)virtualStreamViewOffsetForScale:(CGFloat)scale {
    // UIKit can publish the new orientation before the video viewport is resized.
    if (_streamViewportTransitioning) {
        return CGPointMake(_appliedVirtualStreamOffset.x * scale, _appliedVirtualStreamOffset.y * scale);
    }
#if TARGET_OS_TV
    return CGPointZero;
#else
    if (![self usesHalfFoldPortraitStreamOrigin] || !_streamView) {
        return CGPointZero;
    }
    CGSize size = self.view.bounds.size;
    CGFloat aspect = _streamView.streamAspectRatio;
    CGFloat videoHeight = aspect > 0 ? MIN(size.height, size.width / aspect) : [_streamView getVideoAreaSize].height;
    // At 1x the video is centered inside StreamView. Scroll that top letterbox
    // away; after zooming the same reference point scales with the content.
    CGFloat top = MAX(0, (size.height - videoHeight) * 0.5f);
    return CGPointMake(0, top * scale);
#endif
}

// Temporary diagnostics: model/presentation geometry, not stream image content.
- (void)logStreamViewport:(NSString *)event {
#if !TARGET_OS_TV
    if (!PublicUtils.isIPhone || !PublicUtils.isFoldableRAMCached || !self.isViewLoaded) return;
    CGRect fittedVideo = StreamInputGeometryMake(_streamView.bounds, _streamView.streamAspectRatio).videoRect;
    CGRect visibleVideo = [_streamView convertRect:fittedVideo toView:self.view];
    CALayer *presentation = _scrollView.layer.presentationLayer;
    NSLog(@"[StreamViewport] %@ gen=%lu transition=%d orientation=%ld hinge=%ld view=%@ scrollFrame=%@ scrollBounds=%@ presentationBounds=%@ contentSize=%@ inset=%@ zoom=%.6f offset=%@ virtual=%@ resting=%@ stable=%d",
          event, (unsigned long)_viewResizeGeneration, _streamViewportTransitioning,
          (long)self.view.window.windowScene.interfaceOrientation, (long)PublicUtils.hingeStatus,
          NSStringFromCGRect(self.view.bounds), NSStringFromCGRect(_scrollView.frame),
          NSStringFromCGRect(_scrollView.bounds), NSStringFromCGRect(presentation ? presentation.bounds : CGRectZero),
          NSStringFromCGSize(_scrollView.contentSize), NSStringFromUIEdgeInsets(_scrollView.contentInset),
          _scrollView.zoomScale, NSStringFromCGPoint(_scrollView.contentOffset),
          NSStringFromCGPoint(_appliedVirtualStreamOffset), NSStringFromCGPoint(_appliedRestingOffset),
          [self streamVirtualOffsetGeometryIsStable]);
    NSLog(@"[StreamViewport] %@ streamFrame=%@ streamBounds=%@ streamTransform=%@ renderFrame=%@ renderBounds=%@ fittedVideo=%@ videoInWindow=%@ intersectsWindow=%d displayLayerFrame=%@ metalFrame=%@",
          event, NSStringFromCGRect(_streamView.frame), NSStringFromCGRect(_streamView.bounds),
          NSStringFromCGAffineTransform(_streamView.transform), NSStringFromCGRect(_streamVideoRenderView.frame),
          NSStringFromCGRect(_streamVideoRenderView.bounds), NSStringFromCGRect(fittedVideo),
          NSStringFromCGRect(visibleVideo), CGRectIntersectsRect(visibleVideo, self.view.bounds),
          NSStringFromCGRect(_streamMan.videoRenderer.displayLayer.frame), NSStringFromCGRect(self.metalViewController.view.frame));
    if (_streamMan.videoRenderer.displayLayer) {
        CGRect renderedVideo = [_streamVideoRenderView convertRect:_streamMan.videoRenderer.displayLayer.frame toView:self.view];
        NSLog(@"[StreamViewport] %@ renderedVideoInWindow=%@ renderedIntersectsWindow=%d", event,
              NSStringFromCGRect(renderedVideo), CGRectIntersectsRect(renderedVideo, self.view.bounds));
    }
#endif
}

- (BOOL)streamVirtualOffsetGeometryIsStable {
    if (_streamViewportTransitioning || !_scrollView || _streamView.superview != _scrollView) return NO;
    CGSize size = self.view.bounds.size;
    return size.width > 0 && size.height > 0 &&
        CGSizeEqualToSize(_scrollView.bounds.size, size) && CGSizeEqualToSize(_streamView.bounds.size, size);
}

- (void)refreshVirtualStreamViewOffset {
    if (_updatingVirtualStreamOffset || ![self streamVirtualOffsetGeometryIsStable]) return;
    CGPoint origin = [self virtualStreamViewOffsetForScale:1.0f];
    if (CGPointEqualToPoint(origin, _appliedVirtualStreamOffset)) return;
    [self logStreamViewport:@"virtual-before"];
    _updatingVirtualStreamOffset = YES;
    BOOL wasResting = [self isStreamViewAtRest];
    CGFloat zoom = _scrollView.zoomScale;
    CGPoint offset = _scrollView.contentOffset;
    offset.x += (origin.x - _appliedVirtualStreamOffset.x) * zoom;
    offset.y += (origin.y - _appliedVirtualStreamOffset.y) * zoom;
    _appliedVirtualStreamOffset = origin;
    _appliedRestingOffset = [self restingStreamViewOffset];
    [self updateMagnifierViewportMetrics];
    _scrollView.contentOffset = [self clampedMagnifierContentOffset:wasResting ? _appliedRestingOffset : offset];
    [self syncMagnifierStateFromScrollView];
    _updatingVirtualStreamOffset = NO;
    [self logStreamViewport:@"virtual-after"];
}

- (void)streamVirtualOffsetGeometryChanged:(NSNotification *)notification {
    if (notification.object != self.viewIfLoaded.window) return;
    [self logStreamViewport:notification.name];
    [self refreshVirtualStreamViewOffset];
    // Hinge/scene callbacks may precede UIKit's final orientation/layout update.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isViewLoaded && self.view.window) [self refreshVirtualStreamViewOffset];
    });
}

- (CGPoint)restingStreamViewOffset {
    CGPoint origin = [self virtualStreamViewOffsetForScale:1.0f];
    CGPoint adjustment = [self portraitStreamPositionAdjustment];
    return CGPointMake(origin.x + adjustment.x, origin.y + adjustment.y);
}

// "Portrait Stream Position" (Others): in portrait, the unzoomed stream is moved up (+) or down (-) by a percentage
// of how far it can go before its edge reaches the safe area (camera island / home indicator).
// The Portrait Stream Position percentage in effect now: 0 in landscape.
- (CGFloat)portraitStreamOffsetPercent {
#if TARGET_OS_TV
    return 0;
#else
    if ([self usesHalfFoldPortraitStreamOrigin]) return 0;
    CGFloat percent = MIN(MAX(_settings.portraitStreamOffset.floatValue, -100.0f), 100.0f);
    CGSize size = self.view.bounds.size;
    if (fabs(percent) < 0.5f || size.height <= size.width) return 0;
    return percent;
#endif
}

- (CGPoint)portraitStreamPositionAdjustment {
#if TARGET_OS_TV
    return CGPointZero;
#else
    CGFloat percent = [self portraitStreamOffsetPercent];
    CGSize size = self.view.bounds.size;
    if (percent == 0 || !_streamView) return CGPointZero;
    CGFloat aspectRatio = _streamView.streamAspectRatio;
    CGFloat videoHeight = aspectRatio > 0 ? MIN(size.height, size.width / aspectRatio) : [_streamView getVideoAreaSize].height;
    CGFloat gap = (size.height - videoHeight) / 2;
    UIEdgeInsets safeArea = self.view.safeAreaInsets;
    CGFloat maxMove = percent > 0 ? gap - safeArea.top : gap - safeArea.bottom;
    if (maxMove <= 0) return CGPointZero;
    return CGPointMake(0, percent / 100.0f * maxMove); // a positive content offset moves the stream up
#endif
}

- (void)updatePortraitStreamOffsetPercent:(CGFloat)percent {
    _settings.portraitStreamOffset = @(MIN(MAX(percent, -100.0f), 100.0f));
    // Keep the saved preference for other shapes without resetting magnifier pan.
    if ([self usesHalfFoldPortraitStreamOrigin]) return;
    if (!self.isViewLoaded || self.view.bounds.size.height <= self.view.bounds.size.width) return;
    if (![self streamVirtualOffsetGeometryIsStable] || fabs(_scrollView.zoomScale - 1.0f) > 0.001f) return;
    _appliedRestingOffset = [self restingStreamViewOffset];
    _scrollView.contentOffset = _appliedRestingOffset;
    [self syncMagnifierStateFromScrollView];
}

- (BOOL)isStreamViewAtRest {
    if (!_scrollView || fabs(_scrollView.zoomScale - 1.0f) > 0.001f) return NO;
    CGPoint offset = _scrollView.contentOffset;
    BOOL atZero = fabs(offset.x - _appliedVirtualStreamOffset.x) <= 0.5f &&
                  fabs(offset.y - _appliedVirtualStreamOffset.y) <= 0.5f;
    BOOL atResting = fabs(offset.x - _appliedRestingOffset.x) <= 0.5f && fabs(offset.y - _appliedRestingOffset.y) <= 0.5f;
    return atZero || atResting;
}

// Applies the portrait stream position unless the magnifier has moved or zoomed the stream.
- (void)applyRestingStreamViewOffsetIfAtRest {
    if (![self streamVirtualOffsetGeometryIsStable]) return;
    [self refreshVirtualStreamViewOffset];
    if (![self isStreamViewAtRest]) return;
    _appliedRestingOffset = [self restingStreamViewOffset];
    _scrollView.contentOffset = _appliedRestingOffset;
    [self syncMagnifierStateFromScrollView];
}

// Profile offsets are relative to virtual zero. A resting portrait position
// remains zero, preserving the existing saved-profile contract.
- (CGPoint)persistableMagnifierContentOffset {
    [self refreshVirtualStreamViewOffset];
    if ([self isStreamViewAtRest]) return CGPointZero;
    CGPoint origin = [self virtualStreamViewOffsetForScale:_streamViewMagnifierZoomScale];
    return CGPointMake(_streamViewMagnifierContentOffset.x - origin.x,
                       _streamViewMagnifierContentOffset.y - origin.y);
}

- (void)resetMagnifierTransformState {
    _appliedVirtualStreamOffset = [self virtualStreamViewOffsetForScale:1.0f];
    if (_scrollView) {
        [_scrollView setZoomScale:1.0f animated:NO];
        _scrollView.contentOffset = _appliedVirtualStreamOffset;
    }
    _streamViewMagnifierContentOffset = _appliedVirtualStreamOffset;
    _streamViewMagnifierZoomScale = 1.0f;
    _magnifierViewportInteractionActive = NO;
}

- (void)applyMagnifierTranslation:(CGVector)translation pinchDelta:(CGFloat)pinchDelta {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyMagnifierTranslation:translation pinchDelta:pinchDelta];
        });
        return;
    }

    if (![self streamVirtualOffsetGeometryIsStable]) {
        return;
    }

    [self refreshVirtualStreamViewOffset];
    CGFloat previousZoomScale = MAX(_scrollView.zoomScale, _scrollView.minimumZoomScale);
    CGPoint visibleCenter = CGPointMake(_scrollView.contentOffset.x + CGRectGetWidth(_scrollView.bounds) * 0.5f,
                                        _scrollView.contentOffset.y + CGRectGetHeight(_scrollView.bounds) * 0.5f);

    CGFloat targetZoomScale = previousZoomScale;
    if (fabs(pinchDelta) > 0.0001f) {
        targetZoomScale += pinchDelta / 240.0f;
        targetZoomScale = MIN(MAX(targetZoomScale, _scrollView.minimumZoomScale), _scrollView.maximumZoomScale);
    }

    if (fabs(targetZoomScale - previousZoomScale) > 0.0001f) {
        CGFloat zoomRatio = targetZoomScale / previousZoomScale;
        [_scrollView setZoomScale:targetZoomScale animated:NO];
        visibleCenter = CGPointMake(visibleCenter.x * zoomRatio, visibleCenter.y * zoomRatio);
    }

    CGPoint targetOffset = CGPointMake(visibleCenter.x - CGRectGetWidth(_scrollView.bounds) * 0.5f - translation.dx,
                                       visibleCenter.y - CGRectGetHeight(_scrollView.bounds) * 0.5f - translation.dy);
    [self updateMagnifierViewportMetrics];
    _scrollView.contentOffset = [self clampedMagnifierContentOffset:targetOffset];
    [self syncMagnifierStateFromScrollView];
}

- (void)handleScrollPan:(UIPanGestureRecognizer *)gesture {
    switch (gesture.state){
        case UIGestureRecognizerStateEnded:
            if(_oscProfile.touchMode == TouchModeAbsolute && _scrollView.zoomScale < 1.0) [self resetMagnifierStreamViewWithAnimated:true];
            break;
        default:
            break;
    }
}

- (void)configZoomGestureAndAddStreamView{
    BOOL shouldWrapInScrollView = [self shouldWrapStreamViewInScrollView];

    if (shouldWrapInScrollView) {
        if(!_scrollView) _scrollView = [[StreamContainerScrollView alloc] initWithFrame:self.view.frame];
#if !TARGET_OS_TV
        _scrollView.scrollsToTop = false;
#endif
        _scrollView.frame = self.view.bounds;
        _scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
#if !TARGET_OS_TV
        [_scrollView.panGestureRecognizer setMinimumNumberOfTouches:2];
        [_scrollView.panGestureRecognizer setMaximumNumberOfTouches:2]; // reduce competing with keyboardToggleRecognizer in StreamView.
        [_scrollView.panGestureRecognizer addTarget:self
                                             action:@selector(handleScrollPan:)];
#endif
        [_scrollView setShowsHorizontalScrollIndicator:NO];
        [_scrollView setShowsVerticalScrollIndicator:NO];
        [_scrollView setDelegate:self];
        [_scrollView setBackgroundColor:UIColor.blackColor];
        [_scrollView setClipsToBounds:YES];
        [_scrollView setBouncesZoom:NO];
        [_scrollView setMinimumZoomScale:0.1f];
        [_scrollView setMaximumZoomScale:10.0f];
        if(!_mainFrameViewcontroller.settingsExpandedInStreamView){
            if (_streamView.superview != _scrollView) {
                [_streamView removeFromSuperview];
                _streamView.frame = _scrollView.bounds;
                [_scrollView addSubview:_streamView];
            }
            if (_scrollView.superview != self.view) {
                [self.view insertSubview:_scrollView atIndex:0];
            } else {
                [self.view sendSubviewToBack:_scrollView];
            }
        }
        if (_streamViewMagnifierZoomScale < _scrollView.minimumZoomScale) {
            _streamViewMagnifierZoomScale = 1.0f;
        }
        [_scrollView setZoomScale:_streamViewMagnifierZoomScale animated:NO];
        _scrollView.contentOffset = _streamViewMagnifierContentOffset;
        [self updateMagnifierViewportMetrics];
        [self refreshVirtualStreamViewOffset];
        [self syncMagnifierStateFromScrollView];
    }
    else{
        if([_streamView.superview isKindOfClass:[UIScrollView class]]){
            [self resetMagnifierTransformState];
            [_streamView removeFromSuperview];
        }
        [_scrollView removeFromSuperview];
        [self.view insertSubview:_streamView atIndex:0];
    }
}

- (void)reConfigStreamViewRealtime {
    //if(!viewJustLoaded) [self handleViewResize];
    [self reConfigStreamViewRealtimeAndReloadSettings:YES reloadOnscreenWidgets:NO];
}

// key implementation of reconfiguring streamview after realtime setting menu is closed.
- (void)reConfigStreamViewRealtimeAndReloadSettings:(BOOL)reloadSettings reloadOnscreenWidgets:(BOOL)reloadOnscreenWidgets{
    [self reConfigStreamViewRealtimeAndReloadSettings:reloadSettings reloadOnscreenWidgets:reloadOnscreenWidgets cachedProfile:nil];
}

- (void)reConfigStreamViewRealtimeAndReloadSettings:(BOOL)reloadSettings reloadOnscreenWidgets:(BOOL)reloadOnscreenWidgets cachedProfile:(OSCProfile *)cachedProfile {
    //[self.view removeGestureRecognizer:]
    //first, remove all gesture recognizers:
    for (UIGestureRecognizer *recognizer in _streamView.gestureRecognizers) {
        [_streamView removeGestureRecognizer:recognizer];
    }
    for (UIGestureRecognizer *recognizer in self.view.gestureRecognizers) {
        [self.view removeGestureRecognizer:recognizer];
    }
    
    if (reloadSettings) {
        _settings = [[[DataManager alloc] init] getSettings];  //StreamFrameViewController retrieve the settings here.
    }
    _oscProfile = cachedProfile ?: [[OSCProfilesManager sharedManager:CGRectZero] getSelectedProfile];
    
    overlayLevel = _settings.statsOverlayLevel.intValue;
    [self setupOverlayView];
    
    if(viewIsBeingResized) viewIsBeingResized = false;
    else [self prepareGameProfileSelector];
    [self updateToolboxSpecialEntries];
    [self configGestures];
    [self configZoomGestureAndAddStreamView];
    [self applyRestingStreamViewOffsetIfAtRest];
    [self->_streamView disableOnScreenControls]; //don't know why but this must be called outside the streamview class, just put it here. execute in streamview class cause hang
    [self.mainFrameViewcontroller reloadStreamConfig:nil]; // reload streamconfig
    
#if TARGET_OS_TV
    if (_micStreamInitialized && !_tvMicStopped && _settings.redirectMic) [micHandler startTapping];
    else [micHandler stopTappingWithStopEngine:YES];
#else
    if([MicHandler permissionGranted] && _settings.redirectMic){
        [micHandler startTapping];
    }
    else [micHandler stopTappingWithStopEngine:false];
#endif
    
    Connection.muteInBackground = _settings.muteInBackground;
    
    if(!_viewJustLoaded) [_controllerSupport updateControllerSupport:self.streamConfig delegate:self];
    // reload controllerSupport obj, this is mandatory for OSC reload,especially when the stream view is launched without OSC
    [_streamView setupStreamViewWithControllerSupport:_controllerSupport interactionDelegate:self streamConfig:self.streamConfig gameProfile:_oscProfile streamFrameTopLayerView:self.view]; //reinitiate setupStreamView process.
    [self->_streamView reloadOnScreenControlsRealtimeWithControllerSupport:(ControllerSupport*)_controllerSupport
                                        streamConfig:(StreamConfiguration*)_streamConfig]; //reload OSC here.
    
    bool onScreenWidgetSwitched = previousOnScreenWidgetEnabled != [_streamView isOnScreenWidgetEnabled];
    bool needReload = onScreenWidgetSwitched && !previousOnScreenWidgetEnabled;
    OnScreenWidgetView.trackPointEnabled = _settings.touchPointTracking;
    [_streamView reloadGameProfile:_oscProfile reloadWidgets:reloadOnscreenWidgets||needReload];
    
    if(onScreenWidgetSwitched && previousOnScreenWidgetEnabled) [_streamView clearOnScreenWidgets];
    previousOnScreenWidgetEnabled = [_streamView isOnScreenWidgetEnabled];
    
    [self reloadAirPlayConfig];
    [self mousePresenceChanged];
    
    // Invalidate the old timer to prevent duplicates
    if (self->_statsUpdateTimer) {
        [self->_statsUpdateTimer invalidate];
        self->_statsUpdateTimer = nil;
    }
    // Re-schedule the timer only if the overlay is enabled
    if (_settings.statsOverlayEnabled) {
        self->_statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0f
                                                                 target:self
                                                               selector:@selector(updateStatsOverlay)
                                                               userInfo:nil
                                                                repeats:YES];
    } else {
        // Ensure the overlay is removed when disabled
        [_overlayView removeFromSuperview];
    }
    
    // Re-create the ImGui view to properly apply the 'enableGraphs' setting
    if (self.imguiView && self.imguiView.mtkView) {
        [self.imguiView stop];
        [self.imguiView.mtkView removeFromSuperview];
        self.imguiView = nil;
    }
    self.imguiView = [[ImGuiRenderer alloc] initWithFrame:self.view.bounds
                                                streamFps:[_settings.framerate intValue]
                                             enableGraphs:_settings.enableGraphs
                                             graphOpacity:[_settings.graphOpacity intValue]];
    self.imguiView.mtkView.userInteractionEnabled = NO;
    [self.view addSubview:self.imguiView.mtkView];

    // Ensure views are layered correctly
    // Metal view should be at the bottom for video rendering
    if (self.metalViewController.view.superview == self.view) {
        [self.view sendSubviewToBack:self.metalViewController.view];
    }
    // StreamView should also be at the back so OSC CALayers on self.view show
    if (self->_streamView && self->_streamView.superview) {
        [self.view sendSubviewToBack:[self streamContentContainerView]];
    }
    // ImGui view should be on top for debug graphs
    if (self.imguiView && self.imguiView.mtkView.superview) {
        [self.view bringSubviewToFront:self.imguiView.mtkView];
    }
    
#if !TARGET_OS_TV
    [self updateFloatingKeyboardButton];
#endif
    
    // [self pauseTimer];
    if(_settings.sendDummyEvent){
        if(!safeTimer) [self setupTimer];
        if(!_viewJustLoaded) [safeTimer start];
    }
    else [safeTimer pause];
    
    _motionHandler = [MotionHandler sharedWithProfile: nil];
    _motionHandler.motionReferenceView = self.view;
    _motionHandler.gyroBiasX = _settings.gyroBiasX.doubleValue;
    _motionHandler.gyroBiasY = _settings.gyroBiasY.doubleValue;
    _motionHandler.gyroBiasZ = _settings.gyroBiasZ.doubleValue;
    _motionHandler.controllerGyroBiasX = _settings.controllerGyroBiasX.doubleValue;
    _motionHandler.controllerGyroBiasY = _settings.controllerGyroBiasY.doubleValue;
    _motionHandler.controllerGyroBiasZ = _settings.controllerGyroBiasZ.doubleValue;

    
    [self setMagnifierViewportInteractionEnabled:_oscProfile.touchMode == TouchModeAbsolute && !_settings.passthroughGestures];
    
    GenericUtils.globeAsEscape = _settings.globeAsEscape;
    
    if (@available(iOS 13.0, *)) {
        ControllerNavigator.localRadialMenuButton = (ControllerElement)_settings.localRadialMenuButton.intValue;
        ControllerNavigator.enableStreamingControllerNavigation = _settings.enableStreamingControllerNavigation;
        ControllerNavigator.streamingRadialMenuButton = (ControllerElement)_settings.streamingRadialMenuButton.intValue;
        ControllerNavigator.streamingRadialMenuDelay = (NSTimeInterval)_settings.streamingRadialMenuDelay.floatValue;
    }

    NSLog(@"frameview gestures: %d", (uint32_t)[self.view.gestureRecognizers count]);
    NSLog(@"streamview gestures: %d", (uint32_t)[_streamView.gestureRecognizers count]);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
#if !TARGET_OS_TV
    [self captureStreamOrientationIfNeeded];
#endif
    // if(_settings.sendDummyEvent) [self startTimer];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self dismissStreamWidgetTipsWithEndingSession:NO];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    _viewJustLoaded = false;
    _deviceWindow = self.view.window;
#if !TARGET_OS_TV
    [self captureStreamOrientationIfNeeded];
    [self startStreamOnboardingIfNeeded];
#endif
    previousOnScreenWidgetEnabled = [_streamView isOnScreenWidgetEnabled];
    
    _externalDisplayRoutingActive = YES;
    [self reloadAirPlayConfig];

    self->_streamView.originalFrame = self->_streamView.frame;
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5*NSEC_PER_SEC), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSLog(@"pausing...");
        nil;
    });
    
    // check to see if external screen is connected/disconnected

    [[self revealViewController] setPrimaryViewController:self];
    
    [self restorePersistedStreamViewOffsetAndScaleWithProfile:_oscProfile];
    
    GenericUtils.pencilInStreaming = false;
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateContentOffsetAndScale:)
                                                 name:@"GameProfileSelectedNotification"
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reConfigStreamViewRealtime) // reconfig streamview when settings view is closed in stream view
                                                 name:@"SettingsViewClosedNotification"
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(disconnectRemoteSession) //quit session when exit button is press in setting view during streaming
                                                 name:@"SessionDisconnectedBySettingsMenuNotification"
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(expandSettingsView) // //force expand settings view to update resolution table, and all setting includes current fullscreen resolution will be updated.
                                                 name:@"SettingsOverlayButtonPressedNotification"
                                               object:nil];

    if(ControllerUtil.primaryGCController
       && _settings.framePacingMode.intValue != FramePacingModeInterpolation
       && _settings.enableControllerNavigation){
        NSString* radialMenuButton = [ControllerUtil stringFor:_settings.streamingRadialMenuButton.intValue];
        NSString* navigationHintKey = @"Long press [%@] to activate controller menu";
#if !TARGET_OS_TV
        if (!_settings.enableStreamingControllerNavigation) {
            navigationHintKey = @"[%@] no longer opens controller navigation";
        }
#endif
        [self updateTransientHUDText:[LocalizationHelper localizedStringForKey:navigationHintKey, radialMenuButton]];
        __weak StreamFrameViewController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf updateTransientHUDText:nil];
        });
    }
    
#if !TARGET_OS_TV

    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(extScreenDidConnect:)
                                                 name: UIScreenDidConnectNotification
                                               object: nil];

    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(extScreenDidDisconnect:)
                                                 name: UIScreenDidDisconnectNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardDidChangeFrame)
                                                 name:UIKeyboardDidChangeFrameNotification
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleNonStandardKeyboard:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardDidHide)
                                                 name:UIKeyboardDidHideNotification
                                               object:nil];
#endif

    [safeTimer start];
}

#if TARGET_OS_TV
- (void)controllerPauseButtonPressed:(id)sender { }
- (void)controllerPauseButtonDoublePressed:(id)sender {
    Log(LOG_I, @"Menu double-pressed -- backing out of stream");
    [self returnToMainFrame];
}
- (void)controllerPlayPauseButtonPressed:(id)sender {
    Log(LOG_I, @"Play/Pause button pressed -- backing out of stream");
    [self returnToMainFrame];
}
#endif

- (void)popKeyboardAndMouseStreamingTip {
#if !TARGET_OS_TV
    if (!PublicUtils.isRunningOnMacAsiPadApp) {
        _pendingKeyboardMouseStreamingTip = YES;
        [self startStreamOnboardingIfNeeded];
        return;
    }
#endif
    [self showKeyboardAndMouseStreamingTip];
}

- (void)showKeyboardAndMouseStreamingTip {
    [AlertControllerUtil showAlertIn:self
                                    title:[LocalizationHelper localizedStringForKey:@"Keyboard/Mouse Connected"]
                                  message:[LocalizationHelper localizedStringForKey:@"keyboard&MouseStreamingTip"]
                               withCancel:NO
                              buttonTitle:[LocalizationHelper localizedStringForKey:@"This tip won't be shown again"]
                                countdown:5
                                   action:^{}
                               completion:^{
#if !TARGET_OS_TV
        [self startStreamOnboardingIfNeeded];
#endif
    }];
}

- (void)popFirstStreamingTip {
    // 初始化倒计时秒数
    
    NSString* settingsEdgeSide = _settings.slideToSettingsScreenEdge.intValue == UIRectEdgeLeft ? [LocalizationHelper localizedStringForKey:@"left"] : [LocalizationHelper localizedStringForKey:@"right"];
    NSString* cmdToolEdgeSide = _settings.slideToSettingsScreenEdge.intValue == UIRectEdgeLeft ? [LocalizationHelper localizedStringForKey:@"right"] : [LocalizationHelper localizedStringForKey:@"left"];
    uint8_t slideDist = (uint8_t)(_settings.slideToSettingsDistance.floatValue * 100);
    // 创建弹窗
    NSString* tipText = (PublicUtils.isRunningOnMacAsiPadApp
    ? [LocalizationHelper localizedStringForKey:@"keyboard&MouseStreamingTip"]
    : [LocalizationHelper localizedStringForKey:@"firstLaunchTip", settingsEdgeSide, slideDist, cmdToolEdgeSide, slideDist]);
    
    [AlertControllerUtil showAlertIn:self
                                    title:[LocalizationHelper localizedStringForKey:@"First Launch Tips"]
                                  message:tipText
                               withCancel:NO
                              buttonTitle:[LocalizationHelper localizedStringForKey:@"This tip won't be shown again"]
                                countdown:16
                                   action:^{}
                               completion:^{
        if(!PublicUtils.isRunningOnMacAsiPadApp && GenericUtils.isHardwareKeyboardConnected) [self popKeyboardAndMouseStreamingTip];
#if !TARGET_OS_TV
        else [self startStreamOnboardingIfNeeded];
#endif
    }];
    
    return;
}

- (void)updateTheme {
    self.view.backgroundColor = UIColor.blackColor;
    _stageLabel.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.9];
    _spinner.color = UIColor.whiteColor;
}

- (void)viewDidLoad
{
    VLSharedStreamFrameViewController = self;
    _viewJustLoaded = true;
    viewIsBeingResized = false;
    _magnifierViewportInteractionActive = false;
    
    _touchDisabled = false;
    _singleTouchDisabled = false;
    
    [super viewDidLoad];

#if TARGET_OS_TV
    self.controllerUserInteractionEnabled = NO;
#else
    self.controllerUserInteractionEnabled = NO;
#endif
    
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    
    _settings = [[[DataManager alloc] init] getSettings];  //StreamFrameViewController retrieve the settings here.
    
    _stageLabel = [[UILabel alloc] init];
    [_stageLabel setUserInteractionEnabled:NO];
    // [_stageLabel setText:[NSString stringWithFormat:@"Starting %@...", self.streamConfig.appName]];
    [_stageLabel setText: [LocalizationHelper localizedStringForKey:@"Connecting..."]];
    [_stageLabel sizeToFit];
    _stageLabel.textAlignment = NSTextAlignmentCenter;
    _stageLabel.textColor = [UIColor whiteColor];
    _stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2);
    
    _spinner = [[UIActivityIndicatorView alloc] init];
    _spinner.color = UIColor.whiteColor;
    [_spinner setUserInteractionEnabled:NO];
#if TARGET_OS_TV
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhiteLarge];
#else
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhite];
#endif
    [_spinner sizeToFit];
    [_spinner startAnimating];
    _spinner.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2 - _stageLabel.frame.size.height - _spinner.frame.size.height);
    
    _oscProfile = [[OSCProfilesManager sharedManager:CGRectZero] getSelectedProfile];
    
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.frame];
    _streamViewMagnifierContentOffset = CGPointZero;
    _streamViewMagnifierZoomScale = 1.0f;
    _magnifierViewportInteractionActive = NO;
    
    toolBoxViewController = [[ToolboxViewController alloc] init];
    toolBoxViewController.specialEntryDelegate = self;
    
    _isRestoringFromPiP = NO;
    
    /*
     _settings.externalDisplayMode.intValue:
     0 - stage manager
     1 - airplay
     */
    // A separate render view is always created to support external displays.
    _streamVideoRenderView = (StreamView*)[[UIView alloc] initWithFrame:self.view.frame];
    _streamVideoRenderView.bounds = _streamView.bounds;
    _streamVideoRenderView.userInteractionEnabled = false;
    [_streamView insertSubview:_streamVideoRenderView atIndex:0];
    
    //[_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
    [self reConfigStreamViewRealtime]; // call this method again to make sure all gestures are configured & added to the superview(self.view), including the gestures added from inside the streamview.
    
    if([self needsFirstStreamingTip] || GenericUtils.isFirstStreamingOnMac) [self popFirstStreamingTip];
    
#if !TARGET_OS_TV
    //[self configSwipeGestures]; // swipe & exit gesture configured here
    //[self configOscLayoutTool]; //_oscLayoutTapRecoginizer will be added or removed to the view here
#endif
    
    _tipLabel = [[UILabel alloc] init];
    [_tipLabel setUserInteractionEnabled:NO];
    
#if TARGET_OS_TV
    // [_tipLabel setText:@"Tip: Tap the Play/Pause button on the Apple TV Remote to disconnect from your PC"];
#else
    // [_tipLabel setText:[LocalizationHelper localizedStringForKey:@"Tip: Swipe from screen edge to a certiain distance (configured by Swipe & Exit settings) to disconnect from your PC"]];
#endif
    
    [_tipLabel sizeToFit];
    _tipLabel.textColor = [UIColor whiteColor];
    _tipLabel.textAlignment = NSTextAlignmentCenter;
    _tipLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height * 0.9);
    
    _streamMan = [[StreamManager alloc] initWithConfig:self.streamConfig
                                            renderView:_streamVideoRenderView
                                   connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:_streamMan];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(streamVirtualOffsetGeometryChanged:)
                                                 name:PublicUtils.hingeStatusDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(streamVirtualOffsetGeometryChanged:)
                                                 name:PublicUtils.windowGeometryDidChangeNotification object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(gameProfileSelectorClosed)
                                                 name:@"GameProfileSelectorCloseNotification"
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleStreamAspectRatioChanged:)
                                                 name:@"StreamAspectRatioChanged"
                                               object:nil];
#if 0
    // FIXME: This doesn't work reliably on iPad for some reason. Showing and hiding the keyboard
    // several times in a row will not correctly restore the state of the UIScrollView.
    // TrueZhuanJia: Already fixed by my refactored keyboard toggle gesture recognizer, and the keyboardWillShow/Hide method in StreamView.m
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillShow:)
                                                 name: UIKeyboardWillShowNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillHide:)
                                                 name: UIKeyboardWillHideNotification
                                               object: nil];
#endif
    
    // for compatibility of iOS14 & lower
    self.view.backgroundColor = [UIColor systemGrayColor];
    _stageLabel.textColor = [UIColor systemGrayColor];
    _spinner.color = [UIColor systemGrayColor];
    
    [self updateTheme];
    
    [self.view addSubview:_stageLabel];
    [self.view addSubview:_spinner];
    [self.view addSubview:_tipLabel];
    
    if ([_settings.renderingBackend intValue] == RENDER_METAL) {
        // Metal view for video
        Log(LOG_I, @"StreamFrameViewController creating MetalViewController");
        self.metalViewController = [[MetalViewController alloc] initWithFrame:self.view.bounds
                                                                    framerate:[self->_settings.framerate floatValue]
                                                                     settings:self->_settings
                                                               metricsHandler:self.imguiView.metricsHandler];
        self.metalViewController.view.userInteractionEnabled = NO;
        [self addChildViewController:self.metalViewController];
        // Insert Metal view at the bottom of the view hierarchy
        [self.view insertSubview:self.metalViewController.view atIndex:0];
        [self.metalViewController didMoveToParentViewController:self];
    }
    
    ControllerUtil.gamepadArrivalReported = false;
    
    [OnScreenWidgetView disableFolderAnimationFor:3.5];
    
    PublicUtils.sessionStartTimestamp = CACurrentMediaTime();
}

- (void)keyboardWillShow:(NSNotification *)notification{
    [_streamView keyboardWillShow:notification];
}

- (void)keyboardWillHide{
    [_streamView keyboardWillHide];
}

- (void)keyboardDidChangeFrame{
    [_streamView keyboardDidChangeFrame];
}

- (void)keyboardDidHide{
    // Never reset the frame of a zoomed stream view: with a scale transform, setting bounds/frame shrinks its
    // coordinate space, which leaves the view stuck in a corner and only part of the screen responding to touches.
    if (!CGAffineTransformIsIdentity(_streamView.transform)) return;
    _streamView.bounds = _deviceWindow.bounds;
    _streamView.frame = _deviceWindow.frame;
}

- (void)handleNonStandardKeyboard:(NSNotification *)notification{
    [_streamView handleNonStandardKeyboard:notification];
}

- (void)handleWidgetLayoutGesture{
    [self openWidgetLayoutTool];
}

#if !TARGET_OS_TV
// Both actions can be released by one slide over overlapping widgets. Claim the
// editor session before saving, clearing widgets or changing controller state.
- (BOOL)beginWidgetToolPresentation {
    NSAssert(NSThread.isMainThread, @"Widget tools must be presented on the main thread");
    UIViewController *presented = self.presentedViewController;
    BOOL toolboxIsClosing = presented == toolBoxViewController && presented.isBeingDismissed;
    if (!_streamView || _streamView.widgetToolOpened || !self.view.window || self.isBeingDismissed ||
        (presented && !toolboxIsClosing)) return NO;
    _streamView.widgetToolOpened = YES;
    return YES;
}
#endif

- (void)openWidgetLayoutTool{
#if TARGET_OS_TV
    return;
#else
    if (![self beginWidgetToolPresentation]) return;
    [_streamView saveStreamingGameProfileChanges];
    [self->_streamView disableOnScreenControls];
    [self->_streamView clearOnScreenWidgets]; // clear all onScreenKeyboardButtons before entering edit mode
    // Create a fresh editor for every entry, including the on-screen widget action.
    [self prepareGameProfileSelector];
    _layoutOnScreenControlsVC.quickSwitchEnabled = false;
    _layoutOnScreenControlsVC.toolbarStackView.hidden = false;
    _layoutOnScreenControlsVC.toolbarRootView.hidden = false;
    [self presentViewController:_layoutOnScreenControlsVC animated:YES completion:nil];
#endif
}

- (void)openWidgetProfileTableWithPickProfile:(BOOL)pickProfile{
    ProfileSelectorLoadingMode loadingMode = pickProfile ? ProfileSelectorLoadingModePickProfile : ProfileSelectorLoadingModeSelectProfileFromStreamView;
#if TARGET_OS_TV
    ProfileSelectorViewController *controller = [[ProfileSelectorViewController alloc] init];
    controller.loadingMode = loadingMode;
    controller.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:controller animated:YES completion:nil];
#else
    if (![self beginWidgetToolPresentation]) return;
    [_streamView saveStreamingGameProfileChanges];
    [self->_streamView disableOnScreenControls];
    [self->_streamView clearOnScreenWidgets]; // clear all onScreenKeyboardButtons before entering edit mode
    [self prepareGameProfileSelector];
    _layoutOnScreenControlsVC.quickSwitchEnabled = true;
    _layoutOnScreenControlsVC.toolbarStackView.hidden = true;
    _layoutOnScreenControlsVC.toolbarRootView.hidden = true;
    _layoutOnScreenControlsVC.profileSelectorLoadingMode = loadingMode;
    LayoutOnScreenControlsViewController *controller = _layoutOnScreenControlsVC;
    [self presentViewController:controller animated:NO completion:^{
        if (controller.presentingViewController) {
            [controller presentProfileSelectorWith:loadingMode animated:false];
        }
    }];
#endif
}

#if !TARGET_OS_TV
// Optional on-screen keyboard button (Others > Floating Keyboard Button), independent of custom on-screen widgets.
- (void)updateFloatingKeyboardButton {
    if (!_settings.floatingKeyboardButton) {
        [_floatingKeyboardButton removeFromSuperview];
        _floatingKeyboardButton = nil;
        return;
    }
    if (!_floatingKeyboardButton) {
        _floatingKeyboardButton = [[FloatingKeyboardButton alloc] init];
        __weak StreamFrameViewController* weakSelf = self;
        _floatingKeyboardButton.onTap = ^{
            StreamFrameViewController* strongSelf = weakSelf;
            if (strongSelf) [strongSelf->_streamView toggleSoftKeyboardFromButton];
        };
    }
    [self.view addSubview:_floatingKeyboardButton];
    [self.view bringSubviewToFront:_floatingKeyboardButton];
    [_floatingKeyboardButton restorePosition];
}

#endif

#pragma mark - Widget canvas

- (UIView *)widgetCanvasView {
    return _widgetCanvas;
}

- (UIView *)embeddedWidgetCanvasView {
    return _embeddedWidgetCanvas;
}

- (void)removeEmbeddedWidgetCanvas {
    [_embeddedWidgetCanvas removeFromSuperview];
    _embeddedWidgetCanvas = nil;
}

- (UIView *)embeddedWidgetCanvasForProfile:(OSCProfile *)profile {
    if (profile.layoutOrientation != OSCLayoutOrientationPortrait) {
        [self removeEmbeddedWidgetCanvas];
        return _widgetCanvas ?: self.view;
    }
    if (!_embeddedWidgetCanvas) {
        _embeddedWidgetCanvas = [[WidgetCanvasView alloc] initWithFrame:CGRectZero];
        _embeddedWidgetCanvas.isAccessibilityElement = NO;
        [self.view addSubview:_embeddedWidgetCanvas];
    }
    _embeddedWidgetCanvas.layoutOrientation = OSCLayoutOrientationPortrait;
    [_embeddedWidgetCanvas updateLayoutInBounds:self.view.bounds];
    return _embeddedWidgetCanvas;
}

// UIKit can resize a viewport without accepting a transition animation. Reconcile
// against the loaded slot as well as handling ordinary interface rotations.
- (void)reconcileIndependentWidgetLayout {
    if (_streamViewportTransitioning || OnScreenWidgetView.editMode || _independentLayoutReloadScheduled ||
        ![_streamView needsWidgetLayoutReloadForViewportSize:self.view.bounds.size]) return;
    [_streamView saveStreamingGameProfileChanges];
    _independentLayoutSwitchPending = YES;
    _widgetCanvas.hidden = YES;
    _embeddedWidgetCanvas.hidden = YES;
    _independentLayoutReloadScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_streamViewportTransitioning) {
            self->_independentLayoutReloadScheduled = NO;
            return;
        }
        if ([self->_streamView needsWidgetLayoutReloadForViewportSize:self.view.bounds.size]) {
            [self reConfigStreamViewRealtimeAndReloadSettings:NO reloadOnscreenWidgets:YES];
        } else {
            self->_independentLayoutReloadScheduled = NO;
            self->_independentLayoutSwitchPending = NO;
            self->_widgetCanvas.hidden = NO;
            self->_embeddedWidgetCanvas.hidden = NO;
        }
    });
}

- (UIView *)widgetCanvasForProfile:(OSCProfile *)profile {
    _independentLayoutSwitchPending = NO;
    _independentLayoutReloadScheduled = NO;
    if (![OSCProfilesManager shouldUseWidgetCanvasForProfile:profile]) {
        [_widgetCanvas removeFromSuperview];
        _widgetCanvas = nil;
        return self.view;
    }
    if (!_widgetCanvas) {
        _widgetCanvas = [[WidgetCanvasView alloc] initWithFrame:CGRectZero];
        _widgetCanvas.isAccessibilityElement = NO;
        [self.view addSubview:_widgetCanvas];
    }
    OSCLayoutOrientation orientation = [OSCProfilesManager layoutOrientationForProfile:profile];
    _widgetCanvas.layoutOrientation = orientation == OSCLayoutOrientationUnspecified
        ? OSCLayoutOrientationLandscape : orientation;
    // Embedded layouts also pass their Default base profile here. Never apply
    // the portrait Default workaround to independently loaded custom profiles.
    BOOL usesDefaultLayout = [profile.name isEqualToString:@"Default"];
    _widgetCanvas.portraitAspectRatioOverride = usesDefaultLayout && PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached
        ? 4.0 / 7.0 : 0;
    [_widgetCanvas updateLayoutInBounds:self.view.bounds];
    _widgetCanvas.hidden = NO;
    return _widgetCanvas;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self reconcileIndependentWidgetLayout];
    if (!_independentLayoutSwitchPending) {
        [_widgetCanvas updateLayoutInBounds:self.view.bounds];
        [_embeddedWidgetCanvas updateLayoutInBounds:self.view.bounds];
    }
    [self refreshVirtualStreamViewOffset];
#if !TARGET_OS_TV
    [self bringFloatingKeyboardButtonToFront];
    [_floatingKeyboardButton restorePosition];
#endif
}

#pragma mark - Streaming controls

// On-screen widgets are added to self.view asynchronously; keep the keyboard button above them so it's always tappable.
- (void)bringFloatingKeyboardButtonToFront {
#if !TARGET_OS_TV
    if (_floatingKeyboardButton.superview == self.view) [self.view bringSubviewToFront:_floatingKeyboardButton];
#endif
}

- (void)bringUpSoftKeyboard{
    [self->_streamView readyToBringUpSoftKeyboardByToolbox];
}

- (void)remoteTextInputForTvOS {
    [self->_streamView remoteTextInputForTvOS];
}

- (void)enterPip{
    if (@available(iOS 15.0, tvOS 15.0, *)) {
        if(!_settings.enablePIP){
            AlertControllerUtil.autoCompletion = true;
            [AlertControllerUtil showAlertIn:self
                                       title:@""
                                     message:[LocalizationHelper localizedStringForKey:@"pipDisabled"]
                                  withCancel:NO
                                 buttonTitle:@""
                                   countdown:1
                                      action:^{}
                                  completion:^{}];
        }
    }
    else {
        AlertControllerUtil.autoCompletion = true;
        [AlertControllerUtil showAlertIn:self
                                   title:@""
                                 message:[LocalizationHelper localizedStringForKey:@"pipNotSupported"]
                              withCancel:NO
                             buttonTitle:@""
                               countdown:1
                                  action:^{}
                              completion:^{}];
    }
    [self.pipController startPictureInPicture];
}

- (void)alterAbsTouchDragWithMouseButton:(int32_t)mouseButton{
    [_streamView alterAbsTouchDragWith:mouseButton];
}

- (void)magnifierMoveStreamViewWithTranslation:(CGVector)translation {
    _magnifierViewportInteractionActive = YES;
    [self updateScrollViewInteractionState];
    [self applyMagnifierTranslation:translation pinchDelta:0.0f];
}

- (void)magnifierMoveStreamViewWithTranslation:(CGVector)translation pinchDelta:(CGFloat)pinchDelta {
    _magnifierViewportInteractionActive = YES;
    [self updateScrollViewInteractionState];
    [self applyMagnifierTranslation:translation pinchDelta:pinchDelta];
}

- (void)setMagnifierViewportInteractionEnabled:(BOOL)enabled {
    _magnifierViewportInteractionActive = enabled || (_oscProfile.touchMode == TouchModeAbsolute && !_settings.passthroughGestures && !GenericUtils.pencilInStreaming);
    [self updateScrollViewInteractionState];
}

- (void)updateContentOffsetAndScale:(NSNotification*)notification {
    OSCProfile* profile = (OSCProfile* ) notification.object;
    [self restorePersistedStreamViewOffsetAndScaleWithProfile:profile];
}

- (void)restorePersistedStreamViewOffsetAndScaleWithProfile:(OSCProfile* )profile {
    if(!profile){
        profile = [OSCProfilesManager sharedManager:CGRectZero].getSelectedProfile;
    }
    NSUInteger viewportGeneration = _viewResizeGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (viewportGeneration != self->_viewResizeGeneration || ![self streamVirtualOffsetGeometryIsStable]) return;
        [self setMagnifierViewportInteractionEnabled:true];
        CGPoint streamViewOffset = CGPointMake(profile.normalizedStreamViewOffset.x*self.view.bounds.size.width, profile.normalizedStreamViewOffset.y*self.view.bounds.size.height);
        if (CGPointEqualToPoint(profile.normalizedStreamViewOffset, CGPointZero) && fabs(profile.streamViewScale - 1.0f) < 0.001f) {
            // no magnifier position saved: use the portrait stream position
            self->_appliedRestingOffset = [self restingStreamViewOffset];
            CGPoint origin = [self virtualStreamViewOffsetForScale:1.0f];
            streamViewOffset = CGPointMake(self->_appliedRestingOffset.x - origin.x,
                                          self->_appliedRestingOffset.y - origin.y);
        }
        [self restoreMagnifierStreamViewWithOffset:streamViewOffset scale:profile.streamViewScale animated:YES];
        [self setMagnifierViewportInteractionEnabled:profile.touchMode == TouchModeAbsolute && !self->_settings.passthroughGestures];
    });
}

- (void)restoreMagnifierStreamViewWithOffset:(CGPoint)offset scale:(CGFloat)scale {
    [self restoreMagnifierStreamViewWithOffset:offset scale:scale animated:NO];
}

- (void)restoreMagnifierStreamViewWithOffset:(CGPoint)offset scale:(CGFloat)scale animated:(BOOL)animated {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self restoreMagnifierStreamViewWithOffset:offset scale:scale animated:animated];
        });
        return;
    }

    if (![self streamVirtualOffsetGeometryIsStable]) {
        [self logStreamViewport:@"restore-skipped-unstable"];
        return;
    }

    [self logStreamViewport:@"restore-before"];
    [self refreshVirtualStreamViewOffset];
    CGFloat targetScale = MIN(MAX(scale, _scrollView.minimumZoomScale), _scrollView.maximumZoomScale);
    CGPoint origin = [self virtualStreamViewOffsetForScale:targetScale];
    CGPoint actualOffset = CGPointMake(origin.x + offset.x, origin.y + offset.y);
    NSUInteger restoreGeneration = ++_magnifierRestoreGeneration;
    void (^apply)(void) = ^{
        // Zoom and offset must share one transaction. A separate UIKit zoom
        // animation leaves contentSize stale while the target offset is clamped.
        [self->_scrollView setZoomScale:targetScale animated:NO];
        [self updateMagnifierViewportMetrics];
        self->_scrollView.contentOffset = [self clampedMagnifierContentOffset:actualOffset];
        [self logStreamViewport:@"restore-applied"];
    };
    if (animated) {
        [UIView animateWithDuration:0.1 delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply completion:^(__unused BOOL finished) {
            if (restoreGeneration == self->_magnifierRestoreGeneration && !self->_streamViewportTransitioning) {
                [self syncMagnifierStateFromScrollView];
            }
        }];
    } else {
        [UIView performWithoutAnimation:apply];
        [self syncMagnifierStateFromScrollView];
    }
}

- (void)resetMagnifierStreamViewWithAnimated:(BOOL)animated {
    if (![self streamVirtualOffsetGeometryIsStable]) return;
    _appliedRestingOffset = [self restingStreamViewOffset];
    CGPoint origin = [self virtualStreamViewOffsetForScale:1.0f];
    CGPoint relative = CGPointMake(_appliedRestingOffset.x - origin.x, _appliedRestingOffset.y - origin.y);
    [self restoreMagnifierStreamViewWithOffset:relative scale:1.0f animated:animated];
}

- (void)gameProfileSelectorClosed{
    // Handle the callback
    _streamView.widgetToolOpened = false;
    [self->_streamView disableOnScreenControls]; // add this to get realtime back menu working.
    [self->_streamView reloadOnScreenControlsWith:(ControllerSupport*)_controllerSupport
                                        andConfig:(StreamConfiguration*)_streamConfig];
    // [self->_streamView reloadLegacyWidgets];
    [self reConfigStreamViewRealtimeAndReloadSettings:NO reloadOnscreenWidgets:_settings.onscreenControls.intValue == OnScreenControlsLevelCustom];
    // [self->_streamView reloadGameProfile:nil reloadWidgets:true]; //update keyboard buttons here
    [OnScreenWidgetView disableFolderAnimationFor:2.5];
}

- (void)handleStreamAspectRatioChanged:(NSNotification *)notification {
    NSNumber *aspectRatioNum = notification.userInfo[@"aspectRatio"];
    if (aspectRatioNum && _streamView) {
        CGFloat aspectRatio = [aspectRatioNum doubleValue];
        Log(LOG_I, @"Updating StreamView aspect ratio to %.4f", aspectRatio);
        _streamView.streamAspectRatio = aspectRatio;
        [self applyRestingStreamViewOffsetIfAtRest];
    }
}

- (void)setUserInteractionEnabledForStreamView:(bool)enabled{
    _streamView.userInteractionEnabled = enabled;
    for (OnScreenWidgetView *widget in OnScreenWidgetView.mapping.allValues) {
        if ([widget isDescendantOfView:self.view]) widget.userInteractionEnabled = enabled;
    }
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == _scrollView) {
#if !TARGET_OS_TV
        [RelativeTouchGestureHandler scrollViewDidScroll:scrollView];
#endif
        [self syncMagnifierStateFromScrollView];
    }
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
    if (scrollView == _scrollView) {
        [self updateMagnifierViewportMetrics];
        [self syncMagnifierStateFromScrollView];
    }
}

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
        [self dismissStreamWidgetTipsWithEndingSession:YES];
#if !TARGET_OS_TV
        _streamConnected = NO;
        _pendingKeyboardMouseConnectionTip = NO;
        _pendingKeyboardMouseStreamingTip = NO;
        _onboardingWidgetProfileReloadPending = NO;
        [_streamOnboarding dismiss];
        _streamOnboarding = nil;
        [self endStreamOrientationLock];
#endif
        [_motionHandler stopMotionUpdateWithInterruptNoneGyroInput:YES];
        [_motionHandler stopAccelUpdate];
        _motionHandler.motionReferenceView = nil;
        _externalDisplayRoutingActive = NO;
        [self reloadAirPlayConfig];
        [_streamView cleanUp];
        _streamView = nil;
        [_controllerSupport cleanup];

        [UIApplication sharedApplication].idleTimerDisabled = NO;
#if TARGET_OS_TV
        _tvMicStopped = YES;
        [micHandler clean];
#endif
        [_streamMan stopStream];
        if (_inactivityTimer != nil) {
            [_inactivityTimer invalidate];
            _inactivityTimer = nil;
        }
        if (self.metalViewController) {
            // Explicit shutdown: viewDidDisappear is not guaranteed to fire here
            // (e.g. teardown while backgrounded), and it's what stops the render
            // thread, display link and renderer.
            [self.metalViewController shutdown];
            [self.metalViewController.view removeFromSuperview];
            [self.metalViewController removeFromParentViewController];
            self.metalViewController = nil;
            NSLog(@"Metal renderer stopped and cleaned up.");
        }
        [NativeTouchPointer cleanUpContext];
        [[NSNotificationCenter defaultCenter] removeObserver:self];
        for(UIView* view in self.view.subviews){
            [view removeFromSuperview];
        }
        
        [safeTimer pause];
        [safeTimer clean];
    }
}

#if 0
- (void)keyboardWillShow:(NSNotification *)notification {
    _keyboardSize = [[[notification userInfo] objectForKey:UIKeyboardFrameBeginUserInfoKey] CGRectValue].size;

    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height -= self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}

-(void)keyboardWillHide:(NSNotification *)notification {
    // NOTE: UIKeyboardFrameEndUserInfoKey returns a different keyboard size
    // than UIKeyboardFrameBeginUserInfoKey, so it's unsuitable for use here
    // to undo the changes made by keyboardWillShow.
    
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height += self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}
#endif

- (void)updateStatsOverlay {
    if(!_settings.statsOverlayEnabled){
        [_overlayView removeFromSuperview];
        // Invalidate the timer when stats overlay is disabled
        if (_statsUpdateTimer) {
            [_statsUpdateTimer invalidate];
            _statsUpdateTimer = nil;
        }
        return; // add this for realtime streamview reconfig
    }
    
    // Only add the overlay if it's not already in the view hierarchy
    if (_overlayView.superview == nil) {
        [self.view addSubview:_overlayView];
    }

    NSString* overlayText = [self->_streamMan getStatsOverlayText:overlayLevel];
                             
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateOverlayText:overlayText];
    });
}

- (void)setupOverlayView{
    if (_overlayView == nil) {
        _overlayView = [[PaddedLabel alloc] initWithFrame:CGRectZero];
        [_overlayView setTextInsets:UIEdgeInsetsMake(PublicUtils.isIPhone?4:6, 12, PublicUtils.isIPhone?4:6, 12)];
        [_overlayView setUserInteractionEnabled:NO];
        [_overlayView setNumberOfLines:100];
        [_overlayView.layer setCornerRadius:PublicUtils.isIPhone?7:10];
        [_overlayView.layer setMasksToBounds:YES];
        
        // HACK: If not using stats overlay, center the text
        if (_statsUpdateTimer == nil) {
            [_overlayView setTextAlignment:NSTextAlignmentCenter];
        }
        
        [_overlayView setTextColor:[UIColor lightGrayColor]];
        [_overlayView setBackgroundColor:[UIColor blackColor]];
#if TARGET_OS_TV
        [_overlayView setFont:[UIFont systemFontOfSize:24 weight:UIFontWeightMedium]];
#else
        [_overlayView setFont:[UIFont systemFontOfSize: PublicUtils.isIPhone?10:12 weight:UIFontWeightMedium]];
#endif
        [_overlayView setAlpha:(float)[_settings.graphOpacity intValue]/ 100.0];
        [self.view addSubview:_overlayView];
    }
    if (@available(iOS 13.0, *)) {
       if(overlayLevel == 1) _overlayView.font = [UIFont monospacedSystemFontOfSize:PublicUtils.isIPhone?10:12 weight:UIFontWeightMedium];
    }
    
    [_overlayView setHidden:YES];
}

- (void)updateOverlayText:(NSString*)text {
    if (text != nil) {
        // We set our bounds to the maximum width in order to work around a bug where
        // sizeToFit interacts badly with the UITextView's line breaks, causing the
        // width to get smaller and smaller each time as more line breaks are inserted.
        //sdfdsf;
        if (_overlayView.superview == nil) {
            [self.view addSubview:_overlayView];
        }

        [_overlayView setBounds:CGRectMake(self.view.frame.origin.x,
                                           _overlayView.frame.origin.y,
                                           self.view.frame.size.width,
                                           _overlayView.frame.size.height)];
        [_overlayView setText:text];
        [_overlayView sizeToFit];
        [_overlayView setCenter:CGPointMake(self.view.frame.size.width / 2, (4 + (_overlayView.frame.size.height / 2)))];
        [_overlayView setHidden:NO];
    }
    else {
        [_overlayView setHidden:YES];
    }
}

- (void)updateTransientHUDText:(NSString*)text {
    [self updateTransientHUDText:text position:TransientHUDPositionTopLeft];
}

- (void)updateTransientHUDText:(NSString*)text position:(TransientHUDPosition)position duration:(NSTimeInterval)duration {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateTransientHUDText:text position:position duration:duration];
        });
        return;
    }
    [self updateTransientHUDText:text position:position];
    NSUInteger generation = _transientHUDGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf && strongSelf->_transientHUDGeneration == generation) {
            [strongSelf updateTransientHUDText:nil];
        }
    });
}

- (void)updateTransientHUDText:(NSString*)text position:(TransientHUDPosition)position {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateTransientHUDText:text position:position];
        });
        return;
    }

    _transientHUDGeneration++;

    if (text == nil) {
        _transientHUDView.hidden = YES;
        return;
    }

    if (_transientHUDView == nil) {
        _transientHUDView = [[PaddedLabel alloc] initWithFrame:CGRectZero];
        _transientHUDView.translatesAutoresizingMaskIntoConstraints = NO;
        _transientHUDView.textInsets = UIEdgeInsetsMake(10, 14, 10, 14);
        _transientHUDView.numberOfLines = 0;
        _transientHUDView.textAlignment = NSTextAlignmentLeft;
        _transientHUDView.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.7];
        _transientHUDView.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.5];
        _transientHUDView.font = [UIFont systemFontOfSize: PublicUtils.isIPhone ? 18 : (PublicUtils.isTVOS ? 32 : 22)
                                                  weight:UIFontWeightSemibold];
        _transientHUDView.layer.cornerRadius = 8;
        _transientHUDView.layer.masksToBounds = YES;
        _transientHUDView.userInteractionEnabled = NO;

        [self.view addSubview:_transientHUDView];
        UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_transientHUDView.widthAnchor constraintLessThanOrEqualToAnchor:safeArea.widthAnchor multiplier:0.8]
        ]];
    }

    _transientHUDView.numberOfLines = 0;
    _transientHUDView.adjustsFontSizeToFitWidth = NO;
    [NSLayoutConstraint deactivateConstraints:_transientHUDPositionConstraints ?: @[]];
    if (position == TransientHUDPositionCenter) {
        _transientHUDPositionConstraints = @[
            [_transientHUDView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
            [_transientHUDView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]
        ];
        _transientHUDView.textAlignment = NSTextAlignmentCenter;
    } else {
        UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
        _transientHUDPositionConstraints = @[
            [_transientHUDView.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:35],
            [_transientHUDView.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:12]
        ];
        _transientHUDView.textAlignment = NSTextAlignmentLeft;
    }
    [NSLayoutConstraint activateConstraints:_transientHUDPositionConstraints];

    _transientHUDView.text = text;
    _transientHUDView.hidden = NO;
    [self.view bringSubviewToFront:_transientHUDView];
}

- (void)returnToMainFrame {
#if !TARGET_OS_TV
    _streamConnected = NO;
    _pendingKeyboardMouseConnectionTip = NO;
    _pendingKeyboardMouseStreamingTip = NO;
    _onboardingWidgetProfileReloadPending = NO;
    [_streamOnboarding dismiss];
    _streamOnboarding = nil;
    [self endStreamOrientationLock];
#endif
    if (@available(iOS 13.0, *)) {
        // [ControllerNavigator setUINavigationDelegate:[_mainFrameViewcontroller isInAppView] ? _mainFrameViewcontroller : _mainFrameViewcontroller.hostCollectionVC];
        [ControllerNavigator restorePreviousUINavigationDelegateWithIfCurrentDelegateIs:self];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if(ControllerNavigator.radialMenuView) [ControllerNavigator updateRadialMenu];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if(ControllerNavigator.streamingRadialMenuButton == ControllerElementSpecial)  [GamepadNavigationIllustrationHud updateHudWithForceDisplay:true];
        });
    }
    
    [_streamView saveStreamingGameProfileChanges];
    [_streamView clearOnScreenWidgets];
    if(micHandler) [micHandler clean];
#if !TARGET_OS_TV
    PencilHandler.shared = nil;
#endif
    
    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    _externalDisplayRoutingActive = NO;
    [self reloadAirPlayConfig];
    
    if (_settings.enablePIP) {
        [self cleanupPiPController];
    }
    
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    
    [self.navigationController popToRootViewControllerAnimated:NO];
    
    _extWindow = nil;
    
    [micHandler stopTappingWithStopEngine:true];
    
    self.mainFrameViewcontroller.settingsExpandedInStreamView = false; // reset this flag to false
        
    [ControllerUtil disableSysGestures: ControllerUtil.primaryGCController];
}

// External Screen connected
- (void)extScreenDidConnect:(NSNotification *)notification {
    [self reloadAirPlayConfig];
}

// External Screen disconnected
- (void)extScreenDidDisconnect:(NSNotification *)notification {
    [self reloadAirPlayConfig];
}

- (bool)shallDisableGyroHotSwitch{
    return _controllerSupport.shallDisableGyroHotSwitch;
}

- (BOOL) isAirPlaying{
    if (@available(iOS 13.0, *)) {
        UIView *renderView = self.metalViewController ? self.metalViewController.view : _streamVideoRenderView;
        return [SceneDelegate isExternalDisplayRenderView:renderView];
    }
    return NO;
}

- (BOOL) isAirPlayEnabled{
    return _settings.externalDisplayMode.intValue == 1;
}

- (void) reloadAirPlayConfig{
    NSAssert(NSThread.isMainThread, @"External display routing must run on the main thread");
#if !TARGET_OS_TV
    if (@available(iOS 13.0, *)) {
        UIView *renderView = self.metalViewController ? self.metalViewController.view : _streamVideoRenderView;
        BOOL shouldRoute = _externalDisplayRoutingActive && [self isAirPlayEnabled] &&
            renderView && [self.view.window.windowScene.session.role isEqualToString:UIWindowSceneSessionRoleApplication];
        if (shouldRoute) {
            UIView *localContainer = self.metalViewController ? self.view : _streamView;
            [SceneDelegate setExternalDisplayRenderView:renderView localContainer:localContainer];
        } else {
            [SceneDelegate clearExternalDisplayRenderView:renderView];
        }
    }
#endif
}

- (void) handleViewResize{
    viewIsBeingResized = true;

    // Resolve geometry in the content parent's coordinate space after transition.
    // A zoomed view's frame cannot be used to establish its unscaled size.
    [_scrollView setZoomScale:1.0f animated:NO];
    _scrollView.frame = self.view.bounds;
    CGSize viewportSize = self.view.bounds.size;
    if (_streamView.superview == _scrollView && _scrollView) {
        viewportSize = _scrollView.bounds.size;
    }
    CGRect contentBounds = CGRectMake(0, 0, viewportSize.width, viewportSize.height);
    _streamView.bounds = contentBounds;
    _streamView.center = CGPointMake(viewportSize.width / 2, viewportSize.height / 2);
    _scrollView.contentSize = viewportSize;
    
    if(![self isAirPlaying]){
        _streamVideoRenderView.bounds = contentBounds;
        _streamVideoRenderView.frame = _streamView.bounds;

        // Handle resize for meetal renderer
        if ([_settings.renderingBackend intValue] == RENDER_METAL && self.metalViewController) {
            self.metalViewController.view.frame = self.view.bounds;
            [self.metalViewController.view setNeedsLayout];
            [self.metalViewController.view layoutIfNeeded];
            Log(LOG_I, @"Updated Metal view bounds after resize");
        }
        
        // Handle resize for AVSB renderer
        NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
        [nc postNotificationName:@"ScreenChanged" object:self];
    }
}


// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
    //[self.pipController startPictureInPicture];
    //sleep(1);
    if(_settings.framePacingMode.intValue == FramePacingModeQueue) appDidEnterBackgroundWithoutPip = true;
    PublicUtils.appDidEnterBackground = true;
    
    NSLog(@"applicationWillResignActive %f", CACurrentMediaTime());
    [_streamView saveStreamingGameProfileChanges];

#if !TARGET_OS_TV
#endif
}

- (void)inactiveTimerExpired:(NSTimer*)timer {
    Log(LOG_I, @"Terminating stream after inactivity");

    [self returnToMainFrame];
    
    _inactivityTimer = nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [Connection resetSysAudioPlaybackCooldown];
    appDidEnterBackgroundWithoutPip = false;
    PublicUtils.appDidEnterBackground = false;
    
    if(!PublicUtils.isIPhone){
        for(OnScreenWidgetView* widget in OnScreenWidgetView.mapping.allValues){
            if(widget.parentSequence != -1 && !widget.autoDockEnabled) continue;
            if(widget.autoDockEnabled){
                widget.autoDockIdleDuration = fmax(widget.autoDockIdleDuration, 3.0);
                [widget autoDockStopCountdown];
            }
            dispatch_time_t delayTime = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC));
            dispatch_after(delayTime, dispatch_get_main_queue(), ^{
                if(widget.autoDockEnabled){
                    OnScreenWidgetView.autoDockRestoreInitByViewResize = true;
                    [widget restoreFromAutoDockWithAnimated:true];
                }
            });
        }
    }
    
    [_streamMan setNeedRequeuing:true];
    // dispatch_time_t delay = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC));
    // dispatch_after(delay, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        // [Connection resetSysAudioPlayback];
    // });
    
    // Stop the background timer, since we're foregrounded again
    if (_inactivityTimer != nil) {
        Log(LOG_I, @"Stopping inactivity timer after becoming active again");
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }

    // Check if we were in PiP
    if (self.pipController && self.pipController.isPictureInPictureActive) {
        [self.pipController stopPictureInPicture];
    }
    
    if ([_settings.renderingBackend intValue] == RENDER_METAL && self.metalViewController) {
        Log(LOG_I, @"Resuming Metal renderer on foreground");
        [self.metalViewController resumeRendering];
    }
    
    if (self.imguiView && self.imguiView.mtkView && _settings.enableGraphs) {
        self.imguiView.mtkView.enableSetNeedsDisplay = YES;
        self.imguiView.mtkView.paused = NO;
        Log(LOG_I, @"Resuming ImGui renderer on foreground");
    }
    
    [self->_streamMan.videoRenderer resetFramePacing];
    _isRestoringFromPiP = NO;
#if !TARGET_OS_TV
    if (_streamConnected) [self checkConnectedKeyboardMouseTip];
    if (_streamOnboarding == nil) [self startStreamOnboardingIfNeeded];
#endif
}

// This fires when the home button is pressed
- (void)applicationDidEnterBackground:(UIApplication *)application {
    [Connection resetSysAudioPlaybackCooldown];
    // NSLog(@"did enter background, %d, %@, %d", _settings.enablePIP, self.pipController, self.pipController.isPictureInPictureActive);
    
    PublicUtils.appDidEnterBackground = true;
    
    if (_settings.enablePIP && self.pipController && self.pipController.isPictureInPictureActive) {
        //Log(LOG_I, @"PIP is active, not terminating stream");
        appDidEnterBackgroundWithoutPip = false;
    } else {
        appDidEnterBackgroundWithoutPip = true;

        if ([_settings.renderingBackend intValue] == RENDER_METAL && self.metalViewController) {
            Log(LOG_I, @"Pausing Metal renderer on background");
            [self.metalViewController pauseRendering];
        }
        
        if (self.imguiView && self.imguiView.mtkView) {
            self.imguiView.mtkView.paused = YES;
            self.imguiView.mtkView.enableSetNeedsDisplay = NO;
            Log(LOG_I, @"Pausing ImGui renderer on background");
        }
    }

    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }

    // Terminate the stream if the app is inactive for ...
    Log(LOG_I, @"Starting inactivity termination timer with %d min", _settings.backgroundSessionTimer.intValue);
    _inactivityTimer = [NSTimer scheduledTimerWithTimeInterval:60*(double)_settings.backgroundSessionTimer.intValue
                                  target:self
                                selector:@selector(inactiveTimerExpired:)
                                userInfo:nil
                                 repeats:NO];

#if !TARGET_OS_TV

#endif
}

- (void)expandSettingsView{
    [_streamView saveStreamingGameProfileChanges];
    [self.mainFrameViewcontroller expandSettingsView];
}

- (void)edgeSwiped{
#if !TARGET_OS_TV
    if (_streamOnboarding.superview && !_streamOnboarding.awaitingSettings) return;
    [_streamOnboarding settingsGestureRecognized];
#endif
    /*
    if([self->_mainFrameViewcontroller isIPhonePortrait]){ // disable backmenu for iphone portrait mode;
        [self returnToMainFrame]; //directly quit the session
        return;
    } */
    [self expandSettingsView];  // expand settings view in other cases;
}

- (void)disconnectRemoteSession {
    Log(LOG_I, @"Settings view disconnect the session in stream view");
    [self returnToMainFrame];
}

- (void)disconnectAndQuitApp{
    [self returnToMainFrame];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self.mainFrameViewcontroller quitLaunchedApp];
    });
}

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_stageLabel.hidden = YES;
        self->_tipLabel.hidden = YES;
        self->_spinner.hidden = YES;
        
        // Ensure correct view hierarchy before showing OSC
        if ([self->_settings.renderingBackend intValue] == RENDER_METAL && self.metalViewController) {
            [self.view sendSubviewToBack:self.metalViewController.view];
        }
        // For AVSB renderer, ensure streamView is at the back so OSC layers show
        UIView *streamContainerView = [self streamContentContainerView];
        if (streamContainerView && streamContainerView.superview) {
            [self.view sendSubviewToBack:streamContainerView];
        }
        
        // [self->_streamView showOnScreenControls];
        
        [self->_controllerSupport connectionEstablished];
#if !TARGET_OS_TV
        [FoundationClipboardUI attachToStreamViewController:self];
        self->_streamConnected = YES;
        // Devices connected before the observers were installed emit no new connection event.
        [self checkConnectedKeyboardMouseTip];
        [self startStreamOnboardingIfNeeded];
#endif
        
        if (self->_settings.statsOverlayEnabled) {
            self->_statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0f
                                                                       target:self
                                                                     selector:@selector(updateStatsOverlay)
                                                                     userInfo:nil
                                                                      repeats:YES];
        }
    });
}

- (void)connectionTerminated:(int)errorCode {
#if !TARGET_OS_TV
    dispatch_async(dispatch_get_main_queue(), ^{
        [self dismissStreamWidgetTipsWithEndingSession:YES];
        self->_streamConnected = NO;
        self->_pendingKeyboardMouseConnectionTip = NO;
        self->_pendingKeyboardMouseStreamingTip = NO;
        self->_onboardingWidgetProfileReloadPending = NO;
        [self->_streamOnboarding dismiss];
        self->_streamOnboarding = nil;
        [self endStreamOrientationLock];
    });
#endif
#if TARGET_OS_TV
    void (^stopMic)(void) = ^{
        self->_tvMicStopped = YES;
        [self->micHandler clean];
    };
    if ([NSThread isMainThread]) stopMic();
    else dispatch_sync(dispatch_get_main_queue(), stopMic);
#endif

    Log(LOG_I, @"Connection terminated: %d", errorCode);
    
    unsigned int portFlags = LiGetPortFlagsFromTerminationErrorCode(errorCode);
    unsigned int portTestResults = (self.streamConfig.usesUSBStreamTunnel || self.streamConfig.easyTierEndpoint.length) ? ML_TEST_RESULT_INCONCLUSIVE
        : LiTestClientConnectivity(CONN_TEST_SERVER, 443, portFlags);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* title;
        NSString* message;
        
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            title = [LocalizationHelper localizedStringForKey:@"Connection Error"];
            message = @"Your device's session connection is being blocked. Streaming may not work while connected to this network.";
        }
        else {
            switch (errorCode) {
                case ML_ERROR_GRACEFUL_TERMINATION:
                    [self returnToMainFrame];
                    return;
                    
                case ML_ERROR_NO_VIDEO_TRAFFIC:
                    title = [LocalizationHelper localizedStringForKey:@"Connection Error"];
                    message = [LocalizationHelper localizedStringForKey:@"No video received from host."];
                    if (portFlags != 0) {
                        char failingPorts[256];
                        LiStringifyPortFlags(portFlags, "\n", failingPorts, sizeof(failingPorts));
                        message = [message stringByAppendingString:[LocalizationHelper localizedStringForKey:@"ConnectionFailedFirewall", failingPorts]];
                    }
                    break;
                    
                case ML_ERROR_NO_VIDEO_FRAME:
                    title = [LocalizationHelper localizedStringForKey:@"Connection Error"];
                    message = [LocalizationHelper localizedStringForKey: @"Your network connection isn't performing well. Reduce your video bitrate setting or try a faster connection."];
                    break;
                    
                case ML_ERROR_UNEXPECTED_EARLY_TERMINATION:
                case ML_ERROR_PROTECTED_CONTENT:
                    title = [LocalizationHelper localizedStringForKey:@"Connection Error"];
                    message = @"Something went wrong on your host PC when starting the stream.\n\nMake sure you don't have any DRM-protected content open on your host PC. You can also try restarting your host PC.\n\nIf the issue persists, try reinstalling your GPU drivers and GeForce Experience.";
                    break;
                    
                case ML_ERROR_FRAME_CONVERSION:
                    title = [LocalizationHelper localizedStringForKey:@"Connection Error"];
                    message = @"The host PC reported a fatal video encoding error.\n\nTry disabling HDR mode, changing the streaming resolution, or changing your host PC's display resolution.";
                    break;
                    
                default:
                {
                    NSString* errorString;
                    NSString* errorHint;
                    if (abs(errorCode) > 1000) {
                        // We'll assume large errors are hex values
                        errorString = [NSString stringWithFormat:@"%08X", (uint32_t)errorCode];
                    }
                    else {
                        // Smaller values will just be printed as decimal (probably errno.h values)
                        errorString = [NSString stringWithFormat:@"%d", errorCode];
                    }
                    errorHint = VLTerminationHintForErrorCode(errorCode);
                    
                    title = [LocalizationHelper localizedStringForKey: @"Connection Terminated"];
                    message = [LocalizationHelper localizedStringForKey: @"The connection was terminated, Error code: %@", errorString];
                    if (errorHint != nil) {
                        message = [message stringByAppendingFormat:@"\n\n%@", errorHint];
                    }
                    break;
                }
            }
        }
        
        UIAlertController* conTermAlert = [UIAlertController alertControllerWithTitle:title
                                                                              message:message
                                                                       preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:conTermAlert];
        [conTermAlert addAction:[UIAlertAction actionWithTitle:[LocalizationHelper localizedStringForKey:@"Ok"] style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:conTermAlert animated:YES completion:nil];
    });

    [_streamMan stopStream];
}

- (void) stageStarting:(const char*)stageName {
    Log(LOG_I, @"Starting %s", stageName);
    return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString* lowerCase = [NSString stringWithFormat:@"%s ...", stageName];
        NSString* titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        [self->_stageLabel setText:titleCase];
        [self->_stageLabel sizeToFit];
        self->_stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self->_stageLabel.center.y);
    });
}

// Called on the main queue after the microphone channel's startup delay.
- (void)initializeMicrophoneForStream {
#if TARGET_OS_TV
    // Pairing UI and input discovery require the main thread. Ignore a cancelled stream.
    if (_tvMicStopped) return;
#endif
    if (!self.view.window || micHandler) return;
    BOOL useBuiltinMic = _settings.useBuiltinMic;

    if (!_streamConfig.redirectMic) {
        [self scheduleMicInitializationWithUseBuiltinMic:useBuiltinMic
                                          deferCapture:YES
                               voiceProcessingProvider:^BOOL{ return NO; }];
        return;
    }

    if (useBuiltinMic || PublicUtils.isTVOS) {
        [self scheduleMicInitializationWithUseBuiltinMic:true
                                          deferCapture:NO
                               voiceProcessingProvider:^BOOL{ return !GenericUtils.hasExternalAudioOutput; }];
        return;
    }

    __weak StreamFrameViewController *weakSelf = self;
    [GenericUtils handleExternalAudioSelectionIn:self completion:^(BOOL voiceProcessing) {
        StreamFrameViewController *self = weakSelf;
        if (!self || !self->_streamConfig.redirectMic || !self.view.window || self->micHandler) return;
        [self scheduleMicInitializationWithUseBuiltinMic:useBuiltinMic
                                          deferCapture:NO
                               voiceProcessingProvider:^BOOL{ return voiceProcessing; }];
    }];
}

// Evaluate automatic voice processing on the same background queue as before.
- (void)scheduleMicInitializationWithUseBuiltinMic:(BOOL)useBuiltinMic
                                    deferCapture:(BOOL)deferCapture
                         voiceProcessingProvider:(BOOL (^)(void))voiceProcessingProvider {
    _micStreamInitialized = true;
    __weak StreamFrameViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        StreamFrameViewController *self = weakSelf;
        if (!self) return;
        BOOL voiceProcessing = voiceProcessingProvider();
        self->micHandler = deferCapture
            ? [[MicHandler alloc] initWithUseBuiltinMic:useBuiltinMic voiceProcessing:voiceProcessing deferCapture:YES]
            : [[MicHandler alloc] initWithUseBuiltinMic:useBuiltinMic voiceProcessing:voiceProcessing];
        // Dormant initialization originally applies mic volume before preparing UI.
        if (deferCapture) [MicHandler setVolume:self->_settings.micVolume.floatValue];
#if !TARGET_OS_TV
        MicHandler *handler = self->micHandler;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->micHandler == handler) [handler prepareSystemVolumeRestoreInView:self.view];
        });
#endif
        if (!deferCapture) {
            [MicHandler setVolume:self->_settings.micVolume.floatValue];
            [self->micHandler startTapping];
        }
    });
}

- (void) stageComplete:(const char*)stageName {
    _micStreamInitialized = false;
    if (strcmp(stageName, "mic stream establishment") == 0) {
        dispatch_time_t delay = dispatch_time(DISPATCH_TIME_NOW, (int64_t)((_streamConfig.redirectMic ? 5 : 0.05) * NSEC_PER_SEC));
        dispatch_after(delay, dispatch_get_main_queue(), ^{
            [self initializeMicrophoneForStream];
        });
    }

    if (strcmp(stageName, "mic stream unsupported or unintialized") == 0) {
        _micStreamInitialized = false;
#if TARGET_OS_TV
        NSLog(@"[TVMic] host microphone channel unavailable");
#endif
    }
}

- (void) stageFailed:(const char*)stageName withError:(int)errorCode portTestFlags:(int)portTestFlags {
#if !TARGET_OS_TV
    dispatch_async(dispatch_get_main_queue(), ^{
        [self endStreamOrientationLock];
    });
#endif
#if TARGET_OS_TV
    void (^stopMic)(void) = ^{
        self->_tvMicStopped = YES;
        [self->micHandler clean];
    };
    if ([NSThread isMainThread]) stopMic();
    else dispatch_sync(dispatch_get_main_queue(), stopMic);
#endif

    Log(LOG_I, @"Stage %s failed: %d", stageName, errorCode);
    
    unsigned int portTestResults = (self.streamConfig.usesUSBStreamTunnel || self.streamConfig.easyTierEndpoint.length) ? ML_TEST_RESULT_INCONCLUSIVE
        : LiTestClientConnectivity(CONN_TEST_SERVER, 443, portTestFlags);

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* message = [NSString stringWithFormat:@"%s failed with error %d", stageName, errorCode];
        if (portTestFlags != 0) {
            char failingPorts[256];
            LiStringifyPortFlags(portTestFlags, "\n", failingPorts, sizeof(failingPorts));
            message = [message stringByAppendingString:[LocalizationHelper localizedStringForKey:@"ConnectionFailedFirewall", failingPorts]];
        }
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            message = [message stringByAppendingString:[LocalizationHelper localizedStringForKey:@"!ML_TEST_RESULT_INCONCLUSIVE"]];
        }
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:[LocalizationHelper localizedStringForKey:@"Connection Failed"]
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:[LocalizationHelper localizedStringForKey:@"Ok"] style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    
    [_streamMan stopStream];
}

- (void) launchFailed:(NSString*)message {
    Log(LOG_I, @"Launch failed: %@", message);
    
    dispatch_async(dispatch_get_main_queue(), ^{
#if !TARGET_OS_TV
        [self endStreamOrientationLock];
#endif
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:[LocalizationHelper localizedStringForKey:@"Connection Error"]
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:[LocalizationHelper localizedStringForKey:@"Ok"] style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    Log(LOG_I, @"Rumble on gamepad %d: %04x %04x", controllerNumber, lowFreqMotor, highFreqMotor);
    
    [_controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

- (void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger {
    Log(LOG_I, @"Trigger rumble on gamepad %d: %04x %04x", controllerNumber, leftTrigger, rightTrigger);
    
    [_controllerSupport rumbleTriggers:controllerNumber leftTrigger:leftTrigger rightTrigger:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz {
    Log(LOG_I, @"Set motion state on gamepad %d: %02x %u Hz", controllerNumber, motionType, reportRateHz);
    
    [_controllerSupport setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

- (void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    Log(LOG_I, @"Set controller LED on gamepad %d: l%02x%02x%02x", controllerNumber, r, g, b);
    
    [_controllerSupport setControllerLed:controllerNumber r:r g:g b:b];
}

- (void) setAdaptiveTriggers:(uint16_t)controllerNumber eventFlags:(uint8_t)eventFlags
                     typeLeft:(uint8_t)typeLeft typeRight:(uint8_t)typeRight
                         left:(const uint8_t*)left right:(const uint8_t*)right {
    [_controllerSupport setAdaptiveTriggers:controllerNumber
                                 eventFlags:eventFlags
                                   typeLeft:typeLeft
                                  typeRight:typeRight
                                       left:left
                                      right:right];
}

- (void)connectionStatusUpdate:(int)status {
    Log(LOG_W, @"Connection status update: %d", status);

    // The stats overlay takes precedence over these warnings
    if (_statsUpdateTimer != nil) {
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case CONN_STATUS_OKAY:
                [self updateOverlayText:nil];
                break;
                
            case CONN_STATUS_POOR:
                if (self->_streamConfig.bitRate > 5000) {
                    [self updateOverlayText:[LocalizationHelper localizedStringForKey:@"Slow connection to PC, Reduce your bitrate"]];
                }
                else {
                    [self updateOverlayText:[LocalizationHelper localizedStringForKey:@"Poor connection to PC"]];
                }
                break;
        }
    });
}

- (void) updatePreferredDisplayMode:(BOOL)streamActive {
#if TARGET_OS_TV
    if (@available(tvOS 11.2, *)) {
        UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
        AVDisplayManager* displayManager = [window avDisplayManager];
        
        // This logic comes from Kodi and MrMC
        if (streamActive) {
            int dynamicRange;
            
            if (LiGetCurrentHostDisplayHdrMode()) {
                dynamicRange = 2; // HDR10
            }
            else {
                dynamicRange = 0; // SDR
            }
            
            AVDisplayCriteria* displayCriteria = [[AVDisplayCriteria alloc] initWithRefreshRate:[_settings.framerate floatValue]
                                                                              videoDynamicRange:dynamicRange];
            displayManager.preferredDisplayCriteria = displayCriteria;
        }
        else {
            // Switch back to the default display mode
            displayManager.preferredDisplayCriteria = nil;
        }
    }
#endif
}

- (void) setHdrMode:(bool)enabled {
    Log(LOG_I, @"HDR is now: %s", enabled ? "active" : "inactive");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updatePreferredDisplayMode:YES];
    });
}

- (void) videoContentShown {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_spinner stopAnimating];
        [self.view setBackgroundColor:[UIColor blackColor]];

        if (@available(iOS 15.0, *)) {
            if (self->_settings.enablePIP) {
                if (self->_streamMan && self->_streamMan.videoRenderer) {
                    Log(LOG_I, @"Setting up PiP with renderer: %p", self->_streamMan.videoRenderer);
                    [self setupPiPControllerWithRenderer:self->_streamMan.videoRenderer];
                } else {
                    Log(LOG_I, @"No renderer available for PiP setup");
                }
            }
        }
    });
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}

- (void)gamepadPresenceChanged {
    if(PublicUtils.iOS26Available) return;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)keyboardConnected {
    [self enqueueKeyboardMouseConnectionTip];
}

- (void)mouseConnected {
    [self enqueueKeyboardMouseConnectionTip];
}

- (void)enqueueKeyboardMouseConnectionTip {
#if !TARGET_OS_TV
    if (!PublicUtils.isRunningOnMacAsiPadApp) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_pendingKeyboardMouseConnectionTip = YES;
            [self startStreamOnboardingIfNeeded];
        });
        return;
    }
#endif
    [GenericUtils handleKeyboardOrMouseConnectionTipIn:self];
}

- (void)mousePresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
#endif
}

- (void) streamExitRequested {
    Log(LOG_I, @"Gamepad combo requested stream exit");
    
    [self returnToMainFrame];
}

- (void)userInteractionBegan {
    // Disable hiding home bar when user is interacting.
    // iOS will force it to be shown anyway, but it will
    // also discard our edges deferring system gestures unless
    // we willingly give up home bar hiding preference.
    _userIsInteracting = YES;
    if(PublicUtils.iOS26Available) return;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)userInteractionEnded {
    // Enable home bar hiding again if conditions allow
    _userIsInteracting = NO;
    if(PublicUtils.iOS26Available) return;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)toggleStatsOverlay{
    // Toggle the values on the current in-memory settings object for a temporary effect
    _settings.statsOverlayEnabled = !_settings.statsOverlayEnabled;
    // _settings.enableGraphs = _settings.statsOverlayEnabled;
    
    // Reconfigure the UI using the current in-memory settings, without reloading from disk
    [self reConfigStreamViewRealtimeAndReloadSettings:NO reloadOnscreenWidgets:NO];
}

- (void)toggleMouseCapture{
    DataManager* dataMan = [[DataManager alloc] init];
    Settings *currentSettings = [dataMan retrieveSettings];
    if(currentSettings.localMousePointerMode.intValue == MousePointerModeCaptured){
        currentSettings.localMousePointerMode = @(MousePointerModeHidden);
    }else{
        currentSettings.localMousePointerMode = @(MousePointerModeCaptured);
    }
    
    
    [dataMan saveData];
    [self reConfigStreamViewRealtime];
}

- (void)toggleMouseVisible{
    DataManager* dataMan = [[DataManager alloc] init];
    Settings *currentSettings = [dataMan retrieveSettings];
    
    if(currentSettings.localMousePointerMode.intValue == MousePointerModeVisible){
        currentSettings.localMousePointerMode = @(MousePointerModeHidden);
    }else{
        currentSettings.localMousePointerMode = @(MousePointerModeVisible);
    }
    
    [dataMan saveData];
    [self reConfigStreamViewRealtime];
}

/*
- (NSMutableDictionary *)startGyroUpdate:(OnScreenWidgetView *)sender yawFactor:(CGFloat)yawFactor pitchFactor:(CGFloat)pitchFactor rollFactor:(CGFloat)rollFactor{
    NSMutableDictionary* gyroControlPreviousStatus = [NSMutableDictionary dictionary];

    if(!_motionHandler.motionControlStarted) [gyroControlPreviousStatus setObject:sender forKey:@"gyroControlStarter"];
    [gyroControlPreviousStatus setObject:@(_motionHandler.widgetYawFactor) forKey:@"previousYawFactor"];
    [gyroControlPreviousStatus setObject:@(_motionHandler.widgetPitchFactor) forKey:@"previousPitchFactor"];
    [gyroControlPreviousStatus setObject:@(_motionHandler.widgetRollFactor) forKey:@"previousRollFactor"];
    _motionHandler.widgetYawFactor = yawFactor;
    _motionHandler.widgetPitchFactor = pitchFactor;
    _motionHandler.widgetRollFactor = rollFactor;
    [_motionHandler startMotionUpdate];

    return gyroControlPreviousStatus;
}


- (NSMutableDictionary*)start:(CGFloat)yawFactor pitchFactor:(CGFloat)pitchFactor rollFactor:(CGFloat)rollFactor{
    NSMutableDictionary* gyroControlPreviousStatus = [NSMutableDictionary dictionary];
    if(!_motionHandler.motionControlStarted){
        [gyroControlPreviousStatus setObject:@(_motionHandler.motionControlStarted) forKey:@"gyroStarted"];
    }
    [gyroControlPreviousStatus setObject:@(_motionHandler.widgetYawFactor) forKey:@"previousYawFactor"];
    [gyroControlPreviousStatus setObject:@(_motionHandler.widgetPitchFactor) forKey:@"previousPitchFactor"];
    [gyroControlPreviousStatus setObject:@(_motionHandler.widgetRollFactor) forKey:@"previousRollFactor"];

    _motionHandler.widgetYawFactor = yawFactor;
    _motionHandler.widgetPitchFactor = pitchFactor;
    _motionHandler.widgetRollFactor = rollFactor;
    [_motionHandler startMotionUpdate];
    
    return gyroControlPreviousStatus;
}
*/

- (void)startAccelUpdate{
    [_motionHandler startAccelUpdate];
}

- (void)stopGyroUpdateWithInterruptNoneGyroInput:(BOOL)interruption{
    [_motionHandler stopMotionUpdateWithInterruptNoneGyroInput:interruption];
}

- (void)stopAccelUpdate{
    [_motionHandler stopAccelUpdate];
}

#if !TARGET_OS_TV
- (void)enablePencilHover{
    [_streamView enablePencilHover];
}

- (void)disablePencilHover{
    [_streamView disablePencilHover];
}

- (void)handleDisableSingleTouchButtonUp {
    [_streamView setAllowSingleTouchEnabled:!_singleTouchDisabled];
}

- (void)replaceBrushWithShortcut:(NSString *)shortcut{
    if(PencilHandler.shared){
        [PencilHandler.shared replaceBrushWith:shortcut];
    }
}

- (void)replaceEraserWithShortcut:(NSString *)shortcut{
    if(PencilHandler.shared){
        [PencilHandler.shared replaceEraserWith:shortcut];
    }
}

- (void)handleTouchDisableButtonUp {
    [_streamView toggleTouchDisabled:self.touchDisabled];
    AlertControllerUtil.autoCompletion = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateTransientHUDText:[LocalizationHelper localizedStringForKey:self.touchDisabled ? @"Touch input disabled" : @"Touch input enabled"]
                          position:TransientHUDPositionCenter];
        __weak StreamFrameViewController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf updateTransientHUDText:nil];
        });
    });
}

- (void)presentPressureCurveVC{
    if(_oscProfile.pressureCurveEnabled){
        PressureCurveViewController* pressureCurveVC = [[PressureCurveViewController alloc] init];
        pressureCurveVC.modalPresentationStyle = UIModalPresentationOverFullScreen;
        [self presentViewController:pressureCurveVC animated:YES completion:nil];
    }
    else{
        AlertControllerUtil.autoCompletion = true;
        [AlertControllerUtil showAlertIn:self
                                        title:@""
                                      message:[LocalizationHelper localizedStringForKey:@"Please enable pressure curve in settings menu"]
                                   withCancel:NO
                                  buttonTitle:@""
                                    countdown:2
                                       action:^{}
                                   completion:^{}];
    }
}
#endif


#if !TARGET_OS_TV
// Require a confirmation when streaming to activate a system gesture
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeAll;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    if(OnScreenWidgetView.deferScreenEdgeSysGesturesDueToOnScreenWidgets) return NO;
    if ( [_controllerSupport getConnectedGamepadCount] > 0 &&
        _userIsInteracting == NO) {
        // Autohide the home bar when a gamepad is connected
        // and the on-screen controls are disabled. We can't
        // do this all the time because any touch on the display
        // will cause the home indicator to reappear, and our
        // preferredScreenEdgesDeferringSystemGestures will also
        // be suppressed (leading to possible errant exits of the
        // stream).
        return YES;
    }
    
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (void)refreshStreamOrientationPolicyForWindow:(UIWindow *)window {
    if (@available(iOS 16.0, *)) {
        NSArray<UIWindow *> *windows = window.windowScene.windows;
        if (!windows && window) windows = @[window];
        for (UIWindow *sceneWindow in windows) {
            for (UIViewController *controller = sceneWindow.rootViewController;
                 controller != nil; controller = controller.presentedViewController) {
                [controller setNeedsUpdateOfSupportedInterfaceOrientations];
            }
        }
    }
}

- (void)captureStreamOrientationIfNeeded {
    if (!PublicUtils.isIPhone || _streamOrientationLockEnded || _streamOrientationMask != 0) return;

    UIWindow *window = self.viewIfLoaded.window ?: self.navigationController.viewIfLoaded.window;
    if (!window) return;

    _streamOrientationMask = [PublicUtils getCurrentOrientationForWindow:window];
    [self refreshStreamOrientationPolicyForWindow:window];
}

- (void)endStreamOrientationLock {
    _streamOrientationLockEnded = YES;
    if (_streamOrientationMask == 0) return;

    _streamOrientationMask = 0;
    [self refreshStreamOrientationPolicy];
}

- (void)refreshStreamOrientationPolicy {
    [self refreshStreamOrientationPolicyForWindow:_deviceWindow ?: self.viewIfLoaded.window ?: self.navigationController.viewIfLoaded.window];
}

- (BOOL)prefersPointerLocked {
    // Pointer lock breaks the UIKit mouse APIs, which is a problem because
    // GCMouse is horribly broken on iOS 14.0 for certain mice. Only lock
    // the cursor if there is a GCMouse present.
    return ([GCMouse mice].count > 0) && [_settings localMousePointerMode].intValue == MousePointerModeCaptured && !PencilHandler.isDrawing;
}

#endif

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    BOOL switchWidgetLayout = _independentLayoutSwitchPending || [_streamView needsWidgetLayoutReloadForViewportSize:size];
    if (switchWidgetLayout) {
        // Persist the active slot against the OLD viewport before replacing it.
        [_streamView saveStreamingGameProfileChanges];
        _independentLayoutSwitchPending = YES;
        _widgetCanvas.hidden = YES;
        _embeddedWidgetCanvas.hidden = YES;
    }
    [self logStreamViewport:@"rotation-begin"];
    NSUInteger resizeGeneration = ++_viewResizeGeneration;
    _streamViewportTransitioning = YES;
    ++_magnifierRestoreGeneration;
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [_scrollView.layer removeAllAnimations];
    // Keep the video container's current size during UIKit's rotation animation.
    // Its final geometry is applied below, without interpolating the video frame.
    _scrollView.autoresizingMask = UIViewAutoresizingNone;
    [UIView performWithoutAnimation:^{
        // Use only the last settled coordinate system until rotation completes.
        [self->_scrollView setZoomScale:1.0f animated:NO];
        self->_scrollView.contentOffset = self->_appliedRestingOffset;
        [self syncMagnifierStateFromScrollView];
    }];
    void (^finishViewportTransition)(id<UIViewControllerTransitionCoordinatorContext>) = ^(id<UIViewControllerTransitionCoordinatorContext> context) {
        if (resizeGeneration != self->_viewResizeGeneration) return;
        // Use the final viewport, including the restored viewport on cancellation.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (resizeGeneration != self->_viewResizeGeneration) return;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                [self.view layoutIfNeeded];
                [self handleViewResize];
                // Reconfiguration restores the container's flexible autoresizing mask.
                if (switchWidgetLayout) self->_independentLayoutReloadScheduled = YES;
                [self reConfigStreamViewRealtimeAndReloadSettings:YES reloadOnscreenWidgets:switchWidgetLayout];
                [self updateMagnifierViewportMetrics];
                self->_streamViewportTransitioning = NO;
                // Both view and video now have final dimensions. Establish the
                // new virtual zero before reset so it is added exactly once.
                self->_appliedVirtualStreamOffset = [self virtualStreamViewOffsetForScale:1.0f];
                [self resetMagnifierStreamViewWithAnimated:NO];
                [self logStreamViewport:@"rotation-settled"];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (resizeGeneration == self->_viewResizeGeneration) [self logStreamViewport:@"rotation-after-250ms"];
                });
            }];
            [CATransaction commit];
        });
    };
    BOOL registeredViewportTransition = [coordinator animateAlongsideTransition:nil completion:finishViewportTransition];
    if (!registeredViewportTransition) {
        dispatch_async(dispatch_get_main_queue(), ^{ finishViewportTransition(nil); });
    }
    
    if (switchWidgetLayout) {
        // The new direction loads its own full sequence after geometry settles.
    } else if (_widgetCanvas) {
        [_widgetCanvas transitionToHostSize:size coordinator:coordinator];
        [_embeddedWidgetCanvas transitionToHostSize:size coordinator:coordinator];
    } else {
        [OnScreenWidgetView transitionWidgetsInView:self.view toSize:size coordinator:coordinator];
    }

    dispatch_time_t delay = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC));
    dispatch_after(delay, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [self->_streamMan setNeedRequeuing:true];
    });

}

- (void)controllerArrivalWithPlayerIndex:(int8_t)index{
#if !TARGET_OS_TV
    if(index == 0 && _oscProfile.gamepadOverlayEnabled){
        if (@available(iOS 13.0, *)) {
            [self loadAbstractGamepadOverlayIfNeeded];
        }
    }
#endif
}

#if !TARGET_OS_TV
// Temporary onboarding suppression never changes the profile's overlay preference.
- (BOOL)shouldShowGamepadOverlay {
    NSString *profileName = _onboardingWidgetProfileName ?: _oscProfile.name;
    BOOL embedWithDefaultLayout = _onboardingWidgetProfileName
        ? _onboardingWidgetProfileEmbedsDefaultLayout : _oscProfile.embedWithDefaultLayout;
    BOOL onboardingPending = [StreamViewOnboarding shouldSuppressGamepadOverlayForWidgetProfileName:profileName embedWithDefaultLayout:embedWithDefaultLayout inView:self.view];
    return !_streamOnboarding.superview && !onboardingPending &&
        OnScreenWidgetView.gamepadOverlayFLag && [_controllerSupport getConnectedGamepadCount] > 0;
}

- (void)updateGamepadOverlayVisibilityForOnboarding {
    BOOL shouldShow = [self shouldShowGamepadOverlay];
    _virtualGamepadOverlay.hidden = !shouldShow;
    if (shouldShow && !_virtualGamepadOverlay) [self loadAbstractGamepadOverlayIfNeeded];
}

- (void)toggleGamepadOverlayWithOverlayEnabled:(BOOL)overlayEnabled API_AVAILABLE(ios(13.0)){
    OnScreenWidgetView.gamepadOverlayFLag = overlayEnabled;
    OnScreenWidgetView.profileChangedDuringStreaming = true;

    if(overlayEnabled) [self loadAbstractGamepadOverlayIfNeeded];
    else {
        [_virtualGamepadOverlay removeFromSuperview];
        _virtualGamepadOverlay = nil;
    }
}

- (void)loadAbstractGamepadOverlayIfNeeded API_AVAILABLE(ios(13.0)){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        
        if (self->_virtualGamepadOverlay != nil) {
            [self updateGamepadOverlayVisibilityForOnboarding];
            return;
        }
        if (self.view.window == nil) return;
        
        BOOL usesXboxFaceButtons = self->_settings.emulatedControllerType.intValue == LI_CTYPE_XBOX;
        
        // CGFloat maxWidth = MIN(CGRectGetWidth(self.view.bounds) * 0.72, 620);
        // CGFloat standardWidth = MAX(420, maxWidth);
        
        CGFloat standardWidth = PublicUtils.isIPhone ? 165 : 200;
        
        CGFloat standardhHeight = standardWidth / 1.82;
        CGRect overlayFrame = CGRectMake(0, 0, standardWidth, standardhHeight);
        
        AbstractGamepadOverlayView *overlayView = [[AbstractGamepadOverlayView alloc] initWithFrame:overlayFrame usesPlayStationFaceButtons:!usesXboxFaceButtons];
        overlayView.closeButtonDelegate = self;
        overlayView.center = CGPointMake(self.view.bounds.size.width-standardWidth/2-20, self.view.bounds.size.height-standardhHeight/2-20);
        overlayView.userInteractionEnabled = YES;
        // Set visibility before attaching: controller arrival can precede guide installation.
        overlayView.hidden = ![self shouldShowGamepadOverlay];
        [self.view addSubview:overlayView];
        [overlayView registerUserInteraction];
        [overlayView scheduleCloseButtonHideIfNeeded];
        
        self->_virtualGamepadOverlay = overlayView;
        [self updateGamepadOverlayVisibilityForOnboarding];
    });
}
#endif

- (void)startStreamViewInteractionTimer {
    [_streamView startInteractionTimer];
}

- (void)dealloc {
    if (VLSharedStreamFrameViewController == self) {
        VLSharedStreamFrameViewController = nil;
    }
    NSLog(@"dealloc StreamFrameViewController %f", CACurrentMediaTime());
}

- (void)setupTimer {
    TemporarySettings* tempSettings = [[[DataManager alloc] init] getSettings];  //StreamFrameViewController retrieve the settings here.
    safeTimer = [[SafeTimer alloc] initWithInterval:1.0/tempSettings.framerate.intValue delay:0 queueLabel:@"streamview.timer" handler:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            LiSendKeyboardEvent(0xFF, KEY_ACTION_UP, 0);
            // LiSendTouchEvent(LI_TOUCH_EVENT_UP, 200, 1, 1, 0, 0, 0, 0);
        });
    }];
}


@end
