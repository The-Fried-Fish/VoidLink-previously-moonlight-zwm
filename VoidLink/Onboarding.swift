//
//  Onboarding.swift
//  VoidLink
//
//  Created by True砖家 on 2026.11.28
//  Copyright © 2026 True砖家 @ Bilibili. All rights reserved.
//


import UIKit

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

    private let messages = [
        LocalizationHelper.localizedString(forKey: "Tap the host icon to open Host Settings."),
        LocalizationHelper.localizedString(forKey: "Tap “%@” or the upper-right area to open the app list.",
                                           LocalizationHelper.localizedString(forKey: "Applications")),
        LocalizationHelper.localizedString(forKey: "Tap “%@” to stream the first app directly.",
                                           LocalizationHelper.localizedString(forKey: "  Launch").trimmingCharacters(in: .whitespacesAndNewlines)),
        LocalizationHelper.localizedString(forKey: "When online, a beacon icon means the host runs Sunshine that supports display policies configured by VoidLink, such as Foundation Sunshine. A Wi-Fi signal icon means the host runs standard Sunshine.")
    ]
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
        nextButton.setTitle(LocalizationHelper.localizedString(forKey: "Next"), for: .normal)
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
        var remainingSeconds = step == messages.count - 1 ? 3 : 2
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
        layer.fillColor = UIColor.black.withAlphaComponent(0.72).cgColor
    }

    static func configureStroke(_ layer: CAShapeLayer) {
        layer.fillColor = UIColor.clear.cgColor
        layer.strokeColor = UIColor.white.cgColor
        layer.lineWidth = 2
        layer.lineJoin = .round
        layer.lineCap = .round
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

// MARK: - StreamView onboarding

#if !os(tvOS)
/// Lives above the reveal controller and its menus. Only touches beginning inside the
/// current edge hole pass through, so the real stream recognizers perform the lesson.
@objc final class StreamViewOnboarding: UIView, OnScreenWidgetOnboardingProbe {
    private static let edgeCompletionKey = "StreamViewOnboarding.v13.completed"
    private static let widgetCompletionKey = "StreamViewOnboarding.widgets.v1.completed"
    @objc var dismissalHandler: (() -> Void)?
    // Use a fixed China-time boundary so travel/device timezone changes cannot change eligibility.
    private static let purchaseDateCutoff = ISO8601DateFormatter().date(from: "2026-10-01T00:00:00+08:00")!

    static func shouldCheckCompletionToken(originalPurchaseDate: Date?) -> Bool {
        guard PublicUtils.isProductionBuild else { return true }
        guard let originalPurchaseDate, originalPurchaseDate.timeIntervalSince1970.isFinite else { return true }
        return originalPurchaseDate > purchaseDateCutoff
    }

    private enum Step {
        case settings, showingSettings, closingSettings, toolbox, showingToolbox, closingToolbox
        case widgetsDocked, selectingMousepad, openingMousepad
        case mousepadIntroduction, practicingMousepad, practicingRightClick, rightClickSucceeded
        case closingWidgetsDocked, selectingCloseMousepad, closingMousepad, dismissed
    }
    private var step: Step = .settings
    private var isDefaultWidgetProfileSelected = false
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
    private var suppressedPracticeTouches: Set<UITouch> = []
    private var widgetDisplayLink: CADisplayLink?
    private var trainingTouch: UITouch?
    private var trainingStart = CGPoint.zero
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
    private let practiceFeedback = UILabel()

    private static func needsWidgetLesson(profileName: String?) -> Bool {
        guard profileName == "Default" else { return false }
        return !UserDefaults.standard.bool(forKey: widgetCompletionKey)
    }

    @objc static func install(on streamView: UIView, settingsEdge: UIRectEdge,
                             distance: CGFloat, tolerance: CGFloat, originalPurchaseDate: Date?,
                             widgetProfileName: String?, closeSettings: @escaping () -> Void) -> StreamViewOnboarding? {
        guard !PublicUtils.isRunningOnMacAsiPadApp,
              shouldCheckCompletionToken(originalPurchaseDate: originalPurchaseDate),
              let window = streamView.window else { return nil }
        let edgesCompleted = UserDefaults.standard.bool(forKey: edgeCompletionKey)
        if edgesCompleted && !needsWidgetLesson(profileName: widgetProfileName) { return nil }
        let overlay = StreamViewOnboarding(streamView: streamView, settingsEdge: settingsEdge,
                                          distance: distance, tolerance: tolerance, closeSettings: closeSettings)
        overlay.isDefaultWidgetProfileSelected = widgetProfileName == "Default"
        overlay.frame = window.bounds
        window.addSubview(overlay)
        if edgesCompleted {
            overlay.beginWidgetLesson()
        } else {
            overlay.showStep()
        }
        return overlay.superview == nil ? nil : overlay
    }

    @objc(updateWidgetProfileName:widgetsReloaded:)
    func updateWidgetProfile(name: String?, widgetsReloaded: Bool) {
        isDefaultWidgetProfileSelected = name == "Default"
        if isWidgetLesson && (!isDefaultWidgetProfileSelected || widgetsReloaded) {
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
        for button in [startPracticeButton, skipPracticeButton] {
            button.setTitleColor(.white, for: .normal)
            button.backgroundColor = ThemeManager.appPrimaryColor
            button.layer.cornerRadius = 10
            button.titleLabel?.font = .boldSystemFont(ofSize: 17)
            button.isHidden = true
            panel.addSubview(button)
        }
        startPracticeButton.setTitle(LocalizationHelper.localizedString(forKey: "Start"), for: .normal)
        skipPracticeButton.setTitle(LocalizationHelper.localizedString(forKey: "Skip"), for: .normal)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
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
                UserDefaults.standard.set(true, forKey: Self.edgeCompletionKey)
                guard self.isDefaultWidgetProfileSelected,
                      !UserDefaults.standard.bool(forKey: Self.widgetCompletionKey) else {
                    self.dismiss()
                    return
                }
                self.beginWidgetLesson()
            }
        }
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    @objc func dismiss() {
        guard step != .dismissed else { return }
        let shouldCloseSettings = step == .showingSettings || step == .closingSettings
        let shouldCloseToolbox = step == .showingToolbox
        let shouldResetWidgets = trainingTouch != nil
        step = .dismissed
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
        // UIKit retains the touch's initial target while the finger travels beyond the hole.
        if panel.frame.contains(point) { return super.hitTest(point, with: event) }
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
        if (awaitingSettings || awaitingToolbox) && focusPath.contains(point) { return nil }
        return super.hitTest(point, with: event)
    }

    private var activeEdge: UIRectEdge {
        let isToolbox = step == .toolbox || step == .showingToolbox || step == .closingToolbox
        return isToolbox ? (settingsEdge == .left ? .right : .left) : settingsEdge
    }

    private func showStep() {
        let edge = LocalizationHelper.localizedString(forKey: activeEdge == .left ? "left" : "right")
        let menu = LocalizationHelper.localizedString(forKey: step == .toolbox ? "Toolbox" : "Settings Menu")
        message.text = LocalizationHelper.localizedString(
            forKey: "Swipe inward from the highlighted %@ edge by %d%% of the window width to open %@.",
            edge, Int(distance * 100), menu)
        progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", step == .toolbox ? 2 : 1, 2)
        distanceLabel.text = String(format: "%d%%", Int(distance * 100))
        if isWidgetLesson {
            let selecting = step != .widgetsDocked && step != .closingWidgetsDocked
            progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", isClosingWidgetLesson ? 2 : 1, 2)
                + (isClosingWidgetLesson ? " · 2.4" : (selecting ? " · 1.2" : " · 1.1"))
            message.text = LocalizationHelper.localizedString(forKey: isClosingWidgetLesson
                ? "Slide to the target button again and release to close the secondary controls."
                : (selecting ? "Keep holding, slide your finger to the target button, then release."
                   : "Swipe upward from the screen edge here to open the widgets menu."))
            if isMousepadPracticeStep {
                progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", 2, 2)
                    + (step == .mousepadIntroduction ? " · 2.1" : " · 2.2")
                message.text = LocalizationHelper.localizedString(forKey: step == .mousepadIntroduction
                    ? "VoidLink's touchpad uses the same double-tap-and-hold dragging gesture as a Windows laptop. Please practice now."
                    : "Quickly double-tap and hold, then move your finger to drag the mouse.")
                if isRightClickLesson {
                    progress.text = LocalizationHelper.localizedString(forKey: "Step %d of %d", 2, 2) + " · 2.3"
                    message.text = LocalizationHelper.localizedString(forKey: "Quickly tap the touchpad with two fingers to right-click.")
                }
            }
        }
        arrows.isHidden = step == .practicingMousepad || isRightClickLesson
        startPracticeButton.isHidden = step != .mousepadIntroduction
        skipPracticeButton.isHidden = step != .practicingMousepad || !practiceSkipAvailable
        skipPracticeButton.isEnabled = practiceSkipAvailable
        distanceLabel.isHidden = isWidgetLesson
        textScroll.setContentOffset(.zero, animated: false)
        setNeedsLayout()
        layoutIfNeeded()
        UIAccessibility.post(notification: .screenChanged, argument: message)
    }

    // MARK: - Widget onboarding: docked menu

    private var isWidgetLesson: Bool {
        step == .widgetsDocked || step == .selectingMousepad || step == .openingMousepad
            || isClosingWidgetLesson || isMousepadPracticeStep
    }

    private var isClosingWidgetLesson: Bool {
        step == .closingWidgetsDocked || step == .selectingCloseMousepad || step == .closingMousepad
    }

    private var isMousepadPracticeStep: Bool {
        step == .mousepadIntroduction || step == .practicingMousepad || isRightClickLesson
    }

    private var isRightClickLesson: Bool {
        step == .practicingRightClick || step == .rightClickSucceeded
    }

    private func beginWidgetLesson() {
        guard isDefaultWidgetProfileSelected, let streamView,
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
        guard OnScreenWidgetView.onboardingProbe === self else { return true }
        if (step == .practicingMousepad || step == .practicingRightClick), widget === practiceMousepad { return true }
        // Preserve visual feedback for every button, but permit business actions only
        // on finger-up: the held root folder must fold, and the selected target may open.
        guard !isPress, endingWidgetTouch else { return false }
        return widget === widgetReleaseTarget
            || (widget === widgetsFolder && widget.isFolder && widget.buttonMode == .slideAndHold)
    }

    func handleOnboardingTouch(in widget: OnScreenWidgetView, touches: Set<UITouch>,
                               phase: OnScreenWidgetOnboardingTouchPhase) -> Bool {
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
            guard (step == .widgetsDocked || step == .closingWidgetsDocked), trainingTouch == nil,
                  widget.autoDockIsDocked, let touch = touches.first else { return true }
            trainingTouch = touch
            trainingStart = touch.location(in: self)
            widget.beginOnboardingSlide(touches: [touch])
            widget.functionalWidgetDelegate?.startStreamViewInteractionTimer()
        case .moved:
            guard let touch = trainingTouch, touches.contains(touch) else { return true }
            if (step == .widgetsDocked || step == .closingWidgetsDocked), touch.location(in: self).y < trainingStart.y - 10 {
                let closing = isClosingWidgetLesson
                restoredWidgetsForTraining = true
                widget.restoreFromAutoDock(animated: false)
                widget.cancelAutoDockCountdown()
                OnScreenWidgetView.set(folded: false, for: widget)
                step = closing ? .selectingCloseMousepad : .selectingMousepad
                showStep()
            }
            if step == .selectingMousepad || step == .selectingCloseMousepad {
                widget.updateOnboardingSlide(touches: [touch])
            }
        case .ended:
            guard let touch = trainingTouch, touches.contains(touch) else { return true }
            let closing = isClosingWidgetLesson
            if (step == .selectingMousepad || step == .selectingCloseMousepad), let mousepad = mousepadFolder,
               !mousepad.isHidden, mousepad.isUserInteractionEnabled,
               mousepad.bounds.contains(touch.location(in: mousepad)) {
                widgetReleaseTarget = mousepad
            }
            let target = widgetReleaseTarget
            // The normal release loop handles both the root's hold-and-slide fold and
            // the target folder's action, respecting exclusive-folder ordering.
            finishWidgetTouch()
            if let target, target.folded == closing {
                step = closing ? .closingMousepad : .openingMousepad
                setNeedsLayout()
            } else {
                resetWidgetLesson()
            }
        case .cancelled:
            if let touch = trainingTouch, touches.contains(touch) { resetWidgetLesson() }
        }
        return true
    }

    @objc private func updateWidgetLesson() {
        guard isWidgetLesson, let folder = widgetsFolder, let mousepad = mousepadFolder,
              folder.window === window, mousepad.window === window,
              OnScreenWidgetView.mapping[folder.sequence] === folder,
              OnScreenWidgetView.mapping[mousepad.sequence] === mousepad,
              folder.autoDockEnabled, !OnScreenWidgetView.editMode else { dismiss(); return }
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
            UserDefaults.standard.set(true, forKey: Self.widgetCompletionKey)
            dismiss()
            return
        }
        if isMousepadPracticeStep, practiceMousepad?.window !== window { dismiss(); return }
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func layoutWidgetLesson() {
        guard let folder = widgetsFolder, let mousepad = mousepadFolder else { return }
        let docked = step == .widgetsDocked || step == .closingWidgetsDocked
        let target = isMousepadPracticeStep ? (practiceMousepad ?? mousepad) : (docked ? folder : mousepad)
        focus = target.convert(target.bounds, to: self).insetBy(dx: -4, dy: -4).intersection(bounds)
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

        layoutLessonPanel(near: focus)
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
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.step == .practicingMousepad, self.superview != nil else { return }
            self.practiceSkipAvailable = true
            self.practiceSkipReveal = nil
            self.skipPracticeButton.isHidden = false
            self.skipPracticeButton.isEnabled = true
            self.setNeedsLayout()
            UIAccessibility.post(notification: .layoutChanged, argument: self.skipPracticeButton)
        }
        practiceSkipReveal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    @objc private func skipMousepadPractice() {
        guard step == .practicingMousepad, practiceSkipAvailable else { return }
        beginRightClickLesson()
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
        practiceFeedback.text = LocalizationHelper.localizedString(forKey: "Mouse right-click triggered successfully.")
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

    private func layoutLessonPanel(near target: CGRect) {
        let safe = bounds.inset(by: safeAreaInsets).insetBy(dx: 20, dy: 12)
        let panelOnLeft = target.midX >= safe.midX
        let availableWidth = panelOnLeft ? target.minX - 24 - safe.minX : safe.maxX - target.maxX - 24
        let minimumWidth: CGFloat = isMousepadPracticeStep ? 320 : 180
        let maximumWidth: CGFloat = isMousepadPracticeStep ? 520 : 380
        let originalWidth = min(maximumWidth, safe.width, max(minimumWidth, availableWidth))
        let width = originalWidth * (isMousepadPracticeStep ? 4.0 / 5.0 : 1)
        let textWidth = max(1, width - 32)
        let textHeight = ceil(message.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let feedbackHeight = practiceFeedback.text?.isEmpty == false
            ? ceil(practiceFeedback.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height) + 12 : 0
        let buttonsHeight: CGFloat = (step == .mousepadIntroduction || step == .practicingMousepad) ? 60 : 0
        // Scale the previous frame dimensions, independently of narrower text wrapping.
        let originalTextWidth = max(1, originalWidth - 32)
        let originalTextHeight = ceil(message.sizeThatFits(CGSize(width: originalTextWidth, height: .greatestFiniteMagnitude)).height)
        let originalFeedbackHeight = practiceFeedback.text?.isEmpty == false
            ? ceil(practiceFeedback.sizeThatFits(CGSize(width: originalTextWidth, height: .greatestFiniteMagnitude)).height) + 12 : 0
        let contentHeight = originalTextHeight + 66 + originalFeedbackHeight + buttonsHeight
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
        panel.frame = CGRect(x: x, y: y, width: width, height: height)
        progress.frame = CGRect(x: 16, y: 12, width: textWidth, height: 18)
        let bodyHeight = max(1, height - 54 - buttonsHeight - feedbackHeight)
        textScroll.frame = CGRect(x: 16, y: 38, width: textWidth, height: bodyHeight)
        message.frame = CGRect(x: 0, y: 0, width: textWidth, height: textHeight)
        textScroll.contentSize = message.bounds.size
        practiceFeedback.frame = CGRect(x: 16, y: textScroll.frame.maxY + 6, width: textWidth, height: max(0, feedbackHeight - 12))
        if isMousepadPracticeStep {
            let buttonY = height - 56
            if step == .mousepadIntroduction {
                startPracticeButton.frame = CGRect(x: 16, y: buttonY, width: textWidth, height: 44)
            } else {
                skipPracticeButton.frame = CGRect(x: 16, y: buttonY, width: textWidth, height: 44)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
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
        let height = min(textHeight + 66, max(66, centeredHeight), safe.height)
        let x = left ? min(end.x + gap, safe.maxX - width) : max(safe.minX, end.x - gap - width)
        panel.frame = CGRect(x: max(safe.minX, x),
                             y: min(max(y - height / 2, safe.minY), safe.maxY - height),
                             width: width, height: height)
        progress.frame = CGRect(x: 16, y: 12, width: textWidth, height: 18)
        textScroll.frame = CGRect(x: 16, y: 38, width: textWidth, height: max(1, height - 54))
        message.frame = CGRect(x: 0, y: 0, width: textWidth, height: textHeight)
        textScroll.contentSize = message.bounds.size
    }
}
#endif
