//
//  GamingWidget.swift
//  VoidLink
//
//  Created by True砖家 on 2026/12/3.
//  Copyright © 2026 True砖家 @ Bilibili. All rights reserved.
//


import UIKit

@objc enum GamingWidgetStyle: Int, CaseIterable, Codable {
    case minimal = 0
    case brokenRing = 1
    case dark = 2
    case typeZ = 3
    case wheel = 4
    case highlightGrid = 5
    case recessedDpad = 6

    var hidden: Bool {
        switch self {
        case .minimal, .brokenRing, .dark, .wheel, .highlightGrid, .recessedDpad: return false
        case .typeZ: return PublicUtils.isProductionBuild
        }
    }

    static var visibleCases: [GamingWidgetStyle] { allCases.filter { !$0.hidden } }

    var defaults: GamingWidgetStyleDefaults {
        let result: GamingWidgetStyleDefaults
        switch self {
        case .recessedDpad: result = GamingWidgetStyleDefaults(sensitivity: 0, alpha: 0.31, componentSizeFactor: 3.23)
        case .highlightGrid: result = GamingWidgetStyleDefaults(sensitivity: 0, alpha: 0.5, componentSizeFactor: 2.88)
        case .minimal: result = GamingWidgetStyleDefaults(sensitivity: 0.58, alpha: -1, componentSizeFactor: 0.85)
        case .brokenRing: result = GamingWidgetStyleDefaults(sensitivity: 0.55, alpha: 0.32, componentSizeFactor: 1.9)
        case .dark: result = GamingWidgetStyleDefaults(sensitivity: 0.55, alpha: 0.72, componentSizeFactor: 1.55)
        case .typeZ: result = GamingWidgetStyleDefaults(sensitivity: 0.55, alpha: 1, componentSizeFactor: 1)
        case .wheel: result = GamingWidgetStyleDefaults(sensitivity: 0.46, alpha: 0.95, componentSizeFactor: 1)
        }
        if PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached {
            switch self {
            case .brokenRing: result.sensitivityX = 0.59
            case .wheel: result.sensitivityX = 0.55
            case .dark: result.sensitivityX = 0.60
            default: break
            }
        }
        return result
    }

    var defaultJoystickSizeFactors: CGSize? {
        guard PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached else { return nil }
        switch self {
        case .brokenRing: return CGSize(width: 1.35, height: 1.64)
        case .wheel, .dark: return CGSize(width: 1.7, height: 1.7)
        default: return nil
        }
    }

    var supportsTouchPointAnchoring: Bool {
        switch self {
        case .minimal, .brokenRing, .highlightGrid: return true
        case .dark, .typeZ, .wheel, .recessedDpad: return false
        }
    }

    var supportsThumbSizing: Bool {
        switch self {
        case .minimal, .brokenRing, .dark: return true
        case .typeZ, .wheel, .highlightGrid, .recessedDpad: return false
        }
    }

    var supportsDirectionPadSizing: Bool {
        switch self {
        case .brokenRing, .dark, .wheel, .recessedDpad: return true
        case .minimal, .typeZ, .highlightGrid: return false
        }
    }

    // Direction pads use component size for the complete control, independently
    // of analog-stick sensitivity and thumb-size defaults.
    var defaultDirectionPadSizeFactor: CGFloat {
        if PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached {
            switch self {
            case .brokenRing: return 2.1
            case .wheel: return 2.23
            case .dark: return 2.08
            default: break
            }
        }
        switch self {
        case .brokenRing: return 2.20
        case .dark: return 2.26
        case .wheel: return 2.67
        case .recessedDpad: return defaults.componentSizeFactor
        case .minimal, .typeZ, .highlightGrid: return 1.7
        }
    }

    var directionPadDefaults: GamingWidgetDirectionPadDefaults {
        if PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached {
            switch self {
            case .brokenRing:
                return GamingWidgetDirectionPadDefaults(componentSizeFactor: defaultDirectionPadSizeFactor,
                    alpha: defaults.alpha, widthFactor: 1.6, heightFactor: 1.6)
            case .wheel, .dark:
                return GamingWidgetDirectionPadDefaults(componentSizeFactor: defaultDirectionPadSizeFactor,
                    alpha: defaults.alpha, widthFactor: 1.7, heightFactor: 1.7)
            default: break
            }
        }
        switch self {
        case .recessedDpad:
            return GamingWidgetDirectionPadDefaults(componentSizeFactor: defaultDirectionPadSizeFactor,
                alpha: defaults.alpha, widthFactor: 1.5, heightFactor: 1.5, highlightAlpha: 0.46)
        default:
            return GamingWidgetDirectionPadDefaults(componentSizeFactor: defaultDirectionPadSizeFactor,
                alpha: defaults.alpha)
        }
    }

    static func availableStyles(for kind: GamingWidgetKind) -> [GamingWidgetStyle] {
        switch kind {
        case .joystick: return visibleCases.filter { $0 != .highlightGrid && $0 != .recessedDpad }
        case .keyboardDirectionPad: return [.highlightGrid, .brokenRing, .dark, .wheel]
        case .controllerDirectionPad: return [.highlightGrid, .wheel, .recessedDpad]
        }
    }

}

struct GamingWidgetDirectionPadDefaults {
    let componentSizeFactor: CGFloat
    let alpha: CGFloat
    let widthFactor: CGFloat?
    let heightFactor: CGFloat?
    let highlightAlpha: CGFloat?

    init(componentSizeFactor: CGFloat, alpha: CGFloat, widthFactor: CGFloat? = nil,
         heightFactor: CGFloat? = nil, highlightAlpha: CGFloat? = nil) {
        self.componentSizeFactor = componentSizeFactor
        self.alpha = alpha
        self.widthFactor = widthFactor
        self.heightFactor = heightFactor
        self.highlightAlpha = highlightAlpha
    }
}

enum GamingWidgetKind: Equatable {
    case joystick, keyboardDirectionPad, controllerDirectionPad

    static func forCommand(_ command: String) -> GamingWidgetKind? {
        switch command.uppercased() {
        case "LSPAD", "RSPAD": return .joystick
        case "WASDPAD", "ARROWPAD": return .keyboardDirectionPad
        case "DPAD": return .controllerDirectionPad
        default: return nil
        }
    }

    var defaultStyle: GamingWidgetStyle { self == .joystick ? .brokenRing : .highlightGrid }
}

struct GamingWidgetDirections: OptionSet {
    let rawValue: Int
    static let up = Self(rawValue: 1 << 0)
    static let right = Self(rawValue: 1 << 1)
    static let down = Self(rawValue: 1 << 2)
    static let left = Self(rawValue: 1 << 3)
}

/// Shared by widget creation and Objective-C archive migration.
@objcMembers
final class GamingWidgetStyleDefaults: NSObject {
    let sensitivity: CGFloat
    var sensitivityX: CGFloat
    let alpha: CGFloat
    let componentSizeFactor: CGFloat

    init(sensitivity: CGFloat, alpha: CGFloat, componentSizeFactor: CGFloat) {
        self.sensitivity = sensitivity
        self.sensitivityX = sensitivity
        self.alpha = alpha
        self.componentSizeFactor = componentSizeFactor
        super.init()
    }

    @objc(templateForStyle:)
    static func template(for style: GamingWidgetStyle) -> GamingWidgetStyleDefaults { style.defaults }
}

/// Owns joystick presentation and interaction state. Controller events are sent by its owner.
final class GamingWidget {
    static let standardHighlightColor = UIColor(red: 0.46, green: 0.74, blue: 0.98, alpha: 0.92)
    static let defaultOverallSize: CGFloat = 38
    static let floatingOverallSize: CGFloat = 50

    /// Render style parameters from one source; callers may supply their own sizing context.
    static func standardIllustration(
        for style: GamingWidgetStyle,
        overallSize: CGFloat = 96,
        referenceSize: CGFloat = 20
    ) -> UIImage {
        let control = GamingWidget(style: style)
        control.overallSize = overallSize
        control.referenceSize = referenceSize
        let showsActiveThumb: Bool
        switch style {
        case .recessedDpad:
            showsActiveThumb = false
            let defaults = style.directionPadDefaults
            control.opacity = defaults.alpha
            control.directionPadHighlightColor = standardHighlightColor.withAlphaComponent(defaults.highlightAlpha!)
        case .highlightGrid:
            showsActiveThumb = false
            control.opacity = 0.77
        case .minimal:
            showsActiveThumb = false
            control.thumbSize = 0.535
            control.opacity = -0.9
        case .brokenRing:
            showsActiveThumb = false
            control.thumbSize = 2.37
            control.opacity = 0.43
        case .dark:
            showsActiveThumb = true
            let defaults = style.defaults
            control.overallSize = defaultOverallSize / (defaults.sensitivity * (18.0 / 35.0))
            control.referenceSize = 60
            control.thumbSize = defaults.componentSizeFactor
            control.opacity = 0.72
        case .typeZ, .wheel:
            showsActiveThumb = false
            let defaults = style.defaults
            control.overallSize = defaultOverallSize / (defaults.sensitivity * (18.0 / 35.0))
            control.opacity = defaults.alpha
        }
        let size = CGSize(width: 128, height: 128)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let host = CALayer()
        host.frame = CGRect(origin: .zero, size: size)
        control.show(in: host, at: center, active: showsActiveThumb)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let illustrationDiameter: CGFloat
        switch style {
        case .recessedDpad: illustrationDiameter = 120
        default: illustrationDiameter = 96
        }
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            // Preview-only framing; runtime dimensions and defaults remain independent.
            let scale = illustrationDiameter / max(control.overallSize, 1)
            context.cgContext.translateBy(x: center.x, y: center.y)
            context.cgContext.scaleBy(x: scale, y: scale)
            context.cgContext.translateBy(x: -center.x, y: -center.y)
            host.render(in: context.cgContext)
        }
    }

    var directionPadHighlightColor: UIColor = GamingWidget.standardHighlightColor

    let style: GamingWidgetStyle
    /// Outer diameter in points. The owner maps sensitivity X to this size.
    var overallSize: CGFloat = 50 { didSet { needsRebuild = needsRebuild || oldValue != overallSize } }
    /// Component size in editor units; 3.0 is the original broken-ring thumb size.
    var thumbSize: CGFloat = 3 { didSet { needsRebuild = needsRebuild || oldValue != thumbSize } }
    /// Signed opacity: negative values select the inverted palette.
    var opacity: CGFloat = 1 {
        didSet {
            // Flat-key highlights are independent of overall opacity; keep their
            // layers and in-flight animations when the overall slider changes.
            needsRebuild = needsRebuild || (oldValue != opacity && style != .recessedDpad)
        }
    }
    /// Reference diameter for the original minimal style's component sizing.
    var referenceSize: CGFloat = 52 { didSet { needsRebuild = needsRebuild || oldValue != referenceSize } }
    private var requestedFloating = false
    var isFloating: Bool {
        get { requestedFloating && style.supportsTouchPointAnchoring }
        set {
            let previous = isFloating
            requestedFloating = newValue
            needsRebuild = needsRebuild || previous != isFloating
        }
    }

    private(set) var anchorLayer = CAShapeLayer()
    private(set) var thumbLayer = CAShapeLayer()
    private var needsRebuild = true
    private var isActive = false
    private var directionPadDirections: GamingWidgetDirections?
    private var minimalThumbAtRest = false
    private var visibilityGeneration = 0

    init(style: GamingWidgetStyle) { self.style = style }

    private var ringRadius: CGFloat { max(0, overallSize / 2) }
    private var recessedThumbRadius: CGFloat { ringRadius * 0.36 }
    private var wheelReferenceInputTravel: CGFloat {
        max(0, ringRadius - recessedThumbRadius * (2.0 / 3.0))
    }

    /// Visual travel is style-specific; typeZ keeps its original display mapping.
    var maximumThumbTravel: CGFloat? {
        switch style {
        case .wheel: return wheelReferenceInputTravel
        case .minimal, .brokenRing, .dark, .typeZ, .highlightGrid, .recessedDpad: return nil
        }
    }

    /// Input calibration is independent of the style's visual thumb travel.
    func touchInputScale(legacyScale: CGFloat, legacyThumbOffset: CGFloat) -> CGFloat {
        guard ringRadius > 0, legacyThumbOffset > 0 else { return legacyScale }
        let inputTravel: CGFloat
        switch style {
        case .wheel:
            inputTravel = wheelReferenceInputTravel
        case .typeZ:
            // Match wheel's physical touch-to-output response, without adopting its visual clamp.
            inputTravel = wheelReferenceInputTravel
        case .minimal, .brokenRing, .dark, .highlightGrid, .recessedDpad:
            return legacyScale
        }
        return legacyScale * (Self.defaultOverallSize / 2) / legacyThumbOffset * (inputTravel / ringRadius)
    }

    private func clampedThumbPosition(_ point: CGPoint) -> CGPoint {
        guard let travel = maximumThumbTravel else { return point }
        let dx = point.x - anchorLayer.position.x
        let dy = point.y - anchorLayer.position.y
        let distance = hypot(dx, dy)
        guard distance > travel, distance > 0 else { return point }
        return CGPoint(x: anchorLayer.position.x + dx * travel / distance,
                       y: anchorLayer.position.y + dy * travel / distance)
    }

    func update(normalizedInput: CGVector, active: Bool) {
        guard let travel = maximumThumbTravel else { return }
        update(thumb: CGPoint(x: anchorLayer.position.x + normalizedInput.dx * travel,
                              y: anchorLayer.position.y + normalizedInput.dy * travel), active: active)
    }

    func configureDirectionPad(overallSize: CGFloat) {
        self.overallSize = overallSize
        // Fixed proportions within each skin; component size scales the whole pad.
        switch style {
        case .brokenRing, .dark: thumbSize = style.defaults.componentSizeFactor
        case .wheel, .recessedDpad: thumbSize = 1
        case .minimal, .typeZ, .highlightGrid: break
        }
    }

    func updateDirectionPad(offset: CGVector, directions: GamingWidgetDirections, active: Bool) {
        directionPadDirections = directions
        switch style {
        case .recessedDpad:
            update(thumb: anchorLayer.position, active: active)
            return
        default: break
        }
        let length = hypot(offset.dx, offset.dy)
        let travel = maximumThumbTravel ?? ringRadius * 0.76
        let factor = travel / max(1, length)
        update(thumb: CGPoint(x: anchorLayer.position.x + offset.dx * factor,
                              y: anchorLayer.position.y + offset.dy * factor), active: active)
    }

    /// The legacy WASD/arrow/gamepad direction indicator uses this same geometry.
    static func configureHighlightGridLayer(_ directionLayer: CAShapeLayer,
        highlightSizeFactor: CGFloat, center: CGPoint, color: UIColor) {
        let indicatorFrame = CAShapeLayer()
        indicatorFrame.frame = CGRect(x: 0, y: 0, width: 75 * highlightSizeFactor, height: 75 * highlightSizeFactor)
        indicatorFrame.cornerRadius = 23 * highlightSizeFactor
        if #available(iOS 13.0, *) { indicatorFrame.cornerCurve = .continuous }
        directionLayer.borderWidth = 5.3 * min(1, highlightSizeFactor)
        directionLayer.frame = indicatorFrame.bounds.insetBy(dx: -directionLayer.borderWidth, dy: -directionLayer.borderWidth)
        directionLayer.cornerRadius = indicatorFrame.cornerRadius + directionLayer.borderWidth
        directionLayer.backgroundColor = UIColor.clear.cgColor
        directionLayer.fillColor = UIColor.clear.cgColor
        directionLayer.path = UIBezierPath(roundedRect: directionLayer.bounds, cornerRadius: directionLayer.cornerRadius).cgPath
        directionLayer.borderColor = color.cgColor
        directionLayer.position = center
    }

    private func makeHighlightGridIllustration() -> CAShapeLayer {
        let base = CAShapeLayer()
        base.bounds = CGRect(x: 0, y: 0, width: overallSize, height: overallSize)
        let center = CGPoint.zero
        let content = CALayer()
        content.name = "highlightGridIllustrationContent"
        let up = CAShapeLayer()
        up.name = "highlightGridCell0"
        let right = CAShapeLayer()
        right.name = "highlightGridCell1"
        for cell in [up, right] {
            Self.configureHighlightGridLayer(cell, highlightSizeFactor: 1, center: center,
                color: Self.standardHighlightColor.withAlphaComponent(0.5))
            content.addSublayer(cell)
        }
        let offset = up.borderWidth / (2 * up.bounds.width)
        up.anchorPoint = CGPoint(x: 0.5, y: 1 - offset)
        right.anchorPoint = CGPoint(x: offset, y: 0.5)
        // Match the ring and four markers in StickWheelAxis-0.75.svg.
        let anchor = CALayer()
        anchor.name = "highlightGridAnchorPoint"
        let diameter: CGFloat = 20
        anchor.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        anchor.position = center
        let scale = diameter / 860
        let ring = CAShapeLayer()
        let ringPath = UIBezierPath(ovalIn: CGRect(x: 45.5294, y: 45.3164, width: 768.9412, height: 769.3676))
        ringPath.apply(CGAffineTransform(scaleX: scale, y: scale))
        ring.path = ringPath.cgPath
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = UIColor(white: 1, alpha: 0.5).cgColor
        ring.lineWidth = 90 * scale
        anchor.addSublayer(ring)
        let markers = UIBezierPath()
        for triangle in [[CGPoint(x: 430, y: 122.855), CGPoint(x: 508.859, y: 213.488), CGPoint(x: 351.141, y: 213.488)],
                         [CGPoint(x: 430, y: 737.144), CGPoint(x: 351.141, y: 646.512), CGPoint(x: 508.859, y: 646.512)],
                         [CGPoint(x: 738.588, y: 430.001), CGPoint(x: 647.529, y: 508.491), CGPoint(x: 647.529, y: 351.512)],
                         [CGPoint(x: 121.412, y: 430.001), CGPoint(x: 212.471, y: 351.512), CGPoint(x: 212.471, y: 508.491)]] {
            markers.move(to: triangle[0]); markers.addLine(to: triangle[1]); markers.addLine(to: triangle[2]); markers.close()
        }
        markers.apply(CGAffineTransform(scaleX: scale, y: scale))
        let markerLayer = CAShapeLayer()
        markerLayer.path = markers.cgPath
        markerLayer.fillColor = UIColor(white: 1, alpha: 0.5).cgColor
        anchor.addSublayer(markerLayer)
        content.addSublayer(anchor)
        let bounds = up.frame.union(right.frame).union(anchor.frame)
        content.bounds = bounds
        content.position = CGPoint(x: overallSize / 2, y: overallSize / 2)
        let scaleToFit = overallSize / max(bounds.width, bounds.height)
        content.setAffineTransform(CGAffineTransform(scaleX: scaleToFit, y: scaleToFit))
        base.addSublayer(content)
        return base
    }

    private var legacyThumbRadius: CGFloat { referenceSize * thumbSize / 4 }
    private var thumbSizeScale: CGFloat { max(0, thumbSize) / 3 }
    private var idleOpacity: Float { Float(min(abs(opacity), 1)) }
    // Preserve the old full-strength composition at 70%; above it, increase source
    // coverage rather than letting CALayer.opacity clamp the slider's upper range.
    private let darkAlphaReference: CGFloat = 0.7
    private let darkThumbBaseAlpha: CGFloat = 0.36
    private let darkThumbBandAlpha: CGFloat = 0.10
    private let darkThumbTickAlpha: CGFloat = 0.30
    private var darkIdleOpacity: Float { Float(min(abs(opacity) / darkAlphaReference, 1)) }
    private func darkColor(white: CGFloat, alpha: CGFloat, active: Bool = false) -> CGColor {
        let strength = active ? 1 / darkAlphaReference
            : max(1, min(abs(opacity), 1) / darkAlphaReference)
        return UIColor(white: white, alpha: min(alpha * strength, 1)).cgColor
    }

    private var outlineColor: CGColor { UIColor(white: 0.08, alpha: 0.9).cgColor }
    private var thumbOutlineWidth: CGFloat { max(1.5, ringRadius * 0.065) * thumbSizeScale }
    private var thumbStrokeColor: CGColor {
        let standardAlpha: CGFloat = 0.9
        let idleAlpha = standardAlpha * CGFloat(idleOpacity)
        let alpha = isActive ? idleAlpha + (standardAlpha - idleAlpha) * 0.5 : standardAlpha
        return UIColor(white: opacity < 0 ? 1 : 0.22, alpha: alpha).cgColor
    }

    func show(in host: CALayer, at point: CGPoint, active: Bool) {
        visibilityGeneration += 1
        isActive = active
        withoutAnimation {
            if needsRebuild {
                detach()
                switch style {
                case .recessedDpad:
                    anchorLayer = makeRecessedDpadAnchor()
                    thumbLayer = CAShapeLayer()
                case .highlightGrid:
                    anchorLayer = makeHighlightGridIllustration()
                    thumbLayer = CAShapeLayer()
                case .minimal:
                    anchorLayer = makeMinimalAnchor()
                    thumbLayer = makeMinimalThumb()
                case .brokenRing:
                    anchorLayer = makeBrokenRingAnchor()
                    thumbLayer = makeBrokenRingThumb()
                case .dark:
                    anchorLayer = makeDarkAnchor()
                    thumbLayer = makeDarkThumb()
                case .typeZ:
                    anchorLayer = makeTypeZAnchor()
                    thumbLayer = makeTypeZThumb()
                case .wheel:
                    anchorLayer = makeWheelAnchor()
                    thumbLayer = makeTypeZThumb()
                }
                minimalThumbAtRest = false
                needsRebuild = false
            }
            // Editing can detach only the base. Restore it below the existing thumb,
            // otherwise a filled base darkens the thumb even though its alpha is unchanged.
            if anchorLayer.superlayer !== host {
                if thumbLayer.superlayer === host {
                    host.insertSublayer(anchorLayer, below: thumbLayer)
                } else {
                    host.addSublayer(anchorLayer)
                }
            }
            if thumbLayer.superlayer !== host {
                host.insertSublayer(thumbLayer, above: anchorLayer)
            }
            anchorLayer.position = point
            thumbLayer.position = point
            anchorLayer.isHidden = false
            thumbLayer.isHidden = false
            updateColors()
        }
    }

    func update(anchor: CGPoint? = nil, thumb: CGPoint? = nil, active: Bool) {
        isActive = active
        withoutAnimation {
            thumbLayer.removeAllAnimations()
            if let anchor { anchorLayer.position = anchor }
            if let thumb { thumbLayer.position = clampedThumbPosition(thumb) }
            thumbLayer.isHidden = false
            updateColors()
        }
    }

    func reset(to point: CGPoint) {
        isActive = false
        directionPadDirections = directionPadDirections.map { _ in [] }
        minimalThumbAtRest = true
        visibilityGeneration += 1
        let generation = visibilityGeneration
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        thumbLayer.position = point
        updateColors()
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.visibilityGeneration == generation, !self.isActive else { return }
                self.withoutAnimation {
                    self.anchorLayer.isHidden = self.isFloating
                    self.thumbLayer.isHidden = self.isFloating
                }
            }
        }
        CATransaction.commit()
    }

    func detachAnchor() { anchorLayer.removeFromSuperlayer() }
    func hideAnchor() { anchorLayer.isHidden = true }
    func detach() {
        visibilityGeneration += 1
        anchorLayer.removeFromSuperlayer()
        thumbLayer.removeFromSuperlayer()
    }

    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func updateColors() {
        switch style {
        case .highlightGrid: break
        case .recessedDpad:
            updateFlatDpadFeedback()
        case .brokenRing:
            thumbLayer.opacity = isActive ? 1 : idleOpacity
            thumbLayer.strokeColor = thumbStrokeColor
            let fill = thumbLayer.sublayers?.first as? CAShapeLayer
            fill?.fillColor = UIColor(white: isActive && !isFloating ? 0.82 : 0.76,
                                      alpha: isActive && !isFloating ? 0.9 : 0.85).cgColor
        case .dark:
            // The surface and ticks have independent opacity, so active feedback
            // can dim or brighten the surface without changing the tick marks.
            thumbLayer.opacity = 1
            for case let part as CAShapeLayer in thumbLayer.sublayers ?? [] {
                switch part.name {
                case "darkThumbSurface":
                    part.opacity = isActive ? 0.95 : darkIdleOpacity
                    part.fillColor = darkColor(white: 1, alpha: darkThumbBaseAlpha, active: isActive)
                    (part.sublayers?.first as? CAShapeLayer)?.fillColor = darkColor(white: 1, alpha: darkThumbBandAlpha, active: isActive)
                case "darkThumbTicks":
                    part.opacity = darkIdleOpacity
                    part.strokeColor = darkColor(white: 0, alpha: darkThumbTickAlpha)
                default: break
                }
            }
        case .typeZ, .wheel:
            thumbLayer.opacity = idleOpacity
            updateTypeZDirections()
        case .minimal:
            if isActive { minimalThumbAtRest = false }
            thumbLayer.opacity = isActive ? 1 : idleOpacity
            thumbLayer.strokeColor = UIColor(white: 0, alpha: 0.3).cgColor
            thumbLayer.fillColor = UIColor(white: 1, alpha: !minimalThumbAtRest || isFloating ? 0.6 : 0.25).cgColor
        }
    }

    private var flatDpadInteriorColor: CGColor {
        UIColor(white: opacity > 0 ? 0.02 : 0.96, alpha: 0.10).cgColor
    }

    private var flatDpadOutlineColor: CGColor {
        UIColor(white: opacity > 0 ? 0.02 : 0.96, alpha: 0.86).cgColor
    }

    private func updateFlatDpadFeedback() {
        guard let face = anchorLayer.sublayers?.first(where: { $0.name == "recessedDpadFace" }) else { return }
        for direction in 0..<4 {
            guard let key = face.sublayers?.first(where: { $0.name == "flatDpadKey\(direction)" }),
                  let fill = key.sublayers?.first(where: { $0.name == "flatDpadHighlight" }),
                  let interior = key.sublayers?.first(where: { $0.name == "flatDpadInterior" }),
                  let outline = key.sublayers?.first(where: { $0.name == "flatDpadOutline" }) else { continue }
            let pressed = isActive && directionPadDirections?.contains(GamingWidgetDirections(rawValue: 1 << direction)) == true
            let scale: CGFloat = pressed ? 1.06 : 1
            let targetOpacity: Float = pressed ? 1 : 0
            let changed = abs(key.transform.m11 - scale) > 0.001 || fill.opacity != targetOpacity
            let visibleTransform = key.presentation()?.transform ?? key.transform
            let visibleOpacity = fill.presentation()?.opacity ?? fill.opacity
            let visibleOutlineOpacity = outline.presentation()?.opacity ?? outline.opacity
            let visibleInteriorOpacity = interior.presentation()?.opacity ?? interior.opacity
            key.transform = CATransform3DMakeScale(scale, scale, 1)
            fill.opacity = targetOpacity
            fill.backgroundColor = directionPadHighlightColor.cgColor
            outline.backgroundColor = flatDpadOutlineColor
            interior.backgroundColor = flatDpadInteriorColor
            outline.opacity = pressed ? 0 : idleOpacity
            interior.opacity = pressed ? 0 : idleOpacity
            guard changed else { continue }
            let duration = pressed ? 0.12 : 0.16
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = NSValue(caTransform3D: visibleTransform)
            grow.toValue = NSValue(caTransform3D: key.transform)
            grow.duration = duration
            grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            key.add(grow, forKey: "flatDpadPressScale")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = visibleOpacity
            fade.toValue = targetOpacity
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            fill.add(fade, forKey: "flatDpadPressFill")
            let borderFade = CABasicAnimation(keyPath: "opacity")
            borderFade.fromValue = visibleOutlineOpacity
            borderFade.toValue = outline.opacity
            borderFade.duration = duration
            borderFade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            outline.add(borderFade, forKey: "flatDpadPressOutline")
            let interiorFade = CABasicAnimation(keyPath: "opacity")
            interiorFade.fromValue = visibleInteriorOpacity
            interiorFade.toValue = interior.opacity
            interiorFade.duration = duration
            interiorFade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            interior.add(interiorFade, forKey: "flatDpadPressInterior")
        }
    }

    private func makeRecessedDpadAnchor() -> CAShapeLayer {
        let radius = ringRadius
        let base = CAShapeLayer()
        base.bounds = CGRect(x: 0, y: 0, width: overallSize, height: overallSize)
        base.fillColor = UIColor.clear.cgColor
        // Overall alpha belongs only to idle decoration, never the highlight ancestry.
        base.opacity = 1

        let side = overallSize * 0.84
        let rect = CGRect(x: radius - side / 2, y: radius - side / 2, width: side, height: side)
        let configuration = UIImage.SymbolConfiguration(pointSize: side, weight: .thin)
        guard let outlineSymbol = UIImage(systemName: "dpad", withConfiguration: configuration),
              let filledSymbol = UIImage(systemName: "dpad.fill", withConfiguration: configuration) else { return base }
        let symbolScale = min(side / outlineSymbol.size.width, side / outlineSymbol.size.height)
        let symbolSize = CGSize(width: outlineSymbol.size.width * symbolScale,
                                height: outlineSymbol.size.height * symbolScale)
        let symbolRect = CGRect(x: (side - symbolSize.width) / 2, y: (side - symbolSize.height) / 2,
                                width: symbolSize.width, height: symbolSize.height)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let face = CALayer()
        face.name = "recessedDpadFace"
        face.frame = rect
        let corners = [CGPoint.zero, CGPoint(x: side, y: 0),
                       CGPoint(x: side, y: side), CGPoint(x: 0, y: side)]
        let pivots = [CGPoint(x: 0.5, y: 0.22), CGPoint(x: 0.78, y: 0.5),
                      CGPoint(x: 0.5, y: 0.78), CGPoint(x: 0.22, y: 0.5)]
        for direction in 0..<4 {
            let key = CALayer()
            key.name = "flatDpadKey\(direction)"
            key.bounds = face.bounds
            key.position = CGPoint(x: symbolRect.minX + symbolRect.width * pivots[direction].x,
                                   y: symbolRect.minY + symbolRect.height * pivots[direction].y)
            key.anchorPoint = CGPoint(x: key.position.x / side, y: key.position.y / side)
            let region = UIBezierPath()
            region.move(to: CGPoint(x: side / 2, y: side / 2))
            region.addLine(to: corners[direction])
            region.addLine(to: corners[(direction + 1) % 4])
            region.close()
            func mask(for symbol: UIImage) -> CALayer {
                let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
                    region.addClip()
                    symbol.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: symbolRect)
                }
                let mask = CALayer()
                mask.frame = face.bounds
                mask.contents = image.cgImage
                return mask
            }
            // The visible border uses dpad/thin at its native aspect ratio; dpad.fill supplies only the interior coverage.
            let interiorMask = mask(for: filledSymbol)
            let interior = CALayer()
            interior.name = "flatDpadInterior"
            interior.opacity = idleOpacity
            interior.frame = key.bounds
            interior.backgroundColor = flatDpadInteriorColor
            interior.mask = interiorMask
            key.addSublayer(interior)
            let highlight = CALayer()
            highlight.name = "flatDpadHighlight"
            highlight.frame = key.bounds
            highlight.backgroundColor = directionPadHighlightColor.cgColor
            let highlightMask = CALayer()
            highlightMask.frame = interiorMask.frame
            highlightMask.contents = interiorMask.contents
            highlight.mask = highlightMask
            highlight.opacity = 0
            key.addSublayer(highlight)
            let outline = CALayer()
            outline.name = "flatDpadOutline"
            outline.opacity = idleOpacity
            outline.frame = key.bounds
            outline.backgroundColor = flatDpadOutlineColor
            outline.mask = mask(for: outlineSymbol)
            key.addSublayer(outline)
            face.addSublayer(key)
        }
        base.addSublayer(face)
        return base
    }

    private func makeWheelAnchor() -> CAShapeLayer {
        let radius = ringRadius
        let center = CGPoint(x: radius, y: radius)
        let base = CAShapeLayer()
        base.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        base.path = UIBezierPath(ovalIn: base.bounds).cgPath
        base.fillColor = UIColor.clear.cgColor
        base.strokeColor = UIColor(white: 0.015, alpha: 0.95).cgColor
        base.lineWidth = max(0.7, radius * 0.015)
        base.opacity = idleOpacity
        let diskRadius = radius * 0.87
        let hubRadius = radius * 0.45
        // The outer annulus stays empty: only the thin outer contour is drawn.
        for direction in 0..<4 {
            let angle = CGFloat(direction) * .pi / 2 - .pi / 2
            let sector = CAShapeLayer()
            // Share direction feedback with typeZ; the drawing geometry is independent.
            sector.name = "typeZSector\(direction)"
            let path = UIBezierPath()
            let start = angle - .pi / 4
            let end = angle + .pi / 4
            // An actual annular sector has no fill or divider underneath the hub.
            path.move(to: CGPoint(x: center.x + cos(start) * hubRadius,
                                  y: center.y + sin(start) * hubRadius))
            path.addLine(to: CGPoint(x: center.x + cos(start) * diskRadius,
                                     y: center.y + sin(start) * diskRadius))
            path.addArc(withCenter: center, radius: diskRadius,
                        startAngle: start, endAngle: end, clockwise: true)
            path.addLine(to: CGPoint(x: center.x + cos(end) * hubRadius,
                                     y: center.y + sin(end) * hubRadius))
            path.addArc(withCenter: center, radius: hubRadius,
                        startAngle: end, endAngle: start, clockwise: false)
            path.close()
            sector.path = path.cgPath
            sector.fillColor = typeZSectorColor(highlighted: false)
            sector.strokeColor = UIColor(white: 0.015, alpha: 0.70).cgColor
            sector.lineWidth = max(0.6, radius * 0.01)
            base.addSublayer(sector)
        }
        // Keep only the outer axle disc; sectors stop at its edge.
        let hub = CAShapeLayer()
        hub.name = "wheelHubOuter"
        hub.path = UIBezierPath(ovalIn: CGRect(x: center.x - hubRadius, y: center.y - hubRadius,
                                             width: hubRadius * 2, height: hubRadius * 2)).cgPath
        hub.fillColor = UIColor(white: 0.015, alpha: 0.45).cgColor
        base.addSublayer(hub)

        for direction in 0..<4 {
            let angle = CGFloat(direction) * .pi / 2 - .pi / 2
            let marker = CAShapeLayer()
            let triangle = UIBezierPath()
            triangle.move(to: CGPoint(x: 0, y: -radius * 0.032))
            triangle.addLine(to: CGPoint(x: -radius * 0.040, y: radius * 0.026))
            triangle.addLine(to: CGPoint(x: radius * 0.040, y: radius * 0.026))
            triangle.close()
            marker.path = triangle.cgPath
            marker.fillColor = UIColor(white: 0.015, alpha: 0.85).cgColor
            marker.strokeColor = marker.fillColor
            marker.lineWidth = max(0.5, radius * 0.012)
            marker.lineJoin = .round
            marker.position = CGPoint(x: center.x + cos(angle) * radius * 0.72,
                                      y: center.y + sin(angle) * radius * 0.72)
            marker.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(direction) * .pi / 2))
            base.addSublayer(marker)
        }
        let origin = makeTypeZOrigin()
        origin.strokeColor = origin.fillColor
        origin.lineWidth = max(0.8, radius * 0.025)
        origin.fillColor = UIColor(white: 0.045, alpha: 0.8).cgColor
        base.addSublayer(origin)
        return base
    }

    private func makeTypeZAnchor() -> CAShapeLayer {
        let radius = ringRadius
        let center = CGPoint(x: radius, y: radius)
        let base = CAShapeLayer()
        base.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        base.path = UIBezierPath(ovalIn: base.bounds).cgPath
        base.fillColor = UIColor.clear.cgColor
        base.strokeColor = UIColor(white: 0.015, alpha: 0.95).cgColor
        base.lineWidth = max(0.7, radius * 0.012)
        base.opacity = idleOpacity

        for direction in 0..<4 {
            let angle = CGFloat(direction) * .pi / 2 - .pi / 2
            let sector = CAShapeLayer()
            sector.name = "typeZSector\(direction)"
            let path = UIBezierPath()
            path.move(to: center)
            path.addArc(withCenter: center, radius: radius * 0.715,
                        startAngle: angle - .pi / 4, endAngle: angle + .pi / 4, clockwise: true)
            path.close()
            sector.path = path.cgPath
            sector.fillColor = typeZSectorColor(highlighted: false)
            sector.strokeColor = UIColor(white: 0.015, alpha: 0.95).cgColor
            sector.lineWidth = max(0.6, radius * 0.01)
            base.addSublayer(sector)

            let marker = CAShapeLayer()
            let triangle = UIBezierPath()
            triangle.move(to: CGPoint(x: 0, y: -radius * 0.055))
            triangle.addLine(to: CGPoint(x: -radius * 0.055, y: radius * 0.045))
            triangle.addLine(to: CGPoint(x: radius * 0.055, y: radius * 0.045))
            triangle.close()
            marker.path = triangle.cgPath
            marker.fillColor = UIColor(white: 0.01, alpha: 0.95).cgColor
            marker.position = CGPoint(x: center.x + cos(angle) * radius * 0.87,
                                      y: center.y + sin(angle) * radius * 0.87)
            marker.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(direction) * .pi / 2))
            base.addSublayer(marker)
        }
        for proportion: CGFloat in [0.77, 0.715] {
            let ring = CAShapeLayer()
            let r = radius * proportion
            ring.path = UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r,
                                                   width: r * 2, height: r * 2)).cgPath
            ring.fillColor = UIColor.clear.cgColor
            ring.strokeColor = UIColor(white: 0.015, alpha: 0.95).cgColor
            ring.lineWidth = max(0.65, radius * 0.012)
            base.addSublayer(ring)
        }
        base.addSublayer(makeTypeZOrigin())
        return base
    }

    private func makeTypeZOrigin() -> CAShapeLayer {
        let radius = ringRadius
        let center = CGPoint(x: radius, y: radius)
        let origin = CAShapeLayer()
        origin.name = "typeZOrigin"
        let originRadius = radius * 0.20
        origin.path = UIBezierPath(ovalIn: CGRect(x: center.x - originRadius, y: center.y - originRadius,
                                                width: originRadius * 2, height: originRadius * 2)).cgPath
        origin.fillColor = UIColor(white: 0.045, alpha: 0.98).cgColor
        origin.strokeColor = UIColor.black.cgColor
        origin.lineWidth = max(0.6, radius * 0.015)
        origin.isHidden = true
        return origin
    }

    private func typeZSectorColor(highlighted: Bool) -> CGColor {
        highlighted ? UIColor(red: 1, green: 0.57, blue: 0.015, alpha: 0.76).cgColor
            : UIColor(white: 0.04, alpha: 0.32).cgColor
    }

    private func updateTypeZDirections() {
        let dx = thumbLayer.position.x - anchorLayer.position.x
        let dy = thumbLayer.position.y - anchorLayer.position.y
        let distance = hypot(dx, dy)
        let displaced = isActive && distance > ringRadius * 0.025
        let axes: [CGPoint] = [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0),
                               CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0)]
        for case let part as CAShapeLayer in anchorLayer.sublayers ?? [] {
            if part.name == "typeZOrigin" { part.isHidden = !displaced }
            for (index, axis) in axes.enumerated() where part.name == "typeZSector\(index)" {
                let projection = displaced ? (dx * axis.x + dy * axis.y) / distance : 0
                let highlighted: Bool
                if let directions = directionPadDirections {
                    highlighted = isActive && directions.contains(GamingWidgetDirections(rawValue: 1 << index))
                } else {
                    highlighted = displaced && projection > 0.35
                }
                part.fillColor = typeZSectorColor(highlighted: highlighted)
            }
        }
    }

    private func makeTypeZThumb() -> CAShapeLayer {
        // This style's thumb always occupies the same proportion of the base.
        let radius = recessedThumbRadius
        let thumb = CAShapeLayer()
        thumb.path = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius,
                                                width: radius * 2, height: radius * 2)).cgPath
        thumb.fillColor = UIColor(white: 0.015, alpha: 0.98).cgColor
        thumb.strokeColor = UIColor.black.cgColor
        thumb.lineWidth = max(0.7, radius * 0.045)
        thumb.shadowColor = UIColor.black.cgColor
        thumb.shadowOffset = CGSize(width: 0, height: radius * 0.07)
        thumb.shadowRadius = radius * 0.07
        thumb.shadowOpacity = 0.3

        let highlightBoost: CGFloat = 1.037
        let bezel = CAGradientLayer()
        let bezelRadius = radius * 0.94
        bezel.frame = CGRect(x: -bezelRadius, y: -bezelRadius, width: bezelRadius * 2, height: bezelRadius * 2)
        bezel.colors = [UIColor(white: 0.26 * highlightBoost, alpha: 1).cgColor,
                        UIColor(white: 0.065, alpha: 1).cgColor,
                        UIColor(white: 0.15 * highlightBoost, alpha: 1).cgColor]
        bezel.locations = [0, 0.52, 1]
        bezel.startPoint = CGPoint(x: 0.2, y: 0)
        bezel.endPoint = CGPoint(x: 0.8, y: 1)
        let bezelMask = CAShapeLayer()
        bezelMask.path = UIBezierPath(ovalIn: bezel.bounds).cgPath
        bezel.mask = bezelMask
        thumb.addSublayer(bezel)

        let face = CAGradientLayer()
        let faceRadius = radius * 0.79
        face.frame = CGRect(x: -faceRadius, y: -faceRadius, width: faceRadius * 2, height: faceRadius * 2)
        face.colors = [UIColor(white: 0.045, alpha: 1).cgColor,
                       UIColor(white: 0.065 * highlightBoost, alpha: 1).cgColor,
                       UIColor(white: 0.16 * highlightBoost, alpha: 1).cgColor]
        face.locations = [0, 0.65, 1]
        face.startPoint = CGPoint(x: 0.35, y: 0)
        face.endPoint = CGPoint(x: 0.65, y: 1)
        let faceMask = CAShapeLayer()
        faceMask.path = UIBezierPath(ovalIn: face.bounds).cgPath
        face.mask = faceMask
        thumb.addSublayer(face)

        return thumb
    }

    private func makeDarkAnchor() -> CAShapeLayer {
        let radius = ringRadius
        let base = CAShapeLayer()
        base.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        base.path = UIBezierPath(ovalIn: base.bounds).cgPath
        base.fillColor = darkColor(white: 0.08, alpha: 0.66)
        base.strokeColor = darkColor(white: 0.94, alpha: 0.23)
        base.lineWidth = max(0.7, radius * 0.009)
        base.opacity = darkIdleOpacity

        for direction in 0..<4 {
            let side = radius * 0.24
            let angle = CGFloat(direction) * .pi / 2
            let arrow = CAGradientLayer()
            arrow.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            arrow.position = CGPoint(x: radius + sin(angle) * radius * 0.80,
                                     y: radius - cos(angle) * radius * 0.80)
            arrow.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            let tip = CGPoint(x: side * 0.50, y: side * 0.24)
            let armLength = hypot(side * 0.38, side * 0.38)
            let fadeRadius = armLength * 0.98
            // One radial field fades both arms equally, without compositing two translucent shapes.
            arrow.type = .radial
            arrow.startPoint = CGPoint(x: tip.x / side, y: tip.y / side)
            arrow.endPoint = CGPoint(x: (tip.x + fadeRadius) / side,
                                     y: (tip.y + fadeRadius) / side)
            arrow.colors = [darkColor(white: 1, alpha: 0.46),
                            darkColor(white: 1, alpha: 0.42),
                            darkColor(white: 1, alpha: 0.18),
                            darkColor(white: 1, alpha: 0)]
            arrow.locations = [0, 0.35, 0.72, 1]
            let chevron = UIBezierPath()
            chevron.move(to: CGPoint(x: side * 0.12, y: side * 0.62))
            chevron.addLine(to: tip)
            chevron.addLine(to: CGPoint(x: side * 0.88, y: side * 0.62))
            let mask = CAShapeLayer()
            mask.path = chevron.cgPath
            mask.fillColor = UIColor.clear.cgColor
            mask.strokeColor = UIColor.white.cgColor
            mask.lineWidth = max(0.8, radius * 0.022)
            mask.lineCap = .round
            mask.lineJoin = .round
            mask.shadowColor = UIColor.white.cgColor
            mask.shadowOpacity = 0.35
            mask.shadowOffset = .zero
            mask.shadowRadius = max(0.3, radius * 0.004)
            arrow.mask = mask
            base.addSublayer(arrow)
        }
        return base
    }

    private func makeDarkThumb() -> CAShapeLayer {
        let radius = ringRadius * 0.32 * thumbSizeScale
        let thumb = CAShapeLayer()
        thumb.path = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius,
                                                width: radius * 2, height: radius * 2)).cgPath
        // Both regions are translucent white; the scene underneath supplies the apparent color.
        thumb.fillColor = UIColor.clear.cgColor
        thumb.strokeColor = nil
        let surface = CAShapeLayer()
        surface.name = "darkThumbSurface"
        surface.path = thumb.path
        surface.fillColor = darkColor(white: 1, alpha: darkThumbBaseAlpha)
        thumb.addSublayer(surface)
        let bandWidth = radius * 0.16
        let band = CAShapeLayer()
        band.name = "darkThumbBand"
        let bandPath = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius,
                                                  width: radius * 2, height: radius * 2))
        let innerRadius = radius - bandWidth
        bandPath.append(UIBezierPath(ovalIn: CGRect(x: -innerRadius, y: -innerRadius,
                                                    width: innerRadius * 2, height: innerRadius * 2)))
        band.path = bandPath.cgPath
        band.fillRule = .evenOdd
        // Additional white coverage distinguishes the wide band from the inner disk.
        band.fillColor = darkColor(white: 1, alpha: darkThumbBandAlpha)
        surface.addSublayer(band)
        let ticks = CAShapeLayer()
        ticks.name = "darkThumbTicks"
        let tickPath = UIBezierPath()
        for direction in 0..<4 {
            let angle = CGFloat(direction) * .pi / 2
            tickPath.move(to: CGPoint(x: cos(angle) * innerRadius, y: sin(angle) * innerRadius))
            tickPath.addLine(to: CGPoint(x: cos(angle) * radius, y: sin(angle) * radius))
        }
        ticks.path = tickPath.cgPath
        ticks.fillColor = UIColor.clear.cgColor
        ticks.strokeColor = darkColor(white: 0, alpha: darkThumbTickAlpha)
        ticks.lineWidth = max(0.6, radius * 0.08)
        thumb.addSublayer(ticks)
        return thumb
    }

    private func makeMinimalThumb() -> CAShapeLayer {
        let result = CAShapeLayer()
        // fce40050 uses a fixed 10-point radius for touch-anchored minimal sticks.
        // Component sizing applies only to the fixed-anchor variant of this style.
        let radius = isFloating ? 10 : legacyThumbRadius
        result.path = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius,
                                                 width: radius * 2, height: radius * 2)).cgPath
        result.lineWidth = 1.2
        result.shadowOffset = CGSize(width: 0, height: 2)
        result.shadowRadius = 4.5
        result.shadowOpacity = 0.26
        return result
    }

    private func makeMinimalAnchor() -> CAShapeLayer {
        
        let crossLayer = CAShapeLayer()
        
        let markColor = opacity>0 ? UIColor.white.withAlphaComponent(0.35).cgColor : UIColor.black.withAlphaComponent(0.35).cgColor
        let outlineColor = opacity>0 ? UIColor.black.withAlphaComponent(0.1).cgColor : UIColor.white.withAlphaComponent(0.1).cgColor

        let canvasSize: CGFloat = 56
        let center = CGPoint(x: canvasSize / 2, y: canvasSize / 2)
        let ringOuterRadius = ringRadius
        let ringInnerRadius = max(0, ringOuterRadius - 2)
        let triangleBaseRadius: CGFloat = isFloating ? 14 * ringRadius / 25 : legacyThumbRadius+3.7
        let triangleApexRadius: CGFloat = isFloating ? 18 * ringRadius / 25 : triangleBaseRadius + (legacyThumbRadius<20 ? 4 : max(4, legacyThumbRadius*0.2))
        let triangleHalfWidth: CGFloat = isFloating ? 3.6 * ringRadius / 25 : (legacyThumbRadius<20 ? 4 : max(4, legacyThumbRadius*0.2))
        let strokeLineWidth: CGFloat = 0.5

        crossLayer.opacity = idleOpacity
        crossLayer.bounds = CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize)
        crossLayer.fillColor = UIColor.clear.cgColor
        crossLayer.strokeColor = UIColor.clear.cgColor

        let ringLayer = CAShapeLayer()
        ringLayer.fillColor = markColor
        ringLayer.strokeColor = outlineColor
        ringLayer.lineWidth = strokeLineWidth
        ringLayer.fillRule = .evenOdd
        let ringPath = UIBezierPath(
            ovalIn: CGRect(
                x: center.x - ringOuterRadius,
                y: center.y - ringOuterRadius,
                width: ringOuterRadius * 2,
                height: ringOuterRadius * 2
            )
        )
        ringPath.append(
            UIBezierPath(
                ovalIn: CGRect(
                    x: center.x - ringInnerRadius,
                    y: center.y - ringInnerRadius,
                    width: ringInnerRadius * 2,
                    height: ringInnerRadius * 2
                )
            ).reversing()
        )
        ringLayer.path = ringPath.cgPath
        ringLayer.shadowColor = UIColor.clear.cgColor
        ringLayer.shadowOffset = .zero
        ringLayer.shadowRadius = 0
        ringLayer.shadowOpacity = 0.5

        let triangleLayer = CAShapeLayer()
        triangleLayer.fillColor = opacity>0 ? UIColor.white.withAlphaComponent(0.25).cgColor : UIColor.black.withAlphaComponent(0.25).cgColor
        triangleLayer.strokeColor = outlineColor
        triangleLayer.lineWidth = strokeLineWidth
        triangleLayer.lineJoin = .round
        let trianglePath = UIBezierPath()

        trianglePath.move(to: CGPoint(x: center.x, y: center.y - triangleApexRadius))
        trianglePath.addLine(to: CGPoint(x: center.x - triangleHalfWidth, y: center.y - triangleBaseRadius))
        trianglePath.addLine(to: CGPoint(x: center.x + triangleHalfWidth, y: center.y - triangleBaseRadius))
        trianglePath.close()

        trianglePath.move(to: CGPoint(x: center.x, y: center.y + triangleApexRadius))
        trianglePath.addLine(to: CGPoint(x: center.x + triangleHalfWidth, y: center.y + triangleBaseRadius))
        trianglePath.addLine(to: CGPoint(x: center.x - triangleHalfWidth, y: center.y + triangleBaseRadius))
        trianglePath.close()

        trianglePath.move(to: CGPoint(x: center.x + triangleApexRadius, y: center.y))
        trianglePath.addLine(to: CGPoint(x: center.x + triangleBaseRadius, y: center.y - triangleHalfWidth))
        trianglePath.addLine(to: CGPoint(x: center.x + triangleBaseRadius, y: center.y + triangleHalfWidth))
        trianglePath.close()

        trianglePath.move(to: CGPoint(x: center.x - triangleApexRadius, y: center.y))
        trianglePath.addLine(to: CGPoint(x: center.x - triangleBaseRadius, y: center.y + triangleHalfWidth))
        trianglePath.addLine(to: CGPoint(x: center.x - triangleBaseRadius, y: center.y - triangleHalfWidth))
        trianglePath.close()

        triangleLayer.path = trianglePath.cgPath
        triangleLayer.shadowColor = UIColor.clear.cgColor
        triangleLayer.shadowOffset = .zero
        triangleLayer.shadowRadius = 0
        triangleLayer.shadowOpacity = 0.5

        crossLayer.addSublayer(ringLayer)
        crossLayer.addSublayer(triangleLayer)
        crossLayer.isHidden = isFloating
        return crossLayer
    }

    private func makeBrokenRingAnchor() -> CAShapeLayer {
        let ringLayer = CAShapeLayer()
        let radius = ringRadius
        let center = CGPoint(x: radius, y: radius)
        let ringPath = UIBezierPath()
        // Round caps extend into each gap, leaving a small break on the four axes.
        let halfGap: CGFloat = 0.09
        for quadrant in 0..<4 {
            let start = CGFloat(quadrant) * .pi / 2 + halfGap
            let end = CGFloat(quadrant + 1) * .pi / 2 - halfGap
            ringPath.move(to: CGPoint(x: center.x + radius * cos(start),
                                     y: center.y + radius * sin(start)))
            ringPath.addArc(withCenter: center, radius: radius,
                            startAngle: start, endAngle: end, clockwise: true)
        }
        ringLayer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        ringLayer.path = ringPath.cgPath
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.strokeColor = opacity < 0
            ? UIColor(white: 1, alpha: 0.9).cgColor : outlineColor
        ringLayer.opacity = idleOpacity
        ringLayer.lineWidth = max(2, radius * 0.10)
        ringLayer.lineCap = .round
        ringLayer.shadowColor = UIColor.black.cgColor
        ringLayer.shadowOffset = CGSize(width: 0, height: max(1, radius * 0.035))
        ringLayer.shadowRadius = max(1.5, radius * 0.045)
        ringLayer.shadowOpacity = 0.35
        ringLayer.isHidden = isFloating
        return ringLayer
    }

    private func makeBrokenRingThumb() -> CAShapeLayer {

        let stickThumbLayer = CAShapeLayer()
        let radius = ringRadius * 0.32 * thumbSizeScale
        stickThumbLayer.path = UIBezierPath(
            arcCenter: .zero,
            radius: radius,
            startAngle: 0,
            endAngle: 2 * .pi,
            clockwise: true
        ).cgPath

        stickThumbLayer.strokeColor = thumbStrokeColor
        stickThumbLayer.lineWidth = thumbOutlineWidth
        stickThumbLayer.shadowOffset = CGSize(width: 0, height: 2)
        stickThumbLayer.shadowRadius = 4.5
        stickThumbLayer.shadowOpacity = 0
        // Keep the fill inside the stroke: translucent strokes must not straddle
        // two different backgrounds, which produces a visible seam halfway across them.
        stickThumbLayer.fillColor = UIColor.clear.cgColor
        let fillLayer = CAShapeLayer()
        fillLayer.name = "stickThumbFill"
        let fillRadius = max(0, radius - thumbOutlineWidth / 2)
        fillLayer.path = UIBezierPath(ovalIn: CGRect(x: -fillRadius, y: -fillRadius,
                                                    width: fillRadius * 2, height: fillRadius * 2)).cgPath
        fillLayer.fillColor = UIColor(white: 0.76, alpha: 0.85).cgColor
        stickThumbLayer.addSublayer(fillLayer)
        stickThumbLayer.opacity = isActive ? 1 : idleOpacity
        stickThumbLayer.isHidden = true
        return stickThumbLayer
    }

}
