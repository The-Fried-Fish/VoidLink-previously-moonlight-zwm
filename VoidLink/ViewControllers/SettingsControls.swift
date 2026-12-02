//
//  SettingsControls.swift
//  VoidLink
//
//  Created by True砖家 on 2026/9/5.
//  Copyright © 2026 True砖家 on Bilibili. All rights reserved.
//


import SwiftUI
import UIKit

let usesSwiftUISettingsPicker = PublicUtils.isTVOS
let usesSwiftUISettingsSlider = PublicUtils.isTVOS
let usesSwiftUISettingsToggle = PublicUtils.isTVOS
private let settingsProgressSliderHeight: CGFloat = 45
private let settingsIOSSliderHeight: CGFloat = {
    let height = UISegmentedControl(items: ["", ""]).intrinsicContentSize.height
    return height > 0 ? height : 32
}()
private let settingsTVOSPickerScale: CGFloat = 0.6
private let settingsTVOSPickerVisualHeight: CGFloat = 56

private let settingsTVOSToggleScale: CGFloat = PublicUtils.tvOS26Aavailable ? 0.7 : 0.475

final class SettingsControlAnimationWake {
    private static let shared = SettingsControlAnimationWake()
    private var wakeView: UIView?
    private var toggled = false

    static func wake(attachedTo view: UIView) {
        shared.wakeView(attachedTo: view)
    }

    private func wakeView(attachedTo view: UIView) {
        let container = view.window ?? view
        let wakeView = preparedWakeView(in: container)

        toggled.toggle()
        UIView.animate(
            withDuration: 0.6,
            delay: 0,
            options: [.allowUserInteraction, .beginFromCurrentState],
            animations: {
                wakeView.alpha = self.toggled ? 0.002 : 0.001
            }
        )
    }

    private func preparedWakeView(in container: UIView) -> UIView {
        if let wakeView, wakeView.superview === container {
            return wakeView
        }

        wakeView?.removeFromSuperview()

        let wakeView = UIView(frame: CGRect(x: -2, y: -2, width: 1, height: 1))
        wakeView.isUserInteractionEnabled = false
        wakeView.backgroundColor = .black
        wakeView.alpha = 0.001
        container.addSubview(wakeView)
        self.wakeView = wakeView
        return wakeView
    }
}

@available(iOS 14.0, tvOS 14.0, *)
extension View {
    @ViewBuilder
    func settingsTint(_ color: Color?) -> some View {
        if let color {
            if #available(iOS 15.0, *) { tint(color) } else { accentColor(color) }
        } else {
            self
        }
    }
}

/// A selectable option used by the settings picker abstraction.
struct SettingsPickerOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var isEnabled = true

    var id: Value { value }
}

/// Runtime picker selection semantics shared by every SettingsPicker backend.
/// Callers can operate by selected index without knowing how an option maps to
/// the stored value or whether the rendered control is UIKit or SwiftUI.
struct SettingsPickerSelectionModel<Value: Hashable> {
    let selection: Binding<Value>
    let previousSelectedIndexBinding: Binding<Int>?
    let options: [SettingsPickerOption<Value>]

    var selectedIndex: Int {
        options.firstIndex { $0.value == selection.wrappedValue } ?? UISegmentedControl.noSegment
    }

    var previousSelectedIndex: Int {
        previousSelectedIndexBinding?.wrappedValue ?? UISegmentedControl.noSegment
    }

    var maximumSelectableIndex: Int? {
        options.lastIndex { $0.isEnabled }
    }

    func option(for value: Value) -> SettingsPickerOption<Value>? {
        options.first { $0.value == value }
    }

    func publishPreviousSelectedIndex(_ index: Int) {
        guard index != UISegmentedControl.noSegment else { return }
        previousSelectedIndexBinding?.wrappedValue = index
    }

    @discardableResult
    func setSelectedIndex(_ index: Int, publishPreviousSelection: Bool = false) -> Bool {
        guard options.indices.contains(index),
              options[index].isEnabled else { return false }
        if publishPreviousSelection {
            publishPreviousSelectedIndex(selectedIndex)
        }
        selection.wrappedValue = options[index].value
        return true
    }
}

extension Array {
    func setEnabled<Value: Hashable>(_ isEnabled: Bool, forIndex index: Int) -> [SettingsPickerOption<Value>]
    where Element == SettingsPickerOption<Value> {
        enumerated().map { optionIndex, option in
            var option = option
            if optionIndex == index {
                option.isEnabled = isEnabled
            }
            return option
        }
    }
}

enum SettingsPickerWidthDistribution: Equatable {
    case equal
    case proportionalToContent
}

/// Shared settings picker. iOS uses UISegmentedControl and tvOS uses SwiftUI Picker.
@available(iOS 14.0, *)
struct SettingsPicker<Value: Hashable>: View {
    @Binding var selection: Value
    /// The UIKit extension's `previousSelectedSegmentIndex`, surfaced to an
    /// owner that needs rollback state for an item action.
    var previousSelectedIndex: Binding<Int>?
    let options: [SettingsPickerOption<Value>]
    var isEnabled = true
    var isUserInteractionEnabled = true
    var widthDistribution: SettingsPickerWidthDistribution = .equal
    var onDisabledOptionTapped: ((Value) -> Void)?
    /// Runs before a user-originated value is committed.
    var onSelectionChanging: ((Int, Value) -> Void)?
    /// Gives an iOS owner the backing control when it must reproduce UIKit's
    /// selected-index + `sendActions(for: .valueChanged)` behavior.
    var onControlResolved: ((UISegmentedControl?) -> Void)?
    var containerWidth: CGFloat?
    /// Scales the tvOS SwiftUI picker and its text to this height while preserving containerWidth.
    /// Nil keeps the default 56-point height and 0.6 scale.
    var containerHeight: CGFloat?
    /// Apply the settings menu's custom selected-segment fill.
    var fillsSelectedSegment = true

    init(
        selection: Binding<Value>,
        previousSelectedIndex: Binding<Int>? = nil,
        options: [SettingsPickerOption<Value>],
        isEnabled: Bool = true,
        isUserInteractionEnabled: Bool = true,
        widthDistribution: SettingsPickerWidthDistribution = .equal,
        onDisabledOptionTapped: ((Value) -> Void)? = nil,
        onSelectionChanging: ((Int, Value) -> Void)? = nil,
        onControlResolved: ((UISegmentedControl?) -> Void)? = nil,
        containerWidth: CGFloat? = nil,
        containerHeight: CGFloat? = nil,
        fillsSelectedSegment: Bool = true
    ) {
        _selection = selection
        self.previousSelectedIndex = previousSelectedIndex
        self.options = options
        self.isEnabled = isEnabled
        self.isUserInteractionEnabled = isUserInteractionEnabled
        self.widthDistribution = widthDistribution
        self.onDisabledOptionTapped = onDisabledOptionTapped
        self.onSelectionChanging = onSelectionChanging
        self.onControlResolved = onControlResolved
        self.containerWidth = containerWidth
        self.containerHeight = containerHeight
        self.fillsSelectedSegment = fillsSelectedSegment
    }

    var body: some View {
        if usesSwiftUISettingsPicker {
            SettingsSwiftUISegmentedPicker(
                selection: $selection,
                previousSelectedIndex: previousSelectedIndex,
                options: options,
                isEnabled: isEnabled,
                isUserInteractionEnabled: isUserInteractionEnabled,
                onDisabledOptionTapped: onDisabledOptionTapped,
                onSelectionChanging: onSelectionChanging,
                containerWidth: containerWidth,
                containerHeight: containerHeight,
                fillsSelectedSegment: fillsSelectedSegment
            )
            .onAppear {
                onControlResolved?(nil)
            }
        } else {
            SettingsIOSSegmentedPicker(
                selection: $selection,
                previousSelectedIndex: previousSelectedIndex,
                options: options,
                isEnabled: isEnabled,
                isUserInteractionEnabled: isUserInteractionEnabled,
                widthDistribution: widthDistribution,
                onDisabledOptionTapped: onDisabledOptionTapped,
                onSelectionChanging: onSelectionChanging,
                onControlResolved: onControlResolved,
                selectedTintColor: fillsSelectedSegment ? ThemeManager.appSecondaryColor : nil,
                interfaceStyle: fillsSelectedSegment ? ThemeManager.userInterfaceStyle() : .unspecified
            )
        }
    }
}

/// Settings-facing slider abstraction. iOS/iPadOS uses UISlider so scroll-time
/// interaction culling can toggle the backing UIControl without rebuilding
/// SwiftUI body. tvOS keeps a read-only system ProgressView.
@available(iOS 14.0, tvOS 14.0, *)
struct SettingsSlider: View {
    /// Same 2% range step for controller input in Settings Menu and Host Settings.
    static func controllerValue(_ value: Double, in range: ClosedRange<Double>, forward: Bool) -> Double {
        let delta = (range.upperBound - range.lowerBound) * 0.02
        return min(range.upperBound, max(range.lowerBound, value + (forward ? delta : -delta)))
    }

    @Binding var value: Double
    let range: ClosedRange<Double>
    var isEnabled: Bool
    var isUserInteractionEnabled: Bool
    var onEditingChanged: (Bool) -> Void
    var onControlResolved: ((UIControl?) -> Void)?
    var containerWidth: CGFloat?

    init(
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        isEnabled: Bool = true,
        isUserInteractionEnabled: Bool = true,
        onEditingChanged: @escaping (Bool) -> Void = { _ in },
        onControlResolved: ((UIControl?) -> Void)? = nil,
        containerWidth: CGFloat? = nil
    ) {
        _value = value
        self.range = range
        self.isEnabled = isEnabled
        self.isUserInteractionEnabled = isUserInteractionEnabled
        self.onEditingChanged = onEditingChanged
        self.onControlResolved = onControlResolved
        self.containerWidth = containerWidth
    }

    var body: some View {
#if os(tvOS)
        SettingsProgressSlider(
            value: value,
            range: range,
            isEnabled: isEnabled,
            onControlResolved: onControlResolved,
            containerWidth: containerWidth
        )
#else
        if usesSwiftUISettingsSlider {
            SettingsProgressSlider(
                value: value,
                range: range,
                isEnabled: isEnabled,
                onControlResolved: onControlResolved,
                containerWidth: containerWidth
            )
        } else {
            SettingsIOSSlider(
                value: $value,
                in: range,
                isEnabled: isEnabled,
                isUserInteractionEnabled: isUserInteractionEnabled,
                onEditingChanged: onEditingChanged,
                onControlResolved: onControlResolved
            )
            .frame(height: settingsIOSSliderHeight, alignment: .center)
        }
#endif
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct SettingsProgressSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let isEnabled: Bool
    let onControlResolved: ((UIControl?) -> Void)?
    let containerWidth: CGFloat?

    var body: some View {
        VStack {
            ProgressView(
                value: min(max(value, range.lowerBound), range.upperBound) - range.lowerBound,
                total: max(range.upperBound - range.lowerBound, .leastNonzeroMagnitude)
            )
            .progressViewStyle(LinearProgressViewStyle())
            .accentColor(Color(ThemeManager.appSecondaryColor))
        }
        .frame(width: containerWidth, alignment: .center)
        .frame(height: settingsProgressSliderHeight, alignment: .center)
        .opacity(isEnabled ? 1 : 0.46)
        .onAppear {
            onControlResolved?(nil)
        }
        .onDisappear {
            onControlResolved?(nil)
        }
    }
}

#if !os(tvOS)
@available(iOS 14.0, *)
private struct SettingsIOSSlider: UIViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let isEnabled: Bool
    let isUserInteractionEnabled: Bool
    let onEditingChanged: (Bool) -> Void
    let onControlResolved: ((UIControl?) -> Void)?

    init(
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        isEnabled: Bool,
        isUserInteractionEnabled: Bool,
        onEditingChanged: @escaping (Bool) -> Void,
        onControlResolved: ((UIControl?) -> Void)?
    ) {
        _value = value
        self.range = range
        self.isEnabled = isEnabled
        self.isUserInteractionEnabled = isUserInteractionEnabled
        self.onEditingChanged = onEditingChanged
        self.onControlResolved = onControlResolved
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.isContinuous = true
        slider.setContentHuggingPriority(.defaultLow, for: .vertical)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        slider.addTarget(
            context.coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        slider.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingBegan(_:)),
            for: .touchDown
        )
        slider.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingEnded(_:)),
            for: [.touchUpInside, .touchUpOutside, .touchCancel]
        )
        updateUIView(slider, context: context)
        onControlResolved?(slider)
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        let minimumValue = Float(range.lowerBound)
        let maximumValue = Float(range.upperBound)
        if slider.minimumValue != minimumValue {
            slider.minimumValue = minimumValue
        }
        if slider.maximumValue != maximumValue {
            slider.maximumValue = maximumValue
        }
        let clampedValue = Float(min(max(value, range.lowerBound), range.upperBound))
        if !slider.isTracking && abs(slider.value - clampedValue) > .ulpOfOne {
            slider.value = clampedValue
        }
        if slider.isEnabled != isEnabled {
            slider.isEnabled = isEnabled
        }
        if slider.isUserInteractionEnabled != isUserInteractionEnabled {
            slider.isUserInteractionEnabled = isUserInteractionEnabled
        }
        if slider.minimumTrackTintColor != ThemeManager.appSecondaryColor {
            slider.minimumTrackTintColor = ThemeManager.appSecondaryColor
        }
    }

    static func dismantleUIView(_ slider: UISlider, coordinator: Coordinator) {
        coordinator.parent.onControlResolved?(nil)
    }

    final class Coordinator: NSObject {
        var parent: SettingsIOSSlider

        init(parent: SettingsIOSSlider) {
            self.parent = parent
        }

        @objc func valueChanged(_ slider: UISlider) {
            guard parent.isEnabled, parent.isUserInteractionEnabled else { return }
            parent.value = Double(slider.value)
        }

        @objc func editingBegan(_ slider: UISlider) {
            guard parent.isEnabled, parent.isUserInteractionEnabled else { return }
            parent.onEditingChanged(true)
        }

        @objc func editingEnded(_ slider: UISlider) {
            guard parent.isEnabled, parent.isUserInteractionEnabled else { return }
            parent.onEditingChanged(false)
        }
    }
}
#endif

@available(iOS 14.0, tvOS 14.0, *)
private struct SettingsSwiftUISegmentedPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let previousSelectedIndex: Binding<Int>?
    let options: [SettingsPickerOption<Value>]
    let isEnabled: Bool
    let isUserInteractionEnabled: Bool
    let onDisabledOptionTapped: ((Value) -> Void)?
    let onSelectionChanging: ((Int, Value) -> Void)?
    let containerWidth: CGFloat?
    let containerHeight: CGFloat?
    let fillsSelectedSegment: Bool

    var body: some View {
        let visualWidth = containerWidth ?? 700
        let visualHeight = containerHeight ?? settingsTVOSPickerVisualHeight
        let scale = settingsTVOSPickerScale * visualHeight / settingsTVOSPickerVisualHeight
        let sourceWidth = visualWidth / scale
        let sourceHeight = settingsTVOSPickerVisualHeight / settingsTVOSPickerScale
        let pickerSelection = pickerSelectionModel

        Picker(
            "",
            selection: Binding(
                get: { selection },
                set: { newValue in
                    guard isEnabled, isUserInteractionEnabled else { return }
                    let previousIndex = pickerSelection.selectedIndex
                    guard pickerSelection.option(for: newValue)?.isEnabled == true else {
                        onDisabledOptionTapped?(newValue)
                        return
                    }

                    if let onSelectionChanging {
                        onSelectionChanging(previousIndex, newValue)
                    } else {
                        pickerSelection.publishPreviousSelectedIndex(previousIndex)
                        selection = newValue
                    }
                }
            )
        ) {
            ForEach(options) { option in
                Text(option.title)
                    .tag(option.value)
                    .opacity(option.isEnabled ? 1 : 0.46)
            }
        }
        .pickerStyle(SegmentedPickerStyle())
        .settingsTint(fillsSelectedSegment ? Color(ThemeManager.appSecondaryColor) : nil)
        .labelsHidden()
        .disabled(!isEnabled)
        .allowsHitTesting(isUserInteractionEnabled)
        .frame(width: sourceWidth, height: sourceHeight)
        .scaleEffect(scale)
        .frame(width: visualWidth, height: visualHeight)
    }

    private var pickerSelectionModel: SettingsPickerSelectionModel<Value> {
        SettingsPickerSelectionModel(
            selection: $selection,
            previousSelectedIndexBinding: previousSelectedIndex,
            options: options
        )
    }
}

/// Settings-facing toggle abstraction. iOS keeps the system UISwitch visuals,
/// while the tap target is driven by a UIButton just like SettingsInfoButtonControl.
/// This avoids SwiftUI Toggle gesture arbitration with the settings ScrollView and
/// favorite long-press recognizer.
@available(iOS 14.0, tvOS 14.0, *)
struct SettingsToggle: View {
    @Binding var isOn: Bool
    var isEnabled = true
    var isUserInteractionEnabled = true
    var onControlResolved: ((UIControl?) -> Void)?

    init(
        isOn: Binding<Bool>,
        isEnabled: Bool = true,
        isUserInteractionEnabled: Bool = true,
        onControlResolved: ((UIControl?) -> Void)? = nil
    ) {
        _isOn = isOn
        self.isEnabled = isEnabled
        self.isUserInteractionEnabled = isUserInteractionEnabled
        self.onControlResolved = onControlResolved
    }

    var body: some View {
#if os(tvOS)
        SettingsSwiftUIToggle(
            isOn: $isOn,
            isEnabled: isEnabled,
            onControlResolved: onControlResolved
        )
#else
        if usesSwiftUISettingsToggle {
            SettingsSwiftUIToggle(
                isOn: $isOn,
                isEnabled: isEnabled,
                onControlResolved: onControlResolved
            )
        } else {
            SettingsIOSButtonSwitch(
                isOn: $isOn,
                isEnabled: isEnabled,
                isUserInteractionEnabled: isUserInteractionEnabled,
                onControlResolved: onControlResolved
            )
        }
#endif
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private struct SettingsSwiftUIToggle: View {
    @Binding var isOn: Bool
    let isEnabled: Bool
    let onControlResolved: ((UIControl?) -> Void)?

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.46)
            .scaleEffect(settingsTVOSToggleScale)
            .onAppear {
                onControlResolved?(nil)
            }
            .onDisappear {
                onControlResolved?(nil)
            }
    }
}

#if !os(tvOS)
@available(iOS 14.0, *)
private struct SettingsIOSButtonSwitch: UIViewRepresentable {
    @Binding var isOn: Bool
    let isEnabled: Bool
    let isUserInteractionEnabled: Bool
    let onControlResolved: ((UIControl?) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> SwitchContainerView {
        let view = SwitchContainerView()
        view.button.addTarget(
            context.coordinator,
            action: #selector(Coordinator.tapped(_:)),
            for: .touchUpInside
        )
        view.button.adjustsImageWhenHighlighted = false
        view.button.accessibilityIdentifier = "settingsSwitchTapTarget"
        updateUIView(view, context: context)
        onControlResolved?(view.button)
        return view
    }

    func updateUIView(_ view: SwitchContainerView, context: Context) {
        context.coordinator.parent = self
        if view.uiSwitch.isOn != isOn {
            view.uiSwitch.setOn(isOn, animated: false)
        }
        if view.uiSwitch.isEnabled != isEnabled {
            view.uiSwitch.isEnabled = isEnabled
        }
        if view.uiSwitch.isUserInteractionEnabled {
            view.uiSwitch.isUserInteractionEnabled = false
        }
        if view.button.isEnabled != isEnabled {
            view.button.isEnabled = isEnabled
        }
        if view.button.isUserInteractionEnabled != isUserInteractionEnabled {
            view.button.isUserInteractionEnabled = isUserInteractionEnabled
        }
    }

    static func dismantleUIView(_ view: SwitchContainerView, coordinator: Coordinator) {
        coordinator.parent.onControlResolved?(nil)
    }

    final class Coordinator: NSObject {
        var parent: SettingsIOSButtonSwitch

        init(parent: SettingsIOSButtonSwitch) {
            self.parent = parent
        }

        @objc func tapped(_ sender: UIButton) {
            guard parent.isEnabled,
                  parent.isUserInteractionEnabled,
                  let container = sender.superview as? SwitchContainerView else { return }
            let newValue = !parent.isOn
            container.uiSwitch.setOn(newValue, animated: true)
            parent.isOn = newValue
        }
    }

    final class SwitchContainerView: UIView {
        let uiSwitch = UISwitch()
        let button = UIButton(type: .custom)

        override init(frame: CGRect) {
            super.init(frame: frame)

            uiSwitch.translatesAutoresizingMaskIntoConstraints = false
            button.translatesAutoresizingMaskIntoConstraints = false
            button.backgroundColor = .clear

            addSubview(uiSwitch)
            addSubview(button)

            NSLayoutConstraint.activate([
                uiSwitch.leadingAnchor.constraint(equalTo: leadingAnchor),
                uiSwitch.centerYAnchor.constraint(equalTo: centerYAnchor),
                button.leadingAnchor.constraint(equalTo: leadingAnchor),
                button.trailingAnchor.constraint(equalTo: trailingAnchor),
                button.topAnchor.constraint(equalTo: topAnchor),
                button.bottomAnchor.constraint(equalTo: bottomAnchor),
                heightAnchor.constraint(greaterThanOrEqualTo: uiSwitch.heightAnchor)
            ])
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var intrinsicContentSize: CGSize {
            uiSwitch.intrinsicContentSize
        }
    }
}
#endif

@available(iOS 14.0, *)
private struct SettingsIOSSegmentedPicker<Value: Hashable>: UIViewRepresentable {
    @Binding var selection: Value
    let previousSelectedIndex: Binding<Int>?
    let options: [SettingsPickerOption<Value>]
    let isEnabled: Bool
    let isUserInteractionEnabled: Bool
    let widthDistribution: SettingsPickerWidthDistribution
    let onDisabledOptionTapped: ((Value) -> Void)?
    let onSelectionChanging: ((Int, Value) -> Void)?
    let onControlResolved: ((UISegmentedControl?) -> Void)?
    let selectedTintColor: UIColor?
    let interfaceStyle: UIUserInterfaceStyle

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UISegmentedControl {
        UISegmentedControl.installPreviousSelectionTracking()
        let segmentedControl = UISegmentedControl()
        segmentedControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        segmentedControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        segmentedControl.addTarget(
            context.coordinator,
            action: #selector(Coordinator.selectionChanged(_:)),
            for: .valueChanged
        )
        update(segmentedControl, coordinator: context.coordinator, rebuild: true)
        onControlResolved?(segmentedControl)
        return segmentedControl
    }

    func updateUIView(_ segmentedControl: UISegmentedControl, context: Context) {
        context.coordinator.parent = self
        let newValues = options.map(\.value)
        let newTitles = options.map(\.title)
        let rebuild = context.coordinator.values != newValues || context.coordinator.titles != newTitles
        update(segmentedControl, coordinator: context.coordinator, rebuild: rebuild)
    }

    private func update(_ segmentedControl: UISegmentedControl, coordinator: Coordinator, rebuild: Bool) {
        if rebuild {
            segmentedControl.removeAllSegments()
            for (index, option) in options.enumerated() {
                segmentedControl.insertSegment(withTitle: option.title, at: index, animated: false)
            }
            coordinator.values = options.map(\.value)
            coordinator.titles = options.map(\.title)
        }

        if coordinator.isEnabled != isEnabled {
            segmentedControl.isEnabled = isEnabled
            coordinator.isEnabled = isEnabled
        }
        if coordinator.isUserInteractionEnabled != isUserInteractionEnabled {
            segmentedControl.isUserInteractionEnabled = isUserInteractionEnabled
            coordinator.isUserInteractionEnabled = isUserInteractionEnabled
        }
        let apportionsSegmentWidthsByContent = widthDistribution == .proportionalToContent
        if coordinator.apportionsSegmentWidthsByContent != apportionsSegmentWidthsByContent {
            segmentedControl.apportionsSegmentWidthsByContent = apportionsSegmentWidthsByContent
            coordinator.apportionsSegmentWidthsByContent = apportionsSegmentWidthsByContent
        }
        if coordinator.interfaceStyle != interfaceStyle {
            segmentedControl.overrideUserInterfaceStyle = interfaceStyle
            coordinator.interfaceStyle = interfaceStyle
        }
        coordinator.updateDisabledOptionTapRecognizer(on: segmentedControl)
        if coordinator.tintColor != selectedTintColor {
            segmentedControl.tintColor = selectedTintColor
            coordinator.tintColor = selectedTintColor
        }
        if coordinator.selectedTintColor != selectedTintColor {
            segmentedControl.selectedSegmentTintColor = .clear
            segmentedControl.selectedSegmentTintColor = selectedTintColor
            coordinator.selectedTintColor = selectedTintColor
        }
        let optionEnabledStates = options.map(\.isEnabled)
        if rebuild || coordinator.optionEnabledStates != optionEnabledStates {
            for (index, option) in options.enumerated() {
                segmentedControl.setEnabled(option.isEnabled, forSegmentAt: index)
            }
            coordinator.optionEnabledStates = optionEnabledStates
        }

        let selectedIndex = options.firstIndex { $0.value == selection } ?? UISegmentedControl.noSegment
        if segmentedControl.selectedSegmentIndex != selectedIndex {
            segmentedControl.selectedSegmentIndex = selectedIndex
        }
    }

    final class Coordinator: NSObject {
        var parent: SettingsIOSSegmentedPicker
        var values: [Value] = []
        var titles: [String] = []
        var optionEnabledStates: [Bool] = []
        var isEnabled: Bool?
        var isUserInteractionEnabled: Bool?
        var apportionsSegmentWidthsByContent: Bool?
        var interfaceStyle: UIUserInterfaceStyle?
        var tintColor: UIColor?
        var selectedTintColor: UIColor?
        private weak var disabledOptionTapRecognizer: UITapGestureRecognizer?

        init(parent: SettingsIOSSegmentedPicker) {
            self.parent = parent
        }

        func updateDisabledOptionTapRecognizer(on segmentedControl: UISegmentedControl) {
            let needsRecognizer = parent.onDisabledOptionTapped != nil &&
                parent.options.contains { !$0.isEnabled }
            if needsRecognizer {
                if disabledOptionTapRecognizer == nil {
                    let recognizer = UITapGestureRecognizer(
                        target: self,
                        action: #selector(segmentTapped(_:))
                    )
                    recognizer.cancelsTouchesInView = false
                    segmentedControl.addGestureRecognizer(recognizer)
                    disabledOptionTapRecognizer = recognizer
                }
            } else if let recognizer = disabledOptionTapRecognizer {
                segmentedControl.removeGestureRecognizer(recognizer)
                disabledOptionTapRecognizer = nil
            }
        }

        @objc func selectionChanged(_ sender: UISegmentedControl) {
            guard values.indices.contains(sender.selectedSegmentIndex) else { return }
            let value = values[sender.selectedSegmentIndex]
            guard parent.options.first(where: { $0.value == value })?.isEnabled == true else {
                restoreBindingSelection(in: sender)
                return
            }

            let previousIndex = sender.previousSelectedSegmentIndex
            if let onSelectionChanging = parent.onSelectionChanging {
                onSelectionChanging(previousIndex, value)
            } else {
                parent.pickerSelectionModel.publishPreviousSelectedIndex(previousIndex)
                parent.selection = value
            }
            if parent.selection != value {
                restoreBindingSelection(in: sender)
            }
        }

        @objc func segmentTapped(_ recognizer: UITapGestureRecognizer) {
            guard let segmentedControl = recognizer.view as? UISegmentedControl,
                  !values.isEmpty else { return }
            let visualIndex = min(
                Int(recognizer.location(in: segmentedControl).x /
                    max(segmentedControl.bounds.width / CGFloat(values.count), 1)),
                values.count - 1
            )
            let index = segmentedControl.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? values.count - visualIndex - 1
                : visualIndex
            guard values.indices.contains(index),
                  parent.options[index].isEnabled == false else { return }
            parent.onDisabledOptionTapped?(values[index])
        }

        private func restoreBindingSelection(in segmentedControl: UISegmentedControl) {
            let selectedIndex = values.firstIndex { $0 == parent.selection }
                ?? UISegmentedControl.noSegment
            segmentedControl.selectedSegmentIndex = selectedIndex
        }
    }

    private var pickerSelectionModel: SettingsPickerSelectionModel<Value> {
        SettingsPickerSelectionModel(
            selection: $selection,
            previousSelectedIndexBinding: previousSelectedIndex,
            options: options
        )
    }
}

#if os(tvOS)
@available(tvOS 14.0, *)
private struct SettingsTVOSListButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        // tvOS navigation highlights come exclusively from ControllerNavigator.
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
#endif

/// Values and optional single selection for an editable settings list.
struct SettingsEditableListModel<Item: Hashable> {
    var items: [Item]
    var isSelectable: Bool
    var allowsDeselection: Bool
    private var selectedValue: Item?

    var selectedItem: Item? {
        guard isSelectable, let selectedValue, items.contains(selectedValue) else { return nil }
        return selectedValue
    }

    init(items: [Item], isSelectable: Bool = false, selectedItem: Item? = nil, allowsDeselection: Bool = true) {
        self.items = items
        self.isSelectable = isSelectable
        self.allowsDeselection = allowsDeselection
        selectedValue = selectedItem
    }

    mutating func toggleSelection(of item: Item) {
        guard isSelectable, items.contains(item) else { return }
        selectedValue = selectedItem == item && allowsDeselection ? nil : item
    }

    mutating func remove(_ item: Item) {
        items.removeAll { $0 == item }
        if selectedValue == item {
            selectedValue = nil
        }
    }
}

/// Editable rows with a shared add affordance and caller-provided inline editor.
@available(iOS 14.0, tvOS 14.0, *)
struct SettingsEditableList<Item: Hashable, EditorContent: View>: View {
    @Binding var model: SettingsEditableListModel<Item>
    let addTitle: String
    let isEditing: Bool
    let onAdd: () -> Void
    var allowsEditing = true
    var canRemove: (Item) -> Bool = { _ in true }
    var itemTitle: (Item) -> String = { String(describing: $0) }
    var usesMonospacedFont = true
    var onItemTapped: ((Item) -> Void)? = nil
    var navigationID: ((Item) -> String)? = nil
    var addNavigationID: String? = nil
    var navigationHighlightedID: String? = nil
    var registersNavigationAnchors = false
    @ViewBuilder var editor: () -> EditorContent

    private var rowHeight: CGFloat { PublicUtils.isTVOS ? 88 : 44 }
    private var rowTextStyle: Font.TextStyle { PublicUtils.isNonFoldableIPhone ? .subheadline : .body }
    private let checkmarkIconWeight: Font.Weight = .semibold
    private let removeIconWeight: Font.Weight = .medium

    var body: some View {
        VStack(spacing: 0) {
            ForEach(model.items, id: \.self) { item in
                let isSelected = model.selectedItem == item
                HStack {
                    if model.isSelectable {
                        Button {
                            model.toggleSelection(of: item)
                            onItemTapped?(item)
                        } label: {
                            Text(itemTitle(item))
                                .font(.system(rowTextStyle, design: usesMonospacedFont ? .monospaced : .default))
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                                .contentShape(Rectangle())
                        }
#if os(tvOS)
                        .buttonStyle(SettingsTVOSListButtonStyle())
#else
                        .buttonStyle(PlainButtonStyle())
#endif
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    } else {
                        Text(itemTitle(item))
                            .font(.system(rowTextStyle, design: usesMonospacedFont ? .monospaced : .default))
                        Spacer()
                    }
                    if allowsEditing && (isSelected || canRemove(item)) {
                        Button {
                            if isSelected {
                                model.toggleSelection(of: item)
                            } else {
                                guard canRemove(item) else { return }
                                model.remove(item)
                            }
                        } label: {
                            entryIndicator(isSelected: isSelected)
                        }
                        .disabled(!isSelected && !canRemove(item))
#if os(tvOS)
                        .buttonStyle(SettingsTVOSListButtonStyle())
#else
                        .buttonStyle(PlainButtonStyle())
#endif
                        .accessibilityLabel(isSelected ? Text("Deselect \(itemTitle(item))") : Text("Remove \(itemTitle(item))"))
                    } else if !allowsEditing {
                        entryIndicator(isSelected: true)
                            .opacity(isSelected ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, PublicUtils.isTVOS ? 16 : 5)
                .frame(minHeight: rowHeight)
                .modifier(SettingsListNavigationRow(
                    id: navigationID?(item), highlightedID: navigationHighlightedID,
                    registersAnchor: registersNavigationAnchors
                ))
                Rectangle()
                    .fill(Color(ThemeManager.hostCardSeparatorColor))
                    .frame(height: 1 / PublicUtils.currentScreen.scale)
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
            }
            if isEditing && allowsEditing {
                editor()
            } else if allowsEditing {
                Button(action: onAdd) {
                    Label(addTitle.localized, systemImage: "plus.circle")
                        .font(.system(rowTextStyle).weight(.medium))
                        .foregroundColor(Color(ThemeManager.appPrimaryColor))
                        .frame(maxWidth: .infinity, minHeight: PublicUtils.isTVOS ? rowHeight - 8 : rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .padding(.horizontal, PublicUtils.isTVOS ? 8 : 16)
                }
#if os(tvOS)
                .buttonStyle(SettingsTVOSListButtonStyle())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
#else
                .buttonStyle(PlainButtonStyle())
#endif
                .modifier(SettingsListNavigationRow(
                    id: addNavigationID, highlightedID: navigationHighlightedID,
                    registersAnchor: registersNavigationAnchors
                ))
            }
        }
#if os(tvOS)
        .padding(.vertical, 8)
#endif
    }
    private func entryIndicator(isSelected: Bool) -> some View {
        Image(systemName: isSelected ? "checkmark.circle" : "minus.circle")
            .font(.system(rowTextStyle).weight(isSelected ? checkmarkIconWeight : removeIconWeight))
            .foregroundColor(isSelected ? Color(ThemeManager.appGreenColor) : .secondary)
            .frame(width: PublicUtils.isTVOS ? 52 : rowHeight, height: PublicUtils.isTVOS ? 52 : rowHeight)
    }

}

@available(iOS 14.0, tvOS 14.0, *)
private struct SettingsListNavigationRow: ViewModifier {
    let id: String?
    let highlightedID: String?
    let registersAnchor: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if let id {
            content.controllerNavigationHighlight(
                isHighlighted: highlightedID == id,
                style: .init(cornerRadius: PublicUtils.isTVOS && !PublicUtils.tvOS26Aavailable ? 14 : 8)
            )
                .controllerNavigationAnchor(id: id, registersAnchor: registersAnchor)
                .id(id)
        } else {
            content
        }
    }
}

/// Shared editor layout. Validation and committing values belong to the caller.
@available(iOS 14.0, tvOS 14.0, *)
struct SettingsListEditor<Fields: View>: View {
    let canAdd: Bool
    let onCancel: () -> Void
    let onAdd: () -> Void
    @ViewBuilder var fields: () -> Fields

    var body: some View {
        HStack(spacing: 8) {
            fields()
#if os(iOS)
                .textFieldStyle(RoundedBorderTextFieldStyle())
#endif
            Button("Cancel", action: onCancel)
            Button("Add", action: onAdd)
                .disabled(!canAdd)
        }
        .padding(12)
    }
}
