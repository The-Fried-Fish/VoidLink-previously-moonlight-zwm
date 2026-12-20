//
//  OSCProfilesManager.m -> OSCProfilesManager.swift
//  Moonlight
//
//  Created by Long Le on 1/1/23.
//  Copyright © 2023 Moonlight Game Streaming Project. All rights reserved.
//
//  Modified by True砖家 since 2024.6.24
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

import UIKit

@objcMembers
class OSCProfilesManager: NSObject {
    private static let profilesDefaultsKey = "OSCProfiles"
    private static let templateProfileNamesKey = "OSCTemplateProfileNames"

    @objc(layoutOrientationForProfile:)
    static func layoutOrientation(for profile: OSCProfile) -> OSCLayoutOrientation {
        if profile.name == "Default" || profile.embedWithDefaultLayout { return .landscape }
        return profile.layoutOrientation
    }

    @objc(shouldUseWidgetCanvasForProfile:)
    static func shouldUseWidgetCanvas(for profile: OSCProfile) -> Bool {
        if layoutOrientation(for: profile) != .unspecified { return true }
        // Read the small import manifest, not the full persisted profile archive.
        return (UserDefaults.standard.stringArray(forKey: templateProfileNamesKey) ?? []).contains(profile.name)
    }
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20260606"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20260801"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261016"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261107"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261128"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261203"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261210"
    // private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261215"
    private static let widgetProfileUpdatedKey = "widgetProfileUpdated-20261220"

    private static var sharedInstance: OSCProfilesManager?
    private static var onScreenWidgetViews: NSMutableSet?
    private static var layoutViewBounds: CGRect = .zero

    var currentProfiles: NSMutableArray = []
    var widgetSizeTransition: WidgetSizeTransition = .keepWidgetSize

    @objc(sharedManager:)
    class func sharedManager(_ viewBounds: CGRect) -> OSCProfilesManager {
        if viewBounds != .zero {
            layoutViewBounds = viewBounds
        }
        if let sharedInstance {
            return sharedInstance
        }

        let manager = OSCProfilesManager()
        sharedInstance = manager
        return manager
    }

    @objc(setOnScreenWidgetViewsSet:)
    class func setOnScreenWidgetViewsSet(_ set: NSMutableSet) {
        onScreenWidgetViews = set
    }

    @objc(setLayoutViewBounds:)
    class func setLayoutViewBounds(_ bounds: CGRect) {
        layoutViewBounds = bounds
    }

    private static let profileCodingClasses: [AnyClass] = [
        NSString.self,
        NSMutableData.self,
        NSMutableArray.self,
        OSCProfile.self,
        OnScreenButtonState.self,
    ]

    private static let buttonStateCodingClasses: [AnyClass] = [
        NSString.self,
        OnScreenButtonState.self,
        NSSet.self,
        NSNumber.self,
    ]

    private func oscProfile(withName name: String) -> OSCProfile? {
        let profiles = getAllProfiles()
        for case let profile as OSCProfile in profiles where profile.name == name {
            return profile
        }
        return nil
    }

    private func encodedProfiles(from profiles: NSMutableArray) -> NSMutableArray {
        let profilesEncoded = NSMutableArray()
        for case let profile as OSCProfile in profiles {
            if let profileEncoded = try? NSKeyedArchiver.archivedData(withRootObject: profile, requiringSecureCoding: true) {
                profilesEncoded.add(profileEncoded)
            }
        }
        return profilesEncoded
    }

    private func persistProfiles(_ profiles: NSMutableArray) {
        let profilesEncoded = encodedProfiles(from: profiles)
        persistEncodedProfiles(profilesEncoded)
    }

    func persistProfileOrder(_ orderedProfiles: NSMutableArray) {
        persistProfiles(orderedProfiles)
    }

    private func persistEncodedProfiles(_ profilesEncoded: NSMutableArray) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: profilesEncoded, requiringSecureCoding: true) else {
            return
        }
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: Self.profilesDefaultsKey)
        defaults.synchronize()
    }

    func deleteCurrentSelectedProfile() {
        let profiles = getAllProfiles()
        var selectedIndex = getIndexOfSelectedProfile()

        if selectedIndex != 0 {
            profiles.removeObject(at: selectedIndex)
        } else {
            NSLog("Default profile!")
        }

        selectedIndex -= 1
        if selectedIndex < 0 {
            selectedIndex = 0
        }

        if let newSelectedProfile = profiles[safe: selectedIndex] as? OSCProfile {
            newSelectedProfile.isSelected = true
        }

        persistProfiles(profiles)
    }

    func replaceSelectedProfile(with newProfile: OSCProfile, overwriteDefault: Bool) {
        let profiles = getAllProfiles()
        var index = 0

        for case let profile as OSCProfile in profiles where profile.isSelected {
            index = profiles.index(of: profile)
        }

        if index > 0 || overwriteDefault {
            profiles.replaceObject(at: index, with: newProfile)
        }

        persistProfiles(profiles)
    }

    @objc(replaceProfile:withProfile:)
    func replaceProfile(_ oldProfile: OSCProfile, withProfile newProfile: OSCProfile) {
        let profiles = getAllProfiles()

        for case let profile as OSCProfile in profiles {
            profile.isSelected = false
        }

        newProfile.isSelected = true

        var index = 0
        for i in 0 ..< profiles.count {
            guard let profile = profiles[i] as? OSCProfile else { continue }
            if profile.name == oldProfile.name {
                index = i
            }
        }

        profiles.removeObject(at: index)
        profiles.insert(newProfile, at: index)
        persistProfiles(profiles)
    }

    func replace(_ oldProfile: OSCProfile, with newProfile: OSCProfile) {
        replaceProfile(oldProfile, withProfile: newProfile)
    }

    func getEncodedProfiles() -> NSMutableArray {
        guard
            let profilesArrayEncoded = UserDefaults.standard.object(forKey: Self.profilesDefaultsKey) as? Data,
            let profilesEncoded = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.profileCodingClasses, from: profilesArrayEncoded) as? NSMutableArray
        else {
            return NSMutableArray()
        }

        return profilesEncoded
    }

    func importEncodedProfiles(_ profilesEncoded: NSMutableArray) {
        let localProfiles = currentProfiles.mutableCopy() as? NSMutableArray ?? NSMutableArray()
        var profilesDecoded = decodeProfiles(from: profilesEncoded)
        let importedIncludesDefault = (profilesDecoded.firstObject as? OSCProfile)?.name == "Default"
        let isSingleProfile = profilesEncoded.count == 1

        if importedIncludesDefault && localProfiles.count > 0 {
            localProfiles.removeObject(at: 0)
        } else if !importedIncludesDefault,
                  let localDefaultProfile = localProfiles.firstObject as? OSCProfile,
                  localDefaultProfile.name == "Default" {
            profilesDecoded.insert(localDefaultProfile, at: 0)
            localProfiles.removeObject(at: 0)
        }

        let localProfileNames = Set(
            localProfiles.compactMap { ($0 as? OSCProfile)?.name }
        )
        
        for case let profile as OSCProfile in profilesDecoded {
            if localProfileNames.contains(profile.name) {
                // profile.name = "\(profile.name)-\(LocalizationHelper.localizedString(forKey:"Restored"))"
                profile.name = "\(profile.name) - Restored"
            }
        }
        
        let importedProfileNames = Set(
            profilesDecoded.compactMap { ($0 as? OSCProfile)?.name }
        )
        
        var localProfilesToRemove: [OSCProfile] = []
        for case let profile as OSCProfile in localProfiles {
            if importedProfileNames.contains(profile.name) {localProfilesToRemove.append(profile)}
        }
        
        for case let profile as Any in localProfilesToRemove {
            localProfiles.remove(profile)
        }

        var indexOffset = importedIncludesDefault ? 0: 0
        for profile in localProfiles {
            profilesDecoded.insert(profile, at: 1+indexOffset)
            indexOffset += 1
        }
        
        if isSingleProfile, !importedIncludesDefault {
            for profile in profilesDecoded {
                if let profile = profile as? OSCProfile {
                    profile.isSelected = false
                }
            }
            if let profile = profilesDecoded[profilesDecoded.count-1] as? OSCProfile {
                profile.isSelected = true
            }
        }
        
        if(PublicUtils.isTVOS){
            let tvProfiles = NSMutableArray()
            tvProfiles.insert(profilesDecoded.firstObject as Any, at: 0)
            profilesDecoded = tvProfiles
        }
        
        persistEncodedProfiles(encodedProfiles(from: profilesDecoded))
    }

    // Runtime-only variant: never import or select these profiles in persistent storage.
    @objc(bundledIPadDefaultProfile)
    func bundledIPadDefaultProfile() -> OSCProfile? {
        guard let url = Bundle.main.url(forResource: "widgetTemplates", withExtension: "bin"),
              let fileData = try? Data(contentsOf: url, options: .mappedIfSafe),
              let payload = try? ProfileFileContainer.unpackedData(from: fileData),
              let encoded = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSMutableData.self, NSMutableArray.self], from: payload) as? NSMutableArray else { return nil }
        return decodeProfiles(from: encoded).compactMap { $0 as? OSCProfile }.first { $0.name == "Default" }
    }

    // Shared by normal template import and the layout editor guide's refresh.
    // Pass only a freshly decoded bundled profile, never a user's edited layout.
    @nonobjc static func prepareBundledTemplateForImport(_ template: OSCProfile) {
        let viewport = layoutViewBounds.width > 0 && layoutViewBounds.height > 0
            ? layoutViewBounds : PublicUtils.currentScreen.bounds
        FoldableDefaultTemplateImportHelper.prepare(template, codingClasses: buttonStateCodingClasses,
            canvasSize: WidgetCanvasView.canvasFrame(in: viewport, orientation: .landscape).size)
    }

    /// Update layout fields on the persisted object so every other setting,
    /// including fields added in the future, retains its existing value.
    @nonobjc static func applyDefaultTemplateLayout(_ template: OSCProfile, to persisted: OSCProfile) {
        persisted.name = template.name
        persisted.layoutOrientation = template.layoutOrientation
        persisted.embedWithDefaultLayout = template.embedWithDefaultLayout
        persisted.buttonStatesEncoded = NSMutableArray(array: template.buttonStatesEncoded.map { $0 }, copyItems: true)
        persisted.unfoldedExclusiveFolderSequence = template.unfoldedExclusiveFolderSequence
        persisted.postExclusiveUnfoldedSequences = template.postExclusiveUnfoldedSequences
        // Selection remains under each caller's existing selection handling.
    }

    func importDefaultTemplates(selectedIndex: UInt32? = nil) {
        guard let filePath = Bundle.main.path(forResource: (PublicUtils.isIPhone && !PublicUtils.isFoldableRAMCached) ? "widgetTemplatesIPhone" : "widgetTemplates", ofType: "bin") else {
            return
        }

        do {
            let fileData = try Data(contentsOf: URL(fileURLWithPath: filePath), options: .mappedIfSafe)
            let profilePayloadData = try ProfileFileContainer.unpackedData(from: fileData)
            if let profilesEncoded = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSMutableData.self, NSMutableArray.self], from: profilePayloadData) as? NSMutableArray {
                let templates = decodeProfiles(from: profilesEncoded)
                for case let template as OSCProfile in templates {
                    Self.prepareBundledTemplateForImport(template)
                }
                let templateNames = templates.compactMap { ($0 as? OSCProfile)?.name }
                // Refresh the import base from persistence rather than a possibly stale cache.
                let persistedProfiles = getAllProfiles()
                let defaultLayoutIndex = templates.indexOfObject(passingTest: { profile, _, _ in
                    (profile as? OSCProfile)?.name == "Default"
                })
                if persistedProfiles.count > 0, defaultLayoutIndex != NSNotFound {
                    // Preserve the user's non-layout settings; only these template fields change.
                    guard let merged = persistedProfiles.compactMap({ $0 as? OSCProfile }).first(where: { $0.name == "Default" }),
                          let template = templates[defaultLayoutIndex] as? OSCProfile else { return }
                    Self.applyDefaultTemplateLayout(template, to: merged)
                    templates.replaceObject(at: defaultLayoutIndex, with: merged)
                }
                importEncodedProfiles(encodedProfiles(from: templates))
                UserDefaults.standard.set(Array(Set(templateNames)).sorted(), forKey: Self.templateProfileNamesKey)
                if let selectedIndex = selectedIndex {
                    setProfileToSelected(selectedIndex)
                }
            }
        } catch {
            return
        }
    }

    /*
    func updateDefaultTemplates() {
        guard let filePath = Bundle.main.path(forResource: isIPhone() ? "widgetTemplatesIPhone" : "widgetTemplates", ofType: "bin") else {
            return
        }

        do {
            let fileData = try Data(contentsOf: URL(fileURLWithPath: filePath), options: .mappedIfSafe)
            guard let defaultProfilesEncoded = try NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.profileCodingClasses, from: fileData) as? NSMutableArray else {
                return
            }

            let targetProfilesDecoded = getAllProfiles()
            var newPencilProProfile: OSCProfile?
            var pencilProProfileExisted = false

            for case let profileEncoded as Data in defaultProfilesEncoded {
                guard let defaultProfileDecoded = try NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.profileCodingClasses, from: profileEncoded) as? OSCProfile else {
                    continue
                }

                let targetProfile = findProfile(byName: defaultProfileDecoded.name, inProfileArray: targetProfilesDecoded)
                if defaultProfileDecoded.name == "Pencil Pro" {
                    newPencilProProfile = defaultProfileDecoded.mutableCopy() as? OSCProfile
                }

                if let targetProfile {
                    if targetProfile.name == "Pencil Pro" {
                        pencilProProfileExisted = true
                    }
                    let targetIndex = targetProfilesDecoded.index(of: targetProfile)
                    targetProfilesDecoded.replaceObject(at: targetIndex, with: defaultProfileDecoded)
                }
            }

            if let newPencilProProfile, !pencilProProfileExisted {
                targetProfilesDecoded.insert(newPencilProProfile, at: 1)
            }

            persistProfiles(targetProfilesDecoded)
            setProfileToSelected(0)
        } catch {
            return
        }
    }
     */

    func getAllProfiles() -> NSMutableArray {
        guard
            let profilesArrayEncoded = UserDefaults.standard.object(forKey: Self.profilesDefaultsKey) as? Data,
            let profilesEncoded = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.profileCodingClasses, from: profilesArrayEncoded) as? NSMutableArray
        else {
            currentProfiles = NSMutableArray()
            return currentProfiles
        }

        let profilesDecoded = decodeProfiles(from: profilesEncoded)
        currentProfiles = profilesDecoded
        return profilesDecoded
    }

    private func decodeProfiles(from profilesEncoded: NSMutableArray) -> NSMutableArray {
        let profilesDecoded = NSMutableArray()
        for case let profileEncoded as Data in profilesEncoded {
            guard let profileDecoded = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.profileCodingClasses, from: profileEncoded) as? OSCProfile else {
                continue
            }
            profilesDecoded.add(profileDecoded)
        }
        return profilesDecoded
    }

    func getSelectedProfile() -> OSCProfile {
        var profiles = getAllProfiles()
        let defaults = UserDefaults.standard
        let needImportDefaultTemplates = defaults.object(forKey: Self.widgetProfileUpdatedKey) == nil
        
        var selectedIndex: UInt32 = 0
        for case let profile as OSCProfile in profiles where profile.isSelected {
            selectedIndex = UInt32(profiles.index(of: profile))
        }
        
        let currentProfileCount = profiles.count

        if (currentProfileCount == 0 || needImportDefaultTemplates) && !GenericUtils.pencilProPurchaseProcessedWithImportingWidgetTemplates {
            selectedIndex = currentProfileCount == 0 ? 0 : selectedIndex
            // selectedIndex = currentProfileCount == 0 ? 0 : 0 // set selected to index 0 for widget onboarding
            importDefaultTemplates(selectedIndex: selectedIndex)
            defaults.set(true, forKey: Self.widgetProfileUpdatedKey)
            defaults.synchronize()
            profiles = getAllProfiles()
        }

        
        return profiles[Int(selectedIndex)] as! OSCProfile

        // return (profiles.firstObject as? OSCProfile) ?? OSCProfile(name: "", buttonStates: NSMutableArray(), isSelected: false)
    }

    func getIndexOfSelectedProfile() -> Int {
        let profiles = getAllProfiles()
        for case let profile as OSCProfile in profiles where profile.isSelected {
            return profiles.index(of: profile)
        }
        return 0
    }

    func getIndexOfLastProfile() -> UInt32 {
        let profiles = getAllProfiles()
        return profiles.count > 0 ? UInt32(profiles.count - 1) : 0
    }

    func setProfileToSelected(_ tableIndex: UInt32) {
        let profiles = getAllProfiles()

        for (idx, element) in profiles.enumerated() {
            guard let profile = element as? OSCProfile else { continue }
            profile.isSelected = idx == Int(tableIndex)
        }

        persistProfiles(profiles)
    }

    func updateSelectedProfile(_ oscButtonLayers: NSMutableSet, layoutOrientation: OSCLayoutOrientation) -> Bool {
        updateSelectedProfile(oscButtonLayers, layoutOrientation: layoutOrientation, workingProfile: nil)
    }

    @nonobjc func updateSelectedProfile(_ oscButtonLayers: NSMutableSet, layoutOrientation: OSCLayoutOrientation,
                                       workingProfile: OSCProfile?) -> Bool {
        if getIndexOfSelectedProfile() == 0 {
            return false
        }

        let selectedProfile = getSelectedProfile()
        let snapshot = captureLayout(oscButtonLayers, profile: selectedProfile, orientation: layoutOrientation)
        if let workingProfile, workingProfile.name == selectedProfile.name, Self.hasIndependentLayouts(workingProfile) {
            // Refresh the active cache slot, then persist BOTH cached layouts in
            // one profile write. The inactive slot may contain unsaved edits too.
            Self.storeLayout(snapshot, in: workingProfile, orientation: layoutOrientation)
            selectedProfile.layoutOrientation = workingProfile.layoutOrientation
            selectedProfile.buttonStatesEncoded = NSMutableArray(array: workingProfile.buttonStatesEncoded.map { $0 }, copyItems: true)
            selectedProfile.unfoldedExclusiveFolderSequence = workingProfile.unfoldedExclusiveFolderSequence
            selectedProfile.postExclusiveUnfoldedSequences = workingProfile.postExclusiveUnfoldedSequences
            selectedProfile.hasSecondaryLayout = true
            selectedProfile.secondaryButtonStatesEncoded = NSMutableArray(array: workingProfile.secondaryButtonStatesEncoded.map { $0 }, copyItems: true)
            selectedProfile.secondaryUnfoldedExclusiveFolderSequence = workingProfile.secondaryUnfoldedExclusiveFolderSequence
            selectedProfile.secondaryPostExclusiveUnfoldedSequences = workingProfile.secondaryPostExclusiveUnfoldedSequences
        } else {
            Self.storeLayout(snapshot, in: selectedProfile, orientation: layoutOrientation)
        }
        replaceSelectedProfile(with: selectedProfile, overwriteDefault: false)
        return true
    }

    // MARK: - Independent portrait and landscape layouts

    @objc(canCreateIndependentLayoutsForProfile:)
    static func canCreateIndependentLayouts(_ profile: OSCProfile) -> Bool {
        profile.name != "Default" && profile.layoutOrientation != .unspecified
    }

    @objc(hasIndependentLayoutsForProfile:)
    static func hasIndependentLayouts(_ profile: OSCProfile) -> Bool {
        canCreateIndependentLayouts(profile) && profile.hasSecondaryLayout
    }

    @objc(usesIndependentStreamingLayoutsForProfile:)
    static func usesIndependentStreamingLayouts(_ profile: OSCProfile) -> Bool {
        hasIndependentLayouts(profile)
    }

    /// Each embedded slot keeps its own authored direction; portrait content
    /// uses a separate canvas from the landscape Default shell.
    @objc(embeddingLayoutForProfile:viewportOrientation:)
    static func embeddingLayout(_ profile: OSCProfile, viewportOrientation: OSCLayoutOrientation) -> OSCProfile {
        layoutProfile(profile, orientation: viewportOrientation)
    }

    @objc(profile:layoutForOrientation:)
    static func layoutProfile(_ profile: OSCProfile, orientation: OSCLayoutOrientation) -> OSCProfile {
        guard hasIndependentLayouts(profile), orientation != .unspecified, orientation != profile.layoutOrientation else { return profile }
        let variant = profile.mutableCopy() as! OSCProfile
        variant.layoutOrientation = orientation
        variant.buttonStatesEncoded = NSMutableArray(array: profile.secondaryButtonStatesEncoded.map { $0 }, copyItems: true)
        variant.unfoldedExclusiveFolderSequence = profile.secondaryUnfoldedExclusiveFolderSequence
        variant.postExclusiveUnfoldedSequences = profile.secondaryPostExclusiveUnfoldedSequences
        return variant
    }

    @nonobjc func captureLayout(_ layers: NSMutableSet, profile: OSCProfile, orientation: OSCLayoutOrientation) -> OSCProfile {
        let snapshot = profile.mutableCopy() as! OSCProfile
        snapshot.layoutOrientation = orientation
        snapshot.buttonStatesEncoded = convertOnScreenControllerAndWidgetsToButtonStates(layers)
        snapshot.unfoldedExclusiveFolderSequence = OnScreenWidgetView.unfoldedExclusiveFolderSequence
        snapshot.postExclusiveUnfoldedSequences = Set(OnScreenWidgetView.postExclusiveUnfoldedSequences.map { NSNumber(value: $0) })
        return snapshot
    }

    @nonobjc static func storeLayout(_ snapshot: OSCProfile, in profile: OSCProfile, orientation: OSCLayoutOrientation) {
        if hasIndependentLayouts(profile), orientation != profile.layoutOrientation {
            profile.secondaryButtonStatesEncoded = NSMutableArray(array: snapshot.buttonStatesEncoded.map { $0 }, copyItems: true)
            profile.secondaryUnfoldedExclusiveFolderSequence = snapshot.unfoldedExclusiveFolderSequence
            profile.secondaryPostExclusiveUnfoldedSequences = snapshot.postExclusiveUnfoldedSequences
        } else {
            profile.layoutOrientation = orientation
            profile.buttonStatesEncoded = NSMutableArray(array: snapshot.buttonStatesEncoded.map { $0 }, copyItems: true)
            profile.unfoldedExclusiveFolderSequence = snapshot.unfoldedExclusiveFolderSequence
            profile.postExclusiveUnfoldedSequences = snapshot.postExclusiveUnfoldedSequences
        }
    }

    // MARK: - END Independent portrait and landscape layouts

    func duplicateSelectedProfile(withName name: String) {
        if profileNameAlreadyExist(name) {
            return
        }

        let profiles = getAllProfiles()
        var newProfile: OSCProfile?

        for case let profile as OSCProfile in profiles where profile.isSelected {
            profile.isSelected = false
            newProfile = profile.mutableCopy() as? OSCProfile
            newProfile?.isSelected = true
            newProfile?.name = name
        }

        guard let newProfile, let newProfileEncoded = try? NSKeyedArchiver.archivedData(withRootObject: newProfile, requiringSecureCoding: true) else {
            return
        }

        let profilesEncoded = encodedProfiles(from: profiles)
        profilesEncoded.add(newProfileEncoded)
        persistEncodedProfiles(profilesEncoded)
    }

    func normalizeWidgetPosition(_ position: CGPoint) -> CGPoint {
        normalizeWidgetPosition(position, in: Self.layoutViewBounds)
    }

    private func normalizeWidgetPosition(_ position: CGPoint, in bounds: CGRect) -> CGPoint {
        var normalizedPosition = position
        // let originalPosition = position
        if abs(position.x) > 1.0, abs(position.y) > 1.0, bounds.width > 0, bounds.height > 0 {
            normalizedPosition.x = position.x / bounds.width
            normalizedPosition.y = position.y / bounds.height
        }
        // NSLog("layoutToolView bounds: %f, %f", Self.layoutViewBounds.size.width, Self.layoutViewBounds.size.height)
        // NSLog("position: %f, %f, denormalized position: %f, %f", normalizedPosition.x, normalizedPosition.y, originalPosition.x, originalPosition.y)
        return normalizedPosition
    }

    private func denormalizeWidgetPosition(_ position: CGPoint) -> CGPoint {
        var denormalizedPosition = position
        if abs(position.x) < 2.01, abs(position.y) < 2.01 {
            denormalizedPosition.x = position.x * Self.layoutViewBounds.size.width
            denormalizedPosition.y = position.y * Self.layoutViewBounds.size.height
        }
        return denormalizedPosition
    }

    private func convertOnScreenControllerAndWidgetsToButtonStates(_ oscButtonLayers: NSMutableSet) -> NSMutableArray {
        let buttonStatesEncoded = NSMutableArray()

        for case let oscButtonLayer as CALayer in oscButtonLayers {
            if oscButtonLayer.isHidden {
                continue
            }

            let normalizedPosition = normalizeWidgetPosition(oscButtonLayer.position)
            let layerName = oscButtonLayer.name ?? ""
            let buttonState = OnScreenButtonState(buttonName: layerName, buttonType: 0, andPosition: normalizedPosition)
            buttonState.isHidden = oscButtonLayer.isHidden
            buttonState.oscLayerSizeFactor = OnScreenControls.getControllerLayerSizeFactor(oscButtonLayer)
            buttonState.backgroundAlpha = CGFloat(oscButtonLayer.opacity)

            if let style = OnScreenControls.layerVibrationStyleDic()?.object(forKey: layerName) as? NSNumber {
                buttonState.vibrationStyle = style.uint8Value
            } else {
#if os(tvOS)
                buttonState.vibrationStyle = 0
#else
                buttonState.vibrationStyle = UInt8(UIImpactFeedbackGenerator.FeedbackStyle.light.rawValue)
#endif
            }

            if let buttonStateEncoded = try? NSKeyedArchiver.archivedData(withRootObject: buttonState, requiringSecureCoding: true) {
                buttonStatesEncoded.add(buttonStateEncoded)
            }
        }

        widgetSizeTransition = .keepWidgetSize
        for widgetView in OnScreenWidgetView.mapping.values {
            let bounds = widgetView.sizeReferenceViewportBounds
            let normalizedPosition = widgetView.editorLayoutBounds != nil && bounds.width > 0 && bounds.height > 0
                ? CGPoint(x: (widgetView.storedCenter.x - bounds.minX) / bounds.width,
                          y: (widgetView.storedCenter.y - bounds.minY) / bounds.height)
                : normalizeWidgetPosition(widgetView.storedCenter, in: bounds)
            let buttonState = OnScreenButtonState(buttonName: widgetView.cmdString, buttonType: 1, andPosition: normalizedPosition)
            buttonState.alias = widgetView.widgetLabel
            buttonState.sequence = widgetView.sequence
            buttonState.sequenceSet = Set(widgetView.sequenceSet.map { NSNumber(value: $0) })
            buttonState.parentSequence = widgetView.parentSequence
            buttonState.autoDockTimer = Int16(widgetView.autoDockIdleDuration)
            buttonState.dockedAlpha = widgetView.autoDockSettledAlpha
            buttonState.folded = widgetView.folded
            buttonState.revealMode = UInt8(widgetView.revealMode.rawValue)
            buttonState.bulkMoveEnabled = widgetView.bulkMoveEnabled
            buttonState.widthFactor = normalizeSizeWidthFactor(with: widgetView)
            buttonState.heightFactor = normalizeSizeHeightFactor(with: widgetView)
            buttonState.backgroundAlpha = widgetView.originalBackgroundAlpha
            buttonState.labelAlpha = widgetView.originalLabelAlpha
            buttonState.borderAlpha = widgetView.borderAlpha
            buttonState.highlightAlpha = widgetView.highlightAlpha
            buttonState.borderWidth = widgetView.borderWidth
            buttonState.highlightSizeFactor = widgetView.highlightSizeFactor
            buttonState.autoTapInterval = UInt16(widgetView.autoTapInterval)
            buttonState.autoTapRepeats = widgetView.autoTapRepeats
            buttonState.vibrationStyle = UInt8(widgetView.vibrationStyle)
            buttonState.mouseButtonAction = UInt8(widgetView.mouseButtonAction.rawValue)
            buttonState.animatesTransition = widgetView.animatesTransition
            buttonState.sensitivityFactorY = widgetView.sensitivityFactorY
            buttonState.slideThreshold = widgetView.slideThreshold
            buttonState.yawFactor = widgetView.yawFactor
            buttonState.pitchFactor = widgetView.pitchFactor
            buttonState.rollFactor = widgetView.rollFactor
            buttonState.decelerationRateX = widgetView.decelerationRateX
            buttonState.decelerationRateY = widgetView.decelerationRateY
            buttonState.widgetShape = widgetView.shape
            buttonState.walkModeThreshold = widgetView.dWheelWalkModeThreshold
            buttonState.minStickOffset = widgetView.minStickOffset
            buttonState.buttonMode = UInt8(widgetView.buttonMode.rawValue)
            buttonState.sprintKeyActionType = widgetView.sprintKeyActionType.rawValue
            buttonState.sprintKeyThreshold = widgetView.sprintKeyThreshold
            buttonState.walkKeyActionType = widgetView.walkKeyActionType.rawValue
            buttonState.walkKeyThreshold = widgetView.walkKeyThreshold
            buttonState.sensitivityFactorX = widgetView.sensitivityFactorX
            buttonState.gamingWidgetStyle = widgetView.gamingWidgetStyle.rawValue
            buttonState.componentSizeFactor = normalizeComponentSizeFactor(with: widgetView)
            buttonState.touchPointAnchored = widgetView.touchPointAnchored
            buttonState.stickIndicatorOffset = widgetView.stickIndicatorOffset

            if let buttonStateEncoded = try? NSKeyedArchiver.archivedData(withRootObject: buttonState, requiringSecureCoding: true) {
                buttonStatesEncoded.add(buttonStateEncoded)
            }
        }

        return buttonStatesEncoded
    }

    private func getReferenceLen(for widget: OnScreenWidgetView) -> CGFloat {
        widget.sizeReferenceLength
    }

    private func normalizeSizeWidthFactor(with widget: OnScreenWidgetView) -> CGFloat {
        let referenceLen = getReferenceLen(for: widget)
        guard referenceLen > 0 else { return widget.widthFactor }
        return widget.profileSize.width / referenceLen * 10000
    }

    private func normalizeSizeHeightFactor(with widget: OnScreenWidgetView) -> CGFloat {
        let referenceLen = getReferenceLen(for: widget)
        guard referenceLen > 0 else { return widget.heightFactor }
        return widget.profileSize.height / referenceLen * 10000
    }

    private func normalizeComponentSizeFactor(with widget: OnScreenWidgetView) -> CGFloat {
        // These skins use a dimensionless thumb/ring ratio. Values <= 10 are
        // already supported by the loader as editor units; retain that form.
        if let relativeSize = widget.relativeJoystickThumbSize {
            // Preserve an oversized legacy value in its original normalized
            // representation; never re-normalize it using the current canvas.
            return relativeSize <= 10 ? relativeSize : widget.componentSizeFactor
        }
        if widget.isStickWheel || widget.isDisplacementBasedStickPad
            || (widget.isDirectionPad && widget.gamingWidgetStyle.supportsDirectionPadSizing) {
            let referenceLen = getReferenceLen(for: widget)
            guard referenceLen > 0 else { return widget.componentSizeFactor }
            return widget.denormalizedComponentSizeFactor * widget.baselineDiameter / referenceLen * 10000
        }
        return 1
    }

    func profileNameAlreadyExist(_ name: String) -> Bool {
        let profiles = getAllProfiles()
        for case let profile as OSCProfile in profiles where profile.name == name {
            return true
        }
        return false
    }

    @objc(findProfileByName:inProfileArray:)
    func findProfile(byName name: String, inProfileArray profiles: NSMutableArray) -> OSCProfile? {
        for case let profile as OSCProfile in profiles where profile.name == name {
            return profile
        }
        return nil
    }
    
    func getIndex(byName name: String) -> UInt32? {
        let profiles = getAllProfiles()
        for case let profile as OSCProfile in profiles where profile.name == name {
            return UInt32(profiles.index(of: profile))
        }
        return nil
    }

    func unarchiveButtonStateEncoded(_ data: Data) -> OnScreenButtonState {
        if let buttonState = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.buttonStateCodingClasses, from: data) as? OnScreenButtonState {
            return buttonState
        }
        return OnScreenButtonState(buttonName: "", buttonType: 0, andPosition: .zero)
    }
}

// MARK: - Bundled template import adjustments (common and foldable iPhone)

/// Records every bundled template as landscape. Default also receives the shared
/// touchpad correction and the Duo-only translation before merging saved settings.
private final class FoldableDefaultTemplateImportHelper {
    private static let touchpadTopGap: CGFloat = 4
    // Estimated from Apple's USB-C connector diagram: the connector is near the
    // middle of one folded half, i.e. the right-hand quarter axis when unfolded.
    // Full landscape display coordinates, measured from the left; tune here.
    // https://www.apple.com/iphone-duo/specs/
    static let connectorAxisNormalizedX: CGFloat = 0.75

    static func prepare(_ template: OSCProfile, codingClasses: [AnyClass], canvasSize: CGSize) {
        template.layoutOrientation = .landscape
        guard template.name == "Default" else { return }
        extendTouchpads(template, codingClasses: codingClasses, canvasSize: canvasSize)
        guard PublicUtils.isIPhone, PublicUtils.isFoldableRAMCached, template.name == "Default" else { return }
        do {
            var states: [(data: Data, state: OnScreenButtonState)] = []
            for entry in template.buttonStatesEncoded {
                guard let data = entry as? Data,
                      let state = try NSKeyedUnarchiver.unarchivedObject(ofClasses: codingClasses, from: data) as? OnScreenButtonState else {
                    throw AdjustmentError.invalidArchive
                }
                states.append((data, state))
            }
            func folder(_ label: String) -> OnScreenButtonState? {
                for (_, state) in states {
                    guard state.widgetType == 1, state.name.contains("FOLDER"), state.alias == label else { continue }
                    return state
                }
                return nil
            }
            guard let widgets = folder("=widgets"), let navigation = folder("=navigation") else { return }
            // The loader treats both coordinates with magnitude < 2.01 as
            // normalized. Bundled templates use this representation. Do not
            // guess an authored viewport for legacy absolute-point coordinates.
            func normalized(_ position: CGPoint) -> Bool {
                position.x.isFinite && position.y.isFinite && abs(position.x) < 2.01 && abs(position.y) < 2.01
            }
            guard normalized(widgets.position) else { throw AdjustmentError.absolutePosition }
            let deltaX = connectorAxisNormalizedX - widgets.position.x
            guard deltaX < 0 else { return }
            let adjusted = NSMutableArray(capacity: states.count)
            var moved = 0
            for (data, state) in states {
                // Select using ORIGINAL centers and direct parents only; moving
                // one key must not change the region test for subsequent keys.
                let selected = state === widgets || (state.widgetType == 1 && (
                    (state.parentSequence == widgets.sequence && state.position.x > 0.5) ||
                    (state.parentSequence == navigation.sequence && state.position.x > 0.5 && state.position.y > 0.5)))
                if selected {
                    guard normalized(state.position) else { throw AdjustmentError.absolutePosition }
                    // x = savedX * canvasWidth, so translating all selected keys
                    // by deltaX * canvasWidth is exactly savedX += deltaX.
                    // y, size reference/factors, sequences and folder state stay intact.
                    state.position.x += deltaX
                    adjusted.add(try NSKeyedArchiver.archivedData(withRootObject: state, requiringSecureCoding: true))
                    moved += 1
                } else {
                    adjusted.add(data)
                }
            }
            // Publish only after every selected state was successfully encoded.
            template.buttonStatesEncoded = adjusted
            NSLog("[FoldableDefaultTemplateImport] moved=%ld, normalizedDeltaX=%.6f, targetAxis=%.6f", moved, deltaX, connectorAxisNormalizedX)
        } catch {
            NSLog("[FoldableDefaultTemplateImport] kept bundled geometry: %@", String(describing: error))
        }
    }

    // MARK: - Common touchpad top edges (all devices)

    private static func extendTouchpads(_ template: OSCProfile, codingClasses: [AnyClass], canvasSize: CGSize) {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        do {
            let states: [(data: Data, state: OnScreenButtonState)] = try template.buttonStatesEncoded.map {
                guard let data = $0 as? Data,
                      let state = try NSKeyedUnarchiver.unarchivedObject(ofClasses: codingClasses, from: data) as? OnScreenButtonState else {
                    throw AdjustmentError.invalidArchive
                }
                return (data, state)
            }
            func folder(_ label: String) -> OnScreenButtonState? {
                states.first { $0.state.widgetType == 1 && $0.state.name.contains("FOLDER") && $0.state.alias == label }?.state
            }
            guard let numpad = folder("=numpad"), normalizedPosition(numpad.position),
                  let numpadHeight = height(of: numpad, in: canvasSize) else { return }
            let top = numpad.position.y * canvasSize.height + numpadHeight / 2 + touchpadTopGap
            var adjusted: Set<Int16> = []
            for (label, command) in [("=mousepad", "MOUSEPAD"), ("=mouseWheel", "WHEEL")] {
                guard let parent = folder(label) else { continue }
                for (_, state) in states where state.widgetType == 1 && state.parentSequence == parent.sequence && state.name == command {
                    if extendTop(of: state, to: top, in: canvasSize) { adjusted.insert(state.sequence) }
                }
            }
            guard !adjusted.isEmpty else { return }
            let encoded = NSMutableArray(capacity: states.count)
            for (data, state) in states {
                encoded.add(try adjusted.contains(state.sequence)
                    ? NSKeyedArchiver.archivedData(withRootObject: state, requiringSecureCoding: true) : data)
            }
            template.buttonStatesEncoded = encoded
        } catch {
            NSLog("[DefaultTemplateImport] kept bundled touchpad geometry: %@", String(describing: error))
        }
    }

    private static func normalizedPosition(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite && abs(point.x) < 2.01 && abs(point.y) < 2.01
    }

    private static func referenceLength(for state: OnScreenButtonState, in size: CGSize) -> CGFloat {
        state.sizeReference == WidgetSizeReference.longSide.rawValue
            ? max(size.width, size.height) : min(size.width, size.height)
    }

    private static func nearestEven(_ value: CGFloat) -> CGFloat {
        let lower = floor(value / 2) * 2
        return value - lower <= lower + 2 - value ? lower : lower + 2
    }

    private static func height(of state: OnScreenButtonState, in size: CGSize) -> CGFloat? {
        let factor = state.widgetShape == "round" ? state.widthFactor : state.heightFactor
        guard factor.isFinite, factor > 0 else { return nil }
        let reference = referenceLength(for: state, in: size)
        if factor > 10 { return nearestEven(factor / 10000 * reference) }
        // Legacy editor-unit factors use the same shape baselines as the loader.
        let baseline: CGFloat = state.widgetShape == "round" ? 60 : (state.widgetShape == "largeSquare" ? 150 : 65)
        let ratio = state.sizeReference == WidgetSizeReference.longSide.rawValue ? 1 : min(size.width, size.height) / max(size.width, size.height)
        return floor(baseline * ratio * factor / 2) * 2
    }

    private static func extendTop(of state: OnScreenButtonState, to top: CGFloat, in size: CGSize) -> Bool {
        guard normalizedPosition(state.position), state.widgetShape != "round",
              let oldHeight = height(of: state, in: size) else { return false }
        let centerY = state.position.y * size.height
        let bottom = centerY + oldHeight / 2
        guard top < bottom else { return false }
        let newHeight = nearestEven(bottom - top)
        guard newHeight > 0, newHeight != oldHeight else { return false }
        state.position.y = (bottom - newHeight / 2) / size.height
        state.heightFactor = newHeight / referenceLength(for: state, in: size) * 10000
        return true
    }

    private enum AdjustmentError: Error {
        case invalidArchive
        case absolutePosition
    }
}

// MARK: - END Bundled template import adjustments

private extension NSMutableArray {
    subscript(safe index: Int) -> Any? {
        guard index >= 0, index < count else { return nil }
        return self[index]
    }
}
