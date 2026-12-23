import UIKit

@preconcurrency @MainActor
final class TipDialogCoordinator {
    enum Tip {
        case touchMode
        case displayRotation
        case nativeTrackpad
        case interpolationPixelFormat
        case interpolationResolution
        case controllerEmulation
        case emulatedGyro
        case reverseBarrelRoll
        case highBitrate
        case wiredStreaming
        case stickWheel, rightStickWheel, velocityPad, gyroButton, pushToTalk, softKeyboardToolbar, buttonMode, gamepadOverlay

        var capsuleInfo: (capsuleTitle: String, link: String?)? {
            switch self {
            case .stickWheel, .rightStickWheel: return ("Wheel stick".localized, "stickWheelLink".localized)
            case .velocityPad: return ("Velocity stick".localized, "velocityBasedTouchpadLink".localized)
            case .gyroButton: return ("Gyro button".localized, "yourMotionControlSoution".localized)
            case .pushToTalk: return ("Push to talk".localized, nil)
            case .softKeyboardToolbar: return ("Soft Keyboard Toolbar".localized, nil)
            case .buttonMode: return ("Button mode".localized, "buttonModeLink".localized)
            case .gamepadOverlay: return ("🎮 overlay".localized, nil)
            default: return nil
            }
        }

        var dismissalKey: String {
            switch self {
            case .displayRotation: return "hasShownDisplayRotationTip"
            case .touchMode: return "hasChangedTouchMode5" // current original token
            case .nativeTrackpad: return "isFirstSettingNativeTrackpad3" // current original token
            case .interpolationPixelFormat: return "hasShownFrameInterpolationPixelFormatTip" // current original token
            case .interpolationResolution: return "hasShownFrameInterpolationResolutionTip" // current original token
            case .controllerEmulation: return "hasShownControllerEmulationTip2" // current original token
            case .emulatedGyro: return "hasEnabledEmulatedGyroMode20260825" // current original token
            case .reverseBarrelRoll: return "isFirstReversingBarrelRoll" // current original token
            case .highBitrate: return "isFirstSettingHighBitrate123" // current original token
            case .wiredStreaming: return "hasTappedUSBWiredStreamingButton"
            case .stickWheel, .rightStickWheel: return "hasTappedStickWheel"
            case .velocityPad: return "hasTappedVelocityBasedTouchpad6"
            case .gyroButton: return "hasTappedOnscreenGyroButton"
            case .pushToTalk: return "isFirstTappingPushToTalk"
            case .softKeyboardToolbar: return "isFirstTappingInputAccessoryBar"
            case .buttonMode: return "hasTappedButtonModeSelector3"
            case .gamepadOverlay: return "hasTouchedGamepadOverlayFeature20260405-2"
            }
        }

        var message: String {
            switch self {
            case .displayRotation: return "unlockDisplayOrientationStackTip".localized
            case .touchMode: return LocalizationHelper.localizedString(forKey: "touchModeStackTip")
            case .nativeTrackpad: return "nativeTrackpadTip".localized
            case .interpolationPixelFormat: return "Most devices currently perform frame interpolation using 8-bit YUV 4:2:0 video-range buffers. If HDR or YUV 4:4:4 is enabled, both source and intermediate frames may be processed and rendered in this pixel format, while HDR color characteristics and metadata are preserved.".localized
            case .interpolationResolution: return "frameInterpolationResolutionTip".localized
            case .controllerEmulation: return "emulatedControllerTypeStackTip".localized
            case .emulatedGyro: return "emulatedGyroModeDisablesBuiltinMotionControlTip".localized
            case .reverseBarrelRoll: return "reverseBarrelRollStackTip".localized
            case .highBitrate: return "highBitrateTip".localized
            case .stickWheel, .rightStickWheel: return "stickWheelTip".localized
            case .velocityPad: return "velocityBasedTouchpadTip".localized
            case .gyroButton: return "gyroButtonTip".localized
            case .pushToTalk: return "firstTappingPushToTalkTip".localized
            case .softKeyboardToolbar: return "inputAccessoryBarTip".localized
            case .buttonMode: return "buttonModeTip".localized
            case .gamepadOverlay: return "gamepadOverlayFeatureTip".localized
            case .wiredStreaming:
                return (PublicUtils.isRunningOnMacAsiPadApp ? "wiredStreamingTipMac" : "wiredStreamingTip").localized
            }
        }

        var expandedKey: String { dismissalKey + ".didExpand" }
    }

    private let defaults: UserDefaults
    private weak var overlay: TipOverlay?
    private enum HighBitrateOnClose { case check, resumeExpanded(unlockTime: TimeInterval), skip }
    private var highBitrateOnClose: HighBitrateOnClose = .check
    private weak var activeBitrateTip: TipOverlay?

    // The head owns the visible card or capsule. Waiting tips have no running clock.
    private weak var capsulePresenter: UIViewController?
    private var capsuleQueue: [Tip] = []
    // Scoped to one stream or layout editor instance.
    private var deferredCapsuleKeys: Set<String> = []

    static func probeStream(_ tip: Tip, in presenter: UIViewController?) {
        guard let stream = presenter as? StreamFrameViewController,
              let coordinator = stream.mainFrameViewcontroller?.settingsViewController?.tipDialog else { return }
        coordinator.probeCapsule(tip, in: stream)
    }

    func probeCapsule(_ tip: Tip, in presenter: UIViewController) {
        guard presenter.viewIfLoaded?.window != nil,
              !defaults.bool(forKey: tip.dismissalKey) else { return }
        if capsulePresenter !== presenter {
            dismiss()
            deferredCapsuleKeys.removeAll()
            capsulePresenter = presenter
        }
        guard !deferredCapsuleKeys.contains(tip.dismissalKey),
              !capsuleQueue.contains(where: { $0.dismissalKey == tip.dismissalKey }) else { return }
        if capsuleQueue.isEmpty && overlay != nil { dismiss() }
        capsuleQueue.append(tip)
        if capsuleQueue.count == 1 { showNextCapsuleTip() }
    }

    private func showNextCapsuleTip() {
        guard let presenter = capsulePresenter, presenter.viewIfLoaded?.window != nil else { dismiss(); return }
        while let tip = capsuleQueue.first, defaults.bool(forKey: tip.dismissalKey) {
            capsuleQueue.removeFirst()
        }
        guard let tip = capsuleQueue.first, let info = tip.capsuleInfo else { dismiss(); return }
        present(tip, in: presenter, showsOpenURL: info.link != nil, url: info.link ?? "",
                urlButtonTitle: tip == .buttonMode ? "Tutorial".localized : "Detailed Tutorial".localized)
    }

    private func finishCurrentTip() {
        guard !capsuleQueue.isEmpty else { dismiss(); return }
        overlay?.removeFromSuperview()
        overlay = nil
        capsuleQueue.removeFirst()
        showNextCapsuleTip()
    }

    fileprivate func dismissStreamTips(for presenter: StreamFrameViewController, endingSession: Bool) {
        guard capsulePresenter === presenter else { return }
        if !capsuleQueue.isEmpty { dismiss() }
        if endingSession {
            capsulePresenter = nil
            deferredCapsuleKeys.removeAll()
        }
    }

    private weak var activeUSBTip: TipOverlay?

    // Called on the tunnel queue only after accepting a valid host offer.
    nonisolated static func usbHostDetected() {
        UserDefaults.standard.set(true, forKey: Tip.wiredStreaming.dismissalKey)
    }

    nonisolated static var needsUSBTip: Bool {
        !UserDefaults.standard.bool(forKey: Tip.wiredStreaming.dismissalKey)
    }

    func dismissUSBTip() {
        if activeUSBTip != nil { dismiss() }
    }

    func showUSBTip(in host: MainFrameViewController, onNever: @escaping () -> Void) {
        guard activeUSBTip == nil else { return }
        probe(.wiredStreaming, in: host, showsOpenURL: true,
              url: "wiredStreamingSunshineLink".localized,
              urlButtonTitle: "Get Foundation Sunshine".localized, onNever: onNever)
        activeUSBTip = overlay
    }

    func menuWillMove(opening: Bool) {
        if opening {
            highBitrateOnClose = .check
        } else if let tip = activeBitrateTip {
            highBitrateOnClose = tip.card.isHidden ? .check : .resumeExpanded(unlockTime: tip.neverUnlockTime)
        }
        dismiss()
    }

    func probeHighBitrate(_ bitrate: Double, in presenter: UIViewController?, afterClose: Bool = false) {
        guard bitrate >= 50_000 else { return }
        let disposition = afterClose ? highBitrateOnClose : .check
        if case .skip = disposition { return }
        highBitrateOnClose = .skip
        probe(.highBitrate, in: presenter, showsOpenURL: true,
              url: "awdlTipLink".localized, urlButtonTitle: "Learn More".localized,
              afterClose: afterClose)
        activeBitrateTip = overlay
        if case let .resumeExpanded(unlockTime) = disposition {
            // Continuing the same card must neither restart nor bypass its countdown.
            overlay?.neverUnlockTime = unlockTime
            overlay?.onOpen?()
        }
    }

    func menuViewWillDisappear() {
        if overlay?.afterClose != true { dismiss() }
    }
    private(set) var dismissalRevision: UInt = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func probe(
        _ tip: Tip, in presenter: UIViewController?,
        showsOpenURL: Bool = false, url: String = "", urlButtonTitle: String = "",
        afterClose: Bool = false, onNever: (() -> Void)? = nil
    ) {
        dismiss()
        present(tip, in: presenter, showsOpenURL: showsOpenURL, url: url,
                urlButtonTitle: urlButtonTitle, afterClose: afterClose, onNever: onNever)
    }

    private func present(
        _ tip: Tip, in presenter: UIViewController?, showsOpenURL: Bool,
        url: String, urlButtonTitle: String, afterClose: Bool = false, onNever: (() -> Void)? = nil
    ) {
        let host = (presenter as? MainFrameViewController) ?? (presenter as? SettingsViewController)?.mainFrameViewController
        // The rear settings view is detached by the time the close animation finishes.
        let anchor = afterClose ? (presenter?.revealViewController()?.viewIfLoaded ?? host?.viewIfLoaded) : presenter?.viewIfLoaded
        guard !defaults.bool(forKey: tip.dismissalKey), let window = anchor?.window else { return }

        let view = TipOverlay(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.anchor = anchor
        view.afterClose = afterClose
        view.prefersHostButton = tip == .highBitrate
        view.reveal = presenter?.revealViewController()
        view.host = host
        overlay = view
        window.addSubview(view)

        // A replaced or dismissed presentation must never advance the token.
        let expand = { [weak self, weak view] in
            guard let self, let view, self.overlay === view,
                  let window = view.window, view.anchor?.window === window,
                  view.card.isHidden else { return }
            if !self.defaults.bool(forKey: tip.expandedKey) {
                view.neverUnlockTime = ProcessInfo.processInfo.systemUptime + 2
            }
            view.expand(message: tip.message)
            self.defaults.set(true, forKey: tip.expandedKey)
        }
        view.onOpen = expand
        view.never.addAction(UIAction { [weak self, weak view] _ in
            guard let self, let view, self.overlay === view, view.never.isEnabled else { return }
            self.defaults.set(true, forKey: tip.dismissalKey)
            self.finishCurrentTip()
            onNever?()
        }, for: .touchUpInside)
        let readLater = { [weak self, weak view] in
            guard let self, let view, self.overlay === view else { return }
            if self.capsuleQueue.first == tip { self.deferredCapsuleKeys.insert(tip.dismissalKey) }
            self.finishCurrentTip()
        }
        view.later.addAction(UIAction { _ in readLater() }, for: .touchUpInside)
        if showsOpenURL, !url.isEmpty, !urlButtonTitle.isEmpty {
            view.link.setTitle(urlButtonTitle, for: .normal)
            view.link.isHidden = false
            view.link.addAction(UIAction { [weak self, weak view] _ in
                guard let self, let view, self.overlay === view else { return }
                self.finishCurrentTip()
                PublicUtils.openUrl(url)
            }, for: .touchUpInside)
        }
        if let info = tip.capsuleInfo {
            if defaults.bool(forKey: tip.expandedKey) {
                view.showCapsule(named: info.capsuleTitle, expired: readLater)
            } else {
                expand()
            }
            return
        }
        // USB is itself the explicit help button, including in portrait.
        if tip == .wiredStreaming {
            expand()
            return
        }
        view.updatePlacement()
        if !view.isPortraitPhone && !defaults.bool(forKey: tip.expandedKey) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak view] in
                guard let view, !view.isPortraitPhone else { return }
                expand()
            }
        }
    }

    var hostTipButton: UIBarButtonItem? { overlay?.installedRightHostButton }

    func refreshPlacement() {
        overlay?.setNeedsLayout()
    }

    func dismiss() {
        dismissalRevision &+= 1
        capsuleQueue.removeAll()
        activeBitrateTip = nil
        activeUSBTip = nil
        overlay?.removeFromSuperview()
        overlay = nil
    }
}

extension StreamFrameViewController {
    @objc func dismissStreamWidgetTips(endingSession: Bool) {
        mainFrameViewcontroller?.settingsViewController?.tipDialog.dismissStreamTips(for: self, endingSession: endingSession)
    }
}

#if !os(tvOS)
extension MainFrameViewController {
    @objc var needsUSBTip: Bool { TipDialogCoordinator.needsUSBTip }

    @objc func dismissUSBTip() {
        settingsViewController?.tipDialog.dismissUSBTip()
    }

    @objc(showUSBTipWithDismissal:)
    func showUSBTip(onNever: @escaping () -> Void) {
        settingsViewController?.tipDialog.showUSBTip(in: self, onNever: onNever)
    }
}
#endif

final class CountdownCapsule: UIButton {
    static func show(in container: UIView, name: String, symbol: String,
                     onTap: (() -> Void)? = nil, expired: @escaping () -> Void) -> CountdownCapsule {
        let button = CountdownCapsule(type: .system)
        button.overrideUserInterfaceStyle = .light
        button.backgroundColor = .white
        button.tintColor = .systemBlue
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        button.layer.cornerRadius = 22
        button.layer.cornerCurve = .continuous
        button.layer.shadowOpacity = 0.2
        button.layer.shadowRadius = 6
        button.layer.shadowOffset = CGSize(width: 0, height: 2)
        button.accessibilityLabel = name
        button.isUserInteractionEnabled = onTap != nil
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        if let onTap {
            button.addAction(UIAction { _ in
                if ProcessInfo.processInfo.systemUptime < deadline { onTap() }
                else { expired() }
            }, for: .touchUpInside)
        }
        container.addSubview(button)
        button.translatesAutoresizingMaskIntoConstraints = false
        let safe = container.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: PublicUtils.isNonFoldableIPhone ? -12 : -30),
            button.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            button.heightAnchor.constraint(equalToConstant: 44)
        ])
        button.updateCapsule(name: name, deadline: deadline, expired: expired)
        return button
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: ceil(super.intrinsicContentSize.width) + 32, height: 44)
    }

    private func updateCapsule(name: String, deadline: TimeInterval, expired: @escaping () -> Void) {
        guard window != nil else { return }
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { expired(); return }
        let seconds = Int(ceil(remaining))
        // Commit the system button's title change without fading the whole label.
        UIView.performWithoutAnimation {
            self.setTitle("  \(name)   \(seconds)", for: .normal)
            self.layoutIfNeeded()
        }
        self.accessibilityValue = String(seconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + (remaining - Double(seconds - 1))) { [weak self] in
            self?.updateCapsule(name: name, deadline: deadline, expired: expired)
        }
    }
}

private final class TipOverlay: UIView {
    private struct TipMetrics {
        let messageFontSize: CGFloat
        let maxWidth: CGFloat
        let maxHeight: CGFloat
    }

    // Points. Height includes the action row and card padding.
    private let metrics = (PublicUtils.isNonFoldableIPhone)
        ? TipMetrics(messageFontSize: 13, maxWidth: 320, maxHeight: 400)
        : TipMetrics(messageFontSize: 15, maxWidth: 380, maxHeight: 520)

    weak var anchor: UIView?
    var afterClose = false
    var prefersHostButton = false
    var onOpen: (() -> Void)?
    private var capsule: UIButton?
    private var windowBar: UINavigationBar?
    private var windowButtonFrame = CGRect.zero
    let card = UIView()
    #if !os(tvOS)
    private let lightMaterial = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    #endif
    let never = UIButton(type: .system)
    var neverUnlockTime: TimeInterval = 0
    let later = UIButton(type: .system)
    let link = UIButton(type: .system)
    private var actions: [UIButton] { [never, later, link] }
    private let scroll = UIScrollView()
    private let label = UILabel()
    private weak var hostBar: UINavigationBar?
    private weak var hostItem: UINavigationItem?
    private weak var profilesButton: UIBarButtonItem?
    private let blankTitle = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var previousTitleView: UIView?

    weak var host: MainFrameViewController?
    weak var reveal: SWRevealViewController?
    private weak var buttonItem: UINavigationItem?
    private var installedOnLeft = false
    var installedRightHostButton: UIBarButtonItem? {
        guard !installedOnLeft, let hostItem, buttonItem === hostItem else { return nil }
        return tipButton
    }

    private lazy var tipButton: UIBarButtonItem = {
        let button = UIBarButtonItem(image: nil, style: .plain,
                                     target: self, action: #selector(openTip))
        button.accessibilityLabel = "Tips".localized
        button.tintColor = ThemeManager.appPrimaryColor
        #if !os(tvOS)
        if #available(iOS 26.0, *), PublicUtils.liquidGlassEnabled { button.sharesBackground = false }
        #endif
        return button
    }()

    private func styleButton(for item: UINavigationItem) {
        let glass = PublicUtils.liquidGlassEnabled
        let config: UIImage.SymbolConfiguration
        let insets: UIEdgeInsets
        if item === reveal?.dockedNavBar?.topItem { // Match More on the docked settings bar.
            config = .init(pointSize: glass ? 16 : 22, weight: .semibold)
            insets = glass ? .init(top: 0, left: 0, bottom: 0, right: 0.75)
                           : .init(top: 20, left: 0, bottom: 0, right: -10)
        } else { // Match Profiles on the host navigation bar.
            config = .init(pointSize: glass ? 16 : 18, weight: .semibold)
            insets = glass ? .init(top: 0, left: 0, bottom: 0, right: 0.55)
                           : .init(top: 10, left: 10, bottom: 0, right: 0)
        }
        let image = UIImage(systemName: "questionmark.message") ?? UIImage(systemName: "questionmark.bubble") ?? UIImage(systemName: "questionmark.app") ?? UIImage(systemName: "questionmark.square")
        tipButton.image = (image?.applyingSymbolConfiguration(config) ?? image)?.withRenderingMode(.alwaysTemplate)
        tipButton.imageInsets = insets
    }

    @objc private func openTip() {
        onOpen?()
    }

    var isPortraitPhone: Bool {
        #if os(tvOS)
        return false
        #else
        guard PublicUtils.isNonFoldableIPhone else { return false }
        let orientation: UIInterfaceOrientation
        if #available(iOS 26.0, *) {
            orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown
        } else {
            orientation = window?.windowScene?.interfaceOrientation ?? .unknown
        }
        return orientation == .unknown ? bounds.height > bounds.width : orientation.isPortrait
        #endif
    }

    func showCapsule(named name: String, expired: @escaping () -> Void) {
        capsule = CountdownCapsule.show(in: self, name: name, symbol: "questionmark.circle",
                                        onTap: { [weak self] in self?.onOpen?() }, expired: expired)
        capsule?.accessibilityLabel = name + " " + "Tips".localized
    }

    func updatePlacement() {
        let useSettingsBar = !afterClose && isPortraitPhone && !prefersHostButton
        if useSettingsBar {
            restoreHostTitle()
        } else if hostItem == nil, let host {
            attachToHost(host)
        }

        guard card.isHidden else {
            removeBarButton()
            return
        }
        if PublicUtils.isFoldableRAMCached {
            // Wait for the real host bar, including during the high-bitrate close transition.
            guard let hostItem, let profile = host?.profilesButton,
                  let index = hostItem.leftBarButtonItems?.firstIndex(where: { $0 === profile }) else {
                removeBarButton()
                return
            }
            installButton(on: hostItem, at: index + 1, onLeft: true)
        } else if prefersHostButton, let hostItem, hostBar?.window === window, hostBar?.isHidden == false {
            installButton(on: hostItem)
        } else if !afterClose && isPortraitPhone,
                  let item = reveal?.dockedNavBar?.topItem, let more = reveal?.moreButton,
                  let index = item.rightBarButtonItems?.firstIndex(where: { $0 === more }) {
            installButton(on: item, at: index + 1)
        } else if windowBar == nil {
            installWindowBar()
        }
    }

    private func installWindowBar() {
        let bar = UINavigationBar()
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.shadowColor = .clear
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        if #available(iOS 15.0, tvOS 15.0, *) {
            bar.compactScrollEdgeAppearance = appearance
        }
        let item = UINavigationItem()
        installButton(on: item)
        bar.setItems([item], animated: false)
        windowBar = bar
        addSubview(bar)
    }

    private func layoutWindowBar(_ bar: UINavigationBar, right: CGFloat, centerY: CGFloat) {
        let height = GenericUtils.hostViewNavigationBarHeight
        bar.frame = CGRect(x: right - 100, y: centerY - height / 2, width: 112, height: height)
        bar.layoutIfNeeded()
        // UIKit places the glyph differently on compact and Liquid Glass bars.
        let target = CGPoint(x: right - 22, y: centerY)
        let glyph = tipButton.image.flatMap { findIcon(in: bar, image: $0) }
        if let glyph, !glyph.bounds.isEmpty {
            let frame = glyph.convert(glyph.bounds, to: self)
            bar.frame = bar.frame.offsetBy(dx: target.x - frame.midX, dy: target.y - frame.midY)
        }
        windowButtonFrame = CGRect(x: target.x - 22, y: target.y - 22, width: 44, height: 44)
    }

    private func installButton(on item: UINavigationItem, at index: Int? = nil, onLeft: Bool = false) {
        if buttonItem !== item || installedOnLeft != onLeft {
            removeBarButton()
            styleButton(for: item)
        }
        var buttons = (onLeft ? item.leftBarButtonItems : item.rightBarButtonItems) ?? []
        guard !buttons.contains(where: { $0 === tipButton }) else { return }
        buttons.insert(tipButton, at: index ?? buttons.count)
        buttonItem = item
        installedOnLeft = onLeft
        if onLeft { item.leftBarButtonItems = buttons }
        else { item.rightBarButtonItems = buttons }
    }

    private func removeBarButton() {
        if let item = buttonItem {
            buttonItem = nil
            if installedOnLeft {
                item.leftBarButtonItems = item.leftBarButtonItems?.filter { $0 !== tipButton }
            } else {
                item.rightBarButtonItems = item.rightBarButtonItems?.filter { $0 !== tipButton }
            }
            installedOnLeft = false
        }
        windowBar?.removeFromSuperview()
        windowBar = nil
        windowButtonFrame = .zero
    }

    private func attachToHost(_ host: MainFrameViewController) {
        guard let bar = host.navigationController?.navigationBar,
              bar.window === window, !bar.isHidden,
              let item = bar.topItem, item === host.navigationItem else { return }
        hostBar = bar
        hostItem = item
        profilesButton = host.profilesButton
        // Discovery can keep updating the title while the tip is visible.
        previousTitleView = item.titleView
        item.titleView = blankTitle
        bar.layoutIfNeeded()
        setNeedsLayout()
    }

    private func restoreHostTitle() {
        if let item = hostItem, item.titleView === blankTitle {
            item.titleView = previousTitleView
        }
        previousTitleView = nil
        hostItem = nil
        hostBar = nil
        profilesButton = nil
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        if newSuperview == nil {
            removeBarButton()
            restoreHostTitle()
        }
        super.willMove(toSuperview: newSuperview)
    }

    private func findIcon(in view: UIView, image: UIImage) -> UIView? {
        guard !view.isHidden, view.alpha > 0 else { return nil }
        if (view as? UIImageView)?.image == image { return view }
        for child in view.subviews {
            if let match = findIcon(in: child, image: image) { return match }
        }
        return nil
    }

    private func profileCenterY() -> CGFloat? {
        guard let bar = hostBar, bar.window === window, !bar.isHidden else { return nil }
        // Standard bar items have no customView. Resolve the current UIKit view
        // again after rotation, when the bar may have rebuilt its buttons.
        if let button = profilesButton,
           let view = button.customView ?? button.image.flatMap({ findIcon(in: bar, image: $0) }),
           view.window === window, !view.bounds.isEmpty {
            return view.convert(view.bounds, to: self).midY
        }
        let anchor = blankTitle.window === window ? blankTitle : bar
        return anchor.convert(anchor.bounds, to: self).midY
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.isHidden = true
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        addSubview(card)
        card.layer.shadowOpacity = 0.18
        card.layer.shadowRadius = 10
        card.layer.shadowOffset = CGSize(width: 0, height: 3)
        card.layer.borderWidth = 0.5
        #if !os(tvOS)
        lightMaterial.isUserInteractionEnabled = false
        lightMaterial.clipsToBounds = true
        lightMaterial.layer.cornerRadius = card.layer.cornerRadius
        lightMaterial.layer.cornerCurve = card.layer.cornerCurve
        card.addSubview(lightMaterial)
        #endif
        updateCardAppearance()

        label.textColor = UIColor { traits in
            traits.userInterfaceStyle == .light ? .secondaryLabel : .label
        }

        label.numberOfLines = 0
        label.font = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: metrics.messageFontSize))
        label.adjustsFontForContentSizeCategory = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.addSubview(label)
        card.addSubview(scroll)

        never.setTitle("Don’t Show Again".localized, for: .normal)
        never.setTitleColor(.tertiaryLabel, for: .disabled)
        later.setTitle("Read Later".localized, for: .normal)
        link.isHidden = true
        link.titleLabel?.numberOfLines = 2
        link.titleLabel?.textAlignment = .center
        for button in actions {
            button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .regular)
            button.setTitleColor(.label, for: .normal)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.6
            button.backgroundColor = UIColor { traits in
                #if os(tvOS)
                return UIColor.label.resolvedColor(with: traits).withAlphaComponent(0.1)
                #else
                return traits.userInterfaceStyle == .light ? .tertiarySystemFill : UIColor.white.withAlphaComponent(0.1)
                #endif
            }
            button.layer.cornerRadius = 12
            card.addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // ThemeManager applies the app preference to the window, including Follow System.
    private func updateCardAppearance() {
        card.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
        #if os(tvOS)
        card.backgroundColor = ThemeManager.menuBackgroundColor
        #else
        lightMaterial.isHidden = traitCollection.userInterfaceStyle != .light
        card.backgroundColor = lightMaterial.isHidden ? .secondarySystemBackground : .clear
        #endif
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        updateCardAppearance()
    }

    private func updateNeverCountdown() {
        let remaining = neverUnlockTime - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else {
            never.isEnabled = true
            return
        }
        let seconds = Int(ceil(remaining))
        let title = never.title(for: .normal) ?? ""
        never.setTitle("\(title) (\(seconds))", for: .disabled)
        never.isEnabled = false
        let nextTick = remaining - Double(seconds - 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + nextTick) { [weak self] in
            guard let self, self.window != nil else { return }
            self.updateNeverCountdown()
        }
    }

    func expand(message: String) {
        capsule?.removeFromSuperview()
        capsule = nil
        updateNeverCountdown()
        label.text = message
        card.isHidden = false
        setNeedsLayout()
        layoutIfNeeded()
        UIAccessibility.post(notification: .layoutChanged, argument: label)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil else { return }
        let safe = bounds.inset(by: safeAreaInsets)
        let right = safe.maxX - 12
        if capsule != nil { return }
        updatePlacement()
        let centerY = profileCenterY() ?? (safe.minY + GenericUtils.hostViewNavigationBarHeight / 2)
        if let windowBar { layoutWindowBar(windowBar, right: right, centerY: centerY) }
        guard !card.isHidden else { return }

        // Keep the card beside the menu when space permits, including after rotation.
        let menuEdge = (afterClose ? nil : anchor).map { $0.convert($0.bounds, to: self).maxX } ?? safe.minX
        let available = right - menuEdge - 12
        let width = min(metrics.maxWidth, available >= 280 ? available : max(1, safe.width - 24))
        let top = max(safe.minY + 4, centerY - 22)
        let textWidth = max(1, width - 32)
        let height = ceil(label.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let maxHeight = min(metrics.maxHeight, safe.maxY - top - 12)
        let paddingAndActions: CGFloat = 84
        let visible = min(height, max(1, maxHeight - paddingAndActions))
        card.frame = CGRect(x: right - width, y: top, width: width, height: visible + paddingAndActions)
        #if !os(tvOS)
        lightMaterial.frame = card.bounds
        #endif
        scroll.frame = CGRect(x: 16, y: 16, width: textWidth, height: visible)
        label.frame = CGRect(x: 0, y: 0, width: textWidth, height: height)
        scroll.contentSize = label.bounds.size
        scroll.isScrollEnabled = height > visible
        let buttons = actions.filter { !$0.isHidden }
        let count = CGFloat(buttons.count)
        let buttonWidth = (width - 24 - 8 * (count - 1)) / count
        for (index, button) in buttons.enumerated() {
            let x = 12 + CGFloat(index) * (buttonWidth + 8)
            button.frame = CGRect(x: x, y: visible + 28, width: buttonWidth, height: 44)
        }
    }

    // Only the transparent area outside the card and icon passes touches through.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if windowBar != nil && !windowButtonFrame.contains(point) { return nil }
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
