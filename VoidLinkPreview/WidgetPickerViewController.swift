//
//  WidgetPickerViewController.swift
//  VoidLink
//
//  Created by True砖家 on 2026/4/2.
//  Copyright © 2026 True砖家 @ Bilibili. All rights reserved.
//

import SwiftUI
import UIKit

@available(iOS 13.0, *)
@objc public protocol WidgetPickerViewControllerDelegate: AnyObject {
    func widgetPickerViewController(_ controller: WidgetPickerViewController, didCreateWidget payload: NSDictionary)
    @objc optional func widgetPickerViewControllerDidCancel(_ controller: WidgetPickerViewController)
}

@available(iOS 13.0, *)
@objcMembers
public final class WidgetPickerViewController: UIViewController {
    private static var overlayWindow: UIWindow?
    private static weak var originalAppWindow: UIWindow?
    private static weak var originalHostViewController: UIViewController?

    public weak var delegate: WidgetPickerViewControllerDelegate?
    public var isEditMode: Bool = false
    public var initialCmdString: String?
    public var initialButtonLabel: String?
    @nonobjc var initialAdditionalPayload = WidgetAdditionalPayload()
    public var initialShape: String?
    public var tabIdentifiers: [String] = []
    public var initialTabIdentifier: String?
    public var keyboardPickerMode: VirtualKeyboardMode = .picker
    var shortcutPickerNeedAlias: Bool = false
    var shortcutPickerNeedButtonMode: Bool = false
    public var shortcutPickerTipText: String?
    @objc public var shortcutIdentifier: String?
    public var usesOverlayPresentation: Bool = false

    // MARK: - BEGIN Layout editor onboarding bridge and window adapter

    @nonobjc var onboardingBridge: WidgetPickerOnboardingBridge?

    // SwiftUI may present the create sheet above the picker's own hosting view.
    @nonobjc var layoutEditorOnboardingWindow: UIWindow? {
        presentedViewController?.viewIfLoaded?.window ?? viewIfLoaded?.window
    }
    // MARK: - END Layout editor onboarding bridge and window adapter

    // MARK: - Normal picker presentation state and SwiftUI hosting

    private let presentationState = WidgetPickerPresentationState()
    private var hostingViewController: UIHostingController<WidgetPickerView>?

    public override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = usesOverlayPresentation ? .clear : .systemBackground

        let rootView = WidgetPickerView(
            isEditMode: isEditMode,
            initialCmdString: initialCmdString,
            initialButtonLabel: initialButtonLabel,
            initialShape: initialShape,
            initialAdditionalPayload: initialAdditionalPayload,
            availableTabs: resolvedTabs(),
            preferredInitialTab: resolvedInitialTab(),
            keyboardPickerMode: keyboardPickerMode,
            shortcutPickerNeedAlias: shortcutPickerNeedAlias,
            shortcutPickerNeedButtonMode: shortcutPickerNeedButtonMode,
            shortcutPickerTipText: shortcutPickerTipText,
            shortcutIdentififier: shortcutIdentifier,
            presentationState: presentationState,
            onboardingBridge: onboardingBridge,
            onWidgetCreated: { [weak self] payload in
                guard let self else { return }
                self.delegate?.widgetPickerViewController(self, didCreateWidget: payload as NSDictionary)
                self.closeSelf(animated: true)
            },
            onCloseRequested: { [weak self] in
                // Onboarding probe: report user-requested picker closure.
                self?.onboardingBridge?.onClosed?()
                self?.closeSelf(animated: true)
            }
        )
        let hostingViewController = UIHostingController(rootView: rootView)
        self.hostingViewController = hostingViewController

        addChild(hostingViewController)
        hostingViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingViewController.view)
        hostingViewController.didMove(toParent: self)

        let hostingTopAnchor = UIDevice.current.userInterfaceIdiom == .phone
            ? view.safeAreaLayoutGuide.topAnchor
            : view.topAnchor

        NSLayoutConstraint.activate([
            hostingViewController.view.topAnchor.constraint(equalTo: hostingTopAnchor),
            hostingViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hostingViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        preferredContentSize = CGSize(width: 1120, height: 760)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    public override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()

        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            let isVerticalBarLeading = traitCollection.verticalBarEdge == .leading
            if presentationState.isVerticalBarLeading != isVerticalBarLeading {
                presentationState.isVerticalBarLeading = isVerticalBarLeading
            }
        }
        #endif
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        presentationState.hasHostAppeared = false
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationState.hasHostAppeared = true
        // Onboarding probe: report completed native presentation.
        onboardingBridge?.onOpened?()
    }

    public override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        presentationState.hasHostAppeared = false

        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self else { return }
            guard !context.isCancelled else {
                self.presentationState.hasHostAppeared = true
                return
            }
            self.presentationState.hasHostAppeared = true
        }
    }

    private func resolvedTabs() -> [WidgetPickerTab] {
        let tabs = tabIdentifiers.compactMap(WidgetPickerTab.init(identifier:))
        return tabs.isEmpty ? WidgetPickerTab.allCases : tabs
    }

    private func resolvedInitialTab() -> WidgetPickerTab? {
        guard let initialTabIdentifier else { return nil }
        return WidgetPickerTab(identifier: initialTabIdentifier)
    }

    // MARK: - Native picker presentation and dismissal

    public func presentOverFullScreen(from presenter: UIViewController, animated: Bool = true) {
        modalPresentationStyle = .overFullScreen
        presenter.present(self, animated: animated)
    }

    public func presentAsOverlay(in parentViewController: UIViewController, animated: Bool = true) {
        guard parent == nil else { return }
        guard let originalAppWindow = parentViewController.view.window,
              let windowScene = originalAppWindow.windowScene else { return }

        usesOverlayPresentation = true
        Self.originalAppWindow = originalAppWindow
        Self.originalHostViewController = parentViewController
        let overlayHostViewController = UIViewController()
        overlayHostViewController.view.backgroundColor = .clear

        let overlayWindow = UIWindow(windowScene: windowScene)
        overlayWindow.frame = windowScene.screen.bounds
        overlayWindow.windowLevel = .alert + 1
        overlayWindow.backgroundColor = .clear
        overlayWindow.rootViewController = overlayHostViewController
        overlayWindow.makeKeyAndVisible()
        Self.overlayWindow = overlayWindow

        loadViewIfNeeded()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.alpha = animated ? 0 : 1

        overlayHostViewController.addChild(self)
        overlayHostViewController.view.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: overlayHostViewController.view.topAnchor),
            view.bottomAnchor.constraint(equalTo: overlayHostViewController.view.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: overlayHostViewController.view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: overlayHostViewController.view.trailingAnchor),
        ])
        didMove(toParent: overlayHostViewController)

        guard animated else { return }
        UIView.animate(withDuration: 0.18) {
            self.view.alpha = 1
        }
    }

    private func closeSelf(animated: Bool) {
        if presentingViewController != nil {
            dismiss(animated: animated)
            return
        }

        guard parent != nil else {
            Self.destroyOverlayWindowAndRestoreAppWindow()
            return
        }

        let removeOverlay = {
            self.willMove(toParent: nil)
            self.view.removeFromSuperview()
            self.removeFromParent()
            Self.destroyOverlayWindowAndRestoreAppWindow()
        }

        guard animated else {
            removeOverlay()
            return
        }

        UIView.animate(
            withDuration: 0.18,
            animations: {
                self.view.alpha = 0
            },
            completion: { _ in
                removeOverlay()
            }
        )
    }

    private static func destroyOverlayWindowAndRestoreAppWindow() {
        overlayWindow?.isHidden = true
        overlayWindow?.rootViewController = nil
        overlayWindow = nil
        originalAppWindow?.makeKeyAndVisible()
        refreshSystemGestureDeferral()
        originalAppWindow = nil
        originalHostViewController = nil
    }

    private static func refreshSystemGestureDeferral() {
        guard let hostViewController = originalHostViewController else { return }
        hostViewController.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        hostViewController.setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
    
    @objc func getNavigationElements() -> [ControllerNavigationElement] {
        var elements: [ControllerNavigationElement] = []
        elements.append(ControllerNavigationElement(control: ControllerNavigator.radialMenuButtonPosition == .left ? .rightStick : .leftStick, action: "focusNavigation"))
        elements.append(ControllerNavigationElement(control: ControllerNavigator.radialMenuButtonPosition == .left ? .dpadRight : .a, action: "execute"))
        elements.append(ControllerNavigationElement(control: ControllerNavigator.radialMenuButtonPosition == .left ? .dpadRight : .a, action: "doublePressPinExecute"))
        elements.append(ControllerNavigationElement(control:ControllerNavigator.radialMenuButtonPosition == .left ? .dpadUp : .y, action: "holdToReorder"))
        elements.append(ControllerNavigationElement(control:ControllerNavigator.radialMenuButtonPosition == .left ? .dpadUp : .y, action: "doublePressToDelete"))
        elements.append(ControllerNavigationElement(control:ControllerNavigator.radialMenuButtonPosition == .left ? .dpadLeft : .x, action: "addEntry"))
        elements.append(ControllerNavigationElement(control: ControllerNavigator.radialMenuButtonPosition == .left ? .dpadDown : .b, action: "exit"))
        return elements
    }
}
