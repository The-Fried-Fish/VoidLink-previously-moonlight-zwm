#if canImport(UIKit) && !os(tvOS)
import UIKit
import UniformTypeIdentifiers
import AVFoundation

@objc(EasyTierNetworksViewController) final class EasyTierNetworksViewController: UITableViewController {
    private var rows: [(id: String, name: String, enabled: Bool, status: String)] = []
    private var observer: NSObjectProtocol?
    private var pendingNetworks = Set<String>()

    @objc(presentFrom:) static func present(from presenter: UIViewController) {
        guard #available(iOS 15.0, *) else { return }
        let controller = EasyTierNetworksViewController(style: .insetGrouped)
        let nav = UINavigationController(rootViewController: controller)
        presenter.present(nav, animated: true)
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = LocalizationHelper.localizedString(forKey: "ET网络")
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(add))
        observer = NotificationCenter.default.addObserver(forName: Notification.Name(EasyTierNetworkManager.changedNotification), object: nil, queue: .main) { [weak self] _ in self?.reload() }
        reload()
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    private func reload() { rows = EasyTierNetworkManager.shared.networkRows(); tableView.reloadData() }
    @objc private func close() { dismiss(animated: true) }
    @objc private func add() { navigationController?.pushViewController(EasyTierImportViewController(), animated: true) }
    override func numberOfSections(in tableView: UITableView) -> Int { 1 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { max(1, rows.count) }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        guard !rows.isEmpty else { cell.textLabel?.text = LocalizationHelper.localizedString(forKey: "导入 ET 配置"); cell.accessoryType = .disclosureIndicator; return cell }
        let row = rows[indexPath.row]
        cell.textLabel?.text = row.name
        cell.detailTextLabel?.text = row.status
        cell.accessoryType = row.enabled ? .checkmark : .none
        if pendingNetworks.contains(row.id) {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
            cell.detailTextLabel?.text = LocalizationHelper.localizedString(forKey: "正在保存…")
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !rows.isEmpty else { add(); return }
        let row = rows[indexPath.row]
        guard pendingNetworks.isEmpty else { return }
        let alert = UIAlertController(title: row.name, message: row.status, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: row.enabled ? LocalizationHelper.localizedString(forKey: "停用网络") : LocalizationHelper.localizedString(forKey: "使用此配置"), style: .default) { _ in
            self.pendingNetworks.insert(row.id); self.reload()
            EasyTierNetworkManager.shared.setEnabled(!row.enabled, id: row.id) { [weak self] error in
                self?.pendingNetworks.remove(row.id)
                self?.showError(error)
            }
        })
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "移除网络"), style: .destructive) { _ in
            self.pendingNetworks.insert(row.id); self.reload()
            EasyTierNetworkManager.shared.removeNetwork(row.id) { [weak self] error in
                self?.pendingNetworks.remove(row.id)
                self?.showError(error)
            }
        })
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "取消"), style: .cancel))
        present(alert, animated: true)
    }
    private func showError(_ message: String?) {
        reload()
        guard let message else { return }
        let show = { [weak self] in
            guard let self, self.viewIfLoaded?.window != nil else { return }
            let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "操作失败"), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "好"), style: .default))
            self.present(alert, animated: true)
        }
        // The operation can finish before the action menu has dismissed.
        if let menu = presentedViewController {
            menu.dismiss(animated: true, completion: show)
        } else { show() }
    }
}

private final class EasyTierImportViewController: UIViewController, UIDocumentPickerDelegate, UITextViewDelegate {
    private let editor = UITextView()
    private let placeholder = UILabel()
    private var importedFileName: String?
    override func viewDidLoad() {
        super.viewDidLoad()
        title = LocalizationHelper.localizedString(forKey: "导入 ET 配置")
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: LocalizationHelper.localizedString(forKey: "导入"), style: .done, target: self, action: #selector(save))
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.autocorrectionType = .no; editor.autocapitalizationType = .none
        editor.smartQuotesType = .no; editor.smartDashesType = .no
        editor.backgroundColor = .secondarySystemBackground
        editor.layer.cornerRadius = 8
        editor.accessibilityLabel = LocalizationHelper.localizedString(forKey: "ET TOML 配置")
        editor.delegate = self
        placeholder.text = LocalizationHelper.localizedString(forKey: "或将 ET 配置粘贴于此处")
        placeholder.font = editor.font
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 0
        placeholder.isUserInteractionEnabled = false
        placeholder.isAccessibilityElement = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        editor.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: editor.frameLayoutGuide.leadingAnchor, constant: 5),
            placeholder.trailingAnchor.constraint(equalTo: editor.frameLayoutGuide.trailingAnchor, constant: -5),
            placeholder.topAnchor.constraint(equalTo: editor.contentLayoutGuide.topAnchor, constant: editor.textContainerInset.top)
        ])
        let file = UIButton(type: .system)
        file.setTitle(LocalizationHelper.localizedString(forKey: "选择配置文件"), for: .normal)
        file.addTarget(self, action: #selector(openFile), for: .touchUpInside)
        let scan = UIButton(type: .system)
        scan.setTitle(LocalizationHelper.localizedString(forKey: "扫码添加"), for: .normal)
        scan.addTarget(self, action: #selector(scanCode), for: .touchUpInside)
        let importActions = UIStackView(arrangedSubviews: [file, scan])
        importActions.distribution = .fillEqually
        importActions.spacing = 14
        let stack = UIStackView(arrangedSubviews: [importActions, editor])
        stack.axis = .vertical; stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }
    @objc private func openFile() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .plainText])
        picker.delegate = self; present(picker, animated: true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            try receiveConfiguration(text, fileName: url.lastPathComponent)
        } catch { showError(error.localizedDescription) }
    }
    @objc private func scanCode() {
        editor.resignFirstResponder()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            presentScanner()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.viewIfLoaded?.window != nil else { return }
                    if allowed { self.presentScanner() }
                    else { self.showCameraPermissionError() }
                }
            }
        default:
            showCameraPermissionError()
        }
    }
    private func showCameraPermissionError() {
        let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "无法使用相机"), message: LocalizationHelper.localizedString(forKey: "请在系统设置中允许 VoidLink 使用相机，以扫描 ET 配置二维码。"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "设置"), style: .default) { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        })
        present(alert, animated: true)
    }
    private func presentScanner() {
        guard presentedViewController == nil else { return }
        let scanner = EasyTierQRScannerViewController()
        scanner.onResult = { [weak self, weak scanner] result in
            scanner?.navigationController?.dismiss(animated: true) {
                guard let self else { return }
                do {
                    // File, QR and pasted TOML all use the same native parser;
                    // its normalized text already overrides DHCP to true.
                    try self.receiveConfiguration(result.get(), fileName: nil)
                } catch { self.showError(error.localizedDescription) }
            }
        }
        present(UINavigationController(rootViewController: scanner), animated: true)
    }
    private func receiveConfiguration(_ text: String, fileName: String?) throws {
        let normalized = try normalizedDHCPText(text)
        editor.text = normalized
        importedFileName = fileName
        textViewDidChange(editor)
    }
    @objc private func save() {
        do { editor.text = try normalizedDHCPText(editor.text); textViewDidChange(editor) }
        catch { showError(error.localizedDescription); return }
        navigationItem.rightBarButtonItem?.isEnabled = false
        EasyTierNetworkManager.shared.importNetwork(toml: editor.text, fileName: importedFileName) { [weak self] error in
            self?.navigationItem.rightBarButtonItem?.isEnabled = true
            if let error { self?.showError(error) }
            else { self?.navigationController?.popViewController(animated: true) }
        }
    }
    private func normalizedDHCPText(_ text: String) throws -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EasyTierError.invalidConfiguration(LocalizationHelper.localizedString(forKey: "请选择或粘贴 ET 配置"))
        }
        return try EasyTierBridge.importConfiguration(text).toml ?? text
    }
    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
        if textView.text.isEmpty { importedFileName = nil }
    }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Normalize a complete pasted document without rewriting partial edits.
        if text.contains("\n"), text.contains("=") {
            let current = textView.text ?? ""
            let candidate = (current as NSString).replacingCharacters(in: range, with: text)
            if let normalized = try? normalizedDHCPText(candidate) {
                if range.location == 0 && range.length == (current as NSString).length { importedFileName = nil }
                textView.text = normalized
                textViewDidChange(textView)
                return false
            }
        }
        return true
    }
    private func showError(_ message: String) {
        let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "导入失败"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "好"), style: .default)); present(alert, animated: true)
    }
}

/// Camera configuration and start/stop stay off the UI thread. Results are
/// delivered once on the main thread and never persisted before normal import.
private final class EasyTierQRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onResult: ((Result<String, Error>) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.voidlink.easytier.qr-camera", qos: .userInitiated)
    private var configured = false // sessionQueue only
    private var finished = false // main thread only
    private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
    private var orientationObservers: [NSObjectProtocol] = []

    deinit {
        for observer in orientationObservers { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = LocalizationHelper.localizedString(forKey: "扫码添加")
        view.backgroundColor = .black
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        // Initial layout can finish before the capture connection exists.
        // Follow the window's interface orientation, including forced landscape.
        for (name, object) in [(AVCaptureSession.didStartRunningNotification, session as AnyObject?),
                               (PublicUtils.windowGeometryDidChangeNotification, nil)] {
            orientationObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                self?.updatePreviewOrientation()
            })
        }
        let hint = UILabel()
        hint.text = LocalizationHelper.localizedString(forKey: "将 ET 配置二维码放入取景框")
        hint.textColor = .white
        hint.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            hint.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24)
        ])
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePreviewOrientation()
    }
    private func updatePreviewOrientation() {
        guard isViewLoaded else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        preview.frame = view.bounds
        guard let scene = view.window?.windowScene,
              let connection = preview.connection, connection.isVideoOrientationSupported else { return }
        let orientation: UIInterfaceOrientation
        if #available(iOS 26.0, *) { orientation = scene.effectiveGeometry.interfaceOrientation }
        else { orientation = scene.interfaceOrientation }
        switch orientation {
        case .portrait: connection.videoOrientation = .portrait
        case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
        case .landscapeLeft: connection.videoOrientation = .landscapeLeft
        case .landscapeRight: connection.videoOrientation = .landscapeRight
        default: break
        }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        sessionQueue.async { [self] in
            do {
                if !configured { try configureCamera(); configured = true }
                if !session.isRunning { session.startRunning() }
            } catch { DispatchQueue.main.async { self.finish(.failure(error)) } }
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopCamera()
    }
    private func configureCamera() throws {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else {
            throw EasyTierError.invalidConfiguration(LocalizationHelper.localizedString(forKey: "此设备没有可用的相机"))
        }
        let input = try AVCaptureDeviceInput(device: camera)
        let output = AVCaptureMetadataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw EasyTierError.invalidConfiguration(LocalizationHelper.localizedString(forKey: "无法启动二维码扫描"))
        }
        session.addInput(input)
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else {
            throw EasyTierError.invalidConfiguration(LocalizationHelper.localizedString(forKey: "此设备不支持二维码扫描"))
        }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !finished, viewIfLoaded?.window != nil,
              let text = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue })
                .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return }
        finish(.success(text))
    }
    private func finish(_ result: Result<String, Error>) {
        guard !finished else { return }
        finished = true
        stopCamera()
        onResult?(result)
    }
    private func stopCamera() {
        sessionQueue.async { [self] in if session.isRunning { session.stopRunning() } }
    }
    @objc private func cancel() {
        finished = true
        stopCamera()
        dismiss(animated: true)
    }
}

#endif
