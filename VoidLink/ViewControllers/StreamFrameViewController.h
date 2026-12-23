//
//  StreamFrameViewController.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//
//  Modified by True砖家 since 2024.6.26
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

#import "Connection.h"
#import "FloatBuffer.h"
#import "ImGuiRenderer.h"
#import "MetalViewController.h"
#import "StreamConfiguration.h"
#import "StreamView.h"
#import "MainFrameViewController.h"
#import "StreamManager.h"

#import <AVKit/AVKit.h>
#import <UIKit/UIKit.h>

@class LayoutOnScreenControlsViewController;
@class OSCProfile;

typedef NS_ENUM(NSInteger, TransientHUDPosition) {
    TransientHUDPositionTopLeft,
    TransientHUDPositionCenter,
};

#if TARGET_OS_TV
@import GameController;

@interface StreamFrameViewController : GCEventViewController <ConnectionCallbacks, ControllerSupportDelegate, UserInteractionDelegate, UIScrollViewDelegate, AVPictureInPictureControllerDelegate>
#else
@import GameController;

@interface StreamFrameViewController : GCEventViewController <ConnectionCallbacks, ControllerSupportDelegate, UserInteractionDelegate, UIScrollViewDelegate, AVPictureInPictureControllerDelegate>
#endif
@property (nonatomic, strong) StreamManager* streamMan;
@property (nonatomic, strong) StreamView* streamView;
@property (nonatomic) StreamConfiguration* streamConfig;
@property (nonatomic, strong) AVPictureInPictureController *pipController API_AVAILABLE(ios(9.0));
@property (nonatomic, strong) AVPictureInPictureControllerContentSource *pipContentSource API_AVAILABLE(ios(15.0)); // Needed for iOS 15+ layer-based PiP
@property (nonatomic, weak) MainFrameViewController *mainFrameViewcontroller;
@property (nonatomic, assign) bool micStreamInitialized;
@property (nonatomic, assign) bool viewJustLoaded;

@property (nonatomic, strong) MetalViewController *metalViewController;
@property (nonatomic, strong) ImGuiRenderer *imguiView;
@property (nonatomic, strong) UIView* virtualGamepadOverlay;
@property (nonatomic, strong) UIScrollView* scrollView;
@property (nonatomic, readonly) UIView *widgetCanvasView;
@property (nonatomic, readonly) UIView *embeddedWidgetCanvasView;
- (UIView *)widgetCanvasForProfile:(OSCProfile *)profile;
- (UIView *)embeddedWidgetCanvasForProfile:(OSCProfile *)profile;
- (void)removeEmbeddedWidgetCanvas;

@property (nonatomic, assign) CGPoint streamViewMagnifierContentOffset;
@property (nonatomic, assign) CGFloat streamViewMagnifierZoomScale;

@property(nonatomic, assign) bool touchDisabled;
@property(nonatomic, assign) bool singleTouchDisabled;


+ (StreamFrameViewController *)sharedInstance;

#if !TARGET_OS_TV
- (void)onboardingSettingsDidChangeExpanded:(BOOL)expanded;
@property(nonatomic, readonly) BOOL streamOnboardingActive;
@property(nonatomic, readonly) NSMutableArray *cachedWidgetProfiles;
- (void)restartStreamWidgetOnboarding;
- (void)streamOnboardingWidgetProfileWillReload:(NSString *)profileName embedWithDefaultLayout:(BOOL)embedWithDefaultLayout widgetsReloaded:(BOOL)widgetsReloaded;
- (void)streamOnboardingWidgetProfileDidReload:(NSString *)profileName embedWithDefaultLayout:(BOOL)embedWithDefaultLayout widgetsReloaded:(BOOL)widgetsReloaded;
- (void)refreshStreamOrientationPolicy;
// Captured at stream start, applied only in disconnected mode.
@property (nonatomic, readonly) UIInterfaceOrientationMask streamOrientationMask;
#endif

- (void)updatePreferredDisplayMode:(BOOL)streamActive;
- (void)setUserInteractionEnabledForStreamView:(bool)enabled;
- (bool)shallDisableGyroHotSwitch;
- (void)loadGameProfileConfigs:(OSCProfile* )profile;
- (void)openWidgetProfileTableWithPickProfile:(BOOL)pickProfile;
#if !TARGET_OS_TV
- (void)toggleGamepadOverlayWithOverlayEnabled:(BOOL)overlayEnabled API_AVAILABLE(ios(13.0));
- (void)loadAbstractGamepadOverlayIfNeeded API_AVAILABLE(ios(13.0));
#endif
- (void)restorePersistedStreamViewOffsetAndScaleWithProfile:(OSCProfile* )profile;
- (void)updateMagnifierViewportMetrics;
- (void)setMagnifierViewportInteractionEnabled:(BOOL)enabled;
- (void)resetMagnifierStreamViewWithAnimated:(BOOL)animated;
- (CGPoint)restingStreamViewOffset;
- (void)updatePortraitStreamOffsetPercent:(CGFloat)percent NS_SWIFT_NAME(updatePortraitStreamOffset(percent:));
- (CGFloat)portraitStreamOffsetPercent;
// Relative to the virtual stream origin; excludes the automatic portrait resting position.
- (CGPoint)persistableMagnifierContentOffset;
- (void)bringFloatingKeyboardButtonToFront;
- (void)returnToMainFrame;
- (void)disconnectRemoteSession;
- (void)bringUpToolboxMenu;
- (void)bringUpToolboxMenuWithoutWidgetLayoutTool;
- (void)remoteTextInputForTvOS;
- (void)updateOverlayText:(NSString*)text;
- (void)updateTransientHUDText:(NSString*)text;
- (void)updateTransientHUDText:(NSString*)text position:(TransientHUDPosition)position;
- (void)updateTransientHUDText:(NSString*)text position:(TransientHUDPosition)position duration:(NSTimeInterval)duration;

@end
