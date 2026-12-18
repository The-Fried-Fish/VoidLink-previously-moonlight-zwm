//
//  RelativeTouchHandler.h
//  Moonlight
//
//  Created by Cameron Gutman on 11/1/20.
//  Copyright © 2020 Moonlight Game Streaming Project. All rights reserved
//
//  Modified by True砖家 since 2024.6.23
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved
//

#import "StreamView.h"
@class TemporarySettings;
#import "CustomTapGestureRecognizer.h"

#define RIGHTCLICK_TAP_DOWN_TIME_THRESHOLD_S 0.1

NS_ASSUME_NONNULL_BEGIN

@interface RelativeTouchHandler : UIResponder

@property (nonatomic, readonly) CustomTapGestureRecognizer* mouseRightClickTapRecognizer; // this object will be passed to onscreencontrol class for areVirtualControllerTaps flag setting

- (id)initWithView:(StreamView*)view andSettings:(TemporarySettings*)settings;
- (void)reset;

@property (nonatomic, readonly) BOOL canHandleTrackpadViewportZoom;
@property (nonatomic, readonly) BOOL isZoomed;
@property (nonatomic, readonly) BOOL shouldHandleCapturedMouse;
- (BOOL)updateFreePointerAtViewportPoint:(CGPoint)viewportPoint;
- (void)stopFreePointerEdgePan;
- (BOOL)applyTrackpadPinchWithRatio:(CGFloat)ratio viewportPoint:(CGPoint)point syncFreePointer:(BOOL)syncFreePointer;
- (void)moveCursorByDelta:(CGPoint)delta;

@end

NS_ASSUME_NONNULL_END
