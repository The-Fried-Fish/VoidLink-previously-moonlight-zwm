import Foundation
import Combine
import CoreBluetooth

struct Candidate: Identifiable {
    let device: CBPeripheral
    let model: PadKind
    let rssi: Int?
    let confirmed: Bool
    let seen: Double
    var id: UUID { device.identifier }
    var suffix: String { String(id.uuidString.suffix(4)) }
}

// One radio and one main queue. Every peripheral owns a separate session.
final class PadHub: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var scanning = false
    @Published private(set) var note = "按住每只手柄的 SYNC 键，直到指示灯来回闪动。"
    @Published private(set) var sessions = [LabSession]()
    @Published private(set) var nearby = [Candidate]()
    var onInput: ((UUID?) -> Void)?
    @Published var joined = UserDefaults.standard.object(forKey:"proLinkJoined") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(joined, forKey:"proLinkJoined")
            onInput?(nil)
        }
    }
    private var manager: CBCentralManager?
    private var pending = false
    private var resumeGroup = false
    @Published var keepAlive = UserDefaults.standard.object(forKey:"keepAlive") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepAlive,forKey:"keepAlive")
            for session in sessions { session.keepAlive = keepAlive }
        }
    }
    @Published private(set) var saved: [[String:String]] = {
        let defaults = UserDefaults.standard
        if let group = defaults.array(forKey:"proLinkGroup") as? [[String:String]] { return group }
        if let id = defaults.string(forKey:"lastPad") { return [["id":id,"kind":PadKind.pro.rawValue]] }
        return []
    }()
    func forget() {
        saved = []
        UserDefaults.standard.removeObject(forKey:"proLinkGroup")
        UserDefaults.standard.removeObject(forKey:"lastPad")
    }
    private func saveGroup() {
        let group = sessions.filter { $0.hasPlayed && $0.stage != .error }.map {
            ["id":$0.id.uuidString,"kind":$0.model.rawValue]
        }
        guard !group.isEmpty && saved != group else { return }
        saved = group
        UserDefaults.standard.set(group,forKey:"proLinkGroup")
    }
    private var end = 0.0
    private var lastTick = 0.0
    private var closing = Set<UUID>()
    private var timer: Timer?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private(set) var hits = 0
    private(set) var nintendo = 0
    private(set) var unmatched = [String:Int]()
    var remaining: Int { max(0, Int(ceil(end-now))) }
    var liveCount: Int { sessions.filter(\.live).count }
    var players: [PlayerPad] {
        let pads = sessions.filter { $0.stage == .live || ($0.hasPlayed && $0.stage.isBusy) }
            .map { PhysicalPad(id:$0.id, kind:$0.model, frame:$0.frame) }
        return JoyRouting.players(pads, joined: joined)
    }
    var choices: [Candidate] {
        nearby.filter { item in !sessions.contains(where:{ $0.id == item.id }) && !closing.contains(item.id) }
    }

    func scan(resume:Bool = false) {
        resumeGroup = resume
        pending = true
        if let manager { centralManagerDidUpdateState(manager) }
        else {
            note = "正在检查蓝牙权限…"
            manager = CBCentralManager(delegate:self, queue:.main,
                                        options:[CBCentralManagerOptionShowPowerAlertKey:false])
        }
    }
    func endScan() {
        pending = false
        resumeGroup = false
        manager?.stopScan()
        scanning = false
        note = "已停止搜索。可以随时继续添加手柄。"
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        if central.state == .unknown { return }
        guard central.state == .poweredOn else {
            background()
            closing.removeAll()
            note = central.state == .unauthorized ? "请在系统设置中允许 VoidLink Pro 使用蓝牙。" : "蓝牙不可用，请开启蓝牙后重新搜索。"
            return
        }
        guard pending else { return }
        pending = false
        if resumeGroup {
            resumeGroup = false
            let known = central.retrieveConnectedPeripherals(withServices:[GATT.service])
            for record in saved {
                guard let uuid = record["id"], let id = UUID(uuidString:uuid),
                      let key = record["kind"], let model = PadKind(rawValue:key),
                      let device = known.first(where:{ $0.identifier == id }) ??
                          central.retrievePeripherals(withIdentifiers:[id]).first else { continue }
                connect(Candidate(device:device,model:model,rssi:nil,confirmed:true,seen:now))
            }
        }
        hits = 0
        nintendo = 0
        unmatched.removeAll()
        nearby.removeAll()
        end = now + 45
        scanning = true
        note = "搜索中，连接第一只后可继续添加其他手柄。"
        central.scanForPeripherals(withServices:nil, options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
        watch()
    }

    func centralManager(_ central:CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData ad:[String:Any], rssi RSSI:NSNumber) {
        guard central === manager, scanning else { return }
        hits += 1
        let bytes = ad[CBAdvertisementDataManufacturerDataKey] as? Data
        let vendor = bytes?.starts(with:[0x53,0x05]) == true
        if vendor { nintendo += 1 }
        guard (ad[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue != false,
              !sessions.contains(where: { $0.id == peripheral.identifier }) else { return }
        let ids = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let hint = PadKind.allCases.first { ids.contains(GATT.backup($0)) || ids.contains(GATT.motorID($0)) }
        let name = ad[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        guard let kind = PadKind.match(bytes, name:name, hint:hint) else {
            if vendor, let bytes {
                // Only the first nine bytes. Exclude the host address and device names.
                let header = bytes.prefix(9).map { String(format:"%02X",$0) }.joined(separator:" ")
                if unmatched.count < 20 || unmatched[header] != nil { unmatched[header, default:0] += 1 }
            }
            return
        }
        let item = Candidate(device:peripheral,model:kind,rssi:RSSI.intValue == 127 ? nil : RSSI.intValue,
                             confirmed:(bytes?.count ?? 0) >= 9,seen:now)
        if let i = nearby.firstIndex(where: { $0.id == item.id }) {
            guard !nearby[i].confirmed || item.confirmed else { return }
            if item.seen - nearby[i].seen >= 0.5 || item.confirmed != nearby[i].confirmed { nearby[i] = item }
        } else {
            nearby.append(item)
        }
    }

    func connect(_ item: Candidate) {
        guard let manager, manager.state == .poweredOn,
              !closing.contains(item.id), !sessions.contains(where:{ $0.id == item.id }) else { return }
        let session = LabSession(item, manager:manager)
        session.keepAlive = keepAlive
        var first = true
        session.onInput = { [weak self] id in
            if first {
                first = false
                self?.saveGroup()
            }
            self?.onInput?(id)
        }
        sessions.append(session)
        nearby.removeAll { $0.id == item.id }
        session.begin()
        watch()
    }
    func remove(_ session: LabSession) {
        let device = session.device
        guard sessions.contains(where: { $0 === session }) else { return }
        if device.state != .disconnected && manager?.state == .poweredOn { closing.insert(session.id) }
        session.onInput = nil
        session.stop()
        sessions.removeAll { $0 === session }
        if device.state == .disconnected { closing.remove(session.id) }
        if onInput != nil { saveGroup() }
        onInput?(nil)
    }
    func background() {
        endScan()
        let callback = onInput
        onInput = nil
        for link in sessions { remove(link) }
        onInput = callback
        callback?(nil)
        nearby.removeAll()
        timer?.invalidate()
        timer = nil
        note = "已断开连接。轻点搜索重新连接。"
    }

    func centralManager(_ central:CBCentralManager, didConnect device:CBPeripheral) {
        guard central === manager else { return }
        guard let link = sessions.first(where: { $0.device === device && $0.stage != .error }) else {
            central.cancelPeripheralConnection(device)
            return
        }
        link.connected(device)
    }
    func centralManager(_ central:CBCentralManager, didFailToConnect device:CBPeripheral, error:Error?) {
        lost(central,device,error)
    }
    func centralManager(_ central:CBCentralManager, didDisconnectPeripheral device:CBPeripheral, error:Error?) {
        lost(central,device,error)
    }
    private func lost(_ central:CBCentralManager,_ device:CBPeripheral,_ error:Error?) {
        guard central === manager else { return }
        closing.remove(device.identifier)
        sessions.first { $0.device === device }?.lost(central,device,error)
        onInput?(nil)
        objectWillChange.send()
    }
    private func watch() {
        guard timer == nil else { return }
        let clock = Timer(timeInterval:1/30.0, repeats:true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(clock,forMode:.common)
        timer = clock
    }
    private func tick() {
        for session in sessions { session.tick() }
        if !sessions.isEmpty { onInput?(nil) }
        if scanning && now >= end { endScan() }
        if now - lastTick >= 0.5 {
            lastTick = now
            if scanning {
                let time = now
                nearby.removeAll { time - $0.seen > 10 }
            }
        } else if sessions.isEmpty && scanning { return }
        if !scanning && sessions.isEmpty && closing.isEmpty { timer?.invalidate(); timer = nil }
        objectWillChange.send()
    }

    var diagnostics: String {
        var lines = ["VoidLink Pro 1.2 · 广播 \(hits) · Nintendo \(nintendo)",
                     "合并 \(joined) · 实体 \(liveCount) · 输出 \(players.count)"]
        for (prefix,total) in unmatched.sorted(by: { $0.key < $1.key }) {
            lines.append("未识别 \(prefix) × \(total)")
        }
        for s in sessions {
            lines.append("\n\(s.model.name) #\(s.suffix) · \(s.stage.rawValue) · \(s.channelName) · \(s.meter.total) 帧 · 异常 \(s.invalid)")
            lines.append(contentsOf:s.history.suffix(14))
        }
        return lines.joined(separator:"\n")
    }
}
