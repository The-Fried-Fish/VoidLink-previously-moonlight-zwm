//
//  PublicUtils.swift
//  VoidLink
//
//  Created by True砖家 on 2026/2/26.
//  Copyright © 2026 True砖家@Bilibili. All rights reserved.
//


import Foundation
import Darwin
import ObjectiveC
import UIKit
import AVFoundation
import GameController
import VideoToolbox
import StoreKit

@objc public class PublicUtils: NSObject {
    // MARK: - App purchase information

    /// Returns the verified original production App Store purchase date, independently of add-ons.
    /// nil means unknown (including sandbox dates). Completion always runs on the main thread.
    @objc public static func fetchOriginalAppPurchaseDate(completion: @escaping (Date?) -> Void) {
        guard #available(iOS 16.0, tvOS 16.0, *) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        Task {
            let purchaseDate: Date?
            do {
                switch try await AppTransaction.shared {
                case .verified(let transaction):
                    // Sandbox dates are synthetic and cannot establish the user's real purchase time.
                    purchaseDate = transaction.environment == .production ? transaction.originalPurchaseDate : nil
                case .unverified:
                    purchaseDate = nil
                }
            } catch {
                purchaseDate = nil
            }
            await MainActor.run { completion(purchaseDate) }
        }
    }

    /// Returns the system hardware identifier without a model-name lookup.
    @objc public static let hardwareModelName: String = {
        let identifier: String
        #if targetEnvironment(simulator)
        identifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "Simulator"
        #else
        var info = utsname()
        guard uname(&info) == 0 else { return UIDevice.current.model }
        identifier = withUnsafeBytes(of: info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        #endif
        return identifier
    }()

    
    @objc public static let isProductionBuild: Bool = {
        return ["com.voidlink.iOS"
            , "com.voidlinkextreme.iOS"
            , "com.voidlink.tf.debug10.iOS"
        ].contains(Bundle.main.bundleIdentifier)
    }()

    /// True when running in an Apple platform simulator.
    @objc public static let isSimulator: Bool = {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }()

    /// True when this build runs on Apple TV (tvOS), rather than iOS/iPadOS.
    @objc public static let isTVOS: Bool = {
        #if os(tvOS)
        return true
        #else
        return false
        #endif
    }()
    @objc public static let tvOS26Aavailable: Bool = {
        if !PublicUtils.isTVOS {
            return false
        }
        if #available(tvOS 26.0, *) {
            return true
        }
        else {
            return false
        }
    }()

    @objc public static var isIPhone: Bool = {
        return UIDevice.current.userInterfaceIdiom == .phone
    }()

    @objc public static var isIPad: Bool = {
        return UIDevice.current.userInterfaceIdiom == .pad
    }()

    private static let isKnownFoldablePhone: Bool = {
        let pool: Set<String> = ["iPhone19,4"]
        return pool.contains(hardwareModelName)
    }()
    
    @objc public static let isFoldableIPhoneUserDefaultsKey = "isFoldableIPhone"

    /// Do not register a default for this key: nil means detection is still needed.
    @MainActor private static var cachedFoldableIPhone: Bool? {
        UserDefaults.standard.object(forKey: isFoldableIPhoneUserDefaultsKey) as? Bool
    }

    /// Loaded from persistent storage, or detected before the main interface is built.
    /// Read on the main thread. Hardware capability remains cached as poses change.
    @MainActor @objc public private(set) static var isFoldableIPhone: Bool = {
        return cachedFoldableIPhone ?? false
    }()

    @MainActor @objc public static var isNonFoldableIPhone: Bool {
        isIPhone && !isFoldableRAMCached
    }
    
    private static let foldableRAMCacheLock = NSLock()
    private static var foldableRAMCacheValue: Bool?

    /// Resolve once on the main actor; subsequent callers only read memory.
    @objc public static var isFoldableRAMCached: Bool {
        if isKnownFoldablePhone {return true}
        
        foldableRAMCacheLock.lock()
        let cached = foldableRAMCacheValue
        foldableRAMCacheLock.unlock()
        if let cached { return cached }

        if Thread.isMainThread {
            return MainActor.assumeIsolated { initializeFoldableRAMCache() }
        }
        // Do not hold the cache lock while waiting for the main queue. This is
        // a computed getter so Swift's static-let initialization lock cannot
        // deadlock a simultaneous first read on the main thread.
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { initializeFoldableRAMCache() }
        }
    }

    @MainActor private static func initializeFoldableRAMCache() -> Bool {
        foldableRAMCacheLock.lock()
        defer { foldableRAMCacheLock.unlock() }
        if let cached = foldableRAMCacheValue { return cached }
        let result: Bool
        if #available(iOS 27.0, *) {
            result = isFoldableIPhone
        } else {
            result = false
        }
        foldableRAMCacheValue = result
        return result
    }
    
    /// Mirrors UIKit's hinge states without requiring availability checks at readers.
    @objc(VLHingeStatus) public enum HingeStatus: Int {
        case unknown = 0
        case closed = 1
        case partiallyOpen = 2
        case fullyOpen = 3
    }

    /// Updated on the main thread before hingeStatusDidChangeNotification is posted.
    @MainActor @objc public private(set) static var hingeStatus: HingeStatus = .unknown
    @objc public static let hingeStatusDidChangeNotification = Notification.Name("VoidLinkHingeStatusDidChange")
    @objc public static let windowGeometryDidChangeNotification = Notification.Name("VoidLinkWindowGeometryDidChange")

    @MainActor private static var foldableIPhoneDetectionStarted = false
    @MainActor private static var foldableIPhoneDetectionFinished = cachedFoldableIPhone != nil
    @MainActor private static var foldableIPhoneDetectionCallbacks: [() -> Void] = []
    @MainActor private static var hingeInteractionAssociationKey: UInt8 = 0
    @MainActor private static var foldableIPhoneDetectionTimeout: DispatchWorkItem?

    /// Call once from window setup, before constructing any business UI.
    /// UIKit needs a visible window to report its initial hinge state. While
    /// waiting, show the same background as the launch screen without blocking
    /// the main thread. A stored true or false bypasses this startup wait entirely.
    @MainActor @objc(prepareFoldableIPhoneDetectionInWindow:completion:)
    public static func prepareFoldableIPhoneDetection(in window: UIWindow, completion: @escaping () -> Void) {
        NSLog("[Hinge] startup: finished=\(foldableIPhoneDetectionFinished), stored=\(String(describing: cachedFoldableIPhone)), idiom=\(UIDevice.current.userInterfaceIdiom.rawValue), window=\(ObjectIdentifier(window))")
        if foldableIPhoneDetectionFinished {
            _ = initializeFoldableRAMCache()
            completion()
            // Foldable devices still observe live poses without gating startup.
            if isFoldableRAMCached { installHingeStatusObservation(in: window) }
            return
        }
        foldableIPhoneDetectionCallbacks.append(completion)
        guard !foldableIPhoneDetectionStarted else { return }
        foldableIPhoneDetectionStarted = true
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.1, *), UIDevice.current.userInterfaceIdiom == .phone {
            let launchController = UIViewController()
            launchController.view.backgroundColor = .systemBackground
            window.rootViewController = launchController
            let timeout = DispatchWorkItem {
                // Cache the timeout fallback so ordinary iPhones only wait once.
                NSLog("Foldable iPhone detection timed out; caching false")
                finishFoldableIPhoneDetection(false)
            }
            foldableIPhoneDetectionTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: timeout)
            window.makeKeyAndVisible()
            installHingeStatusObservation(in: window)
            return
        }
        #endif
        #if compiler(>=6.4)
        finishFoldableIPhoneDetection(false)
        #else
        // Xcode 26.6 lacks the hinge API; do not persist a hardware conclusion.
        finishFoldableIPhoneDetection(nil)
        #endif
    }

    /// Streaming may use a different window from the startup UI. Hardware-known
    /// foldables must also observe poses when an older persisted detection says false.
    @MainActor @objc(ensureHingeStatusObservationInWindow:)
    public static func ensureHingeStatusObservation(in window: UIWindow) {
        guard isIPhone, isFoldableRAMCached else {
            NSLog("[Hinge] ensure skipped: phone=\(isIPhone), foldableRAM=\(isFoldableRAMCached)")
            return
        }
        NSLog("[Hinge] ensure requested: window=\(ObjectIdentifier(window)), cachedStatus=\(hingeStatus)")
        installHingeStatusObservation(in: window)
    }

    /// Each application window owns its listener for its entire lifetime.
    @MainActor private static func installHingeStatusObservation(in window: UIWindow) {
        NSLog("[Hinge] install requested: window=\(ObjectIdentifier(window)), role=\(String(describing: window.windowScene?.session.role.rawValue)), hidden=\(window.isHidden), bounds=\(window.bounds)")
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.1, *), UIDevice.current.userInterfaceIdiom == .phone {
            guard window.windowScene?.session.role == .windowApplication else {
                NSLog("[Hinge] install skipped: not an application window")
                return
            }
            guard objc_getAssociatedObject(window, &hingeInteractionAssociationKey) == nil else {
                NSLog("[Hinge] install skipped: listener already exists; status=\(hingeStatus)")
                return
            }
            let interaction = UIHingeInteraction { interaction, update in
                guard let window = interaction.view as? UIWindow else {
                    NSLog("[Hinge] callback ignored: interaction has no UIWindow")
                    return
                }
                NSLog("[Hinge] callback: window=\(ObjectIdentifier(window)), scene=\(window.windowScene != nil), hidden=\(window.isHidden), hingePresent=\(update.hinge != nil)")
                guard window.windowScene != nil, !window.isHidden else {
                    NSLog("[Hinge] callback ignored: detached or hidden window")
                    return
                }
                guard let hinge = update.hinge else {
                    NSLog("[Hinge] no hinge in update; keeping status=\(hingeStatus), detectionFinished=\(foldableIPhoneDetectionFinished)")
                    // Losing a hinge hierarchy is not a change in the physical pose.
                    // Keep the last known status after startup has completed.
                    if !foldableIPhoneDetectionFinished {
                        finishFoldableIPhoneDetection(false)
                    }
                    return
                }
                let nextStatus = HingeStatus(rawValue: hinge.status.rawValue) ?? .unknown
                let didChange = hingeStatus != nextStatus
                NSLog("[Hinge] sample: raw=\(hinge.status.rawValue), previous=\(hingeStatus), next=\(nextStatus), angle=\(hinge.angle), changed=\(didChange)")
                hingeStatus = nextStatus
                finishFoldableIPhoneDetection(true)
                // Angle updates within the same state do not require UI rebuilds.
                if didChange {
                    NSLog("[Hinge] posting pose notification: window=\(ObjectIdentifier(window)), status=\(hingeStatus)")
                    NotificationCenter.default.post(name: hingeStatusDidChangeNotification, object: window)
                }
            }
            objc_setAssociatedObject(window, &hingeInteractionAssociationKey, interaction, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            window.addInteraction(interaction)
            NSLog("[Hinge] listener added: window=\(ObjectIdentifier(window)), attached=\(interaction.view === window)")
        } else {
            NSLog("[Hinge] install skipped: requires iOS 27.1 and phone idiom; os=\(UIDevice.current.systemVersion), idiom=\(UIDevice.current.userInterfaceIdiom.rawValue)")
        }
        #else
        NSLog("[Hinge] install unavailable: hinge API excluded by compiler/platform")
        #endif
    }

    @MainActor private static func finishFoldableIPhoneDetection(_ result: Bool?) {
        // A late positive sample after a timeout is still a confirmed capability.
        if let result {
            isFoldableIPhone = result
            if cachedFoldableIPhone != result {
                UserDefaults.standard.set(result, forKey: isFoldableIPhoneUserDefaultsKey)
            }
        }
        guard !foldableIPhoneDetectionFinished else { return }
        foldableIPhoneDetectionFinished = true
        foldableIPhoneDetectionTimeout?.cancel()
        foldableIPhoneDetectionTimeout = nil
        _ = initializeFoldableRAMCache()
        let callbacks = foldableIPhoneDetectionCallbacks
        foldableIPhoneDetectionCallbacks.removeAll()
        callbacks.forEach { $0() }
    }

    /// Query after layout: compact size classes alone do not imply a short bar.
    @objc(isCompactNavigationBar:)
    public static func isCompactNavigationBar(_ navigationBar: UINavigationBar?) -> Bool {
        guard isIPhone, let navigationBar else { return false }
        let height = navigationBar.bounds.height
        return height > 0 && height < 43
    }
    
    @objc public static var isRunningOnMacAsiPadApp: Bool = {
        if #available(iOS 14.0, *) {
            return ProcessInfo.processInfo.isiOSAppOnMac
        }
        return false
    }()

    @objc(setControllerUserInteractionEnabled:inViewController:)
    public static func setControllerUserInteractionEnabled(_ enabled: Bool, in viewController: UIViewController?) {
        var enabled = enabled
        enabled = enabled && PublicUtils.isTVOS
        guard let rootViewController = viewController?.viewIfLoaded?.window?.rootViewController as? GCEventViewController else {
            return
        }

        var pendingViewControllers: [UIViewController] = [viewController!, rootViewController]
        var visitedViewControllers = Set<ObjectIdentifier>()
        while let currentViewController = pendingViewControllers.popLast() {
            guard visitedViewControllers.insert(ObjectIdentifier(currentViewController)).inserted else {
                continue
            }
            if let controllerViewController = currentViewController as? GCEventViewController {
                controllerViewController.controllerUserInteractionEnabled = enabled
            }
            if let parentViewController = currentViewController.parent {
                pendingViewControllers.append(parentViewController)
            }
            if let presentingViewController = currentViewController.presentingViewController {
                pendingViewControllers.append(presentingViewController)
            }
        }
        if enabled {
            rootViewController.setNeedsFocusUpdate()
            rootViewController.updateFocusIfNeeded()
        }
        ControllerNavigator.shouldBlockAppControllerNavigator = enabled
    }
    
    @objc public static let iOS26Available: Bool = {
        if #available(iOS 26.0, tvOS 26.0, *) {
            return true
        } else {
            return false
        }
    }()
        
    @objc public static let liquidGlassEnabled: Bool = {
        if #available(iOS 26.0, tvOS 26.0, *) {
            let useLegacyUI = Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool
            return useLegacyUI != true
        } else {
            return false
        }
    }()
    
    @objc public static var iOS27_2Available: Bool = {
        if #available(iOS 27.2, *) {return true}
        else {return false}
    }()
    
    @objc public static var iOS27_1Available: Bool = {
        if #available(iOS 27.1, *) {return true}
        else {return false}
    }()
    
    @objc public static var iOS18Available: Bool = {
        if #available(iOS 18.0, tvOS 18.0, *) {return true}
        else {return false}
    }()
    
    @objc public static var iOS17_5Available: Bool = {
        if #available(iOS 17.5, *) {return true}
        else {return false}
    }()
    
    @objc public static var isZhHans: Bool = {
        if Locale.preferredLanguages.first!.hasPrefix("zh-Hans") { return true }
        else { return false }
    }()
        
    @objc public static var sessionStartTimestamp: TimeInterval = 0
    
    @objc public static var touchSectionAvailable: Bool = {
        return !isTVOS
    }()
    
    @objc public static var pencilSectionAvailable: Bool = {
        let availableIds = ["com.voidlink.iOS", "com.voidlinkextreme.iOS", "com.voidlink.tf.debug10.iOS"]
        return availableIds.contains(Bundle.main.bundleIdentifier ?? "") && isIPad
    }()
    
    @objc public static let isGUIWidgetPickerAvailable: Bool = {
        if #available(iOS 13.0, tvOS 13.0, *) {
            return true
        } else {
            return false
        }
    }()
    
    @objc public static let isIAPAddonAvailable: Bool = {
        let availableBundleIds = ["com.voidlink.iOS", "com.voidlinkextreme.iOS", "com.voidlink.tf.debug10.iOS"]
        return availableBundleIds.contains(Bundle.main.bundleIdentifier ?? "")
    }()
    
    @objc public static var appDidEnterBackground: Bool = false
    
    @objc public static func isLandscape() -> Bool {
#if os(tvOS)
        return true
#else
        if #available(iOS 13.0, *) {
            guard let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive })
            else {return false}
            return windowScene.interfaceOrientation.isLandscape
        }
        else {return PublicUtils.screenWidth > PublicUtils.screenHeight}
#endif
    }
    
    @objc public static func disconnectSymbol() -> String {
        if #available(iOS 18.0, tvOS 18.0, *) {
            return "personalhotspot.slash"
        }
        else if #available(iOS 14.0, tvOS 14.0, *) {
            return "rectangle.slash"
        }
        else {
            return "nosign"
        }
    }

    @objc public static func installTextFieldControllerUserInteractionTracking() {
#if os(tvOS)
        UITextField.installControllerUserInteractionTracking()
#endif
    }
    
    @objc public static func controllerMouseSymbol() -> String {
        if #available(iOS 17.0, tvOS 17.0, *) {
            return "pointer.arrow.ipad"
        }
        else if #available(iOS 16.0, tvOS 16.0, *) {
            return "pointer.arrow.ipad"
        }
        else {
            return "paperplane"
        }
    }
    
    @objc public static func disableControllerMouseSymbol() -> String {
        if #available(iOS 17.0, tvOS 17.0, *) {
            return "pointer.arrow.slash.square"
        }
        else if #available(iOS 16.0, tvOS 16.0, *) {
            return "pointer.arrow"
        }
        else {
            return "paperplane"
        }
    }
    
    @objc public static func quitSymbol() -> String {
        if #available(iOS 14.0, tvOS 14.0, *) {
            return "pip.exit"
        }
        else {
            return "arrow.left.square"
        }
    }

    @objc public static func disconnectSymbolSize() -> CGFloat {
        if #available(iOS 26.0, tvOS 26.0, *) {
            return 15
        }
        if #available(iOS 18.0, tvOS 18.0, *) {
            return 19
        }
        else if #available(iOS 14.0, tvOS 14.0, *) {return 17.5}
        else {return 20.7}
    }
    
    @objc public static func disconnectSymbolWeight() -> Int {
        if #available(iOS 26.0, tvOS 26.0, *) {
            return UIImage.SymbolWeight.bold.rawValue
        }
        if #available(iOS 18.0, tvOS 18.0, *) {
            return UIImage.SymbolWeight.semibold.rawValue
        }
        else if #available(iOS 13.0, tvOS 13.0, *) {return UIImage.SymbolWeight.semibold.rawValue}
        else {return 666}
    }

    
    @objc public static func toCGFloat(_ str: String) -> CGFloat {
        return CGFloat(Double(str) ?? 0)
    }
        
    @objc public static func viewIsLandscape(_ view: UIView?) -> Bool {
        guard let view else {return false}
        return view.bounds.width > view.bounds.height
    }
    
    private static let currentScreenLock = NSLock()
    private static var publishedCurrentScreen: UIScreen?

    private static func publishCurrentScreen(_ screen: UIScreen) {
        currentScreenLock.lock()
        publishedCurrentScreen = screen
        currentScreenLock.unlock()
    }

    /// The local application screen, independent of external display scenes.
    /// UI readers resolve it live. Worker threads read the last published screen
    /// without traversing UIKit scenes or synchronously waiting for the main queue.
    @objc public static var currentScreen: UIScreen {
        if Thread.isMainThread, #available(iOS 13.0, tvOS 13.0, *) {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .filter { $0.session.role == .windowApplication && $0.activationState != .unattached }
            let active = scenes.filter { $0.activationState == .foregroundActive }
            let scene = active.first { $0.windows.contains { $0.isKeyWindow } }
                ?? active.first
                ?? scenes.first { $0.activationState == .foregroundInactive }
            if let screen = scene?.screen {
                publishCurrentScreen(screen)
                return screen
            }
        }
        currentScreenLock.lock()
        let screen = publishedCurrentScreen
        currentScreenLock.unlock()
        // Only startup and pre-scene systems need this legacy fallback.
        return screen ?? UIScreen.main
    }

    @objc(refreshCurrentScreenForWindow:)
    public static func refreshCurrentScreen(for window: UIWindow?) {
        guard Thread.isMainThread, let window else { return }
        if #available(iOS 13.0, tvOS 13.0, *) {
            guard let scene = window.windowScene, scene.session.role == .windowApplication else { return }
            publishCurrentScreen(scene.screen)
        } else {
            publishCurrentScreen(window.screen)
        }
        // In a multi-window app, a geometry callback from an inactive window
        // must not displace the foreground key scene's default screen.
        _ = currentScreen
    }

    @objc(changeDefaultSettingsForView:)
    public static func changeDefaultSettings(for view: UIView?) {
        guard GenericUtils.needUpdateDefaultSettings() else {
            NSLog("[Settings startup] changeDefaultSettings skipped by upgrade marker")
            return
        }
        let dataManager = DataManager()
        let settings = dataManager.retrieveSettings()!
        let codec: TemporarySettingsCodecPreference =
            VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) ? .hevc : .h264
        let maximumFPS = UIScreen.main.maximumFramesPerSecond

        settings.preferredCodec = Int32(codec.rawValue)
        settings.sdrPerformanceWorkaround = true
        settings.framePacingMode = NSNumber(value: FramePacingMode.queue.rawValue)
        
        /*
        if UIDevice.current.userInterfaceIdiom == .phone {
            settings.asyncFrameDequeue = false
            settings.touchMoveEventInterval = 0
        } else if maximumFPS > 110 || maximumFPS < 65 {
            settings.asyncFrameDequeue = false
        } */
        
        settings.asyncFrameDequeue = true

        if maximumFPS > 110 {
            settings.framerate = 120
        } else if maximumFPS < 65 {
            settings.framerate = 60
        }

        settings.onscreenControls = NSNumber(value: OnScreenControlsLevel.custom.rawValue)
        settings.pencilTickIntervalUs = 1750
        settings.pencilTipOffsetX = 0
        settings.pencilTipOffsetY = 0
        settings.oscLayoutToolFingers = 99
        settings.keyboardToggleFingers = 99
        dataManager.saveDataSynchronously()
    }

    @objc public static func updatePartialSettings() {
        guard GenericUtils.needUpdatePartialSettings() else { return }
        let dataManager = DataManager()
        let settings = dataManager.retrieveSettings()!
        settings.touchMoveEventInterval = 0
        settings.localMousePointerMode = 0

        settings.controllerMouseStick = NSNumber(value: ControllerElement.rightStick.rawValue)
        settings.controllerMouseLeftButton = NSNumber(value: ControllerElement.dpadRight.rawValue)
        settings.controllerMouseRightButton = NSNumber(value: ControllerElement.dpadUp.rawValue)
        settings.controllerMouseExpo = 1.8
        settings.controllerMousePointerVelocity = 15.0

        // settings.asyncFrameDequeue = isTVOS || refreshRate > 100.0
        settings.asyncFrameDequeue = true
        if #unavailable(iOS 14.0, tvOS 14.0) {
            settings.appTheme = NSNumber(value: UIUserInterfaceStyle.dark.rawValue)
        }
        dataManager.saveDataSynchronously()
    }
    
    @objc public static func updateSpecificSetting() {
        guard GenericUtils.needUpdateSpecificSetting() else { return }
        let dataManager = DataManager()
        let settings = dataManager.retrieveSettings()!
        settings.asyncFrameDequeue = true
        dataManager.saveDataSynchronously()
    }

    /// Prefer the caller's window, including an explicitly external render view.
    @objc(screenForView:)
    public static func screen(for view: UIView?) -> UIScreen {
        if Thread.isMainThread, let window = view?.window {
            if #available(iOS 13.0, tvOS 13.0, *), let scene = window.windowScene {
                return scene.screen
            }
            return window.screen
        }
        return currentScreen
    }

    @objc public static var externalScreen: UIScreen? {
        guard Thread.isMainThread else { return nil }
        if #available(iOS 13.0, tvOS 13.0, *) {
            return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { scene in
                    guard scene.activationState != .unattached else { return false }
                    if #available(iOS 16.0, tvOS 16.0, *), scene.session.role == .windowExternalDisplayNonInteractive {
                        return true
                    }
                    return scene.session.role == .windowExternalDisplay
                }?.screen
        }
        return UIScreen.screens.first { $0 !== currentScreen }
    }

    @objc public static var screenWidth: CGFloat {
        return currentScreen.bounds.width
    }

    @objc public static var screenHeight: CGFloat {
        return currentScreen.bounds.height
    }

    @objc public static var refreshRate: CGFloat {
        return CGFloat(currentScreen.maximumFramesPerSecond)
    }

    @objc(parentViewControllerForView:)
    static func parentViewController(for view: UIView?) -> UIViewController? {
        var responder: UIResponder? = view
        while let currentResponder = responder {
            if let viewController = currentResponder as? UIViewController {
                return viewController
            }
            responder = currentResponder.next
        }
        return nil
    }

    @objc public static func rootViewController() -> UIViewController? {
        if #available(iOS 13.0, *) {
            return UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }?
                .windows
                .first { $0.isKeyWindow }?
                .rootViewController
        } else {
            return UIApplication.shared.keyWindow?.rootViewController
        }
    }

    @objc public static func topViewController() -> UIViewController? {
        return topViewController(from: rootViewController())
    }

    private static func topViewController(from rootViewController: UIViewController?) -> UIViewController? {
        if let navigationController = rootViewController as? UINavigationController {
            return topViewController(from: navigationController.visibleViewController)
        }

        if let tabBarController = rootViewController as? UITabBarController {
            return topViewController(from: tabBarController.selectedViewController)
        }

        if let splitViewController = rootViewController as? UISplitViewController,
           let lastViewController = splitViewController.viewControllers.last {
            return topViewController(from: lastViewController)
        }

        if let presentedViewController = rootViewController?.presentedViewController {
            return topViewController(from: presentedViewController)
        }

        return rootViewController
    }
    
    @objc public static func hasNoPresentedVC(_ vc: UIViewController) -> Bool {
        let hasNoPresentedVC = vc.presentedViewController == nil && vc.view.window != nil
        return hasNoPresentedVC
    }
    
    #if os(iOS)
    @objc(getCurrentOrientationForWindow:)
    public static func getCurrentOrientation(for window: UIWindow?) -> UIInterfaceOrientationMask {
        let size = window?.bounds.size ?? .zero
        return size.width > size.height ? .landscape : [.portrait, .portraitUpsideDown]
    }
    #endif

    public static func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    @objc public static func controllerMouseExpoMappedOffset(_ offset: CGFloat, expo: CGFloat) -> CGFloat {
        guard offset != 0 else { return 0 }
        let magnitude = pow(abs(offset), expo)
        return offset > 0 ? magnitude : -magnitude
    }

    @objc public static func controllerMouseVelocity(pointerVelocity: CGFloat, frameRate: CGFloat) -> CGFloat {
        guard frameRate > 0 else { return pointerVelocity }
        return pointerVelocity * 60 / frameRate
    }

    @objc public static func controllerMouseMoveVector(stickX: CGFloat, stickY: CGFloat, velocity: CGFloat, expo: CGFloat) -> CGVector {
        let hypot = hypot(stickX, stickY)
        guard hypot > 0 else {return CGVector(dx: 0, dy: 0)}
        let targetHypot = controllerMouseExpoMappedOffset(hypot, expo: expo)
        let targetX = targetHypot * (stickX/hypot)
        let targetY = targetHypot * (stickY/hypot)
        return CGVector(
            dx: targetX * velocity,
            dy: -targetY * velocity
        )
    }

    @objc public static func controllerMouseScrollVector(stickX: CGFloat, stickY: CGFloat, multiplier: CGFloat) -> CGVector {
        return CGVector(dx: multiplier * stickX, dy: multiplier * stickY)
    }
        
    @objc(openUrl:)
    static func openUrl(_ urlString: String) {
        guard let url = URL(string: urlString),
              UIApplication.shared.canOpenURL(url) else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    // MARK: - Resolution

    /// Pixel size for a view/window size, preserving the active orientation.
    static func nativeResolution(for pointSize: CGSize, on screen: UIScreen) -> CGSize {
        if pointSize == screen.bounds.size {
            let nativeSize = screen.nativeBounds.size
            if (pointSize.width > pointSize.height) != (nativeSize.width > nativeSize.height) {
                return CGSize(width: nativeSize.height, height: nativeSize.width)
            }
            return nativeSize
        }
        return CGSize(width: pointSize.width * screen.nativeScale, height: pointSize.height * screen.nativeScale)
    }

    static func nativeSafeAreaResolution(for window: UIWindow) -> CGSize {
        let size = nativeResolution(for: window.bounds.size, on: window.screen)
        let insets = window.safeAreaInsets
        return CGSize(
            width: size.width - (insets.left + insets.right) * window.screen.nativeScale,
            height: size.height
        )
    }

    static func windowResolution(for window: UIWindow?) -> CMVideoDimensions {
        let screen = window?.screen ?? currentScreen
        let size = nativeResolution(for: window?.bounds.size ?? screen.bounds.size, on: screen)
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              size.width <= CGFloat(Int32.max), size.height <= CGFloat(Int32.max) else {
            return CMVideoDimensions(width: 0, height: 0)
        }
        return videoDimensions(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    /// Shared positive Int32 validation and optional pixel alignment.
    static func videoDimensions(width: Int, height: Int, alignment: Int = 1) -> CMVideoDimensions {
        guard width > 0, height > 0,
              width <= Int(Int32.max), height <= Int(Int32.max), alignment > 0 else {
            return CMVideoDimensions(width: 0, height: 0)
        }
        let alignedWidth = width / alignment * alignment
        let alignedHeight = height / alignment * alignment
        guard alignedWidth > 0, alignedHeight > 0 else {
            return CMVideoDimensions(width: 0, height: 0)
        }
        return CMVideoDimensions(width: Int32(alignedWidth), height: Int32(alignedHeight))
    }

    /// Matches the stream scale slider's four-pixel alignment, with independent axis limits.
    static func customVideoDimensions(width: Double, height: Double) -> CMVideoDimensions {
        guard width.isFinite, height.isFinite else { return CMVideoDimensions(width: 0, height: 0) }
        return videoDimensions(
            width: Int(min(3840, max(256, width)).rounded()),
            height: Int(min(3840, max(256, height)).rounded()),
            alignment: 4
        )
    }

    static func scaledCustomVideoDimensions(from basis: CMVideoDimensions, width: Double) -> CMVideoDimensions {
        guard basis.width > 0, basis.height > 0, width.isFinite else {
            return CMVideoDimensions(width: 0, height: 0)
        }
        let ratio = Double(basis.height) / Double(basis.width)
        let lowerWidth = max(256, 256 / ratio)
        let upperWidth = min(3840, 3840 / ratio)
        let boundedWidth = min(upperWidth, max(lowerWidth, width))
        return customVideoDimensions(width: boundedWidth, height: boundedWidth * ratio)
    }

    /// Decodes the persisted numeric resolution entries.
    @objc(customResolutionsFromData:)
    static func customResolutions(from data: Data?) -> [HostCustomResolution] {
        guard let data,
              let values = try? JSONDecoder().decode([HostCustomResolution].self, from: data),
              values.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return [] }
        return values
    }

    // MARK: - Runtime State

    @objc static var onScreenRuntimeStats: String = ""
    
    @objc static var tvOSSoftkeyboardBeingEnteredByController: Bool = false
    @objc static var tvOSSoftkeyboardIsWorking: Bool = false
    // @objc static var controllerMovedFocusOnTvOSSoftKeyboard:Bool = false
}

#if os(tvOS)
private var textFieldControllerUserInteractionTrackingKey: UInt8 = 0
private var willEndStreamTextSession:Bool = false
private var willSendEnterToHost:Bool = false

private extension UITextField {
    
    static func installControllerUserInteractionTracking() {
        _ = controllerUserInteractionTrackingInstalled
    }

    static let controllerUserInteractionTrackingInstalled: Void = {
        guard let originalMethod = class_getInstanceMethod(
            UITextField.self,
            #selector(UIView.didMoveToWindow)
        ), let swizzledMethod = class_getInstanceMethod(
            UITextField.self,
            #selector(UITextField.vl_publicUtilsDidMoveToWindow)
        ) else {
            return
        }

        let originalSelector = #selector(UIView.didMoveToWindow)
        let swizzledSelector = #selector(UITextField.vl_publicUtilsDidMoveToWindow)
        if class_addMethod(
            UITextField.self,
            originalSelector,
            method_getImplementation(swizzledMethod),
            method_getTypeEncoding(swizzledMethod)
        ) {
            class_replaceMethod(
                UITextField.self,
                swizzledSelector,
                method_getImplementation(originalMethod),
                method_getTypeEncoding(originalMethod)
            )
        } else {
            method_exchangeImplementations(originalMethod, swizzledMethod)
        }
    }()

    @objc func vl_publicUtilsDidMoveToWindow() {
        vl_publicUtilsDidMoveToWindow()
        guard window != nil,
              objc_getAssociatedObject(self, &textFieldControllerUserInteractionTrackingKey) == nil else {
            return
        }

        objc_setAssociatedObject(self, &textFieldControllerUserInteractionTrackingKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        addTarget(self, action: #selector(UITextField.vl_publicUtilsEditingDidBegin), for: .editingDidBegin)
        addTarget(self, action: #selector(UITextField.vl_publicUtilsEditingDidEnd), for: .editingDidEnd)
    }
    
    private func getNavigationElements() -> [ControllerNavigationElement] {
        var elements: [ControllerNavigationElement] = []
        elements.append(ControllerNavigationElement(control: ControllerNavigator.radialMenuButtonPosition == .left ? .rightStick : .leftStick, action: "focusNavigation"))
        elements.append(ControllerNavigationElement(control: ControllerNavigator.radialMenuButtonPosition == .left ? .dpadRight : .a, action: "execute"))
        elements.append(ControllerNavigationElement(control:ControllerNavigator.radialMenuButtonPosition == .left ? .dpadUp : .rightTrigger, action: "holdToEndWithEnter"))
        return elements
    }

    @objc func vl_publicUtilsEditingDidBegin() {
        PublicUtils.tvOSSoftkeyboardIsWorking = true
        // PublicUtils.controllerMovedFocusOnTvOSSoftKeyboard = false
        PublicUtils.setControllerUserInteractionEnabled(true, in: PublicUtils.parentViewController(for: self))

        if self.accessibilityIdentifier == "streamRemoteTextField" {
            if (ControllerUtil.delegate as? MainFrameViewController)?.isStreaming() == true { ControllerNavigator.dimissRadialMenu()
            }
            willEndStreamTextSession = false
            willSendEnterToHost = false
            ControllerUtil.listenPrimaryControllerButton(.a) {pressed in
                PublicUtils.tvOSSoftkeyboardBeingEnteredByController = pressed
                if pressed {
                    willEndStreamTextSession = true
                }
                else {
                    DispatchQueue.main.asyncAfter(deadline: .now()+0.02) {
                        willEndStreamTextSession = !PublicUtils.tvOSSoftkeyboardBeingEnteredByController
                    }
                }
            }
            ControllerUtil.listenPrimaryControllerButton(.leftTrigger) {pressed in
                willSendEnterToHost = pressed
            }
            ControllerUtil.listenPrimaryControllerStick(.leftStick) { offsetVector in
                /*
                 if(!PublicUtils.controllerMovedFocusOnTvOSSoftKeyboard) {
                 PublicUtils.controllerMovedFocusOnTvOSSoftKeyboard = true
                 } */
            }
        }
    }

    @objc func vl_publicUtilsEditingDidEnd() {
        PublicUtils.tvOSSoftkeyboardIsWorking = false
        PublicUtils.setControllerUserInteractionEnabled(false, in: PublicUtils.parentViewController(for: self))
        if self.accessibilityIdentifier == "streamRemoteTextField" {
            ControllerUtil.clearPrimaryControllerButtonHandler(.a)
            ControllerUtil.clearPrimaryControllerButtonHandler(.rightTrigger)
            ControllerUtil.clearPrimaryControllerStickHandler(.leftStick)
            if willEndStreamTextSession {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .VoidLinkTvOSRemotePlayPauseTapped,
                        object: nil
                    )
                }
            }
            if willSendEnterToHost {
                DispatchQueue.main.asyncAfter(deadline: .now()+0.1) {
                    CommandManager.shared.sendAutoReleaseComboCommand(cmdStrings: ["ENTER"], delay: 0.05)
                }
            }
        }
        GamepadNavigationIllustrationHud.updateHud(forceDisplay: true)
    }
}
#endif

// MARK: - Resolution Model

/// Numeric resolution entry that bridges to Objective-C and the stream's CMVideoDimensions.
@objcMembers
final class HostCustomResolution: NSObject, Codable {
    let width: Int32
    let height: Int32

    var dimensions: CMVideoDimensions { CMVideoDimensions(width: width, height: height) }
    var title: String { "\(width) × \(height)" }

    init(width: Int32, height: Int32) {
        self.width = width
        self.height = height
        super.init()
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? HostCustomResolution else { return false }
        return width == other.width && height == other.height
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(width)
        hasher.combine(height)
        return hasher.finalize()
    }
}

/// Animates progress punctuation without changing the discovery state or deadline.
@objc(VLHostDiscoveryTitleAnimator) @objcMembers
final class HostDiscoveryTitleAnimator: NSObject {
    private weak var controller: UIViewController?
    private var timer: Timer?
    private var animated = false
    private var paused = true
    private var stem = ""
    private var dots = 0
    private(set) var baseTitle: String?

    @objc(initWithController:)
    init(controller: UIViewController) {
        self.controller = controller
        super.init()
    }

    @objc(setTitle:animated:)
    func setTitle(_ title: String, animated: Bool) {
        if baseTitle == title && self.animated == animated { return }
        timer?.invalidate(); timer = nil
        baseTitle = title
        self.animated = animated
        stem = title
        while stem.last == "." || stem.last == "…" { stem.removeLast() }
        dots = 0
        render()
        startTimer()
    }

    private func render() {
        controller?.title = animated ? stem + String(repeating: ".", count: dots) : baseTitle
    }

    private func startTimer() {
        guard animated, !paused, timer == nil else { return }
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dots = (self.dots + 1) % 4
            self.render()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func pause() {
        paused = true
        timer?.invalidate(); timer = nil
    }

    func resume() {
        paused = false
        startTimer()
    }

    deinit { timer?.invalidate() }
}
