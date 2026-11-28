//
//  HostCardOnboarding.swift
//  VoidLink
//
//  Created by True砖家 on 2026.11.28
//  Copyright © 2026 True砖家 @ Bilibili. All rights reserved.
//


import UIKit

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
        shade.fillRule = .evenOdd
        shade.fillColor = UIColor.black.withAlphaComponent(0.72).cgColor
        layer.addSublayer(shade)
        for shape in [outlines, arrows] {
            shape.fillColor = UIColor.clear.cgColor
            shape.strokeColor = UIColor.white.cgColor
            shape.lineWidth = 2
            shape.lineJoin = .round
            shape.lineCap = .round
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
            appendArrow(from: panel.frame, to: focus, path: connections)
        }
        shade.path = mask.cgPath
        outlines.path = borders.cgPath
        arrows.path = connections.cgPath
    }

    private func appendArrow(from box: CGRect, to focus: CGRect, path: UIBezierPath) {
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
        path.move(to: start)
        path.addLine(to: end)
        let angle = atan2(end.y - start.y, end.x - start.x)
        for offset: CGFloat in [-0.5, 0.5] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x - 9 * cos(angle + offset), y: end.y - 9 * sin(angle + offset)))
        }
    }
}
