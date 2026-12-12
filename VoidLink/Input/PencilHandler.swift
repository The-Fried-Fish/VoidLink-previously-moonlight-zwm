//
//  PencilHandler.swift
//  VoidLink
//
//  Created by True砖家 on 2025/11/17.
//  Copyright © 2025 True砖家 on Bilibili. All rights reserved.
//


import UIKit

@objc class PencilHandler: UIResponder, UIPencilInteractionDelegate {
    @objc static var shared: PencilHandler?
    
    /// 用来处理所有 touch 事件的宿主视图
    weak var streamView: UIView?
    // private var tickTimer: SafeTimer
    private var pencilInteraction: Any?
    private var doubleTapShortcutEnabled = false
    private var squeezeShortcutEnabled = false
    private enum SqueezeRoute {
        case native
        case shortcut(releaseKeys: [String]? = nil, releaseOnly: Bool = false)
    }
    private var activeSqueeze: SqueezeRoute?
    private var sideButtonPosition: CGPoint?
    @objc var streamAspectRatio: Float
    private var tickInterval: TimeInterval
    private var manualTick: Bool
    private var pencilTickEnabled: Bool
    private var pressureCurveEnabled: Bool = false
    @objc private(set) var pencilTipOffset: CGPoint = .zero
    private var manualHoverFlag: Bool = false
    @objc static var hoverSupported: Bool = false
    // @objc static private(set) var autoHoverTermination: Bool = false
    @objc static private(set) var pencilAndHoverMode: PencilAndHoverMode = .pencilOnly
    private(set) var pencilProEnabled: Bool = false
    private var isFirstMove: Bool = false
    private var strokeSampleIndex: Int32 = 0
    private var initialMoveEventIndexLimit: Int64
    private var touchBeganForce: Float = 0
    @objc private(set) var reverseBarrelRoll: Bool = false
    @objc static private(set) var isDrawing: Bool = false
    @objc static var isTurningToHover:Bool = false
    @objc static private(set) var pencilPausesNativeTouch: Bool = false
    
    @objc static var barrelRollChanged: Bool = false
    
    @objc var disableTilt: Bool = false

    // static private let oscProfileMan = OSCProfilesManager.sharedManager(CGRectZero)
    static private var selectedProfile:OSCProfile?

    private var strokeLUT = PressureCurveLUT(curve: PressureCurve())
    // private var initialTouchLUT = PressureCurveLUT(curve: PressureCurve())
    private var phase1StrokeSampleIndexEnd:Int32 = 0
    private var phase2StrokeSampleIndexEnd:Int32 = 0
    private var phase2EqualizationStrength:Float = 0
    
    enum StrokePhase: UInt8, CaseIterable {
        case phase1
        case phase2
        case phase3
    }
    private var strokePhase:StrokePhase = .phase1
    
    private func getStrokePhase(sampleIndex:Int32) -> StrokePhase {
        if sampleIndex > phase2StrokeSampleIndexEnd {
            return .phase3
        }
        if sampleIndex > phase1StrokeSampleIndexEnd {
            return .phase2
        }
        return .phase1
    }

    @objc init(streamView: UIView, settings: TemporarySettings) {
        self.streamView = streamView
        streamAspectRatio = (streamView as? StreamView).map { Float($0.streamAspectRatio) }
            ?? settings.width.floatValue/settings.height.floatValue
        tickInterval = TimeInterval(settings.pencilTickIntervalUs.floatValue/1000000)
        manualTick = settings.pencilTickMode.intValue == PencilTickMode.manualTick.rawValue
        pencilTickEnabled = settings.pencilTickMode.intValue != PencilTickMode.disabled.rawValue
        pencilTipOffset = CGPoint(x: CGFloat(settings.pencilTipOffsetX?.floatValue ?? 0),
                                  y: CGFloat(settings.pencilTipOffsetY?.floatValue ?? 0))
        // initialMoveEventIndexLimit = PublicUtils.currentScreen.maximumFramesPerSecond > 60 ? 4 : 2
        initialMoveEventIndexLimit = 0
        super.init()
        if #available(iOS 12.1, *) {
            setupPencilInteraction(view: streamView)
        }
        setupPressureLUT()
        PencilHandler.shared = self
    }
    
    @objc public func setupPressureLUT(profile:OSCProfile? = nil){
        var selectedProfile:OSCProfile
        if profile == nil {
            let oscProfileMan = OSCProfilesManager.sharedManager(CGRectZero)
            selectedProfile = oscProfileMan.getSelectedProfile()
        }
        else{
            selectedProfile = profile!
        }
        
        doubleTapShortcutEnabled = selectedProfile.doubleTapShorcutEnabled
        squeezeShortcutEnabled = selectedProfile.squeezeShorcutEnabled
        doubleTapShorcuts.removeAll()
        if doubleTapShortcutEnabled {
            if selectedProfile.eraserShortcut != "" {
                doubleTapShorcuts.append(selectedProfile.eraserShortcut)
            }
            if selectedProfile.brushShortcut != "" {
                doubleTapShorcuts.append(selectedProfile.brushShortcut)
            }
        }
        
        if shortcutIndex >= doubleTapShorcuts.count {
            shortcutIndex = 0
        }

        PencilHandler.squeezeStartShortcut = ""
        PencilHandler.squeezeEndShortcut = ""
        if squeezeShortcutEnabled {
            PencilHandler.squeezeStartShortcut = selectedProfile.squeezeStartShortcut
            PencilHandler.squeezeEndShortcut = selectedProfile.squeezeEndShortcut
            print("squeezeShorcutEnabled \(CACurrentMediaTime())")
        }
        
        // PencilHandler.autoHoverTermination = selectedProfile.autoPencilHoverTermination
        PencilHandler.pencilAndHoverMode = selectedProfile.pencilAndHoverMode
        
        pressureCurveEnabled = selectedProfile.pressureCurveEnabled
        reverseBarrelRoll = selectedProfile.reverseBarrelRoll
        
        if #available(iOS 15.0, *) {
            IAPManager.checkPurchaseInfo(.PencilProPack) { info in
                self.pressureCurveEnabled = self.pressureCurveEnabled && info.valid
                self.pencilTickEnabled = self.pencilTickEnabled && info.valid
                self.pencilTipOffset = info.valid ? self.pencilTipOffset : .zero
                self.pencilProEnabled = info.valid
                PencilHandler.pencilPausesNativeTouch = selectedProfile.pencilPausesNativeTouch && info.valid
            }
        }
        
        let strokePressureCurvePoints = PressureCurve.importCurvePoints(selectedProfile.pressureCurvePoints)
        let strokePressureCurve = PressureCurve()
        strokePressureCurve.polylinePoints = strokePressureCurvePoints
        strokePressureCurve.buildCurveSegments()
        
        // let initialTouchPressureCurvePoints = PressureCurve.importCurvePoints(selectedProfile.initialTouchPressureCurvePoints)
        // let initialTouchPressureCurve = PressureCurve()
        // initialTouchPressureCurve.polylinePoints = initialTouchPressureCurvePoints
        // initialTouchPressureCurve.buildCurveSegments()
        
        phase1StrokeSampleIndexEnd = selectedProfile.phase1StrokeSampleIndexEnd
        phase2StrokeSampleIndexEnd = selectedProfile.phase2StrokeSampleIndexEnd
        phase2EqualizationStrength = Float(selectedProfile.strokeEqualizationStrength)

        DispatchQueue.main.asyncAfter(deadline: .now()) {
            self.strokeLUT = PressureCurveLUT(curve: strokePressureCurve)
            // self.initialTouchLUT = PressureCurveLUT(curve: initialTouchPressureCurve)
        }
    }

    // MARK: - Touch Events

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let event = event else { return }
        previousForce = 0
        previousTargetForce = 0
        PencilHandler.isDrawing = true
        StreamFrameViewController.sharedInstance().setNeedsUpdateOfPrefersPointerLocked()
        PencilHandler.isTurningToHover = false
        // isFirstMove = true
        strokeSampleIndex = 0
        strokePhase = .phase1
        
        guard PencilHandler.pencilAndHoverMode == .pencilOnly || PencilHandler.pencilAndHoverMode == .hoverDisabled else {
            handleNonPencilModes(touches)
            return
        }
        
        for touch in touches {
            previousTipLocation = touch.preciseLocation(in: streamView)
            let coalesced = event.coalescedTouches(for: touch) ?? []
            _ = self.sendStylusEvent(touchBatch: pencilTickEnabled ? coalesced : [touch])
        }
    }

    private var previousTipLocation: CGPoint?
    private var refreshRate: CGFloat {
        return CGFloat(PublicUtils.screen(for: streamView).maximumFramesPerSecond)
    }
    
    private func speed(of touch:UITouch) -> CGFloat {
        guard let previousTipLocation else { return 0 }
        let currentLocation = touch.preciseLocation(in: streamView)
        let speed = hypot(currentLocation.x - previousTipLocation.x, currentLocation.y - previousTipLocation.y)*(refreshRate/60)
        self.previousTipLocation = currentLocation
        return speed
    }
    
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let event = event else { return }
        
        guard PencilHandler.pencilAndHoverMode == .pencilOnly || PencilHandler.pencilAndHoverMode == .hoverDisabled else {
            handleNonPencilModes(touches)
            return
        }
        
        for touch in touches {
            let coalesced = event.coalescedTouches(for: touch) ?? []
            _ = self.sendStylusEvent(touchBatch:
                                    pencilTickEnabled && !(speed(of: touch) <= 0.5 && strokePhase == .phase3)
                                     ? coalesced
                                     : [touch])
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let event = event else { return }
        
        guard PencilHandler.pencilAndHoverMode == .pencilOnly || PencilHandler.pencilAndHoverMode == .hoverDisabled else {
            handleNonPencilModes(touches)
            return
        }

        for touch in touches {
            let coalesced = event.coalescedTouches(for: touch) ?? []
            _ = self.sendStylusEvent(touchBatch: pencilTickEnabled ? coalesced : [touch])
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.touchesEnded(touches, with: event)
    }
    
    private func handleNonPencilModes(_ touches: Set<UITouch>) {
        guard let touch = touches.first else { return }
        let location = touch.location(in: streamView)
        let normalizedLocation = self.getNormalizedLocation(point: location)
        sideButtonPosition = normalizedLocation
        if let streamView = streamView as? StreamView {
            switch touch.phase {
            case .began where PencilHandler.pencilAndHoverMode == .pencilToMouse:
                streamView.updateCursorLocation(location, isMouse: false)
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
            case .began where PencilHandler.pencilAndHoverMode == .pencilToTouch:
                LiSendTouchEvent(UInt8(LI_TOUCH_EVENT_DOWN), 666666, Float(normalizedLocation.x), Float(normalizedLocation.y), Float((touch.force/touch.maximumPossibleForce)/sin(touch.altitudeAngle)), 0, 0, getRotation(fromAzimuthAngle: Float(touch.azimuthAngle(in: streamView))))
            case .moved where PencilHandler.pencilAndHoverMode == .pencilToMouse:
                streamView.updateCursorLocation(location, isMouse: false)
            case .moved where PencilHandler.pencilAndHoverMode == .pencilToTouch:
                LiSendTouchEvent(UInt8(LI_TOUCH_EVENT_MOVE), 666666, Float(normalizedLocation.x), Float(normalizedLocation.y), Float((touch.force/touch.maximumPossibleForce)/sin(touch.altitudeAngle)), 0, 0, getRotation(fromAzimuthAngle: Float(touch.azimuthAngle(in: streamView))))
            case .ended where PencilHandler.pencilAndHoverMode == .pencilToMouse,
                 .cancelled where PencilHandler.pencilAndHoverMode == .pencilToMouse:
                streamView.updateCursorLocation(location, isMouse: false)
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
            case .ended where PencilHandler.pencilAndHoverMode == .pencilToTouch,
                 .cancelled where PencilHandler.pencilAndHoverMode == .pencilToTouch:
                LiSendTouchEvent(UInt8(LI_TOUCH_EVENT_UP), 666666, Float(normalizedLocation.x), Float(normalizedLocation.y), 0, 0, 0, 0)
            default:
                break
            }
        }
    }

    // MARK: - Core Logic
    
    func getVideoAreaSize()-> CGSize {
        guard let streamView = streamView else { return CGSize(width: 0, height: 0) }
        if let streamView = streamView as? StreamView {
            return streamView.inputGeometry.videoRect.size
        }
        if streamView.bounds.size.width > streamView.bounds.size.height * CGFloat(streamAspectRatio) {
            return CGSizeMake(streamView.bounds.size.height * CGFloat(streamAspectRatio), streamView.bounds.size.height);
        } else {
            return CGSizeMake(streamView.bounds.size.width, streamView.bounds.size.width / CGFloat(streamAspectRatio));
        }
    }
    
    func adjustCoordinatesForVideoArea(point: CGPoint) -> CGPoint {
        guard let streamView = streamView else { return CGPoint(x: 0, y: 0) }

        var x = point.x - streamView.bounds.origin.x
        var y = point.y - streamView.bounds.origin.y

        if x < streamView.bounds.width / 2 {
            x -= 1
        } else {
            x += 1
        }

        if y < streamView.bounds.height / 2 {
            y -= 1
        } else {
            y += 1
        }

        let videoSize = getVideoAreaSize() // 返回 CGSize
        let videoOrigin = CGPoint(
            x: streamView.bounds.width / 2 - videoSize.width / 2,
            y: streamView.bounds.height / 2 - videoSize.height / 2
        )

        let confinedX = min(max(x, videoOrigin.x), videoOrigin.x + videoSize.width) - videoOrigin.x
        let confinedY = min(max(y, videoOrigin.y), videoOrigin.y + videoSize.height) - videoOrigin.y

        return CGPoint(x: confinedX, y: confinedY)
    }

    
    func getRotation(fromAzimuthAngle azimuthAngle: Float) -> UInt16 {
        var rotationAngle = (azimuthAngle - .pi / 2) * (180.0 / .pi)  // 弧度转角度
        if rotationAngle < 0 {
            rotationAngle += 360
        }
        return UInt16(rotationAngle)
    }
    
    func getTilt(fromAltitudeAngle altitudeAngle: Float) -> UInt8 {
        let altitudeDegs = abs(Int16(altitudeAngle * (180.0 / .pi)))
        let tilt = disableTilt ? 0 : UInt8(90 - min(90, Int(altitudeDegs)))
        return tilt
    }

    private var previousRollAngle: CGFloat?
    @available(iOS 17.5, *)
    func getBarrelRoll(fromRollAngle rollAngle: CGFloat) -> UInt16 {
        if let previousRollAngle = previousRollAngle, !PencilHandler.barrelRollChanged {
            PencilHandler.barrelRollChanged = rollAngle != previousRollAngle
        }
        else {
            previousRollAngle = rollAngle
        }
        let degrees = rollAngle * 180.0 / .pi
        let uiKitRoll = (degrees.truncatingRemainder(dividingBy: 360.0) + 360.0)
            .truncatingRemainder(dividingBy: 360.0)
        let twist = reverseBarrelRoll ? uiKitRoll
            : (360.0 - uiKitRoll).truncatingRemainder(dividingBy: 360.0)
        return UInt16(twist.rounded()) % 360
    }
    
    private func getNormalizedLocation(point: CGPoint) -> CGPoint {
        let location = self.adjustCoordinatesForVideoArea(point: point)
        let videoSize = self.getVideoAreaSize()
        let normalizedLocation = CGPoint(x: location.x/videoSize.width, y: location.y/videoSize.height)
        return normalizedLocation
    }

    var previousForce: Float = 0
    var previousTargetForce: Float = 0
    var phase2IndexCount: Int32 = 0
    @objc var latestNormalizedLocation: CGPoint = .zero
    private func sendStylusEvent(touchBatch: [UITouch], with event: UIEvent? = nil) -> DispatchTime {
        guard let streamView = streamView, touchBatch.count>0 else { return .now() }
        
        var tickMoment: TimeInterval = 0
        var previousTimeStamp: TimeInterval = 0
        var delay:TimeInterval = 0
        var dispatchMoment: DispatchTime = .now()
        
        phase2IndexCount = phase2StrokeSampleIndexEnd - phase1StrokeSampleIndexEnd

        for touch in touchBatch {
            let point = touch.preciseLocation(in: streamView)
                .applying(CGAffineTransform(translationX: pencilTipOffset.x, y: pencilTipOffset.y))
            let azimuth = touch.azimuthAngle(in: streamView)
            let altitude = touch.altitudeAngle
            let barrelRoll: UInt16
            if #available(iOS 17.5, *) {
                barrelRoll = pencilProEnabled ? self.getBarrelRoll(fromRollAngle: touch.rollAngle) : UInt16(LI_BARREL_ROLL_UNKNOWN)
            } else {
                barrelRoll = UInt16(LI_BARREL_ROLL_UNKNOWN)
            }
            var normalizedLocation = self.getNormalizedLocation(point: point)
            sideButtonPosition = normalizedLocation
            var force = Float(touch.force/touch.maximumPossibleForce)/sin(Float(altitude))
            force = force.isNaN ? 0 : min(max(force, 0), 1)
            force  = (self.pencilTickEnabled && force == 0) ? previousForce : force
            
            self.strokeSampleIndex += 1

            var targetForce:Float
            var equalizationStep:Float = 0
            var equalizedForce:Float = 0
            if(phase2IndexCount>0){
                equalizationStep = (phase2EqualizationStrength-1)/Float(phase2IndexCount-1)
            }

            
            strokePhase = getStrokePhase(sampleIndex: self.strokeSampleIndex)
            let forceMapping = pressureCurveEnabled ? self.strokeLUT.value(at: force) : force
            switch strokePhase {
            case .phase1:
                targetForce = pencilTickEnabled ? 0 : forceMapping
            case .phase2:
                targetForce = forceMapping
                targetForce = max(targetForce,previousTargetForce)
                equalizedForce = targetForce*(phase2EqualizationStrength - equalizationStep*Float(strokeSampleIndex-phase1StrokeSampleIndexEnd-1))
            case .phase3:
                targetForce = forceMapping
            }
            targetForce = pencilTickEnabled ? targetForce : force
            
            previousForce = force
            previousTargetForce = targetForce
            
            let eventType:UInt8
            
            switch touch.phase {
            case .began:
                eventType = UInt8(manualHoverFlag ? LI_TOUCH_EVENT_HOVER : LI_TOUCH_EVENT_DOWN)
                latestNormalizedLocation = normalizedLocation
            case .moved:
                eventType = UInt8(manualHoverFlag ? LI_TOUCH_EVENT_HOVER : LI_TOUCH_EVENT_MOVE)
                latestNormalizedLocation = normalizedLocation
            case .ended:
                eventType = UInt8(manualHoverFlag ? LI_TOUCH_EVENT_HOVER_LEAVE : LI_TOUCH_EVENT_UP)
                targetForce = 0
                previousForce = 0
                previousTargetForce = 0
                normalizedLocation = latestNormalizedLocation
            case .cancelled:
                eventType = UInt8(manualHoverFlag ? LI_TOUCH_EVENT_HOVER_LEAVE : LI_TOUCH_EVENT_UP)
                targetForce = 0
                previousForce = 0
                previousTargetForce = 0
            default:
                eventType = UInt8(LI_TOUCH_EVENT_HOVER)
            }

            delay = manualTick ? 0.0086 : 0.0086
            delay = eventType == UInt8(LI_TOUCH_EVENT_UP) ? delay : 0
            
            if previousTimeStamp == 0 {
                previousTimeStamp = touch.timestamp
                tickMoment = 0
                dispatchMoment = .now()
            }
            else {
                tickMoment += (manualTick ? tickInterval : touch.timestamp - previousTimeStamp)
            }
            
            let sendableForce = strokePhase == .phase2 ? equalizedForce : targetForce
            let sendableNormalizedLocation = normalizedLocation

            DispatchQueue.global().asyncAfter(deadline: dispatchMoment + tickMoment + delay) {
                /*
                if PencilHandler.autoHoverEnabled, eventType == UInt8(LI_TOUCH_EVENT_DOWN) {
                    LiSendPenEvent(UInt8(LI_TOUCH_EVENT_HOVER_LEAVE), UInt8(LI_TOOL_TYPE_PEN), 0, Float(normalizedLocation.x), Float(normalizedLocation.y), 0, 0, 0, self.getRotation(fromAzimuthAngle: Float(azimuth)), self.getTilt(fromAltitudeAngle: Float(altitude)))
                }
                */
                
                if self.strokePhase != .phase1 || !self.pencilTickEnabled {LiSendPenEventWithBarrelRoll(eventType, UInt8(LI_TOOL_TYPE_PEN), 0, Float(sendableNormalizedLocation.x), Float(sendableNormalizedLocation.y), sendableForce, 0, 0, self.getRotation(fromAzimuthAngle: Float(azimuth)), self.getTilt(fromAltitudeAngle: Float(altitude)), barrelRoll)}
                else {
                    LiSendPenEventWithBarrelRoll(UInt8(LI_TOUCH_EVENT_HOVER), UInt8(LI_TOOL_TYPE_PEN), 0, Float(sendableNormalizedLocation.x), Float(sendableNormalizedLocation.y), 0, 0, 0, self.getRotation(fromAzimuthAngle: Float(azimuth)), self.getTilt(fromAltitudeAngle: Float(altitude)), barrelRoll)
                }
                
                if eventType == UInt8(LI_TOUCH_EVENT_UP) {
                    PencilHandler.isDrawing = false
                    PencilHandler.isTurningToHover = true
                    if PencilHandler.pencilAndHoverMode == .hoverDisabled || !PencilHandler.hoverSupported {
                        LiSendPenEventWithBarrelRoll(UInt8(LI_TOUCH_EVENT_HOVER), UInt8(LI_TOOL_TYPE_PEN), 0, Float(self.latestNormalizedLocation.x), Float(self.latestNormalizedLocation.y), 0, 0, 0, self.getRotation(fromAzimuthAngle: Float(azimuth)), self.getTilt(fromAltitudeAngle: Float(altitude)), barrelRoll)
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.0086){
                            if !PencilHandler.isDrawing {
                                LiSendPenEventWithBarrelRoll(UInt8(LI_TOUCH_EVENT_HOVER_LEAVE), UInt8(LI_TOOL_TYPE_PEN), 0, Float(self.latestNormalizedLocation.x), Float(self.latestNormalizedLocation.y), 0, 0, 0, self.getRotation(fromAzimuthAngle: Float(azimuth)), self.getTilt(fromAltitudeAngle: Float(altitude)), barrelRoll)
                            }
                        }
                    }
                }
            }
        }
        
        return dispatchMoment + tickMoment + delay
    }
    
    @objc public func switchPencilHover(){
        manualHoverFlag = !manualHoverFlag
    }

    @objc public func updatePencilTipOffset(x: CGFloat, y: CGFloat) {
        pencilTipOffset = CGPoint(x: x, y: y)
    }
    
    @objc public func enablePencilHover(){
        manualHoverFlag = true
    }
    
    @objc public func disablePencilHover(){
        manualHoverFlag = false
    }
    
    @available(iOS 12.1, *)
    private func setupPencilInteraction(view:UIView?) {
        let interaction = UIPencilInteraction()
        guard let view else { return }
        if pencilInteraction != nil {return}
        interaction.delegate = self
        view.addInteraction(interaction)
        pencilInteraction = interaction
    }

    @available(iOS 12.1, *)
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        handleDoubleTap(at: nil)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        handleDoubleTap(at: tap.hoverPose?.location)
    }

    private func sendSideButton(_ event: Int32, at hoverPoint: CGPoint?) -> Bool {
        let position = hoverPoint.map { getNormalizedLocation(point: $0) }
            ?? sideButtonPosition ?? CGPoint(x: 0.5, y: 0.5)
        return LiSendApplePencilSideButtonEvent(UInt8(event), Float(position.x), Float(position.y)) == 0
    }

    private func handleDoubleTap(at hoverPoint: CGPoint?) {
        if !doubleTapShortcutEnabled {
            _ = sendSideButton(LI_APPLE_PENCIL_DOUBLE_TAP, at: hoverPoint)
            return
        }
        guard pencilProEnabled, !doubleTapShorcuts.isEmpty else { return }
        let keyStrings = CommandManager.shared.extractAutoReleaseButtonStrings(from: doubleTapShorcuts[shortcutIndex])
        print("pencilInteractionDidTap \(CACurrentMediaTime())")
        CommandManager.shared.sendAutoReleaseComboCommand(cmdStrings: keyStrings, delay: 0.1)
        shortcutIndex = (shortcutIndex + 1) % doubleTapShorcuts.count
    }
    
    @available(iOS 17.5, *)
    func pencilInteraction(
        _ interaction: UIPencilInteraction,
        didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
    ) {
        let route: SqueezeRoute?
        if squeeze.phase == .began {
            guard activeSqueeze == nil else { return }
            route = squeezeShortcutEnabled ? .shortcut() : .native
        } else {
            route = activeSqueeze
        }

        switch route {
        case .native:
            handleNativeSqueeze(squeeze)
        case .shortcut(let releaseKeys, let releaseOnly):
            handleShortcutSqueeze(squeeze, releaseKeys: releaseKeys, releaseOnly: releaseOnly)
        case nil:
            break
        }
    }

    @available(iOS 17.5, *)
    private func handleNativeSqueeze(_ squeeze: UIPencilInteraction.Squeeze) {
        let hoverPoint = squeeze.hoverPose?.location
        switch squeeze.phase {
        case .began:
            if sendSideButton(LI_APPLE_PENCIL_SQUEEZE_BEGIN, at: hoverPoint) {
                activeSqueeze = .native
            }
        case .changed:
            _ = sendSideButton(LI_APPLE_PENCIL_SQUEEZE_CHANGE, at: hoverPoint)
        case .ended, .cancelled:
            activeSqueeze = nil
            let event = squeeze.phase == .ended ? LI_APPLE_PENCIL_SQUEEZE_END : LI_APPLE_PENCIL_SQUEEZE_CANCEL
            _ = sendSideButton(event, at: hoverPoint)
        @unknown default:
            break
        }
    }

    @available(iOS 17.5, *)
    private func handleShortcutSqueeze(
        _ squeeze: UIPencilInteraction.Squeeze,
        releaseKeys: [String]?,
        releaseOnly: Bool
    ) {
        let commands = CommandManager.shared
        switch squeeze.phase {
        case .began:
            guard pencilProEnabled,
                  let pressKeys = commands.extractAutoReleaseButtonStrings(from: Self.squeezeStartShortcut),
                  !pressKeys.isEmpty else { return }

            let releaseShortcut = Self.squeezeEndShortcut
            let holdUntilRelease = releaseShortcut.uppercased() == "NULL"
            let keys = holdUntilRelease ? pressKeys : commands.extractAutoReleaseButtonStrings(from: releaseShortcut)
            activeSqueeze = .shortcut(releaseKeys: keys, releaseOnly: holdUntilRelease)
            commands.sendAutoReleaseComboCommand(cmdStrings: pressKeys, delay: 0.1, pressOnly: holdUntilRelease)
        case .changed:
            break
        case .ended, .cancelled:
            activeSqueeze = nil
            commands.sendAutoReleaseComboCommand(cmdStrings: releaseKeys, delay: 0.1, releaseOnly: releaseOnly)
        @unknown default:
            break
        }
    }

    @objc static private(set) var eraserShortcut:String = ""
    @objc static private(set) var brushShortcut:String = ""
    private var doubleTapShorcuts: Array<String> = []
    private var shortcutIndex: Int = 0
    
    @objc func replaceBrush(with shortcut:String){
        if let i = doubleTapShorcuts.indices.last {
            doubleTapShorcuts[i] = shortcut
        }
    }
    
    @objc func replaceEraser(with shortcut:String){
        if let i = doubleTapShorcuts.indices.first {
            doubleTapShorcuts[i] = shortcut
        }
    }
    
    @available(iOS 13.0, *)
    func widgetPickerViewController(_ controller: WidgetPickerViewController, didCreateWidget payload: NSDictionary) {
        let params = payload.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        let pickerAction = ((params["pickerAction"] as? String) ?? "").lowercased()
        params.removeObject(forKey: "pickerAction")
        
        if pickerAction == "create" {
            
        }
    }

    @objc static public func enterDoubleTapShortcuts(in viewController: UIViewController){
        if #available(iOS 13.0, *) {
            let pickerViewController = WidgetPickerViewController()
            pickerViewController.delegate = (viewController as! any WidgetPickerViewControllerDelegate)
            pickerViewController.keyboardPickerMode = .shortcutPicker
            pickerViewController.tabIdentifiers = ["keyboard", "shortcuts"]
            pickerViewController.initialTabIdentifier = "keyboard"
            pickerViewController.shortcutIdentifier = "eraser"
            pickerViewController.shortcutPickerTipText = LocalizationHelper.localizedString(forKey: "Select eraser shortcut keys")
            pickerViewController.presentOverFullScreen(from: viewController)
            return
        }

        /*
        let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "Eraser Shortcut"),
                                      message: LocalizationHelper.localizedString(forKey: "Enter eraser keyboard shortcut:"),
                                      preferredStyle: .alert)
        
        alert.addTextField { textField in
            textField.placeholder = LocalizationHelper.localizedString(forKey:"Example: e, ctrl+e, alt+e ...")
            textField.keyboardType = .asciiCapable
            textField.autocorrectionType = .no
            textField.spellCheckingType = .no
            textField.text = selectedProfile.eraserShortcut
        }

        let okAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "OK"), style: .default) { _ in
            let comboButtons = alert.textFields?[0].text ?? ""
            let keyStrings = CommandManager.shared.extractAutoReleaseButtonStrings(from: comboButtons)
            if keyStrings?.count ?? 0 > 0 || comboButtons == "" {
                eraserShortcut = comboButtons
            }
            enterBrushShortcut(in: viewController)
        }
        
        let learnMoreAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Learn More"), style: .default) { _ in
            if let url = URL(string: LocalizationHelper.localizedString(forKey: "pencilKeyboardCmdURL")) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
        
        alert.addAction(learnMoreAction)
        alert.addAction(okAction)

        viewController.present(alert, animated: true, completion: {
        })

        */
    }
    
    @available(iOS 13.0, *)
    @objc static public func enterBrushShortcut(in viewController: UIViewController){
        let pickerViewController = WidgetPickerViewController()
        pickerViewController.delegate = (viewController as! any WidgetPickerViewControllerDelegate)
        pickerViewController.keyboardPickerMode = .shortcutPicker
        pickerViewController.tabIdentifiers = ["keyboard", "shortcuts"]
        pickerViewController.initialTabIdentifier = "keyboard"
        pickerViewController.shortcutIdentifier = "brush"
        pickerViewController.shortcutPickerTipText = LocalizationHelper.localizedString(forKey: "Select brush shortcut keys")
        pickerViewController.presentOverFullScreen(from: viewController)
        return
        
        /*
        let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "Brush Shortcut"),
                                      message: LocalizationHelper.localizedString(forKey: "Enter brush keyboard shortcut:"),
                                      preferredStyle: .alert)
        
        alert.addTextField { textField in
            textField.placeholder = LocalizationHelper.localizedString(forKey:"Example: b, ctrl+b, alt+b ...")
            textField.keyboardType = .asciiCapable
            textField.autocorrectionType = .no
            textField.spellCheckingType = .no
            textField.text = selectedProfile?.brushShortcut
        }

        let okAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "OK"), style: .default) { _ in
            let comboButtons = alert.textFields?[0].text ?? ""
            let keyStrings = CommandManager.shared.extractAutoReleaseButtonStrings(from: comboButtons)
            if keyStrings?.count ?? 0 > 0 || comboButtons == "" {
                brushShortcut = comboButtons
            }
            
            if selectedProfile?.brushShortcut != brushShortcut
                || selectedProfile?.eraserShortcut != eraserShortcut {
                guard let selectedProfile = selectedProfile else {return}
                let oscProfileMan = OSCProfilesManager.sharedManager(CGRectZero)
                selectedProfile.brushShortcut = brushShortcut
                selectedProfile.eraserShortcut = eraserShortcut
                oscProfileMan.replaceSelectedProfile(with: selectedProfile, overwriteDefault: true)
            }
        }
        
        let learnMoreAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Learn More"), style: .default) { _ in
            if let url = URL(string: LocalizationHelper.localizedString(forKey: "pencilKeyboardCmdURL")) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
             
        alert.addAction(learnMoreAction)
        alert.addAction(okAction)

        viewController.present(alert, animated: true, completion: {
            
        })
         */
    }
    
    @objc static private(set) var squeezeStartShortcut:String = ""
    @objc static private(set) var squeezeEndShortcut:String = ""
    
    @objc static public func enterSqueezeShortcuts(in viewController: UIViewController){
        if #available(iOS 13.0, *) {
            let pickerViewController = WidgetPickerViewController()
            pickerViewController.delegate = (viewController as! any WidgetPickerViewControllerDelegate)
            pickerViewController.keyboardPickerMode = .shortcutPicker
            pickerViewController.tabIdentifiers = ["keyboard", "shortcuts"]
            pickerViewController.initialTabIdentifier = "keyboard"
            pickerViewController.shortcutIdentifier = "squeezePress"
            pickerViewController.shortcutPickerTipText = LocalizationHelper.localizedString(forKey: "squeezePressShortcutPickerTip")
            pickerViewController.presentOverFullScreen(from: viewController)
        }
        /*
        let oscProfileMan = OSCProfilesManager.sharedManager(CGRectZero)
        selectedProfile = oscProfileMan.getSelectedProfile()
        guard let selectedProfile = selectedProfile else {return}
        
        let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "Squeeze Shortcut"),
                                      message: LocalizationHelper.localizedString(forKey: "enterSqueezePressShort"),
                                      preferredStyle: .alert)
        
        alert.addTextField { textField in
            textField.placeholder = LocalizationHelper.localizedString(forKey:"Example: e, ctrl+e, alt+e ...")
            textField.keyboardType = .asciiCapable
            textField.autocorrectionType = .no
            textField.spellCheckingType = .no
            textField.text = selectedProfile.squeezeStartShortcut
        }

        let okAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "OK"), style: .default) { _ in
            let comboButtons = alert.textFields?[0].text ?? ""
            let keyStrings = CommandManager.shared.extractAutoReleaseButtonStrings(from: comboButtons)
            if keyStrings?.count ?? 0 > 0 || comboButtons == "" {
                squeezeStartShortcut = comboButtons
            }
            enterSqueezeEndShortcut(in: viewController)
        }
        
        let learnMoreAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Learn More"), style: .default) { _ in
            if let url = URL(string: LocalizationHelper.localizedString(forKey: "pencilKeyboardCmdURL")) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
        
        alert.addAction(learnMoreAction)
        alert.addAction(okAction)

        viewController.present(alert, animated: true, completion: {
        })
        */
    }

    @objc static public func enterSqueezeEndShortcut(in viewController: UIViewController){
        if #available(iOS 13.0, *) {
            let pickerViewController = WidgetPickerViewController()
            pickerViewController.delegate = (viewController as! any WidgetPickerViewControllerDelegate)
            pickerViewController.keyboardPickerMode = .shortcutPicker
            pickerViewController.tabIdentifiers = ["keyboard", "shortcuts"]
            pickerViewController.initialTabIdentifier = "keyboard"
            pickerViewController.shortcutIdentifier = "squeezeRelease"
            pickerViewController.shortcutPickerTipText = LocalizationHelper.localizedString(forKey: "squeezeReleaseShortcutPickerTip")
            pickerViewController.presentOverFullScreen(from: viewController)
        }
        
        /*
        let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "Squeeze Shortcut"),
                                      message: LocalizationHelper.localizedString(forKey: "enterSqueezeReleaseShort"),
                                      preferredStyle: .alert)
        
        alert.addTextField { textField in
            textField.placeholder = LocalizationHelper.localizedString(forKey:"Example: b, ctrl+b, alt+b ...")
            textField.keyboardType = .asciiCapable
            textField.autocorrectionType = .no
            textField.spellCheckingType = .no
            textField.text = selectedProfile?.squeezeEndShortcut
        }

        let okAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "OK"), style: .default) { _ in
            let comboButtons = alert.textFields?[0].text ?? ""
            let keyStrings = CommandManager.shared.extractAutoReleaseButtonStrings(from: comboButtons)
            if keyStrings?.count ?? 0 > 0 || comboButtons == "" {
                squeezeEndShortcut = comboButtons
            }
            
            if selectedProfile?.squeezeEndShortcut != squeezeEndShortcut
                || selectedProfile?.squeezeStartShortcut != squeezeStartShortcut {
                guard let selectedProfile = selectedProfile else {return}
                let oscProfileMan = OSCProfilesManager.sharedManager(CGRectZero)
                selectedProfile.squeezeEndShortcut = squeezeEndShortcut
                selectedProfile.squeezeStartShortcut = squeezeStartShortcut
                oscProfileMan.replaceSelectedProfile(with: selectedProfile, overwriteDefault: true)
            }
        }
        
        let learnMoreAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Learn More"), style: .default) { _ in
            if let url = URL(string: LocalizationHelper.localizedString(forKey: "pencilKeyboardCmdURL")) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
             
        alert.addAction(learnMoreAction)
        alert.addAction(okAction)

        viewController.present(alert, animated: true, completion: {
            
        })
         */
    }
    
    private func attachHoverLeave(normalizedLocation:CGPoint){
        DispatchQueue.global().asyncAfter(deadline: .now()+0.0086) {
            LiSendPenEvent(UInt8(LI_TOUCH_EVENT_HOVER), UInt8(LI_TOOL_TYPE_PEN), 0, Float(normalizedLocation.x), Float(normalizedLocation.y), 0, 0, 0, 0, 0)
            DispatchQueue.global().asyncAfter(deadline: .now()+0.0086) {
                // LiSendPenEvent(UInt8(LI_TOUCH_EVENT_HOVER_LEAVE), UInt8(LI_TOOL_TYPE_PEN), 0, Float(normalizedLocation.x), Float(normalizedLocation.y), 0, 0, 0, 0, 0)
            }
        }
    }
    
    private func preTouchHoverActionAt(normalizedLocation:CGPoint){
        DispatchQueue.global().asyncAfter(deadline: .now()+0.0086) {
            LiSendPenEvent(UInt8(LI_TOUCH_EVENT_HOVER), UInt8(LI_TOOL_TYPE_PEN), 0, Float(normalizedLocation.x), Float(normalizedLocation.y), 0, 0, 0, 0, 0)
            DispatchQueue.global().asyncAfter(deadline: .now()+0.0086) {
                LiSendPenEvent(UInt8(LI_TOUCH_EVENT_HOVER_LEAVE), UInt8(LI_TOOL_TYPE_PEN), 0, Float(normalizedLocation.x), Float(normalizedLocation.y), 0, 0, 0, 0, 0)
            }
        }
    }
}
