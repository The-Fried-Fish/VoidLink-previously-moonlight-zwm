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
            hostName: host.name,
            online: online,
            paired: paired,
            addresses: SettingsEditableListModel(items: [address ?? "192.168.1.20"])
        )
        let controller = HostSettingsHostingController(rootView: content, store: store)
        controller.view.backgroundColor = hostSettingsSwiftUIBackground
#if os(tvOS)
        controller.modalPresentationStyle = .fullScreen
#else
        controller.modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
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
private struct HostSettingsSwiftUIView: View {
    private enum Editor {
        case resolution
        case address
    }

    @ObservedObject var store: HostTargetDisplayStore
    let hostName: String
    let online: Bool
    let paired: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.presentationMode) private var presentationMode
    @SwiftUI.State private var resolutions = SettingsEditableListModel(
        items: ["2560 × 1440", "1920 × 1200"],
        isSelectable: true
    )
    @SwiftUI.State var addresses: SettingsEditableListModel
    @SwiftUI.State private var editor: Editor?
    @SwiftUI.State private var width = ""
    @SwiftUI.State private var height = ""
    @SwiftUI.State private var address = ""
    @SwiftUI.State private var hasSinglePhysicalDisplay = false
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
    private var separator: Color { Color(UIColor.separator).opacity(0.45) }
    private var softAccent: Color { accent.opacity(colorScheme == .dark ? 0.275 : 0.24) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 32 : 20) {
#if os(iOS)
                hostHeader
#endif
                group("Display") {
                    VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 16 : 8) {
                        Text("Target Display")
                            .font(.subheadline.weight(.semibold))
                        SettingsPicker(
                            selection: Binding(get: { store.preferences.target }, set: store.setTarget),
                            options: HostTargetDisplay.allCases.map {
                                SettingsPickerOption(value: $0, title: $0.title)
                            },
                            // Two layers of horizontal padding, each applied on both sides.
                            containerWidth: contentWidth - (PublicUtils.isTVOS ? tvOSSectionHorizontalInset * 4 : 20),
                            containerHeight: PublicUtils.isTVOS ? 65 : nil,
                            fillsSelectedSegment: false
                        )
                        .accessibilityLabel("Target Display")
                        Text(store.detail)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        if store.isLoading {
                            ProgressView("Loading displays…")
                                .font(.footnote)
                        } else if store.preferences.target == .physical {
                            Button("Choose Physical Display", action: store.chooseDisplay)
                                .font(.footnote)
                        }
                    }
                    .padding(.horizontal, PublicUtils.isTVOS ? tvOSSectionHorizontalInset : 16)
                    .padding(.vertical, PublicUtils.isTVOS ? 24 : 16)

                    divider
                    VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 16 : 8) {
                        Text("Use This Display As:")
                            .font(.subheadline.weight(.semibold))
                        SettingsPicker(
                            selection: Binding(get: { store.preferences.strategy }, set: store.setStrategy),
                            options: HostDisplayStrategy.allCases.map {
                                SettingsPickerOption(
                                    value: $0, title: $0.title,
                                    isEnabled: isStrategyEnabled($0)
                                )
                            },
                            containerWidth: contentWidth - (PublicUtils.isTVOS ? tvOSSectionHorizontalInset * 4 : 20),
                            containerHeight: PublicUtils.isTVOS ? 65 : nil,
                            fillsSelectedSegment: false
                        )
                        Text(store.preferences.strategy.detail)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, PublicUtils.isTVOS ? tvOSSectionHorizontalInset : 16)
                    .padding(.vertical, PublicUtils.isTVOS ? 24 : 16)

                    divider
                    Text("Custom Resolutions")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.top, PublicUtils.isTVOS ? 24 : 14)
                        .padding(.bottom, PublicUtils.isTVOS ? 12 : 0)
                    SettingsEditableList(
                        model: $resolutions,
                        addTitle: "Add Resolution",
                        isEditing: editor == .resolution,
                        onAdd: { beginEditing(.resolution) }
                    ) {
                        SettingsListEditor(
                            canAdd: !resolution.isEmpty && !resolutions.items.contains(resolution),
                            onCancel: resetEditor,
                            onAdd: {
                                resolutions.items.append(resolution)
                                resetEditor()
                            }
                        ) {
                            TextField("Width", text: $width)
#if os(iOS)
                                .keyboardType(.numberPad)
#endif
                            Text("×").foregroundColor(.secondary)
                            TextField("Height", text: $height)
#if os(iOS)
                                .keyboardType(.numberPad)
#endif
                        }
                    }
                }
                group("Host IPs") {
                    SettingsEditableList(
                        model: $addresses,
                        addTitle: "Add IP Address",
                        isEditing: editor == .address,
                        onAdd: { beginEditing(.address) }
                    ) {
                        SettingsListEditor(
                            canAdd: !trimmedAddress.isEmpty && !addresses.items.contains(trimmedAddress),
                            onCancel: resetEditor,
                            onAdd: {
                                addresses.items.append(trimmedAddress)
                                resetEditor()
                            }
                        ) {
                            TextField("IP Address", text: $address)
#if os(iOS)
                                .keyboardType(.numbersAndPunctuation)
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
#endif
                        }
                    }
                }
            }
            .frame(maxWidth: contentWidth)
            .padding(.horizontal, 20)
            .padding(.vertical, PublicUtils.isTVOS ? 32 : 20)
            .frame(maxWidth: .infinity)
        }
        .background(background.ignoresSafeArea())
        .accentColor(accent)
        .onAppear {
            store.start()
            hasSinglePhysicalDisplay = store.preferences.target == .physical && store.displays.count == 1
            isPhysicalTarget = store.preferences.target == .physical
            validateSelectedStrategy()
        }
        .onChange(of: store.preferences.target) {
            isPhysicalTarget = $0 == .physical
            validateSelectedStrategy()
        }
        .onChange(of: store.preferences.target == .physical && store.displays.count == 1) {
            hasSinglePhysicalDisplay = $0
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
        .sheet(isPresented: $store.showsDisplaySelection) {
            HostPhysicalDisplaySelection(displays: store.displays, selectedID: store.preferences.physicalDisplayID) {
                store.select($0)
            }
        }
#endif

#if os(tvOS)
        .onExitCommand { presentationMode.wrappedValue.dismiss() }
#endif
    }

    private func isStrategyEnabled(_ strategy: HostDisplayStrategy) -> Bool {
        (!hasSinglePhysicalDisplay || (strategy != .primary && strategy != .secondary))
            && (!isPhysicalTarget || strategy != .secondary)
    }

    private func validateSelectedStrategy() {
        if !isStrategyEnabled(store.preferences.strategy) {
            store.setStrategy(.only)
        }
    }

    private var hostHeader: some View {
        HStack(spacing: 12) {
            Button(action: store.openWebConsole) {
                HStack(spacing: 12) {
                    Image(systemName: "display")
                        .font(.system(size: 27, weight: .medium))
                        .foregroundColor(online ? .white : Color(ThemeManager.lowProfileGray))
                        .frame(width: 48, height: 48)
                        .background(online
                            ? (paired ? accent : softAccent)
                            : (colorScheme == .dark ? Color(red: 17 / 255, green: 17 / 255, blue: 19 / 255) : background))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                    Text(hostName)
                        .font(.headline)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
#if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .phone {
                Button("Done") { presentationMode.wrappedValue.dismiss() }
                    .font(.body.weight(.semibold))
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
            }
#endif
        }
        .padding(.horizontal, PublicUtils.isTVOS ? 16 : 14)
        .padding(.vertical, PublicUtils.isTVOS ? 20 : 14)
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

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PublicUtils.isTVOS ? 12 : 7) {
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
            .frame(height: 1 / UIScreen.main.scale)
            .padding(.horizontal, 16)
            .accessibilityHidden(true)
    }

    private func beginEditing(_ editor: Editor) {
        resetEditor()
        self.editor = editor
    }

    private var trimmedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolution: String {
        guard let width = Int(width), width > 0, let height = Int(height), height > 0 else {
            return ""
        }
        return "\(width) × \(height)"
    }

    private func resetEditor() {
        editor = nil
        width = ""
        height = ""
        address = ""
    }
}

@available(iOS 14.0, tvOS 14.0, *)
private final class HostSettingsHostingController: UIHostingController<HostSettingsSwiftUIView> {
    private let store: HostTargetDisplayStore

    init(rootView: HostSettingsSwiftUIView, store: HostTargetDisplayStore) {
        self.store = store
        super.init(rootView: rootView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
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
    @Published private(set) var preferences: HostDisplayPreferences
    @Published private(set) var displays: [FoundationHostDisplay] = []
    @Published private(set) var isLoading = false
    @Published private(set) var displayQueryFailed = false
    @Published private(set) var isRecoveringDisplay = false
    @Published var showsDisplaySelection = false

    private let host: TemporaryHost
    private var manager: HttpManager?
    private var requestID = UUID()
    private var started = false
    private var closed = false

    init(host: TemporaryHost) {
        self.host = host
        preferences = DataManager().hostDisplayPreferences(for: host)
    }

    var detail: String {
        switch preferences.target {
        case .automatic: return "Let the host choose which display to use.".localized
        case .virtual: return "Stream from a virtual display.".localized
        case .physical:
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
            return LocalizationHelper.localizedString(
                forKey: "Stream from the host’s physical display: %@", name
            )
        }
    }

    func openWebConsole() {
        guard host.state == .online,
              let address = host.activeAddress, !address.isEmpty else { return }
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

    func start() {
        guard !started else { return }
        started = true
        if preferences.target == .physical { fetchDisplays(showSelection: false) }
    }

    func setTarget(_ target: HostTargetDisplay) {
        guard preferences.target != target else { return }
        cancelQuery()
        preferences.target = target
        showsDisplaySelection = false
        if target == .physical { fetchDisplays(showSelection: false) }
    }

    func setStrategy(_ strategy: HostDisplayStrategy) {
        preferences.strategy = strategy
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
        DataManager().saveHostDisplayPreferences(preferences, for: host)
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
        guard !closed, preferences.target == .physical else { return }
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
    let displays: [FoundationHostDisplay]
    let onSelect: (FoundationHostDisplay) -> Void
    let availableSize: CGSize?
    let onDismiss: (() -> Void)?
    @SwiftUI.State private var measuredHeight: CGFloat = 0
    @Environment(\.presentationMode) private var presentationMode
    @SwiftUI.State private var model: SettingsEditableListModel

    init(
        displays: [FoundationHostDisplay], selectedID: String,
        availableSize: CGSize? = nil, onDismiss: (() -> Void)? = nil,
        onSelect: @escaping (FoundationHostDisplay) -> Void
    ) {
        self.displays = displays
        self.onSelect = onSelect
        self.availableSize = availableSize
        self.onDismiss = onDismiss
        _model = SwiftUI.State(initialValue: SettingsEditableListModel(
            items: displays.map(\.id), isSelectable: true, selectedItem: selectedID, allowsDeselection: false
        ))
    }

    private func dismiss() {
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
        ScrollView {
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
                    }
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
        .onPreferenceChange(DisplaySelectionHeightKey.self) { measuredHeight = $0 }
#if os(tvOS)
        .onExitCommand { presentationMode.wrappedValue.dismiss() }
#endif
    }
}

private struct DisplaySelectionHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
