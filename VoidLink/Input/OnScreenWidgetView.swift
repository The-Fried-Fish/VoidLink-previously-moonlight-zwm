//
//  OnScreenWidgetView.swift
//  VoidLink
//
//  Created by True砖家 on 2024/8/4.
//  Copyright © 2024 True砖家 on Bilibili. All rights reserved.
//

import UIKit
import SVGKit
import ObjectiveC.runtime

// MARK: - Streaming widget canvas

/// Keeps a profile's normalized coordinates in its authored direction. Empty space
/// passes through to the stream; child widgets remain interactive.
@objc final class WidgetCanvasView: UIButton {
    @objc var layoutOrientation: OSCLayoutOrientation = .landscape
    @objc var portraitAspectRatioOverride: CGFloat = 0
    fileprivate var foldedDefaultLayout: OnScreenWidgetView.FoldedDefaultLayoutState?
    fileprivate private(set) var isTransitioning = false

    @objc(canvasFrameInBounds:orientation:)
    static func canvasFrame(in bounds: CGRect, orientation: OSCLayoutOrientation) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let landscape = bounds.width >= bounds.height
        guard landscape != (orientation == .landscape) else { return bounds }
        if orientation == .landscape {
            let height = bounds.width * (bounds.width / bounds.height)
            return CGRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height)
        }
        let width = bounds.height * (bounds.height / bounds.width)
        return CGRect(x: bounds.maxX - width, y: bounds.minY, width: width, height: bounds.height)
    }

    private func targetFrame(in hostBounds: CGRect) -> CGRect {
        if hostBounds.width > 0, hostBounds.height > hostBounds.width,
           portraitAspectRatioOverride.isFinite, portraitAspectRatioOverride > 0 {
            let height = hostBounds.width / portraitAspectRatioOverride
            return CGRect(x: hostBounds.minX, y: hostBounds.maxY - height,
                          width: hostBounds.width, height: height)
        }
        return Self.canvasFrame(in: hostBounds, orientation: layoutOrientation)
    }

    @objc(updateLayoutInBounds:)
    func updateLayout(in hostBounds: CGRect) {
        guard !isTransitioning else { return }
        let target = targetFrame(in: hostBounds)
        isTransitioning = true
        if bounds.size != target.size {
            OnScreenWidgetView.transitionWidgets(in: self, to: target.size, coordinator: nil)
        }
        frame = target
        isTransitioning = false
        foldedDefaultLayout?.update()
    }

    @objc(transitionToHostSize:coordinator:)
    func transition(to hostSize: CGSize, coordinator: UIViewControllerTransitionCoordinator) {
        let oldFrame = frame
        let target = targetFrame(in: CGRect(origin: .zero, size: hostSize))
        isTransitioning = true
        OnScreenWidgetView.transitionWidgets(in: self, to: target.size, coordinator: coordinator)
        let registered = coordinator.animate(alongsideTransition: { _ in
            self.frame = target
        }, completion: { context in
            self.isTransitioning = false
            if context.isCancelled { self.frame = oldFrame }
            if let host = self.superview { self.updateLayout(in: host.bounds) }
            // The widget transition has its own completion that clears sizing
            // overrides. Run after all coordinator completions and scene updates.
            DispatchQueue.main.async { [weak self] in
                guard let self, let host = self.superview else { return }
                self.updateLayout(in: host.bounds)
            }
        })
        if !registered {
            isTransitioning = false
            frame = target
            DispatchQueue.main.async { [weak self] in
                guard let self, let host = self.superview else { return }
                self.updateLayout(in: host.bounds)
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if foldedDefaultLayout != nil, let window {
            PublicUtils.ensureHingeStatusObservation(in: window)
            foldedDefaultLayout?.update()
        }
    }

    override var canBecomeFocused: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let target = super.hitTest(point, with: event)
        return target === self ? nil : target
    }
}

// MARK: - Portrait Default folder layout geometry

private enum PortraitDefaultFolderLayout {
    struct Item {
        let id: Int16
        let command: String
        let position: CGPoint
        let size: CGSize
    }

    private static func ordered(_ items: [Item]) -> [Item] {
        let tolerance = max(1, min(8, (items.map(\.size.height).min() ?? 30) * 0.3))
        let byY = items.sorted { $0.position.y == $1.position.y ? $0.id < $1.id : $0.position.y < $1.position.y }
        var rows: [[Item]] = []
        for item in byY {
            if let last = rows.last, abs(item.position.y - last[0].position.y) <= tolerance {
                rows[rows.count - 1].append(item)
            } else { rows.append([item]) }
        }
        return rows.flatMap { row in
            row.sorted { $0.position.x == $1.position.x ? $0.id < $1.id : $0.position.x < $1.position.x }
        }
    }

    private static func width(_ row: [Item], gap: CGFloat) -> CGFloat {
        row.reduce(0) { $0 + $1.size.width } + CGFloat(max(0, row.count - 1)) * gap
    }

    // Minimize row count, then balance unused width instead of leaving one tiny last row.
    private static func flow(_ items: [Item], width available: CGFloat, gap: CGFloat) -> [[Item]]? {
        guard items.allSatisfy({ $0.size.width > 0 && $0.size.height > 0 && $0.size.width <= available }) else { return nil }
        guard !items.isEmpty else { return [] }
        let n = items.count
        var counts = [Int](repeating: n + 1, count: n + 1)
        var costs = [CGFloat](repeating: .greatestFiniteMagnitude, count: n + 1)
        var ends = [Int](repeating: n, count: n)
        counts[n] = 0; costs[n] = 0
        for start in stride(from: n - 1, through: 0, by: -1) {
            var used: CGFloat = 0
            for end in start..<n {
                used += items[end].size.width + (end == start ? 0 : gap)
                if used > available + 0.001 { break }
                let count = 1 + counts[end + 1]
                let cost = pow(max(0, available - used), 2) + costs[end + 1]
                if count < counts[start] || (count == counts[start] && cost < costs[start]) {
                    counts[start] = count; costs[start] = cost; ends[start] = end + 1
                }
            }
        }
        var rows: [[Item]] = []
        var start = 0
        while start < n {
            let end = ends[start]
            guard end > start else { return nil }
            rows.append(Array(items[start..<end])); start = end
        }
        return rows
    }

    static func positions(for items: [Item], in area: CGRect, keyboard: Bool) -> [Int16: CGPoint]? {
        guard area.width > 0, area.height > 0, Set(items.map(\.id)).count == items.count else { return nil }
        let ordered = ordered(items)
        if keyboard {
            return keyboardFrames(for: items, in: area)?.mapValues { CGPoint(x: $0.midX, y: $0.midY) }
        }
        let horizontalGap: CGFloat = 5
        let verticalGap: CGFloat = 6
        guard let rows = flow(ordered, width: area.width, gap: horizontalGap) else { return nil }
        let heights = rows.map { $0.map(\.size.height).max() ?? 0 }
        let totalHeight = heights.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * verticalGap
        guard totalHeight <= area.height else { return nil } // Never shrink authored buttons to force a fit.
        var result: [Int16: CGPoint] = [:]
        var y = area.maxY - totalHeight
        for (index, row) in rows.enumerated() {
            var x = area.midX - width(row, gap: horizontalGap) / 2
            for item in row {
                let centerX = x + item.size.width / 2
                result[item.id] = CGPoint(x: centerX, y: y + heights[index] / 2)
                x += item.size.width + horizontalGap
            }
            y += heights[index] + verticalGap
        }
        return result.count == items.count ? result : nil
    }

    // A compact staggered keyboard, including the utility keys, instead of flowing
    // each authored row independently. Sizes are even points, matching resizeWidgetView.
    static func keyboardFrames(for items: [Item], in area: CGRect) -> [Int16: CGRect]? {
        guard area.width > 0, area.height > 0, !items.isEmpty,
              Set(items.map(\.id)).count == items.count else { return nil }
        let gap: CGFloat = 1
        let keyWidth = floor((area.width - gap * 10) / 10.75 / 2) * 2
        let authoredHeight = items.map(\.size.height).min() ?? keyWidth
        let keyHeight = floor(min(authoredHeight * 1.08, keyWidth) / 2) * 2
        let pitch = keyWidth + gap
        let rowPitch = keyHeight + 3
        // The two utility rows keep their previous size and spacing.
        let utilityKeyWidth = floor((area.width - 3 * 10) / 10.75 / 2) * 2
        let utilityHeight = floor(min(authoredHeight, utilityKeyWidth) / 2) * 2
        let utilityRowPitch = utilityHeight + 5
        let totalHeight = utilityRowPitch * 2 + rowPitch * 5 - 3
        guard keyWidth > 0, keyHeight > 0, totalHeight <= area.height else { return nil }
        let top = area.maxY - totalHeight
        var remaining = ordered(items)
        var frames: [Int16: CGRect] = [:]
        @discardableResult
        func place(_ command: String, row: Int, x: CGFloat, width: CGFloat? = nil) -> Bool {
            guard let index = remaining.firstIndex(where: { $0.command == command }) else { return false }
            let item = remaining.remove(at: index)
            let y = row < 2 ? CGFloat(row) * utilityRowPitch : utilityRowPitch * 2 + CGFloat(row - 2) * rowPitch
            frames[item.id] = CGRect(x: x, y: top + y,
                                     width: width ?? keyWidth, height: row < 2 ? utilityHeight : keyHeight)
            return true
        }
        // Fill two complete utility rows. Keep punctuation pairs together and
        // align Up over Down without reserving empty key-sized slots.
        let utilityWidth = floor((area.width - 3 * 7) / 8 / 2) * 2
        let utilityPitch = (area.width - utilityWidth) / 7
        let utilityRows = [
            ["GRAVEACCENT", "MINUS", "EQUALS", "FORWARDSLASH", "UPARR", "OPENBRACKET", "CLOSEBRACKET", "BACKSLASH"],
            ["TAB", "SEMICOLON", "SINGLEQUOTE", "LEFTARR", "DOWNARR", "RIGHTARR", "BACKSPACE", "ENTER"]
        ]
        for (row, commands) in utilityRows.enumerated() {
            for (column, command) in commands.enumerated() {
                place(command, row: row, x: area.minX + CGFloat(column) * utilityPitch, width: utilityWidth)
            }
        }
        let letterRows: [(Int, [String], CGFloat)] = [
            (2, Array("1234567890").map { String($0) }, CGFloat(0)),
            (3, Array("QWERTYUIOP").map { String($0) }, CGFloat(0.25)),
            (4, ["CAPSLOCK"] + Array("ASDFGHJKL").map { String($0) }, CGFloat(0.5)),
            (5, ["SHIFT"] + Array("ZXCVBNM").map { String($0) } + ["COMMA", "PERIOD"], CGFloat(0.75))
        ]
        for (row, commands, offset) in letterRows {
            for (i, command) in commands.enumerated() {
                place(command, row: row, x: area.minX + (CGFloat(i) + offset) * pitch)
            }
        }
        let spaceWidth = keyWidth * 3 + gap * 2
        let bottomWidth = keyWidth * 6 + spaceWidth + gap * 6
        var x = area.midX - bottomWidth / 2
        for command in ["CTRL", "WIN", "ALT", "SPACE", "ALT", "CTRL", "SHIFT"] {
            let w = command == "SPACE" ? spaceWidth : keyWidth
            place(command, row: 6, x: x, width: w)
            x += w + gap
        }
        guard remaining.isEmpty, frames.values.allSatisfy({ area.contains($0) }) else { return nil }
        return frames
    }

}

// MARK: - Optional onboarding probe

// Returning false preserves the normal touch path. The guide owns this weak probe
// only while teaching the default docked folder; regular widget use is unchanged.
enum OnScreenWidgetOnboardingTouchPhase { case began, moved, ended, cancelled }
protocol OnScreenWidgetOnboardingProbe: AnyObject {
    func handleOnboardingTouch(in widget: OnScreenWidgetView, touches: Set<UITouch>,
                               phase: OnScreenWidgetOnboardingTouchPhase) -> Bool
    func allowsOnboardingButtonAction(in widget: OnScreenWidgetView, isPress: Bool) -> Bool
    func onboardingMousepadTouchDown(in widget: OnScreenWidgetView, quickDoubleTapDetected: Bool, previousTapInterval: TimeInterval?)
    func onboardingMousepadDragEvaluated(in widget: OnScreenWidgetView, quickDoubleTapDetected: Bool)
    func onboardingMousepadRightClick(in widget: OnScreenWidgetView)
}

protocol MagnifierOnboardingProbe: AnyObject {
    func magnifierTouchesChanged(count: Int, cancelled: Bool)
    func magnifierDidMove(touchCount: Int, translation: CGVector, pinchDelta: CGFloat)
    func magnifierDidReset()
}

@objc class OnScreenWidgetView: UIButton {
    // MARK: - Live Settings Panel

    #if !os(tvOS)
    private var mousepadOptions: MousepadOptions?
    private weak var mousepadParentToggleSuppressionTouch: UITouch?
    private var mousepadHold: MousepadHold?
    #endif

    // MARK: - Onboarding

    static weak var onboardingProbe: OnScreenWidgetOnboardingProbe?
    weak var magnifierOnboardingProbe: MagnifierOnboardingProbe?
    private var magnifierOnboardingSuppressedTouches: Set<UITouch> = []

    // The gesture that opens the guide must end before any native magnifier input.
    private func handleMagnifierOnboardingTouch(_ touches: Set<UITouch>, phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
#if !os(tvOS)
        guard touchPadString == "MAGNIFIER", !Self.editMode else { return false }
        switch phase {
        case .began:
            let started = MagnifierOnboarding.beginIfNeeded(on: self)
            guard started || !magnifierOnboardingSuppressedTouches.isEmpty else { return false }
            magnifierOnboardingSuppressedTouches.formUnion(touches)
        case .moved:
            return !magnifierOnboardingSuppressedTouches.isEmpty
        case .ended, .cancelled:
            guard !magnifierOnboardingSuppressedTouches.isDisjoint(with: touches) else { return false }
            magnifierOnboardingSuppressedTouches.subtract(touches)
            if magnifierOnboardingSuppressedTouches.isEmpty {
                // A fresh tap must not pair with the gesture that opened the guide.
                touchTapTimeStamp = 0
                quickDoubleTapDetected = false
                touchBegan = false
                directionPadTouchBegan = false
                activeTouchesCount = 0
            }
        }
        magnifierOnboardingProbe?.magnifierTouchesChanged(count: magnifierOnboardingSuppressedTouches.count,
                                                         cancelled: phase == .cancelled)
        return true
#else
        return false
#endif
    }

    // Practice-scoped cancellation prevents a delayed click from pressing the mouse
    // again after Skip/background cleanup has already released it. Normal clicks use nil.
    private let onboardingMousepadLock = NSLock()
    private var onboardingMousepadGeneration: UInt64 = 0
    private var onboardingMousepadPracticeActive = false
    private var onboardingPreviousTapInterval: TimeInterval?

    func beginOnboardingMousepadPractice() {
        onboardingMousepadLock.lock()
        onboardingMousepadGeneration &+= 1
        onboardingMousepadPracticeActive = true
        quickDoubleTapDetected = false
        onboardingPreviousTapInterval = nil
        touchTapTimeStamp = 0
        onboardingMousepadLock.unlock()
    }

    func endOnboardingMousepadPractice() {
        onboardingMousepadLock.lock()
        if onboardingMousepadPracticeActive {
            onboardingMousepadPracticeActive = false
            onboardingMousepadGeneration &+= 1
            quickDoubleTapDetected = false
            mousePointerMoved = false
            touchBegan = false
            twoTouchesDetected = false
            activeTouchesCount = 0
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
        }
        onboardingMousepadLock.unlock()
    }

    // Only the guide invokes this when a held folder hides an active arrow pad.
    func endOnboardingArrowPadInteraction() {
        guard touchPadString == "ARROWPAD" else { return }
        for key in ["UP_ARROW", "DOWN_ARROW", "LEFT_ARROW", "RIGHT_ARROW"] {
            if let code = CommandManager.keyboardButtonMappings[key] {
                LiSendKeyboardEvent(code, Int8(KEY_ACTION_UP), 0)
            }
        }
        previousButtonMask = Direction.initialStatus.rawValue
        directionPadTouchBegan = false
        for indicator in [upIndicator, downIndicator, leftIndicator, rightIndicator] { indicator.isHidden = true }
    }

    private func mousepadOnboardingSession() -> UInt64? {
        onboardingMousepadLock.lock()
        defer { onboardingMousepadLock.unlock() }
        return onboardingMousepadPracticeActive ? onboardingMousepadGeneration : nil
    }

    @discardableResult
    private func withMousepadOnboardingSession(_ session: UInt64?, perform action: () -> Void) -> Bool {
        guard let session else { action(); return true }
        onboardingMousepadLock.lock()
        defer { onboardingMousepadLock.unlock() }
        guard onboardingMousepadPracticeActive, onboardingMousepadGeneration == session else { return false }
        action()
        return true
    }

    func beginOnboardingSlide(touches: Set<UITouch>) {
        firstTouchMoved = false
        setLock.lock()
        capturedTouches.union(touches)
        setLock.unlock()
        buttonDownVisualEffect()
    }

    func updateOnboardingSlide(touches: Set<UITouch>) {
        handleButtonSliding(touches: touches)
    }

    func finishOnboardingSlide(touches: Set<UITouch>) {
        setLock.lock()
        let participants = Set(Self.mapping.values).union([self]).filter { widget in
            touches.contains { widget.capturedTouches.contains($0) }
        }
        setLock.unlock()
        for widget in participants { widget.firstTouchMoved = false }
        handleFingerUpAfterSliding(touches: touches)
        // Hidden/disabled widgets may be skipped by the normal release path. Always
        // balance their visual feedback and clear this lesson's captured touches too.
        for widget in participants {
            widget.autoTapTimer?.pause()
            if widget.logicallyDown { widget.buttonUpVisualEffect() }
            setLock.lock()
            widget.capturedTouches.minus(touches)
            setLock.unlock()
        }
    }

    @objc(widgetWithCmdString:buttonLabel:shape:profile:)
    class func widget(cmdString: String, buttonLabel: String, shape: String, profile: OSCProfile) -> OnScreenWidgetView? {
        return OnScreenWidgetView(cmdString: cmdString, buttonLabel: buttonLabel, shape: shape, profile: profile)
    }

    @objc public static var mapping: [Int16:OnScreenWidgetView] = [:]
    @objc public static var isRestoringFolderStates: Bool = false
    @objc public static var deferSlideGestureDueToAutoDockRestore: Bool = false
    @objc public static var deferScreenEdgeSysGesturesDueToOnScreenWidgets: Bool = false
    @objc public static var autoDockRestoreInitByViewResize: Bool = false
    @objc public static func set(widget:OnScreenWidgetView, for key:Int16) {
        mapping[key] = widget
        visibilityHelperStartIfNeeded()
    }
    @objc public static func widgetFor(key:Int16) -> OnScreenWidgetView? {
        return mapping[key]
    }
    @objc public static func removeWidgetFromMappings(key:Int16) {
        mapping.removeValue(forKey: key)
    }
    @objc public static func clearMappings() {
        visibilityHelperStop()
        mapping.removeAll()
    }
    @objc public static var unfoldedExclusiveFolderSequence:Int16 = -1
    @objc public static var postExclusiveUnfoldedSequences:Set<Int16> = Set()
    @objc public static func setPostExclusiveUnfoldeds(_ sequences:NSSet){
        let sequenceSet:Set<Int16> = sequences as? Set<Int16> ?? Set()
        postExclusiveUnfoldedSequences = Set(sequenceSet)
        // print("postExclusiveUnfoldedSequences \(postExclusiveUnfoldedSequences) \(CACurrentMediaTime())")
    }

    @objc public weak var layoutUpdateDelegate: OnScreenWidgetLayoutUpdateDelegate?
    @objc protocol OnScreenWidgetLayoutUpdateDelegate: AnyObject {
        func updateGuidelinesForOnScreenWidget(_ sender: Any)
    }
    
    @objc public var motionHandler: MotionHandler?
    
    @objc public weak var functionalWidgetDelegate: OnScreenFunctionalWidgetDelegate?
    @objc protocol OnScreenFunctionalWidgetDelegate: AnyObject {
        func expandSettingsView()
        func disconnectRemoteSession()
        func disconnectAndQuitApp()
        func enterPip()
        func bringUpToolboxMenu()
        func openWidgetLayoutTool()
        func openWidgetProfileTable(pickProfile: Bool)
        func bringUpSoftKeyboard()
        func alterAbsTouchDragWith(mouseButton:Int32)
        func enablePencilHover()
        func disablePencilHover()
        func handleDisableSingleTouchButtonUp()
        func replaceBrush(shortcut:String)
        func replaceEraser(shortcut:String)
        func presentPressureCurveVC()
        func handleTouchDisableButtonUp()
        func toggleGamepadOverlay(overlayEnabled:Bool)
        @objc(magnifierMoveStreamViewWithTranslation:)
        func magnifierMoveStreamView(translation: CGVector)
        @objc(magnifierMoveStreamViewWithTranslation:pinchDelta:)
        func magnifierMoveStreamView(translation: CGVector, pinchDelta: CGFloat)
        func setMagnifierViewportInteractionEnabled(_ enabled: Bool)
        func resetMagnifierStreamView(animated:Bool)
        @objc(restoreMagnifierStreamViewWithOffset:scale:)
        func restoreMagnifierStreamView(offset: CGPoint, scale: CGFloat)
        func startStreamViewInteractionTimer()
    }
    
    @objc enum WidgetTypeEnum: UInt8 {
        case uninitialized
        case button
        case touchPad
    }
    
    private static let MinAutotapInterval:Int = 50
    
    // private let oscProfileMan: OSCProfilesManager = OSCProfilesManager.sharedManager(CGRectZero)
    @objc public var oscProfile: OSCProfile
    
    @objc public var widgetType: WidgetTypeEnum = WidgetTypeEnum.uninitialized
    
    @objc static public var editMode: Bool = false {
        didSet {
            guard oldValue != editMode else { return }
            visibilityHelperStop(removeMaterials: false)
            refreshVisibilityMaterials()
            visibilityHelperStartIfNeeded()
        }
    }
    @objc static public var buttonVisualFeedbackEnabled: Bool = true
    
    @objc public var widgetLabel: String
    private var nonEditableWidgetLabel: String = ""
    @objc public var cmdString: String
    @objc public var showCmdStringLabel: Bool {
        if let parent = OnScreenWidgetView.mapping[self.parentSequence] {
            return parent.isFolder && parent.folderType == .labeled && !self.isWidgetOnboardingButton
        }
        return false
    }
    @objc public var isWidgetOnboardingButton: Bool {
        return self.widgetType == .button && self.widgetLabel == "=restartOnboarding"
    }
    
    @objc public var sequence: Int16 = -1
    private var buttonString: String = ""
    @objc var functionalButtonString: String = ""
    public var motionControlButtonString: String = ""
    @objc public var touchPadString: String = ""
    // super combo key string set
    @objc public var comboButtonStrings: [String] = []
    @objc public var comboButtonStringsAfterRelease: [String] = []
    private var pressCmdString: String { String(cmdString.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)[0]) }
    private let afterReleaseQueue = DispatchQueue(label: "VoidLink.widget.afterRelease", qos: .userInteractive)
    private var comboKeyTimeIntervalMs: UInt32 = 0
    
    @objc public var temporarilyStoredHidden: Bool = false
    
    @objc public var logicallyDown: Bool = false
    
    @objc public var isOverlappingWithTrashcan: Bool = false
    @objc public var isBeingResized: Bool = false
    @objc public var widthFactor: CGFloat = 1.0 {
        didSet{
            isBeingResized = true
            self.resizeWidgetView()
            if OnScreenWidgetView.editMode {self.highlightBorderDuringResizing()}
        }
    }
    @objc public var heightFactor: CGFloat = 1.0 {
        didSet{
            isBeingResized = true
            self.resizeWidgetView()
            if OnScreenWidgetView.editMode {self.highlightBorderDuringResizing()}
        }
    }
    private func highlightBorderDuringResizing() {
        if widgetType == .touchPad || self.isMotionControlButton {
            self.highlightBorder(highlighted: true, color: standardHighlightColor.cgColor)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if !self.isBeingResized {
                    self.highlightBorder(highlighted: false)
                }
            }
        }
    }
    
    @objc public var componentSizeFactor: CGFloat = 2.88 {
        didSet {
            if oldValue != componentSizeFactor { displacementStickPadState.relativeThumbSize = nil }
            guard sizeReferenceViewportBounds.width > 0 else { return }
            updateComponentSize()
        }
    }

    private func updateComponentSize() {
        if usesStyledDirectionPad { showDirectionPadStyle() }
        if self.isStickWheel {
            self.setupStickWheelLayers()
        }
        if self.isDisplacementBasedStickPad {
            if let relativeSize = relativeJoystickThumbSize {
                denormalizedComponentSizeFactor = relativeSize
            } else {
                let componentDiameter = getDiameter(lengthFactor: componentSizeFactor)
                denormalizedComponentSizeFactor = componentDiameter / baselineDiameter
            }
            self.showStickIndicator()
            self.updateStickIndicator()
        }
    }

    @objc public var buttonMode: ButtonMode = .slideToToggle
    @objc private var tapToToggleFlag: Bool = true
    
    @objc public var sizeReference: Int = WidgetSizeReference.longSide.rawValue
    @objc public var baselineDiameter:CGFloat = 0
    private var baselineWidth:CGFloat = 0
    private var baselineHeight:CGFloat = 0
    private var baselineWidthLargeSquare:CGFloat = 0
    private var baselineHeightLargeSquare:CGFloat = 0
    @objc public var denormalizedWidthFactor: CGFloat = 1.0
    @objc public var denormalizedHeightFactor: CGFloat = 1.0
    @objc public var denormalizedComponentSizeFactor: CGFloat = 1.0

    
    @objc public var borderWidth: CGFloat = 0.0
    
    @objc public var backgroundAlpha: CGFloat = 0.5
    @objc public var originalBackgroundAlpha: CGFloat = 0.5{
        didSet {
            if usesStyledDirectionPad { showDirectionPadStyle() }
            if self.isDisplacementBasedStickPad {
                self.showStickIndicator()
                self.updateStickIndicator()
            }
        }
    }
    
    @objc public var componentAlpha: CGFloat = 1
    @objc public var labelAlpha: CGFloat = 0.82
    @objc public var originalLabelAlpha: CGFloat = 0.82
    @objc public var borderAlpha: CGFloat = 0.1
    @objc public var highlightAlpha: CGFloat = 0.77
    @objc public var vibrationStyle: Int = 6
    @objc public var latestTouchLocation: CGPoint
    @objc public var selfViewOnTheRight: Bool = false
    @objc public var shape: String = "default"
    @objc public var storedCenter: CGPoint = .zero // location from persisted data
    @objc public var initialCenter: CGPoint = .zero // location from persisted data
    @objc public var layoutChanges: [CGPoint] = []
    @objc public var mouseButtonAction: MouseButtonAction = .noClick;
    @objc public var mouseButtonActionDelay: TimeInterval = 0.005;

    //autoTapTimer
    @objc public var autoTapInterval: Int = 49;
    @objc public var autoTapRepeats: UInt32 = 0;
    private var autoTapCount: UInt32 = 0;
    private var autoTapTimer: SafeTimer?
    
    private let appWindow: UIView
    
#if !os(tvOS)
    private var vibrationGenerator = UIImpactFeedbackGenerator(style: .light)
#endif
    private var vibrationOn: Bool = false
    
    private var inertialScroller:InertialScroller
    @objc public var displayLinkRate:CGFloat = 60;
    
    // for movable buttons during streaming
    @objc public var relocatedDuringStreaming: Bool = false
    @objc static var profileChangedDuringStreaming: Bool = false

    // for all touchPad or buttons hybrid with touchPads
    @objc public var hasMinStickOffset: Bool = false
    @objc public var hasStickIndicatorOffset: Bool = false
    @objc public var isDisplacementBasedStickPad: Bool = false
    @objc public var hasAnchorMode: Bool = false

    @objc public var hasDisplacementBasedStickPad: Bool = false {
        didSet {
            if hasDisplacementBasedStickPad {
                self.sensitivityXMin = 0.17
                self.sensitivityXMax = 1.1
                self.sensitivityYMin = 0.17
                self.sensitivityYMax = 1.1
            }
        }
    }
    
    @objc public var hasComponent: Bool = false
    @objc public var hasSensitivityX: Bool = false
    @objc public var sensitivityXMin: CGFloat = 0
    @objc public var sensitivityXMax: CGFloat = 8
    @objc public var hasSensitivityY: Bool = false
    @objc public var sensitivityYMin: CGFloat = 0
    @objc public var sensitivityYMax: CGFloat = 8
    @objc public var hasSlideThreshold: Bool = false
    @objc public var slideThresholdMin: CGFloat = 0
    @objc public var slideThresholdMax: CGFloat = 20
    @objc public var hasYawFactor: Bool = false
    @objc public var yawFactorMin: CGFloat = -1
    @objc public var yawFactorMax: CGFloat = 1
    @objc public var hasPitchFactor: Bool = false
    @objc public var pitchFactorMin: CGFloat = -1
    @objc public var pitchFactorMax: CGFloat = 1
    @objc public var hasRollFactor: Bool = false
    @objc public var rollFactorMin: CGFloat = -1
    @objc public var rollFactorMax: CGFloat = 1

    @objc public var hasAutoTap: Bool = false
    @objc public var isMousePadWithButtonActions: Bool = false
    @objc public var hasInertia: Bool = false
    @objc public var isRegularFunctionalButton: Bool = false
    @objc public var isMotionControlButton: Bool = false
    @objc public var isTapToToggleException: Bool = false
    @objc public var hasHapticFeedback: Bool = false
    @objc public var isDirectionPad: Bool = false
    @objc public var hasWalkSprintKeys: Bool = false
    @objc public var hasL3R3Indicator: Bool = false
    
    @objc public var isStickWheel: Bool = false
    
    @objc public var isFolder: Bool = false
    private var folderType: FolderType = .standard
    enum FolderType {
        case standard
        case type2SlideRestricted
        case labeled
    }

    @objc public var containsShortcutAction: Bool = false
    @objc public var hasNonEditableLabel: Bool = false
    @objc public var hasTemporaryLabel: Bool = false

    @objc public var isMagnifier: Bool = false
    @objc public var animatesTransition: Bool = true
    
    // for all stick pads
    @objc public var minStickOffset: CGFloat = 0
    public let stickMaxOffset: CGFloat = 0x7FFE
    public var stickOffsetVector: CGVector = CGVector(dx: 0, dy: 0)
    
    
    // for LSVPAD, RSVPAD
    @objc public var deltaX: CGFloat
    @objc public var deltaY: CGFloat
    
    private let VectorStickFactor = 1.5167
    private var weightedDeltaX: Int = 0
    private var weightedDeltaY: Int = 0
    private var weightedOffsetX: CGFloat = 0
    private var weightedOffsetY: CGFloat = 0

    // shared touch-pad offsets/state
    @objc public var offsetX: CGFloat
    @objc public var offsetY: CGFloat
    private var requestedTouchPointAnchored = false
    @objc var touchPointAnchored: Bool {
        get { requestedTouchPointAnchored && (!(isDisplacementBasedStickPad || isDirectionPad) || gamingWidgetStyle.supportsTouchPointAnchoring) }
        set {
            requestedTouchPointAnchored = newValue
            // guard OnScreenWidgetView.editMode else {return}
            if self.isDisplacementBasedStickPad {
                self.hasStickIndicatorOffset = touchPointAnchored
                self.hasComponent = gamingWidgetStyle.supportsThumbSizing && !touchPointAnchored
                self.showStickIndicator()
                self.updateStickIndicator()
            } else if isDirectionPad {
                hasComponent = gamingWidgetStyle.supportsDirectionPadSizing
                setupLrudDirectionIndicatorlayers()
            }
        }
    }
    
    @objc public var l3r3Indicator = CAShapeLayer()

    // for LSPAD, RSPAD
    private var gamingWidget = GamingWidget(style: .brokenRing)
    @objc public var gamingWidgetStyle: GamingWidgetStyle = .brokenRing {
        didSet {
            if let kind = GamingWidgetKind.forCommand(touchPadString),
               !GamingWidgetStyle.availableStyles(for: kind).contains(gamingWidgetStyle),
               !(kind == .joystick && gamingWidgetStyle == .typeZ) {
                gamingWidgetStyle = kind.defaultStyle
            }
            guard oldValue != gamingWidgetStyle else { return }
            displacementStickPadState.relativeThumbSize = nil
            gamingWidget.detach()
            gamingWidget = GamingWidget(style: gamingWidgetStyle)
            if isDisplacementBasedStickPad {
                hasStickIndicatorOffset = touchPointAnchored
                hasComponent = gamingWidgetStyle.supportsThumbSizing && !touchPointAnchored
                hasAnchorMode = gamingWidgetStyle.supportsTouchPointAnchoring
                applyGamingWidgetStyleDefaults()
                showStickIndicator()
                updateStickIndicator()
            } else if isDirectionPad {
                hasComponent = gamingWidgetStyle.supportsDirectionPadSizing
                hasAnchorMode = gamingWidgetStyle.supportsTouchPointAnchoring
                if usesStyledDirectionPad {
                    let defaults = gamingWidgetStyle.directionPadDefaults
                    componentSizeFactor = defaults.componentSizeFactor
                    if let width = defaults.widthFactor { widthFactor = width }
                    if let height = defaults.heightFactor { heightFactor = height }
                    if let highlight = defaults.highlightAlpha { tweakHighlightAlpha(alpha: highlight) }
                    adjustTransparency(alpha: defaults.alpha, tweakBorderAlpha: false)
                }
                setupLrudDirectionIndicatorlayers()
                setupAtrributedText()
            }
        }
    }

    private var usesStyledDirectionPad: Bool { isDirectionPad && gamingWidgetStyle != .highlightGrid }

    private func applyGamingWidgetStyleDefaults() {
        let defaults = gamingWidgetStyle.defaults
        sensitivityFactorX = defaults.sensitivityX
        sensitivityFactorY = defaults.sensitivity
        if let size = gamingWidgetStyle.defaultJoystickSizeFactors {
            widthFactor = size.width
            heightFactor = size.height
        }
        componentSizeFactor = defaults.componentSizeFactor
        adjustTransparency(alpha: defaults.alpha, tweakBorderAlpha: false)
    }

    func hideStickAnchor() {
        guard isDisplacementBasedStickPad else { return }
        gamingWidget.hideAnchor()
    }
    
    // LSWHEEL/RSWHEEL
    @objc public var stickWheelLayer = CALayer()
    @objc public var stickWheelLayerSmall = CALayer()
    @objc public var stickWheelAxis = CALayer()
    @objc public var dWheelWalkModeThreshold: CGFloat

    // this is for all stick pads and mouse Pad
    @objc public var sensitivityFactorX: CGFloat = 1.0 {
        didSet {
            guard OnScreenWidgetView.editMode else {return}
            if self.hasDisplacementBasedStickPad {
                self.showStickIndicator()
                self.updateStickIndicator()
            }
        }
    }
    
    @objc public var sensitivityFactorY: CGFloat = 1.0
    @objc public var yawFactor: CGFloat = 1.0
    @objc public var pitchFactor: CGFloat = 1.0
    @objc public var rollFactor: CGFloat = 1.0
    private var gyroControlPreviousStatus: NSMutableDictionary = NSMutableDictionary()
    
    private var superViewWidth: CGFloat = 0
    private var superViewHeight: CGFloat = 0
    private var absMousePaused: Bool = false

    // check quick double tap:
    private var quickDoubleTapDetected: Bool
    private var temporarilyMovable: Bool = false
    private var touchTapTimeInterval: TimeInterval
    private var touchTapTimeStamp: TimeInterval
    private var QUICK_TAP_TIME_INTERVAL = 0.2
    @objc public var stickIndicatorOffset: CGFloat = 120 {
        didSet {
            if self.isDisplacementBasedStickPad {
                self.updateStickIndicator()
            }
        }
    }
    
    // for all LRUD pads
    
    @objc public enum WalkSprintKeyActionType: UInt8 {
        case hold
        case toggle
    }
    
    @objc public var keyboardDpadThresholdRef: CGFloat = 300
    @objc public var walkKeyThreshold: CGFloat = 0.08
    @objc public var walkKeyActionType: WalkSprintKeyActionType = .hold
    @objc public var sprintKeyThreshold: CGFloat = 0.6
    @objc public var sprintKeyActionType: WalkSprintKeyActionType = .hold

    @objc public var upIndicator = CAShapeLayer()
    @objc public var downIndicator = CAShapeLayer()
    @objc public var leftIndicator = CAShapeLayer()
    @objc public var rightIndicator = CAShapeLayer()
    @objc public var sprintSign = CALayer()
    @objc public var walkSign = CALayer()
    @objc public var walkKeyThresholdPreviewLayer = CAShapeLayer()
    @objc public var sprintKeyThresholdPreviewLayer = CAShapeLayer()
    
    // for DPAD LRUD pad
    @objc public var anchorBall = CAShapeLayer()
    private let triggeringAngle = 67.5
    private enum Direction: Int {
        case right = 1
        case up = 2
        case left = 4
        case down = 8
        case initialStatus = 16
    }
    private var previousButtonMask = Direction.initialStatus.rawValue
    
    // OnScreenControls instance
    @objc public var onScreenControls: OnScreenControls?
    
    // key / button label
    private let label: UILabel
    private let cmdLabel: UILabel
    private let labelStackView: UIStackView

    // first touch location within the button or pad view (self)
    @objc public var touchBeganLocation: CGPoint = .zero
    
    // for mousePad
    private var touchBegan: Bool = false
    private var directionPadTouchBegan: Bool = false
    @objc private(set) var firstTouchMoved: Bool = false
    private var mousePointerMoved: Bool
    private var twoTouchesDetected: Bool
    private var scrollEventSent: Bool = false
    private var activeTouchesCount: Int = 0
    
    // trackball
    private var trackballVelocity: CGPoint = .zero
    private var trackballDecelerationTimer: Timer?
    @objc public var decelerationRateX: CGFloat = 0.5
    @objc public var decelerationRateY: CGFloat = 0.5
    private let trackballVelocityThreshold: CGFloat = 0.1
    
    @objc public var slideThreshold: CGFloat = 6.0
    
    // border & visual effect
    private var minimumBorderAlpha: CGFloat = 0.19
    private var defaultBorderColor: CGColor = UIColor(white: 0.2, alpha: 0.3).cgColor
    // private let voidlinkPurple: CGColor = UIColor(red: 0.5, green: 0.5, blue: 1.0, alpha: 0.86).cgColor
    private var standardHighlightColor: UIColor { GamingWidget.standardHighlightColor }

    //slide buttons
    private var capturedTouches: NSMutableSet
    let setLock = NSLock()
     
    //controller touch pad
    private var pointerIdPool: Set<UInt32>
    private var pointerIdDict: Dictionary<ObjectIdentifier, UInt32>
    private var activePointerIds: Set<UInt32>
    
    // whole button press down visual effect
    @objc public let buttonDownVisualEffectLayer = CAShapeLayer()
    @objc public var buttonDownVisualEffectStandardWidth: CGFloat
    @objc public var highlightSizeFactor: CGFloat = 1.0
    @objc static public var isTweakingHighlight: Bool = false
    
    // discreteWheels
    private var tickCycle: UInt8 = PublicUtils.currentScreen.maximumFramesPerSecond > 110 ? 20 : 10
    private var tickFlag: UInt8 = 0

    @objc public var folded: Bool = false
    @objc public var persistedFolded: Bool = false
    @objc public var revealMode: RevealMode = .coexist
    @objc public var bulkMoveEnabled: Bool = false
    @objc public var sequenceSet: Set<Int16> = Set()
    @objc public var parentSequence: Int16 = -1 {
        didSet {
            setupAtrributedText()
        }
    }
    @objc public var standardFoldingInterval: TimeInterval = 0.05
    static weak var capturer: OnScreenWidgetView?
    // @objc static weak var deepestButton: OnScreenWidgetView?
    @objc static var autoDockEnabledFolders: Set<OnScreenWidgetView>?

    @objc init?(cmdString: String, buttonLabel: String, shape:String, profile:OSCProfile) {

        self.cmdString = cmdString
        self.touchPadString = ""
        let parts = cmdString.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let pressCommand = String(parts[0])
        if parts.count == 2 {
            comboButtonStringsAfterRelease = String(parts[1]).split(separator: "-").map { String($0) }
        }
        
        if !pressCommand.contains("+"){
            // 安全解包并处理 `comboKeyStrings`
            if let comboStrings = CommandManager.shared.extractCmdStrings(from: pressCommand) {
                
                if CommandManager.touchPadCmds.contains(comboStrings.first ?? "") {self.widgetType = WidgetTypeEnum.touchPad}
                else {self.widgetType = WidgetTypeEnum.button}
                
                let touchPadString = Set(comboStrings).intersection(Set(CommandManager.touchPadCmds)).first ?? ""
                
                self.comboButtonStrings = comboStrings.filter{$0 != touchPadString}
                self.touchPadString = touchPadString
                self.buttonString = self.comboButtonStrings.first ?? ""
                self.functionalButtonString = Set(self.comboButtonStrings).intersection(Set(CommandManager.functionalButtonCmds)).first ?? ""
                self.motionControlButtonString = Set(self.comboButtonStrings).intersection(Set(CommandManager.motionControlButtonCmds)).first ?? ""

                switch pressCommand {
                case "LSPAD", "LSVPAD", "LSWHEEL":
                    self.comboButtonStrings = ["OSCL3"]
                case "RSPAD", "RSVPAD", "RSWHEEL":
                    self.comboButtonStrings = ["OSCR3"]
                case "DS4TOUCH":
                    self.comboButtonStrings = ["DS4TCHBTN"]
                default: break
                }
            }
            else {print("无法从 keyString 提取 comboKeyStrings")}
        }
        else {
            self.widgetType = WidgetTypeEnum.button // legacy combo button connected by "+"
        }

        // print("widgetType: \(self.widgetType)")
        // print("touchPadString: \(self.touchPadString)")
        // for comboButtonString in comboButtonStrings {
            // print("comboButtonString: \(comboButtonString)")
        // }
                
        self.widgetLabel = buttonLabel
        self.shape = shape
        self.label = UILabel()
        self.cmdLabel = UILabel()
        self.labelStackView = UIStackView()
        // self.originalBackgroundColor = UIColor(white: 0.2, alpha: 0.7)
        // self.widthFactor = 1.0
        // self.heightFactor = 1.0
        // self.backgroundAlpha = 0.5
        // self.velocityFactor = 1.0
        
        self.latestTouchLocation = CGPoint(x: 0, y: 0)
        self.deltaX = 0
        self.deltaY = 0
        self.offsetX = 0
        self.offsetY = 0
        self.onScreenControls = OnScreenControls()
        self.appWindow = UIApplication.shared.windows.first!
        self.quickDoubleTapDetected = false
        self.touchTapTimeInterval = 100
        self.touchTapTimeStamp = 0
        self.buttonDownVisualEffectStandardWidth = 0
        self.mousePointerMoved = false
        self.twoTouchesDetected = false
        self.stickIndicatorOffset = 95
        self.sensitivityFactorX = 1.0
        self.sensitivityFactorY = 1.0
        self.capturedTouches = NSMutableSet()
        self.pointerIdDict = [:]
        self.pointerIdPool = []
        for i in 0...10 { // iPadOS supports up to 11 finger touches
            self.pointerIdPool.insert(UInt32(i))
        }
        self.activePointerIds = []
        self.oscProfile = profile
        visibilityHelperIncludesDescendants = ["=edit", "=functions", "=widgetKeyboard", "=numpad"].contains(buttonLabel)
        visibilityHelperExcludesClosedFoldDescendants = ["=gamepad", "=virtualGamepad", "=kbm"].contains(buttonLabel)
        self.inertialScroller = InertialScroller()
        dWheelWalkModeThreshold = stickMaxOffset*0.2
        // self.motionHandler = MotionHandler.shared(profile: profile)
        super.init(frame: .zero)
        
        // helps widget panel to hide/show stacks
        self.accessWidgetAttributes()
        
        if PublicUtils.isSimulator && self.widgetType == .touchPad {return nil}
        
        if self.widgetType == WidgetTypeEnum.button {
            if !self.touchPadString.isEmpty {
                self.mouseButtonAction = MouseButtonAction.noClick
                self.buttonMode = .regular
            }
            if !self.motionControlButtonString.isEmpty {
                self.buttonMode = .tapToToggle
            }
            if self.pressCmdString.contains("BRUSH"){
                self.functionalButtonString = "BRUSH"
            }
            if self.pressCmdString.contains("ERASER"){
                self.functionalButtonString = "ERASER"
            }
            if self.pressCmdString.contains("FOLDER") {
                self.functionalButtonString = "FOLDER"
                if self.pressCmdString.contains("TYPE2FOLDER") {self.folderType = .type2SlideRestricted}
                if self.pressCmdString.contains("LABELEDFOLDER") {self.folderType = .labeled}
            }
            if self.isRegularFunctionalButton {
                self.buttonMode = .movable
                if self.functionalButtonString == "PENCILHOVER" {self.buttonMode = .regular}
            }
            if self.functionalButtonString == "PUSHTOTALK" {
                self.buttonMode = .tapToToggle
                self.highlightAlpha = 0.5
                self.highlightSizeFactor = 0.56
            }
            if self.isWidgetOnboardingButton {
                self.functionalButtonString = "RESTARTONBOARDING"
            }
        }
        
        if self.widgetType == .touchPad {
            if self.isStickWheel {
                self.widthFactor = 2
                self.heightFactor = 2.6
                self.backgroundAlpha = 1
                self.originalBackgroundAlpha = 1
                self.componentAlpha = self.backgroundAlpha
                self.borderAlpha = 0.05
                self.sensitivityFactorX = 0.42
                self.sensitivityFactorY = 0.42
                self.componentSizeFactor = 2.8
            }
            if self.isDisplacementBasedStickPad {
                self.widthFactor = 1.8
                self.heightFactor = 1.8
                self.borderAlpha = 0.05
                applyGamingWidgetStyleDefaults()
            }
            if self.isDirectionPad {
                self.gamingWidgetStyle = .highlightGrid
                self.widthFactor = 2
                self.heightFactor = 2
                self.sensitivityFactorX = 0
                self.sensitivityFactorY = 0
            }
        }
        if self.widgetType == .button {
            if self.isFolder || self.isRegularFunctionalButton {
                self.widthFactor = PublicUtils.isIPhone ? 0.88 : 1.17
                self.heightFactor = PublicUtils.isIPhone ? 0.56 : 0.77
            }
        }
        
        if self.widgetType == .touchPad && PublicUtils.isTVOS {return}
        
        self.tweakBorderAlpha(alpha: self.borderAlpha) // fix default borderAlpha offset
        
        self.onScreenControls = OnScreenControls.shared()

        setupView()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    @objc public func accessWidgetAttributes(){
        self.hasMinStickOffset = (CommandManager.stickTouchPads.contains(self.touchPadString)
                                  || CommandManager.stickWheels.contains(self.touchPadString))
        
        self.hasDisplacementBasedStickPad = CommandManager.displacementBasedStickPads.contains(self.touchPadString)
        self.isDisplacementBasedStickPad = self.hasDisplacementBasedStickPad && widgetType == WidgetTypeEnum.touchPad
        self.hasStickIndicatorOffset = isDisplacementBasedStickPad && touchPointAnchored
        
        self.hasSensitivityX = CommandManager.touchPadCmds.contains(self.touchPadString) && !CommandManager.verticalTouchPads.contains(self.touchPadString)
        self.hasSensitivityY = CommandManager.touchPadCmds.contains(self.touchPadString) && !CommandManager.stickWheels.contains(self.touchPadString)
        self.hasSlideThreshold = CommandManager.mousePads.contains(self.touchPadString)
        
        if CommandManager.singleDimensionActiveTouchpads.contains(self.touchPadString){
            self.sensitivityYMin = -4.0
            self.sensitivityYMax = 4.0
            self.sensitivityXMin = -4.0
            self.sensitivityXMax = 4.0
        }
        
        if CommandManager.mousePads.contains(self.touchPadString){
            self.sensitivityXMin = 0
            self.sensitivityXMax = 16.0
            self.sensitivityYMin = 0
            self.sensitivityYMax = 16.0
        }
        
        self.hasYawFactor = self.motionControlButtonString == "GYRO" && (oscProfile.mapGyroTo == .mapGyroToMouse || oscProfile.yawPitchToRightStick)
        self.hasPitchFactor = self.hasYawFactor
        self.yawFactorMin = -1.0
        self.yawFactorMax = 1.0
        self.pitchFactorMin = -1.0
        self.pitchFactorMax = 1.0
        
        self.hasRollFactor = self.motionControlButtonString == "GYRO" && (oscProfile.mapGyroTo == .mapGyroToControllerStick && oscProfile.rollToLeftStick)
        self.rollFactorMin = -1.0
        self.rollFactorMax = 1.0
        
        self.hasAutoTap = self.widgetType == WidgetTypeEnum.button && self.functionalButtonString == "" && self.motionControlButtonString == ""
        self.isMousePadWithButtonActions = CommandManager.mousePadWithButtonActions.contains(self.touchPadString) && widgetType == WidgetTypeEnum.touchPad
        self.hasInertia = CommandManager.inertialTouchPads.contains(self.touchPadString)
        self.isRegularFunctionalButton = (self.functionalButtonString != "" || self.pressCmdString.contains("+")) && !CommandManager.freeModeFunctionalButtons.contains(self.functionalButtonString)
        self.isMotionControlButton = !self.motionControlButtonString.isEmpty
        self.isTapToToggleException = (self.functionalButtonString == "NOSINGLETOUCH"
                                       || self.functionalButtonString == "PENCILHOVER"
                                       || self.functionalButtonString == "ABSTCHDRAG"
        )
        self.hasHapticFeedback = !self.comboButtonStrings.isEmpty || CommandManager.directionPads.contains(self.touchPadString)
        self.isDirectionPad = self.widgetType == WidgetTypeEnum.touchPad && CommandManager.directionPads.contains(self.touchPadString)
        self.hasWalkSprintKeys = self.isDirectionPad && (self.touchPadString == "WASDPAD"
                                                         || self.touchPadString == "ARROWPAD")
        self.isStickWheel = self.widgetType == WidgetTypeEnum.touchPad && CommandManager.stickWheels.contains(self.touchPadString)
        self.isFolder = self.pressCmdString.contains("FOLDER")
        self.containsShortcutAction = self.pressCmdString.contains("+")
        
        self.hasComponent = self.isStickWheel
            || (self.isDisplacementBasedStickPad && gamingWidgetStyle.supportsThumbSizing && !self.touchPointAnchored)
            || (self.isDirectionPad && gamingWidgetStyle.supportsDirectionPadSizing)
        self.hasL3R3Indicator = !self.isStickWheel && !self.isDirectionPad && self.widgetType == WidgetTypeEnum.touchPad
        
        /*
         self.hasTrackPoint = (CommandManager.vectorTouchPads.contains(self.touchPadString)
         || self.isStickWheel
         || (self.widgetType == WidgetTypeEnum.button
         && (buttonMode == .slideAndHold || buttonMode == .slideToToggle)))*/
        self.hasTrackPoint = true
        self.hasNonEditableLabel = (self.pressCmdString == "DISABLETOUCH"
                                    || self.pressCmdString == "HOSTFILECOPY"
                                    || self.pressCmdString == "GAMEPADOVERLAY"
                                    || self.pressCmdString == "DISABLETILT"
                                    || self.pressCmdString == "NOSINGLETOUCH")
        self.hasTemporaryLabel = CommandManager.velocityBasedTouchPads.contains(self.touchPadString) && (self.isMotionControlButton || self.buttonString == "NULL")
        || self.pressCmdString == "RSVPAD"
        || self.pressCmdString == "LSVPAD"

        self.mouseButtonActionDelay = self.pressCmdString.contains("ABSMOUSEPAD") ? 0.005 : 0
        
        self.standardFoldingInterval = widgetType == .touchPad ? 0.05 : 0.065;
        
        self.isMagnifier = self.pressCmdString.contains("MAGNIFIER")
        
        self.hasAnchorMode = (isDisplacementBasedStickPad || isDirectionPad) && gamingWidgetStyle.supportsTouchPointAnchoring
        
#if !os(tvOS)
        self.isMultipleTouchEnabled = self.widgetType == WidgetTypeEnum.button
            || CommandManager.mousePadWithButtonActions.contains(self.touchPadString)
            || self.touchPadString == "MAGNIFIER"
            || self.touchPadString == "DS4TOUCH"
#endif
    }
    
    // ======================================================================================================
    @objc public func setupAutoTapTimer() {
        if self.widgetType == WidgetTypeEnum.button, autoTapInterval >= OnScreenWidgetView.MinAutotapInterval {
            self.autoTapTimer = SafeTimer(interval:0.001 * Double(autoTapInterval)) {
                // print("timer instance \(Unmanaged.passUnretained(self.autoTapTimer!).toOpaque()), \(CACurrentMediaTime())")
                if self.autoTapRepeats > 0 {
                    self.autoTapCount += 1
                    if self.autoTapCount >= self.autoTapRepeats {
                        self.autoTapTimer?.pause()
                        if self.buttonMode == .tapToToggle {
                            self.tapToToggleFlag = !self.tapToToggleFlag
                        }
                    }
                }
                self.handleButtonDown()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
                    self.handleButtonUp()
                }
            }
        }
    }
    
    @objc public func setupInertialScroller(fps: Int) {
        if self.hasInertia {
            self.inertialScroller = InertialScroller(decelerationRate: self.decelerationRateX, displayLinkRate: CGFloat(fps))
            self.inertialScroller.decelerationRateY = self.decelerationRateY
        }
    }

    @objc public func setVibration(style: Int) {
#if os(tvOS)
        vibrationOn = false
        vibrationStyle = style
#else
        if #available(iOS 13.0, *) {
            vibrationOn = style < UIImpactFeedbackGenerator.FeedbackStyle.rigid.rawValue + 1
        } else {
            vibrationOn = style < UIImpactFeedbackGenerator.FeedbackStyle.heavy.rawValue + 1
        };
        vibrationStyle = style;
        if #available(iOS 13.0, *) {
            print("rigid value \(UIImpactFeedbackGenerator.FeedbackStyle.rigid.rawValue)")
        } else {
            // Fallback on earlier versions
        };
        if vibrationOn {
            vibrationGenerator = UIImpactFeedbackGenerator(style: UIImpactFeedbackGenerator.FeedbackStyle(rawValue: style) ?? UIImpactFeedbackGenerator.FeedbackStyle.light)
        }
#endif
    }

    private func performVibrationFeedback() {
#if !os(tvOS)
        vibrationGenerator.prepare()
        vibrationGenerator.impactOccurred()
#endif
    }
    
    @objc public func setLocation(position: CGPoint) {
        /*
         NSLayoutConstraint.activate([
         self.centerXAnchor.constraint(equalTo: self.superview!.leadingAnchor, constant: xOffset),
         self.centerYAnchor.constraint(equalTo: self.superview!.topAnchor, constant: yOffset),
         ])
         */
        storedCenter = position
        center = storedCenter
        initialCenter = storedCenter;
        layoutChanges.append(initialCenter)
    }
    
    @objc public func enableRelocationMode(enabled: Bool){
        OnScreenWidgetView.editMode = enabled
    }
    
    @objc public func undoRelocation(){
        guard layoutChanges.count>1 else {return}
        UIView.animate(withDuration: 0.2) {
            self.center = self.layoutChanges[self.layoutChanges.count-2]
        }
        storedCenter = center
        layoutChanges.removeLast()
    }
    
    // MARK: - visibilityHelper

    private static var visibilityHelperTimer: Timer?
    private var visibilityHelperIncludesDescendants = false
    // Keep the bundled folder identity when runtime embedding renames its label.
    private var visibilityHelperExcludesClosedFoldDescendants = false
    private var visibilityHelperMaterial: UIVisualEffectView?
    private var visibilityHelperVibrancy: UIVisualEffectView?
    private static let visibilityHelperTintOpacityScale: CGFloat = 0.000

    private var visibilityHelperLabelContainer: UIView {
        visibilityHelperVibrancy?.contentView ?? visibilityHelperMaterial?.contentView ?? self
    }

    private var visibilityHelperLabelColor: UIColor {
        visibilityHelperMaterial != nil
            ? UIColor.label.withAlphaComponent(abs(labelAlpha))
            : UIColor(white: labelAlpha > 0 ? 1 : 0, alpha: abs(labelAlpha))
    }

    private var visibilityHelperStrokeColor: UIColor {
        visibilityHelperMaterial != nil ? .clear
            : (labelAlpha > 0 ? UIColor.black : UIColor.white).withAlphaComponent(abs(labelAlpha) * 0.43)
    }

    private var visibilityHelperIsStreamingDefault: Bool {
        oscProfile.name == "Default" && functionalWidgetDelegate is StreamFrameViewController
    }

    private var visibilityHelperExcludedInClosedFold: Bool {
        if let folder = Self.mapping[parentSequence], folder.isFolder,
           folder.widgetLabel == "=navigation" || folder.widgetLabel == "=mousepad" {
            return true
        }
        var parent = parentSequence
        var visited: Set<Int16> = []
        while parent != -1 {
            guard visited.insert(parent).inserted, let folder = Self.mapping[parent] else { return true }
            if folder.isFolder && folder.visibilityHelperExcludesClosedFoldDescendants { return true }
            parent = folder.parentSequence
        }
        return false
    }

    private var visibilityHelperEligible: Bool {
        guard !Self.editMode, window != nil, superview != nil else { return false }
        if functionalWidgetDelegate is StreamFrameViewController,
           let canvas = foldedDefaultHostCanvas, canvas.foldedDefaultLayout?.isActive == true {
            if PublicUtils.hingeStatus == .closed, visibilityHelperExcludedInClosedFold { return false }
            if widgetType == .button { return true }
        }
        guard visibilityHelperIsStreamingDefault else { return false }
        // Only descendants of these folders opt in; all other widgets keep their
        // authored rendering. Check the whole chain before accepting the hierarchy.
        var parent = parentSequence
        var visited: Set<Int16> = []
        var included = false
        while parent != -1 {
            guard visited.insert(parent).inserted, let folder = Self.mapping[parent] else { return false }
            if folder.isFolder && folder.visibilityHelperIncludesDescendants { included = true }
            parent = folder.parentSequence
        }
        return included
    }

    // Loading and mode changes refresh once; only the editor polls mutable hierarchies.
    @objc static func refreshVisibilityMaterials() {
        for widget in mapping.values {
            widget.refreshFolderLabelInsets()
            widget.visibilityHelperUpdate()
        }
    }

    private static func visibilityHelperStartIfNeeded() {
        guard editMode, visibilityHelperTimer == nil,
              mapping.values.contains(where: { $0.window != nil }) else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            let widgets = Array(mapping.values)
            guard editMode, widgets.contains(where: { $0.window != nil }) else {
                visibilityHelperStop(removeMaterials: false)
                return
            }
            for widget in widgets {
                if widget.isHidden { continue }
                widget.visibilityHelperUpdate()
            }
        }
        visibilityHelperTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func visibilityHelperStop(removeMaterials: Bool = true) {
        visibilityHelperTimer?.invalidate()
        visibilityHelperTimer = nil
        if removeMaterials {
            for widget in mapping.values { widget.visibilityHelperRemove() }
        }
    }

    private func visibilityHelperUpdate() {
        guard visibilityHelperEligible else { visibilityHelperRemove(); return }
        // Transparent touch surfaces only get material behind their visible caption.
        // They never acquire a full-pad blur or a new opaque input surface.
        if widgetType == .touchPad {
            let labelVisible = !label.isHidden && !(label.attributedText?.string ?? label.text ?? "").isEmpty
            let commandVisible = !cmdLabel.isHidden && !(cmdLabel.attributedText?.string ?? cmdLabel.text ?? "").isEmpty
            if abs(labelAlpha) < 0.001 || (!labelVisible && !commandVisible) {
                visibilityHelperMaterial?.isHidden = true
                return
            }
        }
        if visibilityHelperMaterial == nil {
            let material: UIVisualEffectView
#if !os(tvOS)
            material = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
#else
            material = UIVisualEffectView(effect: UIBlurEffect(style: .light))
#endif
            material.isUserInteractionEnabled = false
            material.clipsToBounds = true
            insertSubview(material, at: 0)
            visibilityHelperMaterial = material
            if let blur = material.effect as? UIBlurEffect {
#if !os(tvOS)
                let foreground = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: blur, style: .label))
#else
                let foreground = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: blur))
#endif
                foreground.isUserInteractionEnabled = false
                foreground.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                material.contentView.addSubview(foreground)
                visibilityHelperVibrancy = foreground
            }
            visibilityHelperLabelContainer.addSubview(labelStackView)
            if #available(iOS 17.0, tvOS 17.0, *) {
                label.preferredVibrancy = .automatic
                cmdLabel.preferredVibrancy = .automatic
            }
            // Reparenting removes constraints installed against the old hierarchy.
            changeAndActivateContraints()
            setupAtrributedText()
        }
        guard visibilityHelperMaterial != nil else { return }
        visibilityHelperUpdateGeometry()
        visibilityHelperApplyTint()
    }

    private func visibilityHelperUpdateGeometry() {
        guard let material = visibilityHelperMaterial else { return }
        let captionOnly = widgetType == .touchPad
        if captionOnly {
            let caption = labelStackView.convert(labelStackView.bounds, to: self)
            material.frame = caption.insetBy(dx: -6, dy: -4)
            material.layer.cornerRadius = min(10, material.bounds.height / 2)
            material.isHidden = label.isHidden && cmdLabel.isHidden
        } else {
            material.frame = bounds
            material.layer.cornerRadius = layer.cornerRadius
            material.isHidden = false
        }
        visibilityHelperVibrancy?.frame = material.bounds
    }

    private func visibilityHelperApplyTint() {
        guard let material = visibilityHelperMaterial else { return }
        // Preserve authored values and folder phase. Never lower the effect view's
        // alpha: native backdrop materials need their compositing surface at alpha 1.
        let opacity = widgetType == .touchPad ? CGFloat(0)
            : max(abs(backgroundAlpha) - 0.18, 0) * Self.visibilityHelperTintOpacityScale
        let tint = UIColor(white: backgroundAlpha > 0 ? 0.1 : 0.9, alpha: 0.41)
        material.contentView.backgroundColor = tint
        backgroundColor = .clear
    }

    private func visibilityHelperRemove() {
        guard let material = visibilityHelperMaterial else { return }
        addSubview(labelStackView)
        material.removeFromSuperview()
        visibilityHelperMaterial = nil
        visibilityHelperVibrancy = nil
        if #available(iOS 17.0, tvOS 17.0, *) {
            label.preferredVibrancy = .none
            cmdLabel.preferredVibrancy = .none
        }
        if superview != nil { changeAndActivateContraints() }
        tweakAlpha(tweakBorderAlpha: false, tweakLabelAlpha: false)
        setupAtrributedText()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Pose/orientation changes can switch the fixed-folder exception even
        // when the key keeps the same size. Rebuild only when that policy changes.
        refreshFolderLabelInsets()
        visibilityHelperUpdateGeometry()
    }

    // MARK: - END visibilityHelper

    @objc public func adjustTransparency(alpha: CGFloat, tweakBorderAlpha:Bool){
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        self.backgroundAlpha = alpha
        self.originalBackgroundAlpha = alpha
        
        if self.hasComponent {
            self.componentAlpha = self.backgroundAlpha
            self.tweakAlpha(tweakBorderAlpha: false)
            if self.isStickWheel {self.setupStickWheelLayers()}
        }
        else{
            self.tweakAlpha(tweakBorderAlpha: tweakBorderAlpha)
        }
        
        CATransaction.commit()
    }
    
    @objc public func adjustBorder(width: CGFloat){
        self.borderWidth = width
        self.layer.borderWidth = borderWidth
        // if CommandManager.touchPadCmds.contains(self.keyString) && width == 0 {self.layer.borderWidth = 1}
        if self.shape == "round" {
            //setup round buttons
            self.layer.cornerRadius = self.frame.width/2
            // self.layer.borderWidth = self.borderWidth
            label.minimumScaleFactor = 0.15  // Adjust the scale factor for oscButtons
        }
    }
    
    @objc public func resizeWidgetView(){
        guard let superview = superview,
              sizeReferenceViewportBounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        // To resize the button, we must set this to false temporarily
        translatesAutoresizingMaskIntoConstraints = false
        
        // replace invalid factor values
        // if self.widthFactor == 0 {self.widthFactor = 1.0}
        // if self.heightFactor == 0 {self.heightFactor = 1.0}
        
        /*
         NSLayoutConstraint.activate([
         self.centerXAnchor.constraint(equalTo: self.superview!.leadingAnchor, constant: storedLocation.x),
         self.centerYAnchor.constraint(equalTo: self.superview!.topAnchor, constant: storedLocation.y)])
         */
        
        
        // Constraints for resizing
        self.changeAndActivateContraints()
        
        // Trigger layout update
        superview.layoutIfNeeded()
        
        // Re-setup widgetView style
        setupView()
        updateMovementThresholdPreview()
        
        CATransaction.commit()
    }
    
    @objc public func resizeComponent(){
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if widgetType == WidgetTypeEnum.touchPad, CommandManager.stickWheels.contains(touchPadString) {
            setupStickWheelLayers()
        }
        CATransaction.commit()
    }
    
    @objc public func tweakLabelAlpha(alpha:CGFloat){
        labelAlpha = alpha
        originalLabelAlpha = alpha
        // label.textColor = UIColor(white: 1.0, alpha: labelAlpha)
        self.setupAtrributedText()
    }
    
    @objc public func tweakBorderAlpha(alpha:CGFloat){
        borderAlpha = alpha
        defaultBorderColor = UIColor(white: borderAlpha>0 ? 0.1 : 0.9, alpha: abs(borderAlpha)).cgColor
        self.layer.borderColor = defaultBorderColor
    }
    
    @objc public func tweakHighlightAlpha(alpha:CGFloat){
        highlightAlpha = alpha
        self.buttonDownVisualEffectLayer.borderColor = standardHighlightColor.withAlphaComponent(highlightAlpha).cgColor
        self.l3r3Indicator.borderColor = self.buttonDownVisualEffectLayer.borderColor
        self.anchorBall.borderColor = self.buttonDownVisualEffectLayer.borderColor
        self.upIndicator.borderColor = self.buttonDownVisualEffectLayer.borderColor
        self.downIndicator.borderColor = self.buttonDownVisualEffectLayer.borderColor
        self.leftIndicator.borderColor = self.buttonDownVisualEffectLayer.borderColor
        self.rightIndicator.borderColor = self.buttonDownVisualEffectLayer.borderColor
        self.walkKeyThresholdPreviewLayer.strokeColor = self.buttonDownVisualEffectLayer.borderColor
        self.sprintKeyThresholdPreviewLayer.strokeColor = self.buttonDownVisualEffectLayer.borderColor
        GraphicUtils.changeColor(layer: self.sprintSign, color: standardHighlightColor.withAlphaComponent(highlightAlpha))
        GraphicUtils.changeColor(layer: self.walkSign, color: standardHighlightColor.withAlphaComponent(highlightAlpha))
        if usesStyledDirectionPad { showDirectionPadStyle() }
    }

    private func tweakAlpha(tweakBorderAlpha:Bool, tweakLabelAlpha:Bool = true){
        // setup default border from self.backgroundAlpha
        let realBackgroundAlpha = max(abs(self.backgroundAlpha) - 0.18, 0) // offset to be consistent with legacy onScreen controller layer opacity
        self.backgroundColor = UIColor(white:self.backgroundAlpha>0 ? 0.1 : 0.9, alpha: realBackgroundAlpha) // offset to be consistent with legacy onScreen controller layer opacity
        
        if tweakBorderAlpha {
            borderAlpha = realBackgroundAlpha * 1.005 * (self.backgroundAlpha>0 ? 1 : -1)
            defaultBorderColor = UIColor(white: borderAlpha>0 ? 0.1 : 0.9, alpha: abs(borderAlpha)).cgColor
            self.layer.borderColor = defaultBorderColor
        }
        
        if tweakLabelAlpha {self.tweakLabelAlpha(alpha: backgroundAlpha > 0 ? 0.8 : -0.92)}
        
        if widgetType == WidgetTypeEnum.touchPad {
            self.backgroundColor = UIColor.clear // make touchPad transparent
        }
        visibilityHelperApplyTint()
    }
    
    func nearestEven(_ value: CGFloat) -> CGFloat {
        let rounded = round(value)
        if Int(rounded) % 2 == 0 {
            return rounded
        } else {
            let lowerEven = rounded - 1
            let upperEven = rounded + 1
            return abs(value - lowerEven) <= abs(value - upperEven) ? lowerEven : upperEven
        }
    }
    
    // Loading, live resizing and profile serialization must share this viewport.
    // The target override is needed before UIKit commits the host's new bounds.
    private var viewportSizeOverride: CGSize?
    private var viewportTransitionID = UUID()
    private var isUpdatingViewportGeometry = false
    private var sizingConstraints: [NSLayoutConstraint] = []

    // Editor-only virtual region; widgets remain direct children of the editor view.
    var editorLayoutBounds: CGRect?

    var sizeReferenceViewportBounds: CGRect {
        editorLayoutBounds ?? CGRect(origin: .zero, size: viewportSizeOverride ?? superview?.bounds.size ?? .zero)
    }

    static func reflowEditorWidgets(in view: UIView, from source: CGRect, to target: CGRect) {
        guard source.width > 0, source.height > 0, target.width > 0, target.height > 0 else { return }
        for widget in mapping.values where widget.superview === view {
            let previous = widget.editorLayoutBounds ?? source
            func map(_ point: CGPoint) -> CGPoint {
                CGPoint(x: target.minX + (point.x - previous.minX) / previous.width * target.width,
                        y: target.minY + (point.y - previous.minY) / previous.height * target.height)
            }
            let center = map(widget.center)
            let storedCenter = map(widget.storedCenter)
            widget.initialCenter = map(widget.initialCenter)
            widget.layoutChanges = widget.layoutChanges.map(map)
            widget.editorLayoutBounds = target
            widget.viewportTransitionID = UUID()
            widget.updateViewportGeometry(to: target.size, center: center, storedCenter: storedCenter,
                                          duration: 0, curve: .linear)
            widget.viewportSizeOverride = nil
        }
    }

    /// Commit the visible result of Keep Original/Previous to an independent
    /// layout. Change its normalization reference without stretching it again.
    static func commitEditorWidgetGeometryToViewport(in view: UIView) {
        guard view.bounds.width > 0, view.bounds.height > 0 else { return }
        UIView.performWithoutAnimation {
            for widget in mapping.values where widget.superview === view && widget.editorLayoutBounds != nil {
                let size = widget.profileSize
                let center = widget.center
                let storedCenter = widget.storedCenter
                let relativeThumbSize = widget.relativeJoystickThumbSize
                let componentDiameter = widget.denormalizedComponentSizeFactor * widget.baselineDiameter
                let preservesComponentDiameter = widget.isStickWheel || widget.isDisplacementBasedStickPad
                    || (widget.isDirectionPad && widget.gamingWidgetStyle.supportsDirectionPadSizing)

                widget.editorLayoutBounds = nil
                widget.viewportSizeOverride = nil
                widget.viewportTransitionID = UUID()
                let reference = widget.sizeReferenceLength
                guard reference > 0 else { continue }
                widget.widthFactor = size.width / reference * 10000
                widget.heightFactor = size.height / reference * 10000
                if let relativeThumbSize {
                    if relativeThumbSize <= 10 { widget.componentSizeFactor = relativeThumbSize }
                } else if preservesComponentDiameter {
                    widget.componentSizeFactor = componentDiameter / reference * 10000
                }
                widget.updateViewportGeometry(to: view.bounds.size, center: center, storedCenter: storedCenter,
                                              duration: 0, curve: .linear)
                widget.viewportSizeOverride = nil
            }
        }
    }

    var sizeReferenceLength: CGFloat {
        let size = sizeReferenceViewportBounds.size
        if sizeReference == WidgetSizeReference.longSide.rawValue { return max(size.width, size.height) }
        if sizeReference == WidgetSizeReference.shortSide.rawValue { return min(size.width, size.height) }
        return size.width
    }

    // A docked widget's visible sliver is not its saved size.
    var profileSize: CGSize {
        autoDockIsDocked && autoDockOriginalBoundsSize != .zero ? autoDockOriginalBoundsSize : bounds.size
    }

    /// Retain the controls and their input state; only recompute viewport-dependent geometry.
    @objc(transitionWidgetsInView:toSize:coordinator:)
    static func transitionWidgets(in view: UIView, to size: CGSize,
                                  coordinator: UIViewControllerTransitionCoordinator?) {
        (view as? WidgetCanvasView)?.foldedDefaultLayout?.prepareForViewportTransition()
        let oldSize = view.bounds.size
        guard oldSize.width > 0, oldSize.height > 0, size.width > 0, size.height > 0 else { return }
        let widgets = mapping.values.filter { $0.superview === view }
        let id = UUID()
        let updatingEditor = editMode
        let origins = widgets.map { ($0, $0.center, $0.storedCenter, $0.initialCenter, $0.layoutChanges) }
        for widget in widgets {
            widget.viewportTransitionID = id
            // The editor shares geometry updates, but has no streaming auto-dock restore.
            guard !updatingEditor else { continue }
            if widget.autoDockEnabled {
                widget.autoDockIdleDuration = max(widget.autoDockIdleDuration, 2.0)
                widget.autoDockStopCountdown()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak widget, weak view] in
                guard let widget, let view, widget.superview === view,
                      widget.viewportTransitionID == id, widget.autoDockEnabled else { return }
                OnScreenWidgetView.autoDockRestoreInitByViewResize = true
                widget.restoreFromAutoDock(animated: true)
            }
        }
        let update: (CGSize, TimeInterval, UIView.AnimationCurve) -> Void = { target, duration, curve in
            for (widget, center, storedCenter, initialCenter, history) in origins where widget.viewportTransitionID == id {
                guard widget.superview === view else { continue }
                let scale = CGSize(width: target.width / oldSize.width, height: target.height / oldSize.height)
                if updatingEditor {
                    widget.initialCenter = CGPoint(x: initialCenter.x * scale.width, y: initialCenter.y * scale.height)
                    widget.layoutChanges = history.map {
                        CGPoint(x: $0.x * scale.width, y: $0.y * scale.height)
                    }
                }
                widget.updateViewportGeometry(
                    to: target,
                    center: CGPoint(x: center.x * scale.width, y: center.y * scale.height),
                    storedCenter: CGPoint(x: storedCenter.x * scale.width, y: storedCenter.y * scale.height),
                    duration: duration, curve: curve)
            }
        }
        let registered = coordinator?.animate(alongsideTransition: { context in
            update(size, context.isAnimated ? context.transitionDuration : 0, context.completionCurve)
        }, completion: { context in
            // A cancelled interactive transition must also restore the sizing basis.
            if context.isCancelled {
                update(oldSize, 0, context.completionCurve)
            }
            for widget in widgets where widget.viewportTransitionID == id {
                widget.viewportSizeOverride = nil
            }
        })
        if registered != true {
            update(size, 0, .linear)
            for widget in widgets where widget.viewportTransitionID == id {
                widget.viewportSizeOverride = nil
            }
        }
    }

    // Semantic names also match the SVG/shape layers which setup replaces in place.
    private var viewportGeometryLayers: [String: CALayer] {
        var result: [String: CALayer] = ["widget": layer]
        let roots: [CALayer] = [buttonDownVisualEffectLayer, l3r3Indicator, anchorBall,
                               upIndicator, downIndicator, leftIndicator, rightIndicator,
                               sprintKeyThresholdPreviewLayer, walkKeyThresholdPreviewLayer,
                               stickWheelAxis, stickWheelLayer, stickWheelLayerSmall,
                               sprintSign, walkSign, gamingWidget.anchorLayer, gamingWidget.thumbLayer, labelStackView.layer]
        func append(_ layer: CALayer, key: String) {
            result[key] = layer
            for (index, child) in (layer.sublayers ?? []).enumerated() {
                append(child, key: "\(key).\(index)")
            }
        }
        for (index, root) in roots.enumerated() where root.superlayer != nil {
            append(root, key: "detail\(index)")
        }
        return result
    }

    private struct ViewportLayerState {
        let geometry: [String: Any]
        let hidden: Bool
        let opacity: Float
        let transform: CATransform3D
        let borderColor: CGColor?

        init(_ layer: CALayer) {
            let visible = layer.presentation() ?? layer
            var values: [String: Any] = [
                "bounds": NSValue(cgRect: visible.bounds), "position": NSValue(cgPoint: visible.position),
                "cornerRadius": visible.cornerRadius, "borderWidth": visible.borderWidth,
                "transform": NSValue(caTransform3D: visible.transform)
            ]
            if let shape = visible as? CAShapeLayer {
                if let path = shape.path { values["path"] = path }
                values["lineWidth"] = shape.lineWidth
            }
            geometry = values
            hidden = layer.isHidden
            opacity = layer.opacity
            transform = layer.transform
            borderColor = layer.borderColor
        }
    }

    private func updateViewportGeometry(to size: CGSize, center targetCenter: CGPoint,
                                        storedCenter targetStoredCenter: CGPoint,
                                        duration: TimeInterval, curve: UIView.AnimationCurve) {
        layoutIfNeeded()
        let previousLayers = viewportGeometryLayers
        let previous = previousLayers.mapValues { ViewportLayerState($0) }
        let oldBounds = bounds.size
        let labelOpacity = label.alpha
        let cmdOpacity = cmdLabel.alpha
        viewportSizeOverride = size
        superViewWidth = size.width
        superViewHeight = size.height
        storedCenter = targetStoredCenter
        isUpdatingViewportGeometry = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resizeWidgetView()
        updateComponentSize()
        center = targetCenter
        if autoDockIsDocked {
            autoDockApplyTemporarySize()
            frame = autoDockTargetFrame(in: CGRect(origin: .zero, size: size))
            autoDockDockedCenter = center
        }
        layoutIfNeeded()
        label.alpha = labelOpacity
        cmdLabel.alpha = cmdOpacity
        let layers = viewportGeometryLayers
        for (key, newLayer) in layers {
            guard let state = previous[key] else { continue }
            // Setup routines default highlights to hidden and wheel rotation to zero.
            // Preserve those interaction states while accepting the new geometry.
            if key != "widget" {
                newLayer.isHidden = state.hidden
                newLayer.opacity = state.opacity
                // Only wheel roots contain input rotation. Descendant SVG transforms
                // contain the newly calculated scale and must keep their target values.
                if newLayer === stickWheelLayer || newLayer === stickWheelLayerSmall {
                    newLayer.transform = state.transform
                }
                newLayer.borderColor = state.borderColor
            }
            for property in state.geometry.keys {
                newLayer.removeAnimation(forKey: "viewport.\(property)")
            }
        }
        // A pressed touch indicator follows its original relative location in the pad.
        if !l3r3Indicator.isHidden, oldBounds.width > 0, oldBounds.height > 0,
           let old = previousLayers.first(where: { $0.value === l3r3Indicator }),
           let position = previous[old.key]?.geometry["position"] as? NSValue {
            let point = position.cgPointValue
            l3r3Indicator.position = CGPoint(x: point.x * bounds.width / oldBounds.width,
                                            y: point.y * bounds.height / oldBounds.height)
        }
        CATransaction.commit()
        isUpdatingViewportGeometry = false

        // The geometry builders deliberately disable implicit actions. Animate their
        // final model values explicitly on the same timeline as the UIKit transition.
        guard duration > 0 else { return }
        let timing: CAMediaTimingFunctionName
        switch curve {
        case .easeIn: timing = .easeIn
        case .easeOut: timing = .easeOut
        case .linear: timing = .linear
        default: timing = .easeInEaseOut
        }
        for (key, newLayer) in layers {
            guard let state = previous[key] else { continue }
            for (property, value) in state.geometry {
                let animation = CABasicAnimation(keyPath: property)
                animation.fromValue = value
                animation.toValue = newLayer.value(forKeyPath: property)
                animation.duration = duration
                animation.timingFunction = CAMediaTimingFunction(name: timing)
                newLayer.add(animation, forKey: "viewport.\(property)")
            }
        }
    }

    // 仅在加载控件时调用
    private func denormalizeSize(sizeFactor:CGFloat) -> CGFloat {
        let referenceLen = sizeReferenceLength
        // return CGFloat(Int(sizeFactor/10000*screenWidthInPoints/2)*2);
        // print("referenceLen \(referenceLen), \(CACurrentMediaTime())")
        return nearestEven(sizeFactor/10000*referenceLen);
    }
    
    private func getBaselineLenths(){
        let screenBounds = sizeReferenceViewportBounds
        let longSideLen = max(screenBounds.width, screenBounds.height)
        let shortSideLen = min(screenBounds.width, screenBounds.height)
        
        let shortToLongRatio = longSideLen > 0 ? shortSideLen/longSideLen : 1
        baselineDiameter = self.sizeReference == WidgetSizeReference.longSide.rawValue ? 60 : 60*shortToLongRatio
        
        baselineWidth = self.sizeReference == WidgetSizeReference.longSide.rawValue ? 70 : 70*shortToLongRatio
        baselineHeight = self.sizeReference == WidgetSizeReference.longSide.rawValue ? 65 : 65*shortToLongRatio
        
        baselineWidthLargeSquare = self.sizeReference == WidgetSizeReference.longSide.rawValue ? 170 : 170*shortToLongRatio
        baselineHeightLargeSquare = self.sizeReference == WidgetSizeReference.longSide.rawValue ? 150 : 150*shortToLongRatio
    }
    
    private func getDiameter(lengthFactor:CGFloat) -> CGFloat {
        self.getBaselineLenths()
        let isNormalizedSizeFactor = lengthFactor > 10;
        return isNormalizedSizeFactor ? denormalizeSize(sizeFactor:lengthFactor) : CGFloat(Int(baselineDiameter * lengthFactor / 2) * 2)
    }
    
    private func getRecSize(widthFactor:CGFloat, heightFactor:CGFloat) -> CGSize {
        let isNormalizedSizeFactor = widthFactor > 10;
        let isNormalizedHeightFactor = heightFactor > 10;
        
        self.getBaselineLenths()

        let width = isNormalizedSizeFactor ? denormalizeSize(sizeFactor:widthFactor) :  CGFloat(Int(baselineWidth * widthFactor / 2) * 2)
        let height = isNormalizedHeightFactor ? denormalizeSize(sizeFactor:heightFactor) :  CGFloat(Int(baselineHeight * heightFactor / 2) * 2)
                
        return CGSize(width:width, height: height)
    }
    
    private func getLargeRecSize(widthFactor:CGFloat, heightFactor:CGFloat) -> CGSize {
        let isNormalizedSizeFactor = self.widthFactor > 10;
        let isNormalizedHeightFactor = self.heightFactor > 10;
    
        self.getBaselineLenths()
        
        let width = isNormalizedSizeFactor ? denormalizeSize(sizeFactor:self.widthFactor) :  CGFloat(Int(baselineWidthLargeSquare * self.widthFactor / 2) * 2)
        let height = isNormalizedHeightFactor ? denormalizeSize(sizeFactor:self.heightFactor) :  CGFloat(Int(baselineHeightLargeSquare * self.heightFactor / 2) * 2)

        return CGSize(width:width, height: height)
    }
    

    private var appliedFixedFolderLabelInsets = false
    private var appliedClosedPortraitDynamicLabelInsets = false

    private var usesClosedPortraitDynamicLabelInsets: Bool {
#if !os(tvOS)
        (shape == "square" || shape == "round") && PublicUtils.isIPhone && PublicUtils.isFoldableRAMCached &&
            PublicUtils.hingeStatus == .closed && window?.windowScene?.interfaceOrientation.isPortrait == true
#else
        false
#endif
    }

    private var usesFixedFolderLabelInsets: Bool {
        // Closed portrait square/round keys also opt out of the fixed-folder
        // exception, using min(fixed inset, short side or diameter / 5).
        if usesClosedPortraitDynamicLabelInsets { return false }
        guard let folder = Self.mapping[parentSequence], folder.isFolder else { return false }
        return folder.widgetLabel == "=widgetKeyboard" || folder.widgetLabel == "=numpad"
    }

    private func refreshFolderLabelInsets() {
        guard superview != nil, sizeReferenceViewportBounds.width > 0,
              appliedFixedFolderLabelInsets != usesFixedFolderLabelInsets ||
                appliedClosedPortraitDynamicLabelInsets != usesClosedPortraitDynamicLabelInsets else { return }
        changeAndActivateContraints()
    }

    private func changeAndActivateContraints(){
        NSLayoutConstraint.deactivate(sizingConstraints)
        sizingConstraints.removeAll()
        // Use the size being applied, not bounds from the previous layout pass.
        var labelInsetLimit = CGFloat.greatestFiniteMagnitude
        appliedClosedPortraitDynamicLabelInsets = usesClosedPortraitDynamicLabelInsets

        if self.shape == "round"{ // we'll make custom osc buttons round & smaller
            let diameter = getDiameter(lengthFactor: self.widthFactor)
            if appliedClosedPortraitDynamicLabelInsets { labelInsetLimit = max(0, diameter) / 3.5 }
            sizingConstraints.append(contentsOf: [
                self.widthAnchor.constraint(equalToConstant: diameter),
                self.heightAnchor.constraint(equalToConstant: diameter),])
            autoDockOriginalBoundsSize = CGSize(width: diameter, height: diameter)
            // 实时调整大小时isNormalized 为 false。加载数据时 isNormalized 为 true
            // baselineDiameter 仅在 实时调整大小时生效，从存储恢复时总是会恢复denormalizeSize()尺寸
            self.denormalizedWidthFactor = diameter/baselineDiameter;
            self.denormalizedHeightFactor = diameter/baselineDiameter;
            //此处的 deNormalized 用于slider显示值
        }
        if self.shape == "square" {
            let widgetSize = getRecSize(widthFactor: self.widthFactor, heightFactor: self.heightFactor)
            labelInsetLimit = max(0, min(widgetSize.width, widgetSize.height)) / 5
            autoDockOriginalBoundsSize = widgetSize
            sizingConstraints.append(contentsOf: [
                self.widthAnchor.constraint(equalToConstant: widgetSize.width),
                self.heightAnchor.constraint(equalToConstant: widgetSize.height),])
            self.denormalizedWidthFactor = widgetSize.width/baselineWidth;
            self.denormalizedHeightFactor = widgetSize.height/baselineHeight;
        }
        if self.shape == "largeSquare" { // override all shape strings
            let widgetSize = getLargeRecSize(widthFactor: self.widthFactor, heightFactor: self.heightFactor)
            labelInsetLimit = max(0, min(widgetSize.width, widgetSize.height)) / 5
            sizingConstraints.append(contentsOf: [
                self.widthAnchor.constraint(equalToConstant:widgetSize.width),
                self.heightAnchor.constraint(equalToConstant:widgetSize.height),])
            autoDockOriginalBoundsSize = widgetSize
            self.denormalizedWidthFactor = widgetSize.width/baselineWidthLargeSquare;
            self.denormalizedHeightFactor = widgetSize.height/baselineHeightLargeSquare;
        }
        
        appliedFixedFolderLabelInsets = usesFixedFolderLabelInsets
        if appliedFixedFolderLabelInsets { labelInsetLimit = .greatestFiniteMagnitude }
        let horizontalInset = min(self.shape == "round" ? 13 : 10, labelInsetLimit)
        let verticalInset = min(8, labelInsetLimit)
        sizingConstraints.append(contentsOf: self.shape == "round" ? [
            labelStackView.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: horizontalInset), // set up label size contrain within UIView
            labelStackView.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -horizontalInset),
            labelStackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            labelStackView.centerYAnchor.constraint(equalTo: centerYAnchor),]
            : [
            labelStackView.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: horizontalInset), // set up label size contrain within UIView
            labelStackView.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -horizontalInset),
            labelStackView.topAnchor.constraint(greaterThanOrEqualTo: self.topAnchor, constant: verticalInset), // set up label size contrain within UIView
            labelStackView.bottomAnchor.constraint(lessThanOrEqualTo: self.bottomAnchor, constant: -verticalInset),
            labelStackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            labelStackView.centerYAnchor.constraint(equalTo: centerYAnchor),])
        
        NSLayoutConstraint.activate(sizingConstraints)

        if self.shape != "round"{
            self.setSquareWidgetCornerRadius()
        }
    }
    
    private func automaticSquareButtonCornerRadius(for size: CGSize) -> CGFloat {
        let shortSideLen = min(size.width, size.height)
        let longSideLen = max(size.width, size.height)
        let aspectRatio = longSideLen / max(shortSideLen, 1)
        let aspectProgress = min(max((aspectRatio - 1) / 1.6, 0), 1)
        let radiusRatio = 0.34 - aspectProgress * 0.08
        let minRadius: CGFloat = min((PublicUtils.isFoldableRAMCached || !PublicUtils.isIPhone) ? 0 : 16, shortSideLen/2)
        let maxRadius: CGFloat = 30
        return min(max(shortSideLen * radiusRatio, minRadius), maxRadius)
    }
    
    private func setSquareWidgetCornerRadius(){
        let boundsSize = self.layer.bounds.size
        let shortSideLen = min(boundsSize.width, boundsSize.height)
        
        if self.widgetType == .button, self.shape == "square" {
            self.layer.cornerRadius = automaticSquareButtonCornerRadius(for: boundsSize)
        } else {
            self.layer.cornerRadius = shortSideLen/2 < 16 ? shortSideLen/3.2 : 16
        }

        if #available(iOS 13.0, *) {
            self.layer.cornerCurve = .continuous
        }
    }
    
    func containsNonLatin(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if !(0x0000...0x024F).contains(scalar.value) {
                return true
            }
        }
        return false
    }

    private func cleanedCmdStringLabelText() -> String {
        let trimmedCmdString = cmdString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmdString.isEmpty else { return "" }

        guard trimmedCmdString.contains("-") else {
            let cmdText = trimmedCmdString
            return cmdText.hasSuffix("+") ? String(cmdText.dropLast()) : cmdText
        }

        let parts = trimmedCmdString
            .split(separator: "-")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .compactMap { part -> String? in
                guard !part.isEmpty else { return nil }

                let uppercasedPart = part.uppercased()
                if part.contains("+") || uppercasedPart.hasSuffix("MS") {
                    return nil
                }

                let cleanedPart = part.replacingOccurrences(
                    of: #"\.\d+"#,
                    with: "",
                    options: .regularExpression
                )
                return cleanedPart.isEmpty ? nil : cleanedPart
            }

        let cmdText = parts.joined(separator: "-")
        return cmdText.hasSuffix("+") ? String(cmdText.dropLast()) : cmdText
    }
    
    @objc func reverseColorPhase(reversed: Bool){
        backgroundAlpha = reversed ? (originalBackgroundAlpha.sign == .minus ? 0.5 : -0.5) : originalBackgroundAlpha
        self.tweakAlpha(tweakBorderAlpha: true, tweakLabelAlpha: false)
        labelAlpha = reversed ? (originalBackgroundAlpha.sign == .minus ? 0.5 : -0.9) : originalLabelAlpha
        self.setupAtrributedText()
    }
    
    @objc func setupAtrributedText(){
        refreshFolderLabelInsets()
        setupLabelFonts()
        
        var text = self.widgetLabel.contains("#") ? "\(self.widgetLabel.split(separator: "#").first ?? "")" : LocalizationHelper.localizedString(forKey: self.widgetLabel)
        let isPartOfWidgetKeyboard = OnScreenWidgetView.mapping[self.parentSequence]?.widgetLabel == "=widgetKeyboard"
        text = isPartOfWidgetKeyboard ? localizedKeyLabel(text) : text

        if !OnScreenWidgetView.editMode, self.widgetType == .touchPad, !self.hasTemporaryLabel {
            text = ""
        }
        
        if self.hasNonEditableLabel {
            
#if !os(tvOS)
            switch cmdString {
            case "GAMEPADOVERLAY":
                self.nonEditableWidgetLabel =  OnScreenWidgetView.gamepadOverlayFLag ? "=GamepadOverlayOn".localized : "=GamepadOverlayOff".localized
            case "HOSTFILECOPY":
                self.nonEditableWidgetLabel = (FoundationClipboardUI.fileSyncEnabled ? "=DisableHostFileCopy" : "=EnableHostFileCopy").localized
            case "DISABLETOUCH":
                if let vc = StreamFrameViewController.sharedInstance() {
                    self.nonEditableWidgetLabel = vc.touchDisabled ? "=EnableTouch".localized : "=DisableTouch".localized
                }
                else {self.nonEditableWidgetLabel = "=DisableTouch".localized}
            case "NOSINGLETOUCH":
                if let vc = StreamFrameViewController.sharedInstance() {
                    self.nonEditableWidgetLabel = vc.singleTouchDisabled ? "=EnableSingleTouch".localized : "=DisableSingleTouch".localized
                }
                else {self.nonEditableWidgetLabel = "=DisableSingleTouch".localized}
            case "DISABLETILT":
                self.nonEditableWidgetLabel = "=disableTilt".localized
                if let pencilHandler = PencilHandler.shared {
                    self.nonEditableWidgetLabel = pencilHandler.disableTilt ? "=enableTilt".localized : "=disableTilt".localized
                }
                else {self.nonEditableWidgetLabel = "=disableTilt".localized}
            default:
                nonEditableWidgetLabel = ""
            }
#endif

            text = self.nonEditableWidgetLabel
        }
        
        if self.isDisplacementBasedStickPad || usesStyledDirectionPad {
            text = ""
        }
                
        let attr = NSAttributedString(
            string: (self.isFolder && self.folded) ? "[\(text)]" : (self.isFolder ? " 🟡 \(text)" : "\(text)"),
            attributes: [
                .foregroundColor: visibilityHelperLabelColor,     // 填充色
                .strokeColor: visibilityHelperStrokeColor,          // 描边色
                .strokeWidth: visibilityHelperMaterial != nil ? 0 : (widgetType == .touchPad ? 7 : (containsNonLatin(text) ? -1 : -4))                   // 负值 = 同时填充
            ]
        )
        label.attributedText = attr
        label.textAlignment = .center
        label.baselineAdjustment = .alignCenters
        setupCmdLabel()
    }
    
    @objc func setupCmdLabel() {
        setupLabelFonts()
        guard canShowCmdLabel else {
            cmdLabel.isHidden = true
            return
        }
        guard showCmdStringLabel else {
            cmdLabel.isHidden = true
            return
        }
        let cmdText = cleanedCmdStringLabelText()
        let labelText = label.text ?? label.attributedText?.string ?? ""
        let duplicatesLabelText = cmdText.uppercased() == labelText.uppercased()

        let cmdAttr = NSAttributedString(
            string: cmdText,
            attributes: [
                .foregroundColor: visibilityHelperLabelColor,
                .strokeColor: visibilityHelperStrokeColor,
                .strokeWidth: visibilityHelperMaterial != nil ? 0 : (widgetType == .touchPad ? 7 : (containsNonLatin(cmdText) ? -1 : -4))
            ]
        )
        cmdLabel.attributedText = cmdAttr
        cmdLabel.textAlignment = .center
        cmdLabel.baselineAdjustment = .alignCenters
        cmdLabel.isHidden = cmdText.isEmpty || duplicatesLabelText
    }

    private var canShowCmdLabel: Bool {
        !self.hasNonEditableLabel
        && self.widgetType == .button
        && self.functionalButtonString.isEmpty
        && !self.isFolder
    }

    private func setupLabelFonts() {
        let baseFontSize: CGFloat
        let usesCompactCmdLabelLayout = PublicUtils.isIPhone && showCmdStringLabel && canShowCmdLabel
        if usesCompactCmdLabelLayout {
            baseFontSize = self.shape == "round" ? 17 : 15
        } else {
            baseFontSize = self.shape == "round" ? 22 : 19
        }

        let baseFont = UIFont.systemFont(ofSize: baseFontSize,
                                        weight: visibilityHelperMaterial != nil ? .medium : .bold)
        if #available(iOS 13.0, *) {
            if let desc = baseFont.fontDescriptor.withDesign(.rounded) {
                label.font = UIFont(descriptor: desc, size: 0)
            } else {
                label.font = baseFont
            }
        } else {
            label.font = baseFont
        }

        let cmdLabelFontSize: CGFloat = PublicUtils.isIPhone ? 8 : 12
        if #available(iOS 13.0, tvOS 13.0, *) {
            cmdLabel.font = UIFont.monospacedSystemFont(ofSize: cmdLabelFontSize, weight: .medium)
        } else {
            cmdLabel.font = UIFont.systemFont(ofSize: cmdLabelFontSize, weight: .medium)
        }

        label.minimumScaleFactor = usesCompactCmdLabelLayout ? 0.1 : 0.1
        cmdLabel.minimumScaleFactor = PublicUtils.isIPhone ? 0.6 : 0.6
    }
    
    private func setupView() {
        // label.text = self.widgetLabel
        // label.font = UIFont.boldSystemFont(ofSize: 19)
        // label.font = UIFont.systemFont(ofSize: 19, weight: .medium, design: .rounded)
        
        setupLabelFonts()
        
        label.translatesAutoresizingMaskIntoConstraints = false
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.1  // Adjust the scale factor as needed
        label.textAlignment = .center

        cmdLabel.translatesAutoresizingMaskIntoConstraints = false
        cmdLabel.adjustsFontSizeToFitWidth = true
        cmdLabel.textAlignment = .center
        cmdLabel.numberOfLines = 1

        labelStackView.translatesAutoresizingMaskIntoConstraints = false
        labelStackView.axis = .vertical
        labelStackView.alignment = .fill
        labelStackView.distribution = .fill
        labelStackView.spacing = 1
        labelStackView.isUserInteractionEnabled = false
        labelStackView.addArrangedSubview(label)
        labelStackView.addArrangedSubview(cmdLabel)

        // label.textColor = UIColor(white: 1.0, alpha: labelAlpha)
        // label.shadowColor = .black
        // label.shadowOffset = CGSize(width: 0, height: 0)
        
        self.setupAtrributedText()
                
        label.translatesAutoresizingMaskIntoConstraints = false // enable auto alignment for the label
        label.isHidden = shouldHideStandardLabel()
        
        self.translatesAutoresizingMaskIntoConstraints = true // this is mandatory to prevent unexpected key view location change
        
        self.layer.borderWidth = self.borderWidth
        
        self.tweakAlpha(tweakBorderAlpha: false, tweakLabelAlpha: false)
        
        if self.shape == "default" || self.shape.isEmpty {
            if CommandManager.oscButtonMappings.keys.contains(self.buttonString) && !CommandManager.oscRectangleButtonCmds.contains(self.buttonString){ //make oscButtons round
                self.shape = "round"
            }
            else {
                self.shape = "square"
            }
        }
        
        if self.widgetType == WidgetTypeEnum.touchPad {
            self.shape = "largeSquare" // override shape from user input
            // if(self.borderWidth < 1) {self.layer.borderWidth = 1}
            // else {self.layer.borderWidth = self.borderWidth}
            self.layer.borderWidth = self.borderWidth
            if OnScreenWidgetView.editMode { //display label in edit mode to make the pad more visible
                // label.text = self.widgetLabel
                if CommandManager.stickWheels.contains(self.touchPadString) {label.isHidden = true}
            }
            else{
                label.isHidden = !self.hasTemporaryLabel
            }
        }
                
        if !self.functionalButtonString.isEmpty{
            self.layer.borderWidth = self.borderWidth
        }
        
        if self.shape == "round" {
            //setup round buttons
            self.layer.cornerRadius = self.frame.width/2
            label.minimumScaleFactor = 0.15  // Adjust the scale factor for oscButtons
        }
        if self.shape == "square" || self.shape == "largeSquare" {
            self.setSquareWidgetCornerRadius()
        }
        
        
        // self.layer.shadowColor = UIColor.clear.cgColor
        // self.layer.shadowRadius = 8
        // self.layer.shadowOpacity = 0.5
        
        if labelStackView.superview !== visibilityHelperLabelContainer {
            visibilityHelperLabelContainer.addSubview(labelStackView)
        }
        _ = installCustomContentIfNeeded()
        
        if(OnScreenWidgetView.editMode) {self.changeAndActivateContraints()}
        
        center = storedCenter //anchor the center while resizing self
        
        if !isUpdatingViewportGeometry { hideAllHighlightLayersOfAllWidgets(selfIncluded: false) }
        if widgetType == WidgetTypeEnum.button {setupButtonDownVisualEffectLayer()}
        if CommandManager.directionPads.contains(touchPadString) {setupLrudDirectionIndicatorlayers()}
        if CommandManager.stickTouchPads.contains(touchPadString) {setupL3R3Indicator()}
        if CommandManager.verticalTouchPads.contains(touchPadString) {setupL3R3Indicator()}
        if CommandManager.mousePadWithButtonActions.contains(self.touchPadString) {setupL3R3Indicator()}
        if self.isStickWheel {
            self.setupStickWheelLayers()
        }
        if self.isDisplacementBasedStickPad{
            self.showStickIndicator()
            self.updateStickIndicator()
        }
        if self.isDirectionPad {
            self.setupLrudDirectionIndicatorlayers()
        }
        if self.isFolder {
            QUICK_TAP_TIME_INTERVAL = 0.15
        }
    }

    @objc func shouldHideStandardLabel() -> Bool {
        false
    }

    @discardableResult
    @objc func installCustomContentIfNeeded() -> Bool {
        false
    }

    @objc func handleQuickDoubleTapAction() -> Bool {
        false
    }
    
    @objc var hasTrackPoint: Bool = false
    @objc static var trackPointEnabled: Bool = false
    private var trackPointMapping: [UITouch:CAShapeLayer] = [:]
    private var trackPointPool:Set<CAShapeLayer> = Set()

    // MARK: - Touchpoint tracking (independent of gesture handling)

    private func clearTouchTrackpoints() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for point in trackPointPool { point.isHidden = true }
        trackPointMapping.removeAll()
        CATransaction.commit()
    }

    private func synchronizeTouchTrackpoints(_ touches: Set<UITouch>, with event: UIEvent?, ending: Bool) {
        guard hasTrackPoint, Self.trackPointEnabled else {
            clearTouchTrackpoints()
            return
        }
        // Native gestures can take over after the first finger. Reconcile the
        // complete event, including stationary fingers, rather than a business counter.
        let candidates = event?.allTouches != nil
            ? UITouchUtil.touches(in: self, from: event)
            : Set(trackPointMapping.keys).union(touches)
        let active = candidates.filter { touch in
            touch.phase != .ended && touch.phase != .cancelled && !(ending && touches.contains(touch))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for touch in Array(trackPointMapping.keys) where !active.contains(touch) {
            trackPointMapping.removeValue(forKey: touch)?.isHidden = true
        }
        for touch in active {
            let point: CAShapeLayer
            if let existing = trackPointMapping[touch] {
                point = existing
            } else {
                point = trackPointPool.first { !trackPointMapping.values.contains($0) }
                    ?? GraphicUtils.makeTouchTrackpoint(in: self)
                trackPointPool.insert(point)
                trackPointMapping[touch] = point
            }
            point.position = touch.location(in: self)
            point.isHidden = false
        }
        CATransaction.commit()
    }

    // MARK: - END Touchpoint tracking

    /// stickWheel
    private func
    setupStickWheelLayers(){
        
        let diameter = self.getDiameter(lengthFactor: self.componentSizeFactor)
        self.denormalizedComponentSizeFactor = diameter/baselineDiameter

        // let tintColor = UIColor(red: 0.5, green: 0.5, blue: 1.0, alpha: 1)
        let tintColor = UIColor(
            red: 0x48 / 255.0,
            green: 0xF5 / 255.0,
            blue: 0xFF / 255.0,
            alpha: componentAlpha
        )

        let axisdiameter = self.getDiameter(lengthFactor: UIDevice.current.userInterfaceIdiom == .phone ? 0.35 : 0.5)
        let axisSize = CGSize(width: axisdiameter, height: axisdiameter)
        self.stickWheelAxis.removeFromSuperlayer()
        self.stickWheelAxis = GraphicUtils.makeSVGLayer(from: "StickWheelAxis", in: self.layer, targetSize: axisSize)
        self.layer.insertSublayer(self.stickWheelAxis, at: 0)
        // GraphicUtils.changeColor(layer: self.stickWheelAxis, color: .white.withAlphaComponent(1))
        self.stickWheelAxis.isHidden = false

        self.stickWheelLayer.removeFromSuperlayer()
        self.stickWheelLayer = GraphicUtils.makeSVGLayer(from: "StickWheel", in: self.layer, targetSize: CGSize(width: diameter, height: diameter))
        self.layer.insertSublayer(self.stickWheelLayer, at: 0)
        GraphicUtils.changeColor(layer: self.stickWheelLayer, color: tintColor)
        self.stickWheelLayer.setAffineTransform(.identity)
        self.stickWheelLayer.isHidden = !OnScreenWidgetView.editMode
        
        
        let smallWheelSize = CGSize(width: diameter*0.56766, height: diameter*0.56766)
        self.stickWheelLayerSmall.removeFromSuperlayer()
        self.stickWheelLayerSmall = GraphicUtils.makeSVGLayer(from: "StickWheelSmall", in: self.layer, targetSize: smallWheelSize)
        self.layer.insertSublayer(self.stickWheelLayerSmall, below: stickWheelLayer)
        GraphicUtils.changeColor(layer: self.stickWheelLayerSmall, color: tintColor)
        self.stickWheelLayerSmall.setAffineTransform(.identity)
        self.stickWheelLayerSmall.isHidden = !OnScreenWidgetView.editMode
        
    }
    
    private func setHiddenForStickWheelLayer(hidden:Bool){
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.stickWheelLayer.isHidden = hidden;
        self.stickWheelLayerSmall.isHidden = hidden;
        CATransaction.commit()
    }
    
    private func handleStickWheelMove(touch:UITouch){
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        let isInWalkMode = hypot(stickOffsetVector.dx, stickOffsetVector.dy) < dWheelWalkModeThreshold
        
        let angle = atan2(offsetY, offsetX) + .pi/2
        let transform = CGAffineTransform(rotationAngle: angle)
        if isInWalkMode {
            self.stickWheelLayerSmall.setAffineTransform(transform)
        }
        else {
            self.stickWheelLayer.setAffineTransform(transform)
        }
        
        if touch.phase == .began {
            self.stickWheelLayer.isHidden = isInWalkMode
            self.stickWheelLayerSmall.isHidden = !isInWalkMode
        }
        else if self.stickWheelLayer.isHidden != isInWalkMode {
            self.stickWheelLayer.isHidden = isInWalkMode
            self.stickWheelLayerSmall.isHidden = !isInWalkMode
        }
        
        CATransaction.commit()
        
        switch self.touchPadString {
        case "LSWHEEL":
            DispatchQueue.global(qos: .userInteractive).async {
                self.weightedDeltaX = 1
                self.sendLeftStickTouchPadEvent(weightedTouchX: self.offsetX * self.sensitivityFactorX, weightedTouchY: self.offsetY * self.sensitivityFactorY, circulate: true)
            }
        case "RSWHEEL":
            DispatchQueue.global(qos: .userInteractive).async {
                self.weightedDeltaX = 1
                self.sendRightStickTouchPadEvent(weightedTouchX: self.offsetX * self.sensitivityFactorX, weightedTouchY: self.offsetY * self.sensitivityFactorY, circulate: true)
            }
        default:
            break
        }
    }
    
    
    //=====LRUD(left right up & down buttons) touchPad touch =========================================
    
    private func showLrudBall(at point: CGPoint) {
        // Create a circular path using UIBezierPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        anchorBall.position = point
        anchorBall.isHidden = false;
        
        CATransaction.commit()
    }
    
    private func setupLrudBall() {
        // Create a circular path using UIBezierPath
        let path = UIBezierPath(arcCenter: CGPoint.zero, radius: 10*min(highlightSizeFactor,1.0), startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        
        // Create a CAShapeLayer
        anchorBall.path = path.cgPath  // Assign the circular path to the shape layer
        if anchorBall.superlayer == nil {
            self.layer.addSublayer(anchorBall)
        }
        
        anchorBall.position = CGPoint(x: self.bounds.width/2, y: self.bounds.height/2,)

        // Set the stroke color and width (border of the circle)
        anchorBall.strokeColor = stickThumbColor
        anchorBall.lineWidth = 0
        anchorBall.shadowOffset = CGSize(width: 0.5, height: 0.5)
        anchorBall.shadowRadius = 0;
        anchorBall.shadowOpacity = 0.8
        anchorBall.name = "lrudBall"
        if !OnScreenWidgetView.isTweakingHighlight {anchorBall.isHidden = true}
        
        // Set the fill color (inside of the circle)
        anchorBall.fillColor = stickThumbColor  // Light fill with some transparency
    }
    
    private func setupLrudDirectionLayer(directionLayer:CAShapeLayer) {
        // Preserve the legacy visibility transitions used for haptics while the
        // selected skin supplies the visible direction feedback.
        directionLayer.opacity = usesStyledDirectionPad ? 0 : 1
        GamingWidget.configureHighlightGridLayer(directionLayer, highlightSizeFactor: highlightSizeFactor,
            center: CGPoint(x: bounds.width / 2, y: bounds.height / 2), color: standardHighlightColor)
        if directionLayer.superlayer == nil {
            self.layer.insertSublayer(directionLayer, below: anchorBall)
        }
    }
    
    private func showLrudDirectionIndicator(with indicatorLayer:CAShapeLayer){
        // show the indicator based on the touchBeganLocation
        indicatorLayer.position = touchPointAnchored ? touchBeganLocation : CGPoint(x: self.bounds.midX, y: self.bounds.midY)

        if indicatorLayer.isHidden {
            indicatorLayer.isHidden = false
            if vibrationOn {
                performVibrationFeedback()
            }
        }
    }

    private var previousWalkMode:Bool = false
    private var previousSprintMode:Bool = false
    private func handleLrudTouchMove(){
        if touchPointAnchored, !firstTouchMoved {
            if usesStyledDirectionPad { showDirectionPadStyle() }
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        if self.hasWalkSprintKeys {
            let dist = hypot(self.offsetX, self.offsetY)
            let isInWalkMode = dist < self.walkKeyThreshold * keyboardDpadThresholdRef * 0.5
            let isInSprintMode = dist > self.sprintKeyThreshold * keyboardDpadThresholdRef * 0.5
            
            if (isInSprintMode != previousSprintMode || directionPadTouchBegan)
                , self.comboButtonStrings.count>0 {
                switch sprintKeyActionType {
                case .hold:
                    if isInSprintMode {sendComboButtonsDownEvent(comboStrings: [comboButtonStrings[0]])}
                    else {sendComboButtonsUpEvent(comboStrings: [comboButtonStrings[0]])}
                case .toggle :
                    if directionPadTouchBegan {break}
                    sendComboButtonsDownEvent(comboStrings: [comboButtonStrings[0]])
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.025) {
                        self.sendComboButtonsUpEvent(comboStrings: [self.comboButtonStrings[0]])
                    }
                }
                self.sprintSign.isHidden = usesStyledDirectionPad || !isInSprintMode
                if !directionPadTouchBegan, isInSprintMode, vibrationOn {
                    performVibrationFeedback()
                }
            }
            
            if (isInWalkMode != previousWalkMode || directionPadTouchBegan)
                , self.comboButtonStrings.count>1 {
                switch walkKeyActionType {
                case .hold:
                    if isInWalkMode {sendComboButtonsDownEvent(comboStrings: [comboButtonStrings[1]])}
                    else {sendComboButtonsUpEvent(comboStrings: [comboButtonStrings[1]])}
                case .toggle :
                    if directionPadTouchBegan {break}
                    sendComboButtonsDownEvent(comboStrings: [comboButtonStrings[1]])
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.025) {
                        self.sendComboButtonsUpEvent(comboStrings: [self.comboButtonStrings[1]])
                    }
                }
                self.walkSign.isHidden = usesStyledDirectionPad || !isInWalkMode
                if !directionPadTouchBegan, isInWalkMode, vibrationOn {
                    performVibrationFeedback()
                }
            }
            
            previousWalkMode = isInWalkMode
            previousSprintMode = isInSprintMode
        }
        
        
        let radians  = atan2(-offsetY,offsetX)
        let degrees = radians * 180 / .pi
        
        let nearZeroPoint = sensitivityFactorX == 0 || sensitivityFactorY == 0 ? false : abs(offsetX) < 16/sensitivityFactorX && abs(offsetY) < 16/sensitivityFactorY
        // NSLog("deltaX: %f, detalY: %f", deltaX, deltaY)
        
        self.stickWheelAxis.isHidden = usesStyledDirectionPad
        
        var pressedButtonMask = 0;
        if abs(degrees) < triggeringAngle {
            // NSLog("button pressed: right")
            pressedButtonMask = pressedButtonMask | Direction.right.rawValue
        }
        if 180.0 - abs(degrees) < triggeringAngle {
            // NSLog("button pressed: left")
            pressedButtonMask = pressedButtonMask | Direction.left.rawValue
        }
        if abs(90.0 - degrees) < triggeringAngle {
            // NSLog("button pressed: up")
            pressedButtonMask = pressedButtonMask | Direction.up.rawValue
        }
        if abs(-90.0 - degrees) < triggeringAngle {
            // NSLog("button pressed: down")
            pressedButtonMask = pressedButtonMask | Direction.down.rawValue
        }
        if nearZeroPoint {pressedButtonMask = 0}
        
        if pressedButtonMask != previousButtonMask || directionPadTouchBegan {
            directionPadTouchBegan = false
            if(pressedButtonMask & Direction.up.rawValue == Direction.up.rawValue) {
                showLrudDirectionIndicator(with: upIndicator)
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["W"]!,Int8(KEY_ACTION_DOWN), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["UP_ARROW"]!,Int8(KEY_ACTION_DOWN), 0)
                case "DPAD": self.onScreenControls?.pressDownControllerButton(UP_FLAG)
                default: break
                }
            }
            else{
                self.upIndicator.isHidden = true
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["W"]!,Int8(KEY_ACTION_UP), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["UP_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                case "DPAD": self.onScreenControls?.releaseControllerButton(UP_FLAG)
                default: break
                }
            }
            if(pressedButtonMask & Direction.down.rawValue == Direction.down.rawValue){
                showLrudDirectionIndicator(with: downIndicator)
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["S"]!,Int8(KEY_ACTION_DOWN), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["DOWN_ARROW"]!,Int8(KEY_ACTION_DOWN), 0)
                case "DPAD": self.onScreenControls?.pressDownControllerButton(DOWN_FLAG)
                default: break
                }
            }
            else{
                self.downIndicator.isHidden = true
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["S"]!,Int8(KEY_ACTION_UP), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["DOWN_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                case "DPAD": self.onScreenControls?.releaseControllerButton(DOWN_FLAG)
                default: break
                }
            }
            if(pressedButtonMask & Direction.left.rawValue == Direction.left.rawValue){
                showLrudDirectionIndicator(with: leftIndicator)
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["A"]!,Int8(KEY_ACTION_DOWN), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["LEFT_ARROW"]!,Int8(KEY_ACTION_DOWN), 0)
                case "DPAD": self.onScreenControls?.pressDownControllerButton(LEFT_FLAG)
                default: break
                }
            }
            else{
                self.leftIndicator.isHidden = true
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["A"]!,Int8(KEY_ACTION_UP), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["LEFT_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                case "DPAD": self.onScreenControls?.releaseControllerButton(LEFT_FLAG)
                default: break
                }
            }
            if(pressedButtonMask & Direction.right.rawValue == Direction.right.rawValue){
                showLrudDirectionIndicator(with: rightIndicator)
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["D"]!,Int8(KEY_ACTION_DOWN), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["RIGHT_ARROW"]!,Int8(KEY_ACTION_DOWN), 0)
                case "DPAD": self.onScreenControls?.pressDownControllerButton(RIGHT_FLAG)
                default: break
                }
            }
            else{
                self.rightIndicator.isHidden = true
                switch touchPadString {
                case "WASDPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["D"]!,Int8(KEY_ACTION_UP), 0)
                case "ARROWPAD": LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["RIGHT_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                case "DPAD": self.onScreenControls?.releaseControllerButton(RIGHT_FLAG)
                default: break
                }
            }
        }
        
        previousButtonMask = pressedButtonMask
        if usesStyledDirectionPad { showDirectionPadStyle() }
        
        CATransaction.commit()
    }
    //================================================================================================
    
    
    //===== MOUSEPAD related methods=============================================================
    private func sendLongMouseLeftButtonClickEvent(onboardingSession: UInt64?) {
        DispatchQueue.global(qos: .userInteractive).async {
            guard self.withMousepadOnboardingSession(onboardingSession, perform: {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
            }) else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + self.QUICK_TAP_TIME_INTERVAL) {
                var dragging = false
                guard self.withMousepadOnboardingSession(onboardingSession, perform: {
                    dragging = self.quickDoubleTapDetected
                    if !dragging {
                        LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
                    }
                    // Otherwise retain the native button-down state for double-tap dragging.
                }) else { return }
                if let onboardingSession {
                    let detected = dragging
                    DispatchQueue.main.async {
                        guard self.mousepadOnboardingSession() == onboardingSession else { return }
                        Self.onboardingProbe?.onboardingMousepadDragEvaluated(in: self, quickDoubleTapDetected: detected)
                    }
                }
            }
        }
    }

    private func sendShortMouseLeftButtonClickEvent(onboardingSession: UInt64?) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            guard self.withMousepadOnboardingSession(onboardingSession, perform: {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
            }) else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                self.withMousepadOnboardingSession(onboardingSession) {
                    LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
                }
            }
        }
    }

    private func sendMouseRightButtonClickEvent() {
        if let onboardingSession = mousepadOnboardingSession() {
            // Practice reports the detected gesture without opening a remote context menu.
            DispatchQueue.main.async {
                guard self.mousepadOnboardingSession() == onboardingSession else { return }
                Self.onboardingProbe?.onboardingMousepadRightClick(in: self)
            }
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_RIGHT)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                // Always balance a sent press, even if practice starts meanwhile.
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_RIGHT)
            }
        }
    }

    //mousepad-trackball behavior========================================================
    private func startTrackballMomentum() {
        // stopTrackballMomentum()
        
        if self.inertialScroller.handler == nil {
            self.inertialScroller.handler = {
                LiSendMouseMoveEvent(
                    Int16(self.inertialScroller.vector.dx*1.7),
                    Int16(self.inertialScroller.vector.dy*1.7)
                )
            }
        }
        
        self.inertialScroller.timer?.restart()
    }
    
    private func stopTrackballMomentum() {
        self.inertialScroller.timer?.pause()
    }
    
    
    //==== Button actions =============================================
    
    //==== Button widget tap down=============================================
    private func handleTapDownOrSlidein() {
        if self.isHidden {return}
        if autoTapInterval < OnScreenWidgetView.MinAutotapInterval {
            handleButtonDown()
        }
        else{
            self.autoTapCount = 0
            self.autoTapTimer?.restart()
        }
    }
    
    private func handleFingerUpOrSlideout(leaveNonSkillButtonAlone: Bool = false, event: UIEvent? = nil) {
        if self.isHidden {return}
        if autoTapInterval < OnScreenWidgetView.MinAutotapInterval {
            handleButtonUp(leaveNonSkillButtonAlone:leaveNonSkillButtonAlone, event:event)
        }
        else{
            self.autoTapTimer?.pause()
            self.handleButtonUp(leaveNonSkillButtonAlone: leaveNonSkillButtonAlone)
        }
    }
    
    private func handleButtonDown() {
        if !self.isUserInteractionEnabled {return}
        if Self.onboardingProbe?.allowsOnboardingButtonAction(in: self, isPress: true) == false {
            buttonDownVisualEffect()
            return
        }

        if !OnScreenWidgetView.editMode, !self.functionalButtonString.isEmpty {self.handleFunctionalButtonDown()}
                        
        if !OnScreenWidgetView.editMode {self.sendComboButtonsDownEvent(comboStrings: self.comboButtonStrings)}
        
        if !OnScreenWidgetView.editMode, !self.motionControlButtonString.isEmpty {self.handleMotionControlButtonDown()}
        
        self.buttonDownVisualEffect()
        
        if vibrationOn {
            performVibrationFeedback()
        }
    }
    
    // MARK: - Virtual keyboard and numpad key feedback helper

    private var virtualKeyboardFeedbackBubble: UIView?
    private var virtualKeyboardFeedbackOriginalZ: CGFloat?

    private func removeVirtualKeyboardKeyFeedback() {
        virtualKeyboardFeedbackBubble?.removeFromSuperview()
        virtualKeyboardFeedbackBubble = nil
        if let originalZ = virtualKeyboardFeedbackOriginalZ {
            layer.zPosition = originalZ
            virtualKeyboardFeedbackOriginalZ = nil
        }
    }

    // Called by StreamView only after the complete hierarchy has been loaded.
    @objc static func refreshLoadedWidgetBubbleFeedbackEligibility() {
        for widget in mapping.values { widget.refreshBubbleFeedbackEligibility() }
    }

    private func refreshBubbleFeedbackEligibility() {
        guard widgetType == .button, !isFolder, buttonMode != .tapToToggle,
              pressCmdString != "SPACE", pressCmdString != "BACKSPACE" else {
            hasBubbleFeedback = false
            removeVirtualKeyboardKeyFeedback()
            return
        }
        let parents = Self.getParentFolders(of: self)
        let inNumpad = parents.contains { $0.isFolder && $0.widgetLabel == "=numpad" }
        let excludedNumpadKey = inNumpad &&
            ["ADD", "ENTER", "NUMPAD0", "NUMPADADDMAC", "ENTERMAC", "NUMPAD0MAC"].contains(pressCmdString)
        hasBubbleFeedback = !excludedNumpadKey && (inNumpad || parents.contains {
            $0.isFolder && $0.widgetLabel == "=widgetKeyboard"
        })
        if !hasBubbleFeedback { removeVirtualKeyboardKeyFeedback() }
    }

    private var hasBubbleFeedback = false

    private func updateVirtualKeyboardKeyFeedback(pressed: Bool) {
        guard hasBubbleFeedback, !Self.editMode, Self.buttonVisualFeedbackEnabled else { return }
        if !pressed {
            guard let bubble = virtualKeyboardFeedbackBubble else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.072)) {
                guard self.virtualKeyboardFeedbackBubble === bubble else { return }
                self.removeVirtualKeyboardKeyFeedback()
            }
            return
        }
        guard let superview = superview, bounds.width > 0, bounds.height > 0,
              virtualKeyboardFeedbackBubble == nil else { return }

#if !os(tvOS)
        let enlargedPortraitFeedback = PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached &&
            window?.windowScene?.interfaceOrientation.isPortrait == true
#else
        let enlargedPortraitFeedback = false
#endif
        let bubbleScale: CGFloat = enlargedPortraitFeedback ? 1.3 : 1.2
        let bubble = UIView()
        bubble.overrideUserInterfaceStyle = .light
        bubble.isUserInteractionEnabled = false
        bubble.isAccessibilityElement = false
        layoutIfNeeded()
        let previewLabel = UILabel()
        previewLabel.isAccessibilityElement = false
        previewLabel.font = label.font
        previewLabel.attributedText = label.attributedText
        if label.attributedText == nil { previewLabel.text = label.text }
        previewLabel.textColor = label.textColor
        previewLabel.textAlignment = .center
        previewLabel.numberOfLines = label.numberOfLines
        previewLabel.adjustsFontSizeToFitWidth = label.adjustsFontSizeToFitWidth
        previewLabel.baselineAdjustment = label.baselineAdjustment
        previewLabel.lineBreakMode = label.lineBreakMode
        previewLabel.minimumScaleFactor = label.minimumScaleFactor
        if #available(iOS 17.0, tvOS 17.0, *) {
            previewLabel.preferredVibrancy = .automatic
        }
        previewLabel.textColor = .label
        if let text = previewLabel.attributedText {
            let attributed = NSMutableAttributedString(attributedString: text)
            attributed.addAttributes([.foregroundColor: UIColor.label, .strokeWidth: 0],
                                     range: NSRange(location: 0, length: attributed.length))
            previewLabel.attributedText = attributed
        }
        bubble.layer.cornerRadius = layer.cornerRadius * bubbleScale
        bubble.layer.cornerCurve = layer.cornerCurve
        bubble.layer.borderColor = layer.borderColor
        bubble.layer.borderWidth = layer.borderWidth
        bubble.clipsToBounds = true
        let bubbleSize = CGSize(width: bounds.width * bubbleScale, height: bounds.height * bubbleScale)
        var frame = CGRect(x: bounds.midX - bubbleSize.width / 2, y: bounds.minY - bubbleSize.height - 6,
                           width: bubbleSize.width, height: bubbleSize.height)
        if let window = window {
            var insets = window.safeAreaInsets
#if !os(tvOS)
            if PublicUtils.isIPhone, PublicUtils.isFoldableRAMCached,
               PublicUtils.hingeStatus == .closed, window.windowScene?.interfaceOrientation.isPortrait == true {
                insets.right = 0
            }
#endif
            let visible = convert(window.bounds.inset(by: insets), from: window)
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        bubble.frame = frame
        // Match the source label's layout box as well as its font: UILabel's
        // fitted point size depends on this width, not the whole key's bounds.
        previewLabel.bounds = label.bounds
        previewLabel.center = CGPoint(x: bubble.bounds.midX, y: bubble.bounds.midY)
        previewLabel.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin,
                                         .flexibleTopMargin, .flexibleBottomMargin]
        // Use the same light material and tint for every keyboard preview.
#if !os(tvOS)
        let blur = (visibilityHelperMaterial?.effect as? UIBlurEffect) ?? UIBlurEffect(style: .systemUltraThinMaterial)
        let vibrancy = visibilityHelperVibrancy?.effect ?? UIVibrancyEffect(blurEffect: blur, style: .label)
#else
        let blur = (visibilityHelperMaterial?.effect as? UIBlurEffect) ?? UIBlurEffect(style: .light)
        let vibrancy = visibilityHelperVibrancy?.effect ?? UIVibrancyEffect(blurEffect: blur)
#endif
        let material = UIVisualEffectView(effect: blur)
        material.frame = bubble.bounds
        material.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        material.isUserInteractionEnabled = false
        material.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.005)
        let foreground = UIVisualEffectView(effect: vibrancy)
        foreground.frame = material.bounds
        foreground.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        foreground.isUserInteractionEnabled = false
        material.contentView.addSubview(foreground)
        foreground.contentView.addSubview(previewLabel)
        bubble.addSubview(material)

        if let carrier = superview as? FoldedKeyboardCanvas, let canvas = carrier.hostCanvas {
            // A key's zPosition cannot cross sibling scaling carriers. Present
            // feedback above them all without moving or raising any real button.
            // Convert the full basis, retaining the cluster's scale and rotation.
            let origin = convert(CGPoint.zero, to: canvas)
            let xAxis = convert(CGPoint(x: 1, y: 0), to: canvas)
            let yAxis = convert(CGPoint(x: 0, y: 1), to: canvas)
            bubble.transform = CGAffineTransform(a: xAxis.x - origin.x, b: xAxis.y - origin.y,
                                                c: yAxis.x - origin.x, d: yAxis.y - origin.y,
                                                tx: 0, ty: 0)
            bubble.center = convert(CGPoint(x: frame.midX, y: frame.midY), to: canvas)
            bubble.layer.zPosition = (canvas.layer.sublayers?.map(\.zPosition).max() ?? 0) + 1
            canvas.addSubview(bubble)
        } else {
            virtualKeyboardFeedbackOriginalZ = layer.zPosition
            // Raise only rendering; keep the existing sibling order for touch delivery.
            layer.zPosition = max(layer.zPosition, superview.layer.sublayers?.map(\.zPosition).max() ?? 0) + 1
            addSubview(bubble)
        }
        virtualKeyboardFeedbackBubble = bubble
    }

    // MARK: - END Virtual keyboard and numpad key feedback helper

    private func buttonDownVisualEffect(){
        logicallyDown = true
        if OnScreenWidgetView.buttonVisualFeedbackEnabled {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if widgetType == WidgetTypeEnum.button {buttonDownVisualEffectLayer.isHidden = false}
            CATransaction.commit()
        }
        updateVirtualKeyboardKeyFeedback(pressed: true)
    }
    
    private func buttonUpVisualEffect(){
        logicallyDown = false
        if OnScreenWidgetView.buttonVisualFeedbackEnabled {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if !OnScreenWidgetView.isTweakingHighlight {buttonDownVisualEffectLayer.isHidden = true}
            CATransaction.commit()
        }
        updateVirtualKeyboardKeyFeedback(pressed: false)
    }
    
    private func handleButtonUp(leaveNonSkillButtonAlone:Bool = false, event: UIEvent? = nil) {
        if !self.isUserInteractionEnabled {return}
        if Self.onboardingProbe?.allowsOnboardingButtonAction(in: self, isPress: false) == false {
            buttonUpVisualEffect()
            return
        }
        if !OnScreenWidgetView.editMode {
            let doubleTapButtonState = self.doubleTapButtonDown
            DispatchQueue.main.asyncAfter(deadline: .now() + (self.hasDisplacementBasedStickPad ? 0.02 : 0)) {
                if self.widgetType == .touchPad, self.hasUnifiedDoubleTapButton {
                    self.handleTouchpadDoubleTapButtonUpEvent(state: doubleTapButtonState)
                }
                else {
                    self.sendComboButtonsUpEvent(comboStrings: self.comboButtonStrings)
                    self.sendButtonActionsAfterRelease()
                }
            }
        }
        
        if !OnScreenWidgetView.editMode && !self.motionControlButtonString.isEmpty{
            self.handleMotionControlButtonUp()
        }
        
        self.buttonUpVisualEffect()

        if !OnScreenWidgetView.editMode && !self.functionalButtonString.isEmpty{
            // print("handleFingerUpOrSlideout leaveNonSkillButtonAlone, \(leaveNonSkillButtonAlone) \(CACurrentMediaTime())")
            if !leaveNonSkillButtonAlone {self.handleFunctionalButtonUp(event:event)}
        }
        
        // legacy keyboard button combo connected by "+"
        if !OnScreenWidgetView.editMode && self.pressCmdString.contains("+") && !self.pressCmdString.contains("-"){
            if buttonMode == .movable, firstTouchMoved {return}
            if leaveNonSkillButtonAlone {return}
            self.buttonDownVisualEffect()
            if var autoReleaseComboButtons = CommandManager.shared.extractAutoReleaseButtonStrings(from: self.pressCmdString) {
                autoReleaseComboButtons.removeAll{
                    Set(CommandManager.pencilProButtonCmds).contains($0)
                }
                CommandManager.shared.sendAutoReleaseComboCommand(cmdStrings: autoReleaseComboButtons, delay: 0.1) // send multi-key command
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.buttonUpVisualEffect()
            }
        }
    }
    
    
    @objc public func setupLrudDirectionIndicatorlayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // self.setupLrudBall()
        
        setupLrudDirectionLayer(directionLayer: upIndicator)
        let offset = upIndicator.borderWidth/(2*upIndicator.bounds.width)
        upIndicator.anchorPoint = CGPoint(x: 0.5, y: 1-offset)
        setupLrudDirectionLayer(directionLayer: downIndicator)
        downIndicator.anchorPoint = CGPoint(x: 0.5, y: 0+offset)
        setupLrudDirectionLayer(directionLayer: leftIndicator)
        leftIndicator.anchorPoint = CGPoint(x: 1-offset, y: 0.5)
        setupLrudDirectionLayer(directionLayer: rightIndicator)
        rightIndicator.anchorPoint = CGPoint(x: 0+offset, y: 0.5)
                
        if !OnScreenWidgetView.isTweakingHighlight {
            leftIndicator.isHidden = true
            rightIndicator.isHidden = true
            upIndicator.isHidden = true
            downIndicator.isHidden = true
        }
        
        if !usesStyledDirectionPad && (!touchPointAnchored || OnScreenWidgetView.editMode) {
            let axisdiameter = self.getDiameter(lengthFactor: UIDevice.current.userInterfaceIdiom == .phone ? 0.27 : 0.35)
            let axisSize = CGSize(width: axisdiameter, height: axisdiameter)
            self.stickWheelAxis.removeFromSuperlayer()
            self.stickWheelAxis = GraphicUtils.makeSVGLayer(from: "StickWheelAxis-0.75", in: self.layer, targetSize: axisSize)
            GraphicUtils.changeColor(layer: self.stickWheelAxis, color: UIColor(white: 1, alpha: 0.5))
            self.layer.addSublayer(self.stickWheelAxis)
            self.stickWheelAxis.isHidden = false
        } else {
            self.stickWheelAxis.isHidden = true
        }
        
        self.sprintSign.removeFromSuperlayer()
        self.sprintSign = GraphicUtils.makeSVGLayer(from: "sprintSign", in: self.upIndicator, at:CGPoint(x: 0.5+0.028, y: 0.5-0.22), targetSize: CGSize(width: 26*highlightSizeFactor, height: 26*highlightSizeFactor))
        GraphicUtils.changeColor(layer: self.sprintSign, color: standardHighlightColor)
        self.upIndicator.addSublayer(self.sprintSign)
        var frameInSelfLayer = self.upIndicator.convert(self.sprintSign.frame, to: self.layer)
        self.sprintSign.removeFromSuperlayer()
        self.layer.addSublayer(self.sprintSign)
        self.sprintSign.frame = frameInSelfLayer
        self.sprintSign.isHidden = usesStyledDirectionPad || !hasWalkSprintKeys || !OnScreenWidgetView.editMode
        
        self.walkSign.removeFromSuperlayer()
        self.walkSign = GraphicUtils.makeSVGLayer(from: "walkSign", in: self.upIndicator, at:CGPoint(x: 0.5+0.032, y: 0.5-0.22), targetSize: CGSize(width: 32*highlightSizeFactor, height: 32*highlightSizeFactor))
        GraphicUtils.changeColor(layer: self.walkSign, color: standardHighlightColor)
        self.upIndicator.addSublayer(self.walkSign)
        frameInSelfLayer = self.upIndicator.convert(self.walkSign.frame, to: self.layer)
        self.walkSign.removeFromSuperlayer()
        self.layer.addSublayer(self.walkSign)
        self.walkSign.frame = frameInSelfLayer
        self.walkSign.isHidden = true

        if usesStyledDirectionPad {
            for indicator in [upIndicator, downIndicator, leftIndicator, rightIndicator] { indicator.isHidden = true }
            stickWheelAxis.isHidden = true
            showDirectionPadStyle()
        } else {
            gamingWidget.detach()
        }
        setupMovementThresholdPreviewLayersIfNeeded()
        updateMovementThresholdPreview()
        
        CATransaction.commit()
    }

    private func setupMovementThresholdPreviewLayersIfNeeded() {
        for previewLayer in [sprintKeyThresholdPreviewLayer, walkKeyThresholdPreviewLayer] {
            previewLayer.fillColor = UIColor.clear.cgColor
            previewLayer.strokeColor = standardHighlightColor.cgColor
            previewLayer.lineWidth = 3
            previewLayer.lineDashPattern = [8, 6]
            previewLayer.isHidden = true
            if previewLayer.superlayer == nil {
                layer.insertSublayer(previewLayer, below: anchorBall)
            }
        }
    }

    private func updateMovementThresholdPreview(layer: CAShapeLayer, threshold: CGFloat) {
        let clampedThreshold = max(0, min(1, threshold))
        let diameter: CGFloat = keyboardDpadThresholdRef * clampedThreshold
        let radius = max(diameter / 2, 1)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.path = UIBezierPath(
            arcCenter: .zero,
            radius: radius,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        ).cgPath
    }

    @objc public func updateMovementThresholdPreview() {
        guard isDirectionPad, touchPadString == "WASDPAD" || touchPadString == "ARROWPAD" else {
            walkKeyThresholdPreviewLayer.isHidden = true
            sprintKeyThresholdPreviewLayer.isHidden = true
            return
        }

        setupMovementThresholdPreviewLayersIfNeeded()
        updateMovementThresholdPreview(layer: sprintKeyThresholdPreviewLayer, threshold: sprintKeyThreshold)
        if self.comboButtonStrings.count>1 {updateMovementThresholdPreview(layer: walkKeyThresholdPreviewLayer, threshold: walkKeyThreshold)}

        let shouldShow = OnScreenWidgetView.editMode
        if shouldShow {
            layer.addSublayer(sprintKeyThresholdPreviewLayer)
            layer.addSublayer(walkKeyThresholdPreviewLayer)
        }
        let showSprintThreshold = shouldShow && (!usesStyledDirectionPad || !comboButtonStrings.isEmpty)
        sprintKeyThresholdPreviewLayer.isHidden = !showSprintThreshold
        walkKeyThresholdPreviewLayer.isHidden = !(shouldShow && self.comboButtonStrings.count>1)
    }
        
    @objc public func hideAllHighlightLayersOfAllWidgets(selfIncluded:Bool) {
        self.forEachWidget(){ widget in
            if !selfIncluded && widget == self {return}
            widget.buttonDownVisualEffectLayer.isHidden = true;
            widget.l3r3Indicator.isHidden = true
            widget.anchorBall.isHidden = true
            widget.upIndicator.isHidden = true
            widget.downIndicator.isHidden = true
            widget.leftIndicator.isHidden = true
            widget.rightIndicator.isHidden = true
            widget.walkKeyThresholdPreviewLayer.isHidden = true
            widget.sprintKeyThresholdPreviewLayer.isHidden = true
        }
    }
    
    @objc public func setupButtonDownVisualEffectLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.buttonDownVisualEffectStandardWidth = 8
        if self.shape == "round" {
            if denormalizedWidthFactor < 1.3 {self.buttonDownVisualEffectStandardWidth = 15.3} // wider visual effect for osc buttons
            else {self.buttonDownVisualEffectStandardWidth = 9}
        }
        
        if self.motionControlButtonString != "" {self.buttonDownVisualEffectStandardWidth = 3}
        
        // Set the frame to be larger than the view to expand outward
        buttonDownVisualEffectLayer.borderWidth = CGFloat(Int(self.buttonDownVisualEffectStandardWidth * self.highlightSizeFactor / 2) * 2) // set this 0 to hide the visual effect first
        buttonDownVisualEffectLayer.borderColor = standardHighlightColor.cgColor
        buttonDownVisualEffectLayer.frame = self.bounds.insetBy(dx: -buttonDownVisualEffectLayer.borderWidth, dy: -buttonDownVisualEffectLayer.borderWidth) // Adjust the inset as needed
        buttonDownVisualEffectLayer.cornerRadius = self.layer.cornerRadius + buttonDownVisualEffectLayer.borderWidth
        if self.shape == "square" {if #available(iOS 13.0, *) {
            buttonDownVisualEffectLayer.cornerCurve = .continuous
        }}
        buttonDownVisualEffectLayer.backgroundColor = UIColor.clear.cgColor;
        buttonDownVisualEffectLayer.fillColor = UIColor.clear.cgColor;
        
        // Create a path for the border
        let path = UIBezierPath( roundedRect: buttonDownVisualEffectLayer.bounds, cornerRadius: buttonDownVisualEffectLayer.cornerRadius)
        buttonDownVisualEffectLayer.path = path.cgPath
        
        if buttonDownVisualEffectLayer.superlayer == nil {
            self.layer.insertSublayer(buttonDownVisualEffectLayer, below: self.layer)
        }

        buttonDownVisualEffectLayer.position = CGPointMake(self.bounds.midX, self.bounds.midY)
        if !OnScreenWidgetView.isTweakingHighlight {buttonDownVisualEffectLayer.isHidden = true}
        
        CATransaction.commit()
    }
    //==========================================================================================================
    
    
    //=========================================send on screen controller stick/trigger events
    private func sendRightStickTouchPadEvent(weightedTouchX: CGFloat, weightedTouchY: CGFloat, circulate: Bool=false){
        let targetX = self.weightedTouchInputToStickOffset(input: weightedTouchX)
        let targetY = -self.weightedTouchInputToStickOffset(input: weightedTouchY)
        
        let mixRightStickInputToGyro = (oscProfile.mapGyroTo == .mapGyroToControllerStick
                                       && oscProfile.yawPitchToRightStick)
        
        stickOffsetVector = ControllerUtil.compensated(offsetVector: CGVector(dx: targetX, dy: targetY), minOffset: minStickOffset, circulate: circulate)
        
        if !mixRightStickInputToGyro || (self.motionHandler?.gyroMixInputStarted() != true) {
            self.onScreenControls?.sendRightStickTouchPadEvent(stickOffsetVector.dx, stickOffsetVector.dy)
        }
        self.motionHandler?.mixOnScreenRightStickAndGyroInput(x: stickOffsetVector.dx, y: stickOffsetVector.dy)
        if !ControllerUtil.gamepadArrivalReported {ControllerUtil.gamepadArrivalReported = true}
    }
    
    private func sendLeftStickTouchPadEvent(weightedTouchX:CGFloat, weightedTouchY:CGFloat, circulate:Bool=false){
        let targetX = self.weightedTouchInputToStickOffset(input: weightedTouchX)
        let targetY = -self.weightedTouchInputToStickOffset(input: weightedTouchY)
        
        let mixLeftStickInputToGyro = (oscProfile.mapGyroTo == .mapGyroToControllerStick
                                       && oscProfile.rollToLeftStick)
        
        stickOffsetVector = ControllerUtil.compensated(offsetVector: CGVector(dx: targetX, dy: targetY), minOffset: minStickOffset, circulate: circulate)

        if !mixLeftStickInputToGyro || (self.motionHandler?.gyroMixInputStarted() != true) {
            self.onScreenControls?.sendLeftStickTouchPadEvent(stickOffsetVector.dx, stickOffsetVector.dy)
        }
        self.motionHandler?.mixOnScreenLeftStickAndGyroInput(x: stickOffsetVector.dx, y: stickOffsetVector.dy)
        if !ControllerUtil.gamepadArrivalReported {ControllerUtil.gamepadArrivalReported = true}
    }
     
    private func sendLeftTriggerTouchPadEvent(inputY: CGFloat){
        self.onScreenControls?.updateLeftTrigger(UInt8(max(min(inputY,255),0)))
    }
    
    private func sendRightTriggerTouchPadEvent(inputY: CGFloat){
        self.onScreenControls?.updateRightTrigger(UInt8(max(min(inputY,255),0)))
    }

    //==========================================================================================================
    
    private func sendOscButtonDownEvent(oscString: String){
        let buttonFlag = CommandManager.oscButtonMappings[oscString]
        if buttonFlag != 0 {self.onScreenControls?.pressDownControllerButton(buttonFlag!)}
        else {switch oscString {
        case "OSCL2", "L2", "LT":
            self.onScreenControls?.updateLeftTrigger(0xFF)
        case "OSCR2", "R2", "RT":
            self.onScreenControls?.updateRightTrigger(0xFF)
        default:break
        }}
    }
    
    private func sendOscButtonUpEvent(oscString: String){
        let buttonFlag = CommandManager.oscButtonMappings[oscString]
        if buttonFlag != 0 {self.onScreenControls?.releaseControllerButton(buttonFlag!)}
        else {switch oscString {
        case "OSCL2", "L2", "LT":
            self.onScreenControls?.updateLeftTrigger(0x00)
        case "OSCR2", "R2", "RT":
            self.onScreenControls?.updateRightTrigger(0x00)
        default:break
        }}
    }
    
    //==============================================================================
    
    private var hasUnifiedTriggerInterval: Bool {
        if let lastString = comboButtonStrings.last, lastString.contains("MS") {
            return true
        }
        else {return false}
    }
    
    private func getMilliSecIntervalFrom(intervalString: String?) -> UInt32{
        guard let timeIntervalString = intervalString?.replacingOccurrences(of: "MS", with: "") else { return 0 }
        if let timeInterval = UInt32(timeIntervalString) {
            return timeInterval
        }
        else {return 0}
    }
    
    private func getMilliSecIntervalFrom(cmdString: String) -> UInt32{
        if cmdString.contains(".") {
            let intervalString = cmdString.split(separator: ".").last.map { String($0) }
            return getMilliSecIntervalFrom(intervalString: intervalString)
        }
        else {return 0}
    }
    
    private func handleButtonStringDown(_ buttonString: String) {
        let realButtonString: String
        if buttonString.contains(".") {
            realButtonString = buttonString.split(separator: ".").first.map { String($0) }!
            DispatchQueue.global().asyncAfter(deadline: .now() + Double(getMilliSecIntervalFrom(cmdString: buttonString))/1000) {
                self.handleButtonStringUp(realButtonString)
            }
        }
        else {realButtonString = buttonString}
        DispatchQueue.global(qos: .userInteractive).async { self.performButtonStringDown(realButtonString) }
    }

    private func performButtonStringDown(_ realButtonString: String) {
        if CommandManager.oscButtonMappings.keys.contains(realButtonString) {
            self.sendOscButtonDownEvent(oscString: realButtonString)
            if !ControllerUtil.gamepadArrivalReported {ControllerUtil.gamepadArrivalReported = true}
        }
        if CommandManager.keyboardButtonMappings.keys.contains(realButtonString) {
            LiSendKeyboardEvent(CommandManager.keyboardButtonMappings[realButtonString]!,Int8(KEY_ACTION_DOWN), 0)
        }
        if CommandManager.mouseButtonMappings.keys.contains(realButtonString), self.functionalButtonString != "ABSTCHDRAG" {
            let button = Int32(CommandManager.mouseButtonMappings[realButtonString]!)
            if abs(button) == 0xFF {
                LiSendScrollEvent(button>0 ? 3 : -3)
            }
            else {LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), button)}
        }
    }
    

    private func sendComboButtonsDownEvent(comboStrings: [String]) {
        let hasUnifiedTriggerInterval = self.hasUnifiedTriggerInterval
        if hasUnifiedTriggerInterval {
            self.comboKeyTimeIntervalMs = self.getMilliSecIntervalFrom(intervalString: comboStrings.last!)
        }
        if #available(iOS 13.0, *) {
            Task {
                for cmdString in comboStrings {
                    let isIntervalCmd = cmdString.contains("MS")
                    let triggerDelay = hasUnifiedTriggerInterval
                    ? self.comboKeyTimeIntervalMs :
                    ( isIntervalCmd ? self.getMilliSecIntervalFrom(intervalString: cmdString) : 0)
                    
                    if hasUnifiedTriggerInterval || !isIntervalCmd {
                        self.handleButtonStringDown(cmdString)
                    }
                    
                    if cmdString != comboStrings.last {
                        try? await Task.sleep(nanoseconds: UInt64(triggerDelay)*1_000_000)
                    }
                }
            }
        } else {
            DispatchQueue.global(qos: .userInteractive).async {
                for comboString in comboStrings {
                    self.handleButtonStringDown(comboString)
                    if comboString != comboStrings.last {
                        usleep(hasUnifiedTriggerInterval ? self.comboKeyTimeIntervalMs*1000 : 0) // delay xxx ms
                    }
                }
            }
        }
    }
    
    private func handleButtonStringUp(_ buttonString: String) {
        if buttonString.contains(".") {return}
        DispatchQueue.global(qos: .userInteractive).async { self.performButtonStringUp(buttonString) }
    }

    private func performButtonStringUp(_ buttonString: String) {
        if CommandManager.oscButtonMappings.keys.contains(buttonString) {
            self.sendOscButtonUpEvent(oscString: buttonString)
        }
        if CommandManager.keyboardButtonMappings.keys.contains(buttonString) {
            LiSendKeyboardEvent(CommandManager.keyboardButtonMappings[buttonString]!,Int8(KEY_ACTION_UP), 0)
        }
        if CommandManager.mouseButtonMappings.keys.contains(buttonString) {
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), Int32(CommandManager.mouseButtonMappings[buttonString]!))
        }
    }
    

    private func sendComboButtonsUpEvent(comboStrings: [String]) {
        let hasUnifiedTriggerInterval = self.hasUnifiedTriggerInterval
        if hasUnifiedTriggerInterval {
            self.comboKeyTimeIntervalMs = self.getMilliSecIntervalFrom(intervalString: comboStrings.last!)
        }
        if #available(iOS 13.0, *) {
            Task {
                for cmdString in comboStrings {
                    let isIntervalCmd = cmdString.contains("MS")
                    let triggerDelay = hasUnifiedTriggerInterval
                    ? self.comboKeyTimeIntervalMs :
                    ( isIntervalCmd ? self.getMilliSecIntervalFrom(intervalString: cmdString) : 0)
                    
                    if hasUnifiedTriggerInterval || !isIntervalCmd {
                        self.handleButtonStringUp(cmdString)
                    }
                    
                    if cmdString != comboStrings.last {
                        try? await Task.sleep(nanoseconds: UInt64(triggerDelay)*1_000_000)
                    }
                }
            }
        } else {
            DispatchQueue.global(qos: .userInteractive).async {
                for comboString in comboStrings {
                    self.handleButtonStringUp(comboString)
                    if comboString != comboStrings.last {
                        self.handleButtonStringUp(comboString)
                        usleep(self.comboKeyTimeIntervalMs*1000) // delay xxx ms
                    }
                }
            }
        }
    }
    
    /// Schedule the entire release half: each key has both a down and an up event.
    /// Intervals retain their existing meaning (spacing between key-down events).
    private func sendButtonActionsAfterRelease() {
        let commands = comboButtonStringsAfterRelease
        guard !OnScreenWidgetView.editMode, !commands.isEmpty else { return }
        let uniformInterval = commands.last.flatMap { token -> UInt32? in
            guard token.hasSuffix("MS"), UInt32(token.dropLast(2)) != nil else { return nil }
            return UInt32(token.dropLast(2))
        }
        var elapsed: TimeInterval = 0
        let baseline = DispatchTime.now()
        for (index, command) in commands.enumerated() {
            if command.hasSuffix("MS"), let milliseconds = UInt32(command.dropLast(2)) {
                if uniformInterval == nil { elapsed += Double(milliseconds) / 1000 }
                continue
            }
            guard let first = command.split(separator: ".", maxSplits: 1).first else { continue }
            let key = String(first)
            let duration = command.contains(".") ? getMilliSecIntervalFrom(cmdString: command) : 30
            let start = elapsed
            afterReleaseQueue.asyncAfter(deadline: baseline + start) { [weak self] in
                guard let self, self.window != nil else { return }
                self.performButtonStringDown(key)
                self.afterReleaseQueue.asyncAfter(deadline: .now() + Double(duration) / 1000) {
                    self.performButtonStringUp(key)
                }
            }
            if index < commands.count - 1, let uniformInterval { elapsed += Double(uniformInterval) / 1000 }
        }
    }

    //==============================================================================
    // Touch event handling
    
    // MARK: - Negotiated native mousepad gestures

    private enum NativeMousepadTouchPhase { case began, moved, ended, cancelled }
#if !os(tvOS)
    private var nativeMousepadHandler: TrackpadTouchHandler?
    private var nativeMousepadStartPoints: [UITouch: CGPoint] = [:]
    private var nativeMousepadMoved = false
    private var nativeMousepadUsesMacSimulation = false
#endif

    private var nativeMousepadGestureActive: Bool {
#if !os(tvOS)
        nativeMousepadHandler != nil
#else
        false
#endif
    }

    private func resetNativeMousepadGesture() {
#if !os(tvOS)
        nativeMousepadHandler?.reset()
        nativeMousepadHandler = nil
        nativeMousepadStartPoints.removeAll()
        nativeMousepadMoved = false
        twoTouchesDetected = false
        quickDoubleTapDetected = false
        mousePointerMoved = false
        touchTapTimeStamp = 0
        activeTouchesCount = 0
        touchBegan = false
#endif
    }

    private func handleNativeMousepadTouches(_ touches: Set<UITouch>, with event: UIEvent?,
                                            phase: NativeMousepadTouchPhase) -> Bool {
#if !os(tvOS)
        let current = UITouchUtil.touches(in: self, from: event).filter { $0.type == .direct }
        if nativeMousepadHandler == nil {
            // These flags come from RTSP negotiation and are reset on each new
            // connection. Never infer support from the host's name or brand.
            let features = LiGetHostFeatureFlags()
            let macSimulation = LiGetHostMacTrackpadSimulation()
            guard phase == .began, !Self.editMode, widgetType == .touchPad,
                  touchPadString == "MOUSEPAD", mouseButtonAction == .hovering,
                  current.count == 2,
                  macSimulation || features & UInt32(LI_FF_TOUCHPAD_EVENTS | LI_FF_TOUCHPAD_FRAME_EVENTS) != 0,
                  // Practice reports actual locally generated clicks through its probe.
                  mousepadOnboardingSession() == nil,
                  let controller = parentViewController as? StreamFrameViewController,
                  let view = controller.streamView, let settings = DataManager().getSettings() else { return false }
            nativeMousepadHandler = TrackpadTouchHandler(view: view, touchSurface: self, settings: settings)
            nativeMousepadUsesMacSimulation = macSimulation
            nativeMousepadStartPoints = Dictionary(uniqueKeysWithValues: current.map { ($0, $0.location(in: self)) })
            nativeMousepadMoved = false
            quickDoubleTapDetected = false
            twoTouchesDetected = true
            mousePointerMoved = false
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
            nativeMousepadHandler?.touchesBegan(current, with: event)
            return true
        }

        switch phase {
        case .began:
            nativeMousepadMoved = true // Additional fingers must not produce a right click.
            nativeMousepadHandler?.touchesBegan(touches, with: event)
        case .moved:
            for touch in current {
                if let start = nativeMousepadStartPoints[touch] {
                    let point = touch.location(in: self)
                    if hypot(point.x - start.x, point.y - start.y) > 5 { nativeMousepadMoved = true }
                }
            }
            nativeMousepadHandler?.touchesMoved(touches, with: event)
        case .ended, .cancelled:
            if phase == .cancelled {
                nativeMousepadMoved = true
                nativeMousepadHandler?.touchesCancelled(touches, with: event)
            } else {
                nativeMousepadHandler?.touchesEnded(touches, with: event)
            }
            let remaining = current.subtracting(touches).filter { $0.phase != .ended && $0.phase != .cancelled }
            if remaining.isEmpty {
                // macTrackpadSimulation handles scroll/pinch/rotate; unlike the
                // native touchpad protocol it does not synthesize tap clicks.
                let rightClick = nativeMousepadUsesMacSimulation && !nativeMousepadMoved
                resetNativeMousepadGesture()
                if rightClick { sendMouseRightButtonClickEvent() }
            }
        }
        return true
#else
        return false
#endif
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.touchBegan = true
        self.directionPadTouchBegan = true
        self.firstTouchMoved = false
        self.touchpadDoubleTapMovement = TouchpadDoubleTapMovement()
        self.scrollEventSent = false
        self.tickFlag = 0
        defer { synchronizeTouchTrackpoints(touches, with: event, ending: false) }
        // super.touchesBegan(touches, with: event)
        
        if !Self.editMode || nativeMousepadGestureActive {
            switch touchPadString {
            case "TRACKBALL":
                stopTrackballMomentum()
            case "MAGNIFIER" where widgetType == .touchPad:
                if handleMagnifierOnboardingTouch(touches, phase: .began) { return }
            case "MOUSEPAD" where widgetType == .touchPad:
                #if !os(tvOS)
                // Multi-touch bypasses the usual single-finger button-up cleanup.
                if mousepadHold != nil {
                    finishMousepadHold(cancelled: true)
                    mousePointerMoved = false
                }
                #endif
                if handleNativeMousepadTouches(touches, with: event, phase: .began) { return }
            default:
                break
            }
        }
        
        if Self.editMode { self.parentViewController?.touchesBegan(touches, with: event) }
        guard let touch = touches.first else {return}
        // get touchBeganLocation
        
        if touches.count == 1 { // to make sure touchBegan location captured properly, don't use event.alltouches.count here
            let currentTime = CACurrentMediaTime()
            let previousTapTime = touchTapTimeStamp
            touchTapTimeInterval = currentTime - touchTapTimeStamp
            touchTapTimeStamp = currentTime
            let hasPreviousTap = previousTapTime.isFinite && previousTapTime > 0 && touchTapTimeInterval > 0
            quickDoubleTapDetected = hasPreviousTap && touchTapTimeInterval < QUICK_TAP_TIME_INTERVAL
            if touchPadString == "MOUSEPAD", mousepadOnboardingSession() != nil {
                onboardingPreviousTapInterval = hasPreviousTap
                    ? touchTapTimeInterval : nil
            }
            if quickDoubleTapDetected, handleQuickDoubleTapAction() {
                quickDoubleTapDetected = false
                return
            }
            if self.isFolder, self.buttonMode == .slideAndHold {
                self.temporarilyMovable = quickDoubleTapDetected
            }
            
            if OnScreenWidgetView.editMode {
                self.touchBeganLocation = touch.location(in: superview)
                self.highlightBorder(highlighted: true)
            }
            else {
                if widgetType == WidgetTypeEnum.button, self.buttonMode == .movable {self.touchBeganLocation = touch.location(in: superview)}
                else {self.touchBeganLocation = touch.location(in: self)}
            }
            self.latestTouchLocation = touchBeganLocation
        }
                
        activeTouchesCount = UITouchUtil.touches(in: self, from: event).count // this will counts all valid touches within the self widgetView, and excludes touches in other widgetViews
        if activeTouchesCount == 2 {
            self.twoTouchesDetected = true
        }
        
        if !OnScreenWidgetView.editMode {
            if self.hasTemporaryLabel, !self.label.isHidden {self.label.isHidden = true}
            if self.widgetType == .touchPad, self.touchPadString == "MAGNIFIER" {
                magnifierOnboardingProbe?.magnifierTouchesChanged(count: UITouchUtil.touches(in: self, from: event)
                    .filter { $0.phase != .ended && $0.phase != .cancelled }.count, cancelled: false)
            }
            
            if self.widgetType == WidgetTypeEnum.touchPad && touches.count == 1{ // don't use event?.allTouches?.count here, it will counts all touches including the ones captured by other UIViews
                switch self.touchPadString {
                #if !os(tvOS)
                case "MOUSEPAD" where mouseButtonAction == .hovering && activeTouchesCount == 1 && !twoTouchesDetected:
                    beginMousepadHold(touch)
                #endif
                case "LSWHEEL","RSWHEEL":
                    TipDialogCoordinator.probeStream(touchPadString == "LSWHEEL" ? .stickWheel : .rightStickWheel, in: parentViewController)
                    self.getVector(touch: touch)
                    self.handleStickWheelMove(touch: touch)
                    if quickDoubleTapDetected {
                        self.showl3r3Indicator()
                        self.sendComboButtonsDownEvent(comboStrings: self.comboButtonStrings)}
                case "LSVPAD":
                    self.clearLeftStickTouchPadFlag()
                    self.inertialScroller.timer?.pause()
                    self.handleTouchpadDoubleTapButtonDownEvent()
                case "RSVPAD":
                    TipDialogCoordinator.probeStream(.velocityPad, in: parentViewController)
                    self.clearRightStickTouchPadFlag()
                    self.inertialScroller.timer?.pause()
                    self.handleTouchpadDoubleTapButtonDownEvent()
                case "DS4TOUCH":
                    if quickDoubleTapDetected {
                        self.showl3r3Indicator()
                        if activeTouchesCount < 2 {
                            self.sendComboButtonsDownEvent(comboStrings: self.comboButtonStrings)
                        }
                    }
                case "DPAD", "WASDPAD", "ARROWPAD":
                    if activeTouchesCount == 1 {
                        // showLrudBall(at: touchBeganLocation)
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.stickWheelAxis.position = touchPointAnchored ? touchBeganLocation : CGPoint(x: self.bounds.midX, y: self.bounds.midY)
                        self.stickWheelAxis.isHidden = usesStyledDirectionPad
                        CATransaction.commit()
                        self.getVector(touch: touch)
                        self.handleLrudTouchMove()
                    }
                    if quickDoubleTapDetected && self.touchPadString == "DPAD" {
                        self.sendComboButtonsDownEvent(comboStrings: self.comboButtonStrings)
                        DispatchQueue.global(qos: .userInteractive).async {
                            usleep(100000)
                            self.sendComboButtonsUpEvent(comboStrings: self.comboButtonStrings)
                        }
                    }
                case "LTPAD", "RTPAD","MOUSEWHEEL", "WHEEL", "DISCRETEWHEEL", "DSWHEEL":
                    self.handleTouchpadDoubleTapButtonDownEvent()
                case "MAGNIFIER":
                    if quickDoubleTapDetected && activeTouchesCount == 1 {
                        OnScreenWidgetView.profileChangedDuringStreaming = true
                        self.functionalWidgetDelegate?.resetMagnifierStreamView(animated: self.animatesTransition)
                        magnifierOnboardingProbe?.magnifierDidReset()
                    }
                default:
                    break
                }
                
                if self.widgetType == WidgetTypeEnum.touchPad && CommandManager.mousePadWithButtonActions.contains(self.touchPadString) && activeTouchesCount == 1 && !twoTouchesDetected {
                    self.handleMousePadButtonActionDown(touch: touch)
                }
            }
            
            if touches.count == 1 {
                switch self.touchPadString {
                case "LSPAD":
                    self.hasTrackPoint = touchPointAnchored || widgetType == .button
                    self.getVector(touch: touch)
                    self.weightedOffsetX = self.offsetX * self.sensitivityFactorX
                    self.weightedOffsetY = self.offsetY * self.sensitivityFactorY
                    self.inertialScroller.timer?.pause()
                    if touchPointAnchored {self.clearLeftStickTouchPadFlag()}
                    else {self.sendLeftStickTouchPadEvent(weightedTouchX: weightedOffsetX, weightedTouchY: weightedOffsetY, circulate: true)}
                    if widgetType == .touchPad {
                        self.showStickIndicator()
                        if !touchPointAnchored {
                            self.updateStickIndicator()
                        }
                        self.handleTouchpadDoubleTapButtonDownEvent()
                    }
                case "RSPAD":
                    self.hasTrackPoint = touchPointAnchored || widgetType == .button
                    self.getVector(touch: touch)
                    self.weightedOffsetX = self.offsetX * self.sensitivityFactorX
                    self.weightedOffsetY = self.offsetY * self.sensitivityFactorY
                    self.inertialScroller.timer?.pause()
                    if touchPointAnchored {self.clearRightStickTouchPadFlag()}
                    else {self.sendRightStickTouchPadEvent(weightedTouchX: weightedOffsetX, weightedTouchY: weightedOffsetY, circulate: true)}
                    if widgetType == .touchPad {
                        self.showStickIndicator()
                        if !touchPointAnchored {
                            self.updateStickIndicator()
                        }
                        self.handleTouchpadDoubleTapButtonDownEvent()
                    }
                default:
                    break
                }
            }
            
            
            if self.widgetType == WidgetTypeEnum.touchPad && self.touchPadString == "DS4TOUCH" {
                self.handleControllerTouchesDown(touches: touches)
            }
                        
            // this will also deal with button events
            if self.widgetType == WidgetTypeEnum.button && !self.comboButtonStrings.isEmpty {
                switch self.buttonMode {
                case .tapToToggle:
                    if(self.tapToToggleFlag) {self.handleTapDownOrSlidein()}
                    else {self.handleFingerUpOrSlideout()}
                    self.tapToToggleFlag = !self.tapToToggleFlag
                case .slideToToggle where !self.isFolder:
                    self.handleButtonSliding(touches: touches)
                case .slideAndHold where !self.isFolder:
                    self.handleButtonSliding(touches: touches)
                default:
                    self.handleTapDownOrSlidein()
                    setLock.lock()
                    self.capturedTouches.union(touches)
                    setLock.unlock()
                }
            }
            
            if self.widgetType == WidgetTypeEnum.button && (self.buttonMode == .movable || self.temporarilyMovable) {
                movableButtonReleased = false
                if false {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        OnScreenWidgetView.updateStreamViewGuidelines(for: self)
                    }
                }
            }
        }
        // here is in edit mode:
        else{
            OnScreenWidgetView.capturer = nil
            self.handleButtonDown()
            NotificationCenter.default.post(name: Notification.Name("OnScreenWidgetViewSelected"),object: self) // inform layout tool controller to fetch button size factors. self will be passed as the object of the notification
        }
        

    }
    
    private final class TouchpadDoubleTapMovement {
        var hasMoved = false
    }
    private var touchpadDoubleTapMovement = TouchpadDoubleTapMovement()
    private final class TouchpadDoubleTapButtonState {
        var isButtonDown = false
    }
    private var doubleTapButtonDown = TouchpadDoubleTapButtonState()
    private var hasUnifiedDoubleTapButton:Bool = false
    private func handleTouchpadDoubleTapButtonDownEvent() {
        hasUnifiedDoubleTapButton = true
        slideThreshold = 1
        self.doubleTapButtonDown = TouchpadDoubleTapButtonState()
        let nullDoubleTapButton = self.comboButtonStrings.count == 1 && self.comboButtonStrings.first == "NULL"
        if quickDoubleTapDetected && !nullDoubleTapButton {
            let movement = self.touchpadDoubleTapMovement
            let state = self.doubleTapButtonDown
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                if !movement.hasMoved {
                    self.showl3r3Indicator()
                    self.sendComboButtonsDownEvent(comboStrings: self.comboButtonStrings)
                    state.isButtonDown = true
                }
            }
        }
    }
    
    private func handleTouchpadDoubleTapButtonUpEvent(state: TouchpadDoubleTapButtonState) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if state.isButtonDown {
                self.sendComboButtonsUpEvent(comboStrings: self.comboButtonStrings)
                state.isButtonDown = false
                self.l3r3Indicator.isHidden = true
            }
        }
    }

    private func moveByTouch(touch: UITouch){
        let currentLocation: CGPoint
        if OnScreenWidgetView.editMode {
            // self.layer.borderColor = voidlinkPurple
            OnScreenWidgetView.capturer = nil
            currentLocation = touch.location(in: superview)
            forEachWidget { (widget) in
                if widget == self {
                    widget.highlightBorder(highlighted: true, color: standardHighlightColor.cgColor)
                }
                else if widget.isFolder {
                    if isLocation(currentLocation, in: widget), !self.sequenceSet.contains(widget.sequence), !widget.isHidden, !widget.isOverlappingWithTrashcan {
                        // self.layer.borderColor = UIColor.systemYellow.cgColor
                        widget.highlightBorder(highlighted: true)
                        OnScreenWidgetView.capturer = widget
                        return
                    }
                    else {widget.highlightBorder(highlighted: false)}
                }
            }
        }
        else {
            currentLocation = touch.location(in: superview)
        }
        
        if !firstTouchMoved, !self.isAdjacentPoints(currentLocation, from: latestTouchLocation, tolerance: 1) {
            // First move event
            self.latestTouchLocation = currentLocation
            self.firstTouchMoved = true
        }
                
        let offsetX = currentLocation.x - latestTouchLocation.x;
        let offsetY = currentLocation.y - latestTouchLocation.y;
        
        let outOfBoundsX = center.x+offsetX >= (self.superview?.bounds.width)! || center.x+offsetX < 0
        let outOfBoundsY = center.y+offsetY >= (self.superview?.bounds.height)! || center.y+offsetY < 0

        if firstTouchMoved {
            center = CGPoint(x: outOfBoundsX ? center.x : center.x+offsetX, y: outOfBoundsY ? center.y : center.y+offsetY)
            storedCenter = center
        }
        
        latestTouchLocation = currentLocation
        
        relocatedDuringStreaming = true
        // center = currentLocation;
        //NSLog("x coord: %f, y coord: %f", self.frame.origin.x, self.frame.origin.y)
        
        if isFolder, bulkMoveEnabled, firstTouchMoved {
            self.moveSubWidgetsInBatch(by: CGVector(dx: offsetX, dy: offsetY))
        }
        
        if OnScreenWidgetView.editMode {
            layoutUpdateDelegate?.updateGuidelinesForOnScreenWidget(self)
        }
        else {
            // if self.widgetType == .button {superview?.bringSubviewToFront(self)}
            if false {
                OnScreenWidgetView.updateStreamViewGuidelines(for: self)
            }
        }
    }
    
    private func handleControllerTouchesDown(touches: Set<UITouch>) {
        for touch in touches{
            let availablePointerIds = pointerIdPool.subtracting(activePointerIds)
            if let pointerId = availablePointerIds.first {
                pointerIdDict[ObjectIdentifier(touch)] = pointerId
                let coordX = touch.location(in: self).x/self.bounds.width
                let coordY = touch.location(in: self).y/self.bounds.height
                LiSendControllerTouchEvent(0, UInt8(LI_TOUCH_EVENT_DOWN), pointerId, Float(coordX), Float(coordY), 1)
                activePointerIds.insert(pointerId)
            }
        }
    }
    
    private func handleControllerTouchesMove(touches: Set<UITouch>) {
        for touch in touches{
            if let pointerId = pointerIdDict[ObjectIdentifier(touch)] {
                let coordX = touch.location(in: self).x/self.bounds.width
                let coordY = touch.location(in: self).y/self.bounds.height
                LiSendControllerTouchEvent(0, UInt8(LI_TOUCH_EVENT_MOVE), pointerId, Float(coordX), Float(coordY), 1)
            }
        }
    }

    private func handleControllerTouchesUp(touches: Set<UITouch>) {
        for touch in touches{
            if let pointerId = pointerIdDict[ObjectIdentifier(touch)] {
                let coordX = touch.location(in: self).x/self.bounds.width
                let coordY = touch.location(in: self).y/self.bounds.height
                LiSendControllerTouchEvent(0, UInt8(LI_TOUCH_EVENT_UP), pointerId, Float(coordX), Float(coordY), 1)
                activePointerIds.remove(pointerId)
                pointerIdDict.removeValue(forKey: ObjectIdentifier(touch))
            }
        }
    }

    private func handleFingerUpAfterSliding(touches: Set<UITouch>, event: UIEvent? = nil) {
        func processWidget(_ widget: OnScreenWidgetView , with touch: UITouch) {
            #if !os(tvOS)
            let skipMousepadFolderToggle = widget.mousepadOptions?.finish(touch) == true || widget.mousepadParentToggleSuppressionTouch === touch
            if widget.mousepadParentToggleSuppressionTouch === touch { widget.mousepadParentToggleSuppressionTouch = nil }
            #else
            let skipMousepadFolderToggle = false
            #endif
            setLock.lock()
            let captured = widget.capturedTouches.contains(touch)
            setLock.unlock()
            let parentFolder = OnScreenWidgetView.mapping[widget.parentSequence]
            let parentFolderIsSlidableFolder = parentFolder?.isFolder == true && parentFolder?.buttonMode == .slideAndHold
            if !captured || (widget.buttonMode == .regular && !parentFolderIsSlidableFolder) {return}
            // let needReleaseButton =  (isLocation(touch.location(in: superview), in: widget) // for slideToToggle & movable+slidable buttons
            //                           || widget.buttonMode == .slideAndHold) // for slideAndHold buttons
            if skipMousepadFolderToggle && widget.isHidden {
                // Mousepad customization already hid the pressed folder before finger-up.
                widget.autoTapTimer?.pause()
                widget.buttonUpVisualEffect()
            } else {
                widget.handleFingerUpOrSlideout(leaveNonSkillButtonAlone: skipMousepadFolderToggle, event: event)
            }
            setLock.lock()
            widget.capturedTouches.remove(touch)
            setLock.unlock()
        }
        
        // only called by self
        for touch in touches {
            var exclusiveFolders: Set<OnScreenWidgetView> = Set()
            for widget in OnScreenWidgetView.mapping.values {
                guard widget.revealMode != .exclusive || !isLocation(touch.location(in: superview), in: widget) else {
                    exclusiveFolders.insert(widget)
                    continue
                }
                processWidget(widget, with: touch)
            }
            for folder in exclusiveFolders {
                processWidget(folder, with: touch)
            }
        }
    }
    
    private func forEachWidget(_ action: (OnScreenWidgetView) -> Void) {
        if let canvas = foldedDefaultHostCanvas, canvas.foldedDefaultLayout?.isActive == true {
            for widget in Self.mapping.values where widget.isDescendant(of: canvas) { action(widget) }
            return
        }
        for subview in self.superview?.subviews ?? [] {
            if let widget = subview as? OnScreenWidgetView {
                action(widget)
            }
        }
    }
    
    private func isLocation(_ location:CGPoint, in widget:OnScreenWidgetView) -> Bool{
        let locationInWidget = widget.convert(location, from: self.superview)
        return widget.bounds.contains(locationInWidget)
    }

    private func handleButtonSliding(touches: Set<UITouch>) {
        let slideStarter = self
        for touch in touches {
            let locationInSuperView = touch.location(in: self.superview)
            for widget in OnScreenWidgetView.mapping.values {
                let currentWidgetParentFolder = OnScreenWidgetView.mapping[widget.parentSequence]
                if widget.widgetType != WidgetTypeEnum.button {continue}
                let isSlidableButton = (widget.buttonMode == .slideToToggle
                                        || widget.buttonMode == .slideAndHold
                                        || (widget.buttonMode == .movable && widget != self)
                                        || (widget.buttonMode == .regular && currentWidgetParentFolder?.isFolder == true && currentWidgetParentFolder?.buttonMode == .slideAndHold)
                )
                
                
                var isSlidableNow = (isSlidableButton
                                     && !widget.autoDockIsDocked)
                
                if slideStarter.isFolder
                    , slideStarter.folderType == .type2SlideRestricted
                    , currentWidgetParentFolder != slideStarter  {
                    isSlidableNow = false
                }
                
                let inside = isLocation(locationInSuperView, in: widget)
                #if !os(tvOS)
                if widget.mousepadOptions?.mousepadCustomizationTouch === touch { continue }
                widget.mousepadOptions?.probe(touch, inside: inside && isSlidableNow && widget !== self)
                #endif
                if inside {
                    setLock.lock()
                    let captured = widget.capturedTouches.contains(touch)
                    setLock.unlock()
                    if captured || !isSlidableNow
                        {continue}
                    setLock.lock()
                    widget.capturedTouches.add(touch)
                    setLock.unlock()
                    widget.handleTapDownOrSlidein()
                    // print("UIButton: \(widget.buttonLabel) in, \(widget.touchPadString), \(CACurrentMediaTime())")
                }
                else{
                    setLock.lock()
                    let captured = widget.capturedTouches.contains(touch)
                    setLock.unlock()
                    if !captured || !isSlidableNow {continue}
                    // print("UIButton: \(widget.buttonLabel) out test, \(widget.touchPadString), \(CACurrentMediaTime())")
                    if(widget.buttonMode == .slideToToggle || widget.buttonMode == .movable || widget.buttonMode == .regular){
                        widget.handleFingerUpOrSlideout(leaveNonSkillButtonAlone: widget.isRegularFunctionalButton || widget.containsShortcutAction)
                        setLock.lock()
                        widget.capturedTouches.remove(touch)
                        setLock.unlock()
                    }
                    if(widget.buttonMode == .slideAndHold){
                        // do nothing here
                    }
                }
            }
        }
    }
    
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { synchronizeTouchTrackpoints(touches, with: event, ending: false) }
        // super.touchesMoved(touches, with: event)
        if widgetType == .touchPad, !Self.editMode || nativeMousepadGestureActive {
            switch touchPadString {
            case "MAGNIFIER":
                if handleMagnifierOnboardingTouch(touches, phase: .moved) { return }
            case "MOUSEPAD":
                if handleNativeMousepadTouches(touches, with: event, phase: .moved) { return }
                #if !os(tvOS)
                if let hold = mousepadHold, !hold.pressed, let touch = hold.touch,
                   !isAdjacentPoints(touch.location(in: self), from: touchBeganLocation, tolerance: min(2, slideThreshold)) {
                    hold.moved = true
                }
                #endif
            default:
                break
            }
        }
        if OnScreenWidgetView.editMode {self.parentViewController?.touchesMoved(touches, with: event)}

        if !OnScreenWidgetView.editMode {
            
            if !self.touchPadString.isEmpty{
                handleTouchPadMoveEvent(touches, with: event)
            }
            
            if self.widgetType == WidgetTypeEnum.button {
                if self.buttonMode == .slideToToggle || self.buttonMode == .slideAndHold  {self.handleButtonSliding(touches: touches)}
            }

            if (self.buttonMode == .movable || self.temporarilyMovable) && self.moveableButtonLongPressed() {
                if let touch = touches.first {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.moveByTouch(touch: touch)
                    CATransaction.commit()
                }
            }
        }
        
        // Move the widgetView based on touch movement in relocation mode
        if OnScreenWidgetView.editMode {
            if let touch = touches.first {
                self.moveByTouch(touch: touch)
                }
            self.anchorBall.removeFromSuperlayer()
            if !usesStyledDirectionPad { self.gamingWidget.detachAnchor() }
        }
        

    }
    
    func isAdjacentPoints(_ currentPoint: CGPoint, from originalPoint: CGPoint, tolerance: CGFloat) -> Bool {
        let distance = hypot(originalPoint.x - currentPoint.x, originalPoint.y - currentPoint.y)
        let threshold = hypot(tolerance, tolerance)
        return distance <= threshold
    }
    
    private func getVector (touch: UITouch) {
        let currentTouchLocation: CGPoint = (touch.location(in: self))
        
        if !self.mousePointerMoved, !self.isAdjacentPoints(currentTouchLocation, from: latestTouchLocation, tolerance: 2.0){
            self.mousePointerMoved = true
        }
        
        if !firstTouchMoved, !self.isAdjacentPoints(currentTouchLocation, from: touchBeganLocation, tolerance: slideThreshold) {
            // First move event
            self.latestTouchLocation = currentTouchLocation
            self.firstTouchMoved = true
            self.touchpadDoubleTapMovement.hasMoved = true
        }
        
        self.deltaX = currentTouchLocation.x - self.latestTouchLocation.x
        self.deltaY = currentTouchLocation.y - self.latestTouchLocation.y
        if self.hasInertia && firstTouchMoved {
            self.inertialScroller.vector = UITouchUtil.vector(of: touch, in: self)
        }
        
        // touchCenteredOffset = (!self.isStickWheel
        //                      && !(self.isDirectionPad && sensitivityFactorX==0 && sensitivityFactorY==0))
                
        self.offsetX = (!touchPointAnchored && widgetType == .touchPad) ? currentTouchLocation.x - self.bounds.midX : currentTouchLocation.x - self.touchBeganLocation.x
        self.offsetY = (!touchPointAnchored && widgetType == .touchPad) ? currentTouchLocation.y - self.bounds.midY : currentTouchLocation.y - self.touchBeganLocation.y
        
        /*
        if hasDisplacementBasedStickPads {
            let circulatedOffset = ControllerUtil.circulated(offsetVector: CGVector(dx: offSetX, dy: offSetY))
            self.offSetX = circulatedOffset.dx
            self.offSetY = circulatedOffset.dy
        } */
    }
    
    private func updateTouchLocation(touch: UITouch){
        let currentTouchLocation: CGPoint = (touch.location(in: self))
        if weightedDeltaX != 0 || weightedDeltaY != 0 {
            self.latestTouchLocation = currentTouchLocation
        }
    }
    
    private func handleTouchPadMoveEvent (_ touches: Set<UITouch>, with event: UIEvent?){
        guard let touch = touches.first else { return }
        // let activeTouchesCount = UITouchUtil.touches(in: self, from: event).count
        if activeTouchesCount == 1 { // don't use event.alltouches.count here, it will counts all touches
            self.getVector(touch: touch)
            switch self.touchPadString{
            case "MOUSEPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaX = Int(self.deltaX * 1.7 * self.sensitivityFactorX)
                    self.weightedDeltaY = Int(self.deltaY * 1.7 * self.sensitivityFactorY)
                    if self.firstTouchMoved, !self.scrollEventSent {LiSendMouseMoveEvent(Int16(self.weightedDeltaX), Int16(self.weightedDeltaY))}
                    self.updateTouchLocation(touch: touch)
                }
                break
            case "TRACKBALL":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaX = Int(self.deltaX * 1.7 * self.sensitivityFactorX)
                    self.weightedDeltaY = Int(self.deltaY * 1.7 * self.sensitivityFactorY)
                    if self.firstTouchMoved {
                        LiSendMouseMoveEvent(Int16(self.weightedDeltaX), Int16(self.weightedDeltaY))
                        self.trackballVelocity = CGPoint(x: self.weightedDeltaX, y: self.weightedDeltaY)
                        self.stopTrackballMomentum()
                    }
                    self.updateTouchLocation(touch: touch)
                }
                break
            case "ABSMOUSE":
                self.weightedDeltaX = Int(self.deltaX * 1.7 * self.sensitivityFactorX)
                self.weightedDeltaY = Int(self.deltaY * 1.7 * self.sensitivityFactorY)
                if self.firstTouchMoved {
                    if !self.absMousePaused {
                        let reachedEdgeMask = LiSendMouseMoveAsMousePositionEvent(Int16(truncatingIfNeeded: self.weightedDeltaX), Int16(truncatingIfNeeded: self.weightedDeltaY), Int16(self.superViewWidth), Int16(self.superViewHeight))
                        if reachedEdgeMask>0 {
                            self.handleMousePadButtonActionUp()
                            self.absMousePaused = true
                            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                                LiSendMousePositionEvent(Int16(self.superViewWidth)/2, Int16(self.superViewHeight)/2, Int16(self.superViewWidth), Int16(self.superViewHeight))
                                self.handleMousePadButtonActionDown()
                                self.absMousePaused = false
                            }
                        }
                    }
                }
                self.updateTouchLocation(touch: touch)
                break
            case "ABSMOUSEPAD":
                let touchLocation = touch.location(in: self.superview)
                LiSendMousePositionEvent(Int16(touchLocation.x), Int16(touchLocation.y), Int16(self.superViewWidth), Int16(self.superViewHeight))
                break
            case "LSWHEEL", "RSWHEEL":
                self.handleStickWheelMove(touch: touch)
            case "LSPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaX = 1
                    self.weightedOffsetX = self.offsetX * self.sensitivityFactorX
                    self.weightedOffsetY = self.offsetY * self.sensitivityFactorY
                    self.sendLeftStickTouchPadEvent(weightedTouchX: self.weightedOffsetX, weightedTouchY: self.weightedOffsetY, circulate: true)
                }
                if widgetType == WidgetTypeEnum.touchPad {updateStickIndicator()}
                self.updateTouchLocation(touch: touch)
            case "RSPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaX = 1
                    self.weightedOffsetX = self.offsetX * self.sensitivityFactorX
                    self.weightedOffsetY = self.offsetY * self.sensitivityFactorY
                    self.sendRightStickTouchPadEvent(weightedTouchX: self.weightedOffsetX, weightedTouchY: self.weightedOffsetY, circulate: true)
                }
                if widgetType == WidgetTypeEnum.touchPad {updateStickIndicator()}
                self.updateTouchLocation(touch: touch)
            case "LSVPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaX = Int(self.deltaX*self.VectorStickFactor*self.sensitivityFactorX)
                    self.weightedDeltaY = Int(self.deltaY*self.VectorStickFactor*self.sensitivityFactorY)
                    if self.firstTouchMoved {
                        self.sendLeftStickTouchPadEvent(weightedTouchX: CGFloat(self.weightedDeltaX), weightedTouchY: CGFloat(self.weightedDeltaY))
                    }
                    self.updateTouchLocation(touch: touch)
                }
            case "RSVPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaX = Int(self.deltaX*self.VectorStickFactor*self.sensitivityFactorX)
                    self.weightedDeltaY = Int(self.deltaY*self.VectorStickFactor*self.sensitivityFactorY)
                    if self.firstTouchMoved {
                        self.sendRightStickTouchPadEvent(weightedTouchX: CGFloat(self.weightedDeltaX), weightedTouchY: CGFloat(self.weightedDeltaY))
                    }
                    self.updateTouchLocation(touch: touch)
                }
            case "LTPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaY = 1
                    self.sendLeftTriggerTouchPadEvent(inputY: -self.offsetY*4.5*self.sensitivityFactorY)
                    self.updateTouchLocation(touch: touch)
                }
            case "RTPAD":
                DispatchQueue.global(qos: .userInteractive).async {
                    self.weightedDeltaY = 1
                    self.sendRightTriggerTouchPadEvent(inputY: -self.offsetY*4.5*self.sensitivityFactorY)
                    self.updateTouchLocation(touch: touch)
                }
            case "DPAD", "WASDPAD", "ARROWPAD":
                self.weightedDeltaX = 1
                handleLrudTouchMove()
                self.updateTouchLocation(touch: touch)
            case "MOUSEWHEEL","WHEEL":
                self.weightedDeltaY = Int(self.deltaY*7.5*self.sensitivityFactorY)
                self.weightedDeltaX = Int(self.deltaX*7.5*self.sensitivityFactorX)
                if firstTouchMoved {
                    if abs(weightedDeltaY)>abs(weightedDeltaX) {
                        LiSendHighResScrollEvent(Int16(self.weightedDeltaY))
                    }
                    else {
                        LiSendHighResHScrollEvent(-Int16(self.weightedDeltaX))
                    }
                }
                self.updateTouchLocation(touch: touch)
            case "DISCRETEWHEEL", "DSWHEEL":
                let currentLocation = touch.location(in: self)
                tickFlag = (tickFlag+1)%UInt8(CGFloat(tickCycle)/abs(sensitivityFactorY))
                var delta = self.deltaY
                self.weightedDeltaY = 1
                if delta==0 {self.weightedDeltaY = 0}
                if delta==0 {delta=self.touchBeganLocation.y-currentLocation.y}
                delta = delta * CGFloat(copysign(1.0, sensitivityFactorY))
                if tickFlag == 1, delta != 0 {LiSendScrollEvent(delta > 0 ? -3 : 3)}
                // self.latestTouchLocation = currentLocation
                self.updateTouchLocation(touch: touch)
            default:
                break
            }
        }
        if activeTouchesCount == 2 {
            self.getVector(touch: touch)
            switch self.touchPadString{
            case "MOUSEPAD":
                if self.mouseButtonAction == .hovering, firstTouchMoved {
                    mousePointerMoved = false
                    let touchesArr = Array(touches)
                    let vector = UITouchUtil.midPointVector(between: touchesArr.first, and: touchesArr.last, in: self)
                    self.scrollEventSent = true
                    if abs(vector.dx) > 1.2*abs(vector.dy) {
                        LiSendHighResHScrollEvent(-Int16(vector.dx*5))
                    }
                    else {
                        LiSendHighResScrollEvent(Int16(vector.dy*5))
                    }
                }
            default: break
            }
        }
        if self.widgetType == WidgetTypeEnum.touchPad && self.touchPadString == "DS4TOUCH" {
            self.handleControllerTouchesMove(touches: touches)
        }
        if self.widgetType == WidgetTypeEnum.touchPad && self.touchPadString == "MAGNIFIER" {
            OnScreenWidgetView.profileChangedDuringStreaming = true
            self.handleMagnifierPadMove(touches: touches, event: event)
        }
    }
    
    private func handleMagnifierPadMove(touches: Set<UITouch>, event: UIEvent?){
        guard let event = event else { return }
        let currentTouches = Array(UITouchUtil.touches(in: self, from: event))
        self.functionalWidgetDelegate?.setMagnifierViewportInteractionEnabled(true)

        switch currentTouches.count {
        case 1:
            guard let touch = currentTouches.first else { return }
            var vector = UITouchUtil.vector(of: touch, in: self)
            let moveHorizontally = abs(vector.dx) > abs(vector.dy)
            vector = CGVector(dx: moveHorizontally ? vector.dx : 0, dy: moveHorizontally ? 0 : vector.dy)
            let translation = CGVector(
                dx: vector.dx * self.sensitivityFactorX,
                dy: vector.dy * self.sensitivityFactorY
            )
            self.functionalWidgetDelegate?.magnifierMoveStreamView(translation: translation)
            magnifierOnboardingProbe?.magnifierDidMove(touchCount: 1, translation: translation, pinchDelta: 0)
        case 2:
            let touch1 = currentTouches[0]
            let touch2 = currentTouches[1]
            let translationVector = UITouchUtil.midPointVector(between: touch1, and: touch2, in: self)
            let pinchDelta = (UITouchUtil.distance(between: touch1, and: touch2, in: self)
                              - UITouchUtil.previousDistance(between: touch1, and: touch2, in: self))
            let translation = CGVector(
                dx: translationVector.dx * self.sensitivityFactorX,
                dy: translationVector.dy * self.sensitivityFactorY
            )
            self.functionalWidgetDelegate?.magnifierMoveStreamView(
                translation: translation,
                pinchDelta: pinchDelta * self.sensitivityFactorX
            )
            magnifierOnboardingProbe?.magnifierDidMove(touchCount: 2, translation: translation,
                                                      pinchDelta: pinchDelta * self.sensitivityFactorX)
        default:
            break
        }
    }
    
    private func handleMousePadButtonActionUp(touch:UITouch?=nil){
        let onboardingSession = mousepadOnboardingSession()
        if let touch = touch {
            let touchLocation = touch.location(in: self.superview)
             switch touchPadString {
             case "ABSMOUSEPAD":
                 LiSendMousePositionEvent(Int16(touchLocation.x), Int16(touchLocation.y), Int16(self.superViewWidth), Int16(self.superViewHeight))
             default:
                 break
             }
        }
        
        DispatchQueue.global(qos: .default).asyncAfter(deadline: .now() + self.mouseButtonActionDelay) {
            guard self.withMousepadOnboardingSession(onboardingSession, perform: {}) else { return }
            switch self.mouseButtonAction{
            case .leftButtonDown:
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
            case .middleButtonDown:
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_MIDDLE)
            case .rightButtonDown:
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_RIGHT)
            case .hovering:
                if !self.mousePointerMoved && !self.quickDoubleTapDetected {self.sendLongMouseLeftButtonClickEvent(onboardingSession: onboardingSession)} // deal with single tap(click)
                if self.quickDoubleTapDetected { //deal with quick double tap
                    LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT) //must release the button anyway, because the button is likely being held down since the long click turned into a dragging event.
                    if !self.mousePointerMoved {self.sendShortMouseLeftButtonClickEvent(onboardingSession: onboardingSession)}
                    self.quickDoubleTapDetected = false
                }
                self.mousePointerMoved = false // reset this flag
            case .noClick:
                // quickDoubleTapDetected = false
                break
            default:
                break
            }
        }
    }
    
    
    private func handleMousePadButtonActionDown(touch:UITouch?=nil){
        let onboardingSession = mousepadOnboardingSession()
        if let onboardingSession {
            let detected = quickDoubleTapDetected
            let previousTapInterval = onboardingPreviousTapInterval
            DispatchQueue.main.async {
                guard self.mousepadOnboardingSession() == onboardingSession else { return }
                Self.onboardingProbe?.onboardingMousepadTouchDown(in: self, quickDoubleTapDetected: detected,
                                                                previousTapInterval: previousTapInterval)
            }
        }
        DispatchQueue.global(qos: .default).asyncAfter(deadline: .now() + self.mouseButtonActionDelay) {
            switch self.mouseButtonAction{
            case .leftButtonDown:
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
            case .middleButtonDown:
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_MIDDLE)
            case .rightButtonDown:
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_RIGHT)
            case .noClick:
                if self.quickDoubleTapDetected && !self.comboButtonStrings.isEmpty {
                    self.showl3r3Indicator()
                    self.sendComboButtonsDownEvent(comboStrings: self.comboButtonStrings)
                }
            case .hovering:
                break
            default:
                break
            }
        }
        
        if let touch = touch {
            let touchLocation = touch.location(in: self.superview)
             switch touchPadString {
             case "ABSMOUSEPAD":
                 LiSendMousePositionEvent(Int16(touchLocation.x), Int16(touchLocation.y), Int16(self.superViewWidth), Int16(self.superViewHeight))
             default:
                 break
             }
        }
    }
    
    private func handleMotionControlButtonDown(){
        TipDialogCoordinator.probeStream(.gyroButton, in: parentViewController)
        switch self.motionControlButtonString {
        case "GYRO":
            self.motionHandler?.startMotionControlByOnScreenButton(self, yawFactor: yawFactor, pitchFactor: pitchFactor, rollFactor: rollFactor)
            if !ControllerUtil.gamepadArrivalReported {ControllerUtil.gamepadArrivalReported = oscProfile.mapGyroTo == .mapGyroToControllerStick}
        case "GYROPAUSE":
            self.motionHandler?.stopMotionUpdate(interruptNoneGyroInput:false)
            if !ControllerUtil.gamepadArrivalReported {ControllerUtil.gamepadArrivalReported = oscProfile.mapGyroTo == .mapGyroToControllerStick}
            break
        case "ACCEL":
            break
        case "MOTION":
            break
        default:
            break
        }
    }
    
    private func handleMotionControlButtonUp(){
        switch self.motionControlButtonString {
        case "GYRO":
            if let gyroStarter = motionHandler?.motionStarter as? OnScreenWidgetView, self === gyroStarter {
                self.forEachWidget{ widget in
                    if widget.motionControlButtonString != "GYRO" || widget === self {return}
                    if(widget.buttonMode == .tapToToggle && widget.logicallyDown) {
                        widget.buttonUpVisualEffect()
                        widget.tapToToggleFlag = !widget.tapToToggleFlag
                    }
                }
                self.motionHandler?.stopMotionUpdate(interruptNoneGyroInput: false)
                self.motionHandler?.motionStarter = nil
            }
            else {
                if self.motionHandler?.motionStarter != nil {
                    if let gyroStarter = motionHandler?.motionStarter as? OnScreenWidgetView {
                        self.motionHandler?.startMotionControlByOnScreenButton(self, yawFactor: gyroStarter.yawFactor, pitchFactor: gyroStarter.pitchFactor, rollFactor: gyroStarter.rollFactor)
                    }
                }
            }
        case "GYROPAUSE":
            if self.motionHandler?.motionStarter != nil {
                self.motionHandler?.startMotionControlByOnScreenButton(self, yawFactor: motionHandler?.widgetYawFactor ?? 0, pitchFactor: motionHandler?.widgetPitchFactor ?? 0, rollFactor: motionHandler?.widgetRollFactor ?? 0)
            }
        case "ACCEL":
            break
        case "MOTION":
            break
        default:
            break
        }
    }
    
    private func handleFunctionalButtonDown(){
        if autoDockIsDocked {return}
        switch self.functionalButtonString {
        case "FOLDER":
            if self.buttonMode != .slideAndHold {break}
            // GenericUtils.handleSlideAndHoldFolderButtonTip(in: self.parentViewController)
            self.folded = false
            OnScreenWidgetView.set(folded: false, for: self)
        case "ABSTCHDRAG":
            let mouseButton = CommandManager.mouseButtonMappings[Set(self.comboButtonStrings).intersection(CommandManager.mouseButtonMappings.keys).first ?? "MLEFT"] ?? BUTTON_LEFT
            print("mouseButton \(mouseButton)");
            self.functionalWidgetDelegate?.alterAbsTouchDragWith(mouseButton:mouseButton)
        case "PENCILHOVER":
            if !self.isPencilProEnabled() {break}
            self.functionalWidgetDelegate?.enablePencilHover()
        case "PUSHTOTALK":
#if !os(tvOS)
            let redirectMic = DataManager().getSettings()?.redirectMic ?? false
            guard GenericUtils.canActivatePushToTalk(in: self.parentViewController, redirectMic: redirectMic) else { return }
            pushToTalkActivated = true
            MicHandler.requestPermission { granted in
                guard granted else {
                    MicHandler.requestPermission(nil)
                    return
                }
            }
#endif
            MicHandler.sharedInstance?.setMicMuted(false)
        default:
            break
        }
    }
    
#if !os(tvOS)
    private var pushToTalkActivated = false
#endif
    private var movableButtonReleased:Bool = true
    private func moveableButtonLongPressed() -> Bool{
        return !movableButtonReleased && CACurrentMediaTime() - self.touchTapTimeStamp > 0.05
    }
        
    private func handleFunctionalButtonUp(event: UIEvent? = nil){
        // print("handleFunctionalButtonUp \(self.widgetLabel), event Empty: \(String(describing: event)), \(CACurrentMediaTime())")
        if autoDockIsDocked {return}
        if firstTouchMoved {return}
        /*
        if buttonMode == .movable {
            if moveableButtonLongPressed() && !UITouchUtil.touches(in: self, from: event).isEmpty {return}
            switch self.functionalButtonString {
            // case "FOLDER":
            //    self.folded = !self.folded
            //    OnScreenWidgetView.set(folded: self.folded, for: self)
            default:
                break
            }
        } */

        switch self.functionalButtonString {
        case "FOLDER":
            self.folded = !self.folded
            OnScreenWidgetView.set(folded: self.folded, for: self)
        case "SETTINGS":
            temporaryDisableFolderButtonAnimation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.functionalWidgetDelegate?.expandSettingsView()
            }
        case "DISCONNECT":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.functionalWidgetDelegate?.disconnectRemoteSession()
            }
        case "QUITAPP":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.functionalWidgetDelegate?.disconnectAndQuitApp()
            }
        case "TOOLBOX":
            self.functionalWidgetDelegate?.bringUpToolboxMenu()
        case "PIP":
            self.functionalWidgetDelegate?.enterPip()
        case "WIDGETTOOL":
            temporaryDisableFolderButtonAnimation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.functionalWidgetDelegate?.openWidgetLayoutTool()
            }
        case "PROFILES","WIDGETPROFILES":
            temporaryDisableFolderButtonAnimation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.functionalWidgetDelegate?.openWidgetProfileTable(pickProfile: false)
            }
        case "PICKPROFILE","PICKPRFL":
            temporaryDisableFolderButtonAnimation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.functionalWidgetDelegate?.openWidgetProfileTable(pickProfile: true)
            }
        case "SOFTKEYBOARD":
            self.functionalWidgetDelegate?.bringUpSoftKeyboard()
        case "ABSTCHDRAG":
            self.functionalWidgetDelegate?.alterAbsTouchDragWith(mouseButton:BUTTON_LEFT)
        case "GAMEPADOVERLAY":
            self.gamepadOverlayButtonUp()
        case "PUSHTOTALK":
#if !os(tvOS)
            guard pushToTalkActivated else { return }
            pushToTalkActivated = false
#endif
            MicHandler.sharedInstance?.setMicMuted(true)
#if !os(tvOS)
        case "PENCILHOVER":
            if !self.isPencilProEnabled() {break}
            self.functionalWidgetDelegate?.disablePencilHover()
        case "HOSTFILECOPY":
            FoundationClipboardUI.toggleFileSyncForSession()
        case "SENDFILES":
            temporaryDisableFolderButtonAnimation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                FoundationClipboardUI.sendFiles()
            }
        case "DISABLETOUCH":
            if let streamFrameVC = StreamFrameViewController.sharedInstance() {
                streamFrameVC.touchDisabled = !streamFrameVC.touchDisabled
                self.functionalWidgetDelegate?.handleTouchDisableButtonUp()
            }
        case "NOSINGLETOUCH":
            if !self.isPencilProEnabled() {break}
            if let streamFrameVC = StreamFrameViewController.sharedInstance() {
                streamFrameVC.singleTouchDisabled = !streamFrameVC.singleTouchDisabled
                self.functionalWidgetDelegate?.handleDisableSingleTouchButtonUp()
            }
        case "DISABLETILT":
            if !self.isPencilProEnabled() {break}
            if let pencilHandler = PencilHandler.shared {
                pencilHandler.disableTilt = !pencilHandler.disableTilt
            }
        case "BRUSH":
            if !self.isPencilProEnabled() {break}
            var brushShortcut = self.cmdString.replacingOccurrences(of: "BRUSH+", with: "")
            brushShortcut = brushShortcut.replacingOccurrences(of: "BRUSH", with: "")
            self.functionalWidgetDelegate?.replaceBrush(shortcut: brushShortcut)
        case "ERASER":
            if !self.isPencilProEnabled() {break}
            var eraserShortcut = self.cmdString.replacingOccurrences(of: "ERASER+", with: "")
            eraserShortcut = eraserShortcut.replacingOccurrences(of: "ERASER", with: "")
            self.functionalWidgetDelegate?.replaceEraser(shortcut: eraserShortcut)
        case "PRESSURECURVE":
            if ["com.voidlink.iOS"
                , "com.voidlinkextreme.iOS"
                , "com.voidlink.tf.debug10.iOS"
            ].contains(Bundle.main.bundleIdentifier) && PublicUtils.isIPad {
                self.functionalWidgetDelegate?.presentPressureCurveVC()
            }
        case "RESTARTONBOARDING":
            let controller = functionalWidgetDelegate as? StreamFrameViewController
            // Finish the current button/folder release before installing a new mask.
            DispatchQueue.main.async { [weak controller] in
                controller?.restartStreamWidgetOnboarding()
            }
#endif
        default:
            break
        }
        
        if self.hasNonEditableLabel {
            self.setupAtrributedText()
        }
    }
        
    @objc static var gamepadOverlayFLag:Bool = false
    private func gamepadOverlayButtonUp(){
#if os(tvOS)
        OnScreenWidgetView.gamepadOverlayFLag = false
#else
        self.relocatedDuringStreaming = true
        OnScreenWidgetView.gamepadOverlayFLag = !OnScreenWidgetView.gamepadOverlayFLag
        self.setupAtrributedText()
        if #available(iOS 13.0, *) {
            self.functionalWidgetDelegate?.toggleGamepadOverlay(overlayEnabled: OnScreenWidgetView.gamepadOverlayFLag)
        }
#endif
    }

    private func temporaryDisableFolderButtonAnimation(){
        OnScreenWidgetView.disableFolderAnimation(for: 0.17)
    }
    
    private func clearRightStickTouchPadFlag(delay:TimeInterval = 0){
        DispatchQueue.global().asyncAfter(deadline: .now() + delay){ [self] in
            if !hasInertia {stickOffsetVector = .zero}
            let mixRightStickInputToGyro = (oscProfile.mapGyroTo == .mapGyroToControllerStick
                                            && oscProfile.yawPitchToRightStick)
            if !mixRightStickInputToGyro || self.motionHandler?.gyroMixInputStarted() != true {
                self.onScreenControls?.clearRightStickTouchPadFlag()
            }
            self.motionHandler?.mixOnScreenRightStickAndGyroInput(x: 0, y: 0)
        }
    }
    
    private func clearLeftStickTouchPadFlag(delay:TimeInterval = 0){
        DispatchQueue.global().asyncAfter(deadline: .now() + delay){ [self] in
            if !hasInertia {stickOffsetVector = .zero}
            let mixLeftStickInputToGyro = (oscProfile.mapGyroTo == .mapGyroToControllerStick
                                           && oscProfile.rollToLeftStick)
            if !mixLeftStickInputToGyro || self.motionHandler?.gyroMixInputStarted() != true {
                self.onScreenControls?.clearLeftStickTouchPadFlag()
            }
            self.motionHandler?.mixOnScreenLeftStickAndGyroInput(x: 0, y: 0)
        }
    }
    
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { synchronizeTouchTrackpoints(touches, with: event, ending: true) }
        if widgetType == .touchPad, !Self.editMode || nativeMousepadGestureActive {
            switch touchPadString {
            case "MAGNIFIER":
                if handleMagnifierOnboardingTouch(touches, phase: .cancelled) { return }
                magnifierOnboardingProbe?.magnifierTouchesChanged(count: 0, cancelled: true)
            case "MOUSEPAD":
                if handleNativeMousepadTouches(touches, with: event, phase: .cancelled) { return }
                #if !os(tvOS)
                finishMousepadHold(cancelled: true)
                #endif
            default:
                break
            }
        }
        touchesEnded(touches, with: event)
    }
    
    private func inertiaEnabled() -> Bool {
        return self.decelerationRateX > 0.50001 || self.decelerationRateY > 0.50001
    }
    
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { synchronizeTouchTrackpoints(touches, with: event, ending: true) }
        self.touchBegan = false
        // super.touchesEnded(touches, with: event)
                
        if widgetType == .touchPad, !Self.editMode || nativeMousepadGestureActive {
            switch touchPadString {
            case "MAGNIFIER":
                if handleMagnifierOnboardingTouch(touches, phase: .ended) { return }
                magnifierOnboardingProbe?.magnifierTouchesChanged(count: UITouchUtil.touches(in: self, from: event)
                    .filter { $0.phase != .ended && $0.phase != .cancelled }.count, cancelled: false)
            case "MOUSEPAD":
                if handleNativeMousepadTouches(touches, with: event, phase: .ended) { return }
                #if !os(tvOS)
                finishMousepadHold(cancelled: false)
                #endif
            default:
                break
            }
        }

        if Self.editMode { self.parentViewController?.touchesEnded(touches, with: event) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        

        if !(CommandManager.mousePadWithButtonActions.contains(self.touchPadString) && self.mouseButtonAction != .noClick) {quickDoubleTapDetected = false} //do not reset this flag here in mousePad mode with button actions

        self.activeTouchesCount = UITouchUtil.touches(in: self, from: event).count // this will counts all valid touches within the self widgetView, and excludes touches in other widgetViews
        
        
        // deal with pure MOUSPAD first
        if !OnScreenWidgetView.editMode && self.widgetType == WidgetTypeEnum.touchPad && CommandManager.mousePadWithButtonActions.contains(self.touchPadString) && activeTouchesCount == 1 && !twoTouchesDetected {
            self.handleMousePadButtonActionUp()
        }
        if !OnScreenWidgetView.editMode && self.widgetType == WidgetTypeEnum.touchPad && CommandManager.mousePadWithButtonActions.contains(self.touchPadString) && twoTouchesDetected && touches.count == activeTouchesCount { // need to enable multi-touch first
            // touches.count == allCapturedTouchesCount means allfingers are lifting
            if self.mouseButtonAction == MouseButtonAction.hovering, !scrollEventSent {self.sendMouseRightButtonClickEvent()}
        }
        
        // then other types of pads or buttons with touchPad function
        if !OnScreenWidgetView.editMode && !self.touchPadString.isEmpty {
            switch self.touchPadString{
            case "LSWHEEL":
                self.clearLeftStickTouchPadFlag(delay: 0.008)
                self.setHiddenForStickWheelLayer(hidden: true)
            case "RSWHEEL":
                self.clearRightStickTouchPadFlag(delay: 0.008)
                self.setHiddenForStickWheelLayer(hidden: true)
            case "LSPAD":
                if self.inertiaEnabled() {
                    self.getVector(touch: touches.first!)
                    self.weightedOffsetX = self.offsetX * self.sensitivityFactorX
                    self.weightedOffsetY = self.offsetY * self.sensitivityFactorY
                    self.inertialScroller.vector = CGVector(dx: weightedOffsetX, dy: weightedOffsetY)
                    if self.inertialScroller.handler == nil {
                        self.inertialScroller.handler = {
                            self.sendLeftStickTouchPadEvent(weightedTouchX: self.inertialScroller.vector.dx, weightedTouchY: self.inertialScroller.vector.dy, circulate: true)
                        }
                    }
                    self.inertialScroller.timer?.restart()
                }
                else {self.clearLeftStickTouchPadFlag(delay: 0.008)}
                if widgetType == WidgetTypeEnum.touchPad {self.resetStickIndicator()}
            case "RSPAD":
                if self.inertiaEnabled() {
                    self.getVector(touch: touches.first!)
                    self.weightedOffsetX = self.offsetX * self.sensitivityFactorX
                    self.weightedOffsetY = self.offsetY * self.sensitivityFactorY
                    self.inertialScroller.vector = CGVector(dx: weightedOffsetX, dy: weightedOffsetY)
                    if self.inertialScroller.handler == nil {
                        self.inertialScroller.handler = {
                            self.sendRightStickTouchPadEvent(weightedTouchX: self.inertialScroller.vector.dx, weightedTouchY: self.inertialScroller.vector.dy, circulate: true)
                        }
                    }
                    self.inertialScroller.timer?.restart()
                }
                else {self.clearRightStickTouchPadFlag(delay: 0.008)}
                if widgetType == WidgetTypeEnum.touchPad {self.resetStickIndicator()}
            case "LSVPAD":
                if self.inertiaEnabled() {
                    if(!firstTouchMoved) {self.inertialScroller.vector = CGVector(dx: 0, dy: 0)}
                    if self.inertialScroller.handler == nil {
                        self.inertialScroller.handler = {
                            let weightedDeltaX = self.inertialScroller.vector.dx*self.VectorStickFactor*self.sensitivityFactorX
                            let weightedDeltaY = self.inertialScroller.vector.dy*self.VectorStickFactor*self.sensitivityFactorY
                            self.sendLeftStickTouchPadEvent(weightedTouchX: weightedDeltaX, weightedTouchY: weightedDeltaY)
                        }
                    }
                    self.inertialScroller.timer?.restart()
                }
                else {self.clearLeftStickTouchPadFlag(delay: 0.008)}
            case "RSVPAD":
                if self.inertiaEnabled() {
                    if(!firstTouchMoved) {self.inertialScroller.vector = CGVector(dx: 0, dy: 0)}
                    if self.inertialScroller.handler == nil {
                        var synthesizedDeltaX:CGFloat = 0
                        var synthesizedDeltaY:CGFloat = 0
                        self.inertialScroller.handler = { [self] in
                            let weightedScrollerVector = CGVector(dx: self.inertialScroller.vector.dx*self.VectorStickFactor*self.sensitivityFactorX, dy: self.inertialScroller.vector.dy*self.VectorStickFactor*self.sensitivityFactorY)

                            if ((self.motionHandler?.gyroMixInputStarted()) == true) {
                                let normailizedGyroVector = CGVector(dx: self.stickOffsetToWeightedTouchInput(offset: self.motionHandler?.gyroToStickOffset.dx ?? 0), dy: -self.stickOffsetToWeightedTouchInput(offset: self.motionHandler?.gyroToStickOffset.dy ?? 0))
                                
                                let xConvergent = normailizedGyroVector.dx.sign != weightedScrollerVector.dx.sign && abs(normailizedGyroVector.dx) <= abs(weightedScrollerVector.dx)
                                let yConvergent = normailizedGyroVector.dy.sign != weightedScrollerVector.dy.sign && abs(normailizedGyroVector.dy) <= abs(weightedScrollerVector.dy)
                                
                                synthesizedDeltaX = xConvergent ? normailizedGyroVector.dx + weightedScrollerVector.dx : weightedScrollerVector.dx
                                synthesizedDeltaY = yConvergent ? normailizedGyroVector.dy + weightedScrollerVector.dy : weightedScrollerVector.dy

                                self.inertialScroller.vector.dx = synthesizedDeltaX/(self.VectorStickFactor*self.sensitivityFactorX)
                                self.inertialScroller.vector.dy = synthesizedDeltaY/(self.VectorStickFactor*self.sensitivityFactorY)
                            }
                            self.sendRightStickTouchPadEvent(weightedTouchX: weightedScrollerVector.dx, weightedTouchY: weightedScrollerVector.dy)
                        }
                    }
                    self.inertialScroller.timer?.restart()
                }
                else {self.clearRightStickTouchPadFlag(delay: 0.008)}
            case "TRACKBALL":
                if activeTouchesCount == 1, self.inertiaEnabled() {
                    if(mousePointerMoved){
                        self.startTrackballMomentum()
                        mousePointerMoved = false //reset flag
                    }
                    else{
                        self.stopTrackballMomentum()
                    }
                }
            case "LTPAD":
                self.onScreenControls?.updateLeftTrigger(0x00)
            case "RTPAD":
                self.onScreenControls?.updateRightTrigger(0x00)
            case "WASDPAD":
                self.stickWheelAxis.isHidden = usesStyledDirectionPad || touchPointAnchored
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["W"]!,Int8(KEY_ACTION_UP), 0)
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["A"]!,Int8(KEY_ACTION_UP), 0)
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["S"]!,Int8(KEY_ACTION_UP), 0)
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["D"]!,Int8(KEY_ACTION_UP), 0)
            case "ARROWPAD":
                self.stickWheelAxis.isHidden = usesStyledDirectionPad || touchPointAnchored
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["LEFT_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["RIGHT_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["UP_ARROW"]!,Int8(KEY_ACTION_UP), 0)
                LiSendKeyboardEvent(CommandManager.keyboardButtonMappings["DOWN_ARROW"]!,Int8(KEY_ACTION_UP), 0)
            case "DPAD":
                self.stickWheelAxis.isHidden = usesStyledDirectionPad || touchPointAnchored
                DispatchQueue.global().asyncAfter(deadline: .now() + 0){
                    self.onScreenControls?.releaseControllerButton(LEFT_FLAG)
                    self.onScreenControls?.releaseControllerButton(RIGHT_FLAG)
                    self.onScreenControls?.releaseControllerButton(UP_FLAG)
                    self.onScreenControls?.releaseControllerButton(DOWN_FLAG)
                }
            case "DS4TOUCH":
                self.handleControllerTouchesUp(touches: touches)
            case "MAGNIFIER":
                self.functionalWidgetDelegate?.setMagnifierViewportInteractionEnabled(false)
            default:
                break
            }
            if self.widgetType == .touchPad {
                self.handleButtonUp()
            }
        }
                
        if !OnScreenWidgetView.isTweakingHighlight {
            if CommandManager.stickTouchPads.contains(touchPadString){
                self.l3r3Indicator.isHidden = true
            }
            
            if CommandManager.directionPads.contains(touchPadString){
                self.upIndicator.isHidden = true
                self.downIndicator.isHidden = true
                self.leftIndicator.isHidden = true
                self.rightIndicator.isHidden = true
                self.anchorBall.isHidden = true
                self.sprintSign.isHidden = true
                self.walkSign.isHidden = true
                if usesStyledDirectionPad {
                    gamingWidget.updateDirectionPad(offset: .zero, directions: [], active: false)
                }
            }
            
            if CommandManager.verticalTouchPads.contains(touchPadString){
                self.l3r3Indicator.isHidden = true
            }
            
            if CommandManager.mousePadWithButtonActions.contains(self.touchPadString) && self.mouseButtonAction == .noClick {
                self.l3r3Indicator.isHidden = true
            }
        }
                                
        if !OnScreenWidgetView.editMode && !self.pressCmdString.contains("+") && (!self.comboButtonStrings.isEmpty || !self.comboButtonStringsAfterRelease.isEmpty) { // if the command(keystring contains "+", it's a legacy multi-key command
            // print("self.comboButtonStrings \(self.comboButtonStrings),\(CACurrentMediaTime())")
            if self.buttonMode == .slideToToggle || self.buttonMode == .slideAndHold {
                self.handleFingerUpAfterSliding(touches: touches, event: event)
                setLock.lock()
                self.capturedTouches.minus(touches)
                setLock.unlock()
            }
        }
        
        if !OnScreenWidgetView.editMode && (self.buttonMode != .tapToToggle
            && self.buttonMode != .slideToToggle
            && self.buttonMode != .slideAndHold
            && self == touches.first?.view) {self.handleFingerUpOrSlideout(event:event)}
        
        if !OnScreenWidgetView.editMode && (self.buttonMode == .movable || self.temporarilyMovable) {
            movableButtonReleased = true
            OnScreenWidgetView.removeStreamViewGuidelines()
            for sequence in self.sequenceSet {
                let widget = OnScreenWidgetView.mapping[sequence]
                if widget?.isHidden == true {widget?.center = self.center}
            }
        }
        

        
        // clear generic bool flags for streaming mode
        self.temporarilyMovable = false
        if touches.count == activeTouchesCount {
            twoTouchesDetected = false
            scrollEventSent = false
        }
        
        CATransaction.commit()
        
        if OnScreenWidgetView.editMode {
            storedCenter = center // Update initial center for next movement
            if center != layoutChanges.last {
                layoutChanges.append(center)
            }
            if self.isFolder, self.bulkMoveEnabled {
                for sequence in self.sequenceSet {
                    guard let widget = OnScreenWidgetView.mapping[sequence] else {continue}
                    widget.layoutChanges.append(widget.storedCenter)
                }
            }
            
            if OnScreenWidgetView.capturer != nil {
                if firstTouchMoved {undoRelocation()}
                if let capturer = OnScreenWidgetView.capturer {
                    capturer.highlightBorder(highlighted: false)
                    OnScreenWidgetView.putWidget(self, into: capturer)
                }
            }

            guard let superview = superview else { return }
            
            // Deactivate existing constraints if necessary
            NSLayoutConstraint.deactivate(self.constraints)
            
            // Add new constraints based on the current center position
            translatesAutoresizingMaskIntoConstraints = true
            
            // Create new constraints
            let newLeadingConstraint = self.leadingAnchor.constraint(equalTo: superview.leadingAnchor, constant: self.frame.origin.x)
            let newTopConstraint = self.topAnchor.constraint(equalTo: superview.topAnchor, constant: self.frame.origin.y)
            
            // Activate the new location constraints
            NSLayoutConstraint.activate([newLeadingConstraint, newTopConstraint])
            
            // Trigger layout update
            superview.layoutIfNeeded()
            
            self.highlightBorder(highlighted: false)
            
            setupView(); //re-setup widgetView style
            
            if self.widgetType == WidgetTypeEnum.touchPad{
                switch self.touchPadString{
                case "LSPAD", "RSPAD":
                    self.showStickIndicator()
                    self.updateStickIndicator()
                default: break
                }
            }
        }
        
        if OnScreenWidgetView.capturer == nil, OnScreenWidgetView.editMode {
            if OnScreenWidgetView.isVerticallyAligned {
                self.center = CGPoint(x:OnScreenWidgetView.alignedX, y:self.center.y)
                self.storedCenter = self.center
                OnScreenWidgetView.isVerticallyAligned = false
            }
            if OnScreenWidgetView.isHorizontallyAligned {
                self.center = CGPoint(x:self.center.x, y:OnScreenWidgetView.alignedY)
                self.storedCenter = self.center
                OnScreenWidgetView.isHorizontallyAligned = false
            }
        }
        
        // clear bool flags for streaming & edit mode
        if touches.count == activeTouchesCount {
            firstTouchMoved = false
        }
        
        OnScreenWidgetView.capturer = nil
    }
    
    @objc public func setAutoTapIntervalByText(str: String){
        self.autoTapInterval = self.parseTimeToMilliseconds(str)
    }
    
    private func parseTimeToMilliseconds(_ input: String) -> Int {
        // 最大值：24小时对应的毫秒数
        let maxMilliseconds = 24 * 60 * 60 * 1000
        
        // 去除前后空白
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        
        let pattern = #"^(\d+)(ms|s|m)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) else {
            return 0
        }
        
        let valueRange = Range(match.range(at: 1), in: trimmed)!
        let valueString = String(trimmed[valueRange])
        guard let value = Int(valueString) else { return 0 }
        
        var unit = "ms"
        if let unitRange = Range(match.range(at: 2), in: trimmed) {
            unit = String(trimmed[unitRange])
        }
        
        var milliseconds: Int
        switch unit {
        case "ms":
            milliseconds = value
        case "s":
            milliseconds = value * 1000
        case "m":
            milliseconds = value * 60 * 1000
        default:
            return 0
        }
        
        // 小于 50 ms 的情况返回 0
        if milliseconds < 50 {
            return 0
        }
        
        // 限制最大值
        if milliseconds > maxMilliseconds {
            milliseconds = maxMilliseconds
        }
        
        return milliseconds
    }

    @objc public func getAutoTapIntervalStr() -> String {
        // 边界限制：小于50ms的当作0，超过24小时的限制为24小时
        let maxMilliseconds = 24 * 60 * 60 * 1000
        if autoTapInterval < 50 {
            return ""
        }
        let ms = min(autoTapInterval, maxMilliseconds)
        
        if ms % (60 * 1000) == 0 {
            // 整分钟
            return "\(ms / (60 * 1000))m"
        } else if ms % 1000 == 0 {
            // 整秒
            return "\(ms / 1000)s"
        } else {
            // 毫秒
            return "\(ms)ms"
        }
    }
    
    static private func setBorder(highlighted:Bool, in color:CGColor, for widget:OnScreenWidgetView){
        let highlighted = highlighted || widget == OnScreenWidgetView.capturer
        if highlighted {
            widget.layer.borderWidth = 3
            widget.layer.borderColor = color
        }
        else {
            widget.layer.borderWidth = widget.borderWidth
            widget.layer.borderColor = widget.defaultBorderColor
        }
    }
    
    private func highlightBorder(highlighted:Bool, color:CGColor? = nil) {
        if self.isFolder {
            OnScreenWidgetView.setBorder(highlighted: highlighted, in: UIColor.systemYellow.cgColor, for: self)
            self.forEachWidget{ widget in
                if self.sequenceSet.contains(widget.sequence) {
                    OnScreenWidgetView.setBorder(highlighted: highlighted, in: UIColor.systemYellow.cgColor, for: widget)
                }
            }
            return
        }
        
        OnScreenWidgetView.setBorder(highlighted: highlighted, in: color ?? standardHighlightColor.cgColor, for: self)
    }
    
    private func isPencilProEnabled() -> Bool {
#if os(tvOS)
        return false
#else
        if !(PencilHandler.shared?.pencilProEnabled ?? false) {
            IAPManager.shared.purchase(AddOnProduct.PencilProPack)
            return false
        }
        return true
#endif
    }
        
    // MARK: - Auto Dock
    private static let autoDockExposedEdgeLength: CGFloat = PublicUtils.isIPhone ? 70 : 90
    private static let autoDockExposedThickness: CGFloat = 17
    private static let autoDockVerticalInset: CGFloat = 12
    @objc var autoDockIdleDuration: TimeInterval = 0
    @objc var storedAutoDockIdleDuration: TimeInterval = 0
    private static let autoDockInitialAlpha: CGFloat = 0.8
    @objc var autoDockSettledAlpha: CGFloat = 0.2
    private static let autoDockSettledAlphaDelay: TimeInterval = 2
    private static let autoDockReturnDamping: CGFloat = 0.9
    private static let autoDockGoDamping: CGFloat = 0.82
    private typealias TouchesIMP = @convention(c) (AnyObject, Selector, Set<UITouch>, UIEvent?) -> Void
    private static var autoDockOriginalTouchesBeganIMP: TouchesIMP?
    private static var autoDockOriginalTouchesMovedIMP: TouchesIMP?
    private static var autoDockOriginalTouchesEndedIMP: TouchesIMP?
    private static var autoDockOriginalTouchesCancelledIMP: TouchesIMP?
    private static let autoDockSwizzlingInstalled: Void = {
        let cls: AnyClass = OnScreenWidgetView.self
        func swizzle(_ originalSelector: Selector, _ swizzledSelector: Selector) -> TouchesIMP? {
            guard let originalMethod = class_getInstanceMethod(cls, originalSelector),
                  let swizzledMethod = class_getInstanceMethod(cls, swizzledSelector) else { return nil }
            let originalIMP = unsafeBitCast(method_getImplementation(originalMethod), to: TouchesIMP.self)
            method_exchangeImplementations(originalMethod, swizzledMethod)
            return originalIMP
        }
        autoDockOriginalTouchesBeganIMP = swizzle(#selector(OnScreenWidgetView.touchesBegan(_:with:)), #selector(OnScreenWidgetView.vl_autoDock_touchesBegan(_:with:)))
        autoDockOriginalTouchesMovedIMP = swizzle(#selector(OnScreenWidgetView.touchesMoved(_:with:)), #selector(OnScreenWidgetView.vl_autoDock_touchesMoved(_:with:)))
        autoDockOriginalTouchesEndedIMP = swizzle(#selector(OnScreenWidgetView.touchesEnded(_:with:)), #selector(OnScreenWidgetView.vl_autoDock_touchesEnded(_:with:)))
        autoDockOriginalTouchesCancelledIMP = swizzle(#selector(OnScreenWidgetView.touchesCancelled(_:with:)), #selector(OnScreenWidgetView.vl_autoDock_touchesCancelled(_:with:)))
    }()
    
    private var autoDockTimer: Timer?
    // private var autoDockStoredCenter: CGPoint?
    private var autoDockDockedCenter: CGPoint?
    private var autoDockDockedToBottomEdge: Bool = false
    private var autoDockDistance: CGFloat = 3
    @objc var autoDockIsDocked: Bool = false
    @objc var autoDockEnabled: Bool = false
    private var autoDockSettledAlphaTimer: Timer?
    private var autoDockOriginalBoundsSize: CGSize = .zero
    
    private static func installAutoDockIfNeeded() {
        _ = autoDockSwizzlingInstalled
    }
    
    @objc private func vl_autoDock_touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if Self.onboardingProbe?.handleOnboardingTouch(in: self, touches: touches, phase: .began) == true { return }
        self.functionalWidgetDelegate?.startStreamViewInteractionTimer()
        guard autoDockEnabled else {
            OnScreenWidgetView.autoDockOriginalTouchesBeganIMP?(self, #selector(OnScreenWidgetView.touchesBegan(_:with:)), touches, event)
            return
        }
        if autoDockIsDocked {
            autoDockRestoreWidget(animated: false)
            return
        }
        autoDockStopCountdown()
        OnScreenWidgetView.autoDockOriginalTouchesBeganIMP?(self, #selector(OnScreenWidgetView.touchesBegan(_:with:)), touches, event)
    }
    
    @objc private func vl_autoDock_touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if Self.onboardingProbe?.handleOnboardingTouch(in: self, touches: touches, phase: .moved) == true { return }
        guard autoDockEnabled else {
            OnScreenWidgetView.autoDockOriginalTouchesMovedIMP?(self, #selector(OnScreenWidgetView.touchesMoved(_:with:)), touches, event)
            return
        }
        if autoDockIsDocked {
            return
        }
        autoDockStopCountdown()
        OnScreenWidgetView.autoDockOriginalTouchesMovedIMP?(self, #selector(OnScreenWidgetView.touchesMoved(_:with:)), touches, event)
    }
    
    @objc private func vl_autoDock_touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if Self.onboardingProbe?.handleOnboardingTouch(in: self, touches: touches, phase: .ended) == true { return }
        OnScreenWidgetView.autoDockOriginalTouchesEndedIMP?(self, #selector(OnScreenWidgetView.touchesEnded(_:with:)), touches, event)
        guard autoDockEnabled else { return }
        if OnScreenWidgetView.deferSlideGestureDueToAutoDockRestore {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02){
                OnScreenWidgetView.deferSlideGestureDueToAutoDockRestore = false
            }
        }
        autoDockRestartCountdownIfNeeded()
    }
    
    @objc private func vl_autoDock_touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if Self.onboardingProbe?.handleOnboardingTouch(in: self, touches: touches, phase: .cancelled) == true { return }
        OnScreenWidgetView.autoDockOriginalTouchesCancelledIMP?(self, #selector(OnScreenWidgetView.touchesCancelled(_:with:)), touches, event)
        guard autoDockEnabled else { return }
        autoDockRestartCountdownIfNeeded()
    }
    
    @objc public func setAutoDock(enabled: Bool) {
        autoDockEnabled = enabled
        if enabled {
            OnScreenWidgetView.installAutoDockIfNeeded()
            // autoDockRestartCountdownIfNeeded()
        }
        else {
            autoDockStopCountdown()
            autoDockStopSettledAlphaTimer()
            if autoDockIsDocked {
                // Restores both size and the undocked center. Restoring size again
                // would align the widget with the edge after it has returned.
                autoDockRestoreWidget(animated: false)
            }
            label.alpha = 1
            autoDockRestoreOriginalAlpha()
        }
    }
    
    @objc public func restartAutoDockCountdown() {
        guard autoDockEnabled else { return }
        autoDockRestartCountdownIfNeeded()
    }
    
    @objc public func cancelAutoDockCountdown() {
        autoDockStopCountdown()
    }
    
    @objc public func triggerAutoDockNow() {
        guard autoDockEnabled else { return }
        autoDockStopCountdown()
        autoDockWidgetToNearestEdge()
    }
    
    @objc public func restoreFromAutoDock(animated: Bool) {
        guard autoDockEnabled else { return }
        autoDockRestoreWidget(animated: animated)
    }
    
    @objc func autoDockStopCountdown() {
        autoDockTimer?.invalidate()
        autoDockTimer = nil
    }
    
    private func autoDockStopSettledAlphaTimer() {
        autoDockSettledAlphaTimer?.invalidate()
        autoDockSettledAlphaTimer = nil
    }
    
    private func autoDockRestoreOriginalAlpha() {
        alpha = widgetType == WidgetTypeEnum.touchPad ? 1 : 1
    }
    
    private func autoDockApplyTemporarySize() {
        // autoDockOriginalBoundsSize = bounds.size
        var adjustedFrame = frame
        if autoDockDockedToBottomEdge {
            adjustedFrame.size.width = OnScreenWidgetView.autoDockExposedEdgeLength
        }
        else {
            adjustedFrame.size.height = OnScreenWidgetView.autoDockExposedEdgeLength
        }
        frame = adjustedFrame.integral
        if shape == "round" {
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }
        else {
            setSquareWidgetCornerRadius()
        }
    }
    
    private func autoDockRestoreOriginalSize() {
        guard autoDockOriginalBoundsSize != .zero else { return }
        var adjustedFrame = frame
        adjustedFrame.size = autoDockOriginalBoundsSize
        frame = adjustedFrame.integral
        if let hostView = superview {
            if autoDockDockedToBottomEdge {
                frame.origin.y = hostView.bounds.height - frame.height
            }
            else {
                frame.origin.x = hostView.bounds.width - frame.width
            }
        }
        if shape == "round" {
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }
        else {
            setSquareWidgetCornerRadius()
        }
    }
    
    private func autoDockRestartCountdownIfNeeded() {
        autoDockStopCountdown()
        autoDockStopSettledAlphaTimer()
        guard !OnScreenWidgetView.editMode,
              autoDockEnabled,
              superview != nil,
              window != nil,
              !isHidden,
              // alpha > 0.01,
              !autoDockIsDocked else {
            return
        }
        autoDockTimer = Timer.scheduledTimer(withTimeInterval: autoDockIdleDuration, repeats: false) { [weak self] _ in
            self?.autoDockWidgetToNearestEdge()
        }
    }
    
    private func autoDockWidgetToNearestEdge() {
        guard autoDockEnabled else {return}
        
        autoDockIdleDuration = storedAutoDockIdleDuration
        
        self.functionalWidgetDelegate?.startStreamViewInteractionTimer()
        
        if !folded {
            restartAutoDockCountdown()
            return
        }
        // if hasUnfoldedSubfolders() {return}
        
        self.isUserInteractionEnabled = false
        
        if let deepstButton = OnScreenWidgetView.deepestButton,
           let anchor = foldedLayoutSiblingAnchor(for: deepstButton) {
            self.superview?.insertSubview(self, belowSubview: anchor)
        }
        
        guard let hostView = superview,
              !OnScreenWidgetView.editMode,
              autoDockEnabled,
              !autoDockIsDocked,
              !isHidden else {
            return
        }
        hostView.layoutIfNeeded()
        layoutIfNeeded()
        
        // autoDockStoredCenter = storedCenter
        let rightDistance = hostView.bounds.width - frame.maxX
        let bottomDistance = hostView.bounds.height - frame.maxY
        autoDockDistance = min(rightDistance, bottomDistance)
        autoDockDockedToBottomEdge = bottomDistance < rightDistance
        
        let targetFrame = autoDockTargetFrame(in: hostView.bounds)
        autoDockDockedCenter = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
        
        self.autoDockIsDocked = true
        UIView.animate(
            withDuration: Self.onboardingProbe != nil ? 0 : 0.1,
            delay: 0,
            usingSpringWithDamping: OnScreenWidgetView.autoDockGoDamping,
            initialSpringVelocity: Self.onboardingProbe != nil ? 0 : 0.35,
            options: [.allowUserInteraction, .curveEaseOut]
        ) {
            self.frame = targetFrame
            self.transform = CGAffineTransform(scaleX: 0.985, y: 0.985)
            
            if ControllerUtil.activeStreamingGCControllers.count > 0, !PublicUtils.iOS26Available {
#if !os(tvOS)
                self.parentViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
#endif
            }
            
        } completion: { _ in
            UIView.animate(withDuration: 0, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                self.autoDockApplyTemporarySize()
                self.transform = .identity
                self.label.alpha = 0
                self.alpha = OnScreenWidgetView.autoDockInitialAlpha
            } completion: { _ in
                self.isUserInteractionEnabled = true
                // self.superview?.bringSubviewToFront(self)
                self.autoDockStopSettledAlphaTimer()
                self.autoDockSettledAlphaTimer = Timer.scheduledTimer(withTimeInterval: OnScreenWidgetView.autoDockSettledAlphaDelay, repeats: false) { [weak self] _ in
                    guard let self, self.autoDockIsDocked else { return }
                    UIView.animate(withDuration: Self.onboardingProbe != nil ? 0 : 0.17, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                        self.isUserInteractionEnabled = true
                        self.alpha = PublicUtils.isTVOS ? 0 : self.autoDockSettledAlpha
                    }
                }
            }
        }
    }
    
    private func autoDockRestoreWidget(animated: Bool) {
        OnScreenWidgetView.deferScreenEdgeSysGesturesDueToOnScreenWidgets = true
#if !os(tvOS)
        self.parentViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
#endif
        guard autoDockIsDocked else {
            restartAutoDockCountdown()
            return
        }
        let restoreCenter = storedCenter
        OnScreenWidgetView.deferSlideGestureDueToAutoDockRestore = true
        autoDockStopCountdown()
        autoDockStopSettledAlphaTimer()
        autoDockRestoreOriginalSize()
        label.alpha = 1
        autoDockRestoreOriginalAlpha()
        
        let animations = {
            self.center = restoreCenter
            self.transform = .identity
        }
        
        let completion: (Bool) -> Void = { _ in
            self.autoDockDockedCenter = nil
            self.autoDockIsDocked = false
            self.restartAutoDockCountdown()
            if OnScreenWidgetView.autoDockRestoreInitByViewResize {
                OnScreenWidgetView.autoDockRestoreInitByViewResize = false
                OnScreenWidgetView.deferSlideGestureDueToAutoDockRestore = false
            }
            OnScreenWidgetView.deferScreenEdgeSysGesturesDueToOnScreenWidgets = false
        }
        
        if animated {
            UIView.animate(
                withDuration: autoDockDistance/(175/0.38),
                delay: 0,
                usingSpringWithDamping: OnScreenWidgetView.autoDockReturnDamping,
                initialSpringVelocity: 0.22,
                options: [.allowUserInteraction, .curveEaseOut],
                animations: animations,
                completion: {_ in
                    completion(true)
                }
            )
        }
        else {
            animations()
            completion(true)
        }
    }
    
    private func autoDockTargetFrame(in bounds: CGRect) -> CGRect {
        var targetFrame = frame
        if autoDockDockedToBottomEdge {
            targetFrame.origin.x = min(
                max(targetFrame.origin.x, OnScreenWidgetView.autoDockVerticalInset),
                bounds.width - targetFrame.width - OnScreenWidgetView.autoDockVerticalInset
            )
            targetFrame.origin.y = bounds.height - OnScreenWidgetView.autoDockExposedThickness
        }
        else {
            targetFrame.origin.y = min(
                max(targetFrame.origin.y, OnScreenWidgetView.autoDockVerticalInset),
                bounds.height - targetFrame.height - OnScreenWidgetView.autoDockVerticalInset
            )
            targetFrame.origin.x = bounds.width - OnScreenWidgetView.autoDockExposedThickness
        }
        return targetFrame.integral
    }
    /// ================================================================================================================

    
    @objc func getAvailableSequence() -> Int16 {
        var sequence:Int16 = 0
        self.forEachWidget(){ widget in
            sequence = max(sequence, widget.sequence)
        }
        return sequence+1
    }
    
    @objc func moveSubWidgetsInBatch(by vector:CGVector) {
        guard isFolder else {return}
        for sequence in self.sequenceSet {
            guard let widget = OnScreenWidgetView.mapping[sequence] else {return}
            widget.storedCenter = CGPoint(x: widget.storedCenter.x+vector.dx, y: widget.storedCenter.y+vector.dy)
            if !widget.isHidden {
                widget.center = CGPoint(x: widget.center.x+vector.dx, y: widget.center.y+vector.dy)
            }
            widget.relocatedDuringStreaming = true
        }
    }
    
    @objc static var enableFolderAnimation:Bool = true
    private static func setCollection(folded:Bool, for folder:OnScreenWidgetView, exception:OnScreenWidgetView? = nil, recursive:Bool = false, isExclusiveFolderAction:Bool = false) {
        guard folder.isFolder else {return}
        
        if !OnScreenWidgetView.enableFolderAnimation, folder.parentSequence == -1 {
            folder.buttonDownVisualEffect()
            folder.buttonDownVisualEffectLayer.isHidden = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                folder.buttonDownVisualEffectLayer.isHidden = true
            }
        }
        
        // guard folder.folded != hidden else { return }
        folder.folded = folded
        folder.setupAtrributedText()
        folder.reverseColorPhase(reversed: !folder.folded)
        
        if folded {
            for sequence in folder.sequenceSet {
                guard let widget = OnScreenWidgetView.mapping[sequence], widget != exception else {continue}
                if OnScreenWidgetView.editMode, widget.isFolder, !widget.folded, !isExclusiveFolderAction {
                    continue
                }
                DispatchQueue.main.async {
                    widget.isUserInteractionEnabled = false
                    if (widget.widgetType == .touchPad
                        || abs(widget.backgroundAlpha) < 0.1
                        || widget.hasTemporaryLabel){
                        widget.highlightBorder(highlighted: OnScreenWidgetView.enableFolderAnimation && folder.animatesTransition, color: OnScreenWidgetView.enableFolderAnimation ? UIColor.systemBlue.cgColor : UIColor.clear.cgColor)
                    }
                    let duration = (OnScreenWidgetView.enableFolderAnimation && folder.animatesTransition)
                    ? (folder.buttonMode == .slideAndHold ? 0.05 : widget.standardFoldingInterval)
                    : 0
                    UIView.animate(withDuration: duration, animations: {
                        widget.center = widget.foldedLayoutFolderPoint(folder, stored: false)
                    },completion: { finished in
                        widget.isUserInteractionEnabled = OnScreenWidgetView.editMode ? !folded : !folder.folded
                        widget.center = folder.folded ? widget.foldedLayoutFolderPoint(folder, stored: true) : widget.storedCenter
                        widget.isHidden = folder.folded
                        if (widget.widgetType == .touchPad
                            || abs(widget.backgroundAlpha) < 0.1
                            || widget.hasTemporaryLabel){
                            widget.highlightBorder(highlighted: false)
                        }
                    })
                }
            }
        }
        else{
            for sequence in folder.sequenceSet {
                guard let widget = OnScreenWidgetView.mapping[sequence], widget != exception else {continue}
                DispatchQueue.main.async {
                    widget.isUserInteractionEnabled = false
                    widget.capturedTouches.removeAllObjects()
                    widget.center = widget.foldedLayoutFolderPoint(folder, stored: true)
                    widget.isHidden = false
                    widget.setupCmdLabel()
                    if (widget.widgetType == .touchPad
                        || abs(widget.backgroundAlpha) < 0.1
                        || widget.hasTemporaryLabel){
                        widget.highlightBorder(highlighted: OnScreenWidgetView.enableFolderAnimation && folder.animatesTransition, color: OnScreenWidgetView.enableFolderAnimation ? UIColor.systemBlue.cgColor : UIColor.clear.cgColor)
                    }
                    UIView.animate(withDuration: (OnScreenWidgetView.enableFolderAnimation && folder.animatesTransition)
                                   ? (folder.buttonMode == .slideAndHold ? 0.05 : widget.standardFoldingInterval)
                                   : 0
                                   , animations: {
                        widget.center = widget.storedCenter
                    },completion: { finished in
                        widget.capturedTouches.removeAllObjects()
                        widget.isUserInteractionEnabled = !folder.folded
                        widget.center = folder.folded ? widget.foldedLayoutFolderPoint(folder, stored: true) : widget.storedCenter
                        widget.isHidden = folder.folded
                        if (widget.widgetType == .touchPad
                            || abs(widget.backgroundAlpha) < 0.1
                            || widget.hasTemporaryLabel){
                            DispatchQueue.main.asyncAfter(deadline: .now() + ((widget.widgetType == .touchPad || widget.hasTemporaryLabel) && folder.animatesTransition ? 0.15 : 0)) {
                                widget.highlightBorder(highlighted: false)
                            }
                        }
                        if widget.hasNonEditableLabel {widget.setupAtrributedText()}
                        DispatchQueue.main.asyncAfter(deadline: .now()){
                            if !OnScreenWidgetView.editMode, widget.widgetType == .touchPad, let deepestButton = OnScreenWidgetView.deepestButton,
                               let anchor = widget.foldedLayoutSiblingAnchor(for: deepestButton) {
                                widget.superview?.insertSubview(widget, belowSubview: anchor)
                            }
                        }
                    })
                }
            }
        }
        if recursive {
            for sequence in folder.sequenceSet {
                guard let widget = OnScreenWidgetView.mapping[sequence] else {continue}
                guard widget.isFolder, widget != exception else {continue}
                OnScreenWidgetView.setCollection(folded: folded, for: widget, exception: exception, recursive: true)
            }
        }
    }
    
    private static func setCollection(hidden:Bool, for folder:OnScreenWidgetView) {
        for sequence in folder.sequenceSet {
            guard let widget = OnScreenWidgetView.mapping[sequence] else {continue}
            widget.isHidden = hidden
        }
    }
    
    private static var folderAnimationDisabledUntil: CFTimeInterval = 0

    @objc static func disableFolderAnimation(for duration: TimeInterval){
        enableFolderAnimation = false
        folderAnimationDisabledUntil = max(folderAnimationDisabledUntil, CACurrentMediaTime() + duration)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            guard CACurrentMediaTime() >= folderAnimationDisabledUntil else { return }
            enableFolderAnimation = true
        }
    }
    
    @objc static func set(folded:Bool, for folder:OnScreenWidgetView) { // folder综合逻辑
        guard folder.isFolder else {return}
        
        if !folded {
            // OnScreenWidgetView.deepestButton = OnScreenWidgetView.getDeepestButton()
        }
        
        OnScreenWidgetView.profileChangedDuringStreaming = true
        setCollection(folded: folded, for: folder, isExclusiveFolderAction: folder.revealMode == .exclusive)
        
        if !folded, folder.revealMode == .exclusive {
            OnScreenWidgetView.unfoldedExclusiveFolderSequence = folder.sequence
            if(!isRestoringFolderStates) {OnScreenWidgetView.postExclusiveUnfoldedSequences.removeAll()}
            let currentRootFolder = OnScreenWidgetView.getRootFolder(of: folder) ?? folder
            var offshootRootFolders:Set<OnScreenWidgetView> = Set()
            
            for widget in OnScreenWidgetView.mapping.values {
                guard folder != widget else {continue}
                let rootFolder = getRootFolder(of: widget)
                guard let rootFolder = rootFolder else {continue}
                offshootRootFolders.insert(rootFolder)
            }
            
            offshootRootFolders.remove(currentRootFolder)
            // for _ in offshootRootFolders {
                // print("offshootRootFolder \(CACurrentMediaTime()) \(folder.label.text ?? "")")
            // }
            
            guard !folder.sequenceSet.isEmpty else {return}
            for folder in offshootRootFolders {
                setCollection(folded: true, for: folder, recursive: true, isExclusiveFolderAction: true)
            }
            
            guard currentRootFolder != folder else {return}
            setCollection(folded: true, for:currentRootFolder, exception: folder, recursive: true, isExclusiveFolderAction: true)
        }
        if folded, folder.revealMode == .exclusive {
            OnScreenWidgetView.unfoldedExclusiveFolderSequence = -1
        }
        if folder.revealMode == .coexist {
            if folded {
                OnScreenWidgetView.postExclusiveUnfoldedSequences.remove(folder.sequence)
            }
            else {
                OnScreenWidgetView.postExclusiveUnfoldedSequences.insert(folder.sequence)
                for unfoldedExclusiveFolder in OnScreenWidgetView.mapping.values.filter({$0.isFolder
                    && folder.parentSequence != -1
                    && !$0.folded
                    && $0 != folder
                    && $0.revealMode == .exclusive
                    && !OnScreenWidgetView.getParentFolders(of: folder).contains($0)
                    }) {
                    OnScreenWidgetView.setCollection(folded: true, for: unfoldedExclusiveFolder, recursive: true)
                }
            }
        }
        
        if folder.buttonMode == .slideAndHold, folder.parentSequence == -1, folder.revealMode == .coexist {
            for unfoldedSubfolder in OnScreenWidgetView.mapping.values.filter({$0.isFolder && !$0.folded && $0 != folder && OnScreenWidgetView.getParentFolders(of: $0).contains(folder)}) {
                OnScreenWidgetView.setCollection(hidden: !folded, for: unfoldedSubfolder)
            }
        }
    }
    
    // MARK: - Portrait Default folder layout

    @objc(layoutPortraitDefaultFoldersInCanvas:)
    static func layoutPortraitDefaultFolders(in canvas: UIView) {
        guard !editMode, PublicUtils.isIPhone, !PublicUtils.isFoldableRAMCached,
              let host = canvas.superview, host.bounds.height > host.bounds.width,
              let root = mapping.values.first(where: {
                  $0.superview === canvas && $0.oscProfile.name == "Default" && $0.widgetLabel == "=widgets" && $0.isFolder
              }) else { return }
        // Runtime-only simplification of the portrait Default navigation folder.
        if let navigation = mapping.values.first(where: {
            $0.superview === canvas && $0.oscProfile.name == "Default" &&
                $0.widgetLabel == "=navigation" && $0.isFolder
        }) {
            clearSubWidgets(for: navigation, recursive: true)
        }
        // Leave a little more room to the right of the control-menu button.
        root.setLocation(position: CGPoint(x: min(root.storedCenter.x, canvas.bounds.width * 0.78),
                                           y: root.storedCenter.y))
        var area = canvas.bounds.insetBy(dx: 10, dy: 10)
        let rootFrame = CGRect(x: root.storedCenter.x - root.profileSize.width / 2,
                               y: root.storedCenter.y - root.profileSize.height / 2,
                               width: root.profileSize.width, height: root.profileSize.height)
        if rootFrame.midY > area.midY, rootFrame.intersects(area) {
            area.size.height = min(area.maxY, rootFrame.minY - 8) - area.minY
        }
        let folders = mapping.values.filter {
            $0.superview === canvas && $0.oscProfile.name == "Default" && $0.isFolder &&
                ($0 === root || $0.widgetLabel == "=widgetKeyboard")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Grow the main mousepad upward from the bottom, keeping its full height
        // inside both the canvas hit-test bounds and the visible host viewport.
        if let mouseFolder = mapping.values.first(where: {
            $0.superview === canvas && $0.oscProfile.name == "Default" &&
                $0.widgetLabel == "=mousepad" && $0.isFolder
        }) {
            for pad in mapping.values where pad.superview === canvas && pad.oscProfile.name == "Default" &&
                pad.parentSequence == mouseFolder.sequence && pad.pressCmdString == "MOUSEPAD" {
                let visible = canvas.bounds.intersection(host.convert(host.bounds, to: canvas)).insetBy(dx: 0, dy: 10)
                guard !visible.isNull, visible.height > 0, pad.sizeReferenceLength > 0 else { continue }
                let height = floor(min(pad.profileSize.height * 2, visible.height) / 2) * 2
                pad.heightFactor = height / pad.sizeReferenceLength * 10000
                pad.setLocation(position: CGPoint(x: pad.storedCenter.x,
                                                  y: visible.maxY - pad.profileSize.height / 2))
            }
        }
        for folder in folders {
            let children = mapping.values.filter {
                $0.superview === canvas && $0.oscProfile.name == "Default" && $0.parentSequence == folder.sequence
            }
            var sourcePositions = Dictionary(uniqueKeysWithValues: children.map { ($0.sequence, $0.storedCenter) })
            if folder === root {
                for (first, second) in [("=widgetKeyboard", "=enterPiP"), ("=disconnect", "=search")] {
                    if let a = children.first(where: { $0.widgetLabel == first }),
                       let b = children.first(where: { $0.widgetLabel == second }) {
                        let old = sourcePositions[a.sequence]
                        sourcePositions[a.sequence] = sourcePositions[b.sequence]
                        sourcePositions[b.sequence] = old
                    }
                }
            }
            let items = children.map {
                PortraitDefaultFolderLayout.Item(id: $0.sequence, command: $0.pressCmdString,
                                                  position: sourcePositions[$0.sequence]!, size: $0.profileSize)
            }
            if folder === root {
                guard let positions = PortraitDefaultFolderLayout.positions(for: items, in: area, keyboard: false) else { continue }
                for child in children {
                    if let point = positions[child.sequence] { child.setLocation(position: point) }
                }
            } else {
                guard let frames = PortraitDefaultFolderLayout.keyboardFrames(for: items, in: area) else { continue }
                for child in children {
                    guard let frame = frames[child.sequence], child.sizeReferenceLength > 0 else { continue }
                    child.widthFactor = frame.width / child.sizeReferenceLength * 10000
                    child.heightFactor = frame.height / child.sizeReferenceLength * 10000
                    child.setLocation(position: CGPoint(x: frame.midX, y: frame.midY))
                }
            }
        }
        CATransaction.commit()
    }

    // MARK: - END Portrait Default folder layout

    // MARK: - Folded iPhone Default layout (runtime only)

    /// Only this entry point installs the observer; custom standalone profiles never opt in.
    @objc(configureFoldedDefaultLayoutInCanvas:profile:)
    static func configureFoldedDefaultLayout(in canvas: UIView?, profile: OSCProfile) {
        guard let canvas = canvas as? WidgetCanvasView else {
            NSLog("[FoldedDefaultLayout] setup skipped: no WidgetCanvasView")
            return
        }
        NSLog("[FoldedDefaultLayout] setup: edit=\(editMode), phone=\(PublicUtils.isIPhone), foldableRAM=\(PublicUtils.isFoldableRAMCached), default=\(profile.name == "Default"), embedded=\(profile.embedWithDefaultLayout), mapped=\(mapping.count), hasWindow=\(canvas.window != nil)")
        canvas.foldedDefaultLayout?.removeKeyboardCanvas()
        canvas.foldedDefaultLayout = nil
        guard !editMode, PublicUtils.isIPhone, PublicUtils.isFoldableRAMCached,
              profile.name == "Default" || profile.embedWithDefaultLayout,
              mapping.values.contains(where: { $0.superview === canvas && $0.oscProfile.name == "Default" }) else {
            NSLog("[FoldedDefaultLayout] setup rejected by eligibility/default-widget guard")
            return
        }
        if let window = canvas.window { PublicUtils.ensureHingeStatusObservation(in: window) }
        NSLog("[FoldedDefaultLayout] installed; hinge=%ld, canvas=%@", PublicUtils.hingeStatus.rawValue, String(describing: canvas.bounds.size))
        canvas.foldedDefaultLayout = FoldedDefaultLayoutState(canvas: canvas)
        canvas.foldedDefaultLayout?.update()
    }

    @MainActor fileprivate final class FoldedDefaultLayoutState {
        private weak var canvas: WidgetCanvasView?
        private struct Original {
            let widget: OnScreenWidgetView
            let position: CGPoint
            let width: CGFloat
            let height: CGFloat
        }
        private struct FolderSnapshot {
            let states: [(folder: OnScreenWidgetView, folded: Bool)]
            let exclusiveSequence: Int16
            let coexistSequences: Set<Int16>
        }
        private var folderSnapshot: FolderSnapshot?
        private let originals: [Original]
        private var observers: [NSObjectProtocol] = []
        private var keyboardCanvases: [FoldedKeyboardCanvas] = []
        private var previousActive: Bool?
        private var previousFolderModeActive = false
        private var modified: Set<Int16> = []
        private var previousSize = CGSize.zero
        private var previousViewport = CGRect.null
        private var updating = false

        var isActive: Bool {
#if !os(tvOS)
            !OnScreenWidgetView.editMode && PublicUtils.isIPhone && PublicUtils.isFoldableRAMCached &&
                (PublicUtils.hingeStatus == .partiallyOpen || PublicUtils.hingeStatus == .closed) &&
                canvas?.window?.windowScene?.interfaceOrientation.isPortrait == true
#else
            false
#endif
        }

        private var usesHalfFoldFolderState: Bool {
            isActive && PublicUtils.hingeStatus == .partiallyOpen
        }

        init(canvas: WidgetCanvasView) {
            self.canvas = canvas
            let size = canvas.bounds.size
            originals = canvas.subviews.compactMap { $0 as? OnScreenWidgetView }.map {
                Original(widget: $0, position: CGPoint(x: $0.storedCenter.x / max(1, size.width),
                                                       y: $0.storedCenter.y / max(1, size.height)),
                         width: $0.widthFactor, height: $0.heightFactor)
            }
#if !os(tvOS)
            for name in [PublicUtils.hingeStatusDidChangeNotification, PublicUtils.windowGeometryDidChangeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    guard let self, let canvas = self.canvas else { return }
                    let matches = notification.object as? UIWindow === canvas.window
                    NSLog("[FoldedDefaultLayout] notification=\(notification.name.rawValue), windowMatches=\(matches), hinge=\(PublicUtils.hingeStatus), orientation=\(String(describing: canvas.window?.windowScene?.interfaceOrientation.rawValue))")
                    guard matches else { return }
                    self.update()
                })
            }
#endif
        }

        deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }

        private var visibleViewport: CGRect {
            guard let canvas, let host = canvas.superview else { return .null }
            // This layout measures horizontal spacing from the window edges.
            // A side safe-area inset (84 pt in the folded portrait window) must
            // not shrink the cluster's available width. Keep vertical protection
            // for the home indicator without changing the widget canvas itself.
            let safeArea = host.safeAreaInsets
            let insets = UIEdgeInsets(top: safeArea.top, left: 0, bottom: safeArea.bottom, right: 0)
            return canvas.bounds.intersection(host.convert(host.bounds.inset(by: insets), to: canvas))
        }

        func update() {
            guard !updating, let canvas, !canvas.isTransitioning,
                  canvas.bounds.width > 0, canvas.bounds.height > 0,
                  !OnScreenWidgetView.editMode,
                  originals.allSatisfy({ $0.widget.viewportSizeOverride == nil && !$0.widget.isUpdatingViewportGeometry }),
                  originals.allSatisfy({ original in
                      OnScreenWidgetView.mapping[original.widget.sequence] === original.widget &&
                          (original.widget.superview === canvas || keyboardCanvases.contains { original.widget.superview === $0 })
                  }),
                  previousActive != isActive || previousFolderModeActive != usesHalfFoldFolderState ||
                    previousSize != canvas.bounds.size || previousViewport != visibleViewport else { return }
            updating = true
            defer { updating = false }
            removeKeyboardCanvas()
            let active = isActive
            let folderModeActive = usesHalfFoldFolderState
            let entering = folderModeActive && !previousFolderModeActive
            let leaving = !folderModeActive && previousFolderModeActive
            // Capture the latest normal-state choices before entry opens its folders.
            if entering { captureFolderSnapshot() }
            NSLog("[FoldedDefaultLayout] update; active=%d, hinge=%ld, widgets=%ld, canvas=%@", active, PublicUtils.hingeStatus.rawValue, originals.count, String(describing: canvas.bounds.size))
            previousActive = active
            previousFolderModeActive = folderModeActive
            previousSize = canvas.bounds.size
            previousViewport = visibleViewport
            // Regenerate from authored geometry on every pose/size change, never from
            // the last transformed frame. Folding/unfolding therefore cannot compound it.
            for original in originals where modified.contains(original.widget.sequence) {
                let widget = original.widget
                let hidden = widget.isHidden
                preservingDockedFrame(of: widget) {
                    widget.widthFactor = original.width
                    widget.heightFactor = original.height
                    widget.setLocation(position: CGPoint(x: original.position.x * canvas.bounds.width,
                                                          y: original.position.y * canvas.bounds.height))
                }
                widget.isHidden = hidden
            }
            let previouslyModified = modified
            modified.removeAll()
            if active { arrange(in: canvas) }
            // Keep folded children at their folder; opening uses the new storedCenter.
            for original in originals where modified.contains(original.widget.sequence) || previouslyModified.contains(original.widget.sequence) {
                let widget = original.widget
                if widget.isHidden, let parent = OnScreenWidgetView.mapping[widget.parentSequence] {
                    widget.center = widget.foldedLayoutFolderPoint(parent, stored: true)
                }
            }
            if leaving { restoreFolderSnapshot() }
            if entering { expandEntryFolders() }
            OnScreenWidgetView.refreshVisibilityMaterials()
        }

        private func captureFolderSnapshot() {
            folderSnapshot = FolderSnapshot(
                states: originals.map(\.widget).filter { $0.isFolder }.map { ($0, $0.folded) },
                exclusiveSequence: OnScreenWidgetView.unfoldedExclusiveFolderSequence,
                coexistSequences: OnScreenWidgetView.postExclusiveUnfoldedSequences)
        }

        private func restoreFolderSnapshot() {
            guard let snapshot = folderSnapshot else { return }
            folderSnapshot = nil
            let states = snapshot.states.filter { OnScreenWidgetView.mapping[$0.folder.sequence] === $0.folder }
                .sorted { lhs, rhs in
                    let leftLast = !lhs.folded && lhs.folder.revealMode == .exclusive
                    let rightLast = !rhs.folded && rhs.folder.revealMode == .exclusive
                    if leftLast != rightLast { return !leftLast }
                    let leftDepth = OnScreenWidgetView.getParentFolders(of: lhs.folder).count
                    let rightDepth = OnScreenWidgetView.getParentFolders(of: rhs.folder).count
                    return leftDepth == rightDepth ? lhs.folder.sequence < rhs.folder.sequence : leftDepth < rightDepth
                }
            // Install every final flag first, so outstanding animation completions
            // cannot reapply half-fold state while the normal hierarchy is restored.
            for state in states { state.folder.folded = state.folded }
            let wasRestoring = OnScreenWidgetView.isRestoringFolderStates
            OnScreenWidgetView.isRestoringFolderStates = true
            defer { OnScreenWidgetView.isRestoringFolderStates = wasRestoring }
            OnScreenWidgetView.unfoldedExclusiveFolderSequence = snapshot.exclusiveSequence
            OnScreenWidgetView.postExclusiveUnfoldedSequences = snapshot.coexistSequences
            for state in states {
                // Public folder behavior restores visibility and interaction too.
                // Expanded exclusive folders are deliberately replayed last.
                OnScreenWidgetView.set(folded: state.folded, for: state.folder)
            }
        }

        private func expandEntryFolders() {
            // Apply once per entry, not on every layout pass: the user can still
            // fold these controls manually after entering the half-fold layout.
            for label in ["=navigation", "=widgetKeyboard", "=mousepad"] {
                guard let folder = originals.map(\.widget).first(where: {
                    $0.oscProfile.name == "Default" && $0.isFolder && $0.widgetLabel == label
                }) else { continue }
                OnScreenWidgetView.set(folded: false, for: folder)
            }
        }

        func removeKeyboardCanvas() {
            guard let canvas else { return }
            // Expand each carrier back into the exact sibling slot it occupied.
            // Appending children to the canvas would change the pad/button order.
            for group in keyboardCanvases {
                guard let index = canvas.subviews.firstIndex(of: group) else { continue }
                group.transform = .identity
                for (offset, widget) in group.subviews.enumerated() {
                    canvas.insertSubview(widget, at: index + offset)
                }
                group.removeFromSuperview()
            }
            keyboardCanvases.removeAll()
        }

        func prepareForViewportTransition() {
            removeKeyboardCanvas()
            previousSize = .zero
        }

        private func preservingDockedFrame(of widget: OnScreenWidgetView, during changes: () -> Void) {
            let dockedFrame = widget.autoDockIsDocked ? widget.frame : nil
            let cornerRadius = widget.layer.cornerRadius
            changes()
            if let dockedFrame {
                // Change the undocked size/position without pulling a docked
                // menu out of its edge sliver. Restoration uses the new cache.
                widget.frame = dockedFrame
                widget.layer.cornerRadius = cornerRadius
                widget.autoDockDockedCenter = widget.center
            }
        }

        private func arrangeClosedPortraitWidgetsMenu(in canvas: WidgetCanvasView,
                                                       widgets: [OnScreenWidgetView]) {
            guard isActive, PublicUtils.hingeStatus == .closed, let host = canvas.superview,
                  let root = widgets.first(where: { $0.isFolder && $0.widgetLabel == "=widgets" }),
                  let navigation = widgets.first(where: { $0.isFolder && $0.widgetLabel == "=navigation" }),
                  let space = widgets.first(where: {
                      $0.parentSequence == navigation.sequence &&
                          $0.pressCmdString.trimmingCharacters(in: CharacterSet(charactersIn: "+")) == "SPACE" &&
                          $0.storedCenter.x > canvas.bounds.midX && $0.storedCenter.y > canvas.bounds.midY
                  }), root.sizeReferenceLength > 0 else { return }
            let landscapeBounds = CGRect(x: 0, y: 0, width: max(host.bounds.width, host.bounds.height),
                                          height: min(host.bounds.width, host.bounds.height))
            let landscapeSize = WidgetCanvasView.canvasFrame(in: landscapeBounds, orientation: canvas.layoutOrientation).size
            guard landscapeSize.width > 0, landscapeSize.height > 0 else { return }
            // Evaluate the authored factors against the closed landscape canvas,
            // including legacy factors, then express that size in this viewport.
            let savedOverride = root.viewportSizeOverride
            root.viewportSizeOverride = landscapeSize
            let menuSize: CGSize
            switch root.shape {
            case "round":
                let diameter = root.getDiameter(lengthFactor: root.widthFactor)
                menuSize = CGSize(width: diameter, height: diameter)
            case "largeSquare":
                menuSize = root.getLargeRecSize(widthFactor: root.widthFactor, heightFactor: root.heightFactor)
            default:
                menuSize = root.getRecSize(widthFactor: root.widthFactor, heightFactor: root.heightFactor)
            }
            root.viewportSizeOverride = savedOverride
            modified.insert(root.sequence)
            preservingDockedFrame(of: root) {
                root.widthFactor = menuSize.width / root.sizeReferenceLength * 10000
                root.heightFactor = menuSize.height / root.sizeReferenceLength * 10000
            }
            let gap: CGFloat = -4
            let spaceTop = space.storedCenter.y - space.profileSize.height / 2
            let rootBottom = root.storedCenter.y + root.profileSize.height / 2
            let deltaY = min(0, spaceTop - gap - rootBottom)
            // Original normalized centers define membership, independent of
            // hidden/docked frames and without recursively moving descendants.
            for original in originals where original.widget === root ||
                (original.widget.oscProfile.name == "Default" &&
                 original.widget.parentSequence == root.sequence && original.position.x > 0.5) {
                let widget = original.widget
                modified.insert(widget.sequence)
                preservingDockedFrame(of: widget) {
                    widget.setLocation(position: CGPoint(x: widget.storedCenter.x, y: widget.storedCenter.y + deltaY))
                }
            }
        }

        private func arrange(in canvas: WidgetCanvasView) {
            let widgets = originals.map(\.widget).filter { $0.oscProfile.name == "Default" }
            arrangeClosedPortraitWidgetsMenu(in: canvas, widgets: widgets)
            func folder(_ name: String) -> OnScreenWidgetView? {
                widgets.first { $0.isFolder && $0.widgetLabel == name }
            }
            func children(_ folder: OnScreenWidgetView) -> [OnScreenWidgetView] {
                widgets.filter { $0.parentSequence == folder.sequence }
            }
            func rect(_ widget: OnScreenWidgetView) -> CGRect {
                CGRect(x: widget.storedCenter.x - widget.profileSize.width / 2,
                       y: widget.storedCenter.y - widget.profileSize.height / 2,
                       width: widget.profileSize.width, height: widget.profileSize.height)
            }
            func command(_ widget: OnScreenWidgetView) -> String {
                widget.pressCmdString.trimmingCharacters(in: CharacterSet(charactersIn: "+"))
            }
            // Keep the main mousepad's authored bottom edge; extend its top to
            // the physical window midpoint (the hinge), in canvas coordinates.
            if let mousepad = folder("=mousepad"), let window = canvas.window,
               let pad = children(mousepad).first(where: {
                   $0.widgetType == .touchPad && $0.touchPadString == "MOUSEPAD"
               }), pad.sizeReferenceLength > 0 {
                let bottom = rect(pad).maxY
                let hingeY = canvas.convert(CGPoint(x: window.bounds.midX, y: window.bounds.midY), from: window).y
                let height = bottom - hingeY
                if height > 0 {
                    modified.insert(pad.sequence)
                    pad.heightFactor = height / pad.sizeReferenceLength * 10000
                    pad.setLocation(position: CGPoint(x: pad.storedCenter.x,
                                                      y: bottom - pad.profileSize.height / 2))
                }
            }
            // Translate the complete function-key cluster without changing its spacing.
            if let functions = folder("=functions") {
                let buttons = children(functions)
                let keys = (1...12).compactMap { number in buttons.first { command($0) == "F\(number)" } }
                if keys.count == 12, let first = keys.first {
                    let deltaX = rect(functions).minX - rect(first).minX
                    for key in keys {
                        modified.insert(key.sequence)
                        key.setLocation(position: CGPoint(x: key.storedCenter.x + deltaX, y: key.storedCenter.y))
                    }
                }
            }
            // Rebuild Edit as an exact 4 x 3 grid, independent of small persisted
            // offsets. Preserve the authored PrScr/ScrLk gap in both directions.
            if let edit = folder("=edit") {
                let buttons = children(edit).filter { $0.widgetType == .button }
                let firstRowCommands = ["PRSCR", "SCRLCK", "PAUSE", "INSERT"]
                let firstRow = firstRowCommands.compactMap { name in buttons.first { command($0) == name } }
                let labels = ["=find", "=del", "=selectAll", "=copy", "=redo", "=undo", "=cut", "=paste"]
                let remaining = labels.compactMap { label in buttons.first { $0.widgetLabel == label } }
                if firstRow.count == 4, remaining.count == 8 {
                    let ordered = firstRow + remaining
                    let printScreen = firstRow[0]
                    let scrollLock = firstRow[1]
                    let gap = max(0, rect(scrollLock).minX - rect(printScreen).maxX)
                    let cellWidth = ordered.map { $0.profileSize.width }.max() ?? 0
                    let cellHeight = ordered.map { $0.profileSize.height }.max() ?? 0
                    let pitchX = cellWidth + gap
                    let pitchY = cellHeight + gap
                    // Keep PrScr/ScrLk in place and append Pause/Ins to their right.
                    let left = rect(printScreen).minX
                    let top = rect(printScreen).minY
                    for (index, key) in ordered.enumerated() {
                        modified.insert(key.sequence)
                        key.setLocation(position: CGPoint(x: left + cellWidth / 2 + CGFloat(index % 4) * pitchX,
                                                          y: top + cellHeight / 2 + CGFloat(index / 4) * pitchY))
                    }
                }
            }
            var numpadGroup: [OnScreenWidgetView] = []
            if let numpad = folder("=numpad") {
                let group = children(numpad)
                if let minus = group.first(where: { $0.pressCmdString == "SUBTRACT" || $0.pressCmdString == "NUMPADSUBTRACTMAC" }),
                   let home = widgets.filter({ $0.pressCmdString == "HOME" && $0.storedCenter.x > numpad.storedCenter.x })
                    .min(by: { abs($0.storedCenter.x - numpad.storedCenter.x) < abs($1.storedCenter.x - numpad.storedCenter.x) }) {
                    let bounds = group.reduce(CGRect.null) { $0.union(rect($1)) }
                    let gap = max(6, rect(home).minX - rect(numpad).maxX)
                    let offset = CGPoint(x: rect(numpad).minX - gap - bounds.maxX,
                                         y: rect(numpad).minY - rect(minus).minY)
                    for widget in group {
                        modified.insert(widget.sequence)
                        widget.setLocation(position: CGPoint(x: widget.storedCenter.x + offset.x,
                                                              y: widget.storedCenter.y + offset.y))
                    }
                    numpadGroup = group
                }
            }
            guard let keyboard = folder("=widgetKeyboard"), let mousepad = folder("=mousepad"),
                  let decimal = numpadGroup.first(where: { $0.pressCmdString == "DECIMAL" }),
                  let three = numpadGroup.first(where: { $0.pressCmdString == "NUMPAD3" }) else {
                NSLog("[FoldedDefaultLayout] cluster skipped: keyboard=%d, mousepad=%d, numpadCommands=%@",
                      folder("=widgetKeyboard") != nil, folder("=mousepad") != nil,
                      numpadGroup.map { $0.pressCmdString }.joined(separator: ","))
                return
            }
            let mouseButtons = children(mousepad).filter {
                $0.widgetType == .button && !$0.isFolder &&
                    ($0.widgetLabel == "=mouseWheel" || $0.widgetLabel == "=mouseR")
            }
            let keys = children(keyboard)
            guard mouseButtons.count == 2, !keys.isEmpty else {
                NSLog("[FoldedDefaultLayout] cluster skipped: mouseButtons=%ld, keyboardKeys=%ld", mouseButtons.count, keys.count)
                return
            }
            let group = keys + mouseButtons
            let members = Set(group.map { ObjectIdentifier($0) })
            // Resolve the cluster in the final viewport from authored coordinates,
            // independent of the orientation in which this stream was started.
            for original in originals where members.contains(ObjectIdentifier(original.widget)) {
                let widget = original.widget
                let hidden = widget.isHidden
                widget.widthFactor = original.width
                widget.heightFactor = original.height
                widget.setLocation(position: CGPoint(x: original.position.x * canvas.bounds.width,
                                                      y: original.position.y * canvas.bounds.height))
                widget.isHidden = hidden
            }
            guard let wheel = mouseButtons.first(where: { $0.widgetLabel == "=mouseWheel" }),
                  let enter = keys.first(where: { command($0) == "ENTER" }),
                  let backspace = keys.first(where: { command($0) == "BACKSPACE" }) else {
                NSLog("[FoldedDefaultLayout] cluster skipped: keyboardCommands=%@", keys.map { command($0) }.joined(separator: ","))
                return
            }
            var runs: [[UIView]] = []
            var run: [UIView] = []
            for view in canvas.subviews {
                if members.contains(ObjectIdentifier(view)) {
                    run.append(view)
                } else if !run.isEmpty {
                    runs.append(run)
                    run = []
                }
            }
            if !run.isEmpty { runs.append(run) }
            // Disjoint sibling ranges need separate carriers to preserve intervening
            // pads/buttons. Every carrier shares the SAME bounds and transform, so
            // the cluster still scales as one rigid unit, including all spacing.
            for run in runs {
                guard let first = run.first, let index = canvas.subviews.firstIndex(of: first) else { continue }
                let container = FoldedKeyboardCanvas(frame: canvas.bounds)
                container.hostCanvas = canvas
                canvas.insertSubview(container, at: index)
                for widget in run { container.addSubview(widget) }
                container.layer.anchorPoint = .zero
                container.layer.position = .zero
                keyboardCanvases.append(container)
            }
            canvas.layoutIfNeeded()
            // Bounds are now resolved in the actual carrier hierarchy. Use the
            // requested visible key edges, not hidden pads/spacers in the folders.
            let sourceBottom = group.reduce(rect(wheel).maxY) { max($0, rect($1).maxY) }
            let source = CGRect(x: rect(wheel).minX, y: rect(backspace).minY,
                                width: rect(enter).maxX - rect(wheel).minX,
                                height: sourceBottom - rect(backspace).minY)
            let verticalGap = max(0, rect(decimal).minY - rect(three).maxY)
            let horizontalGap = rect(decimal).width / 2
            let viewport = visibleViewport
            let bottom = min(source.maxY, viewport.maxY)
            let top = max(viewport.minY, rect(decimal).maxY + verticalGap)
            let available = CGRect(x: viewport.minX + horizontalGap, y: top,
                                   width: viewport.width - horizontalGap * 2, height: bottom - top)
            guard source.width > 0, source.height > 0, available.width > 0, available.height > 0 else {
                NSLog("[FoldedDefaultLayout] cluster skipped: invalid source=\(source), available=\(available), canvas=\(canvas.bounds), safeArea=\(String(describing: canvas.superview?.safeAreaInsets))")
                removeKeyboardCanvas()
                return
            }
            let scale = min(available.width / source.width, available.height / source.height)
            guard scale.isFinite, scale > 0 else {
                removeKeyboardCanvas()
                return
            }
            let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                tx: available.midX - source.midX * scale,
                ty: available.maxY - source.maxY * scale)
            for carrier in keyboardCanvases { carrier.transform = transform }
            NSLog("[FoldedDefaultLayout] cluster anchors: source=\(source), viewport=\(viewport), available=\(available), scale=\(scale)")
            // Measure after queued folder opens and Auto Layout have settled, so
            // logs distinguish the calculated transform from the displayed one.
            DispatchQueue.main.async { [weak self, weak canvas, weak wheel, weak enter, weak backspace] in
                guard let self, let canvas, let wheel, let enter, let backspace,
                      canvas.foldedDefaultLayout === self, !self.keyboardCanvases.isEmpty else { return }
                func displayed(_ widget: OnScreenWidgetView) -> CGRect {
                    widget.convert(widget.bounds, to: canvas)
                }
                NSLog("[FoldedDefaultLayout] cluster displayed: wheel=\(displayed(wheel)), return=\(displayed(enter)), backspace=\(displayed(backspace)), canvas=\(canvas.bounds), frame=\(canvas.frame), safeArea=\(String(describing: canvas.superview?.safeAreaInsets)), carriers=\(self.keyboardCanvases.map { String(describing: $0.transform) })")
            }
        }
    }

    fileprivate final class FoldedKeyboardCanvas: UIView {
        weak var hostCanvas: WidgetCanvasView?
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let target = super.hitTest(point, with: event)
            return target === self ? nil : target
        }
    }

    @objc(resetFoldedDefaultLayoutInCanvas:)
    static func resetFoldedDefaultLayout(in canvas: UIView?) {
        guard let canvas = canvas as? WidgetCanvasView else { return }
        canvas.foldedDefaultLayout?.removeKeyboardCanvas()
        canvas.foldedDefaultLayout = nil
    }

    private var foldedDefaultHostCanvas: WidgetCanvasView? {
        (superview as? FoldedKeyboardCanvas)?.hostCanvas ?? superview as? WidgetCanvasView
    }

    /// Folder membership is independent of the rendering canvas. Convert when
    /// children live in an embedded portrait canvas or a folded keyboard carrier.
    private func foldedLayoutFolderPoint(_ folder: OnScreenWidgetView, stored: Bool) -> CGPoint {
        let point = stored ? folder.storedCenter : folder.center
        guard let parent = superview, parent !== folder.superview else { return point }
        return parent.convert(point, from: folder.superview)
    }

    /// Existing pad placement targets a sibling. A grouped button is represented
    /// by its carrier at precisely its original position in the canvas ordering.
    private func foldedLayoutSiblingAnchor(for target: UIView) -> UIView? {
        guard let parent = superview else { return nil }
        var anchor = target
        while let ancestor = anchor.superview, ancestor !== parent { anchor = ancestor }
        if anchor.superview === parent, anchor !== self { return anchor }
        // A button in another canvas cannot be a sibling layer anchor.
        return parent.subviews.first { ($0 as? OnScreenWidgetView)?.widgetType == .button && $0 !== self }
    }

    // MARK: - END Folded iPhone Default layout

    // MARK: - Shared profile->folder widget loading

    @objc(loadWidgetsFromProfile:intoFolder:configure:)
    @discardableResult
    static func loadWidgets(from oscProfile: OSCProfile, to folder: OnScreenWidgetView?,
                            configure: (OnScreenWidgetView, OnScreenButtonState) -> Void) -> Bool {
        var sequence: Int16 = folder == nil ? -1 : OnScreenWidgetView.getMaxSequence()
        var importedWidgetSequenceMap: [Int16: Int16] = [:]
        var independentWidgetSequencesPriorToImport: [Int16] = []
        var newWidgetBatch: Set<OnScreenWidgetView> = Set()

        var hasLegacyWidget = false
        var loadedWidgets: Set<OnScreenWidgetView> = []
        for case let encoded as Data in oscProfile.buttonStatesEncoded {
            if PublicUtils.isSimulator && OnScreenWidgetView.editMode { continue }

            let buttonState = OSCProfilesManager.sharedManager(.zero).unarchiveButtonStateEncoded(encoded)

            if folder != nil {
                if buttonState.alias == "=widgets"
                    || buttonState.alias == "=pickProfile"
                    || buttonState.alias == "=widgetTool" {
                    continue
                }
            }

            if buttonState.widgetType == 1 {
                let widgetView = OnScreenWidgetView.widget(cmdString: buttonState.name, buttonLabel: buttonState.alias, shape: buttonState.widgetShape, profile: oscProfile)
                guard let widgetView = widgetView else {continue}
                if PublicUtils.isTVOS && !OnScreenWidgetView.editMode && widgetView.widgetType == .touchPad { continue }
                // Apply the style first; persisted attributes below override its defaults.
                widgetView.gamingWidgetStyle = GamingWidgetStyle(rawValue: buttonState.gamingWidgetStyle) ?? .brokenRing
                widgetView.sequence = (buttonState.sequence == -1 || folder != nil) ? {
                    sequence += 1
                    return sequence
                }() : buttonState.sequence

                OnScreenWidgetView.set(widget: widgetView, for: widgetView.sequence)
                widgetView.sequenceSet = buttonState.sequenceSet as? Set<Int16> ?? Set()
                widgetView.parentSequence = buttonState.parentSequence
                widgetView.autoDockIdleDuration = TimeInterval(buttonState.autoDockTimer)
                widgetView.autoDockSettledAlpha = CGFloat(buttonState.dockedAlpha)
                widgetView.folded = buttonState.folded
                widgetView.revealMode = RevealMode(rawValue: Int(buttonState.revealMode)) ?? .coexist
                widgetView.bulkMoveEnabled = buttonState.bulkMoveEnabled
                widgetView.translatesAutoresizingMaskIntoConstraints = false
                widgetView.widthFactor = buttonState.widthFactor
                widgetView.heightFactor = buttonState.heightFactor
                widgetView.borderWidth = buttonState.borderWidth
                widgetView.highlightSizeFactor = buttonState.highlightSizeFactor
                widgetView.autoTapInterval = Int(buttonState.autoTapInterval)
                widgetView.autoTapRepeats = UInt32(buttonState.autoTapRepeats)
                widgetView.setVibration(style: Int(buttonState.vibrationStyle))
                widgetView.mouseButtonAction = MouseButtonAction(rawValue: Int(buttonState.mouseButtonAction)) ?? .hovering
                widgetView.animatesTransition = buttonState.animatesTransition
                widgetView.sensitivityFactorY = buttonState.sensitivityFactorY
                widgetView.slideThreshold = buttonState.slideThreshold
                widgetView.yawFactor = buttonState.yawFactor
                widgetView.pitchFactor = buttonState.pitchFactor
                widgetView.rollFactor = buttonState.rollFactor
                widgetView.decelerationRateX = buttonState.decelerationRateX
                widgetView.decelerationRateY = buttonState.decelerationRateY
                widgetView.dWheelWalkModeThreshold = buttonState.walkModeThreshold
                widgetView.minStickOffset = buttonState.minStickOffset
                widgetView.buttonMode = ButtonMode(rawValue: Int(buttonState.buttonMode)) ?? .slideToToggle
                widgetView.sprintKeyActionType = OnScreenWidgetView.WalkSprintKeyActionType(rawValue: buttonState.sprintKeyActionType) ?? .hold
                widgetView.sprintKeyThreshold = buttonState.sprintKeyThreshold
                widgetView.walkKeyActionType = OnScreenWidgetView.WalkSprintKeyActionType(rawValue: buttonState.walkKeyActionType) ?? .hold
                widgetView.walkKeyThreshold = buttonState.walkKeyThreshold

                configure(widgetView, buttonState)
                widgetView.resizeWidgetView()
                widgetView.adjustTransparency(alpha: buttonState.backgroundAlpha, tweakBorderAlpha: false)
                widgetView.tweakLabelAlpha(alpha: buttonState.labelAlpha)
                widgetView.tweakBorderAlpha(alpha: buttonState.borderAlpha)
                widgetView.tweakHighlightAlpha(alpha: buttonState.highlightAlpha)
                widgetView.adjustBorder(width: buttonState.borderWidth)
                ///
                widgetView.sensitivityFactorX = buttonState.sensitivityFactorX
                widgetView.componentSizeFactor = buttonState.componentSizeFactor
                widgetView.touchPointAnchored = buttonState.touchPointAnchored
                widgetView.stickIndicatorOffset = buttonState.stickIndicatorOffset

                loadedWidgets.insert(widgetView)

                guard let folder = folder else { continue }
                if widgetView.parentSequence == -1 {
                    folder.sequenceSet.insert(widgetView.sequence)
                    widgetView.parentSequence = folder.sequence
                    independentWidgetSequencesPriorToImport.append(widgetView.sequence)
                }
                importedWidgetSequenceMap[buttonState.sequence] = widgetView.sequence
                newWidgetBatch.insert(widgetView)

            } else if buttonState.widgetType == 0 {
                hasLegacyWidget = true
            }
        }

        if let folder = folder {
            for widget in newWidgetBatch where
            widget.parentSequence != -1
            && widget != folder
            {
                if widget.isFolder {widget.sequenceSet = Set(widget.sequenceSet.compactMap { importedWidgetSequenceMap[$0] })}
                if !independentWidgetSequencesPriorToImport.contains(widget.sequence) {
                    widget.parentSequence = importedWidgetSequenceMap[widget.parentSequence] ?? folder.sequence
                    if widget.parentSequence == folder.sequence {
                        folder.sequenceSet.insert(widget.sequence)
                    }
                }
                // print("label: \(widget.widgetLabel) sequence: \(widget.sequence) set: \(widget.sequenceSet) parent: \(String(describing: OnScreenWidgetView.mapping[widget.parentSequence]?.widgetLabel))")
            }
        }

        for widget in loadedWidgets {
            widget.accessWidgetAttributes()
            widget.refreshFolderLabelInsets()
        }

        if let folder, editMode {
            // Importing into the editor must not activate the imported profile's
            // global exclusive folder and collapse/hide the destination's ancestors.
            restoreImportedEditorFolderStates(in: folder, importedWidgets: newWidgetBatch)
            return hasLegacyWidget
        }

        if folder == nil {
            OnScreenWidgetView.unfoldedExclusiveFolderSequence = -1
        } else if let sequence = importedWidgetSequenceMap[oscProfile.unfoldedExclusiveFolderSequence] {
            OnScreenWidgetView.unfoldedExclusiveFolderSequence = sequence
        }
        if folder == nil {OnScreenWidgetView.setPostExclusiveUnfoldeds(oscProfile.postExclusiveUnfoldedSequences as NSSet)}
        else {
            for source in oscProfile.postExclusiveUnfoldedSequences {
                if let runtime = importedWidgetSequenceMap[source.int16Value] {
                    OnScreenWidgetView.postExclusiveUnfoldedSequences.insert(runtime)
                }
            }
        }
        OnScreenWidgetView.restoreFoldedStates()

        return hasLegacyWidget
    }

    private static func restoreImportedEditorFolderStates(in folder: OnScreenWidgetView,
                                                          importedWidgets: Set<OnScreenWidgetView>) {
        for widget in importedWidgets where widget.isFolder {
            setCollection(folded: widget.folded, for: widget)
        }
        setCollection(folded: folder.folded, for: folder)
    }

    // MARK: - END shared profile widget loading

    @objc static func clearSubWidgets(for folder:OnScreenWidgetView, recursive:Bool = false){
        for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == folder.sequence && (!widget.isFolder || widget.sequenceSet.isEmpty) {
            folder.sequenceSet.remove(widget.sequence)
            OnScreenWidgetView.mapping.removeValue(forKey: widget.sequence)
            widget.removeFromSuperview()
        }
        guard recursive else {return}
        for subFolder in OnScreenWidgetView.mapping.values where subFolder.parentSequence == folder.sequence && subFolder.isFolder {
            OnScreenWidgetView.clearSubWidgets(for: subFolder, recursive: true)
            folder.sequenceSet.remove(subFolder.sequence)
            OnScreenWidgetView.mapping.removeValue(forKey: subFolder.sequence)
            subFolder.removeFromSuperview()
        }
    }
    
    private static func getRootFolder(of widget:OnScreenWidgetView) -> OnScreenWidgetView?{
        var widgetRef:OnScreenWidgetView? = widget
        var parentFolder:OnScreenWidgetView? = OnScreenWidgetView.mapping[widgetRef?.parentSequence ?? -1]
        repeat {
            widgetRef = parentFolder
            parentFolder = OnScreenWidgetView.mapping[widgetRef?.parentSequence ?? -1]
        } while parentFolder != nil
        return widgetRef
    }
    
    static func getParentFolders(of widget: OnScreenWidgetView) -> Set<OnScreenWidgetView> {
        var parents = Set<OnScreenWidgetView>()
        var current = widget
        while let parent = OnScreenWidgetView.mapping[current.parentSequence] {
            parents.insert(parent)
            current = parent
        }
        return parents
    }
    
    @objc static func temporaryHideAll() {
        for widget in OnScreenWidgetView.mapping.values where !(widget.isFolder && widget.parentSequence == -1){
            widget.temporarilyStoredHidden = widget.isHidden
            widget.isHidden = true
        }
    }

    @objc static func restoreFromTemporaryHideAll() {
        for widget in OnScreenWidgetView.mapping.values where !(widget.isFolder && widget.parentSequence == -1){
            widget.isHidden = widget.temporarilyStoredHidden
        }
    }
    
    private func hasUnfoldedSubfolders() -> Bool {
        for sequence in self.sequenceSet {
            guard let widget = OnScreenWidgetView.mapping[sequence] else {continue}
            if !widget.isFolder {continue}
            if !widget.folded {return true}
        }
        return false
    }
    
    private func isOnlyRootFolder() -> Bool {
        let rootFolders = OnScreenWidgetView.mapping.values.filter({$0.isFolder && $0.parentSequence == -1})
        if rootFolders.count != 1 {return false}
        return rootFolders.contains(self)
    }
    
    @objc static var onlyRootFolderVisible: Bool {
        var visibleNonFolderCount:Int = 0
        var visibleFolderCount:Int = 0
        for widget in OnScreenWidgetView.mapping.values {
            if widget.isHidden {continue}
            if widget.isFolder {
                visibleFolderCount += 1
                if visibleFolderCount > 1 {return false}
                continue
            }
            else {
                visibleNonFolderCount += 1
                if visibleNonFolderCount > 0 {return false}
                continue
            }
        }
        return true
    }

    private static func putWidget(_ widget:OnScreenWidgetView, into folder:OnScreenWidgetView){
        guard !OnScreenWidgetView.getParentFolders(of: folder).contains(widget), !folder.isHidden else { return }
        let parentFolder = OnScreenWidgetView.mapping[widget.parentSequence]
        if parentFolder != nil {
            parentFolder?.sequenceSet.remove(widget.sequence)
        }
        widget.parentSequence = folder.sequence
        folder.sequenceSet.insert(widget.sequence)
        widget.isHidden = folder.folded
        if widget.isFolder, widget.bulkMoveEnabled {
            for sequence in widget.sequenceSet {
                guard let subWidget = OnScreenWidgetView.mapping[sequence] else {continue}
                subWidget.undoRelocation()
            }
        }
        /*
        if folder.buttonMode == .slideAndHold, widget.isFunctionalButton {
            widget.buttonMode = .slideToToggle
        } */
    }
    
    @objc static func setFree(widget:OnScreenWidgetView){
        let parentFolder = OnScreenWidgetView.mapping[widget.parentSequence]
        if parentFolder != nil {
            parentFolder?.sequenceSet.remove(widget.sequence)
        }
        widget.parentSequence = -1
        if widget.isFolder {
            if widget.folded {
                OnScreenWidgetView.set(folded: false, for: widget)
            }
            for sequence in widget.sequenceSet {
                guard let subWidget = OnScreenWidgetView.mapping[sequence] else {continue}
                subWidget.parentSequence = -1
            }
            widget.sequenceSet.removeAll()
        }
    }
    
    @objc static func restoreFoldedStates(){
        isRestoringFolderStates = true
        var unfoldedExclusiveFolder: OnScreenWidgetView?
        if unfoldedExclusiveFolderSequence != -1 {
            unfoldedExclusiveFolder = OnScreenWidgetView.mapping[unfoldedExclusiveFolderSequence]
        }
        
        for widget in OnScreenWidgetView.mapping.values {
            OnScreenWidgetView.setCollection(folded: widget.folded, for: widget, exception: unfoldedExclusiveFolder)
        }
        
        if(unfoldedExclusiveFolder != nil){
            OnScreenWidgetView.set(folded: false, for: unfoldedExclusiveFolder!)
            if OnScreenWidgetView.mapping[unfoldedExclusiveFolder!.parentSequence]?.buttonMode == .slideAndHold {
                unfoldedExclusiveFolder?.isHidden = true
            }
        }
        
        // print("postExclusiveUnfoldedSequences \(postExclusiveUnfoldedSequences) stamp \(CACurrentMediaTime())")
        for sequence in postExclusiveUnfoldedSequences {
            guard let folder = OnScreenWidgetView.mapping[sequence] else { continue }
            OnScreenWidgetView.set(folded: false, for: folder)
        }
        
        isRestoringFolderStates = false
    }
    
    @objc static weak var deepestButton: OnScreenWidgetView?{
        if let canvas = mapping.values.compactMap({ $0.foldedDefaultHostCanvas }).first(where: {
            $0.foldedDefaultLayout?.isActive == true
        }) {
            let ordered = canvas.subviews.flatMap { view -> [UIView] in
                view is FoldedKeyboardCanvas ? view.subviews : [view]
            }
            return ordered.compactMap { $0 as? OnScreenWidgetView }.first { $0.widgetType == .button }
        }
        var maxIndex: Int = Int.max
        var deepestButton: OnScreenWidgetView?
        for widget in OnScreenWidgetView.mapping.values.filter({ $0.widgetType == .button}){
            let currentIndex = widget.superview?.subviews.firstIndex(of: widget)
            if let currentIndex = currentIndex {
                if currentIndex < maxIndex {
                    maxIndex = currentIndex
                    deepestButton = widget
                }
            }
            else {continue}
        }
        return deepestButton
    }
    
    @objc static func getMaxSequence() -> Int16{
        return OnScreenWidgetView.mapping.keys.max() ?? -1
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            #if !os(tvOS)
            mousepadOptions?.dismiss()
            #endif
            removeVirtualKeyboardKeyFeedback()
            clearTouchTrackpoints()
            resetNativeMousepadGesture()
            return
        }
        // Factors may have been assigned while the workspace itself was detached.
        // Resolve them now against the attached workspace viewport.
        resizeWidgetView()
        updateComponentSize()
        Self.visibilityHelperStartIfNeeded()
        visibilityHelperUpdate()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        OnScreenWidgetView.installAutoDockIfNeeded()
        if superview == nil {
            autoDockStopCountdown()
            autoDockStopSettledAlphaTimer()
            autoDockRestoreOriginalSize()
            autoDockIsDocked = false
            label.alpha = 1
            autoDockRestoreOriginalAlpha()
            if self.motionControlButtonString == "GYRO" {
                if ControllerUtil.gamepadArrivalReported {self.motionHandler?.stopMotionUpdate(interruptNoneGyroInput: true)}
                self.motionHandler?.motionStarter = nil
            }
            if self.motionControlButtonString == "ACCEL" {}
            if self.motionControlButtonString == "MOTION" {}
            
            if self.widgetType == WidgetTypeEnum.button && !OnScreenWidgetView.editMode {
                if ControllerUtil.gamepadArrivalReported {self.sendComboButtonsUpEvent(comboStrings: self.comboButtonStrings)}
                self.functionalWidgetDelegate?.alterAbsTouchDragWith(mouseButton:BUTTON_LEFT)
            }
            
            if self.functionalButtonString == "PUSHTOTALK" && self.logicallyDown {
                MicHandler.sharedInstance?.setMicMuted(true)
            }
            
            buttonDownVisualEffectLayer.removeFromSuperlayer()
            for trackPoint in trackPointPool {
                trackPoint.removeFromSuperlayer()
            }
            trackPointMapping.removeAll()
            trackPointPool.removeAll()
            gamingWidget.detach()
            anchorBall.removeFromSuperlayer()
            l3r3Indicator.removeFromSuperlayer()
            upIndicator.removeFromSuperlayer()
            downIndicator.removeFromSuperlayer()
            leftIndicator.removeFromSuperlayer()
            rightIndicator.removeFromSuperlayer()
            anchorBall.removeFromSuperlayer()
            stickWheelAxis.removeFromSuperlayer()
            stickWheelLayer.removeFromSuperlayer()
            stickWheelLayerSmall.removeFromSuperlayer()
            self.inertialScroller.timer?.clean()
            if ControllerUtil.gamepadArrivalReported {
                self.clearLeftStickTouchPadFlag()
                self.clearRightStickTouchPadFlag()
            }
            self.autoTapTimer?.clean()
            self.onScreenControls = nil
        }
        else{
            self.superViewWidth = (superview?.bounds.size.width)!
            self.superViewHeight = (superview?.bounds.size.height)!
            // autoDockRestartCountdownIfNeeded()
        }
    }
    
    private static var horizontalGuideline: UIView = {
        let v = UIView(
            frame: CGRect(
                x: 0,
                y: 0,
                width: PublicUtils.currentScreen.bounds.width * 20,
                height: 2
            )
        )
        v.backgroundColor = .blue
        v.isHidden = true
        v.layer.shadowColor = UIColor.black.cgColor
        v.layer.shadowOffset = .zero
        v.layer.shadowOpacity = 0.5
        v.layer.shadowRadius = 2
        return v
    }()
    private static var verticalGuideline: UIView = {
        let v = UIView(
            frame: CGRect(
                x: 0,
                y: 0,
                width: 2,
                height: PublicUtils.currentScreen.bounds.height * 20
            )
        )
        v.backgroundColor = .blue
        v.isHidden = true
        v.layer.shadowColor = UIColor.black.cgColor
        v.layer.shadowOffset = .zero
        v.layer.shadowOpacity = 0.5
        v.layer.shadowRadius = 2
        return v
    }()
    @objc static var isHorizontallyAligned:Bool = false
    @objc static var alignedX:CGFloat = 0
    @objc static var isVerticallyAligned:Bool = false
    @objc static var alignedY:CGFloat = 0

    private static func updateStreamViewGuidelines(for widget:OnScreenWidgetView){
        if !widget.moveableButtonLongPressed() {return}
        let screenBounds = PublicUtils.screen(for: widget).bounds
        horizontalGuideline.bounds.size = CGSize(width: screenBounds.width * 20, height: 2)
        verticalGuideline.bounds.size = CGSize(width: 20, height: screenBounds.height * 2)
        if horizontalGuideline.superview == nil {
            widget.addSubview(horizontalGuideline)
            widget.addSubview(verticalGuideline)
            horizontalGuideline.isHidden = false
            verticalGuideline.isHidden = false
        }
        horizontalGuideline.center = CGPoint(x: widget.bounds.midX, y: widget.bounds.midY)
        verticalGuideline.center = CGPoint(x: widget.bounds.midX, y: widget.bounds.midY)
        
        var horizontallyAligned = false
        var verticallyAligned = false
        widget.forEachWidget{ otherWidget in
            guard otherWidget != widget, otherWidget.isHidden == false else {return}
            
            if widget.isFolder, widget.bulkMoveEnabled, widget.sequenceSet.contains(otherWidget.sequence) {return}
            verticallyAligned = verticallyAligned ? verticallyAligned : widget.center.x > otherWidget.center.x-2 && widget.center.x < otherWidget.center.x+2
            OnScreenWidgetView.isVerticallyAligned = verticallyAligned;
            if verticallyAligned {OnScreenWidgetView.alignedX = otherWidget.center.x}
            
            horizontallyAligned = horizontallyAligned ? horizontallyAligned : widget.center.y > otherWidget.center.y-2 && widget.center.y < otherWidget.center.y+2
            OnScreenWidgetView.isHorizontallyAligned = horizontallyAligned;
            if horizontallyAligned {OnScreenWidgetView.alignedY = otherWidget.center.y}
        }
        horizontalGuideline.backgroundColor = horizontallyAligned ? .yellow : .blue
        verticalGuideline.backgroundColor = verticallyAligned ? .yellow : .blue
    }
    
    private static func removeStreamViewGuidelines(){
        horizontalGuideline.removeFromSuperview()
        verticalGuideline.removeFromSuperview()
    }
    
deinit {
        // print("onScreenWidgetView deinit \(self.widgetLabel))")
    }
}

private final class DisplacementStickPadState {
    var stickInputScale: CGFloat = 35
    var relativeThumbSize: CGFloat?
    var relativeThumbReferenceLength: CGFloat?
    let stickAnchorColor: CGColor = UIColor.white.withAlphaComponent(0.75).cgColor
    let stickThumbColor: CGColor = UIColor(white: 1, alpha: 0.75).cgColor
    let stickThumbMaxOffset: CGFloat = 18
}

extension OnScreenWidgetView {
    private static var displacementStickPadStateKey: UInt8 = 0

    private var displacementStickPadState: DisplacementStickPadState {
        if let state = objc_getAssociatedObject(self, &Self.displacementStickPadStateKey) as? DisplacementStickPadState {
            return state
        }
        let state = DisplacementStickPadState()
        objc_setAssociatedObject(
            self,
            &Self.displacementStickPadStateKey,
            state,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        return state
    }

    private var stickInputScale: CGFloat {
        get { displacementStickPadState.stickInputScale }
        set { displacementStickPadState.stickInputScale = newValue }
    }

    private var stickAnchorColor: CGColor {
        displacementStickPadState.stickAnchorColor
    }

    private var stickThumbColor: CGColor {
        displacementStickPadState.stickThumbColor
    }

    private var stickThumbMaxOffset: CGFloat {
        displacementStickPadState.stickThumbMaxOffset
    }

    private var legacyJoystickScreenReferenceLength: CGFloat? {
        let screen = PublicUtils.currentScreen
        let size = screen.fixedCoordinateSpace.bounds.size
        let longSide = max(size.width, size.height)
        guard longSide.isFinite, longSide > 0 else { return nil }
        guard PublicUtils.isIPhone, PublicUtils.isFoldableRAMCached else { return longSide }

        let model = PublicUtils.hardwareModelName
        let key = "JoystickInnerScreenLongSidePoints.\(model)"
        // Duo's main screen is its cover. Only sample the local scene's inner
        // screen after it has actually moved there; hinge updates arrive earlier.
        if screen !== UIScreen.main,
           PublicUtils.hingeStatus == .fullyOpen || PublicUtils.hingeStatus == .partiallyOpen {
            if UserDefaults.standard.double(forKey: key) != Double(longSide) {
                UserDefaults.standard.set(Double(longSide), forKey: key)
            }
            return longSide
        }
        let recorded = UserDefaults.standard.double(forKey: key)
        if recorded.isFinite, recorded > 0 { return CGFloat(recorded) }
        // A closed cold launch has no connected inner UIScreen. The Duo inner
        // display is 2007 x 2853 at 3x: 669 x 951 points. Prefer live/cache data.
        // https://lakr233.github.io/vphone-cli/research/Guest/Evidence/duo-sim-baseline/appkit.html
        if model == "iPhone19,4" { return 951 }
        return nil
    }

    /// Broken-ring/dark thumbs already draw relative to the outer ring. Resolve
    /// old viewport-normalized component values once, rather than rescaling that
    /// dimensionless ratio whenever the widget canvas changes size.
    var relativeJoystickThumbSize: CGFloat? {
        guard isDisplacementBasedStickPad, gamingWidgetStyle == .brokenRing || gamingWidgetStyle == .dark else { return nil }
        if componentSizeFactor <= 10 { return componentSizeFactor }
        guard window != nil, let referenceLength = legacyJoystickScreenReferenceLength else { return nil }
        if let size = displacementStickPadState.relativeThumbSize,
           displacementStickPadState.relativeThumbReferenceLength == referenceLength { return size }
        let diameter = nearestEven(componentSizeFactor / 10000 * referenceLength)
        // Long-side editor units use a fixed 60 pt baseline, independent of a
        // short-side sizeReference, canvas aspect ratio, or current window size.
        let size = diameter / 60
        displacementStickPadState.relativeThumbSize = size
        displacementStickPadState.relativeThumbReferenceLength = referenceLength
        return size
    }

    @objc public func setupL3R3Indicator() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let indicatorFrame = CAShapeLayer()
        indicatorFrame.frame = CGRectMake(0, 0, 60 * highlightSizeFactor, 60 * highlightSizeFactor)
        indicatorFrame.cornerRadius = indicatorFrame.frame.width/2
        l3r3Indicator.borderWidth = 7 * min(highlightSizeFactor, 1.0)
        l3r3Indicator.frame = indicatorFrame.bounds.insetBy(dx: -l3r3Indicator.borderWidth, dy: -l3r3Indicator.borderWidth)
        l3r3Indicator.borderColor = UIColor.clear.cgColor

        l3r3Indicator.cornerRadius = indicatorFrame.cornerRadius + l3r3Indicator.borderWidth
        l3r3Indicator.backgroundColor = UIColor.clear.cgColor
        l3r3Indicator.fillColor = UIColor.clear.cgColor
        l3r3Indicator.path = UIBezierPath(
            roundedRect: l3r3Indicator.bounds,
            cornerRadius: l3r3Indicator.cornerRadius
        ).cgPath
        l3r3Indicator.borderColor = standardHighlightColor.cgColor
        l3r3Indicator.position = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        if !OnScreenWidgetView.isTweakingHighlight { l3r3Indicator.isHidden = true }

        if l3r3Indicator.superlayer == nil {
            layer.addSublayer(l3r3Indicator)
        }

        CATransaction.commit()
    }

    private func showl3r3Indicator() {
        if OnScreenWidgetView.buttonVisualFeedbackEnabled {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l3r3Indicator.position = CGPoint(x: touchBeganLocation.x, y: touchBeganLocation.y)
            l3r3Indicator.isHidden = false
            CATransaction.commit()
        }

        if vibrationOn {
            performVibrationFeedback()
        }
    }

    private func showDirectionPadStyle() {
        guard usesStyledDirectionPad, bounds.width > 0, bounds.height > 0 else { return }
        let diameter = getDiameter(lengthFactor: componentSizeFactor)
        denormalizedComponentSizeFactor = diameter / max(1, baselineDiameter)
        gamingWidget.configureDirectionPad(overallSize: diameter)
        gamingWidget.directionPadHighlightColor = standardHighlightColor.withAlphaComponent(highlightAlpha)
        gamingWidget.referenceSize = baselineDiameter
        gamingWidget.opacity = originalBackgroundAlpha
        gamingWidget.isFloating = touchPointAnchored
        let active = touchBegan && !OnScreenWidgetView.editMode
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        gamingWidget.show(in: layer, at: touchPointAnchored && active ? touchBeganLocation : center, active: active)
        var directions: GamingWidgetDirections = []
        if active && (!touchPointAnchored || firstTouchMoved) {
            if previousButtonMask & Direction.up.rawValue != 0 { directions.insert(.up) }
            if previousButtonMask & Direction.right.rawValue != 0 { directions.insert(.right) }
            if previousButtonMask & Direction.down.rawValue != 0 { directions.insert(.down) }
            if previousButtonMask & Direction.left.rawValue != 0 { directions.insert(.left) }
        }
        let radius = max(1, gamingWidget.overallSize / 2)
        gamingWidget.updateDirectionPad(
            offset: active && (!touchPointAnchored || firstTouchMoved)
                ? CGVector(dx: offsetX / radius, dy: offsetY / radius) : .zero,
            directions: directions, active: active)
        stickWheelAxis.isHidden = true
        sprintSign.isHidden = true
        walkSign.isHidden = true
        if OnScreenWidgetView.editMode { updateMovementThresholdPreview() }
    }

    @objc public func showStickIndicator() {
        guard isDisplacementBasedStickPad else { return }
        let scale = sensitivityFactorX * (stickThumbMaxOffset / stickInputScale)
        gamingWidget.overallSize = touchPointAnchored ? GamingWidget.floatingOverallSize
            : GamingWidget.defaultOverallSize / scale
        if let relativeSize = relativeJoystickThumbSize {
            denormalizedComponentSizeFactor = relativeSize
            gamingWidget.thumbSize = relativeSize
        } else {
            gamingWidget.thumbSize = componentSizeFactor > 10 ? denormalizedComponentSizeFactor : componentSizeFactor
        }
        gamingWidget.referenceSize = baselineDiameter
        gamingWidget.opacity = originalBackgroundAlpha
        gamingWidget.isFloating = touchPointAnchored
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let location = OnScreenWidgetView.editMode || isUpdatingViewportGeometry ? center
            : CGPoint(x: touchBeganLocation.x, y: touchBeganLocation.y - stickIndicatorOffset)
        gamingWidget.show(in: layer, at: touchPointAnchored ? location : center,
                                active: touchBegan && !OnScreenWidgetView.editMode && !isUpdatingViewportGeometry)
    }

    @objc public func updateStickIndicator() {
        if isDirectionPad { if usesStyledDirectionPad { showDirectionPadStyle() }; return }
        guard isDisplacementBasedStickPad else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        if isUpdatingViewportGeometry {
            // Geometry rebuilds must not reapply the old viewport's deflection.
            gamingWidget.update(anchor: center, thumb: center, active: false)
            return
        }
        if OnScreenWidgetView.editMode {
            let anchor = touchPointAnchored ? CGPoint(x: center.x, y: center.y - stickIndicatorOffset) : center
            gamingWidget.update(anchor: anchor, thumb: anchor, active: false)
            return
        }
        if gamingWidget.maximumThumbTravel != nil {
            gamingWidget.update(normalizedInput: CGVector(dx: stickOffsetVector.dx / stickMaxOffset,
                                                             dy: -stickOffsetVector.dy / stickMaxOffset),
                                   active: touchBegan)
            return
        }
        let x = touchInputToStickBallCoord(input: stickOffsetToWeightedTouchInput(offset: stickOffsetVector.dx))
        let y = touchInputToStickBallCoord(input: stickOffsetToWeightedTouchInput(offset: stickOffsetVector.dy))
        let position: CGPoint?
        if touchPointAnchored {
            position = firstTouchMoved ? CGPoint(x: touchBeganLocation.x + x,
                                                 y: touchBeganLocation.y - y - stickIndicatorOffset) : nil
        } else {
            let scale = sensitivityFactorX * (stickThumbMaxOffset / stickInputScale)
            let offset = CGPoint(x: center.x + x / scale, y: center.y - y / scale)
            position = offset.isValid ? offset : center
        }
        gamingWidget.update(thumb: position, active: touchBegan)
    }

    private func resetStickIndicator() {
        let point = touchPointAnchored
            ? CGPoint(x: touchBeganLocation.x, y: touchBeganLocation.y - stickIndicatorOffset)
            : CGPoint(x: bounds.midX, y: bounds.midY)
        gamingWidget.reset(to: point)
    }

    private func weightedTouchInputToStickOffset(input: CGFloat) -> CGFloat {
        let inputScale = isDisplacementBasedStickPad
            ? gamingWidget.touchInputScale(legacyScale: stickInputScale, legacyThumbOffset: stickThumbMaxOffset)
            : stickInputScale
        return stickMaxOffset * input / inputScale
    }

    private func stickOffsetToWeightedTouchInput(offset: CGFloat) -> CGFloat {
        offset * stickInputScale / stickMaxOffset
    }

    private func touchInputToStickBallCoord(input: CGFloat) -> CGFloat {
        if input > stickInputScale {
            return stickThumbMaxOffset
        }
        if input < -stickInputScale {
            return -stickThumbMaxOffset
        }
        return input * (stickThumbMaxOffset / stickInputScale)
    }
}

// MARK: - Widget Localization

extension OnScreenWidgetView {

    private func localizedKeyLabel(_ text: String) -> String {
        guard text == cmdString else { return text }

        switch Bundle.main.preferredLocalizations.first {
        case "ko":
            guard let jamo = Self.dubeolsikJamo[text] else { return text }
            return "\(text) \(jamo)"
        default:
            return text
        }
    }


    // MARK: - Korean (Dubeolsik)
    // In Korean, letter keys (cmd is the same single letter, so not gamepad A/B/X/Y) also show the 2-set jamo
    private static let dubeolsikJamo: [String: String] = [
        "Q": "ㅂ", "W": "ㅈ", "E": "ㄷ", "R": "ㄱ", "T": "ㅅ", "Y": "ㅛ", "U": "ㅕ", "I": "ㅑ", "O": "ㅐ", "P": "ㅔ",
        "A": "ㅁ", "S": "ㄴ", "D": "ㅇ", "F": "ㄹ", "G": "ㅎ", "H": "ㅗ", "J": "ㅓ", "K": "ㅏ", "L": "ㅣ",
        "Z": "ㅋ", "X": "ㅌ", "C": "ㅊ", "V": "ㅍ", "B": "ㅠ", "N": "ㅜ", "M": "ㅡ",
    ]
}

#if !os(tvOS)
// MARK: - Streaming mousepad quick customization

extension OnScreenWidgetView {
    private enum MousepadDrag {
        static let longPressKey = "OSC.mousepadLongPressDrag"
        static let durationKey = "OSC.mousepadLongPressDuration"
        static var longPress: Bool { UserDefaults.standard.bool(forKey: longPressKey) }
        static var duration: TimeInterval {
            let value = UserDefaults.standard.object(forKey: durationKey) as? NSNumber
            return min(1, max(0.3, value?.doubleValue ?? 0.5))
        }
    }

    private final class MousepadHold {
        weak var touch: UITouch?
        var moved = false
        var pressed = false

        init(_ touch: UITouch) { self.touch = touch }

        func releaseButton() {
            guard pressed else { return }
            pressed = false
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
        }

        deinit { releaseButton() }
    }

    private func beginMousepadHold(_ touch: UITouch) {
        guard mousepadOnboardingSession() == nil, Self.onboardingProbe == nil,
              let holdDuration = MousepadOptions.longPressDuration(for: self) else { return }
        // Keep the double-tap flag for the normal second click on lift, but don't
        // carry the first click's held button into pointer movement.
        if quickDoubleTapDetected {
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
        }
        let hold = MousepadHold(touch)
        mousepadHold = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + holdDuration) { [weak self, weak hold] in
            guard let self, let hold, self.mousepadHold === hold, !hold.moved,
                  let touch = hold.touch, touch.phase != .ended, touch.phase != .cancelled,
                  self.window != nil, !self.isHidden, !Self.editMode,
                  self.mouseButtonAction == .hovering, self.activeTouchesCount == 1, !self.twoTouchesDetected,
                  self.mousepadOnboardingSession() == nil, Self.onboardingProbe == nil else { return }
            hold.pressed = true
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
        }
    }

    private func finishMousepadHold(cancelled: Bool) {
        guard let hold = mousepadHold else { return }
        mousepadHold = nil
        // Short taps still flow through handleMousePadButtonActionUp unchanged.
        if cancelled || hold.pressed || hold.moved {
            hold.releaseButton()
            mousePointerMoved = true
            quickDoubleTapDetected = false
            touchTapTimeStamp = 0
        }
    }

    @objc(configureMousepadOptionsForProfile:orientation:)
    static func configureMousepadOptions(for profile: OSCProfile, orientation: OSCLayoutOrientation) {
        for folder in mapping.values where folder.isFolder && folder.widgetLabel == "=mousepad" {
            guard let pad = folder.sequenceSet.compactMap({ mapping[$0] }).first(where: {
                $0.parentSequence == folder.sequence && $0.widgetType == .touchPad && $0.touchPadString == "MOUSEPAD"
            }) else { continue }
            folder.mousepadOptions = MousepadOptions(folder: folder, pad: pad, profile: profile, orientation: orientation)
        }
    }

    @objc static func dismissMousepadCustomization() {
        MousepadOptions.activeMousepadCustomization?.dismiss()
    }

    private final class MousepadCustomizationOverlay: UIView {
        weak var pad: OnScreenWidgetView?
        let card: UIStackView

        init(window: UIWindow, card: UIStackView, pad: OnScreenWidgetView?) {
            self.card = card
            self.pad = pad
            super.init(frame: window.bounds)
            autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(card)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let portrait = bounds.height > bounds.width
            // Landscape insets can be symmetric. Use the orientation to locate the
            // camera side and the inset size to distinguish island-style cutouts.
            let islandOnLeft = window?.windowScene?.interfaceOrientation == .landscapeRight
                && safeAreaInsets.left > 50
            let useLeftInset = !portrait && (PublicUtils.isNonFoldableIPhone && islandOnLeft)
            let left = (useLeftInset ? safeAreaInsets.left : 0) + (useLeftInset ? 0 : 16)
            let right = (portrait ? 0 : safeAreaInsets.right) + 16
            let width = min(550, max(0, bounds.width - left - right))
            let size = card.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                    withHorizontalFittingPriority: .required,
                                                    verticalFittingPriority: .fittingSizeLevel)
            let room = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
            let top = safeAreaInsets.top + min(16, max(0, (room - size.height) / 2))
            card.frame = CGRect(origin: CGPoint(x: left, y: top), size: size)
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if card.frame.contains(point) { return super.hitTest(point, with: event) }
            // Only the mousepad being customized receives touches outside the card.
            if let pad, pad.window === window, !pad.isHidden, pad.isUserInteractionEnabled,
               pad.bounds.contains(convert(point, to: pad)) { return pad }
            return self
        }
    }

    @MainActor
    private final class MousepadOptions {
        private static let defaultsKey = "OSC.defaultMousepadSensitivity"
        private let title = "Customize Mouse Trackpad".localized
        private weak var folder: OnScreenWidgetView?
        private weak var pad: OnScreenWidgetView?
        private let profile: OSCProfile
        private let orientation: OSCLayoutOrientation
        private weak var tracking: UITouch?
        // Keep this gesture consumed even if another finger closes the panel first.
        private(set) weak var mousepadCustomizationTouch: UITouch?
        private var capsule: CountdownCapsule?
        static weak var activeMousepadCustomization: MousepadOptions?
        private var panel: MousepadCustomizationOverlay?
        private weak var mousepadDragPicker: UISegmentedControl?
        private weak var mousepadDurationSlider: UISlider?

        // Sample the visible controls at touch-down without changing global preferences.
        static func longPressDuration(for widget: OnScreenWidgetView) -> TimeInterval? {
            if let options = activeMousepadCustomization, options.pad === widget,
               let picker = options.mousepadDragPicker, let slider = options.mousepadDurationSlider {
                return picker.selectedSegmentIndex == 1 ? TimeInterval(slider.value) : nil
            }
            return MousepadDrag.longPress ? MousepadDrag.duration : nil
        }

        private var originalMousepadSensitivity: (x: CGFloat, y: CGFloat)?
        private var restoreFoldersAfterMousepadCustomization: (() -> Void)?

        private func beginMousepadCustomization(folder: OnScreenWidgetView, pad: OnScreenWidgetView, touch: UITouch) {
            Self.activeMousepadCustomization = self
            originalMousepadSensitivity = (pad.sensitivityFactorX, pad.sensitivityFactorY)
            let exclusive = OnScreenWidgetView.unfoldedExclusiveFolderSequence
            var coexist = OnScreenWidgetView.postExclusiveUnfoldedSequences
            var folded = OnScreenWidgetView.mapping.filter { $0.value.isFolder }.mapValues { $0.folded }
            // The slide menu is temporarily held open by the initiating finger.
            for parent in OnScreenWidgetView.getParentFolders(of: folder)
                where parent.buttonMode == .slideAndHold && parent.capturedTouches.contains(touch) {
                parent.mousepadParentToggleSuppressionTouch = touch
                folded[parent.sequence] = true
                coexist.remove(parent.sequence)
            }
            restoreFoldersAfterMousepadCustomization = { [weak folder] in
                guard let folder, OnScreenWidgetView.mapping[folder.sequence] === folder else { return }
                for (id, state) in folded { OnScreenWidgetView.mapping[id]?.folded = state }
                OnScreenWidgetView.unfoldedExclusiveFolderSequence = exclusive
                OnScreenWidgetView.postExclusiveUnfoldedSequences = coexist
                OnScreenWidgetView.restoreFoldedStates()
            }
            let mode = folder.revealMode
            folder.revealMode = .exclusive
            OnScreenWidgetView.set(folded: false, for: folder)
            folder.revealMode = mode
            if folder.parentSequence != -1 { folder.isHidden = true }
        }

        private var usesDefault: Bool { profile.name == "Default" || profile.embedWithDefaultLayout }

        init(folder: OnScreenWidgetView, pad: OnScreenWidgetView, profile: OSCProfile, orientation: OSCLayoutOrientation) {
            self.folder = folder
            self.pad = pad
            self.profile = profile
            self.orientation = orientation
            if usesDefault, let saved = UserDefaults.standard.object(forKey: Self.defaultsKey) as? NSNumber {
                apply(CGFloat(saved.doubleValue))
            }
        }

        private func apply(_ value: CGFloat) {
            pad?.sensitivityFactorX = value
            pad?.sensitivityFactorY = value
        }

        private var stream: StreamFrameViewController? {
            guard !OnScreenWidgetView.editMode, OnScreenWidgetView.onboardingProbe == nil,
                  let folder, let pad, let window = folder.window,
                  OnScreenWidgetView.mapping[folder.sequence] === folder,
                  OnScreenWidgetView.mapping[pad.sequence] === pad,
                  let host = folder.functionalWidgetDelegate as? StreamFrameViewController,
                  !host.streamOnboardingActive, host.presentedViewController == nil,
                  !window.subviews.contains(where: { $0 is MagnifierOnboarding }) else { return nil }
            return host
        }

        func probe(_ touch: UITouch, inside: Bool) {
            guard inside else { end(touch); return }
            guard Self.activeMousepadCustomization == nil, tracking == nil, capsule == nil, panel == nil, touch.phase == .moved,
                  let folder, !folder.isHidden, folder.isUserInteractionEnabled,
                  let window = folder.window, stream != nil else { return }
            tracking = touch
            capsule = CountdownCapsule.show(in: window, name: title, symbol: "gear") { [weak self] in
                guard let self else { return }
                self.capsule?.removeFromSuperview()
                self.capsule = nil
                guard Self.activeMousepadCustomization == nil, let touch = self.tracking, touch.phase == .stationary || touch.phase == .moved,
                      let folder = self.folder, !folder.isHidden, folder.isUserInteractionEnabled,
                      folder.bounds.contains(touch.location(in: folder)),
                      let window = folder.window, let pad = self.pad, self.stream != nil else { return }
                self.mousepadCustomizationTouch = touch
                self.beginMousepadCustomization(folder: folder, pad: pad, touch: touch)
                self.present(in: window, value: pad.sensitivityFactorX)
            }
            capsule?.alpha = 0.75
        }

        func finish(_ touch: UITouch) -> Bool {
            end(touch)
            guard mousepadCustomizationTouch === touch else { return false }
            mousepadCustomizationTouch = nil
            return true
        }

        private func end(_ touch: UITouch) {
            guard tracking === touch else { return }
            tracking = nil
            capsule?.removeFromSuperview()
            capsule = nil
        }

        func dismiss() {
            tracking = nil
            capsule?.removeFromSuperview()
            capsule = nil
            panel?.removeFromSuperview()
            panel = nil
            if let originalMousepadSensitivity {
                pad?.sensitivityFactorX = originalMousepadSensitivity.x
                pad?.sensitivityFactorY = originalMousepadSensitivity.y
                self.originalMousepadSensitivity = nil
            }
            restoreFoldersAfterMousepadCustomization?()
            restoreFoldersAfterMousepadCustomization = nil
            if Self.activeMousepadCustomization === self { Self.activeMousepadCustomization = nil }
        }

        private func present(in window: UIWindow, value: CGFloat) {
            let maximumSensitivity: Float = 6
            let actionFontSize: CGFloat = 17

            let heading = UILabel()
            heading.text = title + " " + "(Test directly outside this window)".localized
            heading.font = .preferredFont(forTextStyle: .headline)
            heading.numberOfLines = 0
            let label = UILabel()
            label.font = .monospacedDigitSystemFont(ofSize: 16, weight: .regular)
            label.numberOfLines = 0
            let slider = UISlider()
            slider.minimumValue = 0
            slider.maximumValue = maximumSensitivity
            slider.value = Float(value)
            slider.accessibilityLabel = title
            label.text = LocalizationHelper.localizedString(forKey: "Sensitivity: %.2f", slider.value)
            slider.addAction(UIAction { [weak self, weak slider] _ in
                guard let slider else { return }
                label.text = LocalizationHelper.localizedString(forKey: "Sensitivity: %.2f", slider.value)
                self?.apply(CGFloat(slider.value))
            }, for: .valueChanged)

            let dragLabel = UILabel()
            dragLabel.font = label.font
            dragLabel.text = "Drag Method".localized
            let picker = UISegmentedControl(items: ["Double Tap".localized, "Long Press".localized])
            picker.accessibilityLabel = dragLabel.text
            picker.selectedSegmentIndex = MousepadDrag.longPress ? 1 : 0
            mousepadDragPicker = picker
            let dragRow = UIStackView(arrangedSubviews: [dragLabel, picker])
            dragRow.axis = .vertical
            dragRow.spacing = 4

            let timeLabel = UILabel()
            timeLabel.font = label.font
            let duration = UISlider()
            duration.minimumValue = 0.3
            duration.maximumValue = 1
            duration.value = Float(MousepadDrag.duration)
            mousepadDurationSlider = duration
            duration.addAction(UIAction { [weak duration] _ in
                guard let duration else { return }
                timeLabel.text = LocalizationHelper.localizedString(forKey: "Long Press Duration: %.2f s", duration.value)
                duration.accessibilityLabel = timeLabel.text
            }, for: .valueChanged)
            duration.sendActions(for: .valueChanged)
            let timeRow = UIStackView(arrangedSubviews: [timeLabel, duration])
            timeRow.axis = .vertical
            timeRow.spacing = 4
            timeLabel.numberOfLines = 0
            timeRow.isHidden = picker.selectedSegmentIndex == 0
            picker.addAction(UIAction { [weak self, weak picker] _ in
                timeRow.isHidden = picker?.selectedSegmentIndex != 1
                self?.panel?.setNeedsLayout()
            }, for: .valueChanged)

            let cancel = UIButton(type: .system)
            cancel.setTitle("Cancel".localized, for: .normal)
            cancel.addAction(UIAction { [weak self] _ in self?.dismiss() }, for: .touchUpInside)
            let save = UIButton(type: .system)
            save.setTitle("Save".localized, for: .normal)
            save.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let value = CGFloat(slider.value)
                guard self.save(value) else {
                    label.text = "Could not save mouse sensitivity.".localized
                    return
                }
                UserDefaults.standard.set(picker.selectedSegmentIndex == 1, forKey: MousepadDrag.longPressKey)
                UserDefaults.standard.set(Double(duration.value), forKey: MousepadDrag.durationKey)
                self.apply(value)
                self.originalMousepadSensitivity = nil
                self.dismiss()
            }, for: .touchUpInside)
            for button in [cancel, save] {
                button.titleLabel?.font = .systemFont(ofSize: actionFontSize, weight: .semibold)
            }
            let actions = UIStackView(arrangedSubviews: [cancel, save])
            actions.distribution = .fillEqually
            let card = UIStackView(arrangedSubviews: [heading, label, slider, dragRow, timeRow, actions])
            card.axis = .vertical
            card.spacing = 8
            card.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.5)
            card.layer.cornerRadius = 20
            card.layer.borderWidth = 0.5
            card.layer.borderColor = UIColor.separator.cgColor
            // The overlay already handles safe-area positioning outside the card.
            card.insetsLayoutMarginsFromSafeArea = false
            card.isLayoutMarginsRelativeArrangement = true
            card.layoutMargins = UIEdgeInsets(top: 20, left: 22, bottom: 12, right: 22)
            let overlay = MousepadCustomizationOverlay(window: window, card: card, pad: pad)
            actions.heightAnchor.constraint(equalToConstant: 44).isActive = true
            panel = overlay
            window.addSubview(overlay)
        }

        private func save(_ value: CGFloat) -> Bool {
            guard let host = stream, let folder, let pad else { return false }
            if usesDefault {
                UserDefaults.standard.set(Double(value), forKey: Self.defaultsKey)
                return true
            }

            let manager = OSCProfilesManager.sharedManager(.zero)
            let cache = host.cachedWidgetProfiles ?? manager.currentProfiles
            let cached = manager.findProfile(byName: profile.name, inProfileArray: cache)
            // Preserve changes saved since the selector loaded, including the other orientation.
            let profiles = manager.getAllProfiles()
            guard let stored = manager.findProfile(byName: profile.name, inProfileArray: profiles) else { return false }
            func states(_ source: OSCProfile) -> NSMutableArray {
                OSCProfilesManager.hasIndependentLayouts(source) && source.layoutOrientation != orientation
                    ? source.secondaryButtonStatesEncoded : source.buttonStatesEncoded
            }
            func mousepad(in source: OSCProfile) -> (Int, OnScreenButtonState)? {
                var foundFolder = false
                var match: (Int, OnScreenButtonState)?
                for (index, item) in states(source).enumerated() {
                    guard let data = item as? Data else { continue }
                    let state = manager.unarchiveButtonStateEncoded(data)
                    guard state.widgetType == 1 else { continue }
                    if state.sequence == folder.sequence && state.alias == "=mousepad" && state.name.contains("FOLDER") {
                        foundFolder = true
                    }
                    if state.sequence == pad.sequence && state.parentSequence == folder.sequence && state.name == "MOUSEPAD" {
                        match = (index, state)
                    }
                    if foundFolder, let match { return match }
                }
                return nil
            }
            guard let (index, state) = mousepad(in: stored) else { return false }
            state.sensitivityFactorX = value
            state.sensitivityFactorY = value
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: state, requiringSecureCoding: true) else { return false }
            states(stored)[index] = data
            manager.persistProfileOrder(profiles)
            if let cached, let (slot, _) = mousepad(in: cached) { states(cached)[slot] = data }
            if profile !== cached, let (slot, _) = mousepad(in: profile) { states(profile)[slot] = data }
            return true
        }
    }
}
#endif
