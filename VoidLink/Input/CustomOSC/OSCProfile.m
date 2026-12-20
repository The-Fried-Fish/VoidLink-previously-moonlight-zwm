//
//  OSCProfile.m
//  Moonlight
//
//  Created by Long Le on 12/22/22.
//  Copyright © 2022 Moonlight Game Streaming Project. All rights reserved.
//
//  Modified by True砖家 since 2024.6.24
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

#import "OSCProfile.h"
#import "VoidLink-Swift.h"

@implementation OSCProfile

- (instancetype)init {
    if ((self = [super init])) {
        _layoutOrientation = OSCLayoutOrientationUnspecified;
        _secondaryButtonStatesEncoded = [NSMutableArray new];
        _secondaryUnfoldedExclusiveFolderSequence = -1;
        _secondaryPostExclusiveUnfoldedSequences = [NSSet set];
    }
    return self;
}

- (id) initWithName:(NSString*)name buttonStates:(NSMutableArray*)buttonStates isSelected:(BOOL)isSelected {
    if ((self = [self init])) {
        self.name = name;
        self.buttonStatesEncoded = buttonStates;
        self.isSelected = isSelected;
    }
    
    return self;
}

+ (BOOL) supportsSecureCoding {
    return YES;
}

- (void) encodeWithCoder:(NSCoder*)encoder {
    [encoder encodeObject:self.name forKey:@"name"];
    [encoder encodeBool:self.embedWithDefaultLayout forKey:@"embedWithDefaultLayout"];
    // Folder-state saves must not turn a legacy layout's unknown direction into landscape.
    if (self.layoutOrientation != OSCLayoutOrientationUnspecified) {
        [encoder encodeInteger:self.layoutOrientation forKey:@"layoutOrientation"];
    }
    [encoder encodeObject:self.buttonStatesEncoded forKey:@"buttonStates"];
    [encoder encodeBool:self.hasSecondaryLayout forKey:@"hasSecondaryLayout"];
    if (self.hasSecondaryLayout) {
        [encoder encodeObject:self.secondaryButtonStatesEncoded forKey:@"secondaryButtonStates"];
        [encoder encodeInt32:self.secondaryUnfoldedExclusiveFolderSequence forKey:@"secondaryUnfoldedExclusiveFolderSequence"];
        [encoder encodeObject:self.secondaryPostExclusiveUnfoldedSequences forKey:@"secondaryPostExclusiveUnfoldedSequences"];
    }
    [encoder encodeInt32:self.unfoldedExclusiveFolderSequence forKey:@"unfoldedExclusiveFolderSequence"];
    [encoder encodeObject:self.postExclusiveUnfoldedSequences forKey:@"postExclusiveUnfoldedSequences"];
    [encoder encodeBool:self.isSelected forKey:@"isSelected"];
    [encoder encodeBool:self.useBuiltinGyro forKey:@"useBuiltinGyro"];
    [encoder encodeBool:self.swapYawAndRoll forKey:@"swapYawAndRoll"];
    [encoder encodeInt64:self.mapGyroTo forKey:@"mapGyroTo"];
    [encoder encodeBool:self.yawPitchToRightStick forKey:@"yawPitchToRightStick"];
    [encoder encodeBool:self.rollToLeftStick forKey:@"rollToLeftStick"];
    [encoder encodeBool:self.synthesizePhysicalStick forKey:@"synthesizePhysicalStick"];
    [encoder encodeFloat:self.gyroSensitivityYaw forKey:@"gyroSensitivityYaw"];
    [encoder encodeFloat:self.gyroSensitivityPitch forKey:@"gyroSensitivityPitch"];
    [encoder encodeFloat:self.gyroSensitivityRoll forKey:@"gyroSensitivityRoll"];
    [encoder encodeFloat:self.accelSensitivityX forKey:@"accelSensitivityX"];
    [encoder encodeFloat:self.accelSensitivityY forKey:@"accelSensitivityY"];
    [encoder encodeFloat:self.accelSensitivityZ forKey:@"accelSensitivityZ"];
    [encoder encodeDouble:self.gyroToStickMinOffset forKey:@"gyroToStickMinOffset"];
    [encoder encodeDouble:self.physicalLeftStickMinOffset forKey:@"physicalLeftStickMinOffset"];
    [encoder encodeDouble:self.physicalRightStickMinOffset forKey:@"physicalRightStickMinOffset"];
    [encoder encodeInt:self.controllerGyroSwitchMode forKey:@"controllerGyroSwitchMode"];
    [encoder encodeBool:self.reverseGyroHoldButton forKey:@"reverseGyroHoldButton"];
    [encoder encodeInt:self.controllerGyroSwitchHold forKey:@"controllerGyroSwitchHold"];
    [encoder encodeInt:self.controllerGyroSwitchToggle forKey:@"controllerGyroSwitchToggle"];
    [encoder encodeFloat:self.pointerVelocityModeDivider forKey:@"pointerVelocityModeDivider"];
    [encoder encodeInt:self.touchMode forKey:@"touchMode"];
    [encoder encodeFloat:self.touchPointerVelocityFactor forKey:@"touchPointerVelocityFactor"];
    [encoder encodeCGPoint:self.normalizedStreamViewOffset forKey:@"normalizedStreamViewOffset"];
    [encoder encodeFloat:self.streamViewScale forKey:@"streamViewScale"];
    [encoder encodeFloat:self.dualSenseTransient forKey:@"dualSenseTransient"];
    [encoder encodeBool:self.gamepadOverlayEnabled forKey:@"gamepadOverlayEnabled"];
    
    [encoder encodeObject:self.pressureCurvePoints forKey:@"pressureCurvePoints"];
    // [encoder encodeObject:self.initialTouchPressureCurvePoints forKey:@"initialTouchPressureCurvePoints"];
    [encoder encodeInt:self.phase1StrokeSampleIndexEnd forKey:@"phase1StrokeSampleIndexEnd"];
    [encoder encodeInt:self.phase2StrokeSampleIndexEnd forKey:@"phase2StrokeSampleIndexEnd"];
    [encoder encodeDouble:self.strokeEqualizationStrength forKey:@"strokeEqualizationStrength"];
    [encoder encodeBool:self.pressureCurveEnabled forKey:@"pressureCurveEnabled"];
    [encoder encodeBool:self.doubleTapShorcutEnabled forKey:@"doubleTapShorcutEnabled"];
    [encoder encodeObject:self.brushShortcut forKey:@"brushShortcut"];
    [encoder encodeObject:self.eraserShortcut forKey:@"eraserShortcut"];
    [encoder encodeBool:self.squeezeShorcutEnabled forKey:@"squeezeShorcutEnabled"];
    [encoder encodeBool:self.reverseBarrelRoll forKey:@"reverseBarrelRoll"];
    [encoder encodeObject:self.squeezeStartShortcut forKey:@"squeezeStartShortcut"];
    [encoder encodeObject:self.squeezeEndShortcut forKey:@"squeezeEndShortcut"];
    [encoder encodeBool:self.pencilPausesNativeTouch forKey:@"pencilPausesNativeTouch"];
    [encoder encodeBool:self.disablePencilSlideGestures forKey:@"disablePencilSlideGestures"];
    [encoder encodeInt64:self.pencilAndHoverMode forKey:@"pencilHoverMode"];
}

- (id) initWithCoder:(NSCoder*)decoder {
    if (self = [super init]) {
        self.name =
            [decoder decodeObjectOfClasses:
                [NSSet setWithObjects:
                    [NSString class],
                    nil]
                                       forKey:@"name"];
        self.buttonStatesEncoded =
            [decoder decodeObjectOfClasses:
                [NSSet setWithObjects:
                    [NSMutableArray class],
                    [NSArray class],
                    [NSData class],
                    nil]
                                       forKey:@"buttonStates"];
        NSInteger direction = [decoder containsValueForKey:@"layoutOrientation"]
            ? [decoder decodeIntegerForKey:@"layoutOrientation"] : OSCLayoutOrientationUnspecified;
        self.layoutOrientation = direction == OSCLayoutOrientationLandscape || direction == OSCLayoutOrientationPortrait
            ? direction : OSCLayoutOrientationUnspecified;
        self.embedWithDefaultLayout = [decoder decodeBoolForKey:@"embedWithDefaultLayout"];
        self.hasSecondaryLayout = [decoder containsValueForKey:@"hasSecondaryLayout"] && [decoder decodeBoolForKey:@"hasSecondaryLayout"] && [decoder containsValueForKey:@"secondaryButtonStates"];
        self.secondaryButtonStatesEncoded = self.hasSecondaryLayout
            ? [[decoder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSMutableArray.class, NSData.class, nil]
                                       forKey:@"secondaryButtonStates"] mutableCopy] : [NSMutableArray new];
        if (!self.secondaryButtonStatesEncoded) self.secondaryButtonStatesEncoded = [NSMutableArray new];
        self.secondaryUnfoldedExclusiveFolderSequence = [decoder containsValueForKey:@"secondaryUnfoldedExclusiveFolderSequence"]
            ? [decoder decodeInt32ForKey:@"secondaryUnfoldedExclusiveFolderSequence"] : -1;
        self.secondaryPostExclusiveUnfoldedSequences = [decoder containsValueForKey:@"secondaryPostExclusiveUnfoldedSequences"]
            ? ([decoder decodeObjectOfClasses:[NSSet setWithObjects:NSSet.class, NSMutableSet.class, NSNumber.class, nil]
                                      forKey:@"secondaryPostExclusiveUnfoldedSequences"] ?: [NSSet set]) : [NSSet set];
        self.unfoldedExclusiveFolderSequence = [decoder containsValueForKey:@"unfoldedExclusiveFolderSequence"] ? [decoder decodeInt32ForKey:@"unfoldedExclusiveFolderSequence"] : -1;
        self.postExclusiveUnfoldedSequences = [decoder containsValueForKey:@"postExclusiveUnfoldedSequences"] ?
            [decoder decodeObjectOfClasses:
                [NSSet setWithObjects:
                 [NSMutableSet class],
                 [NSSet class],
                 [NSNumber class],
                    nil]
                                    forKey:@"postExclusiveUnfoldedSequences"] :
            [NSSet set];
        self.isSelected = [decoder decodeBoolForKey:@"isSelected"];
        self.useBuiltinGyro = [decoder containsValueForKey:@"useBuiltinGyro"] ? [decoder decodeBoolForKey:@"useBuiltinGyro"] : true;
        self.swapYawAndRoll = [decoder containsValueForKey:@"swapYawAndRoll"] ? [decoder decodeBoolForKey:@"swapYawAndRoll"] : false;
        self.mapGyroTo = [decoder containsValueForKey:@"mapGyroTo"] ? [decoder decodeInt64ForKey:@"mapGyroTo"] : mapGyroToMouse;
        self.yawPitchToRightStick = [decoder containsValueForKey:@"yawPitchToRightStick"] ? [decoder decodeBoolForKey:@"yawPitchToRightStick"] : true;
        self.rollToLeftStick = [decoder containsValueForKey:@"rollToLeftStick"] ? [decoder decodeBoolForKey:@"rollToLeftStick"] : false;
        self.synthesizePhysicalStick = [decoder containsValueForKey:@"synthesizePhysicalStick"] ? [decoder decodeBoolForKey:@"synthesizePhysicalStick"] : true;
        self.gyroSensitivityYaw = [decoder containsValueForKey:@"gyroSensitivityYaw"] ? [decoder decodeFloatForKey:@"gyroSensitivityYaw"] : 1.0;
        self.gyroSensitivityPitch = [decoder containsValueForKey:@"gyroSensitivityPitch"] ? [decoder decodeFloatForKey:@"gyroSensitivityPitch"] : 1.0;
        self.gyroSensitivityRoll = [decoder containsValueForKey:@"gyroSensitivityRoll"] ? [decoder decodeFloatForKey:@"gyroSensitivityRoll"] : 1.0;
        self.accelSensitivityX = [decoder containsValueForKey:@"accelSensitivityX"] ? [decoder decodeFloatForKey:@"accelSensitivityX"] : 1.0;
        self.accelSensitivityY = [decoder containsValueForKey:@"accelSensitivityY"] ? [decoder decodeFloatForKey:@"accelSensitivityY"] : 1.0;
        self.accelSensitivityZ = [decoder containsValueForKey:@"accelSensitivityZ"] ? [decoder decodeFloatForKey:@"accelSensitivityZ"] : 1.0;
        self.gyroToStickMinOffset = [decoder containsValueForKey:@"gyroToStickMinOffset"] ? [decoder decodeDoubleForKey:@"gyroToStickMinOffset"] : 0;
        self.physicalLeftStickMinOffset = [decoder containsValueForKey:@"physicalLeftStickMinOffset"] ? [decoder decodeDoubleForKey:@"physicalLeftStickMinOffset"] : 0;
        self.physicalRightStickMinOffset = [decoder containsValueForKey:@"physicalRightStickMinOffset"] ? [decoder decodeDoubleForKey:@"physicalRightStickMinOffset"] : 0;
        self.controllerGyroSwitchMode = [decoder containsValueForKey:@"controllerGyroSwitchMode"] ? [decoder decodeIntForKey:@"controllerGyroSwitchMode"] : ControllerGyroSwitchModeDisabled;
        self.reverseGyroHoldButton = [decoder containsValueForKey:@"reverseGyroHoldButton"] ? [decoder decodeBoolForKey:@"reverseGyroHoldButton"] : false;
        self.controllerGyroSwitchHold = [decoder containsValueForKey:@"controllerGyroSwitchHold"] ? [decoder decodeIntForKey:@"controllerGyroSwitchHold"] : ControllerElementNull;
        self.controllerGyroSwitchToggle = [decoder containsValueForKey:@"controllerGyroSwitchToggle"] ? [decoder decodeIntForKey:@"controllerGyroSwitchToggle"] : ControllerElementNull;
        
        self.touchMode = [decoder containsValueForKey:@"touchMode"] ? [decoder decodeIntForKey:@"touchMode"] : TouchModeNative;
        if(self.touchMode == TouchModeNativeOnly) self.touchMode = TouchModeNative;
        
        self.pointerVelocityModeDivider = [decoder containsValueForKey:@"pointerVelocityModeDivider"] ? [decoder decodeFloatForKey:@"pointerVelocityModeDivider"] : 0.5;
        self.touchPointerVelocityFactor = [decoder containsValueForKey:@"touchPointerVelocityFactor"] ? [decoder decodeFloatForKey:@"touchPointerVelocityFactor"] : 1.0;
        
        self.normalizedStreamViewOffset = [decoder containsValueForKey:@"normalizedStreamViewOffset"] ? [decoder decodeCGPointForKey:@"normalizedStreamViewOffset"] : CGPointZero;
        self.streamViewScale = [decoder containsValueForKey:@"streamViewScale"] ? [decoder decodeFloatForKey:@"streamViewScale"] : 1.0;
        self.dualSenseTransient = [decoder containsValueForKey:@"dualSenseTransient"] ? [decoder decodeFloatForKey:@"dualSenseTransient"] : 1.0;

        self.gamepadOverlayEnabled = [decoder containsValueForKey:@"gamepadOverlayEnabled"] ? [decoder decodeBoolForKey:@"gamepadOverlayEnabled"] : false;

        self.pressureCurvePoints =
            [decoder containsValueForKey:@"pressureCurvePoints"]
            ? [decoder decodeObjectOfClasses:
                    [NSSet setWithObjects:
                    [NSArray class],
                    [NSNumber class],
                                    nil]
                                            forKey:@"pressureCurvePoints"]
            : @[@0.0, @0.0, @1.0, @1.0];
        
        /* self.initialTouchPressureCurvePoints =
            [decoder containsValueForKey:@"initialTouchPressureCurvePoints"]
            ? [decoder decodeObjectOfClasses:
                    [NSSet setWithObjects:
                    [NSArray class],
                    [NSNumber class],
                                    nil]
                                            forKey:@"initialTouchPressureCurvePoints"]
            : @[@0.0, @0.0, @1.0, @1.0]; */
        
        self.phase1StrokeSampleIndexEnd = [decoder containsValueForKey:@"phase1StrokeSampleIndexEnd"] ? [decoder decodeIntForKey:@"phase1StrokeSampleIndexEnd"] : 10;
        self.phase2StrokeSampleIndexEnd = [decoder containsValueForKey:@"phase2StrokeSampleIndexEnd"] ? [decoder decodeIntForKey:@"phase2StrokeSampleIndexEnd"] : 24;
        self.strokeEqualizationStrength = [decoder containsValueForKey:@"strokeEqualizationStrength"] ? [decoder decodeFloatForKey:@"strokeEqualizationStrength"] : 1.0;

        self.pressureCurveEnabled = [decoder containsValueForKey:@"pressureCurveEnabled"] ? [decoder decodeBoolForKey:@"pressureCurveEnabled"] : false;
        
        self.doubleTapShorcutEnabled = [decoder containsValueForKey:@"doubleTapShorcutEnabled"] ? [decoder decodeBoolForKey:@"doubleTapShorcutEnabled"] : false;
        self.brushShortcut =
        [decoder containsValueForKey:@"brushShortcut"]
        ? [decoder decodeObjectOfClasses:
                [NSSet setWithObjects:
                    [NSString class],
                    nil]
                                       forKey:@"brushShortcut"]
        : @"";
        
        self.eraserShortcut =
        [decoder containsValueForKey:@"eraserShortcut"]
        ? [decoder decodeObjectOfClasses:
            [NSSet setWithObjects:
                [NSString class],
                nil]
                                   forKey:@"eraserShortcut"]
        : @"";
        
        self.squeezeShorcutEnabled = [decoder containsValueForKey:@"squeezeShorcutEnabled"] ? [decoder decodeBoolForKey:@"squeezeShorcutEnabled"] : false;
        self.squeezeStartShortcut =
        [decoder containsValueForKey:@"squeezeStartShortcut"]
        ? [decoder decodeObjectOfClasses:
                [NSSet setWithObjects:
                    [NSString class],
                    nil]
                                       forKey:@"squeezeStartShortcut"]
        : @"";
        
        self.squeezeEndShortcut =
        [decoder containsValueForKey:@"squeezeEndShortcut"]
        ? [decoder decodeObjectOfClasses:
                [NSSet setWithObjects:
                    [NSString class],
                    nil]
                                       forKey:@"squeezeEndShortcut"]
        : @"";

        self.reverseBarrelRoll = [decoder containsValueForKey:@"reverseBarrelRoll"] ? [decoder decodeBoolForKey:@"reverseBarrelRoll"] : false;
        self.pencilPausesNativeTouch = [decoder containsValueForKey:@"pencilPausesNativeTouch"] ? [decoder decodeBoolForKey:@"pencilPausesNativeTouch"] : false;
        self.disablePencilSlideGestures = [decoder containsValueForKey:@"disablePencilSlideGestures"] ? [decoder decodeBoolForKey:@"disablePencilSlideGestures"] : false;
        self.pencilAndHoverMode = [decoder containsValueForKey:@"pencilHoverMode"] ? [decoder decodeInt64ForKey:@"pencilHoverMode"] : pencilOnly;
    }
    
    return self;
}

- (nonnull id)mutableCopyWithZone:(nullable NSZone *)zone {
    OSCProfile *copy = [[[self class] allocWithZone:zone] init];
    copy.name = [self.name mutableCopy]; // NSString → NSMutableString
    copy.layoutOrientation = self.layoutOrientation;
    copy.embedWithDefaultLayout = self.embedWithDefaultLayout;
    copy.buttonStatesEncoded = [[NSMutableArray alloc] initWithArray:self.buttonStatesEncoded copyItems:YES];
    copy.unfoldedExclusiveFolderSequence = self.unfoldedExclusiveFolderSequence;
    copy.postExclusiveUnfoldedSequences = [self.postExclusiveUnfoldedSequences copy];
    copy.hasSecondaryLayout = self.hasSecondaryLayout;
    copy.secondaryButtonStatesEncoded = [[NSMutableArray alloc] initWithArray:self.secondaryButtonStatesEncoded copyItems:YES];
    copy.secondaryUnfoldedExclusiveFolderSequence = self.secondaryUnfoldedExclusiveFolderSequence;
    copy.secondaryPostExclusiveUnfoldedSequences = [self.secondaryPostExclusiveUnfoldedSequences copy];
    copy.isSelected = self.isSelected;
    copy.useBuiltinGyro = self.useBuiltinGyro;
    copy.swapYawAndRoll = self.swapYawAndRoll;
    copy.mapGyroTo = self.mapGyroTo;
    copy.yawPitchToRightStick = self.yawPitchToRightStick;
    copy.rollToLeftStick = self.rollToLeftStick;
    copy.synthesizePhysicalStick = self.synthesizePhysicalStick;
    copy.gyroSensitivityYaw = self.gyroSensitivityYaw;
    copy.gyroSensitivityPitch = self.gyroSensitivityPitch;
    copy.gyroSensitivityRoll = self.gyroSensitivityRoll;
    copy.accelSensitivityX = self.accelSensitivityX;
    copy.accelSensitivityY = self.accelSensitivityY;
    copy.accelSensitivityZ = self.accelSensitivityZ;
    copy.gyroToStickMinOffset = self.gyroToStickMinOffset;
    copy.physicalLeftStickMinOffset = self.physicalLeftStickMinOffset;
    copy.physicalRightStickMinOffset = self.physicalRightStickMinOffset;
    copy.controllerGyroSwitchMode = self.controllerGyroSwitchMode;
    copy.reverseGyroHoldButton = self.reverseGyroHoldButton;
    copy.controllerGyroSwitchHold = self.controllerGyroSwitchHold;
    copy.controllerGyroSwitchToggle = self.controllerGyroSwitchToggle;
    copy.touchMode = self.touchMode;
    copy.pointerVelocityModeDivider = self.pointerVelocityModeDivider;
    copy.touchPointerVelocityFactor = self.touchPointerVelocityFactor;
    copy.normalizedStreamViewOffset = self.normalizedStreamViewOffset;
    copy.streamViewScale = self.streamViewScale;
    copy.dualSenseTransient = self.dualSenseTransient;
    copy.gamepadOverlayEnabled = self.gamepadOverlayEnabled;
    copy.pressureCurvePoints = [[NSMutableArray alloc] initWithArray:self.pressureCurvePoints copyItems:YES];
    // copy.initialTouchPressureCurvePoints = [[NSMutableArray alloc] initWithArray:self.initialTouchPressureCurvePoints copyItems:YES];
    copy.phase1StrokeSampleIndexEnd = self.phase1StrokeSampleIndexEnd;
    copy.phase2StrokeSampleIndexEnd = self.phase2StrokeSampleIndexEnd;
    copy.strokeEqualizationStrength = self.strokeEqualizationStrength;
    copy.pressureCurveEnabled = self.pressureCurveEnabled;
    copy.doubleTapShorcutEnabled = self.doubleTapShorcutEnabled;
    copy.brushShortcut = [self.brushShortcut mutableCopy]; // NSString → NSMutableString
    copy.eraserShortcut = [self.eraserShortcut mutableCopy]; // NSString → NSMutableString
    copy.squeezeShorcutEnabled = self.squeezeShorcutEnabled;
    copy.squeezeStartShortcut = [self.squeezeStartShortcut mutableCopy]; // NSString → NSMutableString
    copy.squeezeEndShortcut = [self.squeezeEndShortcut mutableCopy]; // NSString → NSMutableString
    copy.reverseBarrelRoll = self.reverseBarrelRoll;
    copy.pencilPausesNativeTouch = self.pencilPausesNativeTouch;
    copy.disablePencilSlideGestures = self.disablePencilSlideGestures;
    copy.pencilAndHoverMode = self.pencilAndHoverMode;
    return copy;
}

@end
