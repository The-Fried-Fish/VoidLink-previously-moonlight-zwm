//
//  Onboarding.swift
//  VoidLink
//
//  Created by True砖家 on 2026.11.28
//  Copyright © 2026 True砖家 @ Bilibili. All rights reserved.
//


import UIKit

#if !os(tvOS)

// MARK: - HostCard onboarding

/// A versioned, once-per-install tour. The overlay owns all touches, including its clear holes.
/// A frozen illustration also keeps discovery updates and collection-cell reuse from moving targets.
final class HostCardOnboarding: UIView, UIGestureRecognizerDelegate {
    private static let completionKey = "HostCardOnboarding.v1.completed"
    private static let shared = HostCardOnboarding()

    static func install(on card: HostCardView) {
#if !os(tvOS)
        let gesture = UILongPressGestureRecognizer(target: shared, action: #selector(firstTouch(_:)))
        gesture.minimumPressDuration = 0
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = true
        gesture.delegate = shared
        card.addGestureRecognizer(gesture)
#endif
    }

    private var isFoundationHost = false
    private var messages: [String] { [
        isFoundationHost
            ? "Tap the host icon to open Host Settings (display policies, custom resolutions, IP management).".localized
            : "Tap the host icon to open Host Settings (custom resolutions, IP management).".localized,
        LocalizationHelper.localizedString(forKey: "Tap “%@” or the upper-right area to open the app list.",
                                           "Applications".localized),
        LocalizationHelper.localizedString(forKey: "Tap “%@” to stream the first app directly.",
                                           "  Launch".localized.trimmingCharacters(in: .whitespacesAndNewlines)),
        "The beacon icon represents Foundation-Sunshine. The Wi-Fi icon represents a generic Sunshine host.".localized
    ] }
    private weak var sourceCard: HostCardView?
    private var originalCardRect = CGRect.zero
    private var illustrationSize = CGSize.zero
    private var regions: [[CGRect]] = []
    private var step = 0
    private var countdownTimer: DispatchSourceTimer?
    private let illustration = UIImageView()
    private let shade = CAShapeLayer()
    private let outlines = CAShapeLayer()
    private let arrows = CAShapeLayer()
    private let panel = UIView()
    private let textScroll = UIScrollView()
    private let message = UILabel()
    private let progress = UILabel()
    private let nextButton = UIButton(type: .system)

    private init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(illustration)
        OnboardingStyle.configureShade(shade)
        layer.addSublayer(shade)
        for shape in [outlines, arrows] {
            OnboardingStyle.configureStroke(shape)
            layer.addSublayer(shape)
        }
        panel.backgroundColor = UIColor(white: 0.12, alpha: 1)
        panel.layer.cornerRadius = 16
        addSubview(panel)
        panel.addSubview(progress)
        panel.addSubview(textScroll)
        textScroll.addSubview(message)
        panel.addSubview(nextButton)
        progress.textColor = .lightGray
        progress.font = .systemFont(ofSize: 13, weight: .medium)
        message.textColor = .white
        message.font = .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.numberOfLines = 0
        nextButton.setTitle("Next".localized, for: .normal)
        nextButton.setTitleColor(.white, for: .normal)
        nextButton.backgroundColor = ThemeManager.appPrimaryColor
        nextButton.layer.cornerRadius = 10
        nextButton.titleLabel?.font = .boldSystemFont(ofSize: 17)
        nextButton.addTarget(self, action: #selector(advance), for: .touchUpInside)
        accessibilityViewIsModal = true
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard superview == nil, !UserDefaults.standard.bool(forKey: Self.completionKey),
              let card = gestureRecognizer.view as? HostCardView,
              card.host?.state == .online, card.host?.pairState == PairState(rawValue: 2),
              card.window != nil,
              card.parentViewController?.hasNoPresentedVC == true else { return false }
        return true
    }

    @objc private func firstTouch(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, superview == nil,
              let card = gesture.view as? HostCardView, let host = card.host,
              host.state == .online, host.pairState == PairState(rawValue: 2),
              let window = card.window else { return }
        // Resolve nested scroll views from the cell outwards before measuring the illustration.
        var ancestor = card.superview
        while let view = ancestor {
            if let scroll = view as? UIScrollView {
                scroll.setContentOffset(scroll.contentOffset, animated: false)
                scroll.scrollRectToVisible(card.convert(card.bounds, to: scroll).insetBy(dx: -8, dy: -8), animated: false)
                scroll.layoutIfNeeded()
            }
            ancestor = view.superview
        }
        window.layoutIfNeeded()
        sourceCard = card
        isFoundationHost = host.isFs
        originalCardRect = card.convert(card.bounds, to: window)

        // Freeze the card so discovery updates cannot change the illustration mid-tour.
        illustrationSize = card.bounds.size
        regions = card.onboardingFocusRegions
        illustration.image = UIGraphicsImageRenderer(size: illustrationSize).image { context in
            card.layer.render(in: context.cgContext)
        }
        step = 0
        frame = window.bounds
        window.addSubview(self)
        showStep()
    }

    private func showStep() {
        message.text = messages[step]
        progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", step + 1, messages.count)
        textScroll.setContentOffset(.zero, animated: false)
        setNeedsLayout()
        layoutIfNeeded()
        startCountdown()
        UIAccessibility.post(notification: .screenChanged, argument: message)
    }

    private func startCountdown() {
        countdownTimer?.cancel()
        var remainingSeconds = 1
        updateNextButton(remainingSeconds: remainingSeconds)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            remainingSeconds -= 1
            self.updateNextButton(remainingSeconds: remainingSeconds)
            if remainingSeconds == 0 {
                self.countdownTimer?.cancel()
                self.countdownTimer = nil
            }
        }
        countdownTimer = timer
        timer.resume()
    }

    private func updateNextButton(remainingSeconds: Int) {
        let title = LocalizationHelper.localizedString(forKey: step == messages.count - 1 ? "Done" : "Next")
        nextButton.isEnabled = remainingSeconds == 0
        nextButton.alpha = nextButton.isEnabled ? 1 : 0.5
        nextButton.setTitle(remainingSeconds > 0
                            ? LocalizationHelper.localizedString(forKey: "%@ (%d)", title, remainingSeconds)
                            : title, for: .normal)
    }

    @objc private func advance() {
        guard nextButton.isEnabled else { return }
        if step + 1 < messages.count {
            step += 1
            showStep()
        } else {
            UserDefaults.standard.set(true, forKey: Self.completionKey)
            dismiss()
        }
    }

    @objc private func interrupted() { dismiss() }

    private func dismiss() {
        countdownTimer?.cancel()
        countdownTimer = nil
        removeFromSuperview()
        illustration.image = nil
        sourceCard = nil
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard illustrationSize.width > 0 else { return }
        let safe = bounds.inset(by: safeAreaInsets).insetBy(dx: 16, dy: 16)
        guard safe.width > 0, safe.height > 0 else { return }
        let gap: CGFloat = 28
        var cardRect = originalCardRect
        if let card = sourceCard, card.window === window {
            cardRect = card.convert(card.bounds, to: self)
        }
        let scale = min(1, safe.width / illustrationSize.width, safe.height / illustrationSize.height)
        cardRect.size = CGSize(width: illustrationSize.width * scale, height: illustrationSize.height * scale)
        cardRect.origin.x = min(max(cardRect.minX, safe.minX), safe.maxX - cardRect.width)
        cardRect.origin.y = min(max(cardRect.minY, safe.minY), safe.maxY - cardRect.height)
        let sideWidth = max(safe.maxX - cardRect.maxX - gap, cardRect.minX - safe.minX - gap)
        let panelWidth = min(340, sideWidth >= 220 ? sideWidth : safe.width)
        let textWidth = panelWidth - 32
        let textHeight = ceil(message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let panelHeight = min(textHeight + 110, max(130, safe.height * 0.62))
        let panelSize = CGSize(width: panelWidth, height: min(panelHeight, safe.height))

        // Prefer a side of the actual card with room; every candidate must fit the safe area.
        let candidates = [
            CGRect(x: cardRect.maxX + gap, y: cardRect.midY - panelSize.height / 2, width: panelSize.width, height: panelSize.height),
            CGRect(x: cardRect.minX - gap - panelSize.width, y: cardRect.midY - panelSize.height / 2, width: panelSize.width, height: panelSize.height),
            CGRect(x: cardRect.midX - panelSize.width / 2, y: cardRect.maxY + gap, width: panelSize.width, height: panelSize.height),
            CGRect(x: cardRect.midX - panelSize.width / 2, y: cardRect.minY - gap - panelSize.height, width: panelSize.width, height: panelSize.height)
        ].map { rect -> CGRect in
            var result = rect
            if rect.minX >= cardRect.maxX || rect.maxX <= cardRect.minX {
                result.origin.y = min(max(rect.minY, safe.minY), safe.maxY - rect.height)
            } else {
                result.origin.x = min(max(rect.minX, safe.minX), safe.maxX - rect.width)
            }
            return result
        }
        if let position = candidates.first(where: { safe.contains($0) }) {
            panel.frame = position
        } else {
            // Compact landscape / large text: fit the illustration above a scrollable caption.
            let availableHeight = max(1, safe.height - panelSize.height - gap)
            let compactScale = min(scale, availableHeight / illustrationSize.height)
            cardRect.size = CGSize(width: illustrationSize.width * compactScale, height: illustrationSize.height * compactScale)
            cardRect.origin = CGPoint(x: safe.midX - cardRect.width / 2, y: safe.minY)
            panel.frame = CGRect(x: safe.midX - panelSize.width / 2, y: safe.maxY - panelSize.height,
                                 width: panelSize.width, height: panelSize.height)
        }
        illustration.frame = cardRect
        progress.frame = CGRect(x: 16, y: 12, width: textWidth, height: 18)
        textScroll.frame = CGRect(x: 16, y: 38, width: textWidth, height: max(1, panel.bounds.height - 106))
        message.frame = CGRect(x: 0, y: 0, width: textWidth, height: textHeight)
        textScroll.contentSize = message.bounds.size
        nextButton.frame = CGRect(x: 16, y: panel.bounds.height - 56, width: textWidth, height: 44)

        let mask = UIBezierPath(rect: bounds)
        let borders = UIBezierPath()
        let connections = UIBezierPath()
        let ratio = cardRect.width / illustrationSize.width
        for region in regions[step] {
            let focus = CGRect(x: cardRect.minX + region.minX * ratio, y: cardRect.minY + region.minY * ratio,
                               width: region.width * ratio, height: region.height * ratio).insetBy(dx: -3, dy: -3)
            let hole = UIBezierPath(roundedRect: focus, cornerRadius: step == 3 ? focus.height / 2 : 10 * ratio)
            mask.append(hole)
            borders.append(hole)
            OnboardingStyle.appendArrow(from: panel.frame, to: focus, path: connections)
        }
        shade.path = mask.cgPath
        outlines.path = borders.cgPath
        arrows.path = connections.cgPath
    }

}

// MARK: - Shared onboarding drawing

private enum OnboardingStyle {
    static func configureShade(_ layer: CAShapeLayer) {
        layer.fillRule = .evenOdd
        layer.fillColor = UIColor.black.withAlphaComponent(0.2).cgColor
    }

    static func configureStroke(_ layer: CAShapeLayer) {
        layer.fillColor = UIColor.clear.cgColor
        layer.strokeColor = UIColor.white.cgColor
        layer.lineWidth = 2
        layer.lineJoin = .round
        layer.lineCap = .round
    }

    static func calloutAboveTarget(_ target: CGRect, size: CGSize, within safe: CGRect)
        -> (frame: CGRect, start: CGPoint, end: CGPoint) {
        let frame = CGRect(x: min(max(target.midX - size.width / 2, safe.minX), safe.maxX - size.width),
                           y: max(safe.minY, target.minY - size.height - 24),
                           width: size.width, height: size.height)
        return (frame, CGPoint(x: frame.midX, y: frame.maxY), CGPoint(x: target.midX, y: target.minY - 5))
    }

    static func appendArrow(from box: CGRect, to focus: CGRect, path: UIBezierPath) {
        let start: CGPoint
        let end: CGPoint
        if box.minX >= focus.maxX {
            start = CGPoint(x: box.minX, y: min(max(focus.midY, box.minY + 12), box.maxY - 12))
            end = CGPoint(x: focus.maxX + 5, y: focus.midY)
        } else if box.maxX <= focus.minX {
            start = CGPoint(x: box.maxX, y: min(max(focus.midY, box.minY + 12), box.maxY - 12))
            end = CGPoint(x: focus.minX - 5, y: focus.midY)
        } else if box.minY >= focus.maxY {
            start = CGPoint(x: min(max(focus.midX, box.minX + 12), box.maxX - 12), y: box.minY)
            end = CGPoint(x: focus.midX, y: focus.maxY + 5)
        } else {
            start = CGPoint(x: min(max(focus.midX, box.minX + 12), box.maxX - 12), y: box.maxY)
            end = CGPoint(x: focus.midX, y: focus.minY - 5)
        }
        appendArrow(from: start, to: end, path: path)
    }

    static func appendArrow(from start: CGPoint, to end: CGPoint, path: UIBezierPath) {
        path.move(to: start)
        path.addLine(to: end)
        let angle = atan2(end.y - start.y, end.x - start.x)
        for offset: CGFloat in [-0.5, 0.5] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x - 9 * cos(angle + offset), y: end.y - 9 * sin(angle + offset)))
        }
    }
}

// MARK: - Shared onboarding termination UI

/// Modules supply their warning and exit behavior; button styling and actions are shared.
@MainActor
enum OnboardingTerminationUI {
    static func configureButton(_ button: UIButton, target: Any, action: Selector) {
        button.setTitle("Maybe Later".localized, for: .normal)
        button.setTitleColor(.systemBlue, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15)
        button.addTarget(target, action: action, for: .touchUpInside)
    }

    static func confirmation(message: String, onTerminate: @escaping () -> Void,
                             onContinue: @escaping () -> Void) -> UIAlertController {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "End Guide".localized, style: .destructive) { [weak alert] _ in
            AlertControllerUtil.afterActionDismissal(of: alert, then: onTerminate)
        })
        alert.addAction(UIAlertAction(title: "Continue Guide".localized, style: .cancel) { [weak alert] _ in
            AlertControllerUtil.afterActionDismissal(of: alert, then: onContinue)
        })
        return alert
    }
}

// MARK: - StreamView onboarding

#if !os(tvOS)
/// Lives above the reveal controller and its menus. Only touches beginning inside the
/// current edge hole pass through, so the real stream recognizers perform the lesson.
@objc final class StreamViewOnboarding: UIView, OnScreenWidgetOnboardingProbe {
    private static let edgeCompletionKey = "StreamViewOnboarding.v13.completed"
    private static let widgetCompletionKey = "StreamViewOnboarding.widgets.v1.22.completed"
    @objc var dismissalHandler: (() -> Void)?
    @objc var widgetsCompletionHandler: (() -> Void)?
    // e916dac6's first-stream tip stored true in hasStreamedBefore when shown.
    // Both automatic lessons share this legacy admission gate, while retaining
    // independent completion tokens. Explicit widget restarts bypass the gate.
    private static func allowsAutomaticLessons(defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: "hasStreamedBefore")
    }

    static func needsEdgeLesson(defaults: UserDefaults = .standard) -> Bool {
        allowsAutomaticLessons(defaults: defaults) && !defaults.bool(forKey: edgeCompletionKey)
    }

    private enum Step {
        case settings, showingSettings, closingSettings, toolbox, showingToolbox, closingToolbox
        case widgetsDocked, selectingMousepad, openingMousepad
        case mousepadIntroduction, practicingMousepad, practicingRightClick, rightClickSucceeded
        case closingWidgetsDocked, selectingCloseMousepad, closingMousepad
        case widgetsUndocked, selectingKeyboard, openingKeyboard, showingKeyboard
        case navigationReady, selectingNavigation, openingNavigation
        case editReady, holdingEdit, functionsReady, holdingFunctions
        case numpadReady, openingNumpad, showingNumpad, closeNumpadReady, closingNumpad
        case cleanupOpeningWidgets, cleanupClosingKeyboard, cleanupClosingWidgets, finishingNavigation
        case heldPadReady, openingHeldPad, usingHeldPad, heldPadSucceeded
        case shortcutsReady, holdingShortcuts, showingShortcuts, selectingGamepad
        case showingGamepad, gamepadCloseReady, selectingCloseGamepad, terminationHelp, dismissed
    }
    private enum HeldPadKind {
        case arrows, mouseWheel

        var folderLabel: String { self == .arrows ? "=arrows" : "=mouseWheel" }
        var command: String { self == .arrows ? "ARROWPAD" : "WHEEL" }
        var openingPrompt: String {
            self == .arrows ? "Press and hold to open the [Arrow keys] touchpad.".localized
                : "Press and hold to open the [Mouse wheel] touchpad.".localized
        }
        var practicePrompt: String {
            self == .arrows ? "Keep holding with your left hand, and slide on the [Arrow keys] touchpad with your right hand.".localized
                : "Keep holding with your left hand, and slide on the [Mouse wheel] touchpad with your right hand.".localized
        }
        var successPrompt: String {
            self == .arrows ? "Arrow-key touchpad practice completed. Release your fingers to continue.".localized
                : "Mouse-wheel touchpad practice completed. Release your fingers to continue.".localized
        }
    }
    private var heldPadKind: HeldPadKind = .arrows
    private var step: Step = .settings
    private var isWidgetProfileEligible = false
    private var gamepadFolderLabel = "=virtualGamepad"
    private weak var streamView: UIView?
    private let settingsEdge: UIRectEdge
    private let distance: CGFloat
    private let tolerance: CGFloat
    private var closeSettings: (() -> Void)?
    private var pendingClose: DispatchWorkItem?
    private var focus = CGRect.zero
    private var focusPath = UIBezierPath()
    private weak var toolboxController: UIViewController?
    private weak var widgetsFolder: OnScreenWidgetView?
    private weak var keyboardFolder: OnScreenWidgetView?
    private weak var navigationFolder: OnScreenWidgetView?
    private weak var editComponent: OnScreenWidgetView?
    private weak var functionsComponent: OnScreenWidgetView?
    private weak var numpadComponent: OnScreenWidgetView?
    private weak var heldPadFolder: OnScreenWidgetView?
    private weak var heldPad: OnScreenWidgetView?
    private var heldPadFolderTouch: UITouch?
    private var heldPadTouch: UITouch?
    private var heldPadTouchBeganAt: CFTimeInterval?
    private var heldPadReleasePending = false
    private var shortcutsHoldStartedAt: CFTimeInterval?
    private weak var standardGamepadFolder: OnScreenWidgetView?
    private var gamepadPreviewStartedAt: CFTimeInterval?
    private var componentTouch: UITouch?
    private var componentReleasePending = false
    private var componentPreviewStartedAt: CFTimeInterval?
    private var suspendedWidgetsAutoDock = false
    private var keyboardPreviewStartedAt: CFTimeInterval?
    private weak var mousepadFolder: OnScreenWidgetView?
    private weak var practiceMousepad: OnScreenWidgetView?
    private var practiceTouch: UITouch?
    private var rightClickTouches: Set<UITouch> = []
    private var practiceHasRecentTap = false
    private var practiceDragSucceeded = false
    private var practiceLastTouchEndedAt: CFTimeInterval?
    private var practiceFeedbackIsFailure = false
    private var practiceFailureDismiss: DispatchWorkItem?
    private var practiceSkipReveal: DispatchWorkItem?
    private var practiceSkipAvailable = false
    private enum PracticeLesson { case introduction, dragging, rightClick, arrows, wheel }
    private var skipRevealLesson: PracticeLesson?
    private var suppressedPracticeTouches: Set<UITouch> = []
    private var widgetDisplayLink: CADisplayLink?
    private var trainingTouch: UITouch?
    private var trainingStart = CGPoint.zero
    private var initialWidgetSwipeFailures = 0
    private weak var widgetReleaseTarget: OnScreenWidgetView?
    private var endingWidgetTouch = false
    private var restoredWidgetsForTraining = false
    private var streamRect = CGRect.zero
    private let shade = CAShapeLayer()
    private let outlines = CAShapeLayer()
    private let arrows = CAShapeLayer()
    private let panel = UIView()
    private let message = UILabel()
    private let progress = UILabel()
    private let distanceLabel = UILabel()
    private let textScroll = UIScrollView()
    private let startPracticeButton = UIButton(type: .system)
    private let skipPracticeButton = UIButton(type: .system)
    private let terminateButton = UIButton(type: .system)
    private let terminationFinishButton = UIButton(type: .system)
    private var terminationAvailable = false
    private var terminationPromptVisible = false
    private weak var terminationAlert: UIAlertController?
    private let practiceFeedback = UILabel()

    private static func supportsWidgetLesson(profileName: String?, embedWithDefaultLayout: Bool) -> Bool {
        profileName == "Default" || (profileName == "Pencil Pro" && embedWithDefaultLayout)
    }

    private static func widgetLessonAvailable(in view: UIView?) -> Bool {
        guard PublicUtils.isIPhone, !PublicUtils.isFoldableRAMCached else { return true }
        if let orientation = view?.window?.windowScene?.interfaceOrientation, orientation != .unknown {
            return !orientation.isPortrait
        }
        let bounds = view?.window?.bounds ?? view?.bounds ?? .zero
        return bounds.width > 0 && bounds.width >= bounds.height
    }

    private static func needsWidgetLesson(profileName: String?, embedWithDefaultLayout: Bool, in view: UIView?,
                                          restarting: Bool = false) -> Bool {
        guard restarting || allowsAutomaticLessons(), widgetLessonAvailable(in: view),
              supportsWidgetLesson(profileName: profileName, embedWithDefaultLayout: embedWithDefaultLayout) else { return false }
        return !UserDefaults.standard.bool(forKey: widgetCompletionKey)
    }

    // Also covers the interval before installation while profile/settings UI closes.
    @objc(shouldSuppressGamepadOverlayForWidgetProfileName:embedWithDefaultLayout:inView:)
    static func shouldSuppressGamepadOverlay(widgetProfileName: String?, embedWithDefaultLayout: Bool, in view: UIView?) -> Bool {
        !PublicUtils.isRunningOnMacAsiPadApp &&
            (needsEdgeLesson() || needsWidgetLesson(profileName: widgetProfileName, embedWithDefaultLayout: embedWithDefaultLayout, in: view))
    }

    @objc(prepareWidgetRestartForProfileName:embedWithDefaultLayout:inView:)
    static func prepareWidgetRestart(profileName: String?, embedWithDefaultLayout: Bool, in view: UIView?) -> Bool {
        guard !PublicUtils.isRunningOnMacAsiPadApp, !OnScreenWidgetView.editMode,
              view?.window != nil, widgetLessonAvailable(in: view),
              supportsWidgetLesson(profileName: profileName, embedWithDefaultLayout: embedWithDefaultLayout) else { return false }
        UserDefaults.standard.removeObject(forKey: widgetCompletionKey)
        return true
    }

    @objc(prepareWidgetRestartLayoutInView:)
    static func prepareWidgetRestartLayout(in view: UIView) -> Bool {
        guard !OnScreenWidgetView.editMode, let root = OnScreenWidgetView.mapping.values.first(where: {
            $0.isFolder && $0.widgetLabel == "=widgets" && $0.isDescendant(of: view)
        }) else { return false }
        OnScreenWidgetView.disableFolderAnimation(for: 2)
        UIView.performWithoutAnimation {
            root.setAutoDock(enabled: true)
            root.restoreFromAutoDock(animated: false)
            root.isHidden = false
            let descendants = OnScreenWidgetView.mapping.values.filter {
                $0.isFolder && $0 !== root && OnScreenWidgetView.getParentFolders(of: $0).contains(root)
            }.sorted { OnScreenWidgetView.getParentFolders(of: $0).count > OnScreenWidgetView.getParentFolders(of: $1).count }
            for folder in descendants { OnScreenWidgetView.set(folded: true, for: folder) }
            OnScreenWidgetView.set(folded: true, for: root)
            root.cancelAutoDockCountdown()
            root.triggerAutoDockNow()
        }
        return root.autoDockIsDocked
    }

    @objc static func install(on streamView: UIView, settingsEdge: UIRectEdge,
                             distance: CGFloat, tolerance: CGFloat,
                             widgetProfileName: String?, widgetProfileEmbedsDefaultLayout: Bool, restartingWidgets: Bool,
                             closeSettings: @escaping () -> Void) -> StreamViewOnboarding? {
        guard !PublicUtils.isRunningOnMacAsiPadApp,
              let window = streamView.window else { return nil }
        let edgesCompleted = restartingWidgets || !needsEdgeLesson()
        if edgesCompleted && !needsWidgetLesson(profileName: widgetProfileName, embedWithDefaultLayout: widgetProfileEmbedsDefaultLayout,
                                                in: streamView, restarting: restartingWidgets) { return nil }
        let overlay = StreamViewOnboarding(streamView: streamView, settingsEdge: settingsEdge,
                                          distance: distance, tolerance: tolerance, closeSettings: closeSettings)
        overlay.updateWidgetProfile(name: widgetProfileName,
                                    embedWithDefaultLayout: widgetProfileEmbedsDefaultLayout, widgetsReloaded: false)
        overlay.frame = window.bounds
        window.addSubview(overlay)
        if edgesCompleted {
            overlay.beginWidgetLesson()
        } else {
            overlay.showStep()
        }
        return overlay.superview == nil ? nil : overlay
    }

    @objc(updateWidgetProfileName:embedWithDefaultLayout:widgetsReloaded:)
    func updateWidgetProfile(name: String?, embedWithDefaultLayout: Bool, widgetsReloaded: Bool) {
        isWidgetProfileEligible = Self.supportsWidgetLesson(profileName: name, embedWithDefaultLayout: embedWithDefaultLayout)
        gamepadFolderLabel = name == "Pencil Pro" && embedWithDefaultLayout ? "Pencil Pro" : "=virtualGamepad"
        if isWidgetLesson && (!isWidgetProfileEligible || !Self.widgetLessonAvailable(in: streamView) || widgetsReloaded) {
            // Rebuilt views invalidate this lesson's captured targets. The controller
            // can start a fresh widget-only lesson after this reload, without consuming it.
            dismiss()
        }
    }

    private init(streamView: UIView, settingsEdge: UIRectEdge, distance: CGFloat,
                 tolerance: CGFloat, closeSettings: @escaping () -> Void) {
        self.streamView = streamView
        self.settingsEdge = settingsEdge
        self.distance = distance
        self.tolerance = tolerance
        self.closeSettings = closeSettings
        super.init(frame: .zero)
        backgroundColor = .clear
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        OnboardingStyle.configureShade(shade)
        layer.addSublayer(shade)
        for shape in [outlines, arrows] {
            OnboardingStyle.configureStroke(shape)
            layer.addSublayer(shape)
        }
        panel.backgroundColor = UIColor(white: 0.12, alpha: 1)
        panel.layer.cornerRadius = 16
        addSubview(panel)
        panel.addSubview(progress)
        panel.addSubview(textScroll)
        textScroll.addSubview(message)
        progress.font = .systemFont(ofSize: 13, weight: .medium)
        progress.textColor = .lightGray
        message.font = .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .white
        message.numberOfLines = 0
        distanceLabel.font = .boldSystemFont(ofSize: 15)
        distanceLabel.textColor = .white
        distanceLabel.textAlignment = .center
        addSubview(distanceLabel)
        for button in [startPracticeButton, skipPracticeButton, terminationFinishButton] {
            button.setTitleColor(.white, for: .normal)
            button.backgroundColor = ThemeManager.appPrimaryColor
            button.layer.cornerRadius = 10
            button.titleLabel?.font = .boldSystemFont(ofSize: 17)
            button.isHidden = true
            panel.addSubview(button)
        }
        OnboardingTerminationUI.configureButton(terminateButton, target: self, action: #selector(terminateWidgetGuideTapped))
        terminateButton.isHidden = true
        panel.addSubview(terminateButton)
        terminationFinishButton.setTitle("Ok".localized, for: .normal)
        terminationFinishButton.addTarget(self, action: #selector(finishTerminatedWidgetGuide), for: .touchUpInside)
        startPracticeButton.setTitle("Start".localized, for: .normal)
        skipPracticeButton.setTitle("Next".localized, for: .normal)
        startPracticeButton.addTarget(self, action: #selector(startMousepadPractice), for: .touchUpInside)
        skipPracticeButton.addTarget(self, action: #selector(skipMousepadPractice), for: .touchUpInside)
        practiceFeedback.font = .preferredFont(forTextStyle: .body)
        practiceFeedback.adjustsFontForContentSizeCategory = true
        practiceFeedback.numberOfLines = 0
        panel.addSubview(practiceFeedback)
        accessibilityViewIsModal = true
        NotificationCenter.default.addObserver(self, selector: #selector(dismiss),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc var awaitingSettings: Bool { step == .settings && superview != nil }
    @objc var awaitingToolbox: Bool { step == .toolbox && superview != nil }

    @objc func settingsGestureRecognized() {
        guard awaitingSettings else { return }
        step = .showingSettings
        skipPracticeButton.isHidden = true
        skipPracticeButton.isEnabled = false
        setNeedsLayout()
    }

    /// Called by the reveal controller after its animation, rather than timing the animation.
    @objc func settingsDidChange(expanded: Bool) {
        if step == .showingSettings && expanded {
            pendingClose?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.step == .showingSettings, self.superview != nil else { return }
                self.step = .closingSettings
                self.closeSettings?()
            }
            pendingClose = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        } else if !expanded && (step == .closingSettings || step == .showingSettings) {
            pendingClose?.cancel()
            pendingClose = nil
            step = .toolbox
            showStep()
        }
    }

    @objc func toolboxDidOpen(_ controller: UIViewController) {
        guard awaitingToolbox else { return }
        step = .showingToolbox
        skipPracticeButton.isHidden = true
        skipPracticeButton.isEnabled = false
        terminateButton.isHidden = true
        setNeedsLayout()
        toolboxController = controller
        pendingClose?.cancel()
        let work = DispatchWorkItem { [weak self, weak controller] in
            guard let self, self.step == .showingToolbox, self.superview != nil else { return }
            guard let controller, controller.presentingViewController != nil else {
                self.dismiss()
                return
            }
            self.step = .closingToolbox
            controller.dismiss(animated: true) { [weak self] in
                guard let self, self.step == .closingToolbox, self.superview != nil else { return }
                self.completeEdgeLesson()
            }
        }
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func completeEdgeLesson() {
        UserDefaults.standard.set(true, forKey: Self.edgeCompletionKey)
        guard Self.allowsAutomaticLessons(), isWidgetProfileEligible,
              Self.widgetLessonAvailable(in: streamView),
              !UserDefaults.standard.bool(forKey: Self.widgetCompletionKey) else {
            dismiss()
            return
        }
        beginWidgetLesson()
    }

    @objc func dismiss() {
        guard step != .dismissed else { return }
        terminationAlert?.dismiss(animated: false)
        terminationAlert = nil
        terminationPromptVisible = false
        let shouldCloseSettings = step == .showingSettings || step == .closingSettings
        let shouldCloseToolbox = step == .showingToolbox
        let shouldResetWidgets = trainingTouch != nil
        let activeComponent = navigationComponentTarget
        let activeComponentTouch = componentTouch
        let wasHoldingComponent = step == .holdingEdit || step == .holdingFunctions
        let heldFolderTouch = heldPadFolderTouch
        step = .dismissed
        widgetsCompletionHandler = nil
        heldPadFolderTouch = nil
        heldPadTouch = nil
        heldPadTouchBeganAt = nil
        if let heldFolderTouch, let folder = heldPadFolder {
            folder.finishOnboardingSlide(touches: [heldFolderTouch])
            if !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        }
        if heldPadKind == .arrows { heldPad?.endOnboardingArrowPadInteraction() }
        componentTouch = nil
        componentReleasePending = false
        if let activeComponent, let activeComponentTouch {
            activeComponent.finishOnboardingSlide(touches: [activeComponentTouch])
            if wasHoldingComponent { OnScreenWidgetView.set(folded: true, for: activeComponent) }
        }
        practiceMousepad?.endOnboardingMousepadPractice()
        practiceSkipReveal?.cancel()
        practiceSkipReveal = nil
        practiceFailureDismiss?.cancel()
        practiceFailureDismiss = nil
        practiceTouch = nil
        rightClickTouches.removeAll()
        suppressedPracticeTouches.removeAll()
        widgetDisplayLink?.invalidate()
        widgetDisplayLink = nil
        finishWidgetTouch()
        if OnScreenWidgetView.onboardingProbe === self { OnScreenWidgetView.onboardingProbe = nil }
        if shouldResetWidgets, let folder = widgetsFolder {
            OnScreenWidgetView.set(folded: true, for: folder)
            if !folder.autoDockIsDocked { folder.triggerAutoDockNow() }
        }
        if suspendedWidgetsAutoDock {
            suspendedWidgetsAutoDock = false
            widgetsFolder?.setAutoDock(enabled: true)
        }
        widgetsFolder?.restartAutoDockCountdown()
        pendingClose?.cancel()
        pendingClose = nil
        if shouldCloseSettings { closeSettings?() }
        if shouldCloseToolbox { toolboxController?.dismiss(animated: false) }
        toolboxController = nil
        closeSettings = nil
        removeFromSuperview()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        let handler = dismissalHandler
        dismissalHandler = nil
        handler?()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if terminationPromptVisible { return nil }
        if step == .terminationHelp {
            return panel.frame.contains(point) ? super.hitTest(point, with: event) : self
        }
        // UIKit retains the touch's initial target while the finger travels beyond the hole.
        if !panel.isHidden, panel.frame.contains(point) { return super.hitTest(point, with: event) }
        if isShortcutsLesson {
            if trainingTouch == nil, (step == .shortcutsReady || step == .gamepadCloseReady), let folder = widgetsFolder,
               !folder.isHidden, folder.isUserInteractionEnabled, focusPath.contains(point) {
                return folder.hitTest(convert(point, to: folder), with: event) ?? self
            }
            return self
        }
        if isHeldPadLesson {
            if let folder = heldPadFolder, !folder.isHidden, folder.isUserInteractionEnabled,
               folder.convert(folder.bounds, to: self).insetBy(dx: -4, dy: -4).contains(point) {
                return folder.hitTest(convert(point, to: folder), with: event) ?? self
            }
            if (step == .usingHeldPad || step == .heldPadSucceeded), let pad = heldPad,
               !pad.isHidden, pad.isUserInteractionEnabled,
               pad.convert(pad.bounds, to: self).insetBy(dx: -4, dy: -4).contains(point) {
                return pad.hitTest(convert(point, to: pad), with: event) ?? self
            }
            return self
        }
        if isNavigationComponentLesson {
            if !hidesNavigationComponentHUD, let target = navigationComponentTarget,
               target.isUserInteractionEnabled, !target.isHidden, focusPath.contains(point) {
                return target.hitTest(convert(point, to: target), with: event) ?? self
            }
            return self
        }
        if (step == .practicingMousepad || step == .practicingRightClick),
           let pad = practiceMousepad, focusPath.contains(point) {
            return pad.hitTest(convert(point, to: pad), with: event) ?? self
        }
        if (step == .widgetsDocked || step == .closingWidgetsDocked), trainingTouch == nil,
           let folder = widgetsFolder, folder.autoDockIsDocked, folder.isUserInteractionEnabled,
           focusPath.contains(point) {
            // Route directly to the docked folder so overlapping widgets cannot steal the lesson.
            return folder.hitTest(convert(point, to: folder), with: event) ?? self
        }
        if (step == .widgetsUndocked || step == .navigationReady), trainingTouch == nil,
           let folder = widgetsFolder, folder.isUserInteractionEnabled, focusPath.contains(point) {
            return folder.hitTest(convert(point, to: folder), with: event) ?? self
        }
        if (awaitingSettings || awaitingToolbox) && focusPath.contains(point) { return nil }
        return super.hitTest(point, with: event)
    }

    private var activeEdge: UIRectEdge {
        let isToolbox = step == .toolbox || step == .showingToolbox || step == .closingToolbox
        return isToolbox ? (settingsEdge == .left ? .right : .left) : settingsEdge
    }

    private func showStep() {
        updatePracticeNextAvailability()
        isHidden = terminationPromptVisible
        terminateButton.isHidden = !isWidgetLesson || !terminationAvailable || step == .terminationHelp
        terminationFinishButton.isHidden = step != .terminationHelp
        let edge = LocalizationHelper.localizedString(forKey: activeEdge == .left ? "left" : "right")
        let menu = LocalizationHelper.localizedString(forKey: step == .toolbox ? "Toolbox" : "Settings Menu")
        message.text = LocalizationHelper.localizedString(
            forKey: "Swipe inward from the highlighted %@ edge by %d%% of the window width to open %@.",
            edge, Int(distance * 100), menu)
        progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", step == .toolbox ? 2 : 1, 2)
        distanceLabel.text = String(format: "%d%%", Int(distance * 100))
        if isWidgetLesson {
            let selecting = step != .widgetsDocked && step != .closingWidgetsDocked
            progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", isClosingWidgetLesson ? 2 : 1, 4)
                + (isClosingWidgetLesson ? " · 2.4" : (selecting ? " · 1.2" : " · 1.1"))
            message.text = LocalizationHelper.localizedString(forKey: selecting
                ? (isClosingWidgetLesson ? "Slide here again, then release to close the secondary controls."
                   : "Slide here, then release to open the mouse touchpad.")
                : "Swipe upward from the screen edge here to open the widgets menu.")
            if isMousepadPracticeStep {
                progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", 2, 4)
                    + (step == .mousepadIntroduction ? " · 2.1" : " · 2.2")
                message.text = LocalizationHelper.localizedString(forKey: step == .mousepadIntroduction
                    ? "VoidLink's touchpad uses the same double-tap-and-hold dragging gesture as a Windows laptop. Please practice now."
                    : "Quickly double-tap and hold, then move your finger to drag the mouse.")
                if isRightClickLesson {
                    progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", 2, 4) + " · 2.3"
                    message.text = "Quickly tap the touchpad with two fingers to right-click.".localized
                }
            }
        }
        if isKeyboardLesson {
            progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", 3, 4)
            message.text = step == .widgetsUndocked ? "Press and hold [Widgets menu].".localized
                : (step == .showingKeyboard ? "Explore the widget keyboard.".localized
                   : "Slide here, then release to open the widget keyboard.".localized)
        }
        if isNavigationLesson {
            progress.text = "Explore PC navigation components".localized
            message.text = step == .navigationReady ? "Press and hold [Widgets menu].".localized
                : "Slide here, then release to open the PC navigation components.".localized
            switch step {
            case .editReady, .holdingEdit:
                message.text = "Press and hold to open the [Edit] component.".localized
            case .functionsReady, .holdingFunctions:
                message.text = "Press and hold to open the [Function keys] component.".localized
            case .numpadReady, .openingNumpad, .showingNumpad:
                message.text = "Tap to open the numeric keypad.".localized
            case .closeNumpadReady, .closingNumpad:
                message.text = "Tap again to close the numeric keypad.".localized
            case .heldPadReady, .openingHeldPad:
                message.text = heldPadKind.openingPrompt
            case .usingHeldPad:
                message.text = heldPadKind.practicePrompt
            case .heldPadSucceeded:
                message.text = heldPadKind.successPrompt
            case .shortcutsReady, .holdingShortcuts:
                message.text = "Press and hold [Widgets menu].".localized
            case .showingShortcuts:
                message.text = "There are many shortcuts on the left. Keep holding.".localized
            case .selectingGamepad:
                message.text = "Slide here, then release to open the standard gamepad layout.".localized
            case .showingGamepad:
                message.text = "Explore the standard gamepad layout.".localized
            case .gamepadCloseReady:
                message.text = "Press and hold [Widgets menu].".localized
            case .selectingCloseGamepad:
                message.text = "Slide here, then release to close the gamepad components.".localized
            default: break
            }
        }
        progress.font = .systemFont(ofSize: isNavigationLesson ? 20 : 13, weight: isNavigationLesson ? .bold : .medium)
        progress.textColor = isNavigationLesson ? .white : .lightGray
        progress.numberOfLines = isNavigationLesson ? 0 : 1
        arrows.isHidden = hidesMousepadArrows || step == .showingKeyboard || hidesNavigationComponentHUD
        startPracticeButton.isHidden = step != .mousepadIntroduction
        skipPracticeButton.setTitle((isRightClickLesson || isHeldPadLesson ? "Skip this step" : "Next").localized, for: .normal)
        skipPracticeButton.isHidden = !(step == .toolbox || showsPracticeNext)
        skipPracticeButton.isEnabled = step == .toolbox || showsPracticeNext
        if step == .terminationHelp {
            progress.text = "End Guide".localized
            message.text = "You can restart the widget operation guide here at any time.".localized
            startPracticeButton.isHidden = true
            skipPracticeButton.isHidden = true
            practiceFeedback.text = nil
        }
        distanceLabel.isHidden = isWidgetLesson
        textScroll.setContentOffset(.zero, animated: false)
        setNeedsLayout()
        layoutIfNeeded()
        UIAccessibility.post(notification: .screenChanged, argument: message)
    }

    // MARK: - Widget guide termination and restart spotlight

    private func layoutWidgetTerminationButton() {
        let width = min(max(0, panel.bounds.width - 32), terminateButton.sizeThatFits(CGSize(width: panel.bounds.width, height: 28)).width + 16)
        terminateButton.frame = CGRect(x: panel.bounds.width - 16 - width, y: panel.bounds.height - 32, width: width, height: 28)
    }

    @objc private func terminateWidgetGuideTapped() {
        guard !terminateButton.isHidden, step != .dismissed, step != .terminationHelp,
              !terminationPromptVisible, let presenter = StreamFrameViewController.sharedInstance() else { return }
        let alert = OnboardingTerminationUI.confirmation(
            message: "The widget operation guide is important for understanding VoidLink's touch streaming interactions. Are you sure you want to end it?".localized,
            onTerminate: { [weak self] in self?.showWidgetTerminationHelp() },
            onContinue: { [weak self] in
                guard let self, self.step != .dismissed else { return }
                self.terminationAlert = nil
                self.terminationPromptVisible = false
                self.showStep()
            })
        terminationAlert = alert
        terminationPromptVisible = true
        isHidden = true
        presenter.present(alert, animated: true)
    }

    private func showWidgetTerminationHelp() {
        guard step != .dismissed, let root = widgetsFolder else { return }
        let activeComponent = navigationComponentTarget
        step = .terminationHelp
        terminationAlert = nil
        terminationPromptVisible = false
        pendingClose?.cancel()
        pendingClose = nil
        practiceSkipReveal?.cancel()
        practiceFailureDismiss?.cancel()
        practiceMousepad?.endOnboardingMousepadPractice()
        practiceTouch = nil
        if let touch = componentTouch { activeComponent?.finishOnboardingSlide(touches: [touch]) }
        componentTouch = nil
        if let touch = heldPadFolderTouch { heldPadFolder?.finishOnboardingSlide(touches: [touch]) }
        heldPadFolderTouch = nil
        heldPad?.endOnboardingArrowPadInteraction()
        heldPadTouch = nil
        finishWidgetTouch()
        root.restoreFromAutoDock(animated: false)
        if !suspendedWidgetsAutoDock {
            suspendedWidgetsAutoDock = true
            root.setAutoDock(enabled: false)
        }
        root.cancelAutoDockCountdown()
        OnScreenWidgetView.disableFolderAnimation(for: 1)
        let folders = OnScreenWidgetView.mapping.values.filter {
            $0.isFolder && $0 !== root && OnScreenWidgetView.getParentFolders(of: $0).contains(root)
        }.sorted { OnScreenWidgetView.getParentFolders(of: $0).count > OnScreenWidgetView.getParentFolders(of: $1).count }
        for folder in folders { OnScreenWidgetView.set(folded: true, for: folder) }
        OnScreenWidgetView.set(folded: false, for: root)
        showStep()
    }

    private func layoutWidgetTerminationHelp() {
        shade.frame = bounds
        let target = OnScreenWidgetView.mapping.values.first { widget in
            guard widget.widgetLabel == "=restartOnboarding", widget.window === window, !widget.isHidden,
                  let root = widgetsFolder else { return false }
            return OnScreenWidgetView.getParentFolders(of: widget).contains(root)
        }
        focus = target.map { $0.convert($0.bounds, to: self).insetBy(dx: -4, dy: -4).intersection(bounds) } ?? .zero
        focusPath = focus.isEmpty ? UIBezierPath() : UIBezierPath(roundedRect: focus, cornerRadius: 10)
        let mask = UIBezierPath(rect: bounds)
        mask.append(focusPath)
        shade.path = mask.cgPath
        outlines.path = focusPath.cgPath
        panel.isHidden = false
        arrows.isHidden = focus.isEmpty
        layoutLessonPanel(near: focus.isEmpty ? CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1) : focus)
        let arrow = UIBezierPath()
        if !focus.isEmpty { OnboardingStyle.appendArrow(from: panel.frame, to: focus, path: arrow) }
        arrows.path = arrow.cgPath
    }

    @objc private func finishTerminatedWidgetGuide() {
        guard step == .terminationHelp else { return }
        UserDefaults.standard.set(true, forKey: Self.widgetCompletionKey)
        if let root = widgetsFolder { OnScreenWidgetView.set(folded: true, for: root) }
        widgetsCompletionHandler = nil
        dismiss()
    }

    // MARK: - END Widget guide termination and restart spotlight

    // MARK: - Widget onboarding: docked menu

    private var isWidgetLesson: Bool {
        step == .terminationHelp || step == .widgetsDocked || step == .selectingMousepad || step == .openingMousepad
            || isClosingWidgetLesson || isMousepadPracticeStep || isKeyboardLesson || isNavigationLesson
    }

    private var isKeyboardLesson: Bool {
        step == .widgetsUndocked || step == .selectingKeyboard || step == .openingKeyboard || step == .showingKeyboard
    }

    private var isNavigationLesson: Bool {
        step == .navigationReady || step == .selectingNavigation || step == .openingNavigation || isNavigationComponentLesson || isHeldPadLesson || isShortcutsLesson
    }

    private var isShortcutsLesson: Bool {
        step == .shortcutsReady || step == .holdingShortcuts || step == .showingShortcuts || step == .selectingGamepad
            || step == .showingGamepad || step == .gamepadCloseReady || step == .selectingCloseGamepad
    }

    private var isHeldPadLesson: Bool {
        step == .heldPadReady || step == .openingHeldPad || step == .usingHeldPad || step == .heldPadSucceeded
    }

    private var practiceLesson: PracticeLesson? {
        switch step {
        case .mousepadIntroduction: return .introduction
        case .practicingMousepad: return .dragging
        case .practicingRightClick, .rightClickSucceeded: return .rightClick
        case .heldPadReady, .openingHeldPad, .usingHeldPad, .heldPadSucceeded:
            return heldPadKind == .arrows ? .arrows : .wheel
        default: return nil
        }
    }

    private var showsInitialWidgetNext: Bool {
        step == .widgetsDocked && trainingTouch == nil && initialWidgetSwipeFailures >= 1
    }

    private var showsPracticeNext: Bool {
        showsInitialWidgetNext || (practiceLesson != nil && practiceSkipAvailable)
    }
    private var showsHeldPadSkip: Bool { isHeldPadLesson && showsPracticeNext }

    /// Keep the reveal deadline across feedback updates and held-folder transitions.
    private func updatePracticeNextAvailability() {
        let lesson = practiceLesson
        guard skipRevealLesson != lesson else { return }
        practiceSkipReveal?.cancel()
        practiceSkipReveal = nil
        skipRevealLesson = lesson
        practiceSkipAvailable = false
        guard let lesson else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.practiceLesson == lesson, self.superview != nil else { return }
            self.practiceSkipReveal = nil
            self.practiceSkipAvailable = true
            self.showStep()
            UIAccessibility.post(notification: .layoutChanged, argument: self.skipPracticeButton)
        }
        practiceSkipReveal = work
        let delay: TimeInterval = lesson == .arrows || lesson == .wheel ? 0.5 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var isNavigationComponentLesson: Bool {
        switch step {
        case .editReady, .holdingEdit, .functionsReady, .holdingFunctions,
             .numpadReady, .openingNumpad, .showingNumpad, .closeNumpadReady, .closingNumpad,
             .cleanupOpeningWidgets, .cleanupClosingKeyboard, .cleanupClosingWidgets, .finishingNavigation:
            return true
        default: return false
        }
    }

    private var isNavigationCleanup: Bool {
        step == .cleanupOpeningWidgets || step == .cleanupClosingKeyboard
            || step == .cleanupClosingWidgets || step == .finishingNavigation
    }

    private var hidesNavigationComponentHUD: Bool {
        step == .holdingEdit || step == .holdingFunctions || step == .openingNumpad
            || step == .showingNumpad || step == .closingNumpad || isNavigationCleanup
    }

    private var navigationComponentTarget: OnScreenWidgetView? {
        switch step {
        case .editReady, .holdingEdit: return editComponent
        case .functionsReady, .holdingFunctions: return functionsComponent
        case .numpadReady, .openingNumpad, .showingNumpad, .closeNumpadReady, .closingNumpad: return numpadComponent
        default: return nil
        }
    }

    private var isClosingWidgetLesson: Bool {
        step == .closingWidgetsDocked || step == .selectingCloseMousepad || step == .closingMousepad
    }

    private var hidesMousepadArrows: Bool { step == .openingMousepad || isMousepadPracticeStep }

    private var isMousepadPracticeStep: Bool {
        step == .mousepadIntroduction || step == .practicingMousepad || isRightClickLesson
    }

    private var isRightClickLesson: Bool {
        step == .practicingRightClick || step == .rightClickSucceeded
    }

    private func beginWidgetLesson() {
        guard isWidgetProfileEligible, Self.widgetLessonAvailable(in: streamView), let streamView,
              let folder = OnScreenWidgetView.mapping.values.first(where: {
                  $0.widgetLabel == "=widgets" && $0.isFolder && $0.autoDockEnabled
                      && !$0.isHidden && $0.isDescendant(of: streamView)
              }),
              let mousepad = OnScreenWidgetView.mapping.values.first(where: {
                  $0.widgetLabel == "=mousepad" && $0.isFolder && !$0.sequenceSet.isEmpty
                      && $0.isDescendant(of: streamView)
                      && (folder.sequenceSet.contains($0.sequence) || $0.parentSequence == folder.sequence)
              }), !OnScreenWidgetView.editMode else {
            // A custom profile may omit these defaults. Never trap it behind the mask
            // or consume the token without the final lesson being completed.
            dismiss()
            return
        }
        widgetsFolder = folder
        mousepadFolder = mousepad
        OnScreenWidgetView.onboardingProbe = self
        widgetDisplayLink = CADisplayLink(target: self, selector: #selector(updateWidgetLesson))
        widgetDisplayLink?.preferredFramesPerSecond = 30
        widgetDisplayLink?.add(to: .main, forMode: .common)
        resetWidgetLesson()
    }

    private func resetWidgetLesson() {
        if isNavigationLesson {
            resetNavigationLesson()
            return
        }
        if isKeyboardLesson {
            resetKeyboardLesson()
            return
        }
        let closing = isClosingWidgetLesson
        finishWidgetTouch()
        guard let folder = widgetsFolder, let mousepad = mousepadFolder else { dismiss(); return }
        step = closing ? .closingWidgetsDocked : .widgetsDocked
        if !closing && !mousepad.folded { OnScreenWidgetView.set(folded: true, for: mousepad) }
        if !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        folder.cancelAutoDockCountdown()
        if !folder.autoDockIsDocked { folder.triggerAutoDockNow() }
        showStep()
    }

    private func finishWidgetTouch() {
        if let touch = trainingTouch {
            endingWidgetTouch = true
            widgetsFolder?.finishOnboardingSlide(touches: [touch])
            endingWidgetTouch = false
        }
        widgetReleaseTarget = nil
        trainingTouch = nil
        if restoredWidgetsForTraining {
            restoredWidgetsForTraining = false
            // Keep the stream edge recognizers deferred until the current touch event ends,
            // just as the normal auto-dock touch wrapper does.
            DispatchQueue.main.async { OnScreenWidgetView.deferSlideGestureDueToAutoDockRestore = false }
        }
    }

    func allowsOnboardingButtonAction(in widget: OnScreenWidgetView, isPress: Bool) -> Bool {
        if step == .terminationHelp { return false }
        guard OnScreenWidgetView.onboardingProbe === self else { return true }
        if isHeldPadLesson {
            return widget === heldPadFolder || ((step == .usingHeldPad || step == .heldPadSucceeded) && widget === heldPad)
        }
        if isNavigationComponentLesson {
            return !isNavigationCleanup && step != .showingNumpad && widget === navigationComponentTarget
        }
        if (step == .practicingMousepad || step == .practicingRightClick), widget === practiceMousepad { return true }
        // Preserve visual feedback for every button, but permit business actions only
        // on finger-up: the held root folder must fold, and the selected target may open.
        guard !isPress, endingWidgetTouch else { return false }
        return widget === widgetReleaseTarget
            || (widget === widgetsFolder && widget.isFolder && widget.buttonMode == .slideAndHold)
    }

    func handleOnboardingTouch(in widget: OnScreenWidgetView, touches: Set<UITouch>,
                               phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
        if isShortcutsLesson { return handleShortcutsTouch(in: widget, touches: touches, phase: phase) }
        if isHeldPadLesson {
            return handleHeldPadTouch(in: widget, touches: touches, phase: phase)
        }
        if isNavigationComponentLesson {
            return handleNavigationComponentTouch(in: widget, touches: touches, phase: phase)
        }
        if widget === practiceMousepad {
            let suppressed = suppressedPracticeTouches.intersection(touches)
            if !suppressed.isEmpty {
                if phase == .ended || phase == .cancelled { suppressedPracticeTouches.subtract(suppressed) }
                return true
            }
            if step == .practicingMousepad {
                return observePracticeTouch(touches, phase: phase)
            }
            if step == .practicingRightClick {
                // Unlike the single-finger drag lesson, both touches must reach the
                // native touchpad so its normal two-finger right-click detection runs.
                if phase == .began { rightClickTouches.formUnion(touches) }
                if phase == .ended || phase == .cancelled { rightClickTouches.subtract(touches) }
                return false
            }
            if step == .rightClickSucceeded {
                if phase == .began { suppressedPracticeTouches.formUnion(touches) }
                return true
            }
        }
        guard isWidgetLesson, !isMousepadPracticeStep, widget === widgetsFolder, superview != nil,
              !OnScreenWidgetView.editMode else { return false }
        switch phase {
        case .began:
            let ready = step == .widgetsUndocked || step == .navigationReady ||
                ((step == .widgetsDocked || step == .closingWidgetsDocked) && widget.autoDockIsDocked)
            guard ready, trainingTouch == nil, let touch = touches.first else { return true }
            trainingTouch = touch
            trainingStart = touch.location(in: self)
            widget.beginOnboardingSlide(touches: [touch])
            widget.functionalWidgetDelegate?.startStreamViewInteractionTimer()
            if step == .widgetsUndocked || step == .navigationReady {
                let navigation = isNavigationLesson
                OnScreenWidgetView.set(folded: false, for: widget)
                step = navigation ? .selectingNavigation : .selectingKeyboard
                showStep()
            }
        case .moved:
            guard let touch = trainingTouch, touches.contains(touch) else { return true }
            if (step == .widgetsDocked || step == .closingWidgetsDocked), touch.location(in: self).y < trainingStart.y - 15 {
                let closing = isClosingWidgetLesson
                restoredWidgetsForTraining = true
                widget.restoreFromAutoDock(animated: false)
                widget.cancelAutoDockCountdown()
                OnScreenWidgetView.set(folded: false, for: widget)
                step = closing ? .selectingCloseMousepad : .selectingMousepad
                if !closing { terminationAvailable = true }
                showStep()
            }
            if step == .selectingMousepad || step == .selectingCloseMousepad || step == .selectingKeyboard || step == .selectingNavigation {
                widget.updateOnboardingSlide(touches: [touch])
            }
        case .ended:
            guard let touch = trainingTouch, touches.contains(touch) else { return true }
            let closing = isClosingWidgetLesson
            let keyboard = isKeyboardLesson
            let navigation = isNavigationLesson
            let releaseTarget = navigation ? navigationFolder : (keyboard ? keyboardFolder : mousepadFolder)
            if (step == .selectingMousepad || step == .selectingCloseMousepad || step == .selectingKeyboard || step == .selectingNavigation),
               let releaseTarget, !releaseTarget.isHidden, releaseTarget.isUserInteractionEnabled,
               releaseTarget.bounds.contains(touch.location(in: releaseTarget)) {
                widgetReleaseTarget = releaseTarget
            }
            let target = widgetReleaseTarget
            // The normal release loop handles both the root's hold-and-slide fold and
            // the target folder's action, respecting exclusive-folder ordering.
            finishWidgetTouch()
            if let target, target.folded == closing {
                if !closing && !keyboard && !navigation { initialWidgetSwipeFailures = 0 }
                step = navigation ? .openingNavigation : (keyboard ? .openingKeyboard : (closing ? .closingMousepad : .openingMousepad))
                setNeedsLayout()
            } else {
                if !closing && !keyboard && !navigation {
                    let end = touch.location(in: self)
                    if hypot(end.x - trainingStart.x, end.y - trainingStart.y) >= 10 {
                        initialWidgetSwipeFailures += 1
                        terminationAvailable = true
                    }
                }
                resetWidgetLesson()
            }
        case .cancelled:
            if let touch = trainingTouch, touches.contains(touch) { resetWidgetLesson() }
        }
        return true
    }

    @objc private func updateWidgetLesson() {
        if terminationPromptVisible { return }
        if step == .terminationHelp { layoutWidgetLesson(); return }
        guard isWidgetLesson, let folder = widgetsFolder, let mousepad = mousepadFolder,
              folder.window === window, mousepad.window === window,
              OnScreenWidgetView.mapping[folder.sequence] === folder,
              OnScreenWidgetView.mapping[mousepad.sequence] === mousepad,
              (folder.autoDockEnabled || suspendedWidgetsAutoDock), !OnScreenWidgetView.editMode else { dismiss(); return }
        if isKeyboardLesson {
            guard let keyboard = keyboardFolder, keyboard.window === window,
                  OnScreenWidgetView.mapping[keyboard.sequence] === keyboard else { dismiss(); return }
            if step == .openingKeyboard, !keyboard.folded, keyboardClusterFrame() != nil {
                step = .showingKeyboard
                keyboardPreviewStartedAt = CACurrentMediaTime()
                showStep()
            }
            if step == .showingKeyboard {
                if keyboardClusterFrame() == nil {
                    keyboardPreviewStartedAt = nil
                } else if let started = keyboardPreviewStartedAt {
                    if CACurrentMediaTime() - started >= 2 {
                        beginNavigationLesson()
                        return
                    }
                } else {
                    keyboardPreviewStartedAt = CACurrentMediaTime()
                }
            }
        }
        if isNavigationLesson {
            guard let navigation = navigationFolder, navigation.window === window,
                  OnScreenWidgetView.mapping[navigation.sequence] === navigation else { dismiss(); return }
            if step == .openingNavigation, !navigation.folded {
                let children = navigation.sequenceSet.compactMap { OnScreenWidgetView.mapping[$0] }
                if children.contains(where: { !$0.isHidden && $0.isUserInteractionEnabled }) {
                    beginNavigationComponents()
                    return
                }
            }
        }
        if isNavigationComponentLesson {
            guard let edit = editComponent, let functions = functionsComponent, let numpad = numpadComponent,
                  [edit, functions, numpad].allSatisfy({ $0.window === window && OnScreenWidgetView.mapping[$0.sequence] === $0 })
            else { dismiss(); return }
            let numpadChildren = numpad.sequenceSet.compactMap { OnScreenWidgetView.mapping[$0] }
            let numpadVisible = !numpad.folded && numpadChildren.contains { !$0.isHidden && $0.isUserInteractionEnabled }
            if step == .openingNumpad, componentTouch == nil, numpadVisible {
                step = .showingNumpad
                componentPreviewStartedAt = CACurrentMediaTime()
                showStep()
            }
            if step == .showingNumpad {
                if !numpadVisible { componentPreviewStartedAt = nil }
                else if let started = componentPreviewStartedAt {
                    if CACurrentMediaTime() - started >= 1 { step = .closeNumpadReady; showStep() }
                } else { componentPreviewStartedAt = CACurrentMediaTime() }
            }
            if step == .closingNumpad, componentTouch == nil, numpad.folded, numpadChildren.allSatisfy({ $0.isHidden }) {
                beginNavigationCleanup()
            }
            if step == .finishingNavigation, folder.folded, let keyboard = keyboardFolder, keyboard.folded,
               keyboard.sequenceSet.compactMap({ OnScreenWidgetView.mapping[$0] }).allSatisfy({ $0.isHidden }) {
                beginHeldPadLesson(kind: .arrows)
                return
            }
        }
        if isHeldPadLesson {
            guard let folder = heldPadFolder, let pad = heldPad,
                  folder.window === window, pad.window === window,
                  OnScreenWidgetView.mapping[folder.sequence] === folder,
                  OnScreenWidgetView.mapping[pad.sequence] === pad else { dismiss(); return }
            if step == .openingHeldPad, heldPadFolderTouch != nil, !heldPadReleasePending,
               !folder.folded, !pad.isHidden, pad.isUserInteractionEnabled {
                step = .usingHeldPad
                showStep()
            }
            evaluateHeldPadHold()
        }
        if isShortcutsLesson { updateShortcutsHold() }
        // Releasing a hold-and-slide parent hides its folder button while leaving the
        // selected subfolder's contents open. Completion follows those contents.
        if step == .openingMousepad, !mousepad.folded {
            let children = mousepad.sequenceSet.compactMap { OnScreenWidgetView.mapping[$0] }
            let pad = children.first { $0.widgetType == .touchPad && $0.touchPadString == "MOUSEPAD" }
            let ready = pad.map { !$0.isHidden && $0.isUserInteractionEnabled }
                ?? children.contains(where: { !$0.isHidden && $0.isUserInteractionEnabled })
            if ready {
                beginMousepadIntroduction()
                return
            }
        }
        if step == .closingMousepad, mousepad.folded, folder.folded,
           mousepad.sequenceSet.compactMap({ OnScreenWidgetView.mapping[$0] }).allSatisfy({ $0.isHidden }) {
            beginKeyboardLesson()
            return
        }
        if isMousepadPracticeStep, practiceMousepad?.window !== window { dismiss(); return }
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func layoutWidgetLesson() {
        if step == .terminationHelp { layoutWidgetTerminationHelp(); return }
        if isShortcutsLesson { layoutShortcutsLesson(); return }
        if isHeldPadLesson { layoutHeldPadLesson(); return }
        guard let folder = widgetsFolder, let mousepad = mousepadFolder else { return }
        let docked = step == .widgetsDocked || step == .closingWidgetsDocked
        let target: OnScreenWidgetView
        if isNavigationComponentLesson {
            target = navigationComponentTarget ?? folder
        } else if isNavigationLesson {
            target = step == .navigationReady ? folder : (navigationFolder ?? folder)
        } else if isKeyboardLesson {
            target = step == .widgetsUndocked ? folder : (keyboardFolder ?? folder)
        } else {
            target = isMousepadPracticeStep ? (practiceMousepad ?? mousepad) : (docked ? folder : mousepad)
        }
        if isNavigationCleanup {
            focus = .zero
            focusPath = UIBezierPath()
            shade.path = UIBezierPath(rect: bounds).cgPath
            outlines.path = nil
            arrows.path = nil
            panel.isHidden = true
            return
        }
        if hidesNavigationComponentHUD {
            guard let viewport = target.superview ?? streamView else { return }
            var upperHalf = viewport.bounds
            upperHalf.size.height /= 2
            focus = viewport.convert(upperHalf, to: self).intersection(bounds)
        } else if step == .showingKeyboard, let cluster = keyboardClusterFrame() {
            focus = cluster
        } else {
            focus = target.convert(target.bounds, to: self).insetBy(dx: -7, dy: -12).intersection(bounds)
        }
        guard !focus.isNull, focus.width > 0, focus.height > 0 else { return }
        var corners: UIRectCorner = .allCorners
        if docked {
            // The exposed strip is wide at the bottom and tall at the right edge,
            // including when both edges meet at a screen corner.
            let bottom = focus.width > focus.height
            corners = bottom ? [.topLeft, .topRight] : [.topLeft, .bottomLeft]
        }
        let radius = min(12, focus.width / 2, focus.height / 2)
        focusPath = UIBezierPath(roundedRect: focus, byRoundingCorners: corners,
                                 cornerRadii: CGSize(width: radius, height: radius))
        let mask = UIBezierPath(rect: bounds)
        mask.append(focusPath)
        shade.path = mask.cgPath
        outlines.path = focusPath.cgPath

        panel.isHidden = hidesNavigationComponentHUD
        layoutLessonPanel(near: focus)
        if step == .showingKeyboard { layoutClusterCaption(avoiding: [focus]) }
        // Opening can be entered without showStep; clear the previous slide arrow immediately.
        if hidesMousepadArrows {
            arrows.isHidden = true
            arrows.path = nil
            return
        }
        let safe = bounds.inset(by: safeAreaInsets).insetBy(dx: 20, dy: 12)
        let path = UIBezierPath()
        if docked {
            let start = CGPoint(x: focus.midX, y: focus.midY)
            OnboardingStyle.appendArrow(from: start, to: CGPoint(x: start.x, y: max(safe.minY, start.y - 60)), path: path)
        } else {
            OnboardingStyle.appendArrow(from: panel.frame, to: focus, path: path)
        }
        arrows.path = path.cgPath
    }

    // MARK: - Widget onboarding: keyboard

    private func beginKeyboardLesson() {
        guard let folder = widgetsFolder, let streamView,
              let keyboard = OnScreenWidgetView.mapping.values.first(where: {
                  $0.widgetLabel == "=widgetKeyboard" && $0.isFolder && !$0.sequenceSet.isEmpty
                      && $0.isDescendant(of: streamView)
                      && ($0.parentSequence == folder.sequence || folder.sequenceSet.contains($0.sequence))
              }) else { dismiss(); return }
        keyboardFolder = keyboard
        guard keyboardAnchorKeys() != nil else { dismiss(); return }
        suspendedWidgetsAutoDock = folder.autoDockEnabled
        // This is temporary view state; do not change the profile's saved dock setting.
        folder.setAutoDock(enabled: false)
        step = .widgetsUndocked
        resetKeyboardLesson()
    }

    private func resetKeyboardLesson() {
        finishWidgetTouch()
        guard let folder = widgetsFolder, let keyboard = keyboardFolder else { dismiss(); return }
        if !keyboard.folded { OnScreenWidgetView.set(folded: true, for: keyboard) }
        if !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        folder.cancelAutoDockCountdown()
        step = .widgetsUndocked
        showStep()
    }

    private func keyboardAnchorKeys() -> [OnScreenWidgetView]? {
        guard let keyboard = keyboardFolder else { return nil }
        let children = OnScreenWidgetView.mapping.values.filter {
            $0.parentSequence == keyboard.sequence || keyboard.sequenceSet.contains($0.sequence)
        }
        let commands: [Set<String>] = [["GRAVEACCENT", "GRAVE_ACCENT"], ["SPACE"], ["ENTER"]]
        let keys = commands.compactMap { commands in
            children.first { !commands.isDisjoint(with: $0.comboButtonStrings) }
        }
        return keys.count == commands.count ? keys : nil
    }

    private func keyboardClusterFrame() -> CGRect? {
        guard let keyboard = keyboardFolder, !keyboard.folded, let keys = keyboardAnchorKeys(),
              keys.allSatisfy({ !$0.isHidden && $0.isUserInteractionEnabled && $0.window === window }) else { return nil }
        let frames = keys.map { $0.convert($0.bounds, to: self) }
        let grave = frames[0], space = frames[1], enter = frames[2]
        guard enter.maxX > grave.minX, space.maxY > grave.minY else { return nil }
        let cluster = CGRect(x: grave.minX, y: grave.minY,
                             width: enter.maxX - grave.minX, height: space.maxY - grave.minY)
            .insetBy(dx: -6, dy: -6).intersection(bounds)
        return cluster.isNull || cluster.isEmpty ? nil : cluster
    }

    private func layoutClusterCaption(avoiding regions: [CGRect], near target: CGRect? = nil) {
        let safe = bounds.inset(by: safeAreaInsets).insetBy(dx: 20, dy: 12)
        var areas = [safe]
        // Subtract each focus separately, retaining free space between the two targets.
        for region in regions {
            let obstacle = region.insetBy(dx: -12, dy: -12)
            areas = areas.flatMap { area -> [CGRect] in
                let overlap = area.intersection(obstacle)
                guard !overlap.isNull, !overlap.isEmpty else { return [area] }
                return [
                    CGRect(x: area.minX, y: area.minY, width: area.width, height: overlap.minY - area.minY),
                    CGRect(x: area.minX, y: overlap.maxY, width: area.width, height: area.maxY - overlap.maxY),
                    CGRect(x: area.minX, y: area.minY, width: overlap.minX - area.minX, height: area.height),
                    CGRect(x: overlap.maxX, y: area.minY, width: area.maxX - overlap.maxX, height: area.height)
                ].filter { $0.width >= 160 && $0.height >= 90 }
            }
        }
        let footer: CGFloat = terminateButton.isHidden ? 0 : 32
        let candidates = areas.filter { $0.width >= 160 && $0.height >= 90 }.map { area -> (CGRect, CGFloat) in
            let width = min(380, area.width)
            let header = max(18, ceil(progress.sizeThatFits(CGSize(width: width - 32, height: .greatestFiniteMagnitude)).height))
            let textHeight = ceil(message.sizeThatFits(CGSize(width: width - 32, height: .greatestFiniteMagnitude)).height)
            let preferred = textHeight + 66 + header - 18 + (showsHeldPadSkip ? 60 : 0) + footer
            let height = min(area.height, preferred)
            let center = target.map { CGPoint(x: $0.midX, y: $0.midY) }
                ?? CGPoint(x: area.midX, y: area.midY)
            let x = min(max(center.x - width / 2, area.minX), area.maxX - width)
            let y = min(max(center.y - height / 2, area.minY), area.maxY - height)
            return (CGRect(x: x, y: y, width: width, height: height), max(0, preferred - height))
        }
        guard let frame = candidates.min(by: {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            guard let target else { return false }
            return hypot($0.0.midX - target.midX, $0.0.midY - target.midY)
                < hypot($1.0.midX - target.midX, $1.0.midY - target.midY)
        })?.0 else {
            panel.isHidden = true
            return
        }
        panel.frame = frame
        layoutWidgetTerminationButton()
        let textWidth = frame.width - 32
        let header = max(18, ceil(progress.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height))
        progress.frame = CGRect(x: 16, y: 12, width: textWidth, height: header)
        textScroll.frame = CGRect(x: 16, y: 20 + header, width: textWidth,
                                  height: max(1, frame.height - 36 - header - (showsHeldPadSkip ? 60 : 0) - footer))
        message.frame = CGRect(x: 0, y: 0, width: textWidth,
                               height: ceil(message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height))
        textScroll.contentSize = message.bounds.size
        if showsHeldPadSkip {
            skipPracticeButton.frame = CGRect(x: 16, y: frame.height - 56 - footer, width: textWidth, height: 44)
        }
    }

    // MARK: - Widget onboarding: PC navigation

    private func beginNavigationLesson() {
        guard let folder = widgetsFolder, let streamView,
              let navigation = OnScreenWidgetView.mapping.values.first(where: {
                  $0.widgetLabel == "=navigation" && $0.isFolder && !$0.sequenceSet.isEmpty
                      && $0.isDescendant(of: streamView)
                      && ($0.parentSequence == folder.sequence || folder.sequenceSet.contains($0.sequence))
              }) else { dismiss(); return }
        navigationFolder = navigation
        keyboardPreviewStartedAt = nil
        step = .navigationReady
        resetNavigationLesson()
    }

    private func resetNavigationLesson() {
        finishWidgetTouch()
        guard let folder = widgetsFolder, let navigation = navigationFolder else { dismiss(); return }
        if !navigation.folded { OnScreenWidgetView.set(folded: true, for: navigation) }
        if !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        folder.cancelAutoDockCountdown()
        step = .navigationReady
        showStep()
    }

    // MARK: - Widget onboarding: navigation components

    private func beginNavigationComponents() {
        guard let navigation = navigationFolder else { dismiss(); return }
        func component(_ name: String) -> OnScreenWidgetView? {
            OnScreenWidgetView.mapping.values.first {
                $0.widgetLabel == name && $0.isFolder && !$0.sequenceSet.isEmpty
                    && $0.window === window
                    && ($0.parentSequence == navigation.sequence || navigation.sequenceSet.contains($0.sequence))
            }
        }
        guard let edit = component("=edit"), let functions = component("=functions"), let numpad = component("=numpad")
        else { dismiss(); return }
        editComponent = edit
        functionsComponent = functions
        numpadComponent = numpad
        for target in [edit, functions, numpad] where !target.folded { OnScreenWidgetView.set(folded: true, for: target) }
        step = .editReady
        showStep()
    }

    private func handleNavigationComponentTouch(in widget: OnScreenWidgetView, touches: Set<UITouch>,
                                                phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
        guard !isNavigationCleanup, step != .showingNumpad, widget === navigationComponentTarget else { return true }
        switch phase {
        case .began:
            guard componentTouch == nil, let touch = touches.first else { return true }
            componentTouch = touch
            componentReleasePending = false
            switch step {
            case .editReady: step = .holdingEdit
            case .functionsReady: step = .holdingFunctions
            case .numpadReady: step = .openingNumpad
            case .closeNumpadReady: step = .closingNumpad
            default: componentTouch = nil; return true
            }
            showStep()
        case .moved:
            guard let touch = componentTouch, touches.contains(touch) else { return true }
        case .ended, .cancelled:
            guard let touch = componentTouch, touches.contains(touch) else { return true }
            guard !componentReleasePending else { return false }
            componentReleasePending = true
            let previous = step
            let cancelled = phase == .cancelled
            // Let the native button-up fold/toggle the folder and clear its visual state first.
            DispatchQueue.main.async { [weak self, weak widget] in
                guard let self, let widget, self.step == previous, self.superview != nil else { return }
                self.componentTouch = nil
                self.componentReleasePending = false
                if cancelled {
                    OnScreenWidgetView.set(folded: previous != .closingNumpad, for: widget)
                    self.step = previous == .holdingEdit ? .editReady
                        : (previous == .holdingFunctions ? .functionsReady : (previous == .closingNumpad ? .closeNumpadReady : .numpadReady))
                } else if previous == .holdingEdit || previous == .holdingFunctions {
                    if !widget.folded { OnScreenWidgetView.set(folded: true, for: widget) }
                    self.step = previous == .holdingEdit ? .functionsReady : .numpadReady
                }
                self.showStep()
            }
        }
        return false // Preserve the target's normal down/up and button visual effects.
    }

    private func scheduleNavigationCleanup(expected: Step, action: @escaping (StreamViewOnboarding) -> Void) {
        pendingClose?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.step == expected, self.superview != nil else { return }
            action(self)
        }
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func beginNavigationCleanup() {
        guard let folder = widgetsFolder, let keyboard = keyboardFolder,
              folder.window === window, keyboard.window === window else { dismiss(); return }
        step = .cleanupOpeningWidgets
        showStep() // Cover the entire window throughout the simulated operations.
        OnScreenWidgetView.set(folded: false, for: folder)
        scheduleNavigationCleanup(expected: .cleanupOpeningWidgets) { guide in
            guard let keyboard = guide.keyboardFolder else { guide.dismiss(); return }
            guide.step = .cleanupClosingKeyboard
            OnScreenWidgetView.set(folded: true, for: keyboard)
            guide.scheduleNavigationCleanup(expected: .cleanupClosingKeyboard) { guide in
                guard let folder = guide.widgetsFolder else { guide.dismiss(); return }
                guide.step = .cleanupClosingWidgets
                OnScreenWidgetView.set(folded: true, for: folder)
                guide.scheduleNavigationCleanup(expected: .cleanupClosingWidgets) { guide in
                    guide.step = .finishingNavigation
                    guide.showStep()
                }
            }
        }
    }

    // MARK: - Widget onboarding: held-folder touchpad practice

    private func beginHeldPadLesson(kind: HeldPadKind) {
        guard let navigation = navigationFolder,
              let folder = OnScreenWidgetView.mapping.values.first(where: {
                  $0.widgetLabel == kind.folderLabel && $0.isFolder && $0.window === window
                      && (kind == .arrows || $0.cmdString == "FOLDER")
                      && ($0.parentSequence == navigation.sequence || navigation.sequenceSet.contains($0.sequence))
              }),
              let pad = OnScreenWidgetView.mapping.values.first(where: {
                  $0.cmdString == kind.command && $0.window === window
                      && ($0.parentSequence == folder.sequence || folder.sequenceSet.contains($0.sequence))
              }) else { dismiss(); return }
        heldPadKind = kind
        heldPadFolder = folder
        heldPad = pad
        heldPadFolderTouch = nil
        heldPadTouch = nil
        heldPadTouchBeganAt = nil
        heldPadReleasePending = false
        if !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        step = .heldPadReady
        showStep()
    }

    private func evaluateHeldPadHold() {
        guard step == .usingHeldPad, heldPadFolderTouch != nil, !heldPadReleasePending,
              let started = heldPadTouchBeganAt, heldPadTouch != nil,
              heldPad?.isHidden == false, CACurrentMediaTime() - started >= 0.5 else { return }
        step = .heldPadSucceeded
        showStep()
    }

    private func handleHeldPadTouch(in widget: OnScreenWidgetView, touches: Set<UITouch>,
                                    phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
        if widget === heldPadFolder {
            switch phase {
            case .began:
                guard step == .heldPadReady, heldPadFolderTouch == nil, let touch = touches.first else { return true }
                heldPadFolderTouch = touch
                heldPadReleasePending = false
                step = .openingHeldPad
                showStep()
            case .moved:
                guard let touch = heldPadFolderTouch, touches.contains(touch) else { return true }
            case .ended, .cancelled:
                guard let touch = heldPadFolderTouch, touches.contains(touch) else { return true }
                guard !heldPadReleasePending else { return false }
                evaluateHeldPadHold()
                let completed = step == .heldPadSucceeded && phase != .cancelled
                heldPadReleasePending = true
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isHeldPadLesson, self.superview != nil,
                          self.heldPadFolder === widget, self.heldPadReleasePending else { return }
                    self.heldPadFolderTouch = nil
                    self.heldPadReleasePending = false
                    if completed {
                        self.finishHeldPadLessonIfReleased()
                    } else {
                        if self.heldPadKind == .arrows { self.heldPad?.endOnboardingArrowPadInteraction() }
                        self.heldPadTouchBeganAt = nil
                        if let folder = self.heldPadFolder, !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
                        self.step = .heldPadReady
                        self.showStep()
                    }
                }
            }
            return false
        }
        if widget === heldPad {
            // A pad hidden by an early folder release must still receive its final up/cancel.
            if phase == .ended || phase == .cancelled {
                guard let touch = heldPadTouch, touches.contains(touch) else { return false }
                evaluateHeldPadHold()
                heldPadTouch = nil
                heldPadTouchBeganAt = nil
                DispatchQueue.main.async { [weak self] in self?.finishHeldPadLessonIfReleased() }
                return false
            }
            guard step == .usingHeldPad || step == .heldPadSucceeded,
                  heldPadFolderTouch != nil, !heldPadReleasePending else { return true }
            switch phase {
            case .began:
                guard step == .usingHeldPad, heldPadTouch == nil, let touch = touches.first else { return true }
                heldPadTouch = touch
                heldPadTouchBeganAt = CACurrentMediaTime()
            case .moved:
                guard let touch = heldPadTouch, touches.contains(touch) else { return true }
                evaluateHeldPadHold()
            case .ended, .cancelled: break
            }
            return false
        }
        return true
    }

    private func finishHeldPadLessonIfReleased() {
        guard step == .heldPadSucceeded, heldPadFolderTouch == nil, heldPadTouch == nil, superview != nil else { return }
        if let folder = heldPadFolder, !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        if heldPadKind == .arrows {
            heldPad?.endOnboardingArrowPadInteraction()
            beginHeldPadLesson(kind: .mouseWheel)
            return
        }
        beginShortcutsLesson()
    }

    // MARK: - Widget onboarding: shortcuts and standard gamepad layout

    private func beginShortcutsLesson() {
        guard let folder = widgetsFolder,
              let gamepad = OnScreenWidgetView.mapping.values.first(where: {
                  $0.isFolder && $0.widgetLabel == self.gamepadFolderLabel && $0.window === window
                      && ($0.parentSequence == folder.sequence || folder.sequenceSet.contains($0.sequence))
              }) else { dismiss(); return }
        standardGamepadFolder = gamepad
        if !folder.folded { OnScreenWidgetView.set(folded: true, for: folder) }
        shortcutsHoldStartedAt = nil
        step = .shortcutsReady
        showStep()
    }

    private func updateShortcutsHold() {
        if step == .showingGamepad {
            guard let gamepad = standardGamepadFolder, !gamepad.folded else { return }
            let children = gamepad.sequenceSet.compactMap { OnScreenWidgetView.mapping[$0] }
            guard children.contains(where: { !$0.isHidden && $0.isUserInteractionEnabled }) else { return }
            if let started = gamepadPreviewStartedAt {
                if CACurrentMediaTime() - started >= 2 {
                    step = .gamepadCloseReady
                    showStep()
                }
            } else { gamepadPreviewStartedAt = CACurrentMediaTime() }
            return
        }
        guard trainingTouch != nil, let started = shortcutsHoldStartedAt else { return }
        let elapsed = CACurrentMediaTime() - started
        if step == .holdingShortcuts, elapsed >= 0.5 {
            step = .showingShortcuts
            showStep()
        }
        if step == .showingShortcuts, elapsed >= 1.5 {
            step = .selectingGamepad
            showStep()
        }
    }

    private func handleShortcutsTouch(in widget: OnScreenWidgetView, touches: Set<UITouch>,
                                      phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
        guard widget === widgetsFolder else { return true }
        switch phase {
        case .began:
            guard step == .shortcutsReady || step == .gamepadCloseReady,
                  trainingTouch == nil, let touch = touches.first else { return true }
            let closing = step == .gamepadCloseReady
            trainingTouch = touch
            widget.beginOnboardingSlide(touches: [touch])
            widget.functionalWidgetDelegate?.startStreamViewInteractionTimer()
            OnScreenWidgetView.set(folded: false, for: widget)
            shortcutsHoldStartedAt = CACurrentMediaTime()
            step = closing ? .selectingCloseGamepad : .holdingShortcuts
            showStep()
        case .moved:
            guard let touch = trainingTouch, touches.contains(touch) else { return true }
            updateShortcutsHold()
            if step == .selectingGamepad || step == .selectingCloseGamepad {
                widget.updateOnboardingSlide(touches: [touch])
            }
        case .ended, .cancelled:
            guard let touch = trainingTouch, touches.contains(touch) else { return true }
            updateShortcutsHold()
            let closing = step == .selectingCloseGamepad
            if phase == .ended, step == .selectingGamepad || closing,
               let gamepad = standardGamepadFolder, !gamepad.isHidden, gamepad.isUserInteractionEnabled,
               gamepad.bounds.contains(touch.location(in: gamepad)) {
                widgetReleaseTarget = gamepad
            }
            let selected = widgetReleaseTarget != nil
            finishWidgetTouch()
            shortcutsHoldStartedAt = nil
            if selected, standardGamepadFolder?.folded == closing {
                if closing {
                    UserDefaults.standard.set(true, forKey: Self.widgetCompletionKey)
                    let completed = widgetsCompletionHandler
                    widgetsCompletionHandler = nil
                    dismiss()
                    completed?()
                } else {
                    gamepadPreviewStartedAt = nil
                    step = .showingGamepad
                    showStep()
                }
            } else if closing {
                step = .gamepadCloseReady
                showStep()
            } else {
                beginShortcutsLesson()
            }
        }
        return true
    }

    private func layoutShortcutsLesson() {
        guard let folder = widgetsFolder, let gamepad = standardGamepadFolder else { return }
        let target = (step == .selectingGamepad || step == .selectingCloseGamepad) ? gamepad : folder
        if step == .showingShortcuts || step == .showingGamepad {
            guard let viewport = folder.superview else { return }
            var region = viewport.bounds
            if step == .showingShortcuts { region.size.width /= 2 }
            focus = viewport.convert(region, to: self).intersection(bounds)
        } else {
            focus = target.convert(target.bounds, to: self).insetBy(dx: -4, dy: -4).intersection(bounds)
        }
        guard !focus.isNull, !focus.isEmpty else { return }
        focusPath = UIBezierPath(roundedRect: focus, cornerRadius: 12)
        let mask = UIBezierPath(rect: bounds)
        mask.append(focusPath)
        shade.path = mask.cgPath
        outlines.path = focusPath.cgPath
        panel.isHidden = step == .showingGamepad
        let path = UIBezierPath()
        if !panel.isHidden {
            layoutClusterCaption(avoiding: [focus], near: focus)
            if !panel.isHidden { OnboardingStyle.appendArrow(from: panel.frame, to: focus, path: path) }
        }
        arrows.path = path.cgPath
    }

    private func layoutHeldPadLesson() {
        guard let folder = heldPadFolder else { return }
        let folderRect = folder.convert(folder.bounds, to: self).insetBy(dx: -4, dy: -4).intersection(bounds)
        var regions = [folderRect]
        if step != .heldPadReady, let pad = heldPad, !pad.isHidden, pad.isUserInteractionEnabled {
            let padRect = pad.convert(pad.bounds, to: self).insetBy(dx: -4, dy: -4).intersection(bounds)
            if !padRect.isNull, !padRect.isEmpty { regions.append(padRect) }
        }
        guard !folderRect.isNull, !folderRect.isEmpty else { return }
        focus = regions.reduce(CGRect.null) { $0.union($1) }
        let outlineRegions = regions.count == 2 && regions[0].intersects(regions[1]) ? [focus] : regions
        focusPath = UIBezierPath()
        for rect in outlineRegions { focusPath.append(UIBezierPath(roundedRect: rect, cornerRadius: 12)) }
        let mask = UIBezierPath(rect: bounds)
        mask.append(focusPath)
        shade.path = mask.cgPath
        outlines.path = focusPath.cgPath
        panel.isHidden = false
        let wheelInterior: CGRect? = heldPadKind == .mouseWheel && regions.count > 1
            ? heldPad.map { $0.convert($0.bounds, to: self).insetBy(dx: 16, dy: 16) } : nil
        if let wheelInterior {
            layoutLessonPanel(near: regions.last ?? folderRect, inside: wheelInterior)
        } else {
            layoutLessonPanel(near: regions.last ?? folderRect)
            if regions.count > 1 { layoutClusterCaption(avoiding: regions, near: regions.last) }
        }
        let path = UIBezierPath()
        if let wheelInterior {
            let start = CGPoint(x: panel.frame.midX, y: panel.frame.maxY + 8)
            let end = CGPoint(x: start.x, y: min(start.y + 48, wheelInterior.maxY - 8))
            if end.y > start.y + 20 { OnboardingStyle.appendArrow(from: start, to: end, path: path) }
        } else if !panel.isHidden {
            OnboardingStyle.appendArrow(from: panel.frame, to: regions.last ?? folderRect, path: path)
        }
        arrows.path = path.cgPath
    }

    // MARK: - Widget onboarding: touchpad practice and closing controls

    private func beginMousepadIntroduction() {
        guard let folder = mousepadFolder,
              let pad = folder.sequenceSet.compactMap({ OnScreenWidgetView.mapping[$0] }).first(where: {
                  $0.widgetType == .touchPad && $0.touchPadString == "MOUSEPAD"
                      && $0.mouseButtonAction == .hovering && !$0.isHidden && $0.isUserInteractionEnabled
              }) else {
            beginClosingWidgetLesson()
            return
        }
        practiceMousepad = pad
        practiceFeedback.text = nil
        terminationAvailable = true
        step = .mousepadIntroduction
        widgetsFolder?.restartAutoDockCountdown()
        showStep()
    }

    @objc private func startMousepadPractice() {
        guard step == .mousepadIntroduction, let pad = practiceMousepad else { return }
        practiceSkipReveal?.cancel()
        practiceSkipAvailable = false
        practiceHasRecentTap = false
        practiceDragSucceeded = false
        practiceLastTouchEndedAt = nil
        practiceFeedbackIsFailure = false
        practiceFailureDismiss?.cancel()
        practiceFailureDismiss = nil
        practiceFeedback.text = nil
        pad.beginOnboardingMousepadPractice()
        step = .practicingMousepad
        showStep()
    }

    @objc private func skipMousepadPractice() {
        if step == .toolbox {
            guard let controller = StreamFrameViewController.sharedInstance(),
                  controller.presentedViewController == nil else { return }
            skipPracticeButton.isEnabled = false
            // Keep awaitingToolbox true so the real presentation completion calls
            // toolboxDidOpen, which owns the existing one-second preview and dismissal.
            controller.bringUpToolboxMenu()
            return
        }
        guard showsPracticeNext else { return }
        if showsInitialWidgetNext {
            prepareMousepadPracticeAfterSkippedSwipe()
        } else if isHeldPadLesson {
            // Balance the held folder/pad before advancing, including a second
            // finger that is still down when Next is tapped.
            let folderTouch = heldPadFolderTouch
            heldPadFolderTouch = nil
            heldPadTouch = nil
            heldPadTouchBeganAt = nil
            heldPadReleasePending = false
            step = .heldPadSucceeded
            if let folderTouch { heldPadFolder?.finishOnboardingSlide(touches: [folderTouch]) }
            heldPad?.endOnboardingArrowPadInteraction()
            finishHeldPadLessonIfReleased()
        } else if isRightClickLesson {
            beginClosingWidgetLesson()
        } else {
            beginRightClickLesson()
        }
    }

    /// Reproduce the successful slide's folded root and opened mousepad state.
    private func prepareMousepadPracticeAfterSkippedSwipe() {
        guard let root = widgetsFolder, let mousepad = mousepadFolder else { dismiss(); return }
        finishWidgetTouch()
        step = .openingMousepad
        showStep()
        OnScreenWidgetView.disableFolderAnimation(for: 1)
        root.restoreFromAutoDock(animated: false)
        root.cancelAutoDockCountdown()
        OnScreenWidgetView.set(folded: true, for: root)
        // Let the root's fold finish before opening the target, just like finger-up.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.step == .openingMousepad, self.superview != nil else { return }
            OnScreenWidgetView.set(folded: false, for: mousepad)
        }
        // updateWidgetLesson waits for the pad to become visible and interactive
        // before presenting the practice introduction.
    }

    private func endPracticeSession() {
        if let touch = practiceTouch { suppressedPracticeTouches.insert(touch) }
        practiceTouch = nil
        practiceMousepad?.endOnboardingMousepadPractice()
    }

    private func beginClosingWidgetLesson() {
        practiceSkipReveal?.cancel()
        practiceSkipReveal = nil
        practiceFailureDismiss?.cancel()
        practiceFailureDismiss = nil
        practiceFeedbackIsFailure = false
        pendingClose?.cancel()
        pendingClose = nil
        endPracticeSession()
        suppressedPracticeTouches.formUnion(rightClickTouches)
        rightClickTouches.removeAll()
        practiceFeedback.text = nil
        step = .closingWidgetsDocked
        resetWidgetLesson()
    }

    // MARK: - Widget onboarding: two-finger right-click

    private func beginRightClickLesson() {
        guard let pad = practiceMousepad, pad.window === window else {
            beginClosingWidgetLesson()
            return
        }
        practiceSkipReveal?.cancel()
        practiceSkipReveal = nil
        practiceSkipAvailable = false
        practiceFailureDismiss?.cancel()
        practiceFailureDismiss = nil
        practiceFeedbackIsFailure = false
        endPracticeSession()
        rightClickTouches.removeAll()
        practiceFeedback.text = nil
        pad.beginOnboardingMousepadPractice()
        step = .practicingRightClick
        showStep()
    }

    func onboardingMousepadRightClick(in widget: OnScreenWidgetView) {
        guard step == .practicingRightClick, widget === practiceMousepad, superview != nil else { return }
        step = .rightClickSucceeded
        suppressedPracticeTouches.formUnion(rightClickTouches)
        rightClickTouches.removeAll()
        endPracticeSession()
        practiceFeedback.text = "Mouse right-click triggered successfully.".localized
        practiceFeedback.textColor = .systemGreen
        showStep()
        UIAccessibility.post(notification: .announcement, argument: practiceFeedback.text)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.step == .rightClickSucceeded, self.superview != nil else { return }
            self.beginClosingWidgetLesson()
        }
        pendingClose?.cancel()
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func showPracticeFeedback(success: Bool) {
        practiceFailureDismiss?.cancel()
        practiceFailureDismiss = nil
        practiceFeedbackIsFailure = !success
        practiceFeedback.text = LocalizationHelper.localizedString(forKey: success
            ? "Double-tap dragging succeeded!"
            : "The double-tap interval was too long. Dragging was not activated.")
        practiceFeedback.textColor = success ? .systemGreen : .systemOrange
        setNeedsLayout()
        UIAccessibility.post(notification: .announcement, argument: practiceFeedback.text)
        if !success { schedulePracticeFailureDismiss() }
    }

    private func schedulePracticeFailureDismiss() {
        practiceFailureDismiss?.cancel()
        practiceFailureDismiss = nil
        guard practiceFeedbackIsFailure, practiceTouch == nil,
              let endedAt = practiceLastTouchEndedAt else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.step == .practicingMousepad,
                  self.practiceTouch == nil, self.practiceFeedbackIsFailure,
                  self.practiceLastTouchEndedAt == endedAt else { return }
            self.practiceFeedback.text = nil
            self.practiceFeedbackIsFailure = false
            self.practiceFailureDismiss = nil
            self.setNeedsLayout()
        }
        practiceFailureDismiss = work
        // The native click timer reports failure after finger-up. Count from the
        // actual release, rather than keeping that delayed message for another second.
        let delay = max(0, 1 - (CACurrentMediaTime() - endedAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func onboardingMousepadTouchDown(in widget: OnScreenWidgetView, quickDoubleTapDetected: Bool,
                                    previousTapInterval: TimeInterval?) {
        guard step == .practicingMousepad, widget === practiceMousepad else { return }
        practiceDragSucceeded = false
        practiceHasRecentTap = previousTapInterval.map { $0.isFinite && $0 > 0 && $0 <= 1 } ?? false
        if quickDoubleTapDetected || !practiceHasRecentTap {
            // Start fresh after an idle gap; quick taps wait for actual long-click confirmation.
            practiceFeedback.text = nil
            practiceFeedbackIsFailure = false
            setNeedsLayout()
        } else {
            showPracticeFeedback(success: false)
        }
    }

    func onboardingMousepadDragEvaluated(in widget: OnScreenWidgetView, quickDoubleTapDetected: Bool) {
        guard step == .practicingMousepad, widget === practiceMousepad else { return }
        if quickDoubleTapDetected {
            practiceDragSucceeded = true
            showPracticeFeedback(success: true)
        } else if practiceHasRecentTap && !practiceDragSucceeded {
            // A lone tap's delayed long-click callback is not a failed double-tap.
            showPracticeFeedback(success: false)
        }
    }

    private func observePracticeTouch(_ touches: Set<UITouch>, phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
        switch phase {
        case .began:
            guard practiceTouch == nil, touches.count == 1, let touch = touches.first else { return true }
            practiceFailureDismiss?.cancel()
            practiceFailureDismiss = nil
            practiceTouch = touch
            practiceLastTouchEndedAt = nil
        case .moved:
            break
        case .ended:
            if let touch = practiceTouch, touches.contains(touch) {
                practiceTouch = nil
                practiceLastTouchEndedAt = CACurrentMediaTime()
                schedulePracticeFailureDismiss()
                // Success is feedback only. The user chooses when to exit with Skip.
            }
        case .cancelled:
            practiceTouch = nil
            practiceLastTouchEndedAt = CACurrentMediaTime()
            practiceDragSucceeded = false
            practiceHasRecentTap = false
            practiceMousepad?.endOnboardingMousepadPractice()
            practiceMousepad?.beginOnboardingMousepadPractice()
            schedulePracticeFailureDismiss()
            return true
        }
        return false // Practice always uses the real touchpad's mouse-input path.
    }

    private func layoutLessonPanel(near target: CGRect, inside interior: CGRect? = nil) {
        let windowSafe = bounds.inset(by: safeAreaInsets).insetBy(dx: 20, dy: 12)
        let safe = interior.map { $0.intersection(windowSafe) } ?? windowSafe
        guard !safe.isNull, !safe.isEmpty else { panel.isHidden = true; return }
        let panelOnLeft = target.midX >= safe.midX
        let availableWidth = panelOnLeft ? target.minX - 24 - safe.minX : safe.maxX - target.maxX - 24
        let minimumWidth: CGFloat = isMousepadPracticeStep ? 320 : 180
        let maximumWidth: CGFloat = isMousepadPracticeStep ? 520 : 380
        let originalWidth = min(maximumWidth, safe.width, interior == nil ? max(minimumWidth, availableWidth) : safe.width)
        let width = originalWidth * (isMousepadPracticeStep ? 4.0 / 5.0 : 1)
        let textWidth = max(1, width - 32)
        let headingHeight = max(18, ceil(progress.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height))
        let headingExtra = headingHeight - 18
        let textHeight = ceil(message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let feedbackHeight = practiceFeedback.text?.isEmpty == false
            ? ceil(practiceFeedback.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height) + 12 : 0
        let footer: CGFloat = terminateButton.isHidden ? 0 : 32
        let buttonsHeight: CGFloat = (step == .mousepadIntroduction || showsPracticeNext || step == .terminationHelp) ? 60 : 0
        // Scale the previous frame dimensions, independently of narrower text wrapping.
        let originalTextWidth = max(1, originalWidth - 32)
        let originalTextHeight = ceil(message.sizeThatFits(CGSize(width: originalTextWidth, height: .greatestFiniteMagnitude)).height)
        let originalFeedbackHeight = practiceFeedback.text?.isEmpty == false
            ? ceil(practiceFeedback.sizeThatFits(CGSize(width: originalTextWidth, height: .greatestFiniteMagnitude)).height) + 12 : 0
        let contentHeight = originalTextHeight + 66 + headingExtra + originalFeedbackHeight + buttonsHeight + footer
        let preferredHeight = isMousepadPracticeStep ? max(300, contentHeight + 48) : contentHeight
        let height = min(preferredHeight, safe.height * (isMousepadPracticeStep ? 0.75 : 1))
        var x = panelOnLeft ? max(safe.minX, target.minX - 24 - width) : min(target.maxX + 24, safe.maxX - width)
        var y = min(max(target.midY - height / 2, safe.minY), safe.maxY - height)
        if isMousepadPracticeStep && availableWidth < width {
            // Prefer free space above/below the pad. For a full-window pad, keep the
            // caption at a corner and leave the rest available for the drag gesture.
            x = safe.minX
            y = target.minY - height - 16 >= safe.minY ? target.minY - height - 16 : safe.minY
            if safe.maxY - target.maxY >= height + 16 { y = target.maxY + 16 }
        }
        if interior != nil {
            x = safe.minX
            y = safe.minY
        }
        panel.frame = CGRect(x: x, y: y, width: width, height: height)
        layoutWidgetTerminationButton()
        progress.frame = CGRect(x: 16, y: 12, width: textWidth, height: headingHeight)
        let bodyHeight = max(1, height - 54 - headingExtra - buttonsHeight - feedbackHeight - footer)
        textScroll.frame = CGRect(x: 16, y: 38 + headingExtra, width: textWidth, height: bodyHeight)
        message.frame = CGRect(x: 0, y: 0, width: textWidth, height: textHeight)
        textScroll.contentSize = message.bounds.size
        practiceFeedback.frame = CGRect(x: 16, y: textScroll.frame.maxY + 6, width: textWidth, height: max(0, feedbackHeight - 12))
        if step == .mousepadIntroduction || showsPracticeNext || step == .terminationHelp {
            let buttonY = height - 56 - footer
            if step == .terminationHelp {
                terminationFinishButton.frame = CGRect(x: 16, y: buttonY, width: textWidth, height: 44)
            } else if step == .mousepadIntroduction {
                let buttonWidth = showsPracticeNext ? (textWidth - 12) / 2 : textWidth
                startPracticeButton.frame = CGRect(x: 16, y: buttonY, width: buttonWidth, height: 44)
                if showsPracticeNext {
                    skipPracticeButton.frame = CGRect(x: 28 + buttonWidth, y: buttonY, width: buttonWidth, height: 44)
                }
            } else {
                skipPracticeButton.frame = CGRect(x: 16, y: buttonY, width: textWidth, height: 44)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        defer { layoutWidgetTerminationButton() }
        if isWidgetLesson {
            layoutWidgetLesson()
            return
        }
        // Keep the hole fixed while the reveal controller moves the stream aside.
        if awaitingSettings || awaitingToolbox, let streamView {
            streamRect = streamView.convert(streamView.bounds, to: self).intersection(bounds)
        }
        guard streamRect.width > 0, streamRect.height > 0 else { return }
        let left = activeEdge == .left
        let focusWidth = min(max(1, tolerance), streamRect.width)
        focus = CGRect(x: left ? streamRect.minX : streamRect.maxX - focusWidth,
                       y: streamRect.minY, width: focusWidth, height: streamRect.height * 0.4)
        let innerCorners: UIRectCorner = left ? [.topRight, .bottomRight] : [.topLeft, .bottomLeft]
        let radius = min(12, focus.width / 2)
        focusPath = UIBezierPath(roundedRect: focus, byRoundingCorners: innerCorners,
                                 cornerRadii: CGSize(width: radius, height: radius))
        let mask = UIBezierPath(rect: bounds)
        mask.append(focusPath)
        shade.path = mask.cgPath
        outlines.path = focusPath.cgPath

        let y = focus.midY
        let start = CGPoint(x: left ? streamRect.minX : streamRect.maxX, y: y)
        let end = CGPoint(x: start.x + (left ? 1 : -1) * streamRect.width * distance, y: y)
        let path = UIBezierPath()
        OnboardingStyle.appendArrow(from: start, to: end, path: path)
        path.move(to: CGPoint(x: end.x, y: focus.minY + 8))
        path.addLine(to: CGPoint(x: end.x, y: focus.maxY - 8))
        arrows.path = path.cgPath
        distanceLabel.frame = CGRect(x: (start.x + end.x) / 2 - 35, y: y + 10, width: 70, height: 24)

        let safe = bounds.inset(by: safeAreaInsets).insetBy(dx: 20, dy: 12)
        // Place the caption inward of the distance marker, centered on the swipe diagram.
        let gap: CGFloat = 24
        let availableWidth = left ? safe.maxX - end.x - gap : end.x - gap - safe.minX
        let width = min(380, safe.width, max(180, availableWidth))
        let textWidth = max(1, width - 32)
        let textHeight = ceil(message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let centeredHeight = 2 * max(0, min(y - safe.minY, safe.maxY - y))
        let footer: CGFloat = step == .toolbox ? 60 : 0
        let height = min(textHeight + 66 + footer, max(66 + footer, centeredHeight), safe.height)
        let x = left ? min(end.x + gap, safe.maxX - width) : max(safe.minX, end.x - gap - width)
        panel.frame = CGRect(x: max(safe.minX, x),
                             y: min(max(y - height / 2, safe.minY), safe.maxY - height),
                             width: width, height: height)
        progress.frame = CGRect(x: 16, y: 12, width: textWidth, height: 18)
        textScroll.frame = CGRect(x: 16, y: 38, width: textWidth, height: max(1, height - 54 - footer))
        message.frame = CGRect(x: 0, y: 0, width: textWidth, height: textHeight)
        textScroll.contentSize = message.bounds.size
        if step == .toolbox {
            skipPracticeButton.frame = CGRect(x: 16, y: height - 56, width: textWidth, height: 44)
        }
    }
}
#endif

// MARK: - Magnifier onboarding: gesture progress and one-time token

struct MagnifierOnboardingProgress {
    enum Step { case pan, pinchAndMove, restore, completed }
    private(set) var step: Step = .pan
    private(set) var waitingForRelease = false
    private var touchCount = 0
    private var practiceStartedAt: CFTimeInterval?
    private var hasTranslation = false
    private var hasPinch = false

    mutating func waitForInitialRelease() {
        waitingForRelease = true
    }

    mutating func touchesChanged(count: Int, cancelled: Bool = false) {
        touchCount = count
        if count == 0 { waitingForRelease = false }
        if cancelled || count != (step == .pan ? 1 : 2) {
            practiceStartedAt = nil
            hasTranslation = false
            hasPinch = false
        }
    }

    mutating func moved(touchCount: Int, translation: CGVector, pinchDelta: CGFloat, now: CFTimeInterval) {
        if self.touchCount != touchCount { touchesChanged(count: touchCount) }
        guard !waitingForRelease, step == .pan || step == .pinchAndMove,
              touchCount == (step == .pan ? 1 : 2) else { return }
        let translated = hypot(translation.dx, translation.dy) > 0.01
        let pinched = abs(pinchDelta) > 0.01
        guard translated || pinched else { return }
        hasTranslation = hasTranslation || translated
        hasPinch = hasPinch || pinched
        if practiceStartedAt == nil { practiceStartedAt = now }
        advanceIfReady(now: now)
    }

    mutating func advanceIfReady(now: CFTimeInterval) {
        guard !waitingForRelease, let started = practiceStartedAt,
              now - started >= 0.5, hasTranslation,
              step == .pan || (step == .pinchAndMove && hasPinch) else { return }
        step = step == .pan ? .pinchAndMove : .restore
        waitingForRelease = true
        practiceStartedAt = nil
        hasTranslation = false
        hasPinch = false
    }

    mutating func didReset() -> Bool {
        guard step == .restore, !waitingForRelease, touchCount == 1 else { return false }
        step = .completed
        return true
    }
}

// MARK: - Magnifier onboarding: spotlight and native gesture probe

final class MagnifierOnboarding: UIView, MagnifierOnboardingProbe {
    // Bumped from the old first-touch tip's hasTappedMagnifier2 token.
    private static let completionKey = "hasTappedMagnifier8"
    private static weak var active: MagnifierOnboarding?

    @discardableResult
    static func beginIfNeeded(on widget: OnScreenWidgetView) -> Bool {
#if !os(tvOS)
        guard !OnScreenWidgetView.editMode, !PublicUtils.isRunningOnMacAsiPadApp,
              !UserDefaults.standard.bool(forKey: completionKey), active == nil,
              OnScreenWidgetView.onboardingProbe == nil,
              widget.touchPadString == "MAGNIFIER", widget.functionalWidgetDelegate != nil,
              let window = widget.window else { return false }
        let guide = MagnifierOnboarding(widget: widget, frame: window.bounds)
        guide.progress.waitForInitialRelease()
        active = guide
        widget.magnifierOnboardingProbe = guide
        window.addSubview(guide)
        guide.updatePrompt()
        guide.displayLink = CADisplayLink(target: guide, selector: #selector(tick))
        guide.displayLink?.preferredFramesPerSecond = 30
        guide.displayLink?.add(to: .main, forMode: .common)
        return true
#else
        return false
#endif
    }

    private weak var widget: OnScreenWidgetView?
    private var progress = MagnifierOnboardingProgress()
    private var displayLink: CADisplayLink?
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let arrows = CAShapeLayer()
    private let panel = UIView()
    private let heading = UILabel()
    private let message = UILabel()
    private var focus = CGRect.zero

    private init(widget: OnScreenWidgetView, frame: CGRect) {
        self.widget = widget
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
#if !os(tvOS)
        isMultipleTouchEnabled = true
#endif
        accessibilityViewIsModal = true
        OnboardingStyle.configureShade(shade)
        shade.fillColor = UIColor.black.withAlphaComponent(0.5).cgColor
        OnboardingStyle.configureStroke(outline)
        OnboardingStyle.configureStroke(arrows)
        for shape in [shade, outline, arrows] { layer.addSublayer(shape) }
        panel.backgroundColor = UIColor(white: 0.08, alpha: 0.94)
        panel.layer.cornerRadius = 16
        panel.isUserInteractionEnabled = false
        heading.font = .boldSystemFont(ofSize: 20)
        heading.textColor = .white
        heading.numberOfLines = 0
        message.font = .systemFont(ofSize: 18)
        message.textColor = .white
        message.numberOfLines = 0
        panel.addSubview(heading)
        panel.addSubview(message)
        addSubview(panel)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }

    private func updatePrompt() {
        heading.text = "Magnifier".localized
        let prompt: String
        switch progress.step {
        case .pan: prompt = "Use one finger to [pan] the stream view.".localized
        case .pinchAndMove: prompt = "Use two fingers to [zoom and move] the stream view.".localized
        case .restore: prompt = "Double-tap with one finger to restore the stream view.".localized
        case .completed: return
        }
        message.text = progress.waitingForRelease ? "Lift your fingers, then continue.".localized + "\n" + prompt : prompt
        setNeedsLayout()
        UIAccessibility.post(notification: .screenChanged, argument: message)
    }

    func magnifierTouchesChanged(count: Int, cancelled: Bool) {
        let step = progress.step
        let waiting = progress.waitingForRelease
        if !cancelled { progress.advanceIfReady(now: CACurrentMediaTime()) }
        progress.touchesChanged(count: count, cancelled: cancelled)
        if step != progress.step || waiting != progress.waitingForRelease { updatePrompt() }
    }

    func magnifierDidMove(touchCount: Int, translation: CGVector, pinchDelta: CGFloat) {
        let step = progress.step
        progress.moved(touchCount: touchCount, translation: translation, pinchDelta: pinchDelta, now: CACurrentMediaTime())
        if step != progress.step { updatePrompt() }
    }

    func magnifierDidReset() {
        guard progress.didReset() else { return }
        UserDefaults.standard.set(true, forKey: Self.completionKey)
        dismiss()
    }

    @objc private func tick() {
        guard let widget, widget.window === window, !widget.isHidden, widget.isUserInteractionEnabled,
              OnScreenWidgetView.mapping[widget.sequence] === widget, !OnScreenWidgetView.editMode else { dismiss(); return }
        let step = progress.step
        progress.advanceIfReady(now: CACurrentMediaTime())
        if step != progress.step { updatePrompt() }
        setNeedsLayout()
    }

    @objc private func interrupted() { dismiss() }

    private func dismiss() {
        displayLink?.invalidate()
        displayLink = nil
        if widget?.magnifierOnboardingProbe === self { widget?.magnifierOnboardingProbe = nil }
        if Self.active === self { Self.active = nil }
        removeFromSuperview()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let widget, !widget.isHidden, widget.isUserInteractionEnabled, focus.contains(point) else { return self }
        return widget.hitTest(convert(point, to: widget), with: event) ?? self
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let widget else { return }
        focus = widget.convert(widget.bounds, to: self).intersection(bounds)
        guard !focus.isNull, !focus.isEmpty else { return }
        let hole = UIBezierPath(roundedRect: focus, cornerRadius: 12)
        let mask = UIBezierPath(rect: bounds)
        mask.append(hole)
        shade.path = mask.cgPath
        outline.path = hole.cgPath
        let safe = bounds.inset(by: safeAreaInsets).insetBy(dx: 16, dy: 12)
        let width = min(380, safe.width)
        let textWidth = max(1, width - 32)
        let headingHeight = ceil(heading.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let bodyHeight = ceil(message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let height = min(safe.height, headingHeight + bodyHeight + 44)
        let x = min(max(focus.midX - width / 2, safe.minX), safe.maxX - width)
        let candidates = [
            CGRect(x: x, y: focus.minY - height - 20, width: width, height: height),
            CGRect(x: x, y: focus.maxY + 20, width: width, height: height),
            CGRect(x: focus.minX - width - 20, y: min(max(focus.midY - height / 2, safe.minY), safe.maxY - height), width: width, height: height),
            CGRect(x: focus.maxX + 20, y: min(max(focus.midY - height / 2, safe.minY), safe.maxY - height), width: width, height: height)
        ]
        panel.frame = candidates.first(where: { safe.contains($0) })
            ?? CGRect(x: safe.minX, y: safe.minY, width: width, height: height)
        heading.frame = CGRect(x: 16, y: 14, width: textWidth, height: headingHeight)
        message.frame = CGRect(x: 16, y: 24 + headingHeight, width: textWidth, height: max(1, height - headingHeight - 38))
        let arrow = UIBezierPath()
        if !panel.frame.intersects(focus) { OnboardingStyle.appendArrow(from: panel.frame, to: focus, path: arrow) }
        arrows.path = arrow.cgPath
    }
}

// MARK: - END Magnifier onboarding

#endif // !os(tvOS): host card, shared UI, stream and magnifier onboarding

// MARK: - Layout editor onboarding: UI adapter contracts

// UI implementations own these anchors/events. The tour does not reference the
// storyboard, the editor controller, the profile selector, or UIAlertController.
enum LayoutEditorOnboardingTarget {
    case layoutFiles, duplicateDefault, saveCopy
    case folderWidget, folderContents, folderBulkEdit, folderOpacity, finishFolderBulkEdit
    case importFolderWidget, importFolderContents, clearImportFolder, importLayout, importProfile
    case editorAdd, pickerGamepadX, pickerKeyboardButtons, pickerMousepad, pickerPool, pickerCreate, pickerLabel, pickerConfirm
    case createdWidget, resizeCreatedWidget, editorEdit, editCombination, editActions, closingEditPicker
    case holdCreatedWidget, placeCreatedWidget, storeCreatedWidget, selectStoredFolder, verifyStoredFolder, selectRootFolder
    case panelFeatures, editorSave, confirmLayoutSave, terminationHelp
}
enum LayoutEditorOnboardingEvent {
    case fileManagerOpened, fileManagerClosed, copyDialogOpened, copyDialogCancelled, copyRejected, copySaved
    case folderSelected, folderExpanded, folderBulkEditStarted, folderOpacityAdjusted, folderBulkEditFinished
    case importFolderSelected, importFolderExpanded, importFolderCleared, importProfilesOpened, importProfilesClosed, layoutImported
    case pickerOpened, pickerClosed, pickerXSelected, pickerButtonsSelected, pickerPadSelected
    case informationNext, createSheetOpened, createSheetClosed, compositeCreated
    case createdWidgetSelected, createdWidgetResized, editPickerDismissed
    case dragBegan, placementFailed, widgetPlaced, storageFailed, widgetStored, storedFolderSelected
    case storedFolderFolded, storedFolderUnfolded, rootFolderSelected
    case opacityLabelTapped, saveDialogOpened, layoutSaveConfirmed, terminationRequested
}

enum LayoutEditorOnboardingDragStage { case hold, place, store }

protocol LayoutEditorOnboardingGeometryProvider: AnyObject {
    var layoutEditorOnboardingWindow: UIWindow? { get }
    func layoutEditorOnboardingPresentTerminationAlert(_ alert: UIAlertController) -> Bool
    func layoutEditorOnboardingPrepareTerminationLesson(completion: @escaping () -> Void)
    func layoutEditorOnboardingTemplatesDidRefresh()
    func layoutEditorOnboardingSetActive(_ active: Bool)
    func layoutEditorOnboardingPrepareFolderLesson()
    func layoutEditorOnboardingPrepareImportLesson()
    func layoutEditorOnboardingPrepareResizeLesson()
    func layoutEditorOnboardingFinishResizeLesson()
    func layoutEditorOnboardingPrepareDragLesson()
    func layoutEditorOnboardingPreparePanelLesson()
    func layoutEditorOnboardingPrepareSaveLesson()
    func layoutEditorOnboardingPrepareFolderVerification()
    func layoutEditorOnboardingDismissPicker(completion: @escaping () -> Void)
    func layoutEditorOnboardingFrame(for target: LayoutEditorOnboardingTarget, in view: UIView) -> CGRect?
    func layoutEditorOnboardingFrames(for target: LayoutEditorOnboardingTarget, in view: UIView) -> [CGRect]
    func layoutEditorOnboardingInteractionFrames(in view: UIView) -> [CGRect]
    func layoutEditorOnboardingInteractionView(for target: LayoutEditorOnboardingTarget) -> UIView?
    func layoutEditorOnboardingArrowFrame(for target: LayoutEditorOnboardingTarget, in view: UIView) -> CGRect?
    func layoutEditorOnboardingContextFrame(for target: LayoutEditorOnboardingTarget, in view: UIView) -> CGRect?
}

extension LayoutEditorOnboardingGeometryProvider {
    func layoutEditorOnboardingPresentTerminationAlert(_ alert: UIAlertController) -> Bool { false }
    func layoutEditorOnboardingPrepareTerminationLesson(completion: @escaping () -> Void) { completion() }
    func layoutEditorOnboardingTemplatesDidRefresh() {}
    func layoutEditorOnboardingPrepareResizeLesson() {}
    func layoutEditorOnboardingFinishResizeLesson() {}
    func layoutEditorOnboardingSetActive(_ active: Bool) {}
    func layoutEditorOnboardingPreparePanelLesson() {}
    func layoutEditorOnboardingPrepareSaveLesson() {}
    func layoutEditorOnboardingArrowFrame(for target: LayoutEditorOnboardingTarget, in view: UIView) -> CGRect? { nil }
    func layoutEditorOnboardingFrames(for target: LayoutEditorOnboardingTarget, in view: UIView) -> [CGRect] {
        layoutEditorOnboardingFrame(for: target, in: view).map { [$0] } ?? []
    }
    func layoutEditorOnboardingInteractionFrames(in view: UIView) -> [CGRect] { [] }
    func layoutEditorOnboardingInteractionView(for target: LayoutEditorOnboardingTarget) -> UIView? { nil }
    func layoutEditorOnboardingContextFrame(for target: LayoutEditorOnboardingTarget, in view: UIView) -> CGRect? { nil }
}

protocol LayoutEditorOnboardingProbe: AnyObject {
    var layoutEditorOnboardingCopyName: String? { get }
    var layoutEditorOnboardingFolderLessonActive: Bool { get }
    var layoutEditorOnboardingImportProfileName: String? { get }
    var layoutEditorOnboardingPickerLessonActive: Bool { get }
    var layoutEditorOnboardingEditingLessonActive: Bool { get }
    var layoutEditorOnboardingResizeLessonActive: Bool { get }
    var layoutEditorOnboardingTerminationLessonActive: Bool { get }
    var layoutEditorOnboardingDragLessonActive: Bool { get }
    var layoutEditorOnboardingDragStage: LayoutEditorOnboardingDragStage? { get }
    var layoutEditorOnboardingExpectedFolded: Bool? { get }
    func layoutEditorOnboardingPickerSelectionChanged(_ commands: Set<String>)
    func layoutEditorOnboardingDidPerform(_ event: LayoutEditorOnboardingEvent)
}

#if !os(tvOS)

// MARK: - Layout editor onboarding: progress and one-time token

struct LayoutEditorOnboardingProgress {
    static let completionKey = "LayoutEditorOnboarding.v1.20.completed"
    private(set) var target = LayoutEditorOnboardingTarget.layoutFiles
    private(set) var completed = false
    private(set) var verificationToggles = 0
    private(set) var opacityLabelTaps = 0

    var isFolderLesson: Bool {
        switch target {
        case .folderWidget, .folderContents, .folderBulkEdit, .folderOpacity, .finishFolderBulkEdit: return !completed
        default: return false
        }
    }

    var isImportLesson: Bool {
        switch target {
        case .importFolderWidget, .importFolderContents, .clearImportFolder, .importLayout, .importProfile: return !completed
        default: return false
        }
    }

    var isCompositeLesson: Bool {
        switch target {
        case .editorAdd, .pickerGamepadX, .pickerKeyboardButtons, .pickerMousepad, .pickerPool, .pickerCreate, .pickerLabel, .pickerConfirm:
            return !completed
        default: return false
        }
    }

    var isEditingLesson: Bool {
        switch target {
        case .createdWidget, .resizeCreatedWidget, .editorEdit, .editCombination, .editActions, .closingEditPicker: return !completed
        default: return false
        }
    }

    var isDragLesson: Bool {
        switch target {
        case .holdCreatedWidget, .placeCreatedWidget, .storeCreatedWidget, .selectStoredFolder, .verifyStoredFolder, .selectRootFolder:
            return !completed
        default: return false
        }
    }

    mutating func receive(_ event: LayoutEditorOnboardingEvent) {
        guard !completed else { return }
        switch (target, event) {
        case (_, .terminationRequested): target = .terminationHelp
        case (.terminationHelp, .informationNext): completed = true
        case (.layoutFiles, .fileManagerOpened): target = .duplicateDefault
        case (.duplicateDefault, .copyDialogOpened): target = .saveCopy
        case (.saveCopy, .copyDialogCancelled), (.saveCopy, .copyRejected): target = .duplicateDefault
        case (.saveCopy, .copySaved): target = .folderWidget
        case (.folderWidget, .folderSelected): target = .folderContents
        case (.folderContents, .folderExpanded): target = .folderBulkEdit
        case (.folderBulkEdit, .folderBulkEditStarted): target = .folderOpacity
        case (.folderOpacity, .folderOpacityAdjusted): target = .finishFolderBulkEdit
        case (.finishFolderBulkEdit, .folderBulkEditFinished): target = .importFolderWidget
        case (.importFolderWidget, .importFolderSelected): target = .importFolderContents
        case (.importFolderContents, .importFolderExpanded): target = .clearImportFolder
        case (.clearImportFolder, .importFolderCleared): target = .importLayout
        case (.importLayout, .importProfilesOpened): target = .importProfile
        case (.importProfile, .importProfilesClosed): target = .importLayout
        case (.importProfile, .layoutImported): target = .editorAdd
        case (.editorAdd, .pickerOpened): target = .pickerGamepadX
        case (.pickerGamepadX, .pickerXSelected): target = .pickerKeyboardButtons
        case (.pickerKeyboardButtons, .pickerButtonsSelected): target = .pickerMousepad
        case (.pickerMousepad, .pickerPadSelected): target = .pickerPool
        case (.pickerPool, .informationNext): target = .pickerCreate
        case (.pickerCreate, .createSheetOpened): target = .pickerLabel
        case (.pickerLabel, .informationNext): target = .pickerConfirm
        case (.pickerLabel, .createSheetClosed), (.pickerConfirm, .createSheetClosed): target = .pickerCreate
        case (.pickerConfirm, .compositeCreated): target = .createdWidget
        case (.createdWidget, .createdWidgetSelected): target = .resizeCreatedWidget
        case (.resizeCreatedWidget, .createdWidgetResized): target = .editorEdit
        case (.editorEdit, .pickerOpened): target = .editCombination
        case (.editCombination, .informationNext): target = .editActions
        case (.editActions, .informationNext): target = .closingEditPicker
        case (.closingEditPicker, .editPickerDismissed): target = .holdCreatedWidget
        case (.holdCreatedWidget, .dragBegan): target = .placeCreatedWidget
        case (.placeCreatedWidget, .placementFailed): target = .holdCreatedWidget
        case (.placeCreatedWidget, .widgetPlaced): target = .storeCreatedWidget
        case (.storeCreatedWidget, .storageFailed): break
        case (.storeCreatedWidget, .widgetStored): target = .selectStoredFolder
        case (.selectStoredFolder, .storedFolderSelected):
            verificationToggles = 0
            target = .verifyStoredFolder
        case (.verifyStoredFolder, .storedFolderFolded) where verificationToggles % 2 == 0:
            verificationToggles += 1
            if verificationToggles == 5 { target = .selectRootFolder }
        case (.verifyStoredFolder, .storedFolderUnfolded) where verificationToggles % 2 == 1:
            verificationToggles += 1
        case (.selectRootFolder, .rootFolderSelected): target = .panelFeatures
        case (.panelFeatures, .opacityLabelTapped):
            opacityLabelTaps += 1
            if opacityLabelTaps == 4 { target = .editorSave }
        case (.editorSave, .saveDialogOpened): target = .confirmLayoutSave
        case (.confirmLayoutSave, .layoutSaveConfirmed): completed = true
        case (.editCombination, .pickerClosed), (.editActions, .pickerClosed): target = .editorEdit
        case (_, .pickerClosed) where isCompositeLesson: target = .editorAdd
        case (.layoutFiles, .fileManagerClosed), (.duplicateDefault, .fileManagerClosed), (.saveCopy, .fileManagerClosed):
            target = .layoutFiles
        default: break
        }
    }
}

// MARK: - Layout editor onboarding: spotlight and prompts

final class LayoutEditorOnboarding: UIView, LayoutEditorOnboardingProbe {
    // Layout editor spotlight opacity (0 = clear, 1 = opaque).
    private static let maskOpacity: CGFloat = 0.5
    private weak var geometryProvider: LayoutEditorOnboardingGeometryProvider?
    private var progress = LayoutEditorOnboardingProgress()
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let arrows = CAShapeLayer()
    private let panel = UIView()
    private let heading = UILabel()
    private let message = UILabel()
    private var focus = CGRect.zero
    private var focusRegions: [CGRect] = []
    private let nextButton = UIButton(type: .system)
    private let terminateButton = UIButton(type: .system)
    private var interactionFrames: [CGRect] = []
    private var refreshTimer: Timer?
    private var transitionWorkItem: DispatchWorkItem?
    private var isDismissed = false
    private var terminationPromptVisible = false
    private var preparingTermination = false
    private weak var terminationAlert: UIAlertController?

    // MARK: - Required bundled profiles and restart token

    private static func refreshRequiredTemplates() -> Bool {
        let resource = PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached
            ? "widgetTemplatesIPhone" : "widgetTemplates"
        guard let path = Bundle.main.path(forResource: resource, ofType: "bin") else { return false }
        do {
            let file = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
            let payload = try ProfileFileContainer.unpackedData(from: file)
            guard let encoded = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSMutableData.self, NSMutableArray.self], from: payload) as? NSMutableArray else { return false }
            let names: Set<String> = ["Default", "=vGamepad3Real"]
            var templates: [String: OSCProfile] = [:]
            for case let data as Data in encoded {
                guard let profile = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self, NSMutableData.self, NSMutableArray.self, OSCProfile.self, OnScreenButtonState.self], from: data) as? OSCProfile else { continue }
                OSCProfilesManager.prepareBundledTemplateForImport(profile)
                if names.contains(profile.name) { templates[profile.name] = profile }
            }
            guard let defaultTemplate = templates["Default"], let gamepadProfile = templates["=vGamepad3Real"],
                  defaultTemplate.buttonStatesEncoded.count > 0, gamepadProfile.buttonStatesEncoded.count > 0 else { return false }
            let manager = OSCProfilesManager.sharedManager(.zero)
            let current = manager.getAllProfiles().compactMap { $0 as? OSCProfile }
            let defaultProfile = current.first(where: { $0.name == "Default" }) ?? defaultTemplate
            if defaultProfile !== defaultTemplate {
                OSCProfilesManager.applyDefaultTemplateLayout(defaultTemplate, to: defaultProfile)
            }
            templates["Default"] = defaultProfile
            let selectedName = current.first(where: { $0.isSelected })?.name ?? "Default"
            let updated = NSMutableArray()
            var replaced: Set<String> = []
            for profile in current {
                if let template = templates[profile.name] {
                    if replaced.insert(profile.name).inserted { updated.add(template) }
                } else {
                    updated.add(profile)
                }
            }
            if !replaced.contains("=vGamepad3Real") { updated.add(gamepadProfile) }
            // Default must remain the first profile, including when it was missing.
            updated.remove(defaultProfile)
            updated.insert(defaultProfile, at: 0)
            for case let profile as OSCProfile in updated { profile.isSelected = profile.name == selectedName }
            manager.persistProfileOrder(updated)
            let persisted = manager.getAllProfiles().compactMap { $0 as? OSCProfile }
            return persisted.count == updated.count && names.allSatisfy { name in
                let matches = persisted.filter { $0.name == name }
                return matches.count == 1 && matches[0].buttonStatesEncoded.isEqual(templates[name]!.buttonStatesEncoded)
            }
        } catch {
            NSLog("Layout editor onboarding template refresh failed: %@", String(describing: error))
            return false
        }
    }

    static func install(using provider: LayoutEditorOnboardingGeometryProvider, restarting: Bool = false) -> LayoutEditorOnboarding? {
#if os(tvOS)
        return nil
#else
        guard restarting || !UserDefaults.standard.bool(forKey: LayoutEditorOnboardingProgress.completionKey),
              let window = provider.layoutEditorOnboardingWindow,
              refreshRequiredTemplates() else { return nil }
        if restarting { UserDefaults.standard.removeObject(forKey: LayoutEditorOnboardingProgress.completionKey) }
        provider.layoutEditorOnboardingTemplatesDidRefresh()
        let tour = LayoutEditorOnboarding(provider: provider)
        provider.layoutEditorOnboardingSetActive(true)
        tour.frame = window.bounds
        window.addSubview(tour)
        tour.refresh()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak tour] _ in tour?.refresh() }
        tour.refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        return tour
#endif
    }

    private init(provider: LayoutEditorOnboardingGeometryProvider) {
        geometryProvider = provider
        super.init(frame: .zero)
        backgroundColor = .clear
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        OnboardingStyle.configureShade(shade)
        shade.fillColor = UIColor.black.withAlphaComponent(Self.maskOpacity).cgColor
        layer.addSublayer(shade)
        for shape in [outline, arrows] {
            OnboardingStyle.configureStroke(shape)
            layer.addSublayer(shape)
        }
        panel.backgroundColor = UIColor(white: 0.1, alpha: 0.96)
        panel.layer.cornerRadius = 16
        panel.isUserInteractionEnabled = true
        addSubview(panel)
        heading.text = LocalizationHelper.localizedString(forKey: "Layout Editor Guide %d: %@", 1, "Copy the default layout for editing".localized)
        heading.font = .boldSystemFont(ofSize: PublicUtils.isIPhone ? 18 : 21)
        heading.textColor = .white
        heading.numberOfLines = 0
        message.font = .systemFont(ofSize: PublicUtils.isIPhone ? 17 : 20, weight: .medium)
        message.textColor = .white
        message.numberOfLines = 0
        panel.addSubview(heading)
        panel.addSubview(message)
        nextButton.setTitle("Next".localized, for: .normal)
        nextButton.setTitleColor(.white, for: .normal)
        nextButton.backgroundColor = ThemeManager.appPrimaryColor
        nextButton.layer.cornerRadius = 10
        nextButton.addTarget(self, action: #selector(informationNextTapped), for: .touchUpInside)
        nextButton.isHidden = true
        panel.addSubview(nextButton)
        OnboardingTerminationUI.configureButton(terminateButton, target: self, action: #selector(terminateTapped))
        panel.addSubview(terminateButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var layoutEditorOnboardingCopyName: String? {
        !progress.completed && (progress.target == .duplicateDefault || progress.target == .saveCopy) ? "test" : nil
    }

    var layoutEditorOnboardingFolderLessonActive: Bool { progress.isFolderLesson || progress.isImportLesson || progress.isDragLesson || progress.target == .panelFeatures }

    var layoutEditorOnboardingImportProfileName: String? {
        !progress.completed && (progress.target == .importLayout || progress.target == .importProfile) ? "=vGamepad3Real" : nil
    }

    var layoutEditorOnboardingPickerLessonActive: Bool { progress.isCompositeLesson }
    var layoutEditorOnboardingEditingLessonActive: Bool { progress.isEditingLesson }
    var layoutEditorOnboardingResizeLessonActive: Bool { !isDismissed && !progress.completed && progress.target == .resizeCreatedWidget }
    var layoutEditorOnboardingTerminationLessonActive: Bool {
        !isDismissed && (terminationPromptVisible || preparingTermination || progress.target == .terminationHelp)
    }

    var layoutEditorOnboardingDragLessonActive: Bool { progress.isDragLesson }
    var layoutEditorOnboardingDragStage: LayoutEditorOnboardingDragStage? {
        switch progress.target {
        case .holdCreatedWidget: return .hold
        case .placeCreatedWidget: return .place
        case .storeCreatedWidget: return .store
        default: return nil
        }
    }
    var layoutEditorOnboardingExpectedFolded: Bool? {
        progress.target == .verifyStoredFolder ? progress.verificationToggles % 2 == 0 : nil
    }

    func layoutEditorOnboardingPickerSelectionChanged(_ commands: Set<String>) {
        switch progress.target {
        case .pickerGamepadX where commands.contains("OSCX"):
            layoutEditorOnboardingDidPerform(.pickerXSelected)
        case .pickerKeyboardButtons where Set(["OSCX", "Q", "MLEFT"]).isSubset(of: commands):
            layoutEditorOnboardingDidPerform(.pickerButtonsSelected)
        case .pickerMousepad where Set(["OSCX", "Q", "MLEFT", "MOUSEPAD"]).isSubset(of: commands):
            layoutEditorOnboardingDidPerform(.pickerPadSelected)
        default: break
        }
    }

    @objc private func informationNextTapped() {
        geometryProvider?.layoutEditorOnboardingWindow?.endEditing(true)
        layoutEditorOnboardingDidPerform(.informationNext)
    }

    // MARK: - Layout editor termination and final help spotlight

    @objc private func terminateTapped() {
        guard !isDismissed, !progress.completed, !terminationPromptVisible, !preparingTermination,
              transitionWorkItem == nil, progress.target != .terminationHelp, let provider = geometryProvider else { return }
        let alert = OnboardingTerminationUI.confirmation(
            message: "This guide is important for editing VoidLink on-screen widget layouts. Are you sure you want to exit?".localized,
            onTerminate: { [weak self] in self?.showTerminationHelp() },
            onContinue: { [weak self] in
                guard let self, !self.isDismissed else { return }
                self.terminationAlert = nil
                self.terminationPromptVisible = false
                self.refresh()
            })
        terminationAlert = alert
        terminationPromptVisible = true
        isHidden = true // Let the system confirmation own touches above existing modals.
        if !provider.layoutEditorOnboardingPresentTerminationAlert(alert) {
            terminationAlert = nil
            terminationPromptVisible = false
            refresh()
        }
    }

    private func showTerminationHelp() {
        guard !isDismissed, !progress.completed, let provider = geometryProvider else { return }
        terminationAlert = nil
        terminationPromptVisible = false
        preparingTermination = true
        provider.layoutEditorOnboardingPrepareTerminationLesson { [weak self] in
            guard let self, !self.isDismissed else { return }
            self.preparingTermination = false
            self.layoutEditorOnboardingDidPerform(.terminationRequested)
        }
    }

    func layoutEditorOnboardingDidPerform(_ event: LayoutEditorOnboardingEvent) {
        guard !isDismissed, !progress.completed, !terminationPromptVisible, !preparingTermination else { return }
        let previousTarget = progress.target
        let previousToggles = progress.verificationToggles
        let wasCompleted = progress.completed
        // Probes advance immediately so a drag release or presentation callback
        // arriving within the delay is still validated against the correct step.
        progress.receive(event)
        if previousTarget == .saveCopy, progress.target == .folderWidget {
            geometryProvider?.layoutEditorOnboardingPrepareFolderLesson()
        }
        if previousTarget == .finishFolderBulkEdit, progress.target == .importFolderWidget {
            geometryProvider?.layoutEditorOnboardingPrepareImportLesson()
        }
        if previousTarget == .createdWidget, progress.target == .resizeCreatedWidget {
            geometryProvider?.layoutEditorOnboardingPrepareResizeLesson()
        }
        if previousTarget == .resizeCreatedWidget, progress.target == .editorEdit {
            geometryProvider?.layoutEditorOnboardingFinishResizeLesson()
        }
        if previousTarget == .closingEditPicker, progress.target == .holdCreatedWidget {
            geometryProvider?.layoutEditorOnboardingPrepareDragLesson()
        }
        if previousTarget == .selectStoredFolder, progress.target == .verifyStoredFolder {
            geometryProvider?.layoutEditorOnboardingPrepareFolderVerification()
        }
        if previousTarget == .selectRootFolder, progress.target == .panelFeatures {
            geometryProvider?.layoutEditorOnboardingPreparePanelLesson()
        }
        if previousTarget == .panelFeatures, progress.target == .editorSave {
            geometryProvider?.layoutEditorOnboardingPrepareSaveLesson()
        }
        guard previousTarget != progress.target || previousToggles != progress.verificationToggles
                || wasCompleted != progress.completed else {
            refresh()
            return
        }
        transitionWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.transitionWorkItem = nil
            if self.progress.completed {
                UserDefaults.standard.set(true, forKey: LayoutEditorOnboardingProgress.completionKey)
                self.dismiss()
            } else {
                self.refresh()
                if self.progress.target == .closingEditPicker {
                    self.geometryProvider?.layoutEditorOnboardingDismissPicker { [weak self] in
                        self?.layoutEditorOnboardingDidPerform(.editPickerDismissed)
                    }
                }
            }
        }
        transitionWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func dismiss() {
        let wasDismissed = isDismissed
        isDismissed = true
        if !wasDismissed { geometryProvider?.layoutEditorOnboardingSetActive(false) }
        terminationPromptVisible = false
        preparingTermination = false
        terminationAlert?.dismiss(animated: false)
        terminationAlert = nil
        transitionWorkItem?.cancel()
        transitionWorkItem = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        removeFromSuperview()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // An unavailable target means UIKit is transitioning or showing a normal
        // validation dialog. Do not trap the user behind a stale spotlight.
        guard !isHidden, !focus.isEmpty else { return nil }
        // Block fresh touches during the delay; an existing drag keeps its owner.
        if transitionWorkItem != nil { return self }
        if !terminateButton.isHidden, terminateButton.convert(terminateButton.bounds, to: self).contains(point) {
            return super.hitTest(point, with: event)
        }
        if !nextButton.isHidden, nextButton.convert(nextButton.bounds, to: self).contains(point) {
            return super.hitTest(point, with: event)
        }
        if progress.target == .pickerPool || progress.target == .editCombination
            || progress.target == .editActions || progress.target == .closingEditPicker
            || progress.target == .terminationHelp { return self }
        if progress.target == .selectStoredFolder, focusRegions.contains(where: { $0.contains(point) }) {
            // Resolve the folder directly so overlapping sibling widgets cannot
            // steal the touch when the window continues hit-testing below us.
            guard let target = geometryProvider?.layoutEditorOnboardingInteractionView(for: .selectStoredFolder),
                  target.window === window, !target.isHidden, target.isUserInteractionEnabled,
                  target.alpha > 0.01 else { return self }
            let localPoint = convert(point, to: target)
            guard target.bounds.contains(localPoint) else { return self }
            return target.hitTest(localPoint, with: event) ?? self
        }
        if progress.target == .confirmLayoutSave || progress.target == .saveCopy {
            // Action hit testing must use the exact button bounds, excluding the
            // spotlight's padding and adjacent actions in a horizontal alert row.
            guard let actionFrame = geometryProvider?.layoutEditorOnboardingFrame(for: progress.target, in: self) else { return self }
            return actionFrame.contains(point) || interactionFrames.contains(where: { $0.contains(point) }) ? nil : self
        }
        // Keep the collection destination visible, but prevent a new touch from
        // selecting or dragging it. A drag already owned by the created widget
        // continues to receive its move/release events and native folder capture.
        if progress.target == .storeCreatedWidget,
           let folder = geometryProvider?.layoutEditorOnboardingFrame(for: .selectStoredFolder, in: self),
           folder.insetBy(dx: -4, dy: -4).contains(point) { return self }
        guard !focusRegions.contains(where: { $0.contains(point) }),
              !interactionFrames.contains(where: { $0.contains(point) }) else { return nil }
        return self
    }

    private func refresh() {
        // The timer must not reveal the next spotlight before its delay expires.
        guard !isDismissed, !progress.completed, !terminationPromptVisible, !preparingTermination,
              transitionWorkItem == nil else { return }
        guard let provider = geometryProvider else {
            dismiss()
            return
        }
        // A modal transition can temporarily detach the editor's view. Keep the
        // existing window alive for the spotlight, then follow the visible modal.
        guard let window = provider.layoutEditorOnboardingWindow ?? window else { return }
        if superview !== window { window.addSubview(self) }
        frame = window.bounds
        window.bringSubviewToFront(self)
        let rects = provider.layoutEditorOnboardingFrames(for: progress.target, in: self)
            .filter { !$0.isEmpty && $0.intersects(bounds) }
        guard !rects.isEmpty else {
            isHidden = true
            focus = .zero
            focusRegions = []
            return
        }
        isHidden = false
        let isAlertAction = progress.target == .confirmLayoutSave || progress.target == .saveCopy
        focusRegions = rects.map { (isAlertAction ? $0 : $0.insetBy(dx: -4, dy: -4)).intersection(bounds) }
        focus = focusRegions.reduce(CGRect.null) { $0.union($1) }
        interactionFrames = provider.layoutEditorOnboardingInteractionFrames(in: self)
        let hole = UIBezierPath()
        for region in focusRegions { hole.append(UIBezierPath(roundedRect: region, cornerRadius: 10)) }
        let mask = UIBezierPath(rect: bounds)
        mask.append(hole)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        shade.path = mask.cgPath
        outline.path = hole.cgPath
        let section: (number: Int, title: String)
        if progress.target == .terminationHelp {
            section = (0, "Layout Editor Guide")
        } else if progress.target == .panelFeatures {
            section = (7, "Hidden features of the widget panel")
        } else if progress.target == .editorSave || progress.target == .confirmLayoutSave {
            section = (8, "Save layout changes")
        } else if progress.isDragLesson {
            section = (6, "Move the new widget into a folder")
        } else if progress.isEditingLesson {
            section = (5, "Edit or quickly duplicate a widget")
        } else if progress.isCompositeLesson {
            section = (4, "Add a composite widget")
        } else if progress.isImportLesson {
            section = (3, "Import an entire layout into a widget folder")
        } else if progress.isFolderLesson {
            section = (2, "Explore widget folders")
        } else {
            section = (1, "Copy the default layout for editing")
        }
        heading.text = progress.target == .terminationHelp
            ? section.title.localized
            : LocalizationHelper.localizedString(forKey: "Layout Editor Guide %d: %@", section.number, section.title.localized)
        switch progress.target {
        case .terminationHelp: message.text = "You can tap this button at any time to restart the guide.".localized
        case .layoutFiles: message.text = "1.1  " + "Open the layout file manager".localized
        case .duplicateDefault: message.text = "1.2  " + "Duplicate the default layout".localized
        case .saveCopy: message.text = "1.3  " + "Tap Save to finish copying the layout".localized
        case .folderWidget: message.text = "2.1  " + "Select a widget folder".localized
        case .folderContents: message.text = "2.2  " + "Expand the widget folder".localized
        case .folderBulkEdit: message.text = "2.3  " + "Edit child widget properties in bulk".localized
        case .folderOpacity: message.text = "2.4  " + "Adjust child widget opacity in bulk".localized
        case .finishFolderBulkEdit: message.text = "2.5  " + "Finish bulk editing".localized
        case .importFolderWidget: message.text = "3.1  " + "Select a secondary widget folder".localized
        case .importFolderContents: message.text = "3.2  " + "Expand this widget folder".localized
        case .clearImportFolder: message.text = "3.3  " + "Clear all child widgets from this folder".localized
        case .importLayout: message.text = "3.4  " + "Import another entire layout into this folder".localized
        case .importProfile: message.text = "3.5  " + "Choose the complete layout to import".localized
        case .editorAdd: message.text = "4.1  " + "Tap here to add a widget".localized
        case .pickerGamepadX: message.text = "4.2.1  " + "Choose a button".localized
        case .pickerKeyboardButtons: message.text = "4.2.2  " + "Choose two more buttons".localized
        case .pickerMousepad: message.text = "4.3  " + "Choose a touchpad".localized
        case .pickerPool: message.text = "4.4  " + "Any combination that fits in this grid can become a widget. This selection creates a composite widget that presses gamepad X, keyboard Q, and the left mouse button while also moving the mouse.".localized
        case .pickerCreate: message.text = "4.5  " + "Tap here to create the widget".localized
        case .pickerLabel: message.text = "4.7  " + "Customize the button label".localized
        case .pickerConfirm: message.text = "4.8  " + "Tap here to create the widget".localized
        case .createdWidget: message.text = "5.1  " + "Select the composite widget you just created".localized
        case .resizeCreatedWidget: message.text = "5.1.1  " + "Make the new widget a little larger".localized
        case .editorEdit: message.text = "5.2  " + "Tap here to edit or quickly duplicate the widget".localized
        case .editCombination: message.text = "5.3  " + "Edit the widget combination in this area.".localized
        case .editActions, .closingEditPicker:
            message.text = "5.4  " + "Update the current widget here, or create another widget using the current settings.".localized
        case .holdCreatedWidget: message.text = "6.1  " + "Press and hold this widget".localized
        case .placeCreatedWidget: message.text = "6.2  " + "Move the widget to a suitable position".localized
        case .storeCreatedWidget: message.text = "6.3  " + "Drag the widget into the target folder, then release your finger".localized
        case .selectStoredFolder: message.text = "6.4  " + "Select the target widget folder".localized
        case .verifyStoredFolder: message.text = "6.5  " + "Check how the folder stores its widgets".localized
        case .panelFeatures: message.text = "7  " + "Tap the opacity label four times".localized
        case .editorSave: message.text = "8.1  " + "Tap here to save layout changes.".localized
        case .confirmLayoutSave: message.text = "8.2  " + "Tap here to confirm.".localized
        case .selectRootFolder: message.text = "6.6  " + "Tap the parent folder again to collapse its child folders".localized
        }
        let safe = bounds.inset(by: window.safeAreaInsets).insetBy(dx: 16, dy: 12)
        let context = provider.layoutEditorOnboardingContextFrame(for: progress.target, in: self) ?? focus
        let sideSpace = max(context.minX - safe.minX, safe.maxX - context.maxX) - 24
        let prefersSide = progress.isCompositeLesson || progress.isEditingLesson || progress.isDragLesson
        let width = min(460, prefersSide && sideSpace >= 240 ? sideSpace : safe.width)
        let textWidth = max(1, width - 32)
        let headingHeight = heading.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height
        let messageHeight = message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height
        nextButton.isHidden = progress.target != .pickerPool && progress.target != .pickerLabel
            && progress.target != .editCombination && progress.target != .editActions && progress.target != .terminationHelp
        nextButton.setTitle((progress.target == .terminationHelp ? "Done".localized : "Next".localized), for: .normal)
        terminateButton.isHidden = progress.target == .terminationHelp
        let terminationFooter: CGFloat = terminateButton.isHidden ? 0 : 32
        let height = headingHeight + messageHeight + 44 + (nextButton.isHidden ? 0 : 52) + terminationFooter
        var x = min(max(focus.midX - width / 2, safe.minX), safe.maxX - width)
        let y: CGFloat
        if progress.target == .selectStoredFolder {
            // Keep the newly collected widget's area below/right of the folder clear.
            x = min(max(context.minX - width - 24, safe.minX), safe.maxX - width)
            y = min(max(context.minY - height - 24, safe.minY), safe.maxY - height)
        } else if prefersSide, safe.maxX - context.maxX >= width + 24 {
            x = context.maxX + 24
            y = min(max(context.midY - height / 2, safe.minY), safe.maxY - height)
        } else if prefersSide, context.minX - safe.minX >= width + 24 {
            x = context.minX - width - 24
            y = min(max(context.midY - height / 2, safe.minY), safe.maxY - height)
        } else if context.minY - safe.minY >= height + 24 {
            y = context.minY - height - 24
        } else if safe.maxY - context.maxY >= height + 24 {
            y = context.maxY + 24
        } else {
            y = focus.minY - safe.minY >= height + 24
                ? focus.minY - height - 24 : min(focus.maxY + 24, safe.maxY - height)
        }
        panel.frame = CGRect(x: x, y: max(safe.minY, y), width: width, height: height)
        var verificationArrow: (start: CGPoint, end: CGPoint)?
        if progress.target == .verifyStoredFolder {
            let placement = OnboardingStyle.calloutAboveTarget(focus, size: panel.frame.size, within: safe)
            panel.frame = placement.frame
            verificationArrow = (placement.start, placement.end)
        }
        if progress.target == .editCombination, let lowerFocus = focusRegions.last {
            // Keep the separate Reset spotlight visible beneath the caption.
            panel.frame.origin.y = min(panel.frame.minY, max(safe.minY, lowerFocus.minY - height - 16))
        }
        heading.frame = CGRect(x: 16, y: 16, width: textWidth, height: headingHeight)
        message.frame = CGRect(x: 16, y: 28 + headingHeight, width: textWidth, height: messageHeight)
        nextButton.frame = CGRect(x: 16, y: height - 56 - terminationFooter, width: textWidth, height: 40)
        let terminateWidth = min(textWidth, terminateButton.sizeThatFits(CGSize(width: textWidth, height: 28)).width + 16)
        terminateButton.frame = CGRect(x: width - 16 - terminateWidth, y: height - 40, width: terminateWidth, height: 28)
        let arrow = UIBezierPath()
        if let verificationArrow {
            OnboardingStyle.appendArrow(from: verificationArrow.start, to: verificationArrow.end, path: arrow)
        } else if let anchor = provider.layoutEditorOnboardingArrowFrame(for: progress.target, in: self) {
            OnboardingStyle.appendArrow(from: panel.frame, to: anchor, path: arrow)
        } else {
            for region in focusRegions { OnboardingStyle.appendArrow(from: panel.frame, to: region, path: arrow) }
        }
        arrows.isHidden = progress.target == .editCombination
        arrows.path = arrow.cgPath
        CATransaction.commit()
    }
}

#endif // !os(tvOS): layout editor onboarding implementation
