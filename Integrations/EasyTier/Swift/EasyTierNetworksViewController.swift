#if canImport(UIKit) && !os(tvOS)
import UIKit
import UniformTypeIdentifiers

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
        title = "ET网络"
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
        guard !rows.isEmpty else { cell.textLabel?.text = "导入 ET 配置"; cell.accessoryType = .disclosureIndicator; return cell }
        let row = rows[indexPath.row]
        cell.textLabel?.text = row.name
        cell.detailTextLabel?.text = row.status
        cell.accessoryType = row.enabled ? .checkmark : .none
        if pendingNetworks.contains(row.id) {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
            cell.detailTextLabel?.text = "正在保存…"
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !rows.isEmpty else { add(); return }
        let row = rows[indexPath.row]
        guard pendingNetworks.isEmpty else { return }
        let alert = UIAlertController(title: row.name, message: row.status, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: row.enabled ? "停用网络" : "使用此配置", style: .default) { _ in
            self.pendingNetworks.insert(row.id); self.reload()
            EasyTierNetworkManager.shared.setEnabled(!row.enabled, id: row.id) { [weak self] error in
                self?.pendingNetworks.remove(row.id)
                self?.showError(error)
            }
        })
        alert.addAction(UIAlertAction(title: "移除网络", style: .destructive) { _ in
            self.pendingNetworks.insert(row.id); self.reload()
            EasyTierNetworkManager.shared.removeNetwork(row.id) { [weak self] error in
                self?.pendingNetworks.remove(row.id)
                self?.showError(error)
            }
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }
    private func showError(_ message: String?) {
        reload()
        guard let message else { return }
        let show = { [weak self] in
            guard let self, self.viewIfLoaded?.window != nil else { return }
            let alert = UIAlertController(title: "操作失败", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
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
        title = "导入 ET 配置"
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "导入", style: .done, target: self, action: #selector(save))
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.autocorrectionType = .no; editor.autocapitalizationType = .none
        editor.smartQuotesType = .no; editor.smartDashesType = .no
        editor.backgroundColor = .secondarySystemBackground
        editor.layer.cornerRadius = 8
        editor.accessibilityLabel = "ET TOML 配置"
        editor.delegate = self
        placeholder.text = "或将 ET 配置粘贴于此处"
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
        file.setTitle("选择配置文件", for: .normal)
        file.addTarget(self, action: #selector(openFile), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [file, editor])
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
            editor.text = try normalizedDHCPText(text)
            importedFileName = url.lastPathComponent
            textViewDidChange(editor)
        } catch { showError(error.localizedDescription) }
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
            throw EasyTierError.invalidConfiguration("请选择或粘贴 ET 配置")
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
        let alert = UIAlertController(title: "导入失败", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default)); present(alert, animated: true)
    }
}
#endif
