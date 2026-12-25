//
//  StreamView.m
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.

//  Modified by True砖家 since 2024.6.1
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

#import "StreamView.h"
#include <Limelight.h>
#import "AppDelegate.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "Plot.h"
#import "ControllerSupport.h"
#import "KeyboardSupport.h"
#import "VoidLink-Swift.h"
#import "NativeTouchPointer.h"
#if !TARGET_OS_TV
#import "NativeTouchHandler.h"
#import "PureNativeTouchHandler.h"
#import "RelativeTouchHandler.h"
#import "AbsoluteTouchHandler.h"
#import "CustomTapGestureRecognizer.h"
#endif
#import "KeyboardInputField.h"
#import "LocalizationHelper.h"
#import "StreamFrameViewController.h"
#import "SceneDelegate.h"


#if TARGET_OS_TV
@interface StreamView() <X1KitMouseDelegate, UITextFieldDelegate>
#else
@interface StreamView() <X1KitMouseDelegate, UITextFieldDelegate, UIPointerInteractionDelegate, UIGestureRecognizerDelegate, InputAccessoryBarDelegate>
#endif
@property (weak, nonatomic) StreamFrameViewController* streamFrameVC;
#if !TARGET_OS_TV
@property (nonatomic) NSUInteger onboardingProfileReloadGeneration;
#endif
@property (assign, atomic, readwrite) StreamInputGeometry inputGeometry;
@end


static const double X1_MOUSE_SPEED_DIVISOR = 2.5;

/*
 Stream Video has been moved out of this class to _renderView in StreamFrameViewController.
 */
@implementation StreamView {
    
    TemporarySettings* settings;
        
    KeyboardInputField* keyInputField;
    BOOL isInputingText;
    bool dockedKeyboardActionDetected;
#if TARGET_OS_TV
    BOOL tvOSRemoteTextInputLoopActive;
    UILabel* tvOSRemoteTextInputTip;
#endif
    
    bool isPencilHovering;
    NSMutableSet* keysDown;

    // iOS 13.4 mouse support
    NSInteger lastMouseButtonMask;
    float lastMouseX;
    float lastMouseY;
    CGPoint lastScrollTranslation;
    
    // Citrix X1 mouse support
    X1Mouse* x1mouse;
    double accumulatedMouseDeltaX;
    double accumulatedMouseDeltaY;
    
    int localMousePointerMode;
    
    TouchMode touchMode;
    UIResponder* touchHandler;
    UIResponder* sessionTouchHandler;

    NSTimer* interactionTimer;
    BOOL hasUserInteracted;

    NSDictionary<NSString *, NSNumber *> *dictCodes;
#if !TARGET_OS_TV
    CustomTapGestureRecognizer *keyboardToggleRecognizer;
    UIPinchGestureRecognizer *trackpadPinchRecognizer;
    CGFloat lastTrackpadPinchScale;
    double scrollRemainderX;
    double scrollRemainderY;
    CGPoint lastViewportPoint;
    BOOL hasViewportPoint;
#endif
    UIPanGestureRecognizer *discreteMouseWheelRecognizer;
    UIPanGestureRecognizer *continuousMouseWheelRecognizer;
#if !TARGET_OS_TV && (defined(__IPHONE_16_1) || defined(__TVOS_16_1))
    UIHoverGestureRecognizer *stylusHoverRecognizer;
#endif
    CGFloat designatedSoftKeyboardHeight;
    bool keyboardHeightDesignatedForLandscape;
    BOOL tapKeyboardActive;
    CGFloat keyboardTapY;
    CGRect keyboardBaselineVideoRect;
    BOOL keyboardLiftedByCursorMode; // the soft keyboard is open in touchpad Zoom mode, placed around the cursor
    CGRect cursorKeyboardFrame; // latest keyboard end frame (screen coordinates) seen in that mode
    UILabel* keyboardToggleTip;
    
    UIKeyModifierFlags comboKeyModifierFlags;
    
    WidgetSizeTransition _widgetSizeTransition;
    OSCProfilesManager* oscProfileMan;
    NSDictionary<NSNumber *, NSNumber *> *_embeddedWidgetSequences;
    BOOL _prefersSpecializedIPhonePortraitDefaultLayout;
    BOOL _usingSpecializedIPhonePortraitDefaultLayout;
    OSCLayoutOrientation _loadedWidgetLayoutOrientation;
    NSString *_loadedWidgetProfileName;
    OSCProfile *_bundledSpecializedIPhonePortraitDefaultLayout;
}

@synthesize streamAspectRatio = _streamAspectRatio;

- (void)updateInputGeometry {
    StreamInputGeometry geometry = StreamInputGeometryMake(self.bounds, _streamAspectRatio);
    StreamInputGeometry previous = self.inputGeometry;
    if (!CGRectEqualToRect(geometry.bounds, previous.bounds) ||
        !CGRectEqualToRect(geometry.videoRect, previous.videoRect)) {
        self.inputGeometry = geometry;
    }
}

- (void)setStreamAspectRatio:(CGFloat)aspectRatio {
    if (!(aspectRatio > 0) || !isfinite(aspectRatio)) return;
    _streamAspectRatio = aspectRatio;
    [self updateInputGeometry];
#if !TARGET_OS_TV
    self.pencilHandler.streamAspectRatio = aspectRatio;
#endif
}

- (void)setBounds:(CGRect)bounds {
    [super setBounds:bounds];
    [self updateInputGeometry];
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];
    [self updateInputGeometry];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateInputGeometry];

    if (keyboardToggleTip.superview == self) {
        // Scale the entire tip from its untransformed layout size, including text and corners.
        CGFloat maxWidth = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds)) * 0.95;
        CGFloat width = CGRectGetWidth(keyboardToggleTip.bounds);
        CGFloat scale = width > 0 && maxWidth > 0 ? MIN(1.0, maxWidth / width) : 1.0;
        keyboardToggleTip.transform = CGAffineTransformMakeScale(scale, scale);
    }
}

- (void) setupStreamViewWithControllerSupport:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
            streamConfig:(StreamConfiguration*)streamConfig
             gameProfile:(OSCProfile* )profile
 streamFrameTopLayerView:(UIView* )topLayerView{
    if(!self.streamFrameVC) self.streamFrameVC = (StreamFrameViewController* )[PublicUtils parentViewControllerForView:self];

#if TARGET_OS_TV
    [[NSNotificationCenter defaultCenter] removeObserver:self name:VoidLinkTvOSRemoteMenuTappedNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:VoidLinkTvOSRemotePlayPauseTappedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(tvOSRemoteMenuTapped:) name:VoidLinkTvOSRemoteMenuTappedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(tvOSRemotePlayPauseTapped:) name:VoidLinkTvOSRemotePlayPauseTappedNotification object:nil];
#endif
    
    self->comboKeyModifierFlags = (UIKeyModifierControl|UIKeyModifierAlternate|UIKeyModifierShift);

    self->_streamFrameTopLayerView = topLayerView;
    self->_interactionDelegate = interactionDelegate;
    // A settings/viewport reconfiguration must not restore the pre-resolution-change ratio.
    if (!(self.streamAspectRatio > 0)) {
        self.streamAspectRatio = (CGFloat)streamConfig.width / (CGFloat)streamConfig.height;
    }
    _widgetSizeTransition = WidgetSizeTransitionKeepWidgetSize;
    
    settings = [[[DataManager alloc] init] getSettings];
    
    localMousePointerMode = streamConfig.localMousePointerMode;
#if !TARGET_OS_TV
    if (localMousePointerMode == MousePointerModeCaptured) [self stopFreePointerEdgePan];
#endif
    
    keysDown = [[NSMutableSet alloc] init];
    keyInputField = [IMEHelper makeInputField];
    [self addSubview:keyInputField];
    
    isInputingText = false;
    [self refreshKeyboardToggleRecognizer:settings.keyboardToggleFingers.intValue]; //will be
    keyboardToggleTip = [[UILabel alloc] init];
    // keyboardToggleTip.frame = CGRectMake(0, 0, 35, 100);
    keyboardToggleTip.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.5];
    keyboardToggleTip.text = [LocalizationHelper localizedStringForKey:@"Tap where you're going to input text, view will be lifted automatically  "];
    keyboardToggleTip.font = [UIFont systemFontOfSize:25];
    keyboardToggleTip.textAlignment = NSTextAlignmentCenter;
    keyboardToggleTip.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.9];
    keyboardToggleTip.userInteractionEnabled = false;
    keyboardToggleTip.numberOfLines = 1;
    keyboardToggleTip.layer.cornerRadius = 10;
    keyboardToggleTip.clipsToBounds = true;
    
    designatedSoftKeyboardHeight = settings.softKeyboardHeight * [PublicUtils screenForView:self].bounds.size.height;
    keyboardHeightDesignatedForLandscape = designatedSoftKeyboardHeight != 0;
    
    // if(touchMode == TouchModeNativeOnly) [self addGestureRecognizer:keyboardToggleRecognizer]; //keep legacy approach in pure native mode
    // else [self->streamFrameTopLayerView addGestureRecognizer:keyboardToggleRecognizer]; //add to the superview in other modes
    
    // [self->streamFrameTopLayerView addGestureRecognizer:keyboardToggleRecognizer]; //add to the superview in other modes
    
#if TARGET_OS_TV
    self->touchHandler = nil;
#else
    
    PencilHandler.shared = [[PencilHandler alloc] initWithStreamView:self settings:settings];
    _pencilHandler = PencilHandler.shared;

    // iOS uses touch Mode depending on user preference
    [self updateTouchHandlerWithProfile:profile];
    
    // we'll render on-screen controls on the toplayer too:
    _onScreenControls = [[OnScreenControls alloc] initWithView:self->_streamFrameTopLayerView controllerSup:controllerSupport streamConfig:streamConfig];  // don't delete, this is mandatory
    // OnScreenControls.shared = _onScreenControls;
    /*
    // here we pass the tap recognizer to the onscreencontrols obj
    if (touchMode == TouchModeRelative){
        RelativeTouchHandler* relativeTouchHandler = (RelativeTouchHandler*) touchHandler;
        onScreenControls.mouseRightClickTapRecognizer = relativeTouchHandler.mouseRightClickTapRecognizer;
    } */
    
    OnScreenControlsLevel level = (OnScreenControlsLevel)[settings.onscreenControls integerValue];
    if (touchMode != TouchModeRelative && touchMode != TouchModeNative ) {
        Log(LOG_I, @"On-screen controls disabled in non-relative touch mode");
        [_onScreenControls setLevel:OnScreenControlsLevelOff];
        
        //pass touchesCaptureByOnScreenButtons Set to the native touchhandler, this NSSet is init witihin onscreencontrols class, don't do it again in native touch handler class
        [OnScreenControls.touchesCapturedByOnScreenControls removeAllObjects]; // reset the attribute to nil
        
        /*
        if(touchMode == TouchModeNative){
            NativeTouchHandler* nativeTouchHandler = (NativeTouchHandler* )touchHandler;
            nativeTouchHandler.touchesCapturedByOnScreenButtons = onScreenControls.touchesCapturedByOnScreenButtons;
            touchHandler = nativeTouchHandler;
        }; // pass touchHandler to onScreenControl
         */
    }
    //else if (level == OnScreenControlsLevelAuto) {
    else if (false) { // level auto cancelled in settings
        [controllerSupport initAutoOnScreenControlMode:_onScreenControls];
    }
    else {
        Log(LOG_I, @"Setting manual on-screen controls level: %d", (int)level);
        [_onScreenControls setLevel:level];
    }
    // UIKit owns visible pointer buttons and handles mice GCMouse doesn't recognize.
    if (@available(iOS 13.4, *)) {
        [self addInteraction:[[UIPointerInteraction alloc] initWithDelegate:self]];
        
        UIPanGestureRecognizer *discreteMouseWheelRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseWheelMovedDiscrete:)];
        discreteMouseWheelRecognizer.maximumNumberOfTouches = 0;
        discreteMouseWheelRecognizer.allowedScrollTypesMask = UIScrollTypeMaskDiscrete;
        discreteMouseWheelRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
        [self addGestureRecognizer:discreteMouseWheelRecognizer];
        
        UIPanGestureRecognizer *continuousMouseWheelRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseWheelMovedContinuous:)];
        continuousMouseWheelRecognizer.maximumNumberOfTouches = 0;
        continuousMouseWheelRecognizer.allowedScrollTypesMask = UIScrollTypeMaskContinuous;
        continuousMouseWheelRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
        [self addGestureRecognizer:continuousMouseWheelRecognizer];

        trackpadPinchRecognizer = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(trackpadPinched:)];
        trackpadPinchRecognizer.delegate = self;
        [self addGestureRecognizer:trackpadPinchRecognizer];
        hasViewportPoint = NO;
        
        isPencilHovering = false;
    }
    
    
#if defined(__IPHONE_16_1) || defined(__TVOS_16_1)
    if (@available(iOS 16.1, *)) {
        UIHoverGestureRecognizer *stylusHoverRecognizer = [[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(sendStylusHoverEvent:)];
        stylusHoverRecognizer.allowedTouchTypes = @[@(UITouchTypePencil)];
        [self addGestureRecognizer:stylusHoverRecognizer];
    }
#endif
#endif
    
    x1mouse = [[X1Mouse alloc] init];
    x1mouse.delegate = self;
    
    if (settings.btMouseSupport) {
        [x1mouse start];
    }
    
    // This is critical to ensure keyboard events are delivered to this
    // StreamView and not our parent UIView, especially on tvOS.
    [self becomeFirstResponder];
}

- (void)updateTouchHandlerWithProfile:(OSCProfile* )profile{
#if TARGET_OS_TV
    touchMode = TouchModeDisabled;
    self->touchHandler = nil;
    sessionTouchHandler = nil;
    (void)profile;
#else
    if ([sessionTouchHandler isKindOfClass:[RelativeTouchHandler class]]) {
        hasViewportPoint = NO;
        lastTrackpadPinchScale = 0;
        [(RelativeTouchHandler*)sessionTouchHandler reset];
    }
    touchMode = profile.touchMode;
    switch (touchMode) {
        case TouchModeNative:
            keyboardToggleRecognizer.immediateTriggering = false;
            self->touchHandler = [[NativeTouchHandler alloc] initWithView:self settings:settings profile:profile];
            [(NativeTouchHandler* )touchHandler setAllowSingleTouchEnabled:!_streamFrameVC.singleTouchDisabled];
            break;
        case TouchModeNativeOnly:
            keyboardToggleRecognizer.immediateTriggering = false;
            self->touchHandler = [[PureNativeTouchHandler alloc] initWithView:self settings:settings profile:profile];
            break;
        case TouchModeRelative:
            self->touchHandler = [[RelativeTouchHandler alloc] initWithView:self andSettings:settings];
            keyboardToggleRecognizer.immediateTriggering = false;
            // if(settings.onscreenControls.intValue == OnScreenControlsLevelCustom) keyboardToggleRecognizer.numberOfTouchesRequired = 3; //deprecated: fixing keyboard taps to 3, in order to invoke OSC rebase in stream view by 4-finger tap.
            break;
        case TouchModeAbsolute:
            self->touchHandler = [[AbsoluteTouchHandler alloc] initWithView:self andSettings:settings];
            keyboardToggleRecognizer.immediateTriggering = true; //triggers signal in touchesBegan callback stage
            break;
        case TouchModeDisabled:
            self->touchHandler = nil;
            keyboardToggleRecognizer.immediateTriggering = false;
            break;
        default:
            break;
    }
    sessionTouchHandler = touchHandler;
    if(_streamFrameVC.touchDisabled) touchHandler = nil;
#endif
}

- (void)refreshKeyboardToggleRecognizer:(uint8_t)numberOfTouches{
#if TARGET_OS_TV
    (void)numberOfTouches;
#else
    [self->_streamFrameTopLayerView removeGestureRecognizer:keyboardToggleRecognizer];
    keyboardToggleRecognizer = [[CustomTapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleKeyboard)];
    keyboardToggleRecognizer.numberOfTouchesRequired = numberOfTouches; //will be changed accordinly by touch modes.
    keyboardToggleRecognizer.tapDownTimeThreshold = 0.2; // tap down time threshold in seconds.
    keyboardToggleRecognizer.delaysTouchesBegan = NO;
    keyboardToggleRecognizer.delaysTouchesEnded = NO;
    [self->_streamFrameTopLayerView addGestureRecognizer:keyboardToggleRecognizer];
    keyboardToggleRecognizer.touchCapturingView = self;
#endif
}

// Touchpad Zoom pans vertically to reveal the cursor without moving the stream view's frame.
- (BOOL)cursorKeyboardModeActive {
#if TARGET_OS_TV
    return NO;
#else
    return touchMode == TouchModeRelative && settings.trackpadGestureMode.integerValue == TrackpadGestureModeZoomViewport
        && [self.superview isKindOfClass:[UIScrollView class]];
#endif
}

#if !TARGET_OS_TV
- (void)updateCursorKeyboardOcclusionWithNotification:(NSNotification *)notification {
    cursorKeyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    [self updateCursorKeyboardOcclusion];
}

// Distance from the scroll view's bottom to the top of the soft keyboard toolbar's buttons, measured where the bar
// actually is on screen, or 0 if it can't be measured (no toolbar, or not moved into place yet). The reported keyboard
// frame isn't enough on its own: on iPadOS it starts above the toolbar, which left a gap above the bar.
- (CGFloat)measuredKeyboardToolbarOcclusionIn:(UIView *)container scrollFrame:(CGRect)scrollFrame {
    if (@available(iOS 13.0, *)) {
        UIView* accessoryView = keyInputField.inputAccessoryView;
        if (![accessoryView isKindOfClass:[InputAccessoryBar class]] || !accessoryView.window) return 0;
        InputAccessoryBar* bar = (InputAccessoryBar*)accessoryView;
        CGRect barInContainer = [bar convertRect:bar.bounds toCoordinateSpace:container];
        if (!CGRectIntersectsRect(barInContainer, scrollFrame)) return 0;
        CGFloat visibleTop = CGRectGetMinY(barInContainer) + bar.visibleContentTopInset;
        if (visibleTop <= CGRectGetMinY(scrollFrame) || visibleTop >= CGRectGetMaxY(scrollFrame) - 1) return 0;
        return CGRectGetMaxY(scrollFrame) - visibleTop;
    }
    return 0;
}

- (void)updateCursorKeyboardOcclusion {
    UIScrollView* scrollView = (UIScrollView*)self.superview;
    UIView* container = scrollView.superview;
    CGRect keyboardFrame = cursorKeyboardFrame;
    CGFloat occlusion = 0;
    if (container) {
        UIScreen* screen = [PublicUtils screenForView:self];
        CGRect keyboardInContainer = [screen.coordinateSpace convertRect:keyboardFrame toCoordinateSpace:container];
        CGRect scrollFrame = scrollView.frame;
        if (CGRectIntersectsRect(keyboardInContainer, scrollFrame)) {
            occlusion = CGRectGetMaxY(scrollFrame) - MAX(CGRectGetMinY(keyboardInContainer), CGRectGetMinY(scrollFrame));
        }
        // Honor the user's designated landscape keyboard height (Others > Soft Keyboard Height), which exists because
        // iOS doesn't always report the real keyboard height.
        BOOL useDesignatedKeyboardHeight = keyboardHeightDesignatedForLandscape;
        if (@available(iOS 13.0, *)) useDesignatedKeyboardHeight = useDesignatedKeyboardHeight && PublicUtils.isLandscape;
        if (occlusion > 0 && useDesignatedKeyboardHeight) {
            CGFloat toolbarHeight = settings.showKeyboardToolbar ? GenericUtils.inputAccessoryBarHeight : 0;
            occlusion = MAX(occlusion, designatedSoftKeyboardHeight + toolbarHeight);
        }
        // A hardware keyboard may leave only the accessory bar overlapping this window.
        CGFloat toolbarOcclusion = [self measuredKeyboardToolbarOcclusionIn:container scrollFrame:scrollFrame];
        if (toolbarOcclusion > 0) occlusion = toolbarOcclusion; // flush with the toolbar's buttons
        // small margin so the bottom of the video isn't tucked under the keyboard bar's edge
        else if (occlusion > 0) occlusion += 8;
        occlusion = MIN(MAX(occlusion, 0), CGRectGetHeight(scrollFrame) * 0.85);
    }
    [RelativeTouchGestureHandler updateKeyboardOcclusion:occlusion];
}

static CGFloat TapKeyboardLift(CGRect video, CGFloat tapY, CGFloat keyboardTop,
                               CGFloat safeTop, CGFloat marginRatio) {
    CGFloat bottom = CGRectGetMaxY(video);
    if (CGRectIsEmpty(video) || bottom <= keyboardTop) return 0;

    CGFloat height = CGRectGetHeight(video);
    CGFloat target = MIN(bottom, MAX(CGRectGetMinY(video), tapY));
    CGFloat lift = MAX(0, MIN(bottom, target + height * marginRatio) - keyboardTop);
    // Prefer keeping the entire video visible when it fits. For taller streams
    // the input location takes priority, even if the top has to be clipped.
    if (height <= keyboardTop - safeTop) {
        lift = MIN(lift, MAX(0, CGRectGetMinY(video) - safeTop));
    }
    return lift;
}

- (void)updateTapKeyboardLift:(NSNotification *)notification {
    UIView *container = self.streamFrameTopLayerView;
    UIScreen *screen = [PublicUtils screenForView:self];
    CGRect frame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect bounds = container.bounds;
    BOOL portrait = CGRectGetHeight(bounds) > CGRectGetWidth(bounds);
    BOOL validFrame = !CGRectIsEmpty(frame) && isfinite(frame.origin.x) && isfinite(frame.origin.y)
        && isfinite(frame.size.width) && isfinite(frame.size.height);
    CGRect keyboard = validFrame ? [screen.coordinateSpace convertRect:frame toCoordinateSpace:container] : CGRectZero;
    // Offscreen frames occur during dismissal. Only fall back for a missing/invalid show frame.
    if (validFrame) {
        if (!CGRectIntersectsRect(bounds, keyboard)) return;
    } else if (!portrait || ![notification.name isEqualToString:UIKeyboardWillShowNotification]) {
        return;
    }

    CGFloat screenHeight = CGRectGetHeight(screen.bounds);
    CGFloat toolbar = settings.showKeyboardToolbar ? GenericUtils.inputAccessoryBarHeight : 0;
    CGFloat keyboardTop = CGRectGetMinY(keyboard);
    BOOL useDesignated = !portrait && keyboardHeightDesignatedForLandscape;
    if (@available(iOS 13.0, *)) useDesignated = useDesignated && PublicUtils.isLandscape;
    designatedSoftKeyboardHeight = settings.softKeyboardHeight * screenHeight;
    // A docked portrait iPad keyboard can legitimately occupy less than a third of the screen.
    if (portrait) {
        if (!validFrame || keyboardTop <= CGRectGetMinY(bounds)) {
            keyboardTop = CGRectGetMidY(bounds) - toolbar;
        }
    } else if (useDesignated) {
        keyboardTop = CGRectGetMaxY(bounds) - designatedSoftKeyboardHeight - toolbar;
    } else if (CGRectGetHeight(frame) < screenHeight / 3 + toolbar ||
               CGRectGetHeight(frame) > screenHeight * 0.8 + toolbar) {
        keyboardTop = CGRectGetMaxY(bounds) - screenHeight * 0.5 - toolbar;
    }

    CGFloat safeTop = CGRectGetMinY(container.bounds) + container.safeAreaInsets.top;
    CGFloat lift = TapKeyboardLift(keyboardBaselineVideoRect, keyboardTapY, keyboardTop,
                                   safeTop, useDesignated ? 0.1 : 0.15);
    CGRect lifted = CGRectOffset(_originalFrame, 0, -lift);
    if (CGRectEqualToRect(self.frame, lifted)) return;
    self.frame = lifted;
    [self liftMetalVideoViewIfNeeded:lift];
}
#endif

- (void)keyboardWillShow:(NSNotification *)notification{
#if TARGET_OS_TV
    (void)notification;
#else
    // Keyboard notifications are process-wide. Only our active text field may
    // lift the stream; scene/rotation notifications can otherwise enter the
    // legacy fallback with no tap position and move the whole view offscreen.
    NSNumber *localKeyboard = notification.userInfo[UIKeyboardIsLocalUserInfoKey];
    if (!keyInputField.isFirstResponder || !self.window || keyInputField.window != self.window ||
        (localKeyboard && !localKeyboard.boolValue)) {
        NSLog(@"[StreamKeyboard] ignored show: ownResponder=%d sameWindow=%d local=%@ frame=%@",
              keyInputField.isFirstResponder, keyInputField.window == self.window,
              localKeyboard, NSStringFromCGRect([notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]));
        return;
    }
    // NSLog(@"keyboard will show markmark %f", CACurrentMediaTime());
    dockedKeyboardActionDetected = true;
    NSLog(@"keyboard will show markmark %d", isInputingText);
    
    if (tapKeyboardActive) {
        [self updateTapKeyboardLift:notification];
        return;
    }
    if([self cursorKeyboardModeActive] && keyInputField.isFirstResponder){
        BOOL justOpened = !keyboardLiftedByCursorMode;
        keyboardLiftedByCursorMode = YES;
        isInputingText = true;
        [self updateCursorKeyboardOcclusionWithNotification:notification];
        // the toolbar is moved into place during this notification; measure it once it has been
        dispatch_async(dispatch_get_main_queue(), ^{
            if(self->keyboardLiftedByCursorMode && self->keyInputField.isFirstResponder) [self updateCursorKeyboardOcclusion];
        });
        if(justOpened){
            [self refreshKeyboardToggleRecognizer:settings.keyboardToggleFingers.intValue];
            if(keyboardToggleTip.superview && !keyboardToggleTip.hidden) [OnScreenWidgetView restoreFromTemporaryHideAll];
            [keyboardToggleTip removeFromSuperview];
        }
        return;
    }

    if(settings.liftStreamViewForKeyboard){
        isInputingText = YES;
        tapKeyboardActive = YES;
        // Capture both in the top layer before moving the stream or replacing the recognizer.
        _originalFrame = self.frame;
        UIView *container = self.streamFrameTopLayerView;
        keyboardTapY = CGRectGetHeight(container.bounds) - keyboardToggleRecognizer.lowestTouchPointHeight;
        CGRect video = self.inputGeometry.videoRect;
        keyboardBaselineVideoRect = [self convertRect:CGRectIsEmpty(video) ? self.bounds : video toView:container];
        [self updateTapKeyboardLift:notification];

        [self refreshKeyboardToggleRecognizer:settings.keyboardToggleFingers.intValue];
        if(keyboardToggleTip.superview && !keyboardToggleTip.hidden) [OnScreenWidgetView restoreFromTemporaryHideAll];
        [keyboardToggleTip removeFromSuperview];
    }
    NSLog(@"keyboard will show %f", CACurrentMediaTime());
#endif
}

- (void)keyboardDidChangeFrame{
#if !TARGET_OS_TV
    // re-measure with the keyboard and toolbar at rest (after opening or changing height)
    if(keyboardLiftedByCursorMode && keyInputField.isFirstResponder) [self updateCursorKeyboardOcclusion];
#endif
}

- (void)handleNonStandardKeyboard:(NSNotification *)notification{
#if !TARGET_OS_TV
    // Recalculate from the original anchor when the predictive bar or input method changes.
    if(keyboardLiftedByCursorMode && keyInputField.isFirstResponder) [self updateCursorKeyboardOcclusionWithNotification:notification];
    else if (tapKeyboardActive && keyInputField.isFirstResponder && self.window && keyInputField.window == self.window) {
        NSNumber *local = notification.userInfo[UIKeyboardIsLocalUserInfoKey];
        if (!local || local.boolValue) [self updateTapKeyboardLift:notification];
    }
#endif
    dispatch_time_t delayTime = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC));
    dispatch_after(delayTime, dispatch_get_main_queue(), ^{// Code to execute after the delay
        if(!self->dockedKeyboardActionDetected){
            if(self->keyboardToggleTip.superview && !self->keyboardToggleTip.hidden) [OnScreenWidgetView restoreFromTemporaryHideAll];
            if(!self->isInputingText) [self keyboardWillHide];
            [self refreshKeyboardToggleRecognizer:self->settings.keyboardToggleFingers.intValue];
            self->dockedKeyboardActionDetected = false;
            // [self->_streamFrameVC setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
        }
        [self->keyboardToggleTip removeFromSuperview];
        return;
    });

    /*
    dispatch_time_t delayTime = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC));
    dispatch_after(delayTime, dispatch_get_main_queue(), ^{// Code to execute after the delay
        if(!self->dockedKeyboardActionDetected){
            [self->keyboardToggleTip removeFromSuperview];
            self->dockedKeyboardActionDetected = false;
            self->isInputingText = !self->isInputingText;
            [self->keyInputField removeFromSuperview];
            
            AlertControllerUtil.autoCompletion = true;
            [AlertControllerUtil showAlertIn:self->_streamFrameVC
                                            title:@""
                                          message:[LocalizationHelper localizedStringForKey:@"Floating keyboard not supported"]
                                       withCancel:NO
                                      buttonTitle:@""
                                        countdown:1
                                           action:^{}
                                       completion:^{}];

        }
    });
     */
}

- (UIViewController *)parentViewController {
    UIResponder *responder = self;
    while (responder) {
        if ([responder isKindOfClass:[UIViewController class]]) {
            return (UIViewController *)responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

// this method also deals with recovering streamview when local keyboard is turned off
- (void)keyboardWillHide{
#if TARGET_OS_TV
    return;
#else
    if (@available(iOS 13.0, *)) {
        InputAccessoryBar* bar = (InputAccessoryBar* ) keyInputField.inputAccessoryView;
        if(bar) [bar releasePressedKeys];
    }
    
    dockedKeyboardActionDetected = true;
    // NSLog(@"keyboard will hide markmark %f", CACurrentMediaTime());

    keyboardToggleRecognizer.numberOfTouchesRequired = settings.keyboardToggleFingers.intValue; // reset this number
    if(keyboardLiftedByCursorMode){
        // the stream view's frame was never moved in this mode; give the full viewport back to the zoom handler
        keyboardLiftedByCursorMode = NO;
        [RelativeTouchGestureHandler updateKeyboardOcclusion:0];
    }
    else if(tapKeyboardActive){
        tapKeyboardActive = NO;
        self.frame = _originalFrame;
        
        // Also restore Metal video view if using Metal rendering backend
        [self liftMetalVideoViewIfNeeded:0];
    }
    
    isInputingText = NO;
    [keyInputField resignFirstResponder];
    [keyInputField removeFromSuperview];
#endif
}

- (void)liftMetalVideoViewIfNeeded:(CGFloat)liftHeight {
    // Check if we're using Metal rendering backend
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* currentSettings = [dataMan getSettings];
    
    if ([currentSettings.renderingBackend intValue] == RENDER_METAL) {
        // Find the StreamFrameViewController that contains the MetalViewController
        UIViewController* parentVC = nil;
        UIResponder* responder = self.streamFrameTopLayerView;
        while (responder && ![responder isKindOfClass:[UIViewController class]]) {
            responder = [responder nextResponder];
        }
        
        if ([responder isKindOfClass:[UIViewController class]]) {
            parentVC = (UIViewController*)responder;
            
            // Check if this is StreamFrameViewController with metalViewController property
            if ([parentVC respondsToSelector:@selector(metalViewController)]) {
                id metalViewController = [parentVC performSelector:@selector(metalViewController)];
                
                if (metalViewController && [metalViewController respondsToSelector:@selector(view)]) {
                    UIView* metalView = [metalViewController performSelector:@selector(view)];
                    
                    if (metalView) {
                        CGRect metalFrame = metalView.frame;
                        metalFrame.origin.y = liftHeight > 0 ? -liftHeight : 0;
                        metalView.frame = metalFrame;
                        NSLog(@"Lifted Metal video view by %f pixels", liftHeight);
                    }
                }
            }
        }
    }
}

-(void)readyToBringUpSoftKeyboardByToolbox{
    // The cursor is already where the user wants to type: open right away, the view is lifted around the cursor.
    if([self cursorKeyboardModeActive]){
        if(!isInputingText) [self toggleKeyboard];
        return;
    }
    NSLog(@"change num of fingers required");
    [self refreshKeyboardToggleRecognizer:1];
    keyboardToggleTip.translatesAutoresizingMaskIntoConstraints = NO;
    
    dispatch_time_t delayTime = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC));
    dispatch_after(delayTime, dispatch_get_main_queue(), ^{// Code to execute after the delay
        [OnScreenWidgetView temporaryHideAll];
    });

    [self addSubview:keyboardToggleTip];
    [NSLayoutConstraint activateConstraints:@[
        [keyboardToggleTip.centerXAnchor constraintEqualToAnchor:self.centerXAnchor constant:0],
        [keyboardToggleTip.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-self.bounds.size.height*0.35],
        [keyboardToggleTip.heightAnchor constraintEqualToConstant:50]

        // reserve height for navigation bar
    ]];
}

#if TARGET_OS_TV

- (void)remoteTextInputForTvOS {
    if(PublicUtils.isTVOS){
        if(tvOSRemoteTextInputLoopActive) return;
        
        [GamepadNavigationIllustrationHud setTvOSSystemTextInputActive:YES];
        
        keyInputField.placeholder = [LocalizationHelper localizedStringForKey:@"tvOSRemoteTextInputPlaceholder"];
        keyInputField.accessibilityIdentifier = @"streamRemoteTextField";
        keyInputField.inputView.hidden = true;
        if (!tvOSRemoteTextInputTip) {
            tvOSRemoteTextInputTip = [[UILabel alloc] init];
            tvOSRemoteTextInputTip.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.5];
            tvOSRemoteTextInputTip.font = [UIFont systemFontOfSize:36];
            tvOSRemoteTextInputTip.textAlignment = NSTextAlignmentCenter;
            tvOSRemoteTextInputTip.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.9];
            tvOSRemoteTextInputTip.numberOfLines = 1;
            tvOSRemoteTextInputTip.layer.cornerRadius = 10;
            tvOSRemoteTextInputTip.clipsToBounds = YES;
            tvOSRemoteTextInputTip.translatesAutoresizingMaskIntoConstraints = NO;
        }
        tvOSRemoteTextInputTip.text = [LocalizationHelper localizedStringForKey:@"tvOSRemoteTextInputTip"];
        if (!tvOSRemoteTextInputTip.superview) {
            [self addSubview:tvOSRemoteTextInputTip];
            [NSLayoutConstraint activateConstraints:@[
                [tvOSRemoteTextInputTip.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
                [tvOSRemoteTextInputTip.topAnchor constraintEqualToAnchor:self.topAnchor constant:16],
                [tvOSRemoteTextInputTip.heightAnchor constraintEqualToConstant:64],
            ]];
        }
        tvOSRemoteTextInputLoopActive = YES;
        [self restartTVOSTextInputSession];
    }
}

- (void)restartTVOSTextInputSession {
    [self addSubview:keyInputField];
    keyInputField.delegate = self;
    keyInputField.text = @"";
    [keyInputField becomeFirstResponder];
    [keyInputField removeTarget:self action:@selector(onKeyboardPressed:) forControlEvents:UIControlEventEditingChanged];
    [keyInputField addTarget:self action:@selector(onKeyboardPressed:) forControlEvents:UIControlEventEditingChanged];
    [keyInputField.undoManager disableUndoRegistration];
}

- (void)tvOSRemoteMenuTapped:(NSNotification *)notification {
    NSLog(@"StreamView received Menu tap");
    [keyInputField resignFirstResponder];
    [keyInputField removeFromSuperview];
    LiSendKeyboardEvent(0x0d, KEY_ACTION_DOWN, 0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(50 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        LiSendKeyboardEvent(0x0d, KEY_ACTION_UP, 0);
        if(self->tvOSRemoteTextInputLoopActive) [self restartTVOSTextInputSession];
    });
}

- (void)tvOSRemotePlayPauseTapped:(NSNotification *)notification {
    NSLog(@"StreamView received Play/Pause tap");
    tvOSRemoteTextInputLoopActive = NO;
    [GamepadNavigationIllustrationHud setTvOSSystemTextInputActive:NO];
    [keyInputField resignFirstResponder];
    [keyInputField removeFromSuperview];
    [tvOSRemoteTextInputTip removeFromSuperview];
}

#endif


// Floating keyboard button: closes the keyboard if it's open, otherwise opens it like the other keyboard buttons.
- (void)toggleSoftKeyboardFromButton{
    if(isInputingText) [self toggleKeyboard];
    else [self readyToBringUpSoftKeyboardByToolbox];
}

- (void)toggleKeyboard{
    // NSLog(@"toggleKeyboard markmark, %d", isInputingText);
    if (isInputingText) {
        Log(LOG_D, @"Closing the keyboard");
        [keyInputField resignFirstResponder];
        if(self->keyboardToggleTip.superview && !self->keyboardToggleTip.hidden) [OnScreenWidgetView restoreFromTemporaryHideAll];
        [keyboardToggleTip removeFromSuperview];
        // [OnScreenWidgetView restoreFromTemporaryHideAll];
    } else {
        Log(LOG_D, @"Opening the keyboard");
        [self addSubview:keyInputField];
        // Prepare the textbox used to capture keyboard events.
        keyInputField.delegate = self;
        [IMEHelper resetTextField:keyInputField];
    #if !TARGET_OS_TV
    // Prepare the toolbar above the keyboard for more options
        if(settings.showKeyboardToolbar){
            UIToolbar *customToolbarView = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, GenericUtils.legacyToolbarHeight)];
            UIBarButtonItem *doneBarButton = [self createButtonWithImageNamed:@"DoneIcon.png" backgroundColor:[UIColor clearColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x00 isToggleable:NO isDoneButton:true];
            UIBarButtonItem *windowsBarButton = [self createButtonWithImageNamed:@"WindowsIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x5B isToggleable:YES isDoneButton:false];
            UIBarButtonItem *tabBarButton = [self createButtonWithImageNamed:@"TabIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x09 isToggleable:NO isDoneButton:false];
            UIBarButtonItem *shiftBarButton = [self createButtonWithImageNamed:@"ShiftIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA0 isToggleable:YES isDoneButton:false];
            UIBarButtonItem *escapeBarButton = [self createButtonWithImageNamed:@"EscapeIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x1B isToggleable:NO isDoneButton:false];
            UIBarButtonItem *controlBarButton = [self createButtonWithImageNamed:@"ControlIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x11 isToggleable:YES isDoneButton:false];
            UIBarButtonItem *altBarButton = [self createButtonWithImageNamed:@"AltIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x12 isToggleable:YES isDoneButton:false];
            UIBarButtonItem *deleteBarButton = [self createButtonWithImageNamed:@"DeleteIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x2E isToggleable:NO isDoneButton:false];
            UIBarButtonItem *flexibleSpace = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
            [customToolbarView setItems:[NSArray arrayWithObjects:doneBarButton, windowsBarButton, escapeBarButton, tabBarButton, shiftBarButton, controlBarButton, altBarButton, deleteBarButton, flexibleSpace, nil]];
            if (PublicUtils.liquidGlassEnabled) {
                if (@available(iOS 26.0, *)) {
                    for(UIBarButtonItem *button in customToolbarView.items){
                        button.hidesSharedBackground = true;
                    }
                    // customToolbarView.barTintColor = UIColor.systemGrayColor;
                    customToolbarView.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.3];
                    customToolbarView.layer.cornerRadius = customToolbarView.bounds.size.height/2;
                    customToolbarView.layer.masksToBounds = true;
                    
                    UIVisualEffectView *glassView =
                    [[UIVisualEffectView alloc] initWithEffect:[UIGlassEffect effectWithStyle:UIGlassEffectStyleClear]];
                    glassView.frame = customToolbarView.bounds;
                    glassView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                    [customToolbarView addSubview:glassView];
                    [customToolbarView sendSubviewToBack:glassView];
                }
            }
            if (@available(iOS 13.0, *)) {
                InputAccessoryBar *barView = [[InputAccessoryBar alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, GenericUtils.inputAccessoryBarHeight)];
                barView.delegate = self;
                keyInputField.inputAccessoryView = barView;
            }
            else {
                keyInputField.inputAccessoryView = customToolbarView;
            }
            
            
        }
    #endif
        [keyInputField becomeFirstResponder];
        [keyInputField addTarget:self action:@selector(onKeyboardPressed:) forControlEvents:UIControlEventEditingChanged];
        // Undo causes issues for our state management, so turn it off
        [keyInputField.undoManager disableUndoRegistration];
        
        //[keyboardToggleTip removeFromSuperview];
        
        
    }
    dispatch_time_t delayTime = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.025 * NSEC_PER_SEC));
    dispatch_after(delayTime, dispatch_get_main_queue(), ^{// Code to execute after the delay
        if(!self->dockedKeyboardActionDetected) self->isInputingText = !self->isInputingText;
    });
}

- (void)startInteractionTimer {
    // Restart user interaction tracking
    hasUserInteracted = NO;
    
    BOOL timerAlreadyRunning = interactionTimer != nil;
    
    // Start/restart the timer
    [interactionTimer invalidate];
    interactionTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                        target:self
                        selector:@selector(interactionTimerExpired:)
                        userInfo:nil
                        repeats:NO];
    
    // Notify the delegate if this was a new user interaction
    if (!timerAlreadyRunning) {
        [_interactionDelegate userInteractionBegan];
    }
}

- (void)interactionTimerExpired:(NSTimer *)timer {
    if (!hasUserInteracted) {
        // User has finished touching the screen
        interactionTimer = nil;
        [_interactionDelegate userInteractionEnded];
    }
    else {
        // User is still touching the screen. Restart the timer.
        [self startInteractionTimer];
    }
}

- (void) reloadLegacyWidgets:(OSCProfile* )profile {
#if !TARGET_OS_TV
    if(!_widgetToolOpened) [_onScreenControls showLegacyWidgetsWith:profile];
#endif
}

- (void) setOnScreenControls{

}

- (void) disableOnScreenControls {
#if !TARGET_OS_TV
    [_onScreenControls setLevel:OnScreenControlsLevelOff];
#endif
}

// we'll enable on screen buttons, and disable on screen controllers for absolute touch
- (bool) isOnScreenWidgetEnabled{
    return settings.onscreenControls.intValue == OnScreenControlsLevelCustom;
}

- (void) reloadOnScreenControlsRealtimeWithControllerSupport:(ControllerSupport*)controllerSupport
                         streamConfig:(StreamConfiguration*)streamConfig {
    [self reloadOnScreenControlsWith:controllerSupport andConfig:streamConfig];
    /*
    StreamFrameViewController* vc = (StreamFrameViewController* )_streamFrameVC;
    if([self isOscEnabled]) [self reloadLegacyWidgets:nil];
    else [self disableOnScreenControls];*/
}

- (void) reloadOnScreenControlsWith:(ControllerSupport*)controllerSupport
                         andConfig:(StreamConfiguration*)streamConfig {
    
    // we'll render on-screen controllers on the toplayer too.
    _onScreenControls = [[OnScreenControls alloc] initWithView:self->_streamFrameTopLayerView controllerSup:controllerSupport streamConfig:streamConfig];
    /*
    // pass mouseRightClickTapRecognizer to onScreenControls obj here:
    if([self isOscEnabled]){
        
        RelativeTouchHandler* relativeTouchHandler = (RelativeTouchHandler *)touchHandler;
        onScreenControls.mouseRightClickTapRecognizer = relativeTouchHandler.mouseRightClickTapRecognizer;
    } */
    if([self isOnScreenWidgetEnabled]) [_onScreenControls setLevel:(OnScreenControlsLevel)settings.onscreenControls.intValue];
}


- (void) clearOnScreenWidgets{
    [OnScreenWidgetView resetFoldedDefaultLayoutInCanvas:self.streamFrameVC.widgetCanvasView];
    OnScreenWidgetView.isTweakingHighlight = false;
    [OnScreenWidgetView clearMappings];
    self->_loadedWidgetProfileName = nil;
    NSMutableArray<UIView *> *containers = [NSMutableArray arrayWithObject:self->_streamFrameTopLayerView];
    if (self.streamFrameVC.widgetCanvasView) [containers addObject:self.streamFrameVC.widgetCanvasView];
    if (self.streamFrameVC.embeddedWidgetCanvasView) [containers addObject:self.streamFrameVC.embeddedWidgetCanvasView];
    for (UIView *container in containers) {
        for (UIView *subview in container.subviews) {
            if ([subview isKindOfClass:[OnScreenWidgetView class]]) {
                [subview removeFromSuperview];
            }
        }
    }
    [self.streamFrameVC removeEmbeddedWidgetCanvas];
}

- (BOOL)prefersSpecializedIPhonePortraitDefaultLayoutForProfile:(OSCProfile *)profile viewportSize:(CGSize)size {
#if TARGET_OS_TV
    return NO;
#else
    return size.height > size.width && PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached &&
        ([profile.name isEqualToString:@"Default"] || profile.embedWithDefaultLayout);
#endif
}

- (BOOL)needsWidgetLayoutReloadForViewportSize:(CGSize)size profile:(OSCProfile *)profile {
    if (OnScreenWidgetView.editMode || !_loadedWidgetProfileName || size.width <= 0 || size.height <= 0) return NO;
    if (![profile.name isEqualToString:_loadedWidgetProfileName]) return NO;
    // Compare the requested template, even if the bundled template was unavailable.
    // An embedded profile's authored orientation can differ from the viewport.
    if (_prefersSpecializedIPhonePortraitDefaultLayout != [self prefersSpecializedIPhonePortraitDefaultLayoutForProfile:profile viewportSize:size]) return YES;
    OSCLayoutOrientation orientation = size.width >= size.height ? OSCLayoutOrientationLandscape : OSCLayoutOrientationPortrait;
    return [OSCProfilesManager usesIndependentStreamingLayoutsForProfile:profile] &&
        orientation != _loadedWidgetLayoutOrientation;
}

- (CGPoint)denormalizeWidgetPosition:(CGPoint)position {
    return [self denormalizeWidgetPosition:position inCanvas:self.streamFrameVC.widgetCanvasView ?: _streamFrameTopLayerView];
}

- (CGPoint)denormalizeWidgetPosition:(CGPoint)position inCanvas:(UIView *)canvas {
    if(position.x < 2.01 && position.y < 2.01){
        position.x = position.x * canvas.bounds.size.width;
        position.y = position.y * canvas.bounds.size.height;
    }
    else{
        NSLog(@"invalid coords");
    }
    return position;
}

- (WidgetSizeReference)getCurrentWidgetSizeReference{
    return [self widgetSizeReferenceForCanvas:self.streamFrameVC.widgetCanvasView ?: _streamFrameTopLayerView];
}

- (WidgetSizeReference)widgetSizeReferenceForCanvas:(UIView *)canvas {
    if(_widgetSizeTransition == WidgetSizeTransitionKeepWidgetSize) return longSide;
    else if(_widgetSizeTransition == WidgetSizeTransitionTransitionWithOrientation) {
        return canvas.bounds.size.width > canvas.bounds.size.height ? longSide : shortSide;
    }
    else return longSide;
}

- (void)saveStreamingGameProfileChanges{
#if !TARGET_OS_TV
    [OnScreenWidgetView dismissMousepadCustomization];
#endif
    /*
    NSMutableDictionary* relocatedWidgetDict = [NSMutableDictionary dictionary];
    
    for(UIView* subview in self->_streamFrameTopLayerView.subviews){
        if([subview isKindOfClass:[OnScreenWidgetView class]]){
            OnScreenWidgetView* widget = (OnScreenWidgetView* )subview;
            if(widget.relocatedDuringStreaming) [relocatedWidgetDict setObject:widget forKey:@(widget.sequence)];
            OnScreenWidgetView* widget = [OnScreenWidgetView widgetForKey:newButtonState.sequence];
            if(widget.isFolder)
        }
    }
    */
    
    NSMutableSet* relocatedWidgetSequences = [NSMutableSet set];
    bool hasFolderStateChanged = false;
    for(OnScreenWidgetView* widget in [OnScreenWidgetView.mapping allValues]){
        if(widget.relocatedDuringStreaming) [relocatedWidgetSequences addObject:@(widget.sequence)];
        if(!hasFolderStateChanged) hasFolderStateChanged = widget.folded != widget.persistedFolded;
    }
    
    UIView *canvas = self.streamFrameVC.widgetCanvasView ?: self->_streamFrameTopLayerView;
    oscProfileMan = [OSCProfilesManager sharedManager:canvas.bounds];
    OSCProfile *newProfile = [oscProfileMan getSelectedProfile];
    
    bool isDefaultProfile = [newProfile.name isEqualToString:@"Default"];
    // Runtime portrait template identifiers must never overwrite the saved iPhone Default.
    BOOL preserveDefaultWidgetStates = isDefaultProfile && _usingSpecializedIPhonePortraitDefaultLayout;
    BOOL usingSecondaryLayout = [OSCProfilesManager hasIndependentLayoutsForProfile:newProfile] &&
        _loadedWidgetLayoutOrientation != OSCLayoutOrientationUnspecified &&
        _loadedWidgetLayoutOrientation != newProfile.layoutOrientation;
    NSMutableArray<NSData *> *layoutStates = usingSecondaryLayout ? newProfile.secondaryButtonStatesEncoded : newProfile.buttonStatesEncoded;
    if(isDefaultProfile) {
        [relocatedWidgetSequences removeAllObjects];
    }
    
    if(relocatedWidgetSequences.count == 0 && !hasFolderStateChanged && !OnScreenWidgetView.profileChangedDuringStreaming) return;
    NSLog(@"relocatedWidgetSequences.count %lu, hasFolderStateChanged %d    %F", relocatedWidgetSequences.count, hasFolderStateChanged, CACurrentMediaTime());
    
    for (NSInteger i = 0; !preserveDefaultWidgetStates && i < layoutStates.count; i++) {
        NSData* buttonStateEncoded = layoutStates[i];
        OnScreenButtonState *newButtonState = [oscProfileMan unarchiveButtonStateEncoded:buttonStateEncoded];
        NSNumber *runtimeSequence = self->_embeddedWidgetSequences ? self->_embeddedWidgetSequences[@(newButtonState.sequence)] : @(newButtonState.sequence);
        OnScreenWidgetView* widget = runtimeSequence ? OnScreenWidgetView.mapping[runtimeSequence] : nil;
        if (!widget) continue;
        NSData *newButtonStateEncoded;
        if([relocatedWidgetSequences containsObject:@(widget.sequence)]
           || widget.isFolder){
            if(!isDefaultProfile) {
                if (widget.superview == self.streamFrameVC.embeddedWidgetCanvasView) {
                    CGRect bounds = widget.superview.bounds;
                    if (bounds.size.width > 0 && bounds.size.height > 0) {
                        newButtonState.position = CGPointMake((widget.storedCenter.x - bounds.origin.x) / bounds.size.width,
                                                             (widget.storedCenter.y - bounds.origin.y) / bounds.size.height);
                    }
                } else {
                    newButtonState.position = [oscProfileMan normalizeWidgetPosition:widget.storedCenter];
                }
            }
            newButtonState.folded = widget.folded;
            newButtonStateEncoded = [NSKeyedArchiver archivedDataWithRootObject:newButtonState requiringSecureCoding:YES error:nil];
            layoutStates[i] = newButtonStateEncoded;
        }
    }
        
    if (self->_embeddedWidgetSequences) {
        NSMutableSet *postExclusive = [NSMutableSet new];
        int16_t exclusiveSequence = -1;
        for (NSNumber *source in self->_embeddedWidgetSequences) {
            NSNumber *runtime = self->_embeddedWidgetSequences[source];
            if (runtime.shortValue == OnScreenWidgetView.unfoldedExclusiveFolderSequence) exclusiveSequence = source.shortValue;
            if ([OnScreenWidgetView.postExclusiveUnfoldedSequences containsObject:runtime]) [postExclusive addObject:source];
        }
        if (usingSecondaryLayout) {
            newProfile.secondaryUnfoldedExclusiveFolderSequence = exclusiveSequence;
            newProfile.secondaryPostExclusiveUnfoldedSequences = postExclusive;
        } else {
            newProfile.unfoldedExclusiveFolderSequence = exclusiveSequence;
            newProfile.postExclusiveUnfoldedSequences = postExclusive;
        }
    } else if (!preserveDefaultWidgetStates) {
        if (usingSecondaryLayout) {
            newProfile.secondaryUnfoldedExclusiveFolderSequence = OnScreenWidgetView.unfoldedExclusiveFolderSequence;
            newProfile.secondaryPostExclusiveUnfoldedSequences = OnScreenWidgetView.postExclusiveUnfoldedSequences;
        } else {
            newProfile.unfoldedExclusiveFolderSequence = OnScreenWidgetView.unfoldedExclusiveFolderSequence;
            newProfile.postExclusiveUnfoldedSequences = OnScreenWidgetView.postExclusiveUnfoldedSequences;
        }
    }
#if TARGET_OS_TV
    newProfile.gamepadOverlayEnabled = false;
#else
    // Visibility may be temporarily suppressed by onboarding or controller presence.
    newProfile.gamepadOverlayEnabled = OnScreenWidgetView.gamepadOverlayFLag;
#endif

    CGPoint magnifierOffset = [_streamFrameVC persistableMagnifierContentOffset];
    newProfile.normalizedStreamViewOffset = CGPointMake(magnifierOffset.x/self.bounds.size.width, magnifierOffset.y/self.bounds.size.height);
    newProfile.streamViewScale = _streamFrameVC.streamViewMagnifierZoomScale;
    
    [oscProfileMan replaceSelectedProfileWith:newProfile overwriteDefault:YES];
}

- (void) reloadGameProfile:(OSCProfile* )profile reloadWidgets:(bool)reloadWidgets{
    
    self->oscProfileMan = [OSCProfilesManager sharedManager:self->_streamFrameTopLayerView.bounds];

    if(!profile){
        profile = [self->oscProfileMan getSelectedProfile]; //returns the currently selected OSCProfile
    }
    
    NSLog(@"reloadOnScreenWidgets in streamview %d", reloadWidgets);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        MotionHandler* motionHandler = [MotionHandler sharedWithProfile:profile];
        
        // get streamFrameVC
        if(!self.streamFrameVC) self.streamFrameVC = (StreamFrameViewController* )[PublicUtils parentViewControllerForView:self];
#if !TARGET_OS_TV
        NSUInteger onboardingReloadGeneration = ++self->_onboardingProfileReloadGeneration;
        if (!OnScreenWidgetView.editMode) {
            [self.streamFrameVC streamOnboardingWidgetProfileWillReload:profile.name embedWithDefaultLayout:profile.embedWithDefaultLayout widgetsReloaded:reloadWidgets];
        }
#endif
        
        /*
        if (@available(iOS 13.0, *)) {
            if(oscProfile.gamepadOverlayEnabled) [(StreamFrameViewController* )self->_streamFrameVC loadAbstractGamepadOverlayIfNeeded];
        } */
        
        // bool customOscEnabled = [self isOscEnabled] && settings.onscreenControls.intValue == OnScreenControlsLevelCustom;
        
        // if(![self isOnScreenWidgetEnabled]) return;
        
        OnScreenWidgetView.buttonVisualFeedbackEnabled = self->settings.buttonVisualFeedback;
        OnScreenWidgetView.gamepadOverlayFLag = profile.gamepadOverlayEnabled;
        ControllerUtil.dualSenseHapticTransient = profile.dualSenseTransient;

        // The selected profile still supplies input/settings; only its widget layout
        // is composed with Default. Do not persist the composite as either profile.
        CGSize viewportSize = self->_streamFrameTopLayerView.bounds.size;
        BOOL prefersSpecializedIPhonePortraitDefaultLayout = [self prefersSpecializedIPhonePortraitDefaultLayoutForProfile:profile viewportSize:viewportSize];
        BOOL isDefaultProfile = [profile.name isEqualToString:@"Default"];
        OSCLayoutOrientation viewportOrientation = viewportSize.width >= viewportSize.height
            ? OSCLayoutOrientationLandscape : OSCLayoutOrientationPortrait;
        OSCProfile *embeddingProfile = !isDefaultProfile && profile.embedWithDefaultLayout
            ? [OSCProfilesManager embeddingLayoutForProfile:profile viewportOrientation:viewportOrientation] : nil;
        OSCProfile *defaultLayout = isDefaultProfile ? profile : nil;
        if (isDefaultProfile || embeddingProfile) {
            if (prefersSpecializedIPhonePortraitDefaultLayout && !self->_bundledSpecializedIPhonePortraitDefaultLayout) {
                self->_bundledSpecializedIPhonePortraitDefaultLayout = [self->oscProfileMan bundledIPadDefaultProfile];
            }
            if (prefersSpecializedIPhonePortraitDefaultLayout && self->_bundledSpecializedIPhonePortraitDefaultLayout) {
                defaultLayout = [self->_bundledSpecializedIPhonePortraitDefaultLayout mutableCopy];
            } else if (!defaultLayout) {
                for (OSCProfile *candidate in [self->oscProfileMan getAllProfiles]) {
                    if ([candidate.name isEqualToString:@"Default"]) { defaultLayout = candidate; break; }
                }
            }
        }
        OSCProfile *widgetProfile = profile;
        BOOL embeddingLayout = NO;
        if (isDefaultProfile && defaultLayout) {
            widgetProfile = defaultLayout;
        } else if (embeddingProfile && defaultLayout) {
            for (NSData *encoded in defaultLayout.buttonStatesEncoded) {
                OnScreenButtonState *state = [self->oscProfileMan unarchiveButtonStateEncoded:encoded];
                if (state.widgetType == CustomOnScreenWidget && [state.alias isEqualToString:@"=virtualGamepad"]) {
                    widgetProfile = defaultLayout;
                    embeddingLayout = YES;
                    break;
                }
            }
        }
        if ([OSCProfilesManager usesIndependentStreamingLayoutsForProfile:widgetProfile]) {
            widgetProfile = [OSCProfilesManager profile:widgetProfile layoutForOrientation:viewportOrientation];
        }
        bool hasLegacyWidget = false;
        if(reloadWidgets && !OnScreenWidgetView.editMode){
            if ([self->_loadedWidgetProfileName isEqualToString:profile.name] &&
                (self->_prefersSpecializedIPhonePortraitDefaultLayout != prefersSpecializedIPhonePortraitDefaultLayout ||
                 ([OSCProfilesManager usesIndependentStreamingLayoutsForProfile:profile] &&
                  self->_loadedWidgetLayoutOrientation != viewportOrientation))) {
                [OnScreenWidgetView disableFolderAnimationFor:2];
            }
            self->_prefersSpecializedIPhonePortraitDefaultLayout = prefersSpecializedIPhonePortraitDefaultLayout;
            self->_loadedWidgetLayoutOrientation = embeddingLayout ? embeddingProfile.layoutOrientation : viewportOrientation;
            // Clear the previous container before policy can detach its canvas.
            [self clearOnScreenWidgets];
            self->_loadedWidgetProfileName = [profile.name copy];
            self->_embeddedWidgetSequences = nil;
            self->_usingSpecializedIPhonePortraitDefaultLayout = prefersSpecializedIPhonePortraitDefaultLayout && widgetProfile != profile &&
                (isDefaultProfile || embeddingLayout) && self->_bundledSpecializedIPhonePortraitDefaultLayout != nil;
            UIView *widgetCanvas = [self.streamFrameVC widgetCanvasForProfile:widgetProfile];
            
            self->_streamFrameVC.touchDisabled = false;
            self->_streamFrameVC.singleTouchDisabled = false;
#if !TARGET_OS_TV
            PencilHandler* pencilHandler = [PencilHandler shared];
            if(pencilHandler) pencilHandler.disableTilt = false;
#endif

            bool sequenceGenerated = false;
            bool hasMovableWidget = false;
                        
            for (NSInteger i = 0; i < widgetProfile.buttonStatesEncoded.count; i++) {
                NSData* buttonStateEncoded = widgetProfile.buttonStatesEncoded[i];
                OnScreenButtonState* buttonState = [self->oscProfileMan unarchiveButtonStateEncoded:buttonStateEncoded];
                if(buttonState.widgetType == CustomOnScreenWidget){
                    OnScreenWidgetView* widgetView = [OnScreenWidgetView widgetWithCmdString:buttonState.name buttonLabel:buttonState.alias shape:buttonState.widgetShape profile:widgetProfile]; //reconstruct widgetView
                    
                    if(!widgetView) continue;
                    
                    if(PublicUtils.isTVOS
                       && widgetView.widgetType == WidgetTypeEnumTouchPad) continue;
                    
                    widgetView.functionalWidgetDelegate = (id<OnScreenFunctionalWidgetDelegate>)self->_streamFrameVC;
                    widgetView.motionHandler = motionHandler;
                    
                    widgetView.sequence = buttonState.sequence == -1 ? i : buttonState.sequence;
                    if(!sequenceGenerated) sequenceGenerated = buttonState.sequence == -1;
                    if(!hasMovableWidget) hasMovableWidget = buttonState.buttonMode == movable;
                    [OnScreenWidgetView setWithWidget:widgetView for:widgetView.sequence];
                    widgetView.sequenceSet = buttonState.sequenceSet;
                    widgetView.parentSequence = buttonState.parentSequence;
                    widgetView.autoDockIdleDuration = buttonState.autoDockTimer;
                    widgetView.storedAutoDockIdleDuration = widgetView.autoDockIdleDuration;
                    widgetView.autoDockSettledAlpha = buttonState.dockedAlpha;
                    widgetView.folded = buttonState.folded;
                    widgetView.persistedFolded = buttonState.folded;
                    widgetView.revealMode = buttonState.revealMode;
                    widgetView.bulkMoveEnabled = buttonState.bulkMoveEnabled;
                    
                    widgetView.translatesAutoresizingMaskIntoConstraints = NO; // weird but this is mandatory, or you will find no key views added to the right place
                    widgetView.widthFactor = buttonState.widthFactor;
                    widgetView.heightFactor = buttonState.heightFactor;
                    widgetView.gamingWidgetStyle = (GamingWidgetStyle)buttonState.gamingWidgetStyle;
                    widgetView.componentSizeFactor = buttonState.componentSizeFactor;
                    widgetView.borderWidth = buttonState.borderWidth;
                    widgetView.highlightSizeFactor = buttonState.highlightSizeFactor;
                    widgetView.autoTapInterval = buttonState.autoTapInterval;
                    widgetView.autoTapRepeats = buttonState.autoTapRepeats;
                    [widgetView setVibrationWithStyle:buttonState.vibrationStyle];
                    widgetView.mouseButtonAction = buttonState.mouseButtonAction;
                    widgetView.animatesTransition = buttonState.animatesTransition;
                    widgetView.sensitivityFactorX = buttonState.sensitivityFactorX;
                    widgetView.sensitivityFactorY = buttonState.sensitivityFactorY;
                    widgetView.slideThreshold = buttonState.slideThreshold;
                    widgetView.yawFactor = buttonState.yawFactor;
                    widgetView.pitchFactor = buttonState.pitchFactor;
                    widgetView.rollFactor = buttonState.rollFactor;
                    widgetView.decelerationRateX = buttonState.decelerationRateX;
                    widgetView.decelerationRateY = buttonState.decelerationRateY;
                    widgetView.stickIndicatorOffset = buttonState.stickIndicatorOffset;
                    widgetView.minStickOffset = buttonState.minStickOffset;
                    widgetView.dWheelWalkModeThreshold = buttonState.walkModeThreshold;
                    widgetView.buttonMode = buttonState.buttonMode;
                    if([widgetView.cmdString isEqualToString:@"NOSINGLETOUCH"]) widgetView.buttonMode = movable;
                    widgetView.sprintKeyActionType = buttonState.sprintKeyActionType;
                    widgetView.sprintKeyThreshold = buttonState.sprintKeyThreshold;
                    widgetView.walkKeyActionType = buttonState.walkKeyActionType;
                    widgetView.walkKeyThreshold = buttonState.walkKeyThreshold;
                    
                    widgetView.hidden = !OnScreenWidgetView.enableFolderAnimation && widgetView.parentSequence != -1;
                    // Add the widgetView to the view controller's view
                    [widgetCanvas addSubview:widgetView]; // Add to its coordinate canvas before setting location.
                    buttonState.position = [self denormalizeWidgetPosition:buttonState.position];
                    [widgetView setLocationWithPosition:buttonState.position];
                    widgetView.sizeReference = [self getCurrentWidgetSizeReference];
                    // widgetView.sizeReference = buttonState.sizeReference;
                    //portrait markmarkmark
                    [widgetView resizeWidgetView]; // resize must be called after relocation
                    [widgetView adjustTransparencyWithAlpha:buttonState.backgroundAlpha tweakBorderAlpha:NO];
                    [widgetView adjustBorderWithWidth:buttonState.borderWidth];
                    [widgetView tweakLabelAlphaWithAlpha:buttonState.labelAlpha];
                    [widgetView tweakBorderAlphaWithAlpha:buttonState.borderAlpha];
                    [widgetView tweakHighlightAlphaWithAlpha:buttonState.highlightAlpha];
                    [widgetView setupAutoTapTimer];
                    [widgetView setupInertialScrollerWithFps:self->settings.framerate.intValue];
                    ///
                    widgetView.sensitivityFactorX = buttonState.sensitivityFactorX;
                    widgetView.gamingWidgetStyle = (GamingWidgetStyle)buttonState.gamingWidgetStyle;
                    widgetView.componentSizeFactor = buttonState.componentSizeFactor;
                    widgetView.touchPointAnchored = buttonState.touchPointAnchored;
                    widgetView.stickIndicatorOffset = buttonState.stickIndicatorOffset;
                    
                    if(widgetView.isFolder && widgetView.parentSequence<0 && widgetView.autoDockIdleDuration>0) {
                        [widgetView setAutoDockWithEnabled:true];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            if(!AlertControllerUtil.isCountingDown) [widgetView restartAutoDockCountdown];
                        });
                    }
                        
                    if(sequenceGenerated){
                        // NSLog(@"widgetView.sequence %d %f", widgetView.sequence, CACurrentMediaTime());
                        buttonState.sequence = widgetView.sequence;
                        widgetProfile.buttonStatesEncoded[i] = [NSKeyedArchiver archivedDataWithRootObject:buttonState requiringSecureCoding:YES error:nil];
                    }
                    
                    [widgetView accessWidgetAttributes];
                    
                    [widgetView setupAtrributedText]; // rely on "labeledFolder cmd"
                }
                else if(buttonState.widgetType == LegacyOnScreenControls) hasLegacyWidget = true;
            }
            
            if(sequenceGenerated && hasMovableWidget && widgetProfile == profile){
                [self->oscProfileMan replaceSelectedProfileWith:profile overwriteDefault:YES];
            }
            
            // OnScreenWidgetView.deepestButton = nil;
            UIView* deepestButton = OnScreenWidgetView.deepestButton;
            NSMutableSet* motionControlButtons = [NSMutableSet new];
            if(deepestButton){
                for (UIView *subview in widgetCanvas.subviews) {
                    if ([subview isKindOfClass:[OnScreenWidgetView class]]) {
                        OnScreenWidgetView* widget = (OnScreenWidgetView* ) subview;
                        if(widget.widgetType == WidgetTypeEnumTouchPad){
                            [widgetCanvas insertSubview:subview belowSubview:deepestButton];
                        }
                        if(widget.isMotionControlButton) [motionControlButtons addObject:widget];
                    }
                }
                for(OnScreenWidgetView* button in motionControlButtons) {
                    [widgetCanvas insertSubview:button belowSubview:deepestButton];
                }
            }
        }
        
        if(reloadWidgets && !OnScreenWidgetView.editMode){
            if (self->_usingSpecializedIPhonePortraitDefaultLayout && self.streamFrameVC.widgetCanvasView) {
                [OnScreenWidgetView layoutPortraitDefaultFoldersInCanvas:self.streamFrameVC.widgetCanvasView];
            }
            OnScreenWidgetView.unfoldedExclusiveFolderSequence = widgetProfile.unfoldedExclusiveFolderSequence;
            [OnScreenWidgetView setPostExclusiveUnfoldeds:widgetProfile.postExclusiveUnfoldedSequences];
#if !TARGET_OS_TV
            [OnScreenWidgetView configureMousepadOptionsForProfile:profile orientation:widgetProfile.layoutOrientation];
#endif
            [OnScreenWidgetView restoreFoldedStates];
            if (embeddingLayout) {
                OnScreenWidgetView *destination = nil;
                OnScreenWidgetView *clearTarget = nil;
                for (OnScreenWidgetView *widget in OnScreenWidgetView.mapping.allValues) {
                    if (widget.isFolder && [widget.widgetLabel isEqualToString:@"=virtualGamepad"]) {
                        destination = widget;
                    }
                    if (widget.isFolder && [widget.widgetLabel isEqualToString:@"=kbm"]) {
                        clearTarget = widget;
                    }
                    if(destination && clearTarget) break;
                }
                if (destination) {
                    [OnScreenWidgetView disableFolderAnimationFor:3.5];
                    [OnScreenWidgetView clearSubWidgetsFor:clearTarget recursive:YES];
                    [OnScreenWidgetView clearSubWidgetsFor:destination recursive:YES];
                    NSMutableSet *survivingUnfolded = [OnScreenWidgetView.postExclusiveUnfoldedSequences mutableCopy];
                    for (NSNumber *sequence in OnScreenWidgetView.postExclusiveUnfoldedSequences) {
                        if (!OnScreenWidgetView.mapping[sequence]) [survivingUnfolded removeObject:sequence];
                    }
                    [OnScreenWidgetView setPostExclusiveUnfoldeds:survivingUnfolded];
                    if (!OnScreenWidgetView.mapping[@(OnScreenWidgetView.unfoldedExclusiveFolderSequence)]) {
                        OnScreenWidgetView.unfoldedExclusiveFolderSequence = -1;
                    }
                    NSMutableDictionary<NSNumber *, NSNumber *> *sequences = [NSMutableDictionary new];
                    UIView *destinationCanvas = destination.superview;
                    UIView *canvas = [self.streamFrameVC embeddedWidgetCanvasForProfile:embeddingProfile];
                    [OnScreenWidgetView loadWidgetsFromProfile:embeddingProfile intoFolder:destination configure:^(OnScreenWidgetView *widget, OnScreenButtonState *state) {
                        sequences[@(state.sequence)] = @(widget.sequence);
                        widget.functionalWidgetDelegate = (id<OnScreenFunctionalWidgetDelegate>)self.streamFrameVC;
                        widget.motionHandler = motionHandler;
                        widget.storedAutoDockIdleDuration = widget.autoDockIdleDuration;
                        widget.persistedFolded = widget.folded;
                        if ([widget.cmdString isEqualToString:@"NOSINGLETOUCH"]) widget.buttonMode = movable;
                        [canvas addSubview:widget];
                        [widget setLocationWithPosition:[self denormalizeWidgetPosition:state.position inCanvas:canvas]];
                        widget.sizeReference = [self widgetSizeReferenceForCanvas:canvas];
                        [widget setupAutoTapTimer];
                        [widget setupInertialScrollerWithFps:self->settings.framerate.intValue];
                    }];
                    self->_embeddedWidgetSequences = sequences;
                    destination.widgetLabel = profile.name;
                    [destination setupAtrributedText];
                    // Expanding synchronously changes folder.folded before those old
                    // folding completions run and can leave the children disabled.
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (OnScreenWidgetView.mapping[@(destination.sequence)] != destination || destination.superview != destinationCanvas) return;
                        [OnScreenWidgetView setWithFolded:NO for:destination];
                    });
                    for (NSNumber *sequence in sequences.allValues) {
                        OnScreenWidgetView *widget = OnScreenWidgetView.mapping[sequence];
                        [widget setupAtrributedText];
                        OnScreenWidgetView *deepest = nil;
                        for (UIView *sibling in canvas.subviews) {
                            if ([sibling isKindOfClass:OnScreenWidgetView.class] && ((OnScreenWidgetView *)sibling).widgetType == WidgetTypeEnumButton) {
                                deepest = (OnScreenWidgetView *)sibling;
                                break;
                            }
                        }
                        if (deepest && (widget.widgetType == WidgetTypeEnumTouchPad || widget.isMotionControlButton)) {
                            [canvas insertSubview:widget belowSubview:deepest];
                        }
                    }
                }
            }
        }

        NSLog(@"hasLegacyWidget %d %f", hasLegacyWidget, CACurrentMediaTime());
        // legacy widgets
        if(!OnScreenWidgetView.editMode && (hasLegacyWidget || !reloadWidgets)){
            OSCProfile *legacyProfile = embeddingLayout ? embeddingProfile :
                ([OSCProfilesManager usesIndependentStreamingLayoutsForProfile:profile] ? widgetProfile : profile);
            if([self isOnScreenWidgetEnabled]) [self reloadLegacyWidgets:legacyProfile];
            else [self disableOnScreenControls];
        }
        
        if(reloadWidgets && !OnScreenWidgetView.editMode){
#if !TARGET_OS_TV
            [PencilHandler.shared setupPressureLUTWithProfile:profile];

#endif
        }
        
        [self.streamFrameVC restorePersistedStreamViewOffsetAndScaleWithProfile:profile];
#if !TARGET_OS_TV
        [self.streamFrameVC bringFloatingKeyboardButtonToFront];
#endif
        [self updateTouchHandlerWithProfile:profile];
        if (reloadWidgets && !OnScreenWidgetView.editMode) {
            // All parents/sequences are now mapped, including dynamically embedded widgets.
            [OnScreenWidgetView configureFoldedDefaultLayoutInCanvas:self.streamFrameVC.widgetCanvasView profile:profile];
            [OnScreenWidgetView refreshLoadedWidgetBubbleFeedbackEligibility];
            [OnScreenWidgetView refreshVisibilityMaterials];
        }
        OnScreenWidgetView.profileChangedDuringStreaming = false;
#if !TARGET_OS_TV
        if (!OnScreenWidgetView.editMode) {
            NSString *widgetProfileName = [profile.name copy];
            BOOL widgetProfileEmbedsDefaultLayout = profile.embedWithDefaultLayout;
            // Folder restoration queues work on main; notify after those queued updates.
            dispatch_async(dispatch_get_main_queue(), ^{
                if (onboardingReloadGeneration != self->_onboardingProfileReloadGeneration) return;
                [self.streamFrameVC streamOnboardingWidgetProfileDidReload:widgetProfileName embedWithDefaultLayout:widgetProfileEmbedsDefaultLayout widgetsReloaded:reloadWidgets];
            });
        }
#endif
    });
}

- (OnScreenControlsLevel) getCurrentOscState {
    if (_onScreenControls == nil) {
        return OnScreenControlsLevelOff;
    }
    else {
        return [_onScreenControls getLevel];
    }
}


- (CGSize) getVideoAreaSize {
    return self.inputGeometry.videoRect.size;
}

- (CGPoint) adjustCoordinatesForVideoArea:(CGPoint)point {
    // These are now relative to the StreamView, however we need to scale them
    // further to make them relative to the actual video portion.
    float x = point.x - self.bounds.origin.x;
    float y = point.y - self.bounds.origin.y;
    
    // For some reason, we don't seem to always get to the bounds of the window
    // so we'll subtract 1 pixel if we're to the left/below of the origin and
    // and add 1 pixel if we're to the right/above. It should be imperceptible
    // to the user but it will allow activation of gestures that require contact
    // with the edge of the screen (like Aero Snap).
    if (x < self.bounds.size.width / 2) {
        x--;
    }
    else {
        x++;
    }
    if (y < self.bounds.size.height / 2) {
        y--;
    }
    else {
        y++;
    }
    
    // This logic mimics what iOS does with AVLayerVideoGravityResizeAspect
    CGSize videoSize = [self getVideoAreaSize];
    CGPoint videoOrigin = CGPointMake(self.bounds.size.width / 2 - videoSize.width / 2,
                                      self.bounds.size.height / 2 - videoSize.height / 2);
    
    // Confine the cursor to the video region. We don't just discard events outside
    // the region because we won't always get one exactly when the mouse leaves the region.
    return CGPointMake(MIN(MAX(x, videoOrigin.x), videoOrigin.x + videoSize.width) - videoOrigin.x,
                       MIN(MAX(y, videoOrigin.y), videoOrigin.y + videoSize.height) - videoOrigin.y);
}

#if !TARGET_OS_TV

- (uint16_t)getRotationFromAzimuthAngle:(float)azimuthAngle {
    // iOS reports azimuth of 0 when the stylus is pointing west, but Moonlight expects
    // rotation of 0 to mean the stylus is pointing north. Rotate the azimuth angle
    // clockwise by 90 degrees to convert from iOS to Moonlight rotation conventions.
    int32_t rotationAngle = (azimuthAngle - M_PI_2) * (180.f / M_PI);
    if (rotationAngle < 0) {
        rotationAngle += 360;
    }
    return (uint16_t)rotationAngle;
}

- (uint8_t)getTiltFromAltitudeAngle:(float)altitudeAngle {
    // iOS reports an altitude of 0 when the stylus is parallel to the touch surface,
    // while Moonlight expects a tilt of 0 when the stylus is perpendicular to the surface.
    // Subtract the tilt angle from 90 to convert from iOS to Moonlight tilt conventions.
    uint8_t altitudeDegs = abs((int16_t)(altitudeAngle * (180.f / M_PI)));
    return 90 - MIN(90, altitudeDegs);
}

static CGFloat previousRollAngle = 0;
- (uint16_t)getBarrelRollFromRollAngle:(CGFloat)rollAngle API_AVAILABLE(ios(17.5)) {
    if(previousRollAngle == 0){
        previousRollAngle = rollAngle;
    }
    else {
        PencilHandler.barrelRollChanged = rollAngle != previousRollAngle;
    }
    
    CGFloat degrees = rollAngle * (180.0 / M_PI);
    CGFloat uiKitRoll = fmod(fmod(degrees, 360.0) + 360.0, 360.0);
    CGFloat twist = PencilHandler.shared.reverseBarrelRoll ? uiKitRoll : fmod(360.0 - uiKitRoll, 360.0);
    return ((uint16_t)lround(twist)) % 360;
}

- (BOOL)sendStylusEvent:(UITouch*)event {
    uint8_t type;
    
    // Don't touch stylus events if the host doesn't support them. We want to pass
    // them as normal touches for legacy hosts that don't understand pen events.
    if (!(LiGetHostFeatureFlags() & LI_FF_PEN_TOUCH_EVENTS)) {
        return NO;
    }
    
    switch (event.phase) {
        case UITouchPhaseBegan:
            type = LI_TOUCH_EVENT_DOWN;
            break;
        case UITouchPhaseMoved:
            type = LI_TOUCH_EVENT_MOVE;
            break;
        case UITouchPhaseEnded:
            type = LI_TOUCH_EVENT_UP;
            break;
        case UITouchPhaseCancelled:
            type = LI_TOUCH_EVENT_CANCEL;
            break;
        default:
            return YES;
    }

    CGPoint location = [self adjustCoordinatesForVideoArea:[event locationInView:self]];
    CGSize videoSize = [self getVideoAreaSize];
    
    // CGFloat pressure = (event.force / event.maximumPossibleForce) / sin(event.altitudeAngle);
    
    uint16_t barrelRoll = LI_BARREL_ROLL_UNKNOWN;
    if (@available(iOS 17.5, *)) {
        barrelRoll = [self getBarrelRollFromRollAngle:event.rollAngle];
    }

    return LiSendPenEventWithBarrelRoll(type, LI_TOOL_TYPE_PEN, 0, location.x / videoSize.width, location.y / videoSize.height,
                                        (event.force / event.maximumPossibleForce) / sin(event.altitudeAngle),
                                        0.0f, 0.0f,
                                        [self getRotationFromAzimuthAngle:[event azimuthAngleInView:self]],
                                        [self getTiltFromAltitudeAngle:event.altitudeAngle],
                                        barrelRoll) != LI_ERR_UNSUPPORTED;
}

- (void)sendStylusHoverEvent:(UIHoverGestureRecognizer*)gesture API_AVAILABLE(ios(13.0)) {
    uint8_t type;

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            type = LI_TOUCH_EVENT_HOVER;
            isPencilHovering = true;
            if(!PencilHandler.hoverSupported) PencilHandler.hoverSupported = true;
            // if(gesture.state == UIGestureRecognizerStateChanged) NSLog(@"UIGestureRecognizerStateChanged %f", CACurrentMediaTime());

            break;

        case UIGestureRecognizerStateEnded:
            type = LI_TOUCH_EVENT_HOVER_LEAVE;
            // NSLog(@"UIGestureRecognizerStateEnded %f", CACurrentMediaTime());
            break;
        default:
            return;
    }
    
    if(gesture.state==UIGestureRecognizerStateEnded){
        dispatch_time_t delayTime = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.008 * NSEC_PER_SEC));
        dispatch_after(delayTime, dispatch_get_main_queue(), ^{// Code to execute after the delay
            self->isPencilHovering = false;
        });
    }

    CGPoint originalLocation = [gesture locationInView:self];
    CGPoint location = [self adjustCoordinatesForVideoArea:originalLocation];
    PencilHandler* handler = PencilHandler.shared;
    location = CGPointApplyAffineTransform(location, CGAffineTransformMakeTranslation(handler.pencilTipOffset.x, handler.pencilTipOffset.y));
    
    CGSize videoSize = [self getVideoAreaSize];
    
    float distance = 0.0f;
#if defined(__IPHONE_16_1) || defined(__TVOS_16_1)
    if (@available(iOS 16.1, *)) {
        distance = gesture.zOffset;
    }
#endif
    
    uint16_t rotationAngle = LI_ROT_UNKNOWN;
    uint8_t tiltAngle = LI_TILT_UNKNOWN;
    uint16_t barrelRoll = LI_BARREL_ROLL_UNKNOWN;
#if defined(__IPHONE_16_4) || defined(__TVOS_16_4)
    if (@available(iOS 16.4, *)) {
        rotationAngle = [self getRotationFromAzimuthAngle:[gesture azimuthAngleInView:self]];
        tiltAngle = [self getTiltFromAltitudeAngle:gesture.altitudeAngle];
    }
#endif

    if (@available(iOS 17.5, *)) {
        barrelRoll = [self getBarrelRollFromRollAngle:gesture.rollAngle];
    }
    
    __block CGPoint normalizedHoverLocation = CGPointMake(location.x/videoSize.width, location.y/videoSize.height);
    dispatch_after(0, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE,0), ^{// Code to execute after the delay
        if(PencilHandler.isDrawing && PencilHandler.pencilAndHoverMode == pencilOnly && PencilHandler.pencilAndHoverMode == hoverDisabled) return;
        switch (PencilHandler.pencilAndHoverMode) {
            case pencilOnly:
                if(PencilHandler.isTurningToHover) {
                     normalizedHoverLocation = PencilHandler.shared.latestNormalizedLocation;
                    PencilHandler.isTurningToHover = false;
                }
                if(!PencilHandler.isDrawing) LiSendPenEventWithBarrelRoll(type, LI_TOOL_TYPE_PEN, 0, normalizedHoverLocation.x, normalizedHoverLocation.y, distance, 0.0f, 0.0f, rotationAngle, tiltAngle, barrelRoll) ;
                break;
            case pencilToMouse:
                if(gesture.state != UIGestureRecognizerStateEnded) [self updateCursorLocation:originalLocation isMouse:NO];
                break;
            case hoverDisabled:
                break;
            case pencilToTouch:
                /*
                LiSendPenEvent(type, LI_TOOL_TYPE_PEN, 0, location.x / videoSize.width, location.y / videoSize.height, distance, 0.0f, 0.0f, rotationAngle, tiltAngle);
                [self updateCursorLocation:location isMouse:YES]; */
                break;
            default:
                break;
        }
    });
}

#endif

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
#if TARGET_OS_TV
    return;
#else
    if ([self handleMouseButtonEvent:BUTTON_ACTION_PRESS forTouches:touches withEvent:event]) return;
    if (touchMode == TouchModeNativeOnly) {
        [touchHandler touchesBegan:touches withEvent:event];
        return; //This is a native touch oriented fork, in pure native touch mode, this call back method deals with native touch only.
    }
    // else if(touchMode == TouchModeRelative && keyboardToggleRecognizer.numberOfTouchesRequired == 1) return;
    
    NSMutableSet* pencilTouches = [NSMutableSet set];
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            [pencilTouches addObject:touch];
        }
    }
    NSMutableSet* nonPencilTouches;
    if(pencilTouches.count>0){
        [_pencilHandler touchesBegan:pencilTouches withEvent:event];
        GenericUtils.pencilInStreaming = true;
        if(touchMode == TouchModeAbsolute) [_streamFrameVC setMagnifierViewportInteractionEnabled:false];
        nonPencilTouches = [touches mutableCopy];
        [nonPencilTouches minusSet:pencilTouches];
    }
    
    Log(LOG_D, @"Touch down");
    
    // Notify of user interaction and start expiration timer
    [self startInteractionTimer];
    
    NSSet* targetTouches = nonPencilTouches ? nonPencilTouches : touches;
    if(touchMode != TouchModeAbsolute){
        if([self isOnScreenWidgetEnabled]) [self->_onScreenControls handleTouchDownEvent:targetTouches];
        [self->touchHandler touchesBegan:targetTouches withEvent:event];
    }
    else if(![_onScreenControls handleTouchDownEvent:targetTouches]) [touchHandler touchesBegan:targetTouches withEvent:event];
#endif
}

- (UIBarButtonItem *)createButtonWithImageNamed:(NSString *)imageName backgroundColor:(UIColor *)backgroundColor target:(id)target action:(SEL)action keyCode:(NSInteger)keyCode isToggleable:(BOOL)isToggleable isDoneButton:(bool)isDoneButton {
    UIImage *image = [UIImage imageNamed:imageName];
    

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    // [button setTitle:@"666" forState:UIControlStateNormal];
    [button setImage:image forState:UIControlStateNormal];

    button.frame = PublicUtils.liquidGlassEnabled ? CGRectMake(0, 0, 30, 30) : CGRectMake(0, 0, 30, 30);
    button.imageView.contentMode = UIViewContentModeScaleAspectFit;
    button.imageView.backgroundColor = backgroundColor;
    button.imageView.layer.cornerRadius = 10.0;
    button.imageEdgeInsets = (PublicUtils.liquidGlassEnabled
                              ? (isDoneButton ? UIEdgeInsetsMake(16, 16, 16, 16) : UIEdgeInsetsMake(27.5, 27.5, 27.5, 27.5))
                              : UIEdgeInsetsMake(6, 6, 6, 6));
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(button, "keyCode", @(keyCode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, "isToggleable", @(isToggleable), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, "isOn", @(NO), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIBarButtonItem *barButton = [[UIBarButtonItem alloc] initWithCustomView:button];
    return barButton;
}

- (void)toolbarButtonClicked:(UIButton *)sender {
    BOOL isToggleable = [objc_getAssociatedObject(sender, "isToggleable") boolValue];
    BOOL isOn = [objc_getAssociatedObject(sender, "isOn") boolValue];
    if (isToggleable){
        isOn = !isOn;
        // Update the button's appearance based on its new state
        if (isOn) {
            sender.imageView.backgroundColor = PublicUtils.liquidGlassEnabled ? [UIColor.systemGrayColor colorWithAlphaComponent:0.5] : [UIColor lightGrayColor];
        } else {
            sender.imageView.backgroundColor = [UIColor blackColor];
        }
    }
    // Update the new on/off state of the button
    objc_setAssociatedObject(sender, "isOn", @(isOn), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Get the keyCode parameter and convert to short for key press event
    short keyCode = [objc_getAssociatedObject(sender, "keyCode") shortValue];
    // Close keyboard if done button clicked
    if (!keyCode) {
        [keyInputField resignFirstResponder];
        isInputingText = false;
    }
    else {
        // Send key press event using keyCode parameter, toggle if necessary
        if (isToggleable){
            //	(@"keycode %x", keyCode);
            if (isOn){
                LiSendKeyboardEvent(keyCode, KEY_ACTION_DOWN, 0);
                [keysDown addObject:@(keyCode)];
            } else {
                LiSendKeyboardEvent(keyCode, KEY_ACTION_UP, 0);
                [keysDown removeObject:@(keyCode)];
            }
        }
        else {
            LiSendKeyboardEvent(keyCode, KEY_ACTION_DOWN, 0);
            usleep(50 * 1000);
            LiSendKeyboardEvent(keyCode, KEY_ACTION_UP, 0);
        }
    }
}

- (BOOL)handleMouseButtonEvent:(int)buttonAction forTouches:(NSSet *)touches withEvent:(UIEvent *)event {
    
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        for (UITouch *touch in touches) {
            if (touch.type != UITouchTypeIndirectPointer) continue;
            if (localMousePointerMode != MousePointerModeCaptured) {
                // UIKit keeps the original target through a drag, even over another view.
                if (buttonAction == BUTTON_ACTION_PRESS && touch.view != self) return YES;
            }
            else if (!lastMouseButtonMask) {
                if (touchMode == TouchModeNativeOnly) return NO;
                if (@available(iOS 14.0, *)) {
                    if ([GCMouse current] != nil) return YES;
                }
            }
            
            UIEventButtonMask normalizedButtonMask;
            
            // iOS 14 includes the released button in the buttonMask for the release
            // event, while iOS 13 does not. Normalize that behavior here.
            if (touch.phase == UITouchPhaseCancelled) {
                normalizedButtonMask = 0;
            }
            else if (@available(iOS 14.0, *)) {
                if (buttonAction == BUTTON_ACTION_RELEASE) {
                    normalizedButtonMask = event.buttonMask ? lastMouseButtonMask & ~event.buttonMask : 0;
                }
                else {
                    normalizedButtonMask = lastMouseButtonMask | event.buttonMask;
                }
            }
            else {
                normalizedButtonMask = event.buttonMask;
            }
            
            UIEventButtonMask changedButtons = lastMouseButtonMask ^ normalizedButtonMask;
                        
            for (int i = BUTTON_LEFT; i <= BUTTON_X2; i++) {
                UIEventButtonMask buttonFlag;
                
                switch (i) {
                    // Right and Middle are reversed from what iOS uses
                    case BUTTON_RIGHT:
                        buttonFlag = UIEventButtonMaskForButtonNumber(2);
                        break;
                    case BUTTON_MIDDLE:
                        buttonFlag = UIEventButtonMaskForButtonNumber(3);
                        break;
                        
                    default:
                        buttonFlag = UIEventButtonMaskForButtonNumber(i);
                        break;
                }
                
                if (changedButtons & buttonFlag) {
                    LiSendMouseButtonEvent(buttonAction, i);
                }
            }
            
            lastMouseButtonMask = normalizedButtonMask;
            return YES;
        }
    }
#endif
    
    return NO;
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    
    if (touchMode == TouchModeNativeOnly && !lastMouseButtonMask) {
        [touchHandler touchesMoved:touches withEvent:event];
        return; //This is a native touch oriented fork, in pure native touch mode, this call back method deals with native touch only.
    }
    
    NSMutableSet* pencilTouches = [NSMutableSet set];
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            [pencilTouches addObject:touch];
        }
        if (@available(iOS 13.4, *)) {
            if (touch.type == UITouchTypeIndirectPointer) {
                if (@available(iOS 14.0, *)) {
                    if ([GCMouse current] != nil && localMousePointerMode == MousePointerModeCaptured) {
                        [self stopFreePointerEdgePan];
                        // We'll handle this with GCMouse. Do nothing here.
                        return;
                    }
                }
                // We must handle this event to properly support
                // drags while the middle, X1, or X2 mouse buttons are
                // held down. For some reason, left and right buttons
                // don't require this, but we do it anyway for them too.
                // Cursor movement without a button held down is handled
                // in pointerInteraction:regionForRequest:defaultRegion.
                if(!isPencilHovering) [self updateCursorLocation:[touch locationInView:self] isMouse:YES];
                return;
            }
        }
    }
    NSMutableSet* nonPencilTouches;
    if(pencilTouches.count>0){
        [_pencilHandler touchesMoved:pencilTouches withEvent:event];
        nonPencilTouches = [touches mutableCopy];
        [nonPencilTouches minusSet:pencilTouches];
    }

    hasUserInteracted = YES;
    
    NSSet* targetTouches = nonPencilTouches ? nonPencilTouches : touches;
    
    if(!touchHandler) {
        [sessionTouchHandler touchesMoved:targetTouches withEvent:event];
        return;
    }
    
    if(self->touchMode != TouchModeAbsolute){
        [self->touchHandler touchesMoved:targetTouches withEvent:event];
        if([self isOnScreenWidgetEnabled]) [self->_onScreenControls handleTouchMovedEvent:targetTouches];
    }
    else if(![self->_onScreenControls handleTouchMovedEvent:targetTouches]) [self->touchHandler touchesMoved:targetTouches withEvent:event];
#endif
}

- (void) handleKeyCombos:(UIPress*) press{
    if(press.key.modifierFlags != comboKeyModifierFlags){
        return;
    }
    switch (press.key.keyCode) {
        case UIKeyboardHIDUsageKeyboardD:
            [_interactionDelegate streamExitRequested];
            break;
        case UIKeyboardHIDUsageKeyboardO:
            [_interactionDelegate toggleStatsOverlay];
            break;
        case UIKeyboardHIDUsageKeyboardS:
            [_interactionDelegate expandSettingsView];
            break;
        case UIKeyboardHIDUsageKeyboardM:
            [_interactionDelegate toggleMouseCapture];
            break;
        case UIKeyboardHIDUsageKeyboardC:
            [_interactionDelegate toggleMouseVisible];
            break;
        case UIKeyboardHIDUsageKeyboardQ:
            [_interactionDelegate disconnectAndQuitApp];
            break;
        default:
            break;
    }
}

- (BOOL)isOptionVerticalArrowPress:(UIPress *)press {
    if (@available(iOS 13.4, tvOS 13.4, *)) {
        UIKey *key = press.key;
        if (key == nil) {
            return NO;
        }

        return key.modifierFlags == UIKeyModifierAlternate &&
               (key.keyCode == UIKeyboardHIDUsageKeyboardUpArrow ||
                key.keyCode == UIKeyboardHIDUsageKeyboardDownArrow);
    }

    return NO;
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (@available(iOS 17.0, *)) nil;
    else {
        BOOL shouldBypassMagnifierInset = NO;
        for (UIPress *press in presses) {
            if ([self isOptionVerticalArrowPress:press]) {
                shouldBypassMagnifierInset = YES;
                break;
            }
        }
        if (shouldBypassMagnifierInset) {
            _streamFrameVC.scrollView.contentInset = UIEdgeInsetsZero;
        }
    }
    
    BOOL handled = NO;
    
    if (@available(iOS 13.4, tvOS 13.4, *)) {
        for (UIPress* press in presses) {
            [self handleKeyCombos:press];
            // For now, we'll treated it as handled if we handle at least one of the
            // UIPress events inside the set.
            if ([KeyboardSupport sendKeyEventForPress:press down:YES]) {
                // This will prevent the legacy UITextField from receiving the event
                handled = YES;
            }
        }
    }
    
    if (!handled) {
        [super pressesBegan:presses withEvent:event];
    }
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (@available(iOS 17.0, *)) nil;
    else {
        BOOL shouldRestoreMagnifierMetrics = NO;
        for (UIPress *press in presses) {
            if ([self isOptionVerticalArrowPress:press]) {
                shouldRestoreMagnifierMetrics = YES;
                break;
            }
        }
        if (shouldRestoreMagnifierMetrics) {
            [_streamFrameVC updateMagnifierViewportMetrics];
            [_streamFrameVC resetMagnifierStreamViewWithAnimated:NO];
        }
    }
    
    BOOL handled = NO;
    
    if (@available(iOS 13.4, tvOS 13.4, *)) {
        for (UIPress* press in presses) {
            // For now, we'll treated it as handled if we handle at least one of the
            // UIPress events inside the set.
            if ([KeyboardSupport sendKeyEventForPress:press down:NO]) {
                // This will prevent the legacy UITextField from receiving the event
                handled = YES;
            }
        }
    }
    
    if (!handled) {
        [super pressesEnded:presses withEvent:event];
    }
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
#if TARGET_OS_TV
    return;
#else

    if ([self handleMouseButtonEvent:BUTTON_ACTION_RELEASE forTouches:touches withEvent:event]) return;
    if (touchMode == TouchModeNativeOnly) {
        [touchHandler touchesEnded:touches withEvent:event];
        return; //This is a native touch oriented fork, in pure native touch mode, this call back method deals with native touch only.
    }
    
    NSMutableSet* pencilTouches = [NSMutableSet set];
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            [pencilTouches addObject:touch];
        }
    }
    NSMutableSet* nonPencilTouches;
    if(pencilTouches.count>0){
        [_pencilHandler touchesEnded:pencilTouches withEvent:event];
        nonPencilTouches = [touches mutableCopy];
        [nonPencilTouches minusSet:pencilTouches];
    }

    Log(LOG_D, @"Touch up");
    
    hasUserInteracted = YES;
    
    NSSet* targetTouches = nonPencilTouches ? nonPencilTouches : touches;
    
    if(!touchHandler) {
        [sessionTouchHandler touchesEnded:targetTouches withEvent:event];
        return;
    }
    
    if(touchMode != TouchModeAbsolute){
        [self->touchHandler touchesEnded:targetTouches withEvent:event]; // when touches ended, must call the native touchhandler before onScreenControls, since the NSSet of touches captured by on screen button shall be updated later
        if([self isOnScreenWidgetEnabled]) [self->_onScreenControls handleTouchUpEvent:targetTouches];
    }
    else if(![_onScreenControls handleTouchUpEvent:targetTouches]) [touchHandler touchesEnded:targetTouches withEvent:event];
#endif
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
    if ([self handleMouseButtonEvent:BUTTON_ACTION_RELEASE forTouches:touches withEvent:event]) return;
    [touchHandler touchesCancelled:touches withEvent:event];
#if !TARGET_OS_TV
    if (touchMode == TouchModeNativeOnly) return; //This is a native touch oriented fork, in pure native touch mode, this call back method deals with native touch only.
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            [self touchesEnded:touches withEvent:event];
        }
    }
#endif
}

#if !TARGET_OS_TV
- (nullable RelativeTouchHandler *)trackpadViewportHandler {
    if (![sessionTouchHandler isKindOfClass:[RelativeTouchHandler class]]) return nil;
    RelativeTouchHandler *handler = (RelativeTouchHandler *)sessionTouchHandler;
    return handler.canHandleTrackpadViewportZoom ? handler : nil;
}

- (BOOL)moveCursorByDelta:(CGPoint)delta {
    RelativeTouchHandler *handler = self.trackpadViewportHandler;
    if (!handler.shouldHandleCapturedMouse) return NO;
    // Captured mouse counts are host pixels. moveCursorBy: expects unzoomed video points.
    StreamConfiguration *config = self.streamFrameVC.streamConfig;
    CGSize videoSize = [self getVideoAreaSize];
    if (config.width <= 0 || config.height <= 0 || videoSize.width <= 0 || videoSize.height <= 0) return NO;
    [handler moveCursorByDelta:CGPointMake(delta.x * videoSize.width / config.width,
                                          delta.y * videoSize.height / config.height)];
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveEvent:(UIEvent *)event API_AVAILABLE(ios(13.4)) {
    if (gestureRecognizer != trackpadPinchRecognizer) return YES;
    return event.type == UIEventTypeTransform && self.trackpadViewportHandler != nil;
}

- (BOOL)getViewportPoint:(CGPoint *)point forTrackpadPinch:(UIPinchGestureRecognizer *)gesture {
    UIScrollView *scrollView = (UIScrollView *)self.superview;
    CGRect bounds = scrollView.bounds;
    CGPoint location = [gesture locationInView:scrollView];
    location.x -= bounds.origin.x;
    location.y -= bounds.origin.y;
    if (hasViewportPoint && (!isfinite(location.x) || !isfinite(location.y) ||
                             location.x < 0 || location.x > bounds.size.width ||
                             location.y < 0 || location.y > bounds.size.height)) {
        location = lastViewportPoint;
    }
    if (!isfinite(location.x) || !isfinite(location.y)) return NO;
    point->x = MIN(MAX(location.x, 0), bounds.size.width);
    point->y = MIN(MAX(location.y, 0), bounds.size.height);
    return YES;
}

- (void)trackpadPinched:(UIPinchGestureRecognizer *)gesture {
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            [self.trackpadViewportHandler stopFreePointerEdgePan];
            lastTrackpadPinchScale = (isfinite(gesture.scale) && gesture.scale > 0) ? gesture.scale : 1.0;
            break;
        case UIGestureRecognizerStateChanged:
            if (isfinite(gesture.scale) && gesture.scale > 0 && lastTrackpadPinchScale > 0) {
                CGFloat ratio = gesture.scale / lastTrackpadPinchScale;
                RelativeTouchHandler *handler = self.trackpadViewportHandler;
                if (!handler) break;
                BOOL freePointer = localMousePointerMode != MousePointerModeCaptured;
                CGPoint point = CGPointZero;
                if (freePointer && ![self getViewportPoint:&point forTrackpadPinch:gesture]) break;
                if ([handler applyTrackpadPinchWithRatio:ratio viewportPoint:point syncFreePointer:freePointer]) {
                    if (freePointer) {
                        lastViewportPoint = point;
                        hasViewportPoint = YES;
                        lastMouseX = lastMouseY = -1;
                    }
                    lastTrackpadPinchScale = gesture.scale;
                }
            }
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            lastTrackpadPinchScale = 0;
            [self.trackpadViewportHandler stopFreePointerEdgePan];
            break;
        default:
            break;
    }
}

- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse {
    RelativeTouchHandler *handler = isMouse ? self.trackpadViewportHandler : nil;
    if (handler && [self.superview isKindOfClass:[UIScrollView class]]) {
        // Hover and drag share a viewport point unaffected by scrolling the stream underneath it.
        UIScrollView *scrollView = (UIScrollView *)self.superview;
        CGPoint point = [self convertPoint:location toView:scrollView.superview];
        point.x -= scrollView.frame.origin.x;
        point.y -= scrollView.frame.origin.y;
        BOOL canPan = handler.isZoomed || keyboardLiftedByCursorMode;
        if (canPan && hasViewportPoint && fabs(point.x - lastViewportPoint.x) < 0.01 &&
            fabs(point.y - lastViewportPoint.y) < 0.01) return;
        lastViewportPoint = point;
        hasViewportPoint = YES;
        if (canPan && [handler updateFreePointerAtViewportPoint:point]) {
            // Force the first event after returning to the unobstructed 1x view.
            lastMouseX = lastMouseY = -1;
            return;
        }
    } else if (isMouse) {
        hasViewportPoint = NO;
    }
    CGPoint normalizedLocation = [self adjustCoordinatesForVideoArea:location];
    CGSize videoSize = [self getVideoAreaSize];
    
    // Send the mouse position relative to the video region if it has changed
    // if we're receiving coordinates from a real mouse.
    //
    // NB: It is important for functionality (not just optimization) to only
    // send it if the value has changed. We will receive one of these events
    // any time the user presses a modifier key, which can result in errant
    // mouse motion when using a Citrix X1 mouse.
    if (normalizedLocation.x != lastMouseX || normalizedLocation.y != lastMouseY || !isMouse) {
        if (lastMouseX != 0 || lastMouseY != 0 || !isMouse || handler) {
            LiSendMousePositionEvent(normalizedLocation.x, normalizedLocation.y, videoSize.width, videoSize.height);
        }
        
        if (isMouse) {
            lastMouseX = normalizedLocation.x;
            lastMouseY = normalizedLocation.y;
        }
    }
}

- (UIPointerRegion *)pointerInteraction:(UIPointerInteraction *)interaction
                       regionForRequest:(UIPointerRegionRequest *)request
                          defaultRegion:(UIPointerRegion *)defaultRegion API_AVAILABLE(ios(13.4)) {
    if (@available(iOS 14.0, *)) {
        if ([GCMouse current] != nil && localMousePointerMode == MousePointerModeCaptured) {
            [self stopFreePointerEdgePan];
            // We'll handle this with GCMouse. Do nothing here.
            return nil;
        }
    }
    
    // This logic mimics what iOS does with AVLayerVideoGravityResizeAspect
    CGSize videoSize = [self getVideoAreaSize];
    CGPoint videoOrigin;
    videoOrigin = CGPointMake(self.bounds.size.width / 2 - videoSize.width / 2,
                              self.bounds.size.height / 2 - videoSize.height / 2);
    
    // Move the cursor on the host if no buttons are pressed.
    // Motion with buttons pressed in handled in touchesMoved:
    if (lastMouseButtonMask == 0 && !isPencilHovering) {
        [self updateCursorLocation:request.location isMouse:YES];
    }
    
    // The pointer interaction should cover the video region only
    return [UIPointerRegion regionWithRect:CGRectMake(videoOrigin.x, videoOrigin.y, videoSize.width, videoSize.height) identifier:nil];
}

- (void)pointerInteraction:(UIPointerInteraction *)interaction
            willExitRegion:(UIPointerRegion *)region
                  animator:(id<UIPointerInteractionAnimating>)animator API_AVAILABLE(ios(13.4)) {
    [self stopFreePointerEdgePan];
}

- (void)stopFreePointerEdgePan {
    hasViewportPoint = NO;
    [self.trackpadViewportHandler stopFreePointerEdgePan];
}

- (UIPointerStyle *)pointerInteraction:(UIPointerInteraction *)interaction styleForRegion:(UIPointerRegion *)region  API_AVAILABLE(ios(13.4)) {
    if(localMousePointerMode != 2){
        return [UIPointerStyle hiddenPointerStyle];
    }else{
        return nil;
    }
}

- (void)mouseWheelMovedContinuous:(UIPanGestureRecognizer *)gesture {
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            break;
        
        case UIGestureRecognizerStateEnded:
        default:
            // Ignore recognition failure and other states
            lastScrollTranslation = CGPointMake(0, 0);
            scrollRemainderX = scrollRemainderY = 0;
            return;
    }
    
    UIView *referenceView = self.superview ?: self;
    CGPoint currentScrollTranslation = [gesture translationInView:referenceView];
    const double translationMultiplier = 120.0 * 20.0; // WHEEL_DELTA * 20
    const double scrollSensitivity = settings.scrollSensitivity ? settings.scrollSensitivity.doubleValue : 1.0;
    const CGFloat refHeight = self.bounds.size.height > 0 ? self.bounds.size.height : referenceView.bounds.size.height;
    const CGFloat refWidth = self.bounds.size.width > 0 ? self.bounds.size.width : referenceView.bounds.size.width;

    if (refHeight > 0) {
        double rawDeltaY = ((currentScrollTranslation.y - lastScrollTranslation.y) / refHeight) * translationMultiplier * scrollSensitivity;
        if (settings.reverseMouseWheelDirection) rawDeltaY = -rawDeltaY;
        rawDeltaY = fmax(-32767.0, fmin(32767.0, rawDeltaY + scrollRemainderY));
        short translationDeltaY = (short)rawDeltaY;
        scrollRemainderY = rawDeltaY - translationDeltaY;
        if (translationDeltaY != 0) {
            LiSendHighResScrollEvent(translationDeltaY);
        }
    }

    if (refWidth > 0) {
        double rawDeltaX = ((currentScrollTranslation.x - lastScrollTranslation.x) / refWidth) * translationMultiplier * scrollSensitivity;
        // Direction is reversed from vertical scrolling
        double hScrollDelta = fmax(-32767.0, fmin(32767.0, -rawDeltaX + scrollRemainderX));
        short translationDeltaX = (short)hScrollDelta;
        scrollRemainderX = hScrollDelta - translationDeltaX;
        if (translationDeltaX != 0) {
            LiSendHighResHScrollEvent(translationDeltaX);
        }
    }
    lastScrollTranslation = currentScrollTranslation;
}

- (void)mouseWheelMovedDiscrete:(UIPanGestureRecognizer *)gesture {
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            break;
        
        case UIGestureRecognizerStateEnded:
        default:
            // Ignore recognition failure and other states
            lastScrollTranslation = CGPointMake(0, 0);
            return;
    }
    
    // Using velocityInView is 0 for discrete scroll events
    // when scrolling very slowly, but translationInView does work.
    CGPoint currentScrollTranslation = [gesture translationInView:self];
    
    {
        short translationDeltaY = currentScrollTranslation.y - lastScrollTranslation.y;
        if(settings.reverseMouseWheelDirection) translationDeltaY = - translationDeltaY;
        if (translationDeltaY != 0) {
            LiSendScrollEvent(translationDeltaY > 0 ? 1 : -1);
        }
    }

    {
        short translationDeltaX = currentScrollTranslation.x - lastScrollTranslation.x;
        if (translationDeltaX != 0) {
            // Direction is reversed from vertical scrolling
            LiSendHScrollEvent(translationDeltaX < 0 ? 1 : -1);
        }
    }
    
    lastScrollTranslation = currentScrollTranslation;
}

#endif

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (@available(iOS 13.0, *)) {
        // Disable the 3 finger tap gestures that trigger the copy/paste/undo toolbar on iOS 13+
        return gestureRecognizer.name == nil || ![gestureRecognizer.name hasPrefix:@"kbProductivity."];
    }
    else {
        return YES;
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    return [IMEHelper handleReturn:textField];
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    if (textField == keyInputField) {
        [IMEHelper didEndEditing:textField];
    }
    for (NSNumber* keyCode in keysDown) {
        LiSendKeyboardEvent([keyCode shortValue], KEY_ACTION_UP, 0);
    }
    [keysDown removeAllObjects];
}

#if !TARGET_OS_TV
- (void)inputAccessoryBarDidTapClose:(InputAccessoryBar *)bar  API_AVAILABLE(ios(13.0)){
    [keyInputField resignFirstResponder];
    isInputingText = false;
}
#endif

- (void)onKeyboardPressed:(UITextField *)textField {
    [IMEHelper handleEditingChanged:textField];
}

- (void)specialCharPressed:(UIKeyCommand *)cmd {
    struct KeyEvent event = [KeyboardSupport translateKeyEvent:0x20 withModifierFlags:[cmd modifierFlags]];
    event.keycode = [[dictCodes valueForKey:[cmd input]] intValue];
    [self sendLowLevelEvent:event];
}

- (void)keyPressed:(UIKeyCommand *)cmd {
    struct KeyEvent event = [KeyboardSupport translateKeyEvent:[[cmd input] characterAtIndex:0] withModifierFlags:[cmd modifierFlags]];
    [self sendLowLevelEvent:event];
}

- (void)sendLowLevelEvent:(struct KeyEvent)event {
    [IMEHelper sendKeyWithCode:event.keycode modifierCode:event.modifierKeycode modifiers:event.modifier];
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (NSArray<UIKeyCommand *> *)keyCommands
{
    NSString *charset = @"qwertyuiopasdfghjklzxcvbnm1234567890\t§[]\\'\"/.,`<>-´ç+`¡'º;ñ= ";
    
    NSMutableArray<UIKeyCommand *> * commands = [NSMutableArray<UIKeyCommand *> array];
    dictCodes = [[NSDictionary alloc] initWithObjectsAndKeys: [NSNumber numberWithInt: 0x0d], @"\r", [NSNumber numberWithInt: 0x08], @"\b", [NSNumber numberWithInt: 0x1b], UIKeyInputEscape, [NSNumber numberWithInt: 0x28], UIKeyInputDownArrow, [NSNumber numberWithInt: 0x26], UIKeyInputUpArrow, [NSNumber numberWithInt: 0x25], UIKeyInputLeftArrow, [NSNumber numberWithInt: 0x27], UIKeyInputRightArrow, nil];
    
    [charset enumerateSubstringsInRange:NSMakeRange(0, charset.length)
                                options:NSStringEnumerationByComposedCharacterSequences
                             usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:0 action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierShift action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierControl action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierAlternate action:@selector(keyPressed:)]];
                             }];
    
    for (NSString *c in [dictCodes keyEnumerator]) {
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:0
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift | UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift | UIKeyModifierControl
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierControl
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierControl | UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
    }
    
    return commands;
}

- (void)connectedStateDidChangeWithIdentifier:(NSUUID * _Nonnull)identifier isConnected:(BOOL)isConnected {
    NSLog(@"Citrix X1 mouse state change: %@ -> %s",
          identifier, isConnected ? "connected" : "disconnected");
}

- (void)mouseDidMoveWithIdentifier:(NSUUID * _Nonnull)identifier deltaX:(int16_t)deltaX deltaY:(int16_t)deltaY {
    accumulatedMouseDeltaX += deltaX / X1_MOUSE_SPEED_DIVISOR;
    accumulatedMouseDeltaY += deltaY / X1_MOUSE_SPEED_DIVISOR;
    
    short shortX = (short)accumulatedMouseDeltaX;
    short shortY = (short)accumulatedMouseDeltaY;
    
    if (shortX == 0 && shortY == 0) {
        return;
    }
    
    LiSendMouseMoveEvent(shortX, shortY);
    
    accumulatedMouseDeltaX -= shortX;
    accumulatedMouseDeltaY -= shortY;
}

- (int) buttonFromX1ButtonCode:(enum X1MouseButton)button {
    switch (button) {
        case X1MouseButtonLeft:
            return BUTTON_LEFT;
        case X1MouseButtonRight:
            return BUTTON_RIGHT;
        case X1MouseButtonMiddle:
            return BUTTON_MIDDLE;
        default:
            return -1;
    }
}

- (void)mouseDownWithIdentifier:(NSUUID * _Nonnull)identifier button:(enum X1MouseButton)button {
    LiSendMouseButtonEvent(BUTTON_ACTION_PRESS, [self buttonFromX1ButtonCode:button]);
}

- (void)mouseUpWithIdentifier:(NSUUID * _Nonnull)identifier button:(enum X1MouseButton)button {
    LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, [self buttonFromX1ButtonCode:button]);
}

- (void)wheelDidScrollWithIdentifier:(NSUUID * _Nonnull)identifier deltaZ:(int8_t)deltaZ {
    LiSendScrollEvent(deltaZ);
}

- (void)alterAbsTouchDragWith:(int32_t)mouseButton{
#if !TARGET_OS_TV
    if([touchHandler isKindOfClass:[AbsoluteTouchHandler class]]){
        AbsoluteTouchHandler* handler = (AbsoluteTouchHandler* )touchHandler;
        AbsoluteTouchHandler.mouseButtonForCursorMove = mouseButton;
        [handler pauseLeftButtonDrag];
    }
    else return;
#endif
}

#if !TARGET_OS_TV

- (void)switchPencilHover{
    [_pencilHandler switchPencilHover];
}

- (void)enablePencilHover{
    [_pencilHandler enablePencilHover];
}

- (void)disablePencilHover{
    [_pencilHandler disablePencilHover];
}

- (void)setAllowSingleTouchEnabled:(BOOL)enabled{
    if([touchHandler isKindOfClass:[NativeTouchHandler class]]){
        NativeTouchHandler* handler = (NativeTouchHandler* )touchHandler;
        [handler setAllowSingleTouchEnabled:enabled];
    }
}

- (void)toggleTouchDisabled:(bool)disabled{
    if (disabled && [sessionTouchHandler isKindOfClass:[RelativeTouchHandler class]]) {
        [(RelativeTouchHandler*)sessionTouchHandler reset];
    }
    touchHandler = disabled ? nil : sessionTouchHandler;
}

- (BOOL)isMultipleTouchEnabled {
    return YES;
}

#endif

- (void)cleanUp{
#if TARGET_OS_TV
    tvOSRemoteTextInputLoopActive = NO;
    [GamepadNavigationIllustrationHud setTvOSSystemTextInputActive:NO];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:VoidLinkTvOSRemoteMenuTappedNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:VoidLinkTvOSRemotePlayPauseTappedNotification object:nil];
#endif
#if !TARGET_OS_TV
    if ([sessionTouchHandler isKindOfClass:[RelativeTouchHandler class]]) {
        [(RelativeTouchHandler*)sessionTouchHandler reset];
    }
#endif
    [keyInputField resignFirstResponder];
    keyInputField.backspaceHandler = nil;
    keyInputField.delegate = nil;
}

- (void)dealloc{
    NSLog(@"dealloc streamView %f", CACurrentMediaTime());
}

@end
