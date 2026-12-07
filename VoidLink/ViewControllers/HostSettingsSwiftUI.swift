//
//  HostSettingsSwiftUI.swift
//  VoidLink
//
//  Created by True砖家 on 2026/11/23.
//  Copyright 2026 True砖家 @ Bilibili. All rights reserved.
//

import SwiftUI
import UIKit

@available(iOS 14.0, tvOS 14.0, *)
@objc final class HostSettingsSwiftUI: NSObject {
    @objc(presentForHost:address:from:afterMenu:)
    @MainActor static func present(
        for host: TemporaryHost, address: String?, from presenter: UIViewController?, after menu: UIAlertController?
    ) {
        AlertControllerUtil.afterActionDismissal(of: menu) { [weak presenter] in
            guard let presenter, presenter.presentedViewController == nil else { return }
            presenter.present(makeViewController(for: host, address: address), animated: true)
        }
    }

    @MainActor private static func makeViewController(for host: TemporaryHost, address: String?) -> UIViewController {
        let online = host.state == .online
        let paired = host.pairState == .paired
        let store = HostTargetDisplayStore(host: host)
        let content = HostSettingsSwiftUIView(
            store: store,
            navigation: store.navigation,
            hostName: host.name,
            online: online,
            paired: paired
        )
        let controller = HostSettingsHostingController(rootView: content, store: store)
        controller.view.backgroundColor = hostSettingsSwiftUIBackground
#if os(tvOS)
        controller.modalPresentationStyle = .fullScreen
#else
        let usesFormSheet = PublicUtils.isIPad || PublicUtils.isFoldableIPhone
        controller.modalPresentationStyle = usesFormSheet ? .formSheet : .pageSheet
        controller.preferredContentSize = CGSize(width: 500, height: 650)
        if #available(iOS 15.0, *), controller.modalPresentationStyle == .pageSheet {
            controller.sheetPresentationController?.detents = [.large()]
            controller.sheetPresentationController?.prefersGrabberVisible = true
        }
#endif
        return controller
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private let hostSettingsSwiftUIBackground = UIColor { traits in
    if traits.userInterfaceStyle == .dark { return .black }
    return UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsDialogOutline: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var isEnabled = true

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(isEnabled && colorScheme == .dark ? 0.135 : 0), lineWidth: 0.7)
                .allowsHitTesting(false)
        )
    }
}

// MARK: - Host Settings Controller Navigation

@available(iOS 14.0, tvOS 14.0, *)
@MainActor private final class HostSettingsNavigation: ObservableObject {
    enum Layer: Hashable { case main, resolutions, displays, resolutionEditor, addressEditor }
    @Published private(set) var layer: Layer = .main
    @Published private(set) var highlightedID: String? {
        didSet {
            if oldValue != highlightedID { resolutionEditor.resetControllerWidthBasis() }
        }
    }
    @Published private(set) var registersAnchors = false
    @Published var showsResolutionEditor = false
    @Published var editsAddress = false
    @Published var address = ""
    @Published var resolutionEditor = HostResolutionDraft(basis: CMVideoDimensions(width: 1920, height: 1080))
    var windowDimensions = CMVideoDimensions(width: 0, height: 0)
    var layerDidChange: ((Layer) -> Void)?
    var dismiss: (() -> Void)?
    weak var store: HostTargetDisplayStore?

    private var remembered: [Layer: String] = [:]
    private var resolutionReturnLayer: Layer = .main
    private var addressReturnID: String?
    private var press: (control: ControllerElement, layer: Layer)?
    private var holdWork: DispatchWorkItem?
    private var consumedHold = false
    private var memoryKey: String { "HostSettingsNavigation-" + (store?.hostUUID ?? "") }
    private var confirmControl: ControllerElement {
        guard ControllerNavigator.radialMenuButtonPosition == .left else { return .a }
#if !os(tvOS)
        // The slider needs both horizontal directions for held repeats.
        if layer == .main, highlightedID == "clipboard-rate" { return .dpadUp }
#endif
        return .dpadRight
    }
    private var chooseDisplayControl: ControllerElement { ControllerNavigator.radialMenuButtonPosition == .left ? .dpadUp : .a }
    private var backwardControl: ControllerElement { ControllerNavigator.radialMenuButtonPosition == .left ? .dpadLeft : .x }
    private var forwardControl: ControllerElement { ControllerNavigator.radialMenuButtonPosition == .left ? .dpadRight : .b }
    private var addControl: ControllerElement { ControllerNavigator.radialMenuButtonPosition == .left ? .dpadRight : .x }
    // dpadRight now belongs to deselect/finish throughout resolution editing.
    private var resolutionAddControl: ControllerElement { ControllerNavigator.radialMenuButtonPosition == .left ? .dpadUp : .x }
    private var deleteControl: ControllerElement { ControllerNavigator.radialMenuButtonPosition == .left ? .dpadLeft : .b }

    var nodes: [String] {
        guard let store else { return [] }
        switch layer {
        case .main:
            var items = (store.isFs ? ["target", "strategy"] : []) + ["resolutions"]
#if !os(tvOS)
            if store.supportsClipboard {
                items += ["clipboard-text-images", "clipboard-files", "clipboard-rate"]
            }
#endif
            return items + (store.addresses.items.isEmpty ? ["address-add"] : store.addresses.items.indices.map { "address-\($0)" })
        case .resolutions:
            return store.resolutions.items.isEmpty ? ["resolution-add"] : store.resolutions.items.indices.map { "resolution-\($0)" }
        case .displays: return store.displays.indices.map { "display-\($0)" }
        case .resolutionEditor: return ["width", "height"]
        case .addressEditor: return ["address-input"]
        }
    }

#if !os(tvOS)
    var isClipboardRow: Bool { highlightedID?.hasPrefix("clipboard-") == true }
    private func operateClipboard(forward: Bool) {
        guard let store, let id = highlightedID else { return }
        // Match SettingsSession.operateHighlighted: operate the bindings used by
        // SettingsToggle/SettingsSlider, independent of UIKit view lifetimes.
        switch id {
        case "clipboard-text-images": store.clipboardPreferences.textImagesEnabled.toggle()
        case "clipboard-files": store.clipboardPreferences.filesEnabled.toggle()
        case "clipboard-rate":
            store.clipboardPreferences.largeTransferLimitMBps = SettingsSlider.controllerValue(
                store.clipboardPreferences.largeTransferLimitMBps,
                in: FSClipboardHostPreferences.transferRateRange, forward: forward)
        default: break
        }
    }
#endif

    var isAddressRow: Bool { highlightedID?.hasPrefix("address-") == true }
    var canAddAddress: Bool {
        let value = HostTargetDisplayStore.addressIP(address)
        return !value.isEmpty && store?.addresses.items.contains(value) == false
    }
    func index(prefix: String) -> Int? {
        guard let highlightedID, highlightedID.hasPrefix(prefix) else { return nil }
        return Int(highlightedID.dropFirst(prefix.count))
    }
    private func refreshHUD(forceDisplay: Bool = false) {
        GamepadNavigationIllustrationHud.updateNavigationElements(elements(), forceDisplay: forceDisplay)
    }
    func displaySelectionDidAppear() {
        openDisplays()
        // The tvOS sheet is now attached; restore its delegate and HUD in this presentation.
        layerDidChange?(.displays)
        if ControllerNavigator.enabled, ControllerUtil.primaryGCController != nil {
            refreshHUD(forceDisplay: true)
        }
    }
    func reveal() {
        guard ControllerNavigator.enabled, ControllerUtil.primaryGCController != nil else {
            highlightedID = nil
            return
        }
        if !registersAnchors { registersAnchors = true }
        if highlightedID == nil {
            let saved = remembered[layer] ?? (layer == .main ? UserDefaults.standard.string(forKey: memoryKey) : nil)
            highlightedID = saved.flatMap { nodes.contains($0) ? $0 : nil } ?? nodes.first
        }
        refreshHUD()
    }
    func persist() {
        if layer == .main, let highlightedID { remembered[.main] = highlightedID }
        if let main = remembered[.main] { UserDefaults.standard.set(main, forKey: memoryKey) }
    }
    func clear() { persist(); cancelPress(); highlightedID = nil }
    func move(downward: Bool) {
        guard !nodes.isEmpty else { return }
        if highlightedID == nil {
            reveal()
            selectHighlightedResolution()
            return
        }
        let items = nodes
        let current = items.firstIndex(of: highlightedID ?? "") ?? 0
        highlightedID = items[(current + (downward ? 1 : -1) + items.count) % items.count]
        remembered[layer] = highlightedID
        persist()
        selectHighlightedResolution()
        if layer == .displays, let index = index(prefix: "display-"), let store {
            store.select(store.displays[index])
        }
        refreshHUD()
    }
    private func selectHighlightedResolution() {
        guard layer == .resolutions, let store, let index = index(prefix: "resolution-"),
              store.resolutions.items.indices.contains(index) else { return }
        let item = store.resolutions.items[index]
        if store.resolutions.selectedItem != item { store.resolutions.toggleSelection(of: item) }
    }

    func reconcile() {
        if let highlightedID, !nodes.contains(highlightedID) {
            self.highlightedID = nodes.last
        }
        refreshHUD()
    }
    func enter(_ next: Layer, initial: String? = nil) {
        persist()
        if let highlightedID { remembered[layer] = highlightedID }
        cancelPress()
        layer = next
        let nextID = initial.flatMap { nodes.contains($0) ? $0 : nil }
            ?? remembered[next].flatMap { nodes.contains($0) ? $0 : nil } ?? nodes.first
        remembered[next] = nextID
        let navigationEnabled = ControllerNavigator.enabled && ControllerUtil.primaryGCController != nil
        if navigationEnabled { registersAnchors = true }
        highlightedID = navigationEnabled ? nextID : nil
        layerDidChange?(next)
        refreshHUD()
    }
    func openDisplays() {
        guard layer != .displays, let store else { return }
        let selected = store.displays.firstIndex { $0.id == store.preferences.physicalDisplayID } ?? 0
        enter(.displays, initial: "display-\(selected)")
    }
    func closeDisplays() {
        store?.showsDisplaySelection = false
        if layer == .displays { enter(.main) }
    }
    func beginResolution() {
        resolutionReturnLayer = layer == .resolutions ? .resolutions : .main
        let basis = windowDimensions.width > 0 && windowDimensions.height > 0
            ? windowDimensions : PublicUtils.windowResolution(for: nil)
        resolutionEditor = HostResolutionDraft(basis: basis)
        showsResolutionEditor = true
        enter(.resolutionEditor, initial: "width")
    }
    func closeResolution(adding: Bool) {
        if adding {
            guard let store, resolutionEditor.canAdd(existing: store.resolutions.items) else { return }
            let resolution = resolutionEditor.resolution
            store.resolutions.items.append(resolution)
            store.resolutions.toggleSelection(of: resolution)
        }
        showsResolutionEditor = false
        let initial = adding && resolutionReturnLayer == .resolutions
            ? "resolution-\(max(0, (store?.resolutions.items.count ?? 1) - 1))" : nil
        enter(resolutionReturnLayer, initial: initial)
    }
    func beginAddress() {
        addressReturnID = highlightedID
        address = ""
        editsAddress = true
        enter(.addressEditor, initial: "address-input")
    }
    func closeAddress(adding: Bool) {
        var addedIndex: Int?
        if adding {
            guard canAddAddress, let store else { return }
            addedIndex = store.addAddress(address)
        }
        editsAddress = false
        address = ""
        let initial = adding ? addedIndex.map { "address-\($0)" } : addressReturnID
        enter(.main, initial: initial.flatMap { id in
            guard let store else { return nil }
            return id == "address-add" && !store.addresses.items.isEmpty ? "address-0" : id
        })
    }
    func removeCurrent() {
        guard let store else { return }
        if layer == .resolutions, let index = index(prefix: "resolution-"), store.resolutions.items.indices.contains(index) {
            store.resolutions.remove(store.resolutions.items[index])
        } else if layer == .main, let index = index(prefix: "address-"), store.addresses.items.indices.contains(index),
                  store.canRemoveAddress(store.addresses.items[index]) {
            store.addresses.remove(store.addresses.items[index])
        }
        reconcile()
    }
    func operate(forward: Bool, repeating: Bool = false) {
        reveal()
        guard let store else { return }
        switch layer {
        case .main:
#if !os(tvOS)
            if isClipboardRow { operateClipboard(forward: forward); break }
#endif
            if highlightedID == "target" {
                let options = HostTargetDisplay.allCases
                let index = options.firstIndex(of: store.preferences.target) ?? 0
                store.setTarget(options[(index + (forward ? 1 : -1) + options.count) % options.count])
            } else if highlightedID == "strategy" {
                let options = HostDisplayStrategy.allCases.filter(store.isStrategyEnabled)
                let index = options.firstIndex(of: store.preferences.strategy) ?? 0
                store.setStrategy(options[(index + (forward ? 1 : -1) + options.count) % options.count])
            }
        case .resolutionEditor:
            // Single presses adjust by 4 pixels; repeats keep the existing range step.
            let step = (repeating ? (3840.0 - 256.0) * 0.005 : 4.0) * (forward ? 1 : -1)
            if highlightedID == "height" { resolutionEditor.setHeight(resolutionEditor.height + step) }
            else { resolutionEditor.setWidthByController(resolutionEditor.width + step) }
        default: break
        }
        refreshHUD()
    }
    func shortPress() {
        reveal()
        switch layer {
        case .main:
            if highlightedID == "target", store?.preferences.target == .physical { store?.chooseDisplay() }
            else if highlightedID == "strategy", store?.canEndStreaming == true { store?.endStreaming() }
            else if highlightedID == "resolutions" { enter(.resolutions, initial: initialResolutionNode) }
        case .resolutions:
            if let store, let index = index(prefix: "resolution-"), store.resolutions.items.indices.contains(index) {
                store.resolutions.toggleSelection(of: store.resolutions.items[index])
            }
        case .resolutionEditor: closeResolution(adding: true)
        case .addressEditor: closeAddress(adding: true)
        case .displays: closeDisplays()
        }
    }
    private var initialResolutionNode: String {
        guard let store, !store.resolutions.items.isEmpty else { return "resolution-add" }
        let selectedIndex = store.resolutions.selectedItem.flatMap { store.resolutions.items.firstIndex(of: $0) } ?? 0
        return "resolution-\(selectedIndex)"
    }
    func exitLayer() {
        switch layer {
        case .main: persist(); dismiss?()
        case .resolutions: enter(.main)
        case .displays: closeDisplays()
        case .resolutionEditor: closeResolution(adding: false)
        case .addressEditor: closeAddress(adding: false)
        }
    }
    func elements() -> [ControllerNavigationElement] {
        let left = ControllerNavigator.radialMenuButtonPosition == .left
        var elements = [
            ControllerNavigationElement(control: left ? .rightStickY : .leftStickY, action: "menuNavigation"),
            ControllerNavigationElement(control: left ? .abxy : .dpad, action: "menuNavigation")
        ]
        if layer == .main {
            elements.append(ControllerNavigationElement(control: confirmControl, action: "holdToExit"))
        }
        switch layer {
        case .main:
#if !os(tvOS)
            if isClipboardRow {
                elements += [ControllerNavigationElement(control: backwardControl, action: "widgetOperationBackward"),
                             ControllerNavigationElement(control: forwardControl, action: "widgetOperationForward")]
                break
            }
#endif
            if highlightedID == "target" || highlightedID == "strategy" {
                elements += [ControllerNavigationElement(control: backwardControl, action: "widgetOperationBackward"),
                             ControllerNavigationElement(control: forwardControl, action: "widgetOperationForward")]
                if highlightedID == "target", store?.preferences.target == .physical {
                    elements.append(ControllerNavigationElement(control: chooseDisplayControl, action: "Choose Physical Display"))
                } else if highlightedID == "strategy", store?.canEndStreaming == true {
                    elements.append(ControllerNavigationElement(control: chooseDisplayControl, action: "End Streaming (Quit Remote App)"))
                }
            } else if highlightedID == "resolutions" {
                elements.append(ControllerNavigationElement(control: confirmControl, action: "Edit"))
            } else if isAddressRow {
                elements.append(ControllerNavigationElement(control: addControl, action: "Add IP Address"))
                if let index = index(prefix: "address-"), let store, store.addresses.items.indices.contains(index),
                   store.canRemoveAddress(store.addresses.items[index]) {
                    elements.append(ControllerNavigationElement(control: deleteControl, action: "Delete"))
                }
            }
        case .resolutions:
            elements += [ControllerNavigationElement(control: resolutionAddControl, action: "Add Resolution"),
                         ControllerNavigationElement(control: confirmControl, action: "toggleResolutionSelection"),
                         ControllerNavigationElement(control: confirmControl, action: "holdToFinishEditing")]
            if index(prefix: "resolution-") != nil {
                elements.append(ControllerNavigationElement(control: deleteControl, action: "Delete"))
            }
        case .resolutionEditor:
            elements += [ControllerNavigationElement(control: backwardControl, action: "widgetOperationBackward"),
                         ControllerNavigationElement(control: forwardControl, action: "widgetOperationForward"),
                         ControllerNavigationElement(control: confirmControl, action: "Done")]
        case .addressEditor: elements.append(ControllerNavigationElement(control: confirmControl, action: "Done"))
        case .displays: elements.append(ControllerNavigationElement(control: confirmControl, action: "Done"))
        }
        // Sort action roles identically in both layouts. HUD renders higher priorities first.
        func priority(_ element: ControllerNavigationElement) -> Int {
            switch element.action {
            case "Choose Physical Display", "End Streaming (Quit Remote App)": return 6
            case "holdToExit": return 0
            case "menuNavigation": return element.control.type == .cluster ? 3 : 2
            case "Delete", "widgetOperationForward": return 4
            case "Add Resolution", "Add IP Address", "widgetOperationBackward": return 5
            default: return 1 // Confirm, edit, select/deselect, finish editing.
            }
        }
        // Keep the HUD's original per-control merging. Rank the entire group by
        // its lowest action priority so any group containing holdToExit sits last.
        var groupPriorities: [ControllerElement: Int] = [:]
        var groupOrder: [ControllerElement: Int] = [:]
        for (index, element) in elements.enumerated() {
            groupPriorities[element.control] = min(groupPriorities[element.control] ?? priority(element), priority(element))
            if groupOrder[element.control] == nil { groupOrder[element.control] = index }
        }
        return elements.enumerated().sorted { lhs, rhs in
            let leftGroup = groupPriorities[lhs.element.control] ?? 0
            let rightGroup = groupPriorities[rhs.element.control] ?? 0
            if leftGroup != rightGroup { return leftGroup > rightGroup }
            if lhs.element.control != rhs.element.control {
                return (groupOrder[lhs.element.control] ?? 0) < (groupOrder[rhs.element.control] ?? 0)
            }
            let leftPriority = priority(lhs.element)
            let rightPriority = priority(rhs.element)
            return leftPriority == rightPriority ? lhs.offset < rhs.offset : leftPriority > rightPriority
        }.map(\.element)
    }
    func cancelPress() {
        holdWork?.cancel(); holdWork = nil
        press = nil
        ControllerNavigator.navigationTimer?.clean()
    }
    func button(pressed: Bool, control: ControllerElement, expectedLayer: Layer) {
        guard layer == expectedLayer else { return }
        if pressed {
            reveal()
            cancelPress()
            press = (control, layer)
            consumedHold = false
            if control == confirmControl {
                // Add editors only use Done on release; holding must not cancel the editor.
                if layer == .resolutionEditor || layer == .addressEditor || layer == .displays { return }
                // In the resolution list, short press toggles selection and holding finishes editing.
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.press?.layer == self.layer, self.press?.control == control else { return }
                    self.consumedHold = true
                    self.exitLayer()
                }
                holdWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
                // A left-hand dpadRight may also adjust the current picker/slider on a short press.
                return
            }
            perform(control: control)
            let adjustsClipboardRate = layer == .main && highlightedID == "clipboard-rate"
            if (layer == .resolutionEditor || adjustsClipboardRate) && (control == backwardControl || control == forwardControl) {
                let activeLayer = layer
                ControllerNavigator.navigationTimer = SafeTimer(interval: 0.03, delay: 0.08) { [weak self] in
                    PublicUtils.runOnMain {
                        guard let self, self.layer == activeLayer, self.press?.control == control else { return }
                        self.operate(forward: control == self.forwardControl, repeating: true)
                    }
                }
                ControllerNavigator.navigationTimer?.restart(minimumRunCount: 0)
            }
        } else {
            guard let press, press.control == control, press.layer == layer else { return }
            let wasHold = consumedHold
            cancelPress()
            if control == confirmControl && !wasHold { perform(control: control) }
        }
    }
    private func perform(control: ControllerElement) {
#if !os(tvOS)
        if layer == .main, isClipboardRow {
            if control == backwardControl || control == forwardControl { operate(forward: control == forwardControl) }
            return
        }
#endif
        // The requested left-hand layout shares dpadRight across confirm and picker-forward/add.
        // Resolve the active layer before considering its row-specific operations.
        if layer == .main, highlightedID == "target" || highlightedID == "strategy" {
            if control == chooseDisplayControl, highlightedID == "target", store?.preferences.target == .physical {
                shortPress()
            } else if control == chooseDisplayControl, highlightedID == "strategy", store?.canEndStreaming == true {
                shortPress()
            } else if control == backwardControl || control == forwardControl {
                operate(forward: control == forwardControl)
            }
        } else if layer == .resolutionEditor {
            if control == confirmControl { shortPress() }
            else if control == backwardControl || control == forwardControl { operate(forward: control == forwardControl) }
        } else if layer == .resolutions {
            if control == confirmControl { shortPress() }
            else if control == resolutionAddControl { beginResolution() }
            else if control == deleteControl { removeCurrent() }
        } else if layer == .main && isAddressRow {
            if control == addControl { beginAddress() }
            else if control == deleteControl { removeCurrent() }
        } else if control == confirmControl { shortPress() }
    }
}

@available(iOS 14.0, tvOS 14.0, *)
@MainActor private final class HostSettingsLayerNavigationDelegate: NSObject, ControllerMenuNavigationDelegate {
    weak var owner: HostSettingsHostingController?
    let layer: HostSettingsNavigation.Layer
    init(owner: HostSettingsHostingController, layer: HostSettingsNavigation.Layer) {
        self.owner = owner; self.layer = layer
    }
    private var navigation: HostSettingsNavigation? {
        guard let navigation = owner?.store.navigation, navigation.layer == layer else { return nil }
        return navigation
    }
    var allControllerNavigationButtonElements: [ControllerNavigationElement] { owner?.allControllerNavigationButtonElements ?? [] }
    func getNavigationElements() -> [ControllerNavigationElement] { navigation?.elements() ?? [] }
    private func withNavigation(_ action: @escaping (HostSettingsNavigation) -> Void) {
        PublicUtils.runOnMain { [weak self] in
            guard let self, ControllerNavigator.uiNavigationDelegate === self,
                  let navigation = self.navigation else { return }
            action(navigation)
        }
    }
    func navigateByController(forward: Bool) { withNavigation { $0.operate(forward: forward) } }
    func navigateByController(downward: Bool) { withNavigation { $0.move(downward: downward) } }
    func uiWidgetActionForControllerNavigator(forward: Bool, from element: ControllerNavigationElement) {
        withNavigation { $0.operate(forward: forward) }
    }
    func uiButtonActionForControllerNavigator(pressed: Bool, from element: ControllerNavigationElement) {
        let expectedLayer = layer
        withNavigation { $0.button(pressed: pressed, control: element.control, expectedLayer: expectedLayer) }
    }
    func persistControllerNavigationHighlight() { owner?.persistControllerNavigationHighlight() }
    func restoreControllerNavigationHighlight() { owner?.restoreControllerNavigationHighlight() }
    func restoreControllerNavigationHighlightAfterSettingsModeSwitch() { restoreControllerNavigationHighlight() }
    func clearMenuControllerNavigationHighlight() { owner?.clearMenuControllerNavigationHighlight() }
}

@available(iOS 14.0, tvOS 14.0, *)
@MainActor private final class HostResolutionDraft: ObservableObject {
    @Published var width: Double
    @Published var height: Double
    private var widthBasis: CMVideoDimensions
    private var controllerWidthBasis: CMVideoDimensions
    private var editsWidth = false

    init(basis: CMVideoDimensions) {
        let initial = PublicUtils.scaledCustomVideoDimensions(from: basis, width: Double(basis.width))
        width = Double(initial.width)
        height = Double(initial.height)
        widthBasis = initial
        controllerWidthBasis = initial
    }
    var dimensions: CMVideoDimensions { PublicUtils.customVideoDimensions(width: width, height: height) }
    var resolution: HostCustomResolution { HostCustomResolution(width: dimensions.width, height: dimensions.height) }
    func canAdd(existing: [HostCustomResolution]) -> Bool {
        dimensions.width > 0 && dimensions.height > 0 && !existing.contains(resolution)
    }
    func setWidth(_ value: Double) {
        if !editsWidth { widthBasis = dimensions }
        applyWidth(value, basis: widthBasis)
    }
    func resetControllerWidthBasis() {
        controllerWidthBasis = dimensions
    }
    func setWidthByController(_ value: Double) {
        applyWidth(value, basis: controllerWidthBasis)
    }
    private func applyWidth(_ value: Double, basis: CMVideoDimensions) {
        let scaled = PublicUtils.scaledCustomVideoDimensions(from: basis, width: min(3840, max(256, value)))
        width = Double(scaled.width)
        height = Double(scaled.height)
    }
    func setHeight(_ value: Double) {
        height = Double(PublicUtils.customVideoDimensions(width: width, height: min(3840, max(256, value))).height)
    }
    func editingWidth(_ editing: Bool) {
        if editing { widthBasis = dimensions }
        editsWidth = editing
    }
    func swap() { let old = width; width = height; height = old }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsNavigationRow: ViewModifier {
    @ObservedObject var navigation: HostSettingsNavigation
    let id: String
    let layers: Set<HostSettingsNavigation.Layer>
    var highlightOutset: CGFloat = 0

    func body(content: Content) -> some View {
        content.controllerNavigationHighlight(
            isHighlighted: layers.contains(navigation.layer) && navigation.highlightedID == id,
            style: .init(
                cornerRadius: PublicUtils.isTVOS && !PublicUtils.tvOS26Aavailable ? 14 : 8,
                outwardInset: highlightOutset
            )
        )
            .controllerNavigationAnchor(id: id, registersAnchor: navigation.registersAnchors)
            .id(id)
    }
}

/// Each sheet/overlay owns its scroll geometry; switching delegates never shares rects across windows.
@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsNavigationScrollView<Content: View>: View {
    @ObservedObject var navigation: HostSettingsNavigation
    let scope: HostSettingsNavigation.Layer
    @ViewBuilder var content: () -> Content
    @SwiftUI.State private var coordinator = ControllerNavigationScrollCoordinator()

    private var isActive: Bool {
        scope == .main ? [.main, .resolutions, .addressEditor].contains(navigation.layer) : navigation.layer == scope
    }
    private func scroll(_ id: String?, proxy: ScrollViewProxy) {
        guard isActive, let id else { return }
        coordinator.pendingTargetID = id
        DispatchQueue.main.async {
            guard isActive, navigation.highlightedID == id else { return }
            if ControllerNavigationScrollCoordinator.usesSwiftUIScroll {
                coordinator.scrollTo(id, using: proxy)
                coordinator.pendingTargetID = nil
            } else { resolvePending() }
        }
    }
    private func resolvePending() {
        guard isActive, let id = coordinator.consumePendingTargetIfReady() else { return }
        coordinator.scrollTo(id)
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content()
                    .controllerNavigationScrollSpace(coordinator)
                    .background(HostSettingsScrollAttachment { scrollView in
                        coordinator.register(scrollView: scrollView)
                        resolvePending()
                    }.allowsHitTesting(false))
            }
            .onReceive(navigation.$highlightedID) { scroll($0, proxy: proxy) }
            .onAppear { scroll(navigation.highlightedID, proxy: proxy) }
            .onPreferenceChange(ControllerNavigationAnchorPreferenceKey.self) { rects in
                guard navigation.registersAnchors, isActive else { return }
                coordinator.updateAnchorRects(rects)
                resolvePending()
            }
        }
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsScrollAttachment: UIViewRepresentable {
    let onResolve: (UIScrollView?) -> Void
    func makeUIView(context: Context) -> Attachment {
        let view = Attachment()
        // This transparent view only locates the enclosing UIScrollView.
        // It must never take touches from SwiftUI controls above it.
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Attachment, context: Context) {
        view.onResolve = onResolve
        view.resolve()
    }
    final class Attachment: UIView {
        var onResolve: ((UIScrollView?) -> Void)?
        override func didMoveToWindow() { super.didMoveToWindow(); resolve() }
        override func layoutSubviews() { super.layoutSubviews(); resolve() }
        func resolve() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.onResolve?(ControllerNavigationScrollCoordinator.enclosingScrollView(for: self))
            }
        }
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsAddressField: UIViewRepresentable {
    @Binding var text: String
    let onReturn: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.placeholder = "IP Address".localized
        field.borderStyle = .roundedRect
        field.font = UIFont.preferredFont(forTextStyle: .subheadline)
        field.returnKeyType = .done
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
#if os(iOS)
        field.keyboardType = .asciiCapable
#endif
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
    }
    static func dismantleUIView(_ field: Field, coordinator: Coordinator) {
        field.resignFirstResponder()
#if os(tvOS)
        GamepadNavigationIllustrationHud.setTvOSSystemTextInputActive(false)
#endif
    }
    final class Field: UITextField {
        private var requestedKeyboard = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !requestedKeyboard else { return }
            requestedKeyboard = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.becomeFirstResponder()
            }
        }
    }
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: HostSettingsAddressField
        init(parent: HostSettingsAddressField) { self.parent = parent }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.text = textField.text ?? ""
            parent.onReturn()
            return false
        }
#if os(tvOS)
        func textFieldDidBeginEditing(_ textField: UITextField) { GamepadNavigationIllustrationHud.setTvOSSystemTextInputActive(true) }
        func textFieldDidEndEditing(_ textField: UITextField) { GamepadNavigationIllustrationHud.setTvOSSystemTextInputActive(false) }
#endif
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsSwiftUIView: View {
    @ObservedObject var store: HostTargetDisplayStore
    @ObservedObject var navigation: HostSettingsNavigation
    let hostName: String
    let online: Bool
    let paired: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.presentationMode) private var presentationMode
    @SwiftUI.State private var restrictsPhysicalDisplayStrategy = false
    @SwiftUI.State private var isPhysicalTarget = false

    private let tvOSSectionHorizontalInset: CGFloat = 16

    private var contentWidth: CGFloat {
#if os(tvOS)
        return 800
#else
        return 500
#endif
    }

    private var accent: Color { Color(ThemeManager.appPrimaryColor) }
    private var surface: Color {
        if colorScheme == .light { return .white }
        return Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    }
    private var background: Color { Color(hostSettingsSwiftUIBackground) }
    private var separator: Color { Color(ThemeManager.hostCardSeparatorColor) }
    private var softAccent: Color { accent.opacity(colorScheme == .dark ? 0.275 : 0.24) }

    var body: some View {
        HostSettingsNavigationScrollView(navigation: navigation, scope: .main) {
            VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 32 : (usesCompactLayout ? 12 : 20)) {
#if os(iOS)
                hostHeader
#endif
                group("Display") {
                    if store.isFs {
                        VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 16 : (usesCompactLayout ? 6 : 8)) {
                            Text("Target Display")
                                .font(.subheadline.weight(.semibold))
                            SettingsPicker(
                                selection: Binding(get: { store.preferences.target }, set: store.setTarget),
                                options: HostTargetDisplay.allCases.map {
                                    SettingsPickerOption(value: $0, title: $0.title)
                                },
                                widthDistribution: .proportionalToContent,
                                // Two layers of horizontal padding, each applied on both sides.
                                containerWidth: contentWidth - (PublicUtils.isTVOS ? tvOSSectionHorizontalInset * 4 : 20),
                                containerHeight: PublicUtils.isTVOS ? 65 : nil,
                                fillsSelectedSegment: false
                            )
                            .accessibilityLabel("Target Display")
                            Text(store.detail)
                                .font(usesCompactLayout ? .caption : .footnote)
                                .foregroundColor(.secondary)
                            if store.isLoading {
                                ProgressView("Loading displays…")
                                    .font(usesCompactLayout ? .caption : .footnote)
                            } else if store.preferences.target == .physical {
                                Button("Choose Physical Display", action: store.chooseDisplay)
                                    .font(PublicUtils.isTVOS ? .caption2 :.footnote)
                            }
                        }
                        .padding(.horizontal, PublicUtils.isTVOS ? tvOSSectionHorizontalInset : 16)
                        .padding(.vertical, PublicUtils.isTVOS ? 24 : (usesCompactLayout ? 10 : 16))
                        .modifier(HostSettingsNavigationRow(navigation: navigation, id: "target", layers: [.main]))

                        divider
                        VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 16 : (usesCompactLayout ? 6 : 8)) {
                            Text("Use This Device As:")
                                .font(.subheadline.weight(.semibold))
                            SettingsPicker(
                                selection: Binding(get: { store.preferences.strategy }, set: store.setStrategy),
                                options: HostDisplayStrategy.allCases.map {
                                    SettingsPickerOption(
                                        value: $0, title: $0.title,
                                        isEnabled: isStrategyEnabled($0)
                                    )
                                },
                                widthDistribution: .proportionalToContent,
                                containerWidth: contentWidth - (PublicUtils.isTVOS ? tvOSSectionHorizontalInset * 4 : 20),
                                containerHeight: PublicUtils.isTVOS ? 65 : nil,
                                fillsSelectedSegment: false
                            )
                            Text(store.preferences.strategy.detail)
                                .font(usesCompactLayout ? .caption : .footnote)
                                .foregroundColor(.secondary)
                            if store.canEndStreaming {
                                HStack(spacing: 8) {
                                    if store.isEndingStreaming {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle())
                                    }
                                    Button(action: store.endStreaming) {
                                        if store.showsEndStreamingSuccess {
                                            Text("Streaming session ended")
                                        } else {
                                            Text("End Streaming (Quit Remote App)")
                                        }
                                    }
                                        .font(PublicUtils.isTVOS ? .caption2 : .footnote)
                                        .disabled(store.isEndingStreaming || store.showsEndStreamingSuccess)
                                }
                            }
                        }
                        .padding(.horizontal, PublicUtils.isTVOS ? tvOSSectionHorizontalInset : 16)
                        .padding(.vertical, PublicUtils.isTVOS ? 24 : (usesCompactLayout ? 10 : 16))
                        .modifier(HostSettingsNavigationRow(navigation: navigation, id: "strategy", layers: [.main]))

                        divider
                    }
                    Text("Custom Resolutions")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, PublicUtils.isTVOS ? 18 : (usesCompactLayout ? 5 : 7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(HostSettingsNavigationRow(navigation: navigation, id: "resolutions", layers: [.main]))
                    SettingsEditableList(
                        model: $store.resolutions,
                        addTitle: "Add Resolution",
                        isEditing: false,
                        onAdd: navigation.beginResolution,
                        itemTitle: { $0.title },
                        navigationID: { "resolution-\(store.resolutions.items.firstIndex(of: $0) ?? 0)" },
                        addNavigationID: "resolution-add",
                        navigationHighlightedID: navigation.layer == .resolutions ? navigation.highlightedID : nil,
                        registersNavigationAnchors: navigation.registersAnchors
                    ) { EmptyView() }
                }
#if !os(tvOS)
                if store.supportsClipboard { clipboardSection }
#endif
                group("Host IPs") {
                    SettingsEditableList(
                        model: $store.addresses,
                        addTitle: "Add IP Address (No Port Required)",
                        isEditing: navigation.editsAddress,
                        onAdd: navigation.beginAddress,
                        canRemove: store.canRemoveAddress,
                        navigationID: { "address-\(store.addresses.items.firstIndex(of: $0) ?? 0)" },
                        addNavigationID: "address-add",
                        navigationHighlightedID: navigation.layer == .main ? navigation.highlightedID : nil,
                        registersNavigationAnchors: navigation.registersAnchors
                    ) {
                        SettingsListEditor(
                            canAdd: navigation.canAddAddress,
                            onCancel: { navigation.closeAddress(adding: false) },
                            onAdd: { navigation.closeAddress(adding: true) }
                        ) {
                            HostSettingsAddressField(
                                text: $navigation.address,
                                onReturn: { navigation.closeAddress(adding: true) }
                            )
                        }
                        .modifier(HostSettingsNavigationRow(navigation: navigation, id: "address-input", layers: [.addressEditor]))
                    }
                }
            }
            .environment(\.controllerNavigationHighlightFillColor, Color(ThemeManager.hostSettingsNavigationHighlightColor))
            .frame(maxWidth: contentWidth)
            .padding(.horizontal, 20)
            .padding(.vertical, PublicUtils.isTVOS ? 32 : (usesCompactLayout ? 12 : 20))
            .frame(maxWidth: .infinity)
        }
        .background(HostSettingsWindowReader { navigation.windowDimensions = $0 })
        .background(background.ignoresSafeArea())
        .accentColor(accent)
        .onAppear {
            store.start()
            restrictsPhysicalDisplayStrategy = store.preferences.target == .physical && (store.displays.count == 1 || !paired)
            isPhysicalTarget = store.preferences.target == .physical
            validateSelectedStrategy()
        }
        .onChange(of: store.preferences.target) {
            isPhysicalTarget = $0 == .physical
            validateSelectedStrategy()
            navigation.reconcile()
        }
        .onChange(of: store.preferences.target == .physical && (store.displays.count == 1 || !paired)) {
            restrictsPhysicalDisplayStrategy = $0
            validateSelectedStrategy()
        }
        .onChange(of: store.preferences.strategy) { _ in
            validateSelectedStrategy()
        }
#if os(iOS)
        .disabled(store.showsDisplaySelection)
        .accessibilityHidden(store.showsDisplaySelection)
        .overlay(Group {
            if store.showsDisplaySelection {
                GeometryReader { geometry in
                    ZStack {
                        Color.black.opacity(0.3)
                            .ignoresSafeArea()
                            .onTapGesture { store.showsDisplaySelection = false }
                        HostPhysicalDisplaySelection(
                            navigation: navigation,
                            displays: store.displays,
                            selectedID: store.preferences.physicalDisplayID,
                            availableSize: geometry.size,
                            onDismiss: { store.showsDisplaySelection = false }
                        ) {
                            store.select($0)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        })
#else
        .sheet(isPresented: $store.showsDisplaySelection, onDismiss: navigation.closeDisplays) {
            HostPhysicalDisplaySelection(navigation: navigation, displays: store.displays, selectedID: store.preferences.physicalDisplayID) {
                store.select($0)
            }
        }
#endif
        .onChange(of: store.showsDisplaySelection) { shown in
            if shown { navigation.openDisplays() }
            else if navigation.layer == .displays { navigation.closeDisplays() }
        }
        .onChange(of: store.resolutions.items) { _ in navigation.reconcile() }
        .onChange(of: store.addresses.items) { _ in navigation.reconcile() }
        .disabled(navigation.showsResolutionEditor)

#if os(tvOS)
        .onExitCommand {
            navigation.exitLayer()
        }
#endif
    }

    private func isStrategyEnabled(_ strategy: HostDisplayStrategy) -> Bool {
        (!restrictsPhysicalDisplayStrategy || (strategy != .only && strategy != .secondary))
            && (!isPhysicalTarget || strategy != .secondary)
    }

    private func validateSelectedStrategy() {
        guard store.isFs else { return }
        if !isStrategyEnabled(store.preferences.strategy) {
            store.setStrategy(.primary)
        }
    }

    private var usesCompactLayout: Bool { PublicUtils.isNonFoldableIPhone }

    private var hostHeader: some View {
        HStack(spacing: 12) {
            Button(action: store.openWebConsole) {
                HStack(spacing: 12) {
                    if !usesCompactLayout {
                        Image(systemName: "display")
                            .font(.system(size: 27, weight: .medium))
                            .foregroundColor(online ? .white : Color(ThemeManager.lowProfileGray))
                            .frame(width: 48, height: 48)
                            .background(online
                                ? (paired ? accent : softAccent)
                                : (colorScheme == .dark ? Color(red: 17 / 255, green: 17 / 255, blue: 19 / 255) : background))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    Text(hostName)
                        .font(.headline)
                        .lineLimit(usesCompactLayout ? 1 : nil)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
#if os(iOS)
            if PublicUtils.isIPhone {
                Button("Done") { presentationMode.wrappedValue.dismiss() }
                    .font(.body.weight(.semibold))
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
            }
#endif
        }
        .padding(.horizontal, PublicUtils.isTVOS ? 16 : 14)
        .padding(.vertical, usesCompactLayout ? 4 : (PublicUtils.isTVOS ? 20 : 14))
        .background(
            LinearGradient(
                gradient: Gradient(colors: [
                    online && paired ? softAccent : surface,
                    surface,
                    surface
                ]),
                startPoint: .leading,
                endPoint: .trailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

#if !os(tvOS)
    private var clipboardSection: some View {
        group("Clipboard") {
            VStack(spacing: 0) {
                HStack {
                    Text("Text and Image Sync").font(.subheadline.weight(.semibold))
                    Spacer()
                    SettingsToggle(
                        isOn: Binding(get: { store.clipboardPreferences.textImagesEnabled }, set: { store.clipboardPreferences.textImagesEnabled = $0 })
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(16)
                .modifier(HostSettingsNavigationRow(navigation: navigation, id: "clipboard-text-images", layers: [.main]))
                divider
                HStack {
                    Text("Respond to Host File Copy Requests").font(.subheadline.weight(.semibold))
                    Spacer()
                    SettingsToggle(
                        isOn: Binding(get: { store.clipboardPreferences.filesEnabled }, set: { store.clipboardPreferences.filesEnabled = $0 })
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(16)
                .modifier(HostSettingsNavigationRow(navigation: navigation, id: "clipboard-files", layers: [.main]))
                divider
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Large Transfer Speed Limit").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.1f MB/s", store.clipboardPreferences.largeTransferLimitMBps))
                            .font(.system(.subheadline, design: .monospaced)).foregroundColor(.secondary)
                    }
                    SettingsSlider(
                        value: Binding(get: { store.clipboardPreferences.largeTransferLimitMBps }, set: { store.clipboardPreferences.largeTransferLimitMBps = FSClipboardHostPreferences.clampedRate($0) }),
                        in: FSClipboardHostPreferences.transferRateRange,
                        containerWidth: contentWidth - 72
                    )
                }
                .padding(16)
                .modifier(HostSettingsNavigationRow(navigation: navigation, id: "clipboard-rate", layers: [.main]))
            }
        }
    }
#endif

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 12 : (usesCompactLayout ? 5 : 7)) {
            Text(title.localized)
                .font(PublicUtils.isTVOS
                      ? .subheadline.weight(.semibold)
                    : .footnote.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.leading, 16)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: content)
#if os(tvOS)
                .padding(.horizontal, tvOSSectionHorizontalInset)
#endif
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface)
                .clipShape(RoundedRectangle(
                    cornerRadius: PublicUtils.isTVOS ? 25 : 14,
                    style: .continuous
                ))
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(separator)
            .frame(height: 1 / PublicUtils.currentScreen.scale)
            .padding(.horizontal, 16)
            .accessibilityHidden(true)
    }


}

@available(iOS 14.0, tvOS 14.0, *)
private final class HostSettingsHostingController: ControllerNavigationHostingController<HostSettingsSwiftUIView>, ControllerMenuNavigationDelegate {
    fileprivate let store: HostTargetDisplayStore
    private weak var returnNavigationDelegate: ControllerUINavigationDelegate?
    private var layerDelegates: [HostSettingsNavigation.Layer: HostSettingsLayerNavigationDelegate] = [:]
    private var didInstallNavigation = false
    private var resolutionEditorController: ControllerNavigationHostingController<HostResolutionOverlay>?

    init(rootView: HostSettingsSwiftUIView, store: HostTargetDisplayStore) {
        self.store = store
        super.init(rootView: rootView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didInstallNavigation else { return }
        didInstallNavigation = true
        returnNavigationDelegate = ControllerNavigator.uiNavigationDelegate
        store.navigation.dismiss = { [weak self] in self?.dismiss(animated: true) }
        store.navigation.layerDidChange = { [weak self] layer in self?.activateNavigation(layer) }
        activateNavigation(store.navigation.layer)
        if ControllerUtil.primaryGCController != nil { store.navigation.reveal() }
    }

    private func activateNavigation(_ layer: HostSettingsNavigation.Layer) {
#if os(tvOS)
        if layer != .addressEditor {
            view.endEditing(true)
            ControllerFocusSinkCoordinator.refresh(for: self)
        }
#endif
        ControllerNavigator.navigationTimer?.clean()
        if layer == .main { ControllerNavigator.setUINavigationDelegate(self) }
        else {
            if layerDelegates[layer] == nil {
                layerDelegates[layer] = HostSettingsLayerNavigationDelegate(owner: self, layer: layer)
            }
            ControllerNavigator.setUINavigationDelegate(layerDelegates[layer])
        }
        if layer == .resolutionEditor {
            if resolutionEditorController == nil, presentedViewController == nil {
                let editor = ControllerNavigationHostingController(rootView: HostResolutionOverlay(navigation: store.navigation))
                editor.modalPresentationStyle = .overFullScreen
                editor.modalTransitionStyle = .crossDissolve
                editor.view.backgroundColor = .clear
                resolutionEditorController = editor
                present(editor, animated: true)
            }
        } else if let editor = resolutionEditorController {
            resolutionEditorController = nil
            editor.dismiss(animated: true)
        }
    }

    var allControllerNavigationButtonElements: [ControllerNavigationElement] {
        let left = ControllerNavigator.radialMenuButtonPosition == .left
        return (left ? [ControllerElement.dpadLeft, .dpadRight, .dpadUp] : [.a, .x, .b])
            .map { ControllerNavigationElement(control: $0, action: "hostSettingsAction") }
    }
    func getNavigationElements() -> [ControllerNavigationElement] { store.navigation.elements() }
    private func withMainNavigation(_ action: @escaping (HostSettingsNavigation) -> Void) {
        PublicUtils.runOnMain { [weak self] in
            guard let self, ControllerNavigator.uiNavigationDelegate === self,
                  self.store.navigation.layer == .main else { return }
            action(self.store.navigation)
        }
    }
    func navigateByController(downward: Bool) {
        withMainNavigation { $0.move(downward: downward) }
    }
    func navigateByController(forward: Bool) {
        withMainNavigation { $0.operate(forward: forward) }
    }
    func uiWidgetActionForControllerNavigator(forward: Bool, from navigation: ControllerNavigationElement) {
        withMainNavigation { $0.operate(forward: forward) }
    }
    func uiButtonActionForControllerNavigator(pressed: Bool, from navigation: ControllerNavigationElement) {
        withMainNavigation { $0.button(pressed: pressed, control: navigation.control, expectedLayer: .main) }
    }
    func persistControllerNavigationHighlight() { store.navigation.persist() }
    func restoreControllerNavigationHighlight() { store.navigation.reveal() }
    func restoreControllerNavigationHighlightAfterSettingsModeSwitch() { store.navigation.reveal() }
    func clearMenuControllerNavigationHighlight() { store.navigation.clear() }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateSheetOutline()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateSheetOutline()
    }

    private func updateSheetOutline() {
#if os(iOS)
        guard isViewLoaded else { return }
        let outlined = modalPresentationStyle == .formSheet && traitCollection.userInterfaceStyle == .dark
        if modalPresentationStyle == .formSheet, #available(iOS 15.0, *) {
            let radius: CGFloat? = outlined ? 24 : nil
            if sheetPresentationController?.preferredCornerRadius != radius {
                sheetPresentationController?.preferredCornerRadius = radius
            }
        }
        view.layer.cornerRadius = outlined ? 24 : 0
        view.layer.cornerCurve = .continuous
        view.layer.masksToBounds = outlined
        view.layer.borderWidth = outlined ? 0.7 : 0
        view.layer.borderColor = UIColor.white.withAlphaComponent(0.135).cgColor
#endif
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            store.navigation.persist()
            store.navigation.cancelPress()
            store.navigation.layerDidChange = nil
            store.navigation.dismiss = nil
            let active = ControllerNavigator.uiNavigationDelegate
            if active === self || layerDelegates.values.contains(where: { active === $0 }) {
                ControllerNavigator.setUINavigationDelegate(returnNavigationDelegate)
                returnNavigationDelegate?.restoreControllerNavigationHighlight()
            }
            store.finish()
        }
    }
}

private struct FoundationHostDisplay: Identifiable {
    let id: String
    let name: String
    let systemName: String
    let isPrimary: Bool

    var title: String { name == systemName ? name : "\(name) (\(systemName))" }
}

@available(iOS 14.0, tvOS 14.0, *)
@MainActor private final class HostTargetDisplayStore: ObservableObject {
    let isFs: Bool
    let supportsClipboard: Bool
    let navigation = HostSettingsNavigation()
    var hostUUID: String { host.uuid ?? "" }
    @Published private(set) var preferences: HostDisplayPreferences
#if !os(tvOS)
    @Published var clipboardPreferences: FSClipboardHostPreferences
#endif
    @Published var resolutions: SettingsEditableListModel<HostCustomResolution>
    @Published var addresses: SettingsEditableListModel<String>
    @Published private(set) var displays: [FoundationHostDisplay] = []
    @Published private(set) var isLoading = false
    @Published private(set) var displayQueryFailed = false
    @Published private(set) var isRecoveringDisplay = false
    @Published var showsDisplaySelection = false
    @Published private(set) var isEndingStreaming = false
    @Published private(set) var showsEndStreamingSuccess = false

    private let host: TemporaryHost
    private let originalAddresses: Set<String>
    private var addedAddressEndpoints: [String: String] = [:]
    private var manager: HttpManager?
    private var requestID = UUID()
    private var started = false
    private var closed = false

    init(host: TemporaryHost) {
        self.host = host
#if !os(tvOS)
        clipboardPreferences = DataManager().hostClipboardPreferences(forHostUUID: host.uuid)
        supportsClipboard = FoundationClipboardUI.supportsClipboardSettings(for: host.uuid ?? host.activeAddress ?? "")
#else
        supportsClipboard = false
#endif
        isFs = host.isFs
        let pool = host.addressPoolDisplaySnapshot()
        originalAddresses = pool
        addresses = SettingsEditableListModel(items: pool.sorted {
            let firstIsActive = host.isActiveAddress($0)
            let secondIsActive = host.isActiveAddress($1)
            if firstIsActive != secondIsActive { return firstIsActive }
            return $0 < $1
        })
        let saved = DataManager().hostDisplayPreferences(for: host)
        preferences = saved
        let selected = saved.customResolutions.indices.contains(saved.selectedResolutionIndex)
            ? saved.customResolutions[saved.selectedResolutionIndex] : nil
        resolutions = SettingsEditableListModel(
            items: saved.customResolutions, isSelectable: true, selectedItem: selected
        )
        navigation.store = self
    }

    var detail: String {
        switch preferences.target {
        case .automatic: return "Let the host choose which display to use.".localized
        case .virtual: return "Stream from a virtual display.".localized
        case .physical:
            guard host.pairState == .paired else {
                return "The host is not paired, so its physical display list is unavailable. Pair with the host, then return here to specify the target physical display.".localized
            }
            if isRecoveringDisplay {
                return "Attempting to destroy the virtual display instance, restore the host’s display state, and retrieve displays again.".localized
            }
            let name = preferences.physicalDisplayName.isEmpty
                ? (preferences.physicalDisplayID.isEmpty ? "Selected by host".localized : preferences.physicalDisplayID)
                : preferences.physicalDisplayName
            if displayQueryFailed {
                if preferences.physicalDisplayID.isEmpty {
                    return "Unable to retrieve physical displays. No display is saved; the host will choose a display when streaming starts.".localized
                }
                return LocalizationHelper.localizedString(
                    forKey: "Unable to retrieve physical displays. Streaming will try the specified display %@; if it no longer exists, streaming will fail. Try choosing a display again using the option below.", name
                )
            }
            if displays.count == 1 {
                return LocalizationHelper.localizedString(
                    forKey: "Stream from the host’s only physical display: %@", name
                )
            }
            return LocalizationHelper.localizedString(
                forKey: "Stream from the host’s physical display: %@", name
            )
        }
    }

    func openWebConsole() {
        guard host.state == .online,
              let address = host.activeAddress, !address.isEmpty else { return }
#if !os(tvOS)
        if EasyTierNetworkManager.shared.isEasyTierAddress(address) {
            DispatchQueue.global(qos: .userInitiated).async {
                let port = EasyTierNetworkManager.shared.mapPort(forAddress: address, remotePort: 47990, tcp: true)
                guard port != 0 else { return }
                DispatchQueue.main.async { PublicUtils.openUrl("https://127.0.0.1:\(port)") }
            }
            return
        }
#endif
        // activeAddress contains the GameStream HTTP port; Sunshine's web port is +1.
        let authority = address.filter { $0 == ":" }.count > 1 && !address.hasPrefix("[")
            ? "[\(address)]" : address
        guard var components = URLComponents(string: "https://\(authority)"),
              components.host?.isEmpty == false else { return }
        let port = (components.port ?? 47989) + 1
        guard (1...65535).contains(port) else { return }
        components.port = port
        guard let url = components.url else { return }
        PublicUtils.openUrl(url.absoluteString)
    }

    static func addressIP(_ address: String) -> String {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return (Utils.addressWithoutPort(value) ?? "").lowercased()
    }

    func addAddress(_ address: String) -> Int? {
        let ip = Self.addressIP(address)
        guard !ip.isEmpty else { return nil }
        addedAddressEndpoints[ip] = address.trimmingCharacters(in: .whitespacesAndNewlines)
        addresses.items.append(ip)
        addresses.items.sort {
            let firstIsActive = host.isActiveAddress($0)
            let secondIsActive = host.isActiveAddress($1)
            if firstIsActive != secondIsActive { return firstIsActive }
            return $0 < $1
        }
        return addresses.items.firstIndex(of: ip)
    }

    func canRemoveAddress(_ address: String) -> Bool {
        !host.isActiveAddress(address)
    }

    func start() {
        guard !started else { return }
        started = true
        if isFs && preferences.target == .physical { fetchDisplays(showSelection: false) }
    }

    func setTarget(_ target: HostTargetDisplay) {
        guard preferences.target != target else { return }
        cancelQuery()
        preferences.target = target
        showsDisplaySelection = false
        if target == .physical { fetchDisplays(showSelection: false) }
    }

    func isStrategyEnabled(_ strategy: HostDisplayStrategy) -> Bool {
        let restrictsPhysicalStrategy = preferences.target == .physical
            && (displays.count == 1 || host.pairState != .paired)
        return (!restrictsPhysicalStrategy || (strategy != .only && strategy != .secondary))
            && (preferences.target != .physical || strategy != .secondary)
    }

    func setStrategy(_ strategy: HostDisplayStrategy) {
        preferences.strategy = strategy
    }

    var canEndStreaming: Bool {
        host.pairState == .paired
            && preferences.target == .virtual
            && (preferences.strategy == .only || preferences.strategy == .secondary)
    }

    func endStreaming() {
        guard canEndStreaming, !isEndingStreaming, !showsEndStreamingSuccess,
              let mainFrame = ControllerUtil.delegate as? MainFrameViewController else { return }
        isEndingStreaming = true
        let app = TemporaryApp()
        app.host = host
        mainFrame.quitApp(app, showLoadingFrame: false) { [weak self] success in
            guard let self else { return }
            self.isEndingStreaming = false
            guard success, !self.closed else { return }
            self.showsEndStreamingSuccess = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.showsEndStreamingSuccess = false
            }
        }
    }

    func chooseDisplay() {
        fetchDisplays(showSelection: true, canQuitAndRetry: true)
    }

    func select(_ display: FoundationHostDisplay) {
        preferences.physicalDisplayID = display.id
        preferences.physicalDisplayName = display.title
    }

    func finish() {
        guard !closed else { return }
        closed = true
        cancelQuery()
        preferences.customResolutions = resolutions.items
        preferences.selectedResolutionIndex = resolutions.selectedItem.flatMap { resolutions.items.firstIndex(of: $0) } ?? -1
        let manager = DataManager()
        manager.saveHostDisplayPreferences(preferences, for: host)
#if !os(tvOS)
        manager.saveHostClipboardPreferences(clipboardPreferences, for: host)
#endif
        let editedAddresses = Set(addresses.items)
        let addedEndpoints = Set(editedAddresses.subtracting(originalAddresses).map {
            addedAddressEndpoints[$0] ?? $0
        })
        manager.saveHostAddressPool(
            for: host, adding: addedEndpoints,
            removing: originalAddresses.subtracting(editedAddresses)
        )
    }

    private func cancelQuery() {
        requestID = UUID()
        manager?.cancelRequests()
        manager = nil
        isLoading = false
        isRecoveringDisplay = false
    }

    private func failDisplayQuery() {
        isLoading = false
        isRecoveringDisplay = false
        displayQueryFailed = true
        displays = []
    }

    private func recoverDisplays(canQuitAndRetry: Bool) {
        guard canQuitAndRetry,
              let mainFrame = ControllerUtil.delegate as? MainFrameViewController else {
            failDisplayQuery()
            return
        }
        isLoading = true
        isRecoveringDisplay = true
        let token = requestID
        let app = TemporaryApp()
        app.host = host
        mainFrame.quitApp(app, showLoadingFrame: false) { [weak self] success in
            guard let self, self.requestID == token, !self.closed else { return }
            guard success else {
                self.failDisplayQuery()
                return
            }
            // Give the host time to finish display teardown before the single retry.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.requestID == token, !self.closed else { return }
                self.fetchDisplays(showSelection: true, recovering: true)
            }
        }
    }

    private func fetchDisplays(showSelection: Bool, canQuitAndRetry: Bool = false, recovering: Bool = false) {
        cancelQuery()
        guard !closed, isFs, preferences.target == .physical else { return }
        displayQueryFailed = false
        guard host.serverCert != nil, host.activeAddress?.isEmpty == false else {
            failDisplayQuery()
            return
        }
        isLoading = true
        isRecoveringDisplay = recovering
        let token = requestID
        manager = FoundationSunUtils.fetchDisplays(for: host) { [weak self] data, error in
            guard let self, self.requestID == token, !self.closed else { return }
            self.manager = nil
            self.isLoading = false
            if error != nil {
                self.recoverDisplays(canQuitAndRetry: canQuitAndRetry)
                return
            }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["displays"] as? [[String: Any]] else {
                self.recoverDisplays(canQuitAndRetry: canQuitAndRetry)
                return
            }
            var seen = Set<String>()
            self.displays = rows.compactMap { row in
                let name = row["friendly_name"] as? String ?? ""
                let systemName = row["display_name"] as? String ?? ""
                let deviceID = row["device_id"] as? String ?? ""
                let id = deviceID.isEmpty ? systemName : deviceID
                // Foundation identifies its virtual display by this friendly name or stable alias.
                guard !id.isEmpty, row["is_virtual"] as? Bool != true,
                      name.caseInsensitiveCompare("Zako HDR") != .orderedSame,
                      id.caseInsensitiveCompare("ZakoHDR") != .orderedSame,
                      systemName.caseInsensitiveCompare("ZakoHDR") != .orderedSame,
                      seen.insert(id).inserted else { return nil }
                return FoundationHostDisplay(
                    id: id, name: name.isEmpty ? systemName : name, systemName: systemName,
                    isPrimary: row["is_primary"] as? Bool ?? false
                )
            }
            guard let first = self.displays.first else {
                self.recoverDisplays(canQuitAndRetry: canQuitAndRetry)
                return
            }
            self.isRecoveringDisplay = false
            // physicalDisplayID is the persisted display_name sent to Sunshine.
            let current = self.displays.first { $0.id == self.preferences.physicalDisplayID }
            self.select(current ?? first)
            self.showsDisplaySelection = showSelection && self.displays.count > 1
        }
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostPhysicalDisplaySelection: View {
    @ObservedObject var navigation: HostSettingsNavigation
    let displays: [FoundationHostDisplay]
    let onSelect: (FoundationHostDisplay) -> Void
    let availableSize: CGSize?
    let onDismiss: (() -> Void)?
    @SwiftUI.State private var measuredHeight: CGFloat = 0
    @Environment(\.presentationMode) private var presentationMode
    @SwiftUI.State private var model: SettingsEditableListModel<String>

    init(
        navigation: HostSettingsNavigation, displays: [FoundationHostDisplay], selectedID: String,
        availableSize: CGSize? = nil, onDismiss: (() -> Void)? = nil,
        onSelect: @escaping (FoundationHostDisplay) -> Void
    ) {
        self.navigation = navigation
        self.displays = displays
        self.onSelect = onSelect
        self.availableSize = availableSize
        self.onDismiss = onDismiss
        _model = SwiftUI.State(initialValue: SettingsEditableListModel(
            items: displays.map(\.id), isSelectable: true, selectedItem: selectedID, allowsDeselection: false
        ))
    }

    private func dismiss() {
        navigation.closeDisplays()
        if let onDismiss { onDismiss() }
        else { presentationMode.wrappedValue.dismiss() }
    }

    private var fittedWidth: CGFloat? {
        guard let availableSize else { return nil }
        let rowFont = UIFont.preferredFont(forTextStyle: .body)
        let titleFont = UIFont.preferredFont(forTextStyle: .headline)
        let longestName = displays.map {
            ($0.title as NSString).size(withAttributes: [.font: rowFont]).width
        }.max() ?? 0
        let headerWidth = ("Choose Physical Display".localized as NSString)
            .size(withAttributes: [.font: titleFont]).width
        return min(max(longestName + 112, headerWidth + 48), max(1, availableSize.width - 32))
    }

    var body: some View {
        HostSettingsNavigationScrollView(navigation: navigation, scope: .displays) {
            VStack(alignment: .leading, spacing: 20) {
                Text("Choose Physical Display").font(.headline)
                SettingsEditableList(
                    model: $model, addTitle: "", isEditing: false, onAdd: {},
                    allowsEditing: false,
                    itemTitle: { id in displays.first { $0.id == id }?.title ?? id },
                    usesMonospacedFont: false,
                    onItemTapped: { id in
                        guard let display = displays.first(where: { $0.id == id }) else { return }
                        onSelect(display)
                        dismiss()
                    },
                    navigationID: { id in "display-\(displays.firstIndex { $0.id == id } ?? 0)" },
                    navigationHighlightedID: navigation.layer == .displays ? navigation.highlightedID : nil,
                    registersNavigationAnchors: navigation.registersAnchors
                ) { EmptyView() }
            }
            .frame(maxWidth: availableSize == nil ? (PublicUtils.isTVOS ? 800 : 500) : .infinity)
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: DisplaySelectionHeightKey.self, value: geometry.size.height)
            })
        }
        .frame(width: fittedWidth)
        .frame(height: availableSize.map { min(measuredHeight > 0 ? measuredHeight : 200, max(1, $0.height - 32)) })
        .background(Color(hostSettingsSwiftUIBackground).ignoresSafeArea())
        .clipShape(RoundedRectangle(cornerRadius: availableSize == nil ? 0 : 18, style: .continuous))
        .modifier(HostSettingsDialogOutline(isEnabled: availableSize != nil))
        .onPreferenceChange(DisplaySelectionHeightKey.self) { measuredHeight = $0 }
        .onAppear { navigation.displaySelectionDidAppear() }
        .onChange(of: navigation.highlightedID) { _ in
            guard navigation.layer == .displays,
                  let index = navigation.index(prefix: "display-"), displays.indices.contains(index) else { return }
            model.toggleSelection(of: displays[index].id)
        }
#if os(tvOS)
        .onExitCommand { dismiss() }
#endif
    }
}

private struct DisplaySelectionHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A window-sized presentation keeps slider travel independent of the parent settings sheet.
@available(iOS 14.0, tvOS 14.0, *)
private struct HostResolutionOverlay: View {
    @ObservedObject var navigation: HostSettingsNavigation

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.3)
                    .ignoresSafeArea()
                    .onTapGesture { navigation.closeResolution(adding: false) }
                HostResolutionEditor(
                    navigation: navigation,
                    draft: navigation.resolutionEditor,
                    existing: navigation.store?.resolutions.items ?? [],
                    availableSize: geometry.size,
                    onCancel: { navigation.closeResolution(adding: false) },
                    onAdd: { _ in navigation.closeResolution(adding: true) }
                )
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostResolutionEditor: View {
    @ObservedObject var navigation: HostSettingsNavigation
    @ObservedObject var draft: HostResolutionDraft
    let existing: [HostCustomResolution]
    let availableSize: CGSize
    let onCancel: () -> Void
    let onAdd: (HostCustomResolution) -> Void
    @SwiftUI.State private var measuredHeight: CGFloat = 0

    private var resolution: HostCustomResolution { draft.resolution }
    private var canAdd: Bool { draft.canAdd(existing: existing) }

    private var dialogWidth: CGFloat {
        min(availableSize.width * (PublicUtils.isTVOS ? 0.5 : 0.8), max(1, availableSize.width - 32))
    }

    var body: some View {
        HostSettingsNavigationScrollView(navigation: navigation, scope: .resolutionEditor) {
            VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 20 : 12) {
                dimensionSlider("Width", value: Binding(get: { draft.width }, set: draft.setWidth), onEditingChanged: draft.editingWidth)
                    .modifier(HostSettingsNavigationRow(navigation: navigation, id: "width", layers: [.resolutionEditor], highlightOutset: 4))
                dimensionSlider("Height", value: Binding(get: { draft.height }, set: draft.setHeight))
                    .modifier(HostSettingsNavigationRow(navigation: navigation, id: "height", layers: [.resolutionEditor], highlightOutset: 4))
                if existing.contains(resolution) {
                    Text("This resolution already exists.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                HStack(spacing: 16) {
                    Spacer()
                    Button("Swap Dimensions", action: draft.swap)
                    Button("Cancel", action: onCancel)
                    Button("Add") {
                        guard canAdd else { return }
                        onAdd(resolution)
                    }
                    .disabled(!canAdd)
                }
                .font(.body.weight(.semibold))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, PublicUtils.isTVOS ? 20 : 16)
            .frame(maxWidth: .infinity)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: DisplaySelectionHeightKey.self, value: geometry.size.height)
            })
        }
        .frame(width: dialogWidth)
        .frame(height: min(measuredHeight > 0 ? measuredHeight : 240, max(1, availableSize.height - 32)))
        .background(Color(hostSettingsSwiftUIBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .modifier(HostSettingsDialogOutline())
        .onPreferenceChange(DisplaySelectionHeightKey.self) { measuredHeight = $0 }
#if os(tvOS)
        .onExitCommand(perform: onCancel)
#endif
    }

    @ViewBuilder
    private func dimensionSlider(
        _ title: String, value: Binding<Double>, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
#if os(tvOS)
        Button {} label: {
            sliderContent(title, value: value, onEditingChanged: onEditingChanged)
                .padding(12)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .onMoveCommand { direction in
            switch direction {
            case .left: value.wrappedValue -= 16
            case .right: value.wrappedValue += 16
            default: break
            }
        }
#else
        sliderContent(title, value: value, onEditingChanged: onEditingChanged)
#endif
    }

    private func sliderContent(
        _ title: String, value: Binding<Double>, onEditingChanged: @escaping (Bool) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title.localized)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(value.wrappedValue))")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .foregroundColor(.secondary)
            }
            SettingsSlider(
                value: value, in: 256...3840, onEditingChanged: onEditingChanged,
                containerWidth: dialogWidth - (PublicUtils.isTVOS ? 72 : 48)
            )
        }
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct HostSettingsWindowReader: UIViewRepresentable {
    let onDimensionsChanged: (CMVideoDimensions) -> Void

    func makeUIView(context: Context) -> WindowView {
        let view = WindowView()
        view.isUserInteractionEnabled = false
        view.onDimensionsChanged = onDimensionsChanged
        return view
    }

    func updateUIView(_ uiView: WindowView, context: Context) {
        uiView.onDimensionsChanged = onDimensionsChanged
    }

    final class WindowView: UIView {
        var onDimensionsChanged: ((CMVideoDimensions) -> Void)?
        private var lastWidth: Int32 = 0
        private var lastHeight: Int32 = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportDimensions()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportDimensions()
        }

        private func reportDimensions() {
            guard let window else { return }
            let dimensions = PublicUtils.windowResolution(for: window)
            guard dimensions.width != lastWidth || dimensions.height != lastHeight else { return }
            lastWidth = dimensions.width
            lastHeight = dimensions.height
            DispatchQueue.main.async { [weak self] in
                self?.onDimensionsChanged?(dimensions)
            }
        }
    }
}
