//
//  LayoutOnScreenControlsViewController.m -> LayoutOnScreenControlsViewController.swift
//  Moonlight
//
//  Created by Long Le on 9/27/22.
//  Copyright © 2022 Moonlight Game Streaming Project. All rights reserved.
//
//  Modified by True砖家 since 2024.6.24
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

import UIKit

@objcMembers
final class LayoutOnScreenControlsViewController: UIViewController, OnScreenWidgetView.OnScreenWidgetLayoutUpdateDelegate, UITextFieldDelegate {
    private enum AlphaSliderMode: Int {
        case widgetAlpha
        case labelAlpha
        case borderAlpha
        case highlightAlpha
    }

    private enum BorderWidthSliderMode: Int {
        case widgetBorderWidth
        case highlightSize
    }

    private enum DecelerationRateSliderMode: Int {
        case decelerationRateX
        case decelerationRateY
    }

    private var editorWidgetLayoutBounds: CGRect?
    private var editorWidgetLayoutOrientation: OSCLayoutOrientation?
    private var editorWidgetProfileName: String?
    private var layoutDirectionChangeGeneration = 0
    private weak var layoutDirectionAlert: UIAlertController?
    private var checkedInitialLayoutDirection = false
    private var initialLayoutDirectionChoicePending = false
    private var initialLayoutDirection: OSCLayoutOrientation?
    private var editorWorkingProfile: OSCProfile?
    private var orientationChoicePrimarySnapshot: OSCProfile?

    var layoutOSC: LayoutOnScreenControls!
    var onScreenWidgetViews = NSMutableSet()
    var OSCSegmentSelected: Int = 0
    dynamic var quickSwitchEnabled = false

    @IBOutlet weak var trashCanButton: UIButton!
    @IBOutlet weak var undoButton: UIButton!

    @IBOutlet weak var toolbarRootView: ToolBarContainerView!
    @IBOutlet weak var chevronView: UIView!
    @IBOutlet weak var chevronImageView: UIImageView!
    @IBOutlet weak var toolbarStackView: UIStackView!

    @IBOutlet weak var currentProfileLabel: UILabel!
    @IBOutlet weak var widgetSizeLabel: UILabel!
    @IBOutlet weak var widgetSizeSlider: UISlider!
    @IBOutlet weak var widgetSizeStack: UIStackView!
    @IBOutlet weak var widgetHeightLabel: UILabel!
    @IBOutlet weak var widgetHeightSlider: UISlider!
    @IBOutlet weak var widgetHeightStack: UIStackView!
    @IBOutlet weak var widgetBorderWidthLabel: UILabel!
    @IBOutlet weak var widgetBorderWidthSlider: UISlider!
    @IBOutlet weak var widgetAlphaLabel: UILabel!
    @IBOutlet weak var widgetAlphaSlider: UISlider!
    @IBOutlet weak var borderWidthAlphaStack: UIStackView!
    @IBOutlet weak var saveButton: UIButton!
    @IBOutlet weak var exitButton: UIButton!
    @IBOutlet weak var loadButton: UIButton!
    @IBOutlet weak var helpButton: UIButton!
    @IBOutlet weak var addButton: UIButton!
    @IBOutlet weak var editButton: UIButton!

    @IBOutlet weak var stickIndicatorOffsetLabel: UILabel!
    @IBOutlet weak var stickIndicatorOffsetSlider: UISlider!
    @IBOutlet weak var stickIndicatorOffsetStack: UIStackView!
    
    @IBOutlet weak var anchorModeStack: UIStackView!
    @IBOutlet weak var anchorModeSelector: UISegmentedControl!

    @IBOutlet weak var sensitivityXLabel: UILabel!
    @IBOutlet weak var sensitivityXSlider: UISlider!
    @IBOutlet weak var sensitivityXStack: UIStackView!
    @IBOutlet weak var sensitivityYLabel: UILabel!
    @IBOutlet weak var sensitivityYSlider: UISlider!
    @IBOutlet weak var sensitivityYStack: UIStackView!

    @IBOutlet weak var yawFactorLabel: UILabel!
    @IBOutlet weak var yawFactorSlider: UISlider!
    @IBOutlet weak var yawFactorStack: UIStackView!
    @IBOutlet weak var pitchFactorLabel: UILabel!
    @IBOutlet weak var pitchFactorSlider: UISlider!
    @IBOutlet weak var pitchFactorStack: UIStackView!
    @IBOutlet weak var rollFactorLabel: UILabel!
    @IBOutlet weak var rollFactorSlider: UISlider!
    @IBOutlet weak var rollFactorStack: UIStackView!

    @IBOutlet weak var decelerationRateStack: UIStackView!
    @IBOutlet weak var decelerationRateLabel: UILabel!
    @IBOutlet weak var decelerationRateSlider: UISlider!

    @IBOutlet weak var vibrationStyleSelector: UISegmentedControl!
    @IBOutlet weak var vibrationStyleStack: UIStackView!
    @IBOutlet weak var tipContentLabel: UILabel!
    @IBOutlet weak var tipTitleLabel: UILabel!
    @IBOutlet weak var mouseDownButtonStack: UIStackView!
    @IBOutlet weak var mouseButtonDownSelector: UISegmentedControl!
    private let tipDialog = TipDialogCoordinator()
    @IBOutlet weak var buttonModeStack: UIStackView!
    @IBOutlet weak var buttonModeSelector: UISegmentedControl!
    
    @IBOutlet weak var autoTapStack: UIStackView!
    @IBOutlet weak var autoTapLabel: UILabel!
    @IBOutlet weak var autoTapField: UITextField!
    @IBOutlet weak var autoTapRepeatsField: UITextField!
    
    @IBOutlet weak var slideThresholdStack: UIStackView!
    @IBOutlet weak var slideThresholdLabel: UILabel!
    @IBOutlet weak var slideThresholdSlider: UISlider!
    @IBOutlet weak var minStickOffsetStack: UIStackView!
    @IBOutlet weak var minStickOffsetLabel: UILabel!
    @IBOutlet weak var minStickOffsetSlider: UISlider!
    @IBOutlet weak var componentSizeStack: UIStackView!
    @IBOutlet weak var componentSizeLabel: UILabel!
    @IBOutlet weak var componentSizeSlider: UISlider!
    @IBOutlet weak var walkModeThresholdStack: UIStackView!
    @IBOutlet weak var walkModeThresholdLabel: UILabel!
    @IBOutlet weak var walkModeThresholdSlider: UISlider!
    @IBOutlet weak var collectedWidgetsStack: UIStackView!
    @IBOutlet weak var collectedWidgetsSelector: UISegmentedControl!
    @IBOutlet weak var revealModeSelector: UISegmentedControl!
    @IBOutlet weak var bulkMoveStack: UIStackView!
    @IBOutlet weak var bulkMoveSelector: UISegmentedControl!
    @IBOutlet weak var importFromOtherButton: UIButton!
    @IBOutlet weak var clearFolderButton: UIButton!
    @IBOutlet weak var bulkEditButton: UIButton!
    @IBOutlet weak var placeHolderLabel1: UILabel!
    
    
    @IBOutlet weak var bulkEditStack: UIStackView!
    private var bulkEditStacks: [UIStackView]? = []
    private var preBulkEditStacks: [UIStackView] = []

    @IBOutlet weak var bulkWidthStack: UIStackView!
    @IBOutlet weak var bulkWidthLabel: UILabel!
    @IBOutlet weak var bulkWidthSlider: UISlider!
    
    @IBOutlet weak var bulkHeightStack: UIStackView!
    @IBOutlet weak var bulkHeightLabel: UILabel!
    @IBOutlet weak var bulkHeightSlider: UISlider!
    
    @IBOutlet weak var bulkAlphaStack: UIStackView!
    @IBOutlet weak var bulkAlphaLabel: UILabel!
    @IBOutlet weak var bulkAlphaSlider: UISlider!
    
    @IBOutlet weak var bulkBorderWidthStack: UIStackView!
    @IBOutlet weak var bulkBorderWidthSlider: UISlider!
    @IBOutlet weak var bulkBorderWidthLabel: UILabel!
    
    @IBOutlet weak var bulkLabelAlphaStack: UIStackView!
    @IBOutlet weak var bulkLabelAlphaLabel: UILabel!
    @IBOutlet weak var bulkLabelAlphaSlider: UISlider!
    
    @IBOutlet weak var bulkBorderAlphaStack: UIStackView!
    @IBOutlet weak var bulkBorderAlphaLabel: UILabel!
    @IBOutlet weak var bulkBorderAlphaSlider: UISlider!
    
    @IBOutlet weak var bulkHighlightAlphaStack: UIStackView!
    @IBOutlet weak var bulkHighlightAlphaLabel: UILabel!
    @IBOutlet weak var bulkHighlightAlphaSlider: UISlider!
    
    @IBOutlet weak var bulkHighlightSizeStack: UIStackView!
    @IBOutlet weak var bulkHighlightSizeLabel: UILabel!
    @IBOutlet weak var bulkHighlightSizeSlider: UISlider!
    
    @IBOutlet weak var autoDockTimerStack: UIStackView!
    @IBOutlet weak var autoDockTimerLabel: UILabel!
    @IBOutlet weak var autoDockTimerSlider: UISlider!
    
    @IBOutlet weak var dockedAlphaStack: UIStackView!
    @IBOutlet weak var dockedAlphaLabel: UILabel!
    @IBOutlet weak var dockedAlphaSlider: UISlider!
    
    @IBOutlet weak var sprintKeyStack: UIStackView!
    @IBOutlet weak var sprintKeySelector: UISegmentedControl!
    @IBOutlet weak var sprintKeyThresholdLabel: UILabel!
    @IBOutlet weak var sprintKeyThresholdSlider: UISlider!
    
    @IBOutlet weak var walkKeyStack: UIStackView!
    @IBOutlet weak var walkKeySelector: UISegmentedControl!
    @IBOutlet weak var walkKeyThresholdLabel: UILabel!
    @IBOutlet weak var walkKeyThresholdSlider: UISlider!
    
    @IBOutlet weak var animatedStack: UIStackView!
    @IBOutlet weak var animatedSelector: UISegmentedControl!
    
    @IBOutlet weak var widgetPanelStack: UIStackView!

    @IBOutlet private weak var toolbarTopConstraintiPhone: NSLayoutConstraint!
    @IBOutlet private weak var toolbarTopConstraintiPad: NSLayoutConstraint!

    var profileSelectorViewController: ProfileSelectorViewController?

    // MARK: - Widget panel label appearance

    private let widgetAlphaOutline = CAShapeLayer()
    private let widgetAlphaOutlineLeftPadding: CGFloat = 3
    private var widgetAlphaOutlineBounds: CGRect {
        guard let label = widgetAlphaLabel else { return .zero }
        return CGRect(x: label.bounds.minX - widgetAlphaOutlineLeftPadding, y: label.bounds.minY,
                      width: label.bounds.width + widgetAlphaOutlineLeftPadding, height: label.bounds.height)
    }

    private func updateWidgetAlphaOutline() {
        guard let label = widgetAlphaLabel else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        widgetAlphaOutline.frame = label.bounds
        widgetAlphaOutline.path = UIBezierPath(roundedRect: widgetAlphaOutlineBounds, cornerRadius: 6).cgPath
        CATransaction.commit()
    }

    // MARK: - BEGIN Layout editor onboarding support

    // MARK: - Layout editor onboarding: state and UI references

    private var layoutEditorOnboarding: LayoutEditorOnboarding?
    private var layoutEditorOnboardingActive = false
    private var widgetPanelBackgroundColor: UIColor {
        UIColor.black.withAlphaComponent(layoutEditorOnboardingActive ? 0.77 : 0.5)
    }
    private weak var onboardingSaveAlert: UIAlertController?
    private weak var onboardingWidgetPicker: WidgetPickerViewController?
    private weak var onboardingCreatedWidget: OnScreenWidgetView?
    // MARK: - Layout editor onboarding: size limits and gesture probes

    private struct OnboardingResizeLimits {
        let minimum: Float
        let maximum: Float
        let initialSize: Float
    }
    private var onboardingResizeLimits: OnboardingResizeLimits?
    private var onboardingResizeChanged = false

    private var resizingCreatedWidgetForOnboarding: Bool {
        layoutEditorOnboarding?.layoutEditorOnboardingResizeLessonActive == true
            && selectedWidget === onboardingCreatedWidget && onboardingResizeLimits != nil
    }

    private func restoreOnboardingResizeLimits() {
        guard let limits = onboardingResizeLimits else { return }
        onboardingResizeLimits = nil
        onboardingResizeChanged = false
        let value = widgetSizeSlider.value
        widgetSizeSlider.minimumValue = limits.minimum
        widgetSizeSlider.maximumValue = limits.maximum
        widgetSizeSlider.value = value
    }

    @objc private func onboardingSizeTouchReset(_ sender: UISlider) {
        onboardingResizeChanged = false
    }

    // MARK: - Layout onboarding: native drag validation and rollback

    private struct OnboardingDragSnapshot {
        let center: CGPoint
        let storedCenter: CGPoint
        let history: [CGPoint]
        let parentSequence: Int16
        let hidden: Bool
    }
    private struct OnboardingDragSession {
        let touch: UITouch
        let stage: LayoutEditorOnboardingDragStage
        let snapshot: OnboardingDragSnapshot
    }
    private var onboardingDragSession: OnboardingDragSession?
    private var onboardingPlacementOrigin = CGPoint.zero
    private var onboardingStorageOrigin = CGPoint.zero

    private var onboardingStorageFolder: OnScreenWidgetView? {
        // The complete layout is imported into =virtualGamepad itself in lesson 3.
        // It does not create an additional child folder named =vGamepad.
        onboardingImportFolderWidget
    }

    private var onboardingPlacementRect: CGRect? {
        guard let widget = onboardingCreatedWidget else { return nil }
        let liveWidgets = onScreenWidgetViews.allObjects.compactMap { $0 as? OnScreenWidgetView }.filter {
            $0 !== widget && OnScreenWidgetView.mapping[$0.sequence] === $0 && $0.isDescendant(of: view)
        }
        let center: CGPoint
        if PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached {
            func button(_ command: String) -> OnScreenWidgetView? {
                let exact = liveWidgets.filter { $0.cmdString == command }
                return exact.first(where: { $0.parentSequence == onboardingStorageFolder?.sequence }) ?? exact.first
            }
            guard let root = onboardingFolderWidget, let rt = button("RT"), let rb = button("RB") else { return nil }
            center = CGPoint(x: root.storedCenter.x, y: (rt.storedCenter.y + rb.storedCenter.y) / 2)
        } else {
            let matches = liveWidgets.filter { $0.widgetLabel.lowercased() == "rspad" || $0.touchPadString == "RSPAD" }
            guard let reference = matches.first(where: { $0.parentSequence == onboardingStorageFolder?.sequence }) ?? matches.first else { return nil }
            center = CGPoint(x: view.bounds.midX, y: reference.storedCenter.y)
        }
        return onboardingWidgetRect(center: center, size: widget.frame.size)
    }

    private func onboardingWidgetRect(center: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    private func beginOnboardingWidgetDrag(_ touches: Set<UITouch>) {
        guard onboardingDragSession == nil, let stage = layoutEditorOnboarding?.layoutEditorOnboardingDragStage,
              let widget = onboardingCreatedWidget,
              let touch = touches.first(where: { $0.view === widget || $0.view?.isDescendant(of: widget) == true }) else { return }
        let snapshot = OnboardingDragSnapshot(center: widget.center, storedCenter: widget.storedCenter,
                                             history: widget.layoutChanges, parentSequence: widget.parentSequence, hidden: widget.isHidden)
        onboardingDragSession = OnboardingDragSession(touch: touch, stage: stage == .store ? .store : .place, snapshot: snapshot)
        if stage == .hold { layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.dragBegan) }
    }

    private func endOnboardingWidgetDrag(_ touches: Set<UITouch>) {
        guard let session = onboardingDragSession, touches.contains(session.touch), let widget = onboardingCreatedWidget else { return }
        let cancelled = session.touch.phase == .cancelled
        let moved = widget.firstTouchMoved && hypot(widget.center.x - session.snapshot.center.x, widget.center.y - session.snapshot.center.y) > 2
        // The widget forwards its release before native folder collection and
        // snapping. Validate on the next main-loop turn, after both have finished.
        DispatchQueue.main.async { [weak self, weak widget] in
            guard let self, let widget, self.onboardingDragSession?.touch === session.touch else { return }
            self.onboardingDragSession = nil
            let success: Bool
            if session.stage == .place {
                success = !cancelled && moved && self.onboardingPlacementRect?.contains(widget.center) == true
                    && widget.parentSequence == session.snapshot.parentSequence
                if success { self.onboardingStorageOrigin = widget.center }
            } else {
                success = !cancelled && moved && self.onboardingStorageFolder.map {
                    widget.parentSequence == $0.sequence && $0.sequenceSet.contains(widget.sequence)
                } == true
            }
            if !success { self.restoreOnboardingDrag(widget, snapshot: session.snapshot) }
            self.layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(session.stage == .place
                ? (success ? .widgetPlaced : .placementFailed) : (success ? .widgetStored : .storageFailed))
        }
    }

    private func restoreOnboardingDrag(_ widget: OnScreenWidgetView, snapshot: OnboardingDragSnapshot) {
        UIView.performWithoutAnimation {
            widget.layer.removeAllAnimations()
            OnScreenWidgetView.mapping[widget.parentSequence]?.sequenceSet.remove(widget.sequence)
            widget.parentSequence = snapshot.parentSequence
            OnScreenWidgetView.mapping[snapshot.parentSequence]?.sequenceSet.insert(widget.sequence)
            widget.isHidden = snapshot.hidden
            widget.storedCenter = snapshot.storedCenter
            widget.layoutChanges = snapshot.history
            widget.center = snapshot.center
            if let parent = widget.superview {
                for constraint in parent.constraints where constraint.firstItem as? UIView === widget && constraint.secondItem as? UIView === parent {
                    switch (constraint.firstAttribute, constraint.secondAttribute) {
                    case (.leading, .leading), (.left, .left): constraint.constant = widget.frame.minX
                    case (.top, .top): constraint.constant = widget.frame.minY
                    default: break
                    }
                }
                parent.layoutIfNeeded()
            }
            widget.center = snapshot.center
            widget.isOverlappingWithTrashcan = false
            layoutOSC.updateGuidelinesFor(onScreenWidget: widget)
            refreshPanelForSelectedWidget(widget)
        }
    }

    // MARK: - Layout editor onboarding: folder state and target lookup

    private var preparingOnboardingFolderLesson = false
    private var onboardingBulkAlphaChanged = false

    private var onboardingFolderWidget: OnScreenWidgetView? {
        onScreenWidgetViews.allObjects.compactMap { $0 as? OnScreenWidgetView }.first {
            $0.widgetLabel == "=widgets" && $0.isFolder && $0.parentSequence == -1
                && OnScreenWidgetView.mapping[$0.sequence] === $0 && $0.isDescendant(of: view)
        }
    }

    // MARK: - END Layout editor onboarding support

    // MARK: - Editor profile manager

    // Shared profile storage used by normal editing and the onboarding adapter.
    private var profilesManager: OSCProfilesManager!
    // MARK: - BEGIN Layout editor onboarding imported-folder target

    private var onboardingImportFolderWidget: OnScreenWidgetView? {
        guard let root = onboardingFolderWidget else { return nil }
        return onScreenWidgetViews.allObjects.compactMap { $0 as? OnScreenWidgetView }.first {
            $0.widgetLabel == "=virtualGamepad" && $0.isFolder && $0.parentSequence == root.sequence
                && OnScreenWidgetView.mapping[$0.sequence] === $0 && $0.isDescendant(of: view)
        }
    }

    // MARK: - END Layout editor onboarding imported-folder target

    // MARK: - Editor selection and widget panel state

    private var bulkEditEnabled: Bool = false
    private var selectedWidget: OnScreenWidgetView?
    private var alphaSliderMode: AlphaSliderMode = .widgetAlpha
    private var borderWidthSliderMode: BorderWidthSliderMode = .widgetBorderWidth
    private var decelerationRateSliderMode: DecelerationRateSliderMode = .decelerationRateX
    private var selectedControllerLayer: CALayer?
    private var controllerLoadedBounds: CGRect = .zero
    private var widgetViewSelected = false
    private var controllerLayerSelected = false
    private var viewWillBeResized = false
    private var originalTrackPointEnabled = false
    private var isToolbarHidden = false
    private var trashCanStoryBoardColor: UIColor?
    private var widgetPanelMovedByTouch = false
    private var widgetPanelStoredCenter: CGPoint = .zero
    private var latestTouchLocation: CGPoint = .zero
    private var vibrationGenerator = UIImpactFeedbackGenerator(style: .medium)
    private var widgetSizeTransition: WidgetSizeTransition = .keepWidgetSize
    private var hasSavedSinceLastWidgetReload = false

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        let dataMan = DataManager()
        let currentSettings = dataMan.retrieveSettings()
        if let currentSettings, currentSettings.displayRotationMode != .off {
            return .all
        } else {
            return PublicUtils.isIPhone ? .landscape : getCurrentOrientation()
        }
    }

    private func getCurrentOrientation() -> UIInterfaceOrientationMask {
        let bounds = PublicUtils.screen(for: viewIfLoaded).bounds
        return bounds.width > bounds.height ? .landscape : [.portrait, .portraitUpsideDown]
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        profilesManager = OSCProfilesManager.sharedManager(view.bounds)
        onScreenWidgetViews = NSMutableSet()
        OSCProfilesManager.setOnScreenWidgetViewsSet(onScreenWidgetViews)
        quickSwitchEnabled = false
        viewWillBeResized = false

        let maskPath = UIBezierPath(
            roundedRect: chevronView.bounds,
            byRoundingCorners: [.bottomLeft, .bottomRight],
            cornerRadii: CGSize(width: 10, height: 10)
        )
        let maskLayer = CAShapeLayer()
        maskLayer.frame = view.bounds
        maskLayer.path = maskPath.cgPath
        chevronView.layer.mask = maskLayer

        let swipeUp = UISwipeGestureRecognizer(target: self, action: #selector(moveToolbar(_:)))
        swipeUp.direction = .up
        toolbarRootView.addGestureRecognizer(swipeUp)

        let tap = UITapGestureRecognizer(target: self, action: #selector(moveToolbar(_:)))
        chevronView.addGestureRecognizer(tap)

        layoutOSC = LayoutOnScreenControls(view: view, controllerSup: nil, streamConfig: nil, oscLevel: Int32(OSCSegmentSelected))
        layoutOSC._level = .custom
        layoutOSC.layoutToolVC = self
        addInnerAnalogSticksToOuterAnalogLayers()

        undoButton.alpha = 0.3
        trashCanStoryBoardColor = trashCanButton.tintColor
        toolbarRootView.layer.shadowColor = UIColor.black.cgColor
        toolbarRootView.layer.shadowOffset = .zero
        toolbarRootView.layer.shadowOpacity = 0.5
        toolbarRootView.layer.shadowRadius = 7
        vibrationGenerator = UIImpactFeedbackGenerator(style: .medium)
        widgetSizeTransition = .keepWidgetSize
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            UIView.animate(
                withDuration: 0.2,
                delay: 0.25,
                usingSpringWithDamping: 0.9,
                initialSpringVelocity: 0.5,
                options: .curveEaseInOut
            ) {
                self.toolbarRootView.frame = CGRect(
                    x: self.toolbarRootView.frame.origin.x,
                    y: self.toolbarRootView.frame.origin.y,
                    width: self.toolbarRootView.frame.width,
                    height: self.toolbarRootView.frame.height
                )
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        NotificationCenter.default.addObserver(self, selector: #selector(legacyOscLayerTapped(_:)), name: Notification.Name("LegacyOscCALayerSelectedNotification"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleProfileSelectorDismiss), name: Notification.Name("ProfileSelectorCloseNotification"), object: nil)
        // NotificationCenter.default.addObserver(self, selector: #selector(dummytest), name: Notification.Name("GameProfileSelectedNotification"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(widgetViewTapped(_:)), name: Notification.Name("OnScreenWidgetViewSelected"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(OSCLayoutChanged), name: Notification.Name("OSCLayoutChanged"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleReturnToForeground), name: UIApplication.didBecomeActiveNotification, object: nil)
        // NotificationCenter.default.addObserver(self, selector: #selector(handleEnterBackground), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(deviceOrientationDidChange), name: UIDevice.orientationDidChangeNotification, object: nil)
        OnScreenWidgetView.editMode = true
        handleMissingToolBarIcon(toolbarRootView)
        widgetPanelStack.isHidden = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateWidgetAlphaOutline()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Returning from either direction dialog must not reload the profile or
        // invalidate the saved snapshot between the two consecutive questions.
        if initialLayoutDirectionChoicePending || layoutDirectionAlert != nil {
            OnScreenWidgetView.editMode = true
            return
        }
        if layoutEditorOnboarding?.layoutEditorOnboardingTerminationLessonActive == true {
            OnScreenWidgetView.editMode = true
            return
        }
        if (layoutEditorOnboarding?.layoutEditorOnboardingEditingLessonActive == true
            || layoutEditorOnboarding?.layoutEditorOnboardingDragLessonActive == true), onboardingCreatedWidget != nil {
            // Returning from the picker must preserve this unsaved, newly created
            // widget rather than rebuilding the profile before lesson 5 can select it.
            OnScreenWidgetView.editMode = true
            if let selectedWidget, selectedWidget === onboardingCreatedWidget {
                widgetPanelStack.isHidden = false
                refreshPanelForSelectedWidget(selectedWidget)
            }
            return
        }
        bulkEditStacks = [bulkWidthStack, bulkHeightStack, bulkAlphaStack, bulkBorderAlphaStack, bulkLabelAlphaStack, bulkBorderWidthStack, bulkHighlightAlphaStack, bulkHighlightSizeStack]
        bulkEditEnabled = false
        OnScreenWidgetView.editMode = true
        selectedWidget = nil
        widgetPanelStoredCenter = widgetPanelStack.center
        setupWidgetPanel()
        // print("loadingMode \(profileSelectorLoadingMode)")
        profileRefresh()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true {
            layoutEditorOnboarding?.dismiss()
            layoutEditorOnboarding = nil
        }
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        tipDialog.dismiss()
        OnScreenWidgetView.editMode = false
        OnScreenWidgetView.isTweakingHighlight = false
        for case let widget as OnScreenWidgetView in onScreenWidgetViews {
            widget.updateMovementThresholdPreview()
        }
        super.viewWillDisappear(animated)
        NotificationCenter.default.post(name: Notification.Name("GameProfileSelectorCloseNotification"), object: self)
    }

    @objc func dummytest() {}

    private func denormalizeWidgetPosition(_ position: CGPoint) -> CGPoint {
        guard abs(position.x) < 2.01, abs(position.y) < 2.01 else { return position }
        let bounds = editorWidgetLayoutBounds ?? view.bounds
        return CGPoint(x: bounds.minX + position.x * bounds.width, y: bounds.minY + position.y * bounds.height)
    }

    private func getCurrentWidgetSizeReference() -> WidgetSizeReference {
        if widgetSizeTransition == .keepWidgetSize { return .longSide }
        if widgetSizeTransition == .transitionWithOrientation {
            let bounds = editorWidgetLayoutBounds ?? view.bounds
            return bounds.width > bounds.height ? .longSide : .shortSide
        }
        return .longSide
    }

    private func clearOnScreenWidgets() {
        OnScreenWidgetView.clearMappings()
        for subview in view.subviews where subview is OnScreenWidgetView {
            subview.removeFromSuperview()
        }
        onScreenWidgetViews.removeAllObjects()
    }

    private func reloadLegacyOnScreenControls(_ profile: OSCProfile) {
        layoutOSC.updateLegacyWidgets(with: profile)
        addInnerAnalogSticksToOuterAnalogLayers()
        layoutOSC.layoutChanges.removeAllObjects()
        OSCLayoutChanged()
    }

    @objc func reloadOnScreenWidgetViews() {
        
        // if self.profileSelectorLoadingMode == .selectProfileFromMainFrame { return }
        guard self.profileSelectorLoadingMode == .selectProfileFromLayoutTool || self.profileSelectorLoadingMode == .selectProfileFromStreamView else { return }
                
        OnScreenWidgetView.isTweakingHighlight = false
        OnScreenWidgetView.editMode = true

        DispatchQueue.main.async {
            self.hideStickIndicators()
            self.clearOnScreenWidgets()

            var candidateProfile: OSCProfile?
            
            if let profileSelector = self.profileSelectorViewController, profileSelector.profiles.count > 0 {
                candidateProfile = profileSelector.profiles[profileSelector.selectedProfileIndex] as? OSCProfile
            }
            else {
                candidateProfile = self.profilesManager?.getSelectedProfile()
            }
            
            guard let requestedProfile = candidateProfile else { return }
            // The selector can predate a Save that added the second layout.
            let oscProfile = self.profilesManager.getAllProfiles().compactMap { $0 as? OSCProfile }
                .first(where: { $0.name == requestedProfile.name }) ?? requestedProfile
            if self.editorWidgetProfileName != oscProfile.name {
                self.editorWidgetProfileName = oscProfile.name
                // A newly selected profile has its own original orientation.
                // Same-profile reloads retain the user's existing choice.
                self.checkedInitialLayoutDirection = false
                self.layoutDirectionChangeGeneration += 1
                self.layoutDirectionAlert?.dismiss(animated: false)
                self.layoutDirectionAlert = nil
                self.initialLayoutDirectionChoicePending = false
                self.initialLayoutDirection = nil
                self.editorWidgetLayoutBounds = nil
                self.editorWidgetLayoutOrientation = nil
                self.editorWorkingProfile = oscProfile.mutableCopy() as? OSCProfile
                self.orientationChoicePrimarySnapshot = nil
            }
            
            if self.profileSelectorLoadingMode == .selectProfileFromStreamView, oscProfile.name == "Default" {
                OnScreenWidgetView.disableFolderAnimation(for: 1)
            }
            
            if self.profileSelectorLoadingMode == .selectProfileFromStreamView || self.profileSelectorLoadingMode == .pickProfile {
                NotificationCenter.default.post(name: Notification.Name("GameProfileSelectedNotification"), object: oscProfile)
            }
            
            if let working = self.editorWorkingProfile, !OSCProfilesManager.hasIndependentLayouts(working) {
                self.editorWorkingProfile = oscProfile.mutableCopy() as? OSCProfile
            }
            let layoutOwner = self.editorWorkingProfile ?? oscProfile
            let viewportDirection: OSCLayoutOrientation = self.view.bounds.width >= self.view.bounds.height ? .landscape : .portrait
            if OSCProfilesManager.hasIndependentLayouts(layoutOwner) {
                self.editorWidgetLayoutBounds = nil
                self.editorWidgetLayoutOrientation = viewportDirection
            }
            self.loadWidgets(from: OSCProfilesManager.layoutProfile(layoutOwner, orientation: viewportDirection))
            if self.selectedWidget == nil { self.updateCurrentProfileTitle() }
            self.hasSavedSinceLastWidgetReload = false

            if !self.quickSwitchEnabled {
                self.originalTrackPointEnabled = OnScreenWidgetView.trackPointEnabled
                OnScreenWidgetView.trackPointEnabled = true
            }
            if self.profileSelectorLoadingMode == .selectProfileFromLayoutTool {
                if !self.checkedInitialLayoutDirection {
                    self.checkedInitialLayoutDirection = true
                    let direction: OSCLayoutOrientation = layoutOwner.name == "Default" ? .landscape : layoutOwner.layoutOrientation
                    let currentDirection: OSCLayoutOrientation = self.view.bounds.width >= self.view.bounds.height ? .landscape : .portrait
                    // Missing metadata keeps the legacy direct-load behavior,
                    // including Default profiles whose runtime policy is landscape.
                    if layoutOwner.name != "Default", !OSCProfilesManager.hasIndependentLayouts(layoutOwner),
                       layoutOwner.layoutOrientation != .unspecified, direction != currentDirection {
                        self.orientationChoicePrimarySnapshot = layoutOwner.mutableCopy() as? OSCProfile
                        self.initialLayoutDirectionChoicePending = true
                        self.initialLayoutDirection = direction
                        self.offerLayoutDirectionChoice(from: self.view.bounds, direction: direction,
                                                        generation: self.layoutDirectionChangeGeneration, original: true)
                    }
                }
                self.installLayoutEditorOnboardingWhenReady()
            }
        }
    }

    private func loadWidgets(from oscProfile: OSCProfile, to folder: OnScreenWidgetView? = nil) {
        let hasLegacyWidget = OnScreenWidgetView.loadWidgets(from: oscProfile, to: folder) { widgetView, buttonState in
            widgetView.layoutUpdateDelegate = self
            widgetView.editorLayoutBounds = self.editorWidgetLayoutBounds
            self.view.insertSubview(widgetView, belowSubview: self.widgetPanelStack)
            widgetView.setLocation(position: self.denormalizeWidgetPosition(buttonState.position))
            widgetView.sizeReference = self.getCurrentWidgetSizeReference().rawValue
            self.onScreenWidgetViews.add(widgetView)
        }

        if hasLegacyWidget {
            self.reloadLegacyOnScreenControls(oscProfile)
        } else {
            for case let layer as CALayer in self.layoutOSC.oscButtonLayerPool {
                layer.removeFromSuperlayer()
            }
            self.layoutOSC.oscButtonLayerPool.removeAllObjects()
        }
        
        // OnScreenWidgetView.deepestButton = nil;
        // _ = OnScreenWidgetView.getDeepestButton()
        var motionControlButtons = Set<OnScreenWidgetView>()
        if let deepestButton = OnScreenWidgetView.deepestButton {
            for widget in OnScreenWidgetView.mapping.values {
                if widget.widgetType == .touchPad {
                    self.view.insertSubview(widget, belowSubview: deepestButton)
                }
                if widget.isMotionControlButton {motionControlButtons.insert(widget)}
            }
            for button in motionControlButtons {self.view.insertSubview(button, belowSubview: deepestButton)}
        }
        
        view.bringSubviewToFront(toolbarRootView)
    }
    
    @objc func profileRefresh() {
        profileSelectorViewController = ProfileSelectorViewController()
        profileSelectorViewController?.layoutViewBounds = view.bounds
        profileSelectorViewController?.needToUpdateOscLayoutTVC = { [weak self] in
            guard let self else { return }
            // if !loadJustTapped {
                self.reloadOnScreenWidgetViews()
            // }
            loadJustTapped = false
            self.profileSelectorViewController?.currentOSCButtonLayers = self.layoutOSC.oscButtonLayerPool
        }
        if profileSelectorLoadingMode == .selectProfileFromLayoutTool {
            reloadOnScreenWidgetViews()
        }
    }

    @objc var profileSelectorLoadingMode: ProfileSelectorLoadingMode = .selectProfileFromLayoutTool

    @objc(presentProfileSelectorWithLoadingMode:)
    func presentProfileSelector(with loadingModeRawValue: Int) {
        guard let loadingMode = ProfileSelectorLoadingMode(rawValue: loadingModeRawValue) else {
            return
        }
        presentProfileSelector(with: loadingMode)
    }

    @objc func presentProfileSelector(with loadingMode: ProfileSelectorLoadingMode, animated: Bool = false) {
        profileSelectorLoadingMode = loadingMode
        presentProfileSelector(with: loadingMode, pickedProfileDataHandler: nil, animated:animated)
    }

    private func presentProfileSelector(
        with loadingMode: ProfileSelectorLoadingMode,
        pickedProfileDataHandler: ((OSCProfile) -> Void)? = nil,
        animated: Bool = false
    ) {
        hideStickIndicators()
        if loadingMode != .pickProfileData {selectedWidget = nil}
        let controller = ProfileSelectorViewController()
        controller.layoutViewBounds = view.bounds
        controller.currentOSCButtonLayers = layoutOSC.oscButtonLayerPool
        controller.modalPresentationStyle = .overCurrentContext
        controller.loadingMode = loadingMode
        controller.pickedProfileDataHandler = pickedProfileDataHandler
        if loadingMode == .selectProfileFromLayoutTool, layoutEditorOnboarding?.superview != nil {
            controller.layoutEditorOnboardingProbe = layoutEditorOnboarding
        }
        if loadingMode == .pickProfileData, layoutEditorOnboarding?.superview != nil,
           layoutEditorOnboarding?.layoutEditorOnboardingImportProfileName != nil {
            controller.layoutEditorImportOnboardingProbe = layoutEditorOnboarding
        }
        widgetPanelStack.isHidden = true
        profileSelectorViewController = controller
        controller.needToUpdateOscLayoutTVC = { [weak self] in
            guard let self else { return }
            if loadingMode == .selectProfileFromLayoutTool || loadingMode == .selectProfileFromStreamView {
                self.reloadOnScreenWidgetViews()
            }
        }
        present(controller, animated: animated) { [weak controller] in
            controller?.layoutEditorOnboardingProbe?.layoutEditorOnboardingDidPerform(.fileManagerOpened)
            controller?.layoutEditorImportOnboardingProbe?.layoutEditorOnboardingDidPerform(.importProfilesOpened)
        }
    }

    private var loadJustTapped:Bool = false
    // MARK: - Editor help menu and onboarding restart

    @IBAction func helpTapped(_ sender: Any?) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Restart the Layout Editor Guide".localized, style: .default) { [weak self, weak sheet] _ in
            AlertControllerUtil.afterActionDismissal(of: sheet) { [weak self] in
                self?.restartLayoutEditorOnboarding()
            }
        })
        sheet.addAction(UIAlertAction(title: "View Online Documentation".localized, style: .default) { [weak sheet] _ in
            AlertControllerUtil.afterActionDismissal(of: sheet) {
                PublicUtils.openUrl("layoutEditorDocLink".localized)
            }
        })
        sheet.addAction(UIAlertAction(title: "Cancel".localized, style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        present(sheet, animated: true)
    }

    // MARK: - BEGIN Layout editor onboarding restart adapter

    private func restartLayoutEditorOnboarding() {
        layoutEditorOnboarding?.dismiss()
        layoutEditorOnboarding = nil
        onboardingDragSession = nil
        onboardingCreatedWidget = nil
        onboardingWidgetPicker = nil
        onboardingSaveAlert = nil
        selectedWidget = nil
        widgetViewSelected = false
        controllerLayerSelected = false
        bulkEditEnabled = false
        layoutEditorOnboarding = LayoutEditorOnboarding.install(using: self, restarting: true)
    }

    // MARK: - END Layout editor onboarding restart adapter

    // MARK: - Layout profile actions

    @IBAction func loadTapped(_ sender: Any?) {
        // saveTapped(nil)
        loadJustTapped = true
        presentProfileSelector(with: .selectProfileFromLayoutTool)
    }

    @IBAction func importFromOtherButtonTapped(_ sender: Any?) {
        // importFromOtherButton.setTitle(LocalizationHelper.localizedString(forKey: "Import"), for: .normal)
        presentProfileSelector(with: .pickProfileData) { [weak self] profile in
            guard let self, profile.name != self.profilesManager.getSelectedProfile().name else { return }
            let destination = self.selectedWidget
            self.loadWidgets(from: profile, to: destination)
            if let destination, destination === self.onboardingImportFolderWidget,
               profile.name == self.layoutEditorOnboarding?.layoutEditorOnboardingImportProfileName,
               !destination.sequenceSet.isEmpty {
                self.layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.layoutImported)
            }
        }
    }

    @IBAction func clearFolderButtonTapped(_ sender: Any?) {
        if let selectedWidget = selectedWidget {
            OnScreenWidgetView.clearSubWidgets(for: selectedWidget, recursive: true)
            if selectedWidget === onboardingImportFolderWidget, selectedWidget.sequenceSet.isEmpty {
                layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.importFolderCleared)
            }
        }
    }
    
    private func setBulkEditStackHidden(_ hidden:Bool) {
        // bulkEditStack.isHidden = hidden
        let bulkEditStacks = bulkEditStacks ?? []
       
        if !hidden {
            for stack in widgetPanelStack.arrangedSubviews where stack is UIStackView {
                if !stack.isHidden {
                    preBulkEditStacks.append(stack as! UIStackView)
                    if stack == bulkMoveStack {continue}
                    stack.isHidden = true
                }
            }
        }
        else {
            for stack in preBulkEditStacks {
                stack.isHidden = false
            }
            preBulkEditStacks = []
        }
       
        for stack in bulkEditStacks {
            stack.isHidden = hidden
        }
        
        buttonModeStack.isHidden = !hidden || (selectedWidget?.widgetType != .button)
        collectedWidgetsStack.isHidden = selectedWidget?.isFolder != true
        
        if PublicUtils.isIPhone {
            vibrationStyleStack.isHidden = false
        }
        
        autoFitStack(widgetPanelStack)
    }
    
    @IBAction func bulkEditButtonTapped(_ sender: Any?) {
        guard let selectedWidgetView = selectedWidget else {return}
        if !bulkEditEnabled {applyTitle("Batch updated", for: sender as! UIButton)}
        else {applyTitle("Batch edit", for: sender as! UIButton)}
        bulkEditEnabled = !bulkEditEnabled
        
        setBulkEditStackHidden(!bulkEditEnabled)
        if selectedWidgetView.parentSequence != -1 || !bulkEditEnabled { refreshPanelForSelectedWidget(selectedWidgetView)
        }
        if selectedWidgetView === onboardingFolderWidget {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(bulkEditEnabled ? .folderBulkEditStarted : .folderBulkEditFinished)
        }
    }

    /*
    @objc private func handleEnterBackground() {
    }
    */

    @objc private func handleReturnToForeground() {
        if (self.profileSelectorLoadingMode != .selectProfileFromMainFrame
            && self.profileSelectorLoadingMode != .selectProfileFromMainFrame)
        {setupWidgetPanel()}
        updateViewBounds()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        viewWillBeResized = true
        hideStickIndicators()
        if self.profileSelectorLoadingMode == .selectProfileFromLayoutTool {
            
            let oldSize = view.bounds.size
            guard oldSize.width > 0, oldSize.height > 0, size.width > 0, size.height > 0 else { return }
            guard oldSize != size else { viewWillBeResized = false; return }
            let directionChanged = (oldSize.width >= oldSize.height) != (size.width >= size.height)
            let previousLayoutBounds = editorWidgetLayoutBounds ?? CGRect(origin: .zero, size: oldSize)
            let previousDirection = editorWidgetLayoutOrientation ?? (oldSize.width >= oldSize.height ? OSCLayoutOrientation.landscape : .portrait)
            let initialDirection = initialLayoutDirectionChoicePending ? initialLayoutDirection : nil
            layoutDirectionChangeGeneration += 1
            let generation = layoutDirectionChangeGeneration
            layoutDirectionAlert?.dismiss(animated: false)
            layoutDirectionAlert = nil
            initialLayoutDirectionChoicePending = false
            initialLayoutDirection = nil
            if let working = editorWorkingProfile, OSCProfilesManager.hasIndependentLayouts(working) {
                let snapshot = profilesManager.captureLayout(layoutOSC.oscButtonLayerPool, profile: working, orientation: previousDirection)
                OSCProfilesManager.storeLayout(snapshot, in: working, orientation: previousDirection)
                if directionChanged {
                    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                        guard let self, self.layoutDirectionChangeGeneration == generation else { return }
                        self.setupWidgetPanel()
                        self.updateViewBounds()
                        self.clearOnScreenWidgets()
                        self.editorWidgetLayoutBounds = nil
                        let direction: OSCLayoutOrientation = self.view.bounds.width >= self.view.bounds.height ? .landscape : .portrait
                        self.editorWidgetLayoutOrientation = direction
                        self.loadWidgets(from: OSCProfilesManager.layoutProfile(working, orientation: direction))
                        self.hasSavedSinceLastWidgetReload = false
                    }
                    return
                }
            }
            if let working = editorWorkingProfile, OSCProfilesManager.canCreateIndependentLayouts(working), !OSCProfilesManager.hasIndependentLayouts(working) {
                orientationChoicePrimarySnapshot = previousDirection == working.layoutOrientation
                    ? profilesManager.captureLayout(layoutOSC.oscButtonLayerPool, profile: working, orientation: previousDirection)
                    : working.mutableCopy() as? OSCProfile
            }
            let scaleX = size.width / oldSize.width
            let scaleY = size.height / oldSize.height

            // Preserve the normal resize path; the optional direction choice remaps its result.
            if editorWidgetLayoutBounds == nil {
                OnScreenWidgetView.transitionWidgets(in: view, to: size, coordinator: coordinator)
            }

            let legacyHistory = layoutOSC.layoutChanges.compactMap { $0 as? OnScreenButtonState }
                .map { ($0, $0.position) }
            for (state, position) in legacyHistory {
                state.position = CGPoint(x: position.x * scaleX, y: position.y * scaleY)
            }
            
            for buttonLayer in self.layoutOSC.oscButtonLayerPool {
                if let layer = buttonLayer as? CALayer {
                    let oldPosition = layer.position
                    coordinator.animate(alongsideTransition: { _ in
                        if layer == self.layoutOSC._leftStick
                           || layer == self.layoutOSC._rightStick {return}
                        layer.position = CGPoint(
                            x: oldPosition.x * scaleX,
                            y: oldPosition.y * scaleY
                        )
                    }, completion: { context in
                        if context.isCancelled { layer.position = oldPosition }
                    })
                }
            }

            coordinator.animate(alongsideTransition: nil, completion: { [weak self] context in
                guard let self else { return }
                if context.isCancelled {
                    for (state, position) in legacyHistory { state.position = position }
                }
                self.setupWidgetPanel()
                self.updateViewBounds()
                guard self.layoutDirectionChangeGeneration == generation else { return }
                if let initialDirection {
                    let currentDirection: OSCLayoutOrientation = self.view.bounds.width >= self.view.bounds.height ? .landscape : .portrait
                    if initialDirection != currentDirection {
                        self.initialLayoutDirectionChoicePending = true
                        self.initialLayoutDirection = initialDirection
                        self.offerLayoutDirectionChoice(from: self.view.bounds, direction: initialDirection,
                                                        generation: generation, original: true)
                    } else {
                        self.installLayoutEditorOnboardingWhenReady()
                    }
                    return
                }
                guard !context.isCancelled else { return }
                if directionChanged {
                    if self.editorWidgetLayoutBounds != nil {
                        OnScreenWidgetView.reflowEditorWidgets(in: self.view, from: previousLayoutBounds, to: self.view.bounds)
                        self.editorWidgetLayoutBounds = nil
                        self.editorWidgetLayoutOrientation = nil
                        for widget in OnScreenWidgetView.mapping.values where widget.superview === self.view {
                            widget.editorLayoutBounds = nil
                        }
                    }
                    self.offerLayoutDirectionChoice(from: self.view.bounds, direction: previousDirection, generation: generation)
                } else if self.editorWidgetLayoutBounds != nil {
                    self.keepWidgetLayoutDirection(from: previousLayoutBounds, direction: previousDirection)
                }
            })
        }
    }

    // MARK: - Layout direction choice (no additional canvas view)

    private func installLayoutEditorOnboardingWhenReady() {
        guard profileSelectorLoadingMode == .selectProfileFromLayoutTool, layoutEditorOnboarding == nil,
              checkedInitialLayoutDirection, !initialLayoutDirectionChoicePending, layoutDirectionAlert == nil,
              view.window != nil, !isBeingDismissed else { return }
        guard presentedViewController == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.installLayoutEditorOnboardingWhenReady()
            }
            return
        }
        layoutEditorOnboarding = LayoutEditorOnboarding.install(using: self)
    }

    private func offerLayoutDirectionChoice(from source: CGRect, direction: OSCLayoutOrientation, generation: Int, original: Bool = false) {
        guard generation == layoutDirectionChangeGeneration, !isBeingDismissed else { return }
        guard (editorWorkingProfile ?? profilesManager.getSelectedProfile()).name != "Default" else {
            initialLayoutDirectionChoicePending = false
            initialLayoutDirection = nil
            orientationChoicePrimarySnapshot = nil
            installLayoutEditorOnboardingWhenReady()
            return
        }
        // A picker may still be closing after the size transition.
        guard view.window != nil, presentedViewController == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.offerLayoutDirectionChoice(from: source, direction: direction, generation: generation, original: original)
            }
            return
        }
        let alert = UIAlertController(title: original ? "Keep the original layout orientation?".localized : "Keep the previous layout orientation?".localized,
                                      message: original ? "Rearrange and resize widgets to keep the original landscape or portrait layout?".localized : "Rearrange and resize widgets to keep the previous landscape or portrait layout?".localized,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: original ? "Keep original layout".localized : "Yes".localized, style: .default) { [weak self, weak alert] _ in
            guard let self, let alert else { return }
            self.finishLayoutDirectionChoice(alert, source: source, direction: direction, generation: generation, keep: true)
        })
        // The original window-based resize has already completed. No keeps that result.
        alert.addAction(UIAlertAction(title: original ? "Use current orientation".localized : "No".localized, style: .cancel) { [weak self, weak alert] _ in
            guard let self, let alert else { return }
            self.finishLayoutDirectionChoice(alert, source: source, direction: direction, generation: generation, keep: false)
        })
        initialLayoutDirectionChoicePending = true
        layoutDirectionAlert = alert
        layoutEditorOnboarding?.isHidden = true
        present(alert, animated: true)
    }

    private func finishLayoutDirectionChoice(_ alert: UIAlertController, source: CGRect, direction: OSCLayoutOrientation,
                                             generation: Int, keep: Bool) {
        guard layoutDirectionChangeGeneration == generation else { return }
        initialLayoutDirectionChoicePending = true
        // Sequence the presentations explicitly. Starting a second presentation
        // inside UIAlertAction's automatic dismissal can lose that presentation.
        alert.dismiss(animated: true) { [weak self] in
            guard let self, self.layoutDirectionChangeGeneration == generation else { return }
            self.layoutDirectionAlert = nil
            self.initialLayoutDirection = nil
            if keep { self.keepWidgetLayoutDirection(from: source, direction: direction) }
            self.offerIndependentLayoutChoice(generation: generation)
        }
    }

    // MARK: - Independent layout creation (editor working copy; persisted on Save)

    private func offerIndependentLayoutChoice(generation: Int) {
        guard generation == layoutDirectionChangeGeneration, !isBeingDismissed else { return }
        let direction: OSCLayoutOrientation = view.bounds.width >= view.bounds.height ? .landscape : .portrait
        guard let working = editorWorkingProfile, OSCProfilesManager.canCreateIndependentLayouts(working),
              !OSCProfilesManager.hasIndependentLayouts(working), direction != working.layoutOrientation else {
            NSLog("[IndependentLayout] follow-up skipped: profile=%@, saved=%ld, viewport=%ld, embedded=%d, secondary=%d",
                  editorWorkingProfile?.name ?? "nil", editorWorkingProfile?.layoutOrientation.rawValue ?? -1,
                  direction.rawValue, editorWorkingProfile?.embedWithDefaultLayout ?? false,
                  editorWorkingProfile?.hasSecondaryLayout ?? false)
            initialLayoutDirectionChoicePending = false
            installLayoutEditorOnboardingWhenReady()
            return
        }
        initialLayoutDirectionChoicePending = true
        guard view.window != nil, presentedViewController == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.offerIndependentLayoutChoice(generation: generation)
            }
            return
        }
        let title = direction == .portrait ? "Save a separate portrait layout?".localized : "Save a separate landscape layout?".localized
        let alert = UIAlertController(title: title,
            message: "The original layout will be preserved. Both layouts will be stored when you save the profile.".localized,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Yes".localized, style: .default) { [weak self] _ in
            guard let self, self.layoutDirectionChangeGeneration == generation else { return }
            let preserved = self.orientationChoicePrimarySnapshot ?? working
            let independent = working.mutableCopy() as! OSCProfile
            OSCProfilesManager.storeLayout(preserved, in: independent, orientation: working.layoutOrientation)
            independent.hasSecondaryLayout = true
            if self.editorWidgetLayoutBounds != nil {
                OnScreenWidgetView.commitEditorWidgetGeometryToViewport(in: self.view)
            }
            self.editorWidgetLayoutBounds = nil
            self.editorWidgetLayoutOrientation = direction
            for widget in OnScreenWidgetView.mapping.values where widget.superview === self.view { widget.editorLayoutBounds = nil }
            let current = self.profilesManager.captureLayout(self.layoutOSC.oscButtonLayerPool, profile: independent, orientation: direction)
            OSCProfilesManager.storeLayout(current, in: independent, orientation: direction)
            self.editorWorkingProfile = independent
            self.hasSavedSinceLastWidgetReload = false
            self.finishIndependentLayoutChoice()
        })
        alert.addAction(UIAlertAction(title: "No".localized, style: .cancel) { [weak self] _ in
            guard let self, self.layoutDirectionChangeGeneration == generation else { return }
            self.finishIndependentLayoutChoice()
        })
        layoutDirectionAlert = alert
        layoutEditorOnboarding?.isHidden = true
        present(alert, animated: true)
    }

    private func finishIndependentLayoutChoice() {
        let finish = { [weak self] in
            guard let self else { return }
            self.layoutDirectionAlert = nil
            self.initialLayoutDirectionChoicePending = false
            self.initialLayoutDirection = nil
            self.orientationChoicePrimarySnapshot = nil
            if let selectedWidget = self.selectedWidget { self.refreshPanelForSelectedWidget(selectedWidget) }
            else { self.updateCurrentProfileTitle() }
            self.installLayoutEditorOnboardingWhenReady()
        }
        if let alert = layoutDirectionAlert, alert.presentingViewController != nil {
            alert.dismiss(animated: true, completion: finish)
        } else {
            finish()
        }
    }

    // MARK: - END Independent layout creation

    private func keepWidgetLayoutDirection(from source: CGRect, direction: OSCLayoutOrientation) {
        let target = WidgetCanvasView.canvasFrame(in: view.bounds, orientation: direction)
        OnScreenWidgetView.reflowEditorWidgets(in: view, from: source, to: target)
        editorWidgetLayoutBounds = target
        editorWidgetLayoutOrientation = direction
        hasSavedSinceLastWidgetReload = false
        if let selectedWidget { refreshPanelForSelectedWidget(selectedWidget) }
    }

    @objc private func deviceOrientationDidChange() {
        perform(#selector(handleOrientationChangeForOnScreenWidgets), with: self, afterDelay: 0)
    }

    @objc private func handleOrientationChangeForOnScreenWidgets() {
    
        if !viewWillBeResized { return }
        setupWidgetPanel()
        updateViewBounds()
    }

    private func updateViewBounds() {
        viewWillBeResized = false
        selectedWidget = nil
        selectedControllerLayer = nil
        profileSelectorViewController?.layoutViewBounds = view.bounds
        OSCProfilesManager.setLayoutViewBounds(view.bounds)
        OSCProfilesManager.setOnScreenWidgetViewsSet(onScreenWidgetViews)
        // reloadOnScreenWidgetViews()
    }

    @objc func OSCLayoutChanged() {
        undoButton.alpha = layoutOSC.layoutChanges.count > 0 ? 1.0 : 0.3
    }

    private func enableCommonWidgetTools() {
        tipTitleLabel.isHidden = true
        tipContentLabel.isHidden = true
        widgetSizeStack.isHidden = false
        widgetHeightStack.isHidden = false
        borderWidthAlphaStack.isHidden = false
        if isIPhone() { vibrationStyleStack.isHidden = false }
    }

    private func autoFitLabel(_ label: UILabel) {
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.3
        label.numberOfLines = 1
    }

    private func autoFitStack(_ stack: UIStackView) {
        let fittingSize = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        var newFrame = stack.frame
        newFrame.size = fittingSize
        stack.frame = newFrame
        updateClippedMask(for: stack)
        if #available(iOS 14, *) {
        } else {
            applyShadowForiOS13(stack)
        }
    }

    private func hideStickIndicators() {
        for case let widget as OnScreenWidgetView in view.subviews {
            widget.hideStickAnchor()
            widget.anchorBall.isHidden = true
        }
    }

    @objc private func switchAlphaSlider(_ sender: UITapGestureRecognizer) {
        guard widgetViewSelected else { return }
        alphaSliderMode = AlphaSliderMode(rawValue: (alphaSliderMode.rawValue + 1) % 4) ?? .widgetAlpha
        OnScreenWidgetView.isTweakingHighlight = alphaSliderMode == .highlightAlpha || borderWidthSliderMode == .highlightSize
        loadWidgetAlphas()
        layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.opacityLabelTapped)
    }

    @objc private func switchBorderWidthSlider(_ sender: UITapGestureRecognizer) {
        guard widgetViewSelected else { return }
        borderWidthSliderMode = BorderWidthSliderMode(rawValue: (borderWidthSliderMode.rawValue + 1) % 2) ?? .widgetBorderWidth
        OnScreenWidgetView.isTweakingHighlight = alphaSliderMode == .highlightAlpha || borderWidthSliderMode == .highlightSize
        loadWidgetWidths()
    }

    @objc private func switchDecelerationRateSlider(_ sender: UITapGestureRecognizer) {
        guard widgetViewSelected else { return }
        decelerationRateSliderMode = DecelerationRateSliderMode(rawValue: (decelerationRateSliderMode.rawValue + 1) % 2) ?? .decelerationRateX
        loadDecelerationRates()
    }

    private func setHiddenForWidgetHighlights(_ widget:OnScreenWidgetView) {
        widget.buttonDownVisualEffectLayer.isHidden = !OnScreenWidgetView.isTweakingHighlight
        widget.l3r3Indicator.isHidden = !widget.hasL3R3Indicator || !OnScreenWidgetView.isTweakingHighlight
        let hidden = !widget.isDirectionPad && !OnScreenWidgetView.isTweakingHighlight
        widget.anchorBall.isHidden = hidden
        widget.upIndicator.isHidden = hidden
        widget.downIndicator.isHidden = hidden
        widget.leftIndicator.isHidden = hidden
        widget.rightIndicator.isHidden = hidden
    }

    private func loadWidgetAlphas() {
        guard let selectedWidget, widgetViewSelected else { return }
        setHiddenForWidgetHighlights(selectedWidget)
        self.widgetAlphaSlider.isEnabled = selectedWidget.folded || !selectedWidget.isFolder
        switch alphaSliderMode {
        case .widgetAlpha:
            widgetAlphaSlider.maximumValue = 1
            widgetAlphaSlider.minimumValue = -1
            widgetAlphaSlider.value = Float(selectedWidget.originalBackgroundAlpha)
            widgetAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Opacity: %.2f", widgetAlphaSlider.value)
        case .labelAlpha:
            widgetAlphaSlider.maximumValue = 1
            widgetAlphaSlider.minimumValue = -1
            widgetAlphaSlider.value = Float(selectedWidget.originalLabelAlpha)
            widgetAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Label opacity: %.2f", widgetAlphaSlider.value)
        case .borderAlpha:
            widgetAlphaSlider.maximumValue = 1
            widgetAlphaSlider.minimumValue = -1
            widgetAlphaSlider.value = Float(selectedWidget.borderAlpha)
            widgetAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Border opacity: %.2f", widgetAlphaSlider.value)
        case .highlightAlpha:
            widgetAlphaSlider.maximumValue = 1
            widgetAlphaSlider.minimumValue = 0
            widgetAlphaSlider.value = Float(selectedWidget.highlightAlpha)
            widgetAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Highlight opacity: %.2f", widgetAlphaSlider.value)
        }
    }

    private func loadWidgetWidths() {
        guard let selectedWidget, widgetViewSelected else { return }
        setHiddenForWidgetHighlights(selectedWidget)
        switch borderWidthSliderMode {
        case .widgetBorderWidth:
            widgetBorderWidthSlider.minimumValue = 0
            widgetBorderWidthSlider.maximumValue = 8
            widgetBorderWidthSlider.setValue(Float(selectedWidget.borderWidth), animated: false)
            widgetBorderWidthLabel.text = LocalizationHelper.localizedString(forKey: "Border width: %.2f", widgetBorderWidthSlider.value)
        case .highlightSize:
            widgetBorderWidthSlider.minimumValue = 0.01
            widgetBorderWidthSlider.maximumValue = 2
            widgetBorderWidthSlider.setValue(Float(selectedWidget.highlightSizeFactor), animated: false)
            widgetBorderWidthLabel.text = LocalizationHelper.localizedString(forKey: "Highlight size: %.2f", widgetBorderWidthSlider.value)
        }
    }

    private func loadDecelerationRates() {
        guard let selectedWidget else { return }
        let value = decelerationRateSliderMode == .decelerationRateX ? selectedWidget.decelerationRateX : selectedWidget.decelerationRateY
        decelerationRateSlider.value = Float(value)
        let key = decelerationRateSliderMode == .decelerationRateX ? "DecelerationRateX: %.3f  " : "DecelerationRateY: %.3f  "
        decelerationRateLabel.text = LocalizationHelper.localizedString(forKey: key, decelerationRateSlider.value)
    }
    
    private func refreshPanelForSelectedWidget(_ widgetView: OnScreenWidgetView) {
        // hideStickIndicators()
        if ControllerUtil.gamepadArrivalReported {clearSickInput()}
        enableCommonWidgetTools()
        widgetViewSelected = true
        controllerLayerSelected = false

        if widgetView !== selectedWidget {
            selectedWidget?.setAutoTapIntervalByText(str: autoTapField.text ?? "")
        }
        
        widgetView.hideAllHighlightLayersOfAllWidgets(selfIncluded: true)

        autoFitLabel(currentProfileLabel)
        currentProfileLabel.textAlignment = .left
        currentProfileLabel.text = LocalizationHelper.localizedString(forKey: "  Profile: %@    Alias: %@    Cmd: %@    Parent: %@", profilesManager.getSelectedProfile().name.localizedProfileName, widgetView.widgetLabel, widgetView.cmdString,  (OnScreenWidgetView.mapping[widgetView.parentSequence]?.widgetLabel ?? "null").localized)
        if selectedWidget?.hasWalkSprintKeys == true {
            let cmdCounts = widgetView.comboButtonStrings.count
            currentProfileLabel.text = LocalizationHelper.localizedString(forKey: "  Cmd: %@    Sprint: %@    Walk: %@    Parent: %@",
                widgetView.cmdString, cmdCounts>0 ? widgetView.comboButtonStrings[0] : LocalizationHelper.localizedString(forKey: "null"),
                                                                          cmdCounts>1 ? widgetView.comboButtonStrings[1] : LocalizationHelper.localizedString(forKey: "null"), (OnScreenWidgetView.mapping[widgetView.parentSequence]?.widgetLabel ?? "null").localized)
        }
        
        undoButton.alpha = widgetView.layoutChanges.count > 1 ? 1.0 : 0.3

        widgetView.accessWidgetAttributes()

        sensitivityXStack.isHidden = !widgetView.hasSensitivityX
        if widgetView.hasSensitivityX {
            sensitivityXSlider.minimumValue = Float(widgetView.sensitivityXMin)
            sensitivityXSlider.maximumValue = Float(widgetView.sensitivityXMax)
            sensitivityXSlider.value = Float(widgetView.sensitivityFactorX)
            let key = widgetView.hasSensitivityY ? "SensitivityX: %.2f" : "Sensitivity: %.2f"
            sensitivityXLabel.text = LocalizationHelper.localizedString(forKey: key, widgetView.sensitivityFactorX)
            autoFitLabel(sensitivityXLabel)
        }

        sensitivityYStack.isHidden = !widgetView.hasSensitivityY
        if widgetView.hasSensitivityY {
            sensitivityYSlider.minimumValue = Float(widgetView.sensitivityYMin)
            sensitivityYSlider.maximumValue = Float(widgetView.sensitivityYMax)
            sensitivityYSlider.value = Float(widgetView.sensitivityFactorY)
            sensitivityYLabel.text = LocalizationHelper.localizedString(forKey: "SensitivityY: %.2f", widgetView.sensitivityFactorY)
            autoFitLabel(sensitivityYLabel)
        }

        minStickOffsetStack.isHidden = !widgetView.hasMinStickOffset
        if widgetView.hasMinStickOffset {
            minStickOffsetSlider.value = Float(widgetView.minStickOffset)
            minStickOffsetLabel.text = LocalizationHelper.localizedString(forKey: "Minimum offset: %.0f", widgetView.minStickOffset)
            autoFitLabel(minStickOffsetLabel)
        }

        walkModeThresholdStack.isHidden = !widgetView.isStickWheel
        if widgetView.isStickWheel {
            walkModeThresholdSlider.value = Float(widgetView.dWheelWalkModeThreshold)
            walkModeThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Walkmode threshold: %.0f   ", widgetView.dWheelWalkModeThreshold)
            autoFitLabel(walkModeThresholdLabel)
        }

        
        sprintKeyStack.isHidden = !(widgetView.hasWalkSprintKeys && !widgetView.comboButtonStrings.isEmpty)
        walkKeyStack.isHidden = !(widgetView.hasWalkSprintKeys && widgetView.comboButtonStrings.count > 1)
        if widgetView.hasWalkSprintKeys {
            let clampedWalkThreshold = min(widgetView.walkKeyThreshold, widgetView.sprintKeyThreshold)
            if clampedWalkThreshold != widgetView.walkKeyThreshold {
                widgetView.walkKeyThreshold = clampedWalkThreshold
            }
            
            sprintKeyThresholdSlider.value = Float(widgetView.sprintKeyThreshold)
            sprintKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: " Slide threshold: %0.2f  ", sprintKeyThresholdSlider.value)
            autoFitLabel(sprintKeyThresholdLabel)
            sprintKeySelector.selectedSegmentIndex = Int(widgetView.sprintKeyActionType.rawValue)

            walkKeyThresholdSlider.value = Float(widgetView.walkKeyThreshold)
            walkKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: " Slide threshold: %0.2f  ", walkKeyThresholdSlider.value)
            walkKeySelector.selectedSegmentIndex = Int(widgetView.walkKeyActionType.rawValue)
            autoFitLabel(walkKeyThresholdLabel)

            widgetView.updateMovementThresholdPreview()
        } else {
            widgetView.updateMovementThresholdPreview()
        }

        
        slideThresholdStack.isHidden = !widgetView.hasSlideThreshold
        if widgetView.hasSlideThreshold {
            slideThresholdSlider.minimumValue = Float(widgetView.slideThresholdMin)
            slideThresholdSlider.maximumValue = Float(widgetView.slideThresholdMax)
            slideThresholdSlider.value = Float(widgetView.slideThreshold)
            slideThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Slide threshold: %.1f   ", widgetView.slideThreshold)
            autoFitLabel(slideThresholdLabel)
        }

        yawFactorStack.isHidden = !widgetView.hasYawFactor
        if widgetView.hasYawFactor {
            yawFactorSlider.minimumValue = Float(widgetView.yawFactorMin)
            yawFactorSlider.maximumValue = Float(widgetView.yawFactorMax)
            yawFactorSlider.value = Float(widgetView.yawFactor)
            yawFactorLabel.text = LocalizationHelper.localizedString(forKey: "Yaw factor: %.2f", widgetView.yawFactor)
            autoFitLabel(yawFactorLabel)
        }

        pitchFactorStack.isHidden = !widgetView.hasPitchFactor
        if widgetView.hasPitchFactor {
            pitchFactorSlider.minimumValue = Float(widgetView.pitchFactorMin)
            pitchFactorSlider.maximumValue = Float(widgetView.pitchFactorMax)
            pitchFactorSlider.value = Float(widgetView.pitchFactor)
            pitchFactorLabel.text = LocalizationHelper.localizedString(forKey: "Pitch factor: %.2f", widgetView.pitchFactor)
            autoFitLabel(pitchFactorLabel)
        }

        rollFactorStack.isHidden = !widgetView.hasRollFactor
        if widgetView.hasRollFactor {
            rollFactorSlider.minimumValue = Float(widgetView.rollFactorMin)
            rollFactorSlider.maximumValue = Float(widgetView.rollFactorMax)
            rollFactorSlider.value = Float(widgetView.rollFactor)
            rollFactorLabel.text = LocalizationHelper.localizedString(forKey: "Roll factor: %.2f", widgetView.rollFactor)
            autoFitLabel(rollFactorLabel)
        }

        stickIndicatorOffsetStack.isHidden = !widgetView.hasStickIndicatorOffset
        if widgetView.hasStickIndicatorOffset {
            hideStickIndicators()
            widgetView.touchBeganLocation = CGPoint(x: widgetView.frame.width / 2, y: widgetView.frame.height / 4)
            widgetView.showStickIndicator()
            stickIndicatorOffsetSlider.value = Float(widgetView.stickIndicatorOffset)
            stickIndicatorOffsetSliderMoved(stickIndicatorOffsetSlider)
            autoFitLabel(stickIndicatorOffsetLabel)
        }

        anchorModeStack.isHidden = !widgetView.hasAnchorMode
        if !anchorModeStack.isHidden {
            anchorModeSelector.selectedSegmentIndex = widgetView.touchPointAnchored ? 1 : 0
            autoFitLabel(stickIndicatorOffsetLabel)
        }

        widgetSizeSlider.value = Float(widgetView.denormalizedWidthFactor)
        widgetSizeLabel.text = LocalizationHelper.localizedString(forKey: "Size: %.2f", widgetView.denormalizedWidthFactor)
        autoFitLabel(widgetSizeLabel)

        widgetHeightSlider.value = Float(widgetView.denormalizedHeightFactor)
        widgetHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height: %.2f", widgetView.denormalizedHeightFactor)
        autoFitLabel(widgetHeightLabel)

        componentSizeStack.isHidden = !widgetView.hasComponent
        componentSizeSlider.value = Float(widgetView.denormalizedComponentSizeFactor)
        componentSizeLabel.text = LocalizationHelper.localizedString(forKey: "Component size: %.2f   ", widgetView.denormalizedComponentSizeFactor)
        autoFitLabel(componentSizeLabel)

        loadWidgetAlphas()
        loadWidgetWidths()
        autoTapStack.isHidden = !widgetView.hasAutoTap
        autoTapField.text = widgetView.getAutoTapIntervalStr()
        autoTapField.textColor = .white
        autoTapField.keyboardType = .numbersAndPunctuation
        autoTapField.attributedPlaceholder = NSAttributedString(
            string: LocalizationHelper.localizedString(forKey: "autoTapTimerTip"),
            attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.77), .font: UIFont.systemFont(ofSize: 10)]
        )
        
        autoTapRepeatsField.text = widgetView.autoTapRepeats == 0 ? "∞" : "\(widgetView.autoTapRepeats)"
        autoTapRepeatsField.textColor = .white
        autoTapRepeatsField.keyboardType = .numbersAndPunctuation
        autoTapRepeatsField.attributedPlaceholder = NSAttributedString(
            string: LocalizationHelper.localizedString(forKey: "0 - infinite"),
            attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.77), .font: UIFont.systemFont(ofSize: 10)]
        )
        
        autoFitLabel(autoTapLabel)

        decelerationRateStack.isHidden = !widgetView.hasInertia
        decelerationRateSlider.value = Float(widgetView.decelerationRateX)
        loadDecelerationRates()
        autoFitLabel(decelerationRateLabel)

        mouseDownButtonStack.isHidden = !widgetView.isMousePadWithButtonActions
        mouseButtonDownSelector.selectedSegmentIndex = Int(widgetView.mouseButtonAction.rawValue)
        
        animatedStack.isHidden = !(widgetView.isMagnifier || widgetView.isFolder)
        animatedSelector.selectedSegmentIndex = widgetView.animatesTransition ? 1 : 0

        autoDockTimerStack.isHidden = !(widgetView.isFolder && widgetView.parentSequence == -1);
        autoDockTimerSlider.value = Float(widgetView.autoDockIdleDuration)
        autoDockTimerSliderMoved(autoDockTimerSlider)
        
        dockedAlphaStack.isHidden = !(widgetView.isFolder && widgetView.parentSequence == -1);
        dockedAlphaSlider.value = Float(widgetView.autoDockSettledAlpha)
        dockedAlphaSliderMoved(dockedAlphaSlider)

        buttonModeStack.isHidden = widgetView.widgetType != .button
        buttonModeSelector.selectedSegmentIndex = Int(widgetView.buttonMode.rawValue)
        
        collectedWidgetsStack.isHidden = !widgetView.isFolder
        collectedWidgetsSelector.selectedSegmentIndex = widgetView.folded ? 1 : 0
        revealModeSelector.selectedSegmentIndex = Int(widgetView.revealMode.rawValue)
        OnScreenWidgetView.set(folded: widgetView.folded, for: widgetView)
        
        self.bulkEditButton.isEnabled = collectedWidgetsSelector.selectedSegmentIndex == 0
        self.importFromOtherButton.isEnabled = collectedWidgetsSelector.selectedSegmentIndex == 0
        self.clearFolderButton.isEnabled = collectedWidgetsSelector.selectedSegmentIndex  == 0
        // self.placeHolderLabel1.isHidden = collectedWidgetsSelector.selectedSegmentIndex == 0
        
        // bulkMoveStack.isHidden = !widgetView.isFolder
        bulkMoveStack.isHidden = !(widgetView.isFolder || widgetView.parentSequence == -1)
        bulkMoveSelector.isEnabled = widgetView.isFolder
        clearFolderButton.isEnabled = widgetView.isFolder && !widgetView.folded
        importFromOtherButton.isEnabled = widgetView.isFolder && !widgetView.folded
        bulkMoveSelector.selectedSegmentIndex = widgetView.bulkMoveEnabled ? 1 : 0
        if !widgetView.isFolder {
            bulkMoveSelector.selectedSegmentIndex = 0
        }

        setBulkEditStackHidden(!(bulkEditEnabled && widgetView.isFolder && !widgetView.folded))
                
        if isIPhone() {
            vibrationStyleStack.isHidden = !widgetView.hasHapticFeedback
            vibrationStyleSelector.selectedSegmentIndex = widgetView.vibrationStyle
        }
        autoFitStack(widgetPanelStack)
    }

    @objc private func widgetViewTapped(_ notification: Notification) {
        guard let widgetView = notification.object as? OnScreenWidgetView else { return }
        selectedWidget = widgetView
        layoutOSC.updateGuidelinesFor(onScreenWidget: widgetView)
        if bulkEditEnabled {
            bulkEditButtonTapped(bulkEditButton) // this will call refreshPanelForSelectedWidget too
            return
        }
        refreshPanelForSelectedWidget(widgetView)
        if widgetView === onboardingFolderWidget {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.folderSelected)
        }
        if widgetView === onboardingImportFolderWidget {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.importFolderSelected)
        }
        if widgetView === onboardingCreatedWidget {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.createdWidgetSelected)
        }
        if widgetView === onboardingStorageFolder {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.storedFolderSelected)
        }
        if widgetView === onboardingFolderWidget, let folder = onboardingStorageFolder,
           folder.folded, onboardingCreatedWidget?.parentSequence == folder.sequence {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.rootFolderSelected)
        }
    }

    @objc private func legacyOscLayerTapped(_ notification: Notification) {
        guard let controllerLayer = notification.object as? CALayer else { return }
        enableCommonWidgetTools()
        hideStickIndicators()
        widgetViewSelected = false
        selectedWidget = nil
        autoTapStack.isHidden = true
        stickIndicatorOffsetStack.isHidden = true
        sensitivityXStack.isHidden = true
        sensitivityYStack.isHidden = true
        sprintKeyStack.isHidden = true
        walkKeyStack.isHidden = true
        mouseDownButtonStack.isHidden = true
        decelerationRateStack.isHidden = true

        controllerLayerSelected = true
        selectedControllerLayer = controllerLayer
        controllerLoadedBounds = controllerLayer.bounds

        autoFitLabel(currentProfileLabel)
        currentProfileLabel.textAlignment = .left
        currentProfileLabel.text = LocalizationHelper.localizedString(forKey: "  Profile: %@    Widget: %@", profilesManager.getSelectedProfile().name.localizedProfileName, selectedControllerLayer?.name ?? "")

        let sizeFactor = OnScreenControls.getControllerLayerSizeFactor(controllerLayer)
        widgetSizeSlider.value = Float(sizeFactor)
        widgetHeightSlider.value = Float(sizeFactor)
        let alpha = layoutOSC.getControllerLayerOpacity(controllerLayer)
        widgetAlphaSlider.value = Float(alpha)
        widgetSizeLabel.text = LocalizationHelper.localizedString(forKey: "Size: %.2f", sizeFactor)
        widgetHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height: %.2f", sizeFactor)
        widgetAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Opacity: %.2f", alpha)
        if isIPhone() {
            vibrationStyleStack.isHidden = false
            if let style = OnScreenControls.layerVibrationStyleDic()?.object(forKey: controllerLayer.name ?? "") as? NSNumber {
                vibrationStyleSelector.selectedSegmentIndex = style.intValue
            }
        }
        autoFitStack(widgetPanelStack)
    }

    @IBAction func closeTapped(_ sender: Any?) {
        guard profilesManager.getSelectedProfile().name != "Default",
              !hasSavedSinceLastWidgetReload else {
            dismissLayoutEditor()
            return
        }

        AlertControllerUtil.cancelButtonString = "Exit Directly".localized
        AlertControllerUtil.showAlert(
            in: self,
            title: "Save Changes".localized,
            message: "Save changes before closing?".localized,
            withCancel: true,
            buttonTitle: "Save".localized,
            countdown: 0,
            completion: { [weak self] in
                guard let self else { return }
                if !AlertControllerUtil.actionCancelled {
                    self.saveTapped(nil)
                }
                self.dismissLayoutEditor()
            }
        )
    }

    private func dismissLayoutEditor() {
        clearSickInput()
        dismiss(animated: true) {
            OnScreenWidgetView.trackPointEnabled = self.originalTrackPointEnabled
        }
    }

    @IBAction func trashCanTapped(_ sender: Any?) {
        let alert = UIAlertController(
            title: LocalizationHelper.localizedString(forKey: "Delete Buttons Here"),
            message: LocalizationHelper.localizedString(forKey: "Drag and drop buttons onto this trash can to remove them from the interface"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Ok"), style: .default))
        present(alert, animated: true)
    }

    @IBAction func undoTapped(_ sender: Any?) {
        let alert = UIAlertController(
            title: LocalizationHelper.localizedString(forKey: "Nothing to Undo"),
            message: LocalizationHelper.localizedString(forKey: "There are no changes to undo"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Ok"), style: .default))

        if !widgetViewSelected {
            if layoutOSC.layoutChanges.count > 0,
               let buttonState = layoutOSC.layoutChanges.lastObject as? OnScreenButtonState,
               let buttonLayer = layoutOSC.controllerLayer(fromName: buttonState.name) {
                buttonLayer.position = buttonState.position
                buttonLayer.isHidden = buttonState.isHidden
                if buttonLayer.name == "dPad" {
                    layoutOSC._upButton.isHidden = buttonState.isHidden
                    layoutOSC._rightButton.isHidden = buttonState.isHidden
                    layoutOSC._downButton.isHidden = buttonState.isHidden
                    layoutOSC._leftButton.isHidden = buttonState.isHidden
                }
                if buttonLayer.name == "leftStickBackground" {
                    layoutOSC._leftStick.isHidden = buttonState.isHidden
                }
                if buttonLayer.name == "rightStickBackground" {
                    layoutOSC._rightStick.isHidden = buttonState.isHidden
                }
                layoutOSC.layoutChanges.removeLastObject()
                OSCLayoutChanged()
            } else {
                present(alert, animated: true)
            }
        } else if let selectedWidget {
            if selectedWidget.layoutChanges.count > 1 {
                selectedWidget.undoRelocation()
            } else {
                present(alert, animated: true)
            }
            undoButton.alpha = selectedWidget.layoutChanges.count > 1 ? 1.0 : 0.3
        }
    }

    private func presentInvalidWidgetCommandAlert() {
        let alert = UIAlertController(
            title: LocalizationHelper.localizedString(forKey: "Invalid Input"),
            message: LocalizationHelper.localizedString(forKey: "Check the command and parameter."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Read Widget Instruction"), style: .default) { _ in
            guard let url = URL(string: LocalizationHelper.localizedString(forKey: "onScreenWidgetStackDoc")),
                  UIApplication.shared.canOpenURL(url) else { return }
            UIApplication.shared.open(url)
        })
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "OK"), style: .default))
        present(alert, animated: true)
    }

    private func isWidgetParamsValid(_ params: NSMutableDictionary) -> Bool {
        let cmdString = (params["cmdString"] as? String ?? "").uppercased()
        let buttonLabel = params["buttonLabel"] as? String ?? ""
        var widgetShape = (params["shape"] as? String ?? "").lowercased()

        params["cmdString"] = cmdString
        let noValidKeyboardString = CommandManager.shared.extractAutoReleaseButtonStrings(from: cmdString) == nil
        let noValidSuperCombo = CommandManager.shared.extractCmdStrings(from: cmdString) == nil
        let noValidMouse = !CommandManager.mouseButtonMappings.keys.contains(cmdString)
        let noValidTouchPad = !CommandManager.touchPadCmds.contains(cmdString)
        let noValidOsc = !CommandManager.oscButtonMappings.keys.contains(cmdString)
        let noValidFunctional = !CommandManager.functionalButtonCmds.contains(cmdString)
        let noValidMotion = !CommandManager.motionControlButtonCmds.contains(cmdString)
        var invalid = noValidKeyboardString && noValidMouse && noValidTouchPad && noValidOsc && noValidFunctional && noValidSuperCombo && noValidMotion

        if buttonLabel.isEmpty {
            params["buttonLabel"] = cmdString.lowercased().capitalized
        }

        let validShapes: Set<String> = ["round", "square", "largesquare"]
        if widgetShape == "r" { widgetShape = "round" }
        else if widgetShape == "s" { widgetShape = "square" }
        else if widgetShape.isEmpty { widgetShape = "default" }
        else if !validShapes.contains(widgetShape) { invalid = true }
        params["shape"] = widgetShape

        if invalid { presentInvalidWidgetCommandAlert() }
        return !invalid
    }

    private func updateWidget(_ widget: OnScreenWidgetView, params: NSMutableDictionary, createNew: Bool) {
        guard isWidgetParamsValid(params) else { return }
        let profile = OSCProfilesManager.sharedManager(.zero).getSelectedProfile()
        let newWidget = OnScreenWidgetView.widget(
            cmdString: params["cmdString"] as? String ?? "",
            buttonLabel: params["buttonLabel"] as? String ?? "",
            shape: params["shape"] as? String ?? "",
            profile: profile
        )
        
        guard let newWidget = newWidget else {return}

        newWidget.sequence = widget.sequence
        newWidget.autoDockIdleDuration = widget.autoDockIdleDuration
        newWidget.autoDockSettledAlpha = widget.autoDockSettledAlpha
        newWidget.revealMode = widget.revealMode
        newWidget.bulkMoveEnabled = widget.bulkMoveEnabled
        newWidget.editorLayoutBounds = editorWidgetLayoutBounds
        newWidget.layoutUpdateDelegate = self
        newWidget.translatesAutoresizingMaskIntoConstraints = false
        newWidget.widthFactor = widget.widthFactor
        newWidget.heightFactor = widget.heightFactor
        newWidget.borderWidth = widget.borderWidth
        newWidget.highlightSizeFactor = widget.highlightSizeFactor
        newWidget.autoTapInterval = widget.autoTapInterval
        newWidget.autoTapRepeats = widget.autoTapRepeats
        newWidget.sensitivityFactorY = widget.sensitivityFactorY
        newWidget.slideThreshold = widget.slideThreshold
        newWidget.yawFactor = widget.yawFactor
        newWidget.pitchFactor = widget.pitchFactor
        newWidget.rollFactor = widget.rollFactor
        newWidget.decelerationRateX = widget.decelerationRateX
        newWidget.decelerationRateY = widget.decelerationRateY
        newWidget.dWheelWalkModeThreshold = widget.dWheelWalkModeThreshold
        newWidget.minStickOffset = widget.minStickOffset
        newWidget.setVibration(style: Int(widget.vibrationStyle))
        newWidget.mouseButtonAction = widget.mouseButtonAction
        newWidget.animatesTransition = widget.animatesTransition
        newWidget.sprintKeyActionType = widget.sprintKeyActionType
        newWidget.sprintKeyThreshold = widget.sprintKeyThreshold
        newWidget.walkKeyActionType = widget.walkKeyActionType
        newWidget.walkKeyThreshold = widget.walkKeyThreshold

        guard newWidget.widgetType == widget.widgetType else { return }
        view.insertSubview(newWidget, belowSubview: widgetPanelStack)
        newWidget.accessWidgetAttributes()
        newWidget.folded = newWidget.isFolder && widget.folded
        newWidget.buttonMode = (newWidget.widgetType == .button && newWidget.touchPadString != "") ? .regular : widget.buttonMode
        newWidget.gamingWidgetStyle = WidgetAdditionalPayload(dictionary: params[WidgetAdditionalPayload.payloadKey] as? NSDictionary).gamingWidgetStyle ?? widget.gamingWidgetStyle
        let styleChanged = newWidget.gamingWidgetStyle != widget.gamingWidgetStyle
        let directionPadHasSizeDefaults = newWidget.isDirectionPad && newWidget.gamingWidgetStyle.directionPadDefaults.widthFactor != nil
        let appliesDirectionPadTemplate = directionPadHasSizeDefaults && styleChanged
        let appliesFullDirectionPadTemplate = appliesDirectionPadTemplate && newWidget.gamingWidgetStyle == .recessedDpad
        let preservesGamingWidgetSettings = !newWidget.isDisplacementBasedStickPad || !styleChanged
        if !styleChanged && (directionPadHasSizeDefaults
            || (newWidget.isDisplacementBasedStickPad && newWidget.gamingWidgetStyle.defaultJoystickSizeFactors != nil)) {
            newWidget.widthFactor = widget.widthFactor
            newWidget.heightFactor = widget.heightFactor
        }
        if preservesGamingWidgetSettings {
            newWidget.sensitivityFactorX = widget.sensitivityFactorX
            newWidget.sensitivityFactorY = widget.sensitivityFactorY
            if !appliesDirectionPadTemplate { newWidget.componentSizeFactor = widget.componentSizeFactor }
        }
        newWidget.touchPointAnchored = widget.touchPointAnchored
        newWidget.stickIndicatorOffset = widget.stickIndicatorOffset

        if createNew {
            newWidget.setLocation(position: CGPoint(x: 90, y: 130))
            newWidget.sequence = newWidget.getAvailableSequence()
        } else {
            newWidget.setLocation(position: widget.center)
            newWidget.sequenceSet = widget.sequenceSet
            newWidget.parentSequence = widget.parentSequence
        }

        OnScreenWidgetView.set(widget: newWidget, for: newWidget.sequence)
        newWidget.sizeReference = widget.sizeReference
        newWidget.resizeWidgetView()
        
        if preservesGamingWidgetSettings && !appliesFullDirectionPadTemplate {
            newWidget.adjustTransparency(alpha: widget.originalBackgroundAlpha, tweakBorderAlpha: false)
        }
        newWidget.tweakLabelAlpha(alpha: widget.originalLabelAlpha)
        if newWidget.isFolder {newWidget.reverseColorPhase(reversed: !newWidget.folded)}

        newWidget.tweakBorderAlpha(alpha: widget.borderAlpha)
        if !appliesFullDirectionPadTemplate { newWidget.tweakHighlightAlpha(alpha: widget.highlightAlpha) }
        newWidget.adjustBorder(width: widget.borderWidth)
        onScreenWidgetViews.add(newWidget)
        selectedWidget = newWidget
        if !createNew {
            onScreenWidgetViews.remove(widget)
            widget.removeFromSuperview()
        }
    }

    private func createWidgetFromParams(_ params: NSMutableDictionary) {
        guard isWidgetParamsValid(params) else { return }
        let profile = OSCProfilesManager.sharedManager(.zero).getSelectedProfile()
        let widgetView = OnScreenWidgetView.widget(
            cmdString: params["cmdString"] as? String ?? "",
            buttonLabel: params["buttonLabel"] as? String ?? "",
            shape: params["shape"] as? String ?? "",
            profile: profile
        )
        
        guard let widgetView = widgetView else {return}
        if let style = WidgetAdditionalPayload(dictionary: params[WidgetAdditionalPayload.payloadKey] as? NSDictionary).gamingWidgetStyle {
            widgetView.gamingWidgetStyle = style
        }
        
        view.insertSubview(widgetView, belowSubview: widgetPanelStack)
        widgetView.isHidden = true
        widgetView.sequence = widgetView.getAvailableSequence()
        OnScreenWidgetView.set(widget: widgetView, for: widgetView.sequence)
        widgetView.editorLayoutBounds = editorWidgetLayoutBounds
        widgetView.layoutUpdateDelegate = self
        widgetView.translatesAutoresizingMaskIntoConstraints = false
        onScreenWidgetViews.add(widgetView)
        widgetView.setLocation(position: CGPoint(x: 90, y: 130))
        widgetView.isHidden = false
        widgetView.resizeWidgetView()
        let componentSizeFactor = widgetView.componentSizeFactor
        widgetView.componentSizeFactor = componentSizeFactor
        widgetView.setVibration(style: Int(UIImpactFeedbackGenerator.FeedbackStyle.light.rawValue))
        if layoutEditorOnboarding?.layoutEditorOnboardingPickerLessonActive == true {
            onboardingCreatedWidget = widgetView
        }
        layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.compositeCreated)
    }

    private func configureWidgetAlertTextField(
        _ textField: UITextField,
        labelText: String,
        placeholder: String,
        keyboardType: UIKeyboardType,
        text: String? = nil,
        isEnabled: Bool = true
    ) {
        let label = UILabel()
        label.text = LocalizationHelper.localizedString(forKey: labelText)
        label.font = .systemFont(ofSize: 15)
        label.sizeToFit()
        textField.leftView = label
        textField.leftViewMode = .always
        textField.attributedPlaceholder = GenericUtils.getAtrributedPlaceHolder(text: LocalizationHelper.localizedString(forKey: placeholder))
        textField.font = .systemFont(ofSize: 15)
        textField.keyboardType = keyboardType
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.delegate = self
        textField.text = text
        textField.isEnabled = isEnabled
    }

    private func presentLegacyAddWidgetAlert() {
        let params = NSMutableDictionary()
        let alertController = UIAlertController(
            title: LocalizationHelper.localizedString(forKey: ""),
            message: LocalizationHelper.localizedString(forKey: "New On-Screen Widget"),
            preferredStyle: .alert
        )

        alertController.addTextField { [weak self] textField in
            self?.configureWidgetAlertTextField(
                textField,
                labelText: "Command: ",
                placeholder: "e.g. ctrl, lswheel, wasdpad...",
                keyboardType: .asciiCapable
            )
        }

        alertController.addTextField { [weak self] textField in
            self?.configureWidgetAlertTextField(
                textField,
                labelText: "Label: ",
                placeholder: "optional",
                keyboardType: .default
            )
        }

        alertController.addTextField { [weak self] textField in
            self?.configureWidgetAlertTextField(
                textField,
                labelText: "Shape: ",
                placeholder: "r - round/circle, s - square/rect",
                keyboardType: .asciiCapable
            )
        }

        let readInstruction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Read Widget Instruction"), style: .default) { _ in
            if let url = URL(string: LocalizationHelper.localizedString(forKey: "onScreenWidgetStackDoc")),
               UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }

        let cancelAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Cancel"), style: .cancel)
        let okAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "OK"), style: .default) { [weak self, weak alertController] _ in
            guard let self, let fields = alertController?.textFields, fields.count >= 3 else { return }
            params["cmdString"] = fields[0].text ?? ""
            params["buttonLabel"] = fields[1].text ?? ""
            params["shape"] = fields[2].text ?? ""
            self.createWidgetFromParams(params)
        }

        alertController.addAction(readInstruction)
        alertController.addAction(cancelAction)
        alertController.addAction(okAction)
        present(alertController, animated: true)
    }

    private func presentLegacyEditWidgetAlert(for widget: OnScreenWidgetView) {
        let params = NSMutableDictionary()
        let alertController = UIAlertController(
            title: LocalizationHelper.localizedString(forKey: ""),
            message: LocalizationHelper.localizedString(forKey: "Edit Selected Widget"),
            preferredStyle: .alert
        )

        alertController.addTextField { [weak self] textField in
            self?.configureWidgetAlertTextField(
                textField,
                labelText: "Command: ",
                placeholder: "e.g. ctrl, lswheel, wasdpad...",
                keyboardType: .asciiCapable,
                text: widget.cmdString.lowercased()
            )
        }

        alertController.addTextField { [weak self] textField in
            self?.configureWidgetAlertTextField(
                textField,
                labelText: "Label: ",
                placeholder: "optional",
                keyboardType: .default,
                text: widget.widgetLabel
            )
        }

        alertController.addTextField { [weak self] textField in
            self?.configureWidgetAlertTextField(
                textField,
                labelText: "Shape: ",
                placeholder: "r - round/circle, s - square/rect",
                keyboardType: .asciiCapable,
                text: widget.shape,
                isEnabled: widget.shape != "largeSquare"
            )
        }

        let createNewAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Create New"), style: .default) { [weak self, weak alertController] _ in
            guard let self, let fields = alertController?.textFields, fields.count >= 3 else { return }
            params["cmdString"] = fields[0].text ?? ""
            params["buttonLabel"] = fields[1].text ?? ""
            params["shape"] = fields[2].text ?? ""
            self.updateWidget(widget, params: params, createNew: true)
        }

        let modifyAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Modify"), style: .default) { [weak self, weak alertController] _ in
            guard let self, let fields = alertController?.textFields, fields.count >= 3 else { return }
            params["cmdString"] = fields[0].text ?? ""
            params["buttonLabel"] = fields[1].text ?? ""
            params["shape"] = fields[2].text ?? ""
            self.updateWidget(widget, params: params, createNew: false)
        }

        let cancelAction = UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Cancel"), style: .default)

        alertController.addAction(createNewAction)
        alertController.addAction(modifyAction)
        alertController.addAction(cancelAction)
        present(alertController, animated: true)
    }

    @IBAction func addTapped(_ sender: Any?) {
        GenericUtils.autoPopSoftKeyboard = false
        if #available(iOS 13.0, *) {
            let pickerViewController = WidgetPickerViewController()
            pickerViewController.delegate = self
            pickerViewController.tabIdentifiers = ["gamepad", "keyboard", "functional","shortcuts"]
            pickerViewController.initialTabIdentifier = "gamepad"
            if let tour = layoutEditorOnboarding, tour.layoutEditorOnboardingPickerLessonActive {
                let bridge = WidgetPickerOnboardingBridge()
                bridge.onOpened = { [weak tour] in tour?.layoutEditorOnboardingDidPerform(.pickerOpened) }
                bridge.onClosed = { [weak tour] in tour?.layoutEditorOnboardingDidPerform(.pickerClosed) }
                bridge.onSelectionChanged = { [weak tour] in tour?.layoutEditorOnboardingPickerSelectionChanged($0) }
                bridge.onSheetChanged = { [weak tour] visible in
                    tour?.layoutEditorOnboardingDidPerform(visible ? .createSheetOpened : .createSheetClosed)
                }
                pickerViewController.onboardingBridge = bridge
                onboardingWidgetPicker = pickerViewController
            }
            pickerViewController.presentOverFullScreen(from: self)
            return
        }

        presentLegacyAddWidgetAlert()
    }

    @available(iOS 13.0, *)
    func widgetPickerViewController(_ controller: WidgetPickerViewController, didCreateWidget payload: NSDictionary) {
        let params = payload.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        let pickerAction = ((params["pickerAction"] as? String) ?? "").lowercased()
        params.removeObject(forKey: "pickerAction")
        if pickerAction == "modify", let selectedWidget {
            updateWidget(selectedWidget, params: params, createNew: false)
            return
        }
        if pickerAction == "create", controller.isEditMode, let selectedWidget {
            updateWidget(selectedWidget, params: params, createNew: true)
            return
        }
        createWidgetFromParams(params)
    }

    @IBAction func editTapped(_ sender: Any?) {
        GenericUtils.autoPopSoftKeyboard = false
        guard let selectedWidget else {
            AlertControllerUtil.autoCompletion = true
            AlertControllerUtil.showAlert(in: self, title: "", message: LocalizationHelper.localizedString(forKey: "No widget selected"), withCancel: false, buttonTitle: "", countdown: 1, action: {}, completion: {})
            return
        }
        if #available(iOS 13.0, *) {
            let pickerViewController = WidgetPickerViewController()
            pickerViewController.delegate = self
            pickerViewController.tabIdentifiers = ["gamepad", "keyboard", "functional", "shortcuts"]
            pickerViewController.initialTabIdentifier = "gamepad"
            pickerViewController.isEditMode = true
            pickerViewController.initialCmdString = selectedWidget.cmdString
            pickerViewController.initialButtonLabel = selectedWidget.widgetLabel
            pickerViewController.initialShape = selectedWidget.shape
            pickerViewController.initialAdditionalPayload = WidgetAdditionalPayload(gamingWidgetStyle: selectedWidget.gamingWidgetStyle)
            if let tour = layoutEditorOnboarding, tour.layoutEditorOnboardingEditingLessonActive,
               selectedWidget === onboardingCreatedWidget {
                let bridge = WidgetPickerOnboardingBridge()
                bridge.stage = .editCombination
                bridge.onOpened = { [weak tour] in tour?.layoutEditorOnboardingDidPerform(.pickerOpened) }
                bridge.onClosed = { [weak tour] in tour?.layoutEditorOnboardingDidPerform(.pickerClosed) }
                pickerViewController.onboardingBridge = bridge
                onboardingWidgetPicker = pickerViewController
            }
            pickerViewController.presentOverFullScreen(from: self)
            return
        }

        presentLegacyEditWidgetAlert(for: selectedWidget)
    }

    @IBAction func saveTapped(_ sender: Any?) {
        
        if false {
            let targetProfile = profilesManager.getAllProfiles()[0]
            let currentProfile = profilesManager.getSelectedProfile()
            // currentProfile.name = "RPG游戏示例 / RPG example (ZZZ in Genshin style)"
            currentProfile.name = "Default"
            // currentProfile.name = "Editable default";
            profilesManager.replace(targetProfile as! OSCProfile, with: currentProfile)
        }
         
        clearSickInput()
        OSCProfilesManager.setLayoutViewBounds(view.bounds)
        let viewportDirection: OSCLayoutOrientation = view.bounds.width >= view.bounds.height ? .landscape : .portrait
        if editorWidgetLayoutBounds != nil,
           !OSCProfilesManager.hasIndependentLayouts(editorWorkingProfile ?? profilesManager.getSelectedProfile()) {
            // A single layout is authored in the viewport being saved. Bake the
            // kept arrangement before changing its recorded orientation.
            OnScreenWidgetView.commitEditorWidgetGeometryToViewport(in: view)
            editorWidgetLayoutBounds = nil
        }
        let success = profilesManager.updateSelectedProfile(layoutOSC.oscButtonLayerPool,
                                                            layoutOrientation: viewportDirection,
                                                            workingProfile: editorWorkingProfile)
        hasSavedSinceLastWidgetReload = success
        if success {
            editorWidgetLayoutOrientation = viewportDirection
            editorWorkingProfile = profilesManager.getSelectedProfile().mutableCopy() as? OSCProfile
            if selectedWidget == nil { updateCurrentProfileTitle() }
        }
        guard sender != nil else { return }
        presentLayoutSaveConfirmation(success: success,
                                      embedWithDefaultLayout: profilesManager.getSelectedProfile().embedWithDefaultLayout)
    }

    private func presentLayoutSaveConfirmation(success: Bool, embedWithDefaultLayout: Bool) {
        let message = success
            ? LocalizationHelper.localizedString(forKey: "profileSaveTip")
            : LocalizationHelper.localizedString(forKey: "Profile Default can not be overwritten")
        let alert = UIAlertController(title: success ? LocalizationHelper.localizedString(forKey: "Profile updated successfully") : "", message: message, preferredStyle: .alert)
        if success {
            let embeddingTitle = embedWithDefaultLayout ? "Cancel embedding".localized : "Embed with default layout".localized
            let embeddingAction = UIAlertAction(title: embeddingTitle, style: .default) { [weak self, weak alert] _ in
                guard let self, let alert else { return }
                // UIAlertAction dismisses its alert. Rebuild after dismissal with
                // the pending choice; persist only when the user confirms.
                alert.dismiss(animated: false) { [weak self] in
                    guard let self else { return }
                    self.presentLayoutSaveConfirmation(success: success, embedWithDefaultLayout: !embedWithDefaultLayout)
                }
            }
            alert.addAction(embeddingAction)
        }
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Ok"), style: .default) { [weak self] _ in
            guard let self else { return }
            if success {
                let profile = self.profilesManager.getSelectedProfile()
                if profile.embedWithDefaultLayout != embedWithDefaultLayout {
                    profile.embedWithDefaultLayout = embedWithDefaultLayout
                    self.editorWorkingProfile?.embedWithDefaultLayout = embedWithDefaultLayout
                    self.profilesManager.replaceSelectedProfile(with: profile, overwriteDefault: false)
                }
            }
            self.onboardingSaveAlert = nil
            if success { self.layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.layoutSaveConfirmed) }
        })
        if success { onboardingSaveAlert = alert }
        present(alert, animated: true) { [weak self] in
            if success { self?.layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.saveDialogOpened) }
        }
    }

    @objc func updateGuidelinesForOnScreenWidget(_ sender: Any) {
        guard let widget = sender as? OnScreenWidgetView else { return }
        layoutOSC.updateGuidelinesFor(onScreenWidget: widget)
        view.bringSubviewToFront(widget)
        let overlapping = layerIsOverlappingWithTrashcanButton(widget.layer)
        selectedWidget?.isOverlappingWithTrashcan = overlapping
        let color = overlapping ? UIColor.red : trashCanStoryBoardColor ?? UIColor.systemTeal
        trashCanButton.tintColor = color
        trashCanButton.titleLabel?.textColor = color
        if overlapping, let selectedWidget {
            OnScreenWidgetView.setFree(widget: selectedWidget)
        }
        undoButton.alpha = 1.0
    }

    private func isIPhone() -> Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    private func clearSickInput() {
        if selectedWidget != nil && widgetViewSelected && ControllerUtil.gamepadArrivalReported {
            OnScreenControls.shared()?.clearLeftStickTouchPadFlag()
            OnScreenControls.shared()?.clearRightStickTouchPadFlag()
        }
    }

    private func updateClippedMask(for view: UIView) {
        if isIPhone() {
            let maskLayer = CAShapeLayer()
            view.layer.mask = nil
            let visibleRect = view.bounds.insetBy(dx: 40, dy: 0)
            maskLayer.path = UIBezierPath(roundedRect: visibleRect, cornerRadius: 12).cgPath
            view.layer.mask = maskLayer
        }
    }

    private func applyShadowForiOS13(_ stack: UIStackView) {
        stack.backgroundColor = .clear
        for view in stack.arrangedSubviews {
            if let subStack = view as? UIStackView {
                for subview in subStack.arrangedSubviews {
                    if let label = subview as? UILabel {
                        label.backgroundColor = (label === widgetAlphaLabel || label === decelerationRateLabel)
                            ? .clear : UIColor.black.withAlphaComponent(0.5)
                        label.layer.cornerRadius = 6
                        label.clipsToBounds = label !== widgetAlphaLabel
                        label.textAlignment = .center
                    } else {
                        subview.tintColor = .systemTeal
                        subview.layer.shadowColor = UIColor.black.withAlphaComponent(0.9).cgColor
                        subview.layer.shadowOffset = CGSize(width: 1, height: 1)
                        subview.layer.shadowOpacity = 1
                        subview.layer.shadowRadius = 5
                    }
                }
            } else {
                view.layer.cornerRadius = 10
                view.clipsToBounds = true
                view.backgroundColor = UIColor.black.withAlphaComponent(0.5)
            }
        }
    }

    @objc private func handleProfileSelectorDismiss() {
        
        switch profileSelectorLoadingMode {
        case .selectProfileFromLayoutTool:
            if profileSelectorViewController?.loadingMode != .pickProfileData {
                setupWidgetPanel()
            }
            else {
                widgetPanelStack.isHidden = false
            }
        case .selectProfileFromMainFrame, .selectProfileFromStreamView:
            clearOnScreenWidgets()
            dismiss(animated: false)
        case .pickProfile:
            clearOnScreenWidgets()
            dismiss(animated: false)
        case .pickProfileData:
            widgetPanelStack.isHidden = false
        }
    }

    private func addInnerAnalogSticksToOuterAnalogLayers() {
        layoutOSC._rightStickBackground.addSublayer(layoutOSC._rightStick)
        layoutOSC._rightStick.position = CGPoint(x: layoutOSC._rightStickBackground.frame.width / 2, y: layoutOSC._rightStickBackground.frame.height / 2)
        layoutOSC._leftStickBackground.addSublayer(layoutOSC._leftStick)
        layoutOSC._leftStick.position = CGPoint(x: layoutOSC._leftStickBackground.frame.width / 2, y: layoutOSC._leftStickBackground.frame.height / 2)
    }

    
    @objc private func moveToolbar(_ sender: UIGestureRecognizer) {
        let toolbarTopConstraint = UIDevice.current.model.hasPrefix("iPad") ? toolbarTopConstraintiPad! : toolbarTopConstraintiPhone!
        if !isToolbarHidden {
            UIView.animate(withDuration: 0.2, animations: {
                toolbarTopConstraint.constant -= self.toolbarRootView.frame.height
                self.view.layoutIfNeeded()
            }, completion: { finished in
                if finished {
                    self.isToolbarHidden = true
                    self.chevronImageView.image = UIImage(named: "ChevronCompactDown")
                }
            })
        } else {
            UIView.animate(withDuration: 0.2, animations: {
                toolbarTopConstraint.constant += self.toolbarRootView.frame.height
                self.view.layoutIfNeeded()
            }, completion: { finished in
                if finished {
                    self.isToolbarHidden = false
                    self.chevronImageView.image = UIImage(named: "ChevronCompactUp")
                }
            })
        }
    }

    private func handleMissingToolBarIcon(_ view: UIView) {
        for subview in view.subviews {
            if let button = subview as? UIButton {
                button.imageView?.image = button.imageView?.image?.withRenderingMode(.alwaysTemplate)
                button.tintColor = .systemTeal
                if #available(iOS 13.0, *) {
                } else {
                    button.titleLabel?.font = UIFont.systemFont(ofSize: 18, weight: .medium)
                    button.setImage(nil, for: .normal)

                    if button === exitButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Exit"), for: .normal)
                    }
                    if button === trashCanButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Del"), for: .normal)
                    }
                    if button === undoButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Undo"), for: .normal)
                    }
                    if button === saveButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Save"), for: .normal)
                    }
                    if button === loadButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Load"), for: .normal)
                    }
                    if button === addButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Add"), for: .normal)
                    }
                    if button === editButton {
                        button.setTitle(LocalizationHelper.localizedString(forKey: "Edit"), for: .normal)
                    }
                }
            }
            handleMissingToolBarIcon(subview)
        }
    }

    private func updateCurrentProfileTitle() {
        let selected = profilesManager.getSelectedProfile()
        let profile = editorWorkingProfile.flatMap { $0.name == selected.name ? $0 : nil } ?? selected
        let orientation: String
        if OSCProfilesManager.hasIndependentLayouts(profile) {
            orientation = "Separate landscape & portrait".localized
        } else {
            switch profile.layoutOrientation {
            case .landscape: orientation = "Landscape".localized
            case .portrait: orientation = "Portrait".localized
            case .unspecified: orientation = "Not recorded".localized
            @unknown default: orientation = "Not recorded".localized
            }
        }
        currentProfileLabel.text = LocalizationHelper.localizedString(forKey: "Profile: %@, Orientation: %@",
                                                                      profile.name.localizedProfileName, orientation)
        currentProfileLabel.adjustsFontSizeToFitWidth = true
        currentProfileLabel.minimumScaleFactor = 0.6
    }

    private func setupWidgetPanel() {
        widgetPanelStack.isHidden = profileSelectorLoadingMode != .selectProfileFromLayoutTool
        tipTitleLabel.textAlignment = .left
        tipTitleLabel.contentMode = .top
        tipTitleLabel.lineBreakMode = .byWordWrapping
        tipTitleLabel.numberOfLines = 0
        tipTitleLabel.font = .systemFont(ofSize: 23, weight: .bold)
        tipTitleLabel.text = LocalizationHelper.localizedString(forKey: "Important Tips")
        tipTitleLabel.isHidden = isIPhone()

        tipContentLabel.textAlignment = .left
        tipContentLabel.lineBreakMode = .byWordWrapping
        tipContentLabel.contentMode = .top
        tipContentLabel.numberOfLines = 0
        tipContentLabel.accessibilityIdentifier = "tipContent"
        tipContentLabel.font = .systemFont(ofSize: 15)
        tipContentLabel.text = LocalizationHelper.localizedString(forKey: "loadOswConfigTip")
        tipContentLabel.isHidden = false

        widgetPanelStack.layoutMargins = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        widgetPanelStack.isLayoutMarginsRelativeArrangement = true
        widgetPanelStack.layer.cornerRadius = 16
        widgetPanelStack.clipsToBounds = true
        widgetPanelStack.backgroundColor = widgetPanelBackgroundColor

        updateCurrentProfileTitle()
        currentProfileLabel.layer.cornerRadius = isIPhone() ? 9 : 12
        currentProfileLabel.clipsToBounds = true
        currentProfileLabel.textAlignment = .center

        widgetSizeStack.isUserInteractionEnabled = true
        for view in widgetPanelStack.subviews {
            view.isUserInteractionEnabled = true
            if let label = view as? UILabel, view.accessibilityIdentifier == nil {
                label.font = .systemFont(ofSize: 18)
                label.textColor = .white
            }
        }

        widgetSizeSlider.addTarget(self, action: #selector(widgetSizeSliderMoved(_:)), for: .valueChanged)
        widgetSizeSlider.addTarget(self, action: #selector(onboardingSizeTouchReset(_:)), for: [.touchDown, .touchCancel])
        widgetSizeSlider.addTarget(self, action: #selector(widgetSizeSliderTouchUp(_:)), for: [.touchUpInside, .touchUpOutside])
        widgetSizeLabel.text = LocalizationHelper.localizedString(forKey: "Size")
        widgetSizeStack.isHidden = true
        
        widgetHeightSlider.addTarget(self, action: #selector(widgetHeightSliderMoved(_:)), for: .valueChanged)
        widgetHeightSlider.addTarget(self, action: #selector(widgetSizeSliderTouchUp(_:)), for: [.touchUpInside, .touchUpOutside])
        widgetHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height")
        widgetHeightStack.isHidden = true
        
        componentSizeSlider.addTarget(self, action: #selector(componentSizeSliderMoved(_:)), for: .valueChanged)
        componentSizeLabel.text = LocalizationHelper.localizedString(forKey: "Component size")
        componentSizeStack.isHidden = true
        alphaSliderMode = .widgetAlpha
        widgetAlphaSlider.addTarget(self, action: #selector(widgetAlphaSliderMoved(_:)), for: .valueChanged)
        widgetAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Opacity")
        widgetAlphaLabel.isUserInteractionEnabled = true
        widgetAlphaLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(switchAlphaSlider(_:))))
        borderWidthSliderMode = .widgetBorderWidth
        widgetBorderWidthSlider.addTarget(self, action: #selector(widgetBorderWidthSliderMoved(_:)), for: .valueChanged)
        widgetBorderWidthLabel.text = LocalizationHelper.localizedString(forKey: "Border width")
        widgetBorderWidthLabel.isUserInteractionEnabled = true
        widgetBorderWidthLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(switchBorderWidthSlider(_:))))
        borderWidthAlphaStack.isHidden = true
        
        autoTapLabel.text = LocalizationHelper.localizedString(forKey: "Autotap timer   ")
        autoTapField.delegate = self
        autoTapRepeatsField.delegate = self
        autoTapStack.isHidden = true
        
        sensitivityXSlider.addTarget(self, action: #selector(sensitivityXSliderMoved(_:)), for: .valueChanged)
        sensitivityXLabel.text = LocalizationHelper.localizedString(forKey: "SensitivityX")
        sensitivityXStack.isHidden = true
        sensitivityYSlider.addTarget(self, action: #selector(sensitivityYSliderMoved(_:)), for: .valueChanged)
        sensitivityYLabel.text = LocalizationHelper.localizedString(forKey: "SensitivityY")
        sensitivityYStack.isHidden = true
        
        walkModeThresholdSlider.addTarget(self, action: #selector(walkModeThresholdSliderMoved(_:)), for: .valueChanged)
        walkModeThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Walkmode threshold")
        walkModeThresholdStack.isHidden = true
        
        let whiteAttrs: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor.white]
        
        sprintKeyThresholdSlider.addTarget(self, action: #selector(sprintKeyThresholdSliderMoved(_:)), for: .valueChanged)
        sprintKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Slide threshold")
        sprintKeySelector.addTarget(self, action: #selector(sprintKeyActionChanged(_:)), for: .valueChanged)
        sprintKeySelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        sprintKeyStack.isHidden = true
        
        walkKeyThresholdSlider.addTarget(self, action: #selector(walkKeyThresholdSliderMoved(_:)), for: .valueChanged)
        walkKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Slide threshold")
        walkKeySelector.addTarget(self, action: #selector(walkKeyActionChanged(_:)), for: .valueChanged)
        walkKeySelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        walkKeyStack.isHidden = true
        
        minStickOffsetSlider.addTarget(self, action: #selector(minStickOffsetSliderMoved(_:)), for: .valueChanged)
        minStickOffsetLabel.text = LocalizationHelper.localizedString(forKey: "Minimum offset")
        minStickOffsetStack.isHidden = true
        slideThresholdSlider.addTarget(self, action: #selector(slideThresholdSliderMoved(_:)), for: .valueChanged)
        slideThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Slide threshold")
        slideThresholdStack.isHidden = true
        yawFactorSlider.addTarget(self, action: #selector(yawFactorSliderMoved(_:)), for: .valueChanged)
        yawFactorLabel.text = LocalizationHelper.localizedString(forKey: "Yaw Factor")
        yawFactorStack.isHidden = true
        pitchFactorSlider.addTarget(self, action: #selector(pitchFactorSliderMoved(_:)), for: .valueChanged)
        pitchFactorLabel.text = LocalizationHelper.localizedString(forKey: "Pitch Factor")
        pitchFactorStack.isHidden = true
        rollFactorSlider.addTarget(self, action: #selector(rollFactorSliderMoved(_:)), for: .valueChanged)
        rollFactorLabel.text = LocalizationHelper.localizedString(forKey: "Roll Factor")
        rollFactorStack.isHidden = true
        decelerationRateLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(switchDecelerationRateSlider(_:))))
        decelerationRateLabel.isUserInteractionEnabled = true
        decelerationRateSlider.addTarget(self, action: #selector(decelerationRateSliderMoved(_:)), for: .valueChanged)
        decelerationRateLabel.text = LocalizationHelper.localizedString(forKey: "Deceleration Rate")
        decelerationRateStack.isHidden = true

        // Keep the storyboard labels and their tap gestures; outline only their bounds.
        for label in [widgetAlphaLabel!, decelerationRateLabel!] {
            label.backgroundColor = .clear
            label.layer.cornerRadius = 6
            label.layer.cornerCurve = .continuous
            label.layer.borderWidth = 1
            label.layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
        }
        // Expand only the outline; keep the label's text and storyboard layout unchanged.
        widgetAlphaLabel.layer.borderWidth = 0
        widgetAlphaLabel.clipsToBounds = false
        widgetAlphaOutline.fillColor = UIColor.clear.cgColor
        widgetAlphaOutline.strokeColor = UIColor.white.withAlphaComponent(0.5).cgColor
        widgetAlphaOutline.lineWidth = 1
        if widgetAlphaOutline.superlayer == nil { widgetAlphaLabel.layer.addSublayer(widgetAlphaOutline) }
        updateWidgetAlphaOutline()
        
        stickIndicatorOffsetSlider.addTarget(self, action: #selector(stickIndicatorOffsetSliderMoved(_:)), for: .valueChanged)
        stickIndicatorOffsetLabel.text = LocalizationHelper.localizedString(forKey: "Indicator offset")
        stickIndicatorOffsetStack.isHidden = true
        
        autoDockTimerSlider.addTarget(self, action: #selector(autoDockTimerSliderMoved(_:)), for: .valueChanged)
        autoDockTimerLabel.text = LocalizationHelper.localizedString(forKey: "Auto dock")
        autoDockTimerStack.isHidden = true;
        
        dockedAlphaSlider.addTarget(self, action: #selector(dockedAlphaSliderMoved(_:)), for: .valueChanged)
        dockedAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Docked opacity")
        dockedAlphaStack.isHidden = true;
        
        anchorModeSelector.addTarget(self, action: #selector(anchorModeChanged(_:)), for: .valueChanged)
        anchorModeSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        anchorModeStack.isHidden = true
        
        mouseButtonDownSelector.addTarget(self, action: #selector(mouseDownButtonChanged(_:)), for: .valueChanged)
        mouseButtonDownSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        mouseDownButtonStack.isHidden = true
        
        animatedSelector.addTarget(self, action: #selector(animationChanged(_:)), for: .valueChanged)
        animatedSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        animatedStack.isHidden = true
        
        buttonModeSelector.addTarget(self, action: #selector(buttonModeChanged(_:)), for: .valueChanged)
        buttonModeSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        buttonModeStack.isHidden = true
        
        collectedWidgetsSelector.addTarget(self, action: #selector(collectionHiddenChanged(_:)), for: .valueChanged)
        collectedWidgetsSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        revealModeSelector.addTarget(self, action: #selector(revealModeChanged(_:)), for: .valueChanged)
        revealModeSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        collectedWidgetsStack.isHidden = true
        
        bulkMoveSelector.addTarget(self, action: #selector(bulkMoveChanged(_:)), for: .valueChanged)
        bulkMoveSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
        bulkMoveStack.isHidden = true
        
        applyTitle("Clear", for: clearFolderButton)
        applyTitle("Import", for: importFromOtherButton)
        applyTitle("Batch edit", for: bulkEditButton, state: .normal)
        
        bulkWidthSlider.addTarget(self, action: #selector(bulkWidthSliderMoved(_:)), for: .valueChanged)
        bulkWidthLabel.text = LocalizationHelper.localizedString(forKey: "Width")
        
        bulkHeightSlider.addTarget(self, action: #selector(bulkHeightSliderMoved(_:)), for: .valueChanged)
        bulkHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height")
        
        bulkAlphaSlider.addTarget(self, action: #selector(bulkAlphaSliderMoved(_:)), for: .valueChanged)
        bulkAlphaSlider.addTarget(self, action: #selector(onboardingBulkAlphaTouchReset(_:)), for: [.touchDown, .touchCancel])
        bulkAlphaSlider.addTarget(self, action: #selector(onboardingBulkAlphaTouchEnded(_:)), for: [.touchUpInside, .touchUpOutside])
        bulkAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Opacity")
        
        bulkBorderWidthSlider.addTarget(self, action: #selector(bulkBorderWidthSliderMoved(_:)), for: .valueChanged)
        bulkBorderWidthLabel.text = LocalizationHelper.localizedString(forKey: "Border width")
        
        bulkLabelAlphaSlider.addTarget(self, action: #selector(bulkLabelAlphaSliderMoved(_:)), for: .valueChanged)
        bulkLabelAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Label opacity")
        
        bulkBorderAlphaSlider.addTarget(self, action: #selector(bulkBorderAlphaSliderMoved(_:)), for: .valueChanged)
        bulkBorderAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Border opacity")

        bulkHighlightAlphaSlider.addTarget(self, action: #selector(bulkHighlightAlphaSliderMoved(_:)), for: .valueChanged)
        bulkHighlightAlphaSlider.addTarget(self, action: #selector(bulkHighlightAlphaSliderMoveStopped(_:)), for: [.touchUpInside, .touchUpOutside])
        bulkHighlightAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Highlight opacity")

        bulkHighlightSizeSlider.minimumValue = 0.01
        bulkHighlightSizeSlider.maximumValue = 2
        bulkHighlightSizeSlider.addTarget(self, action: #selector(bulkHighlightSizeSliderMoved(_:)), for: .valueChanged)
        bulkHighlightSizeSlider.addTarget(self, action: #selector(bulkHighlightSizeSliderMoveStopped(_:)), for: [.touchUpInside, .touchUpOutside])
        bulkHighlightSizeLabel.text = LocalizationHelper.localizedString(forKey: "Highlight size")

        
        for stack in bulkEditStacks ?? [] {
            stack.isHidden = true
        }

        if isIPhone() {
            vibrationStyleSelector.addTarget(self, action: #selector(vibrationStyleChanged(_:)), for: .valueChanged)
            vibrationStyleSelector.setTitleTextAttributes(whiteAttrs, for: .normal)
            vibrationStyleStack.isHidden = true
        }

        view.bringSubviewToFront(toolbarRootView)
        view.insertSubview(widgetPanelStack, belowSubview: toolbarRootView)
        widgetPanelStack.translatesAutoresizingMaskIntoConstraints = true
        autoFitStack(widgetPanelStack)
        let panelTop: CGFloat
        if isIPhone() {
            view.layoutIfNeeded()
            // Anchor below the expanded toolbar body.
            // Collapsing the toolbar should not change the panel's default position.
            let hiddenOffset = isToolbarHidden ? toolbarRootView.bounds.height : 0
            let toolbarBottom = toolbarRootView.convert(toolbarRootView.bounds, to: view).maxY
            panelTop = max(view.safeAreaInsets.top, toolbarBottom + hiddenOffset) + 8
        } else {
            panelTop = 100
        }
        widgetPanelStack.frame.origin = CGPoint(
            x: view.bounds.midX - widgetPanelStack.bounds.width / 2,
            y: panelTop
        )
        widgetPanelStoredCenter = widgetPanelStack.center

        if isIPhone() {
            for view in widgetPanelStack.arrangedSubviews {
                view.transform = CGAffineTransform(scaleX: 0.83, y: 0.83)
            }
            widgetPanelStack.layoutMargins = UIEdgeInsets(top: 3, left: 2, bottom: 7, right: 2)
            let maskLayer = CAShapeLayer()
            let visibleRect = widgetPanelStack.bounds.insetBy(dx: 40, dy: 0)
            maskLayer.path = UIBezierPath(roundedRect: visibleRect, cornerRadius: 12).cgPath
            widgetPanelStack.layer.mask = maskLayer
            let shouldTrimVibrationSegments: Bool
            if #available(iOS 13.0, *) {
                shouldTrimVibrationSegments = vibrationStyleSelector.numberOfSegments != 6
            } else {
                shouldTrimVibrationSegments = true
            }
            if shouldTrimVibrationSegments {
                vibrationStyleSelector.removeSegment(at: 3, animated: false)
                vibrationStyleSelector.removeSegment(at: 3, animated: false)
            }
        }
    }

    private func applyTitle(_ title:String, for button: UIButton, state: UIControl.State = .normal) {
        let title = LocalizationHelper.localizedString(forKey: title)
        let attr: [NSAttributedString.Key: Any] = [
            .foregroundColor: UIColor(red: 115/255.0, green: 224/255.0, blue: 251/255.0, alpha: 1.0),
            .font: UIFont.systemFont(ofSize: 11, weight: .medium)
        ]
        button.setAttributedTitle(NSAttributedString(string: title, attributes: attr), for: state)
    }
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField == autoTapField {
            textField.resignFirstResponder()
            selectedWidget?.setAutoTapIntervalByText(str: textField.text ?? "")
        }
        if textField == autoTapRepeatsField {
            textField.resignFirstResponder()
            if let repeats = UInt32(textField.text ?? "") {
                selectedWidget?.autoTapRepeats = repeats
            }
            else {selectedWidget?.autoTapRepeats = 0}
        }
        return true
    }

    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
        if GenericUtils.autoPopSoftKeyboard {
            return true
        }
        GenericUtils.autoPopSoftKeyboard = true
        return false
    }

    @objc private func widgetSizeSliderMoved(_ sender: UISlider) {
        if sender === widgetSizeSlider, resizingCreatedWidgetForOnboarding, let limits = onboardingResizeLimits {
            sender.value = min(2.0, max(limits.initialSize, sender.value))
        }
        if let selectedWidget, widgetViewSelected {
            selectedWidget.translatesAutoresizingMaskIntoConstraints = true
            let aspectRatio = selectedWidget.heightFactor / selectedWidget.widthFactor
            selectedWidget.widthFactor = CGFloat(sender.value)
            selectedWidget.heightFactor = min(max(CGFloat(sender.minimumValue), selectedWidget.widthFactor * aspectRatio), CGFloat(sender.maximumValue))
            widgetSizeLabel.text = LocalizationHelper.localizedString(forKey: "Size: %.2f", sender.value)
            widgetHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height: %.2f", selectedWidget.heightFactor)
            widgetHeightSlider.value = Float(selectedWidget.heightFactor)
        }
        if let selectedControllerLayer, controllerLayerSelected {
            layoutOSC.resizeControllerLayer(with: selectedControllerLayer, and: CGFloat(sender.value))
            widgetSizeLabel.text = LocalizationHelper.localizedString(forKey: "Size: %.2f", sender.value)
            widgetHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height: %.2f", sender.value)
            widgetHeightSlider.value = sender.value
        }
        if sender === widgetSizeSlider, resizingCreatedWidgetForOnboarding, let limits = onboardingResizeLimits {
            onboardingResizeChanged = Float(selectedWidget?.denormalizedWidthFactor ?? 0) > limits.initialSize + 0.001
        }
    }
    
    @objc private func widgetSizeSliderTouchUp(_ sender: UISlider) {
        if let selectedWidget, widgetViewSelected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                selectedWidget.isBeingResized = false
            }
        }
        guard sender === widgetSizeSlider, resizingCreatedWidgetForOnboarding, onboardingResizeChanged,
              let limits = onboardingResizeLimits,
              Float(selectedWidget?.denormalizedWidthFactor ?? 0) > limits.initialSize + 0.001 else { return }
        layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.createdWidgetResized)
    }

    @objc private func widgetHeightSliderMoved(_ sender: UISlider) {
        widgetHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height: %.2f", sender.value)
        if let selectedWidget, widgetViewSelected {
            selectedWidget.translatesAutoresizingMaskIntoConstraints = true
            if selectedWidget.shape == "round" { return }
            selectedWidget.heightFactor = CGFloat(sender.value)
        }
    }

    @objc private func componentSizeSliderMoved(_ sender: UISlider) {
        componentSizeLabel.text = LocalizationHelper.localizedString(forKey: "Component size: %.2f   ", sender.value)
        if let selectedWidget, widgetViewSelected {
            selectedWidget.translatesAutoresizingMaskIntoConstraints = true
            selectedWidget.componentSizeFactor = CGFloat(sender.value)
        }
    }

    @objc private func widgetAlphaSliderMoved(_ sender: UISlider) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let selectedWidget, widgetViewSelected {
            switch alphaSliderMode {
            case .widgetAlpha: selectedWidget.adjustTransparency(alpha: CGFloat(sender.value), tweakBorderAlpha: true)
            case .labelAlpha: selectedWidget.tweakLabelAlpha(alpha: CGFloat(sender.value))
            case .borderAlpha: selectedWidget.tweakBorderAlpha(alpha: CGFloat(sender.value))
            case .highlightAlpha: selectedWidget.tweakHighlightAlpha(alpha: CGFloat(sender.value))
            }
            loadWidgetAlphas()
        }
        if let selectedControllerLayer, controllerLayerSelected {
            layoutOSC.adjustControllerLayerOpacity(with: selectedControllerLayer, and: CGFloat(sender.value))
        }
        CATransaction.commit()
    }

    @objc private func widgetBorderWidthSliderMoved(_ sender: UISlider) {
        if let selectedWidget, widgetViewSelected {
            switch borderWidthSliderMode {
            case .widgetBorderWidth:
                selectedWidget.adjustBorder(width: CGFloat(sender.value))
            case .highlightSize:
                selectedWidget.highlightSizeFactor = CGFloat(sender.value)
                if selectedWidget.widgetType == .button { selectedWidget.setupButtonDownVisualEffectLayer() }
                if selectedWidget.hasL3R3Indicator { selectedWidget.setupL3R3Indicator() }
                if selectedWidget.isDirectionPad { selectedWidget.setupLrudDirectionIndicatorlayers() }
            }
        }
        loadWidgetWidths()
    }
    
    
    @objc private func bulkBorderWidthSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkBorderWidthLabel.text = LocalizationHelper.localizedString(forKey: "Border width: %.2f", sender.value)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                OnScreenWidgetView.mapping[sequence]?.adjustBorder(width: CGFloat(sender.value))
            }
        }
        else if selectedWidget.parentSequence == -1 {
            for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                widget.adjustBorder(width: CGFloat(sender.value))
            }
        }
    }
    
    @objc private func bulkWidthSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkWidthLabel.text = LocalizationHelper.localizedString(forKey: "Width: %.2f", sender.value)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                let widget = OnScreenWidgetView.mapping[sequence];
                if widget?.widgetType == .touchPad { continue }
                widget?.widthFactor = CGFloat(sender.value)
            }
        }
        else if selectedWidget.parentSequence == -1 {
             for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                 if widget.widgetType == .touchPad { continue }
                 widget.widthFactor = CGFloat(sender.value)
             }
         }
    }

    @objc private func bulkHeightSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkHeightLabel.text = LocalizationHelper.localizedString(forKey: "Height: %.2f", sender.value)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                let widget = OnScreenWidgetView.mapping[sequence];
                if widget?.widgetType == .touchPad { continue }
                widget?.heightFactor = CGFloat(sender.value)
            }
        }
        else if selectedWidget.parentSequence == -1 {
             for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                 if widget.widgetType == .touchPad { continue }
                 widget.heightFactor = CGFloat(sender.value)
             }
         }
    }
    
    @objc private func bulkAlphaSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        if layoutEditorOnboarding?.layoutEditorOnboardingFolderLessonActive == true,
           bulkEditEnabled, selectedWidget === onboardingFolderWidget {
            onboardingBulkAlphaChanged = true
        }
        bulkAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Opacity: %.2f", sender.value)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                let widget = OnScreenWidgetView.mapping[sequence];
                if widget?.widgetType == .touchPad { continue }
                widget?.adjustTransparency(alpha: CGFloat(sender.value), tweakBorderAlpha: false)
            }
        }
        else if selectedWidget.parentSequence == -1 {
            for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                if widget.widgetType == .touchPad { continue }
                widget.adjustTransparency(alpha: CGFloat(sender.value), tweakBorderAlpha: false)
            }
        }
    }
    
    // MARK: - BEGIN Layout editor onboarding bulk-opacity probes

    @objc private func onboardingBulkAlphaTouchReset(_ sender: UISlider) {
        onboardingBulkAlphaChanged = false
    }

    @objc private func onboardingBulkAlphaTouchEnded(_ sender: UISlider) {
        defer { onboardingBulkAlphaChanged = false }
        guard onboardingBulkAlphaChanged, bulkEditEnabled, let selectedWidget, selectedWidget === onboardingFolderWidget else { return }
        layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.folderOpacityAdjusted)
    }

    // MARK: - END Layout editor onboarding bulk-opacity probes

    // MARK: - Widget property actions

    @objc private func bulkLabelAlphaSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkLabelAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Label opacity: %.2f", sender.value)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                OnScreenWidgetView.mapping[sequence]?.tweakLabelAlpha(alpha: CGFloat(sender.value))
            }
        }
        else if selectedWidget.parentSequence == -1 {
             for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                 widget.tweakLabelAlpha(alpha: CGFloat(sender.value))
             }
         }
    }

    @objc private func bulkBorderAlphaSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkBorderAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Border opacity: %.2f", sender.value)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                OnScreenWidgetView.mapping[sequence]?.tweakBorderAlpha(alpha: CGFloat(sender.value))
            }
        }
        else if selectedWidget.parentSequence == -1 {
            for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                widget.tweakBorderAlpha(alpha: CGFloat(sender.value))
            }
        }
    }
    
    @objc private func bulkHighlightAlphaSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkHighlightAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Highlight opacity: %.2f", sender.value)
        OnScreenWidgetView.isTweakingHighlight = true
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                let widget = OnScreenWidgetView.mapping[sequence]
                widget?.tweakHighlightAlpha(alpha: CGFloat(sender.value))
                guard let widget = widget else {continue}
                setHiddenForWidgetHighlights(widget)
            }
        }
        else if selectedWidget.parentSequence == -1 {
            for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                widget.tweakHighlightAlpha(alpha: CGFloat(sender.value))
                setHiddenForWidgetHighlights(widget)
            }
        }
    }
    
    @objc private func bulkHighlightAlphaSliderMoveStopped(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            OnScreenWidgetView.isTweakingHighlight = false
            if selectedWidget.isFolder {
                for sequence in selectedWidget.sequenceSet {
                    let widget = OnScreenWidgetView.mapping[sequence]
                    guard let widget = widget else {continue}
                    self.setHiddenForWidgetHighlights(widget)
                }
            }
            else if selectedWidget.parentSequence == -1 {
                for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                    self.setHiddenForWidgetHighlights(widget)
                }
            }
        }
    }
    
    @objc private func bulkHighlightSizeSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        bulkHighlightSizeLabel.text = LocalizationHelper.localizedString(forKey: "Highlight size: %.2f", sender.value)
        OnScreenWidgetView.isTweakingHighlight = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if selectedWidget.isFolder {
            for sequence in selectedWidget.sequenceSet {
                let widget = OnScreenWidgetView.mapping[sequence]
                if widget?.widgetType == .button {
                    widget?.highlightSizeFactor = CGFloat(sender.value)
                    widget?.setupButtonDownVisualEffectLayer()
                }
                // if widget?.hasL3R3Indicator == true { widget?.setupL3R3Indicator() }
                guard let widget = widget else {continue}
                setHiddenForWidgetHighlights(widget)
            }
        }
        else if selectedWidget.parentSequence == -1 {
            for widget in OnScreenWidgetView.mapping.values where widget.parentSequence == -1 {
                if widget.widgetType == .button {
                    widget.highlightSizeFactor = CGFloat(sender.value)
                    widget.setupButtonDownVisualEffectLayer()
                }
                self.setHiddenForWidgetHighlights(widget)
            }
        }
        CATransaction.commit()
    }
    
    @objc private func bulkHighlightSizeSliderMoveStopped(_ sender: UISlider) {
        bulkHighlightAlphaSliderMoveStopped(sender)
        return
    }
    
    @objc private func autoDockTimerSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        selectedWidget.autoDockIdleDuration = TimeInterval(Int(sender.value))
        autoDockTimerLabel.text = Int(sender.value) == 0 ? LocalizationHelper.localizedString(forKey: "Auto dock disabled", Int(sender.value)) : LocalizationHelper.localizedString(forKey: "Auto dock: %d s", Int(sender.value))
        return
    }

    @objc private func dockedAlphaSliderMoved(_ sender: UISlider) {
        guard let selectedWidget = selectedWidget else {return}
        selectedWidget.autoDockSettledAlpha = CGFloat(sender.value)
        dockedAlphaLabel.text = LocalizationHelper.localizedString(forKey: "Docked opacity: %d%%", Int(sender.value*100))
        return
    }
    
    @objc private func animationChanged(_ sender: UISegmentedControl) {
        selectedWidget?.animatesTransition = sender.selectedSegmentIndex == 1
    }
    
    @objc private func mouseDownButtonChanged(_ sender: UISegmentedControl) {
        selectedWidget?.mouseButtonAction = MouseButtonAction(rawValue: sender.selectedSegmentIndex) ?? .hovering
    }

    @objc private func buttonModeChanged(_ sender: UISegmentedControl) {
        if let selectedWidget {
            switch sender.selectedSegmentIndex {
            case ButtonMode.slideToToggle.rawValue where selectedWidget.isRegularFunctionalButton:
                self.handleInvalidButtonModeTipsFor(widget: selectedWidget, sender: sender)
            case ButtonMode.slideAndHold.rawValue where (selectedWidget.isRegularFunctionalButton && !selectedWidget.isFolder) || selectedWidget.containsShortcutAction:
                self.handleInvalidButtonModeTipsFor(widget: selectedWidget, sender: sender)
            case ButtonMode.tapToToggle.rawValue where selectedWidget.isRegularFunctionalButton && !selectedWidget.isTapToToggleException:
                self.handleInvalidButtonModeTipsFor(widget: selectedWidget, sender: sender)
            default:
                tipDialog.probeCapsule(.buttonMode, in: self)
                selectedWidget.buttonMode = ButtonMode(rawValue: sender.selectedSegmentIndex) ?? .slideToToggle
            }
        }
    }
    private func handleInvalidButtonModeTipsFor(widget: OnScreenWidgetView, sender: UISegmentedControl) {
        AlertControllerUtil.showAlert(
            in: self,
            title: LocalizationHelper.localizedString(forKey: "Tips"),
            message: "\n\(LocalizationHelper.localizedString(forKey: "invalidButtonModeTip"))\n\n\(LocalizationHelper.localizedString(forKey:widget.isFolder ? "folderButtonModeTip" : ""))",
            withCancel: false,
            buttonTitle: LocalizationHelper.localizedString(forKey: "Got it!"),
            countdown: 0,
            completion: {
                sender.selectedSegmentIndex = sender.previousSelectedSegmentIndex
            }
        )
    }
    
    private func popBulkEditTip() {
        AlertControllerUtil.showAlert(
            in: self,
            title: LocalizationHelper.localizedString(forKey: "Tips"),
            message: LocalizationHelper.localizedString(forKey: "bulkEditTip"),
            withCancel: false,
            buttonTitle: LocalizationHelper.localizedString(forKey: "Got it!"),
            countdown: 0,
        )
    }

    @objc private func collectionHiddenChanged(_ sender: UISegmentedControl) {
        if let selectedWidget {
            OnScreenWidgetView.set(folded: sender.selectedSegmentIndex == 1, for: selectedWidget)
            if sender.selectedSegmentIndex == 1, bulkEditEnabled {
                self.bulkEditButtonTapped(self.bulkEditButton)
            }
        }
        self.bulkEditButton.isEnabled = sender.selectedSegmentIndex == 0
        self.importFromOtherButton.isEnabled = sender.selectedSegmentIndex == 0
        self.clearFolderButton.isEnabled = sender.selectedSegmentIndex  == 0
        self.widgetAlphaSlider.isEnabled = sender.selectedSegmentIndex == 1
        if let selectedWidget, selectedWidget === onboardingStorageFolder {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(selectedWidget.folded ? .storedFolderFolded : .storedFolderUnfolded)
        }
        if sender.selectedSegmentIndex == 0, let selectedWidget, selectedWidget === onboardingFolderWidget {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.folderExpanded)
        }
        if sender.selectedSegmentIndex == 0, let selectedWidget, selectedWidget === onboardingImportFolderWidget {
            layoutEditorOnboarding?.layoutEditorOnboardingDidPerform(.importFolderExpanded)
        }
    }

    @objc private func bulkMoveChanged(_ sender: UISegmentedControl) {
        selectedWidget?.bulkMoveEnabled = sender.selectedSegmentIndex == 1
    }

    @objc private func revealModeChanged(_ sender: UISegmentedControl) {
        if let selectedWidget {
            selectedWidget.revealMode = RevealMode(rawValue: sender.selectedSegmentIndex) ?? .coexist
            OnScreenWidgetView.set(folded: selectedWidget.folded, for: selectedWidget)
        }
    }

    @objc private func vibrationStyleChanged(_ sender: UISegmentedControl) {
        guard let selectedWidgetView = selectedWidget else {return}
        
        if #available(iOS 13.0, *) {
            if sender.selectedSegmentIndex <= UIImpactFeedbackGenerator.FeedbackStyle.rigid.rawValue {
                vibrationGenerator = UIImpactFeedbackGenerator(style: UIImpactFeedbackGenerator.FeedbackStyle(rawValue: sender.selectedSegmentIndex) ?? .light)
                vibrationGenerator.prepare()
                vibrationGenerator.impactOccurred()
            }
        }
        selectedWidgetView.setVibration(style: sender.selectedSegmentIndex)
        
        if bulkEditEnabled, selectedWidgetView.isFolder {
            let folder = selectedWidgetView
            for sequence in folder.sequenceSet {
                OnScreenWidgetView.mapping[sequence]?.setVibration(style: sender.selectedSegmentIndex)
            }
        }
        
        if let selectedControllerLayer, controllerLayerSelected {
            OnScreenControls.layerVibrationStyleDic()?.setObject(NSNumber(value: sender.selectedSegmentIndex), forKey: (selectedControllerLayer.name ?? "") as NSString)
        }
    }

    @objc private func sensitivityXSliderMoved(_ sender: UISlider) {
        let key = selectedWidget?.hasSensitivityY == true ? "SensitivityX: %.2f" : "Sensitivity: %.2f"
        sensitivityXLabel.text = LocalizationHelper.localizedString(forKey: key, sender.value)
        sensitivityYLabel.text = LocalizationHelper.localizedString(forKey: "SensitivityY: %.2f", sender.value)
        sensitivityYSlider.value = sender.value
        selectedWidget?.sensitivityFactorX = CGFloat(sender.value)
        selectedWidget?.sensitivityFactorY = CGFloat(sender.value)
    }

    @objc private func sensitivityYSliderMoved(_ sender: UISlider) {
        sensitivityYLabel.text = LocalizationHelper.localizedString(forKey: "SensitivityY: %.2f", sender.value)
        selectedWidget?.sensitivityFactorY = CGFloat(sender.value)
    }

    @objc private func walkModeThresholdSliderMoved(_ sender: UISlider) {
        walkModeThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Walkmode threshold: %.0f   ", sender.value)
        if let selectedWidget, widgetViewSelected {
            selectedWidget.dWheelWalkModeThreshold = CGFloat(sender.value)
            guard let onScreenControls = OnScreenControls.shared() else { return }
            if selectedWidget.touchPadString == "LSWHEEL" {
                onScreenControls.sendLeftStickTouchPadEvent(0, CGFloat(sender.value))
            }
            if selectedWidget.touchPadString == "RSWHEEL" {
                onScreenControls.sendRightStickTouchPadEvent(0, CGFloat(sender.value))
            }
        }
    }

    @objc private func minStickOffsetSliderMoved(_ sender: UISlider) {
        minStickOffsetLabel.text = LocalizationHelper.localizedString(forKey: "Minimum offset: %.0f", sender.value)
        if let selectedWidget, widgetViewSelected {
            selectedWidget.minStickOffset = CGFloat(sender.value)
            guard let onScreenControls = OnScreenControls.shared() else { return }
            if selectedWidget.touchPadString == "LSPAD"
                || selectedWidget.touchPadString == "LSVPAD"
                || selectedWidget.touchPadString == "LSWHEEL" {
                onScreenControls.sendLeftStickTouchPadEvent(CGFloat(sender.value), 0)
            }
            if selectedWidget.touchPadString == "RSPAD"
                || selectedWidget.touchPadString == "RSVPAD"
                || selectedWidget.touchPadString == "RSWHEEL" {
                onScreenControls.sendRightStickTouchPadEvent(CGFloat(sender.value), 0)
            }
        }
    }

    @objc private func slideThresholdSliderMoved(_ sender: UISlider) {
        slideThresholdLabel.text = LocalizationHelper.localizedString(forKey: "Slide threshold: %.1f   ", sender.value)
        selectedWidget?.slideThreshold = CGFloat(sender.value)
    }
    
    @objc private func sprintKeyActionChanged(_ sender: UISegmentedControl) {
        selectedWidget?.sprintKeyActionType = OnScreenWidgetView.WalkSprintKeyActionType(rawValue: UInt8(sender.selectedSegmentIndex)) ?? .hold
    }

    @objc private func sprintKeyThresholdSliderMoved(_ sender: UISlider) {
        sprintKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: " Slide threshold: %0.2f  ", sender.value)
        autoFitLabel(sprintKeyThresholdLabel)

        guard OnScreenWidgetView.editMode, let selectedWidget, widgetViewSelected else { return }

        if sender.value < walkKeyThresholdSlider.value {
            walkKeyThresholdSlider.value = sender.value
            walkKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: " Slide threshold: %0.2f  ", walkKeyThresholdSlider.value)
            autoFitLabel(walkKeyThresholdLabel)
        }

        selectedWidget.sprintKeyThreshold = CGFloat(sender.value)
        selectedWidget.walkKeyThreshold = CGFloat(walkKeyThresholdSlider.value)
        selectedWidget.updateMovementThresholdPreview()
    }
    
    @objc private func walkKeyActionChanged(_ sender: UISegmentedControl) {
        selectedWidget?.walkKeyActionType = OnScreenWidgetView.WalkSprintKeyActionType(rawValue: UInt8(sender.selectedSegmentIndex)) ?? .hold
    }

    @objc private func walkKeyThresholdSliderMoved(_ sender: UISlider) {
        if sender.value > sprintKeyThresholdSlider.value {
            sender.value = sprintKeyThresholdSlider.value
        }

        walkKeyThresholdLabel.text = LocalizationHelper.localizedString(forKey: " Slide threshold: %0.2f  ", sender.value)
        autoFitLabel(walkKeyThresholdLabel)

        guard OnScreenWidgetView.editMode, let selectedWidget, widgetViewSelected else { return }

        selectedWidget.walkKeyThreshold = CGFloat(sender.value)
        selectedWidget.updateMovementThresholdPreview()
    }

    @objc private func yawFactorSliderMoved(_ sender: UISlider) {
        yawFactorLabel.text = LocalizationHelper.localizedString(forKey: "Yaw factor: %.2f", sender.value)
        pitchFactorLabel.text = LocalizationHelper.localizedString(forKey: "Pitch factor: %.2f", sender.value)
        pitchFactorSlider.value = sender.value
        selectedWidget?.yawFactor = CGFloat(sender.value)
        selectedWidget?.pitchFactor = CGFloat(sender.value)
    }

    @objc private func pitchFactorSliderMoved(_ sender: UISlider) {
        pitchFactorLabel.text = LocalizationHelper.localizedString(forKey: "Pitch factor: %.2f", sender.value)
        selectedWidget?.pitchFactor = CGFloat(sender.value)
    }

    @objc private func rollFactorSliderMoved(_ sender: UISlider) {
        rollFactorLabel.text = LocalizationHelper.localizedString(forKey: "Roll factor: %.2f", sender.value)
        selectedWidget?.rollFactor = CGFloat(sender.value)
    }

    @objc private func decelerationRateSliderMoved(_ sender: UISlider) {
        if let selectedWidget {
            switch decelerationRateSliderMode {
            case .decelerationRateX: selectedWidget.decelerationRateX = CGFloat(sender.value)
            case .decelerationRateY: selectedWidget.decelerationRateY = CGFloat(sender.value)
            }
        }
        loadDecelerationRates()
    }

    @objc private func anchorModeChanged(_ sender: UISegmentedControl) {
        if let selectedWidget {
            selectedWidget.touchPointAnchored = sender.selectedSegmentIndex == 1
            sender.selectedSegmentIndex = selectedWidget.touchPointAnchored ? 1 : 0
            
            if selectedWidget.isDisplacementBasedStickPad {
                componentSizeStack.isHidden = sender.selectedSegmentIndex != 0
                stickIndicatorOffsetStack.isHidden = sender.selectedSegmentIndex != 1
                stickIndicatorOffsetSlider.value = Float(selectedWidget.stickIndicatorOffset)
                self.stickIndicatorOffsetSliderMoved(stickIndicatorOffsetSlider)
            }
            
            if selectedWidget.isDirectionPad {
                sensitivityXSlider.value = sender.selectedSegmentIndex == 0 ? 0.0 : 6.5
                sensitivityXSliderMoved(sensitivityXSlider)
            }
            
            autoFitStack(self.widgetPanelStack)
        }
    }

    @objc private func stickIndicatorOffsetSliderMoved(_ sender: UISlider) {
        stickIndicatorOffsetLabel.text = LocalizationHelper.localizedString(forKey: "Indicator offset: %.0f", sender.value)
        if let selectedWidget {
            selectedWidget.stickIndicatorOffset = CGFloat(sender.value)
        }
    }

    private func widgetPanelTouched(_ touch: UITouch) -> Bool {
        let point = touch.location(in: widgetPanelStack)
        return widgetPanelStack.hitTest(point, with: nil) != nil
    }
    
    private func bulkEditButtonTouched(_ touch: UITouch) -> Bool {
        let point = touch.location(in: bulkEditButton)
        return bulkEditButton.bounds.contains(point)
    }

    private func handleWidgetPanelMove(_ touch: UITouch) {
        guard widgetPanelMovedByTouch else { return }
        let currentLocation = touch.location(in: view)
        let offsetX = currentLocation.x - latestTouchLocation.x
        let offsetY = currentLocation.y - latestTouchLocation.y
        widgetPanelStack.center = CGPoint(x: widgetPanelStack.center.x + offsetX, y: widgetPanelStack.center.y + offsetY)
        latestTouchLocation = currentLocation
        widgetPanelStoredCenter = widgetPanelStack.center
    }

    private func layerIsOverlappingWithTrashcanButton(_ layer: CALayer) -> Bool {
        let commonLayer = view.layer
        let rect1 = layer.convert(layer.bounds, to: commonLayer)
        let rect2 = trashCanButton.layer.convert(trashCanButton.layer.bounds, to: commonLayer)
        return rect1.intersects(rect2)  && !self.isToolbarHidden
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        beginOnboardingWidgetDrag(touches)
        if let touch = touches.first {
            widgetPanelMovedByTouch = widgetPanelTouched(touch)
            if widgetPanelMovedByTouch {
                latestTouchLocation = touch.location(in: view)
            }
            /*
            if widgetPanelTouched(touch), selectedWidget != nil {
                GenericUtils.handleWidgetPanelTip(in: self)
            } */
            if bulkEditButtonTouched(touch), selectedWidget?.isFolder == true, selectedWidget?.folded == true {
                self.popBulkEditTip()
            }
        }
        for touch in touches {
            var touchLocation = touch.location(in: view)
            touchLocation = touch.view?.convert(touchLocation, to: nil) ?? touchLocation
            guard let layer = view.layer.hitTest(touchLocation) else { continue }
            if layer == toolbarRootView.layer || layer == chevronView.layer || layer == chevronImageView.layer || layer == toolbarStackView.layer || layer == view.layer {
                return
            }
        }
        if let event {
            let bridgedTouches = Set(touches.map { AnyHashable($0) })
            layoutOSC.touchesBegan(bridgedTouches, with: event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            handleWidgetPanelMove(touch)
        }
        if let event {
            let bridgedTouches = Set(touches.map { AnyHashable($0) })
            layoutOSC.touchesMoved(bridgedTouches, with: event)
        }
        let color = (layoutOSC.layerBeingDragged != nil && layerIsOverlappingWithTrashcanButton(layoutOSC.layerBeingDragged!)) ? UIColor.red : (trashCanStoryBoardColor ?? .systemTeal)
        trashCanButton.tintColor = color
        trashCanButton.titleLabel?.textColor = color
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endOnboardingWidgetDrag(touches)
        widgetPanelStack.isUserInteractionEnabled = true
        if let selectedWidget {
            view.insertSubview(selectedWidget, belowSubview: widgetPanelStack)
            if selectedWidget.widgetType == .touchPad || selectedWidget.isMotionControlButton {
                view.sendSubviewToBack(selectedWidget)
            }
        }
        if onboardingDragSession == nil, !isToolbarHidden, let selectedWidget,
           layerIsOverlappingWithTrashcanButton(selectedWidget.layer), selectedWidget.firstTouchMoved {
            OnScreenWidgetView.setFree(widget: selectedWidget)
            OnScreenWidgetView.removeWidgetFromMappings(key: selectedWidget.sequence)
            selectedWidget.removeFromSuperview()
            onScreenWidgetViews.remove(selectedWidget)
        }
        if !isToolbarHidden, let draggedLayer = layoutOSC.layerBeingDragged, layerIsOverlappingWithTrashcanButton(draggedLayer) {
            draggedLayer.isHidden = true
            if draggedLayer.name == "dPad" {
                layoutOSC._upButton.isHidden = true
                layoutOSC._rightButton.isHidden = true
                layoutOSC._downButton.isHidden = true
                layoutOSC._leftButton.isHidden = true
            }
            if draggedLayer.name == "leftStickBackground" { layoutOSC._leftStick.isHidden = true }
            if draggedLayer.name == "rightStickBackground" { layoutOSC._rightStick.isHidden = true }
        }
        if let event {
            let bridgedTouches = Set(touches.map { AnyHashable($0) })
            layoutOSC.touchesEnded(bridgedTouches, with: event)
        }
        if profilesManager.getIndexOfSelectedProfile() == 0, layoutOSC.layoutChanges.count > 0 {
            let alert = UIAlertController(title: "", message: LocalizationHelper.localizedString(forKey: "Layout of the Default profile can not be changed"), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Ok"), style: .default) { _ in
                self.profileSelectorViewController?.profileViewRefresh()
            })
            present(alert, animated: true)
        }
        let color = trashCanStoryBoardColor ?? .systemTeal
        trashCanButton.tintColor = color
        trashCanButton.titleLabel?.textColor = color
        widgetPanelMovedByTouch = false
    }
    
    deinit {
        bulkEditStacks = nil
    }
}

@available(iOS 13.0, *)
extension LayoutOnScreenControlsViewController: WidgetPickerViewControllerDelegate {}

// MARK: - BEGIN Layout editor onboarding UI adapter and geometry provider

extension LayoutOnScreenControlsViewController: LayoutEditorOnboardingGeometryProvider {
    // MARK: - Onboarding adapter: termination presentation and modal cleanup

    func layoutEditorOnboardingPresentTerminationAlert(_ alert: UIAlertController) -> Bool {
        guard var presenter = layoutEditorOnboardingWindow?.rootViewController else { return false }
        while let presented = presenter.presentedViewController { presenter = presented }
        guard presenter.viewIfLoaded?.window != nil, !presenter.isBeingDismissed else { return false }
        presenter.present(alert, animated: true)
        return true
    }

    func layoutEditorOnboardingPrepareTerminationLesson(completion: @escaping () -> Void) {
        if let widget = onboardingCreatedWidget, let session = onboardingDragSession {
            restoreOnboardingDrag(widget, snapshot: session.snapshot)
        }
        onboardingDragSession = nil
        restoreOnboardingResizeLimits()
        let finish = { [weak self] in
            guard let self else { return }
            self.onboardingWidgetPicker = nil
            self.onboardingSaveAlert = nil
            self.toolbarStackView.isHidden = false
            self.toolbarRootView.isHidden = false
            if self.isToolbarHidden { self.moveToolbar(UITapGestureRecognizer()) }
            self.view.bringSubviewToFront(self.toolbarRootView)
            completion()
        }
        let modal: UIViewController?
        if let picker = onboardingWidgetPicker, picker.presentingViewController != nil {
            modal = picker
        } else if let selector = profileSelectorViewController, selector.presentingViewController != nil {
            modal = selector
        } else if let alert = onboardingSaveAlert, alert.presentingViewController != nil {
            modal = alert
        } else {
            modal = presentedViewController
        }
        // Dismiss from the presenter to remove the picker/selector together with
        // any creation sheet or copy alert it is currently presenting.
        if let modal, let presenter = modal.presentingViewController {
            presenter.dismiss(animated: true, completion: finish)
        } else if let modal {
            modal.dismiss(animated: true, completion: finish)
        } else {
            finish()
        }
    }

    // MARK: - Onboarding adapter: native lesson preparation and appearance

    func layoutEditorOnboardingTemplatesDidRefresh() {
        profileRefresh()
    }

    func layoutEditorOnboardingSetActive(_ active: Bool) {
        layoutEditorOnboardingActive = active
        if !active { restoreOnboardingResizeLimits() }
        widgetPanelStack.backgroundColor = widgetPanelBackgroundColor
    }

    func layoutEditorOnboardingPrepareResizeLesson() {
        guard let widget = onboardingCreatedWidget, selectedWidget === widget else { return }
        let initialSize = Float(widget.denormalizedWidthFactor)
        onboardingResizeLimits = OnboardingResizeLimits(minimum: widgetSizeSlider.minimumValue,
                                                       maximum: widgetSizeSlider.maximumValue,
                                                       initialSize: initialSize)
        onboardingResizeChanged = false
        widgetPanelStack.isHidden = false
        widgetSizeSlider.minimumValue = initialSize
        widgetSizeSlider.maximumValue = 2.0
        widgetSizeSlider.value = initialSize
    }

    func layoutEditorOnboardingFinishResizeLesson() {
        restoreOnboardingResizeLimits()
    }

    func layoutEditorOnboardingPreparePanelLesson() {
        guard let folder = onboardingFolderWidget else { return }
        selectedWidget = folder
        widgetViewSelected = true
        alphaSliderMode = .widgetAlpha
        widgetPanelStack.isHidden = false
        refreshPanelForSelectedWidget(folder)
    }

    func layoutEditorOnboardingPrepareSaveLesson() {
        if isToolbarHidden { moveToolbar(UITapGestureRecognizer()) }
    }

    func layoutEditorOnboardingArrowFrame(for target: LayoutEditorOnboardingTarget, in coordinateView: UIView) -> CGRect? {
        guard target == .panelFeatures, let label = widgetAlphaLabel, label.window != nil else { return nil }
        return label.convert(widgetAlphaOutlineBounds, to: coordinateView)
    }

    func layoutEditorOnboardingPrepareDragLesson() {
        widgetPanelStack.isHidden = true
        onboardingDragSession = nil
        if let widget = onboardingCreatedWidget {
            onboardingPlacementOrigin = widget.center
            onboardingStorageOrigin = widget.center
        }
        // Preserve the folder hierarchy left by normal picker dismissal. Reopening
        // ancestors here triggers exclusive-folder rules and queued visibility changes.
    }

    func layoutEditorOnboardingPrepareFolderVerification() {
        guard let folder = onboardingStorageFolder else { return }
        widgetPanelStack.isHidden = false
        selectedWidget = folder
        OnScreenWidgetView.set(folded: false, for: folder)
        refreshPanelForSelectedWidget(folder)
    }

    // MARK: - Onboarding adapter: picker bridge and spotlight regions

    @available(iOS 13.0, *)
    private func onboardingPickerStage(for target: LayoutEditorOnboardingTarget) -> WidgetPickerOnboardingStage? {
        switch target {
        case .pickerGamepadX: return .gamepadX
        case .pickerKeyboardButtons: return .keyboardButtons
        case .pickerMousepad: return .mousepad
        case .pickerPool: return .pool
        case .pickerCreate: return .create
        case .pickerLabel: return .label
        case .pickerConfirm: return .confirm
        case .editCombination: return .editCombination
        case .editActions, .closingEditPicker: return .editActions
        default: return nil
        }
    }

    func layoutEditorOnboardingFrames(for target: LayoutEditorOnboardingTarget, in coordinateView: UIView) -> [CGRect] {
        // Direction selection owns interaction while a newly loaded profile is
        // being adapted; the guide's refresh restores its spotlight afterwards.
        guard layoutDirectionAlert == nil, !initialLayoutDirectionChoicePending else { return [] }
        if target == .placeCreatedWidget || target == .storeCreatedWidget, let widget = onboardingCreatedWidget {
            let origin = target == .placeCreatedWidget ? onboardingPlacementOrigin : onboardingStorageOrigin
            let original = onboardingWidgetRect(center: origin, size: widget.frame.size)
            let destination = target == .placeCreatedWidget ? onboardingPlacementRect
                : onboardingStorageFolder.map { $0.convert($0.bounds, to: view) }
            guard let destination else { return [] }
            let regions = original.intersects(destination) ? [original.union(destination)] : [original, destination]
            return regions.map { view.convert($0, to: coordinateView) }
        }
        if #available(iOS 13.0, *), let stage = onboardingPickerStage(for: target) {
            guard let picker = onboardingWidgetPicker, picker.layoutEditorOnboardingWindow != nil,
                  let bridge = picker.onboardingBridge else { return [] }
            if bridge.stage != stage { bridge.stage = stage }
            return bridge.frames(in: coordinateView)
        }
        return layoutEditorOnboardingFrame(for: target, in: coordinateView).map { [$0] } ?? []
    }

    func layoutEditorOnboardingDismissPicker(completion: @escaping () -> Void) {
        guard #available(iOS 13.0, *), let picker = onboardingWidgetPicker,
              picker.onboardingBridge != nil else { return }
        picker.dismiss(animated: true, completion: completion)
    }

    // MARK: - Onboarding adapter: profile import and folder lesson preparation

    func layoutEditorOnboardingPrepareImportLesson() {
        // Lesson 2 already restored the single-widget panel. Reveal the child
        // folder, but leave it closed for the user's explicit expansion in 3.2.
        if let root = onboardingFolderWidget { OnScreenWidgetView.set(folded: false, for: root) }
        if let folder = onboardingImportFolderWidget { OnScreenWidgetView.set(folded: true, for: folder) }
    }

    func layoutEditorOnboardingPrepareFolderLesson() {
        preparingOnboardingFolderLesson = true
        onboardingBulkAlphaChanged = false
        // Let UIKit finish the Save action's automatic alert dismissal before
        // dismissing the selector. The tour only requests this semantic operation.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let prepareCopiedLayout = { [weak self] in
                guard let self else { return }
                self.profileRefresh() // Reload the newly selected copy, not the selector's stale Default row.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if let folder = self.onboardingFolderWidget {
                        OnScreenWidgetView.set(folded: true, for: folder)
                    }
                    self.preparingOnboardingFolderLesson = false
                }
            }
            let closeSelector = { [weak self] in
                guard let self else { return }
                if self.presentedViewController != nil {
                    self.dismiss(animated: false, completion: prepareCopiedLayout)
                } else {
                    prepareCopiedLayout()
                }
            }
            if let transition = self.presentedViewController?.presentedViewController?.transitionCoordinator,
               transition.animate(alongsideTransition: nil, completion: { _ in closeSelector() }) {
                return
            }
            closeSelector()
        }
    }

    // MARK: - Onboarding geometry: frames, windows and exclusive touch routing

    func layoutEditorOnboardingContextFrame(for target: LayoutEditorOnboardingTarget, in coordinateView: UIView) -> CGRect? {
        if target == .verifyStoredFolder, let selector = collectedWidgetsSelector, selector.window != nil {
            return selector.convert(selector.bounds, to: coordinateView)
        }
        return profileSelectorViewController?.layoutEditorOnboardingContextFrame(for: target, in: coordinateView)
    }

    func layoutEditorOnboardingInteractionView(for target: LayoutEditorOnboardingTarget) -> UIView? {
        target == .selectStoredFolder ? onboardingStorageFolder : nil
    }

    func layoutEditorOnboardingInteractionFrames(in coordinateView: UIView) -> [CGRect] {
        guard let selector = profileSelectorViewController, presentedViewController === selector else { return [] }
        return selector.layoutEditorOnboardingInteractionFrames(in: coordinateView)
    }

    var layoutEditorOnboardingWindow: UIWindow? {
        onboardingWidgetPicker?.layoutEditorOnboardingWindow
            ?? onboardingSaveAlert?.viewIfLoaded?.window
            ?? profileSelectorViewController?.layoutEditorOnboardingWindow
            ?? viewIfLoaded?.window
    }

    func layoutEditorOnboardingFrame(for target: LayoutEditorOnboardingTarget, in coordinateView: UIView) -> CGRect? {
        switch target {
        case .terminationHelp:
            guard let button = helpButton, button.window != nil, !button.isHidden,
                  !toolbarStackView.isHidden, !isToolbarHidden else { return nil }
            return button.convert(button.bounds, to: coordinateView)
        case .panelFeatures:
            guard presentedViewController == nil, !widgetPanelStack.isHidden,
                  let label = widgetAlphaLabel, let slider = widgetAlphaSlider,
                  label.window != nil, slider.window != nil else { return nil }
            return label.convert(widgetAlphaOutlineBounds, to: coordinateView).union(slider.convert(slider.bounds, to: coordinateView))
        case .editorSave:
            guard presentedViewController == nil, !isToolbarHidden,
                  let button = saveButton, button.window != nil else { return nil }
            return button.convert(button.bounds, to: coordinateView)
        case .confirmLayoutSave:
            guard let alert = onboardingSaveAlert, alert.viewIfLoaded?.window != nil, !alert.isBeingDismissed else { return nil }
            let title = LocalizationHelper.localizedString(forKey: "Ok")
            func findTitle(in view: UIView) -> UILabel? {
                if let label = view as? UILabel, label.text == title, !label.isHidden { return label }
                return view.subviews.lazy.compactMap { findTitle(in: $0) }.first
            }
            guard let label = findTitle(in: alert.view) else { return nil }
            let otherTitles = Set(alert.actions.compactMap(\.title)).subtracting([title])
            func containsOtherAction(in view: UIView) -> Bool {
                if let label = view as? UILabel, let text = label.text, otherTitles.contains(text) { return true }
                return view.subviews.contains { containsOtherAction(in: $0) }
            }
            var row: UIView = label
            while let parent = row.superview, parent !== alert.view {
                if parent.bounds.height > 70 || containsOtherAction(in: parent) { break }
                row = parent
            }
            return row.convert(row.bounds, to: coordinateView)
        case .holdCreatedWidget:
            guard let widget = onboardingCreatedWidget, widget.window != nil else { return nil }
            return view.convert(onboardingWidgetRect(center: onboardingPlacementOrigin, size: widget.frame.size), to: coordinateView)
        case .placeCreatedWidget, .storeCreatedWidget: return nil // Two drag regions use the frames adapter.
        case .selectStoredFolder:
            guard let folder = onboardingStorageFolder, folder.window != nil, !folder.isHidden else { return nil }
            return folder.convert(folder.bounds, to: coordinateView)
        case .verifyStoredFolder:
            guard selectedWidget === onboardingStorageFolder, let selector = collectedWidgetsSelector,
                  let folded = layoutEditorOnboarding?.layoutEditorOnboardingExpectedFolded else { return nil }
            let half = selector.bounds.width / 2
            let index = folded ? 1 : 0
            let rtl = selector.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let visualIndex = rtl ? 1 - index : index
            let segment = CGRect(x: selector.bounds.minX + CGFloat(visualIndex) * half, y: selector.bounds.minY,
                                 width: half, height: selector.bounds.height)
            return selector.convert(segment, to: coordinateView)
        case .selectRootFolder:
            guard let folder = onboardingFolderWidget, folder.window != nil, !folder.isHidden else { return nil }
            return folder.convert(folder.bounds, to: coordinateView)
        case .createdWidget:
            guard presentedViewController == nil, let widget = onboardingCreatedWidget,
                  widget.window != nil, !widget.isHidden else { return nil }
            return widget.convert(widget.bounds, to: coordinateView)
        case .resizeCreatedWidget:
            guard presentedViewController == nil, selectedWidget === onboardingCreatedWidget,
                  !widgetPanelStack.isHidden, let stack = widgetSizeStack, stack.window != nil else { return nil }
            return stack.convert(stack.bounds, to: coordinateView)
        case .editorEdit:
            guard presentedViewController == nil, selectedWidget === onboardingCreatedWidget,
                  let editButton, editButton.window != nil, !editButton.isHidden else { return nil }
            return editButton.convert(editButton.bounds, to: coordinateView)
        case .editorAdd:
            guard presentedViewController == nil, let addButton, addButton.window != nil, !addButton.isHidden else { return nil }
            return addButton.convert(addButton.bounds, to: coordinateView)
        case .pickerGamepadX, .pickerKeyboardButtons, .pickerMousepad, .pickerPool, .pickerCreate, .pickerLabel, .pickerConfirm,
             .editCombination, .editActions, .closingEditPicker:
            return nil // These stages use multiple SwiftUI anchors via the frames adapter.
        case .layoutFiles:
            guard presentedViewController == nil, let loadButton, let toolbarStackView,
                  loadButton.window != nil, !loadButton.isHidden, !toolbarStackView.isHidden else { return nil }
            return loadButton.convert(loadButton.bounds, to: coordinateView)
        case .duplicateDefault, .saveCopy, .importProfile:
            guard let selector = profileSelectorViewController, selector.layoutEditorOnboardingWindow != nil else { return nil }
            return selector.layoutEditorOnboardingFrame(for: target, in: coordinateView)
        case .folderWidget, .folderContents, .folderBulkEdit, .folderOpacity, .finishFolderBulkEdit,
             .importFolderWidget, .importFolderContents, .clearImportFolder, .importLayout:
            let importing: Bool
            switch target {
            case .importFolderWidget, .importFolderContents, .clearImportFolder, .importLayout: importing = true
            default: importing = false
            }
            guard !preparingOnboardingFolderLesson, presentedViewController == nil,
                  let folder = importing ? onboardingImportFolderWidget : onboardingFolderWidget,
                  folder.window != nil else { return nil }
            let focusView: UIView?
            switch target {
            case .folderWidget, .importFolderWidget: focusView = folder
            case .folderContents, .importFolderContents: focusView = selectedWidget === folder ? collectedWidgetsStack : nil
            case .clearImportFolder: focusView = selectedWidget === folder ? clearFolderButton : nil
            case .importLayout: focusView = selectedWidget === folder ? importFromOtherButton : nil
            case .folderBulkEdit, .finishFolderBulkEdit: focusView = selectedWidget === folder ? bulkEditButton : nil
            case .folderOpacity: focusView = selectedWidget === folder && bulkEditEnabled ? bulkAlphaStack : nil
            default: focusView = nil
            }
            guard let focusView, focusView.window != nil, !focusView.isHidden else { return nil }
            view.layoutIfNeeded()
            var focusBounds = focusView.bounds
            if target == .folderContents || target == .importFolderContents {
                guard let collectedWidgetsSelector else { return nil }
                // Keep the folder label and expand/collapse control in the hole,
                // excluding the reveal-mode controls on the right of this row.
                let selectorFrame = collectedWidgetsSelector.convert(collectedWidgetsSelector.bounds, to: focusView)
                focusBounds.size.width = min(focusBounds.width, max(0, selectorFrame.maxX - focusBounds.minX))
            }
            return focusView.convert(focusBounds, to: coordinateView)
        }
    }
}

// MARK: - END Layout editor onboarding UI adapter and geometry provider
