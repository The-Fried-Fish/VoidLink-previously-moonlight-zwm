import Foundation
import CoreBluetooth
import Combine

enum GATT {
    static func backup(_ model: PadKind) -> CBUUID {
        switch model {
        case .left: return CBUUID(string: "CC1BBBB5-7354-4D32-A716-A81CB241A32A")
        case .right: return CBUUID(string: "D5A9E01E-2FFC-4CCA-B20C-8B67142BF442")
        case .pro: return report09
        }
    }
    static func motorID(_ model: PadKind) -> CBUUID {
        switch model {
        case .left: return CBUUID(string: "289326CB-A471-485D-A8F4-240C14F18241")
        case .right: return CBUUID(string: "FA19B0FB-CD1F-46A7-84A1-BBB09E00C149")
        case .pro: return proMotor
        }
    }
    static let all = [report05, command, reply] + PadKind.allCases.flatMap { [backup($0),motorID($0)] }
    static let service = CBUUID(string: "AB7DE9BE-89FE-49AD-828F-118F09DF7FD0")
    static let report05 = CBUUID(string: "AB7DE9BE-89FE-49AD-828F-118F09DF7FD2")
    static let report09 = CBUUID(string: "7492866C-EC3E-4619-8258-32755FFCC0F8")
    static let proMotor = CBUUID(string: "CC483F51-9258-427D-A939-630C31F72B05")
    static let command = CBUUID(string: "649D4AC9-8EB7-4E6C-AF44-1EA54FE5F005")
    static let reply = CBUUID(string: "C765A961-D9D8-4D36-A20A-5315B111836A")
}

enum LinkStage: String {
    case idle = "未连接", permission = "检查蓝牙", scanning = "搜索中"
    case connecting = "连接中", discovering = "识别服务", replies = "订阅应答"
    case setup = "初始化", switching = "切换通道", waiting = "等待输入", live = "已连接"
    case denied = "蓝牙未授权", error = "连接提示"

    var isBusy: Bool {
        switch self {
        case .permission, .connecting, .discovering, .replies, .setup, .switching, .waiting: return true
        default: return false
        }
    }
}


final class LabSession: NSObject, CBPeripheralDelegate, Identifiable {
    var onInput: ((UUID?) -> Void)?
    var keepAlive = true
    var motionInfo = "等待主机请求"
    let id: UUID
    let model: PadKind
    let device: CBPeripheral
    private weak var central: CBCentralManager?
    private var active: CBPeripheral?
    private(set) var stage: LinkStage = .idle
    private(set) var message = ""
    private(set) var signal: Int?
    private(set) var history = [String]()
    private(set) var sample: PadSample?
    private(set) var test = ButtonCheck()
    private(set) var kind = ReportKind.standard
    private(set) var handshake = Handshake()
    private(set) var meter = RateMeter()
    private(set) var invalid = 0
    private(set) var keepCount = 0
    private(set) var elapsed = 0
    private(set) var stale = false
    private(set) var hasPlayed = false
    private var loggedSteps = 0
    private var checkModel = false
    private let origin = ProcessInfo.processInfo.systemUptime
    var suffix: String { String(id.uuidString.suffix(4)) }
    var channelName: String { kind == .standard ? "05" : model.backup }
    var live: Bool { stage == .live && !stale && sample != nil }
    var frame: JoyFrame {
        guard live, let sample else { return JoyFrame() }
        let l = (handshake.left ?? .fallback).normalize(sample.left)
        let rcal = model == .right ? handshake.left : handshake.right
        let r = (rcal ?? .fallback).normalize(sample.right)
        return JoyFrame(keys: sample.buttons,
                        left: model == .right ? .zero : SIMD2(l.x,l.y),
                        right: model == .left ? .zero : SIMD2(r.x,r.y))
    }
    init(_ candidate: Candidate, manager: CBCentralManager) {
        model = candidate.model
        device = candidate.device
        id = candidate.id
        central = manager
        checkModel = !candidate.confirmed
        signal = candidate.rssi
        super.init()
    }
    func stop() { close("已断开", as: .idle) }
    func resetCheck() { test.reset() }
    private var command: CBCharacteristic?
    private var reply: CBCharacteristic?
    private var standard: CBCharacteristic?
    private var compact: CBCharacteristic?
    private var input: CBCharacteristic? { kind == .standard ? standard : compact }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var deadline = 0.0
    private var lastWrite = 0.0
    private var nextRSSI = 0.0
    private var publishedCount = 0
    private var retries = RetryPlan()
    private var retryID = UUID()
    private var connectStart = 0.0
    private var cachedCalibration: (UUID, StickCalibration, StickCalibration)?
    private(set) var connectionMS: Int?
    private var motor: CBCharacteristic?
    private var plan = MotorPlan()
    private var motorLoop: Timer?
    private var motorUntil = 0.0
    private(set) var motorText = "等待连接"
    private(set) var calibrationText = "将手柄平放后校准"
    private var bias = SIMD3<Float>.zero
    private var sampler: MotionZero?
    private(set) var motion: PadMotion?
    var motorReady: Bool { live && motor != nil }
    func zeroGyro() {
        guard motion != nil else { return }
        sampler = MotionZero()
        calibrationText = "请保持静止"
    }

    private func sense(_ data: Data) {
        guard kind == .standard, (handshake.mask & 4) != 0,
              var sample = PadMotion.decode(data, kind: kind) else {
            motion = nil
            return
        }
        if sampler != nil {
            if let value = sampler?.add(sample) {
                bias = value
                sampler = nil
                calibrationText = "已完成静止校准"
            } else {
                calibrationText = "请保持静止 · \(sampler?.count ?? 0)/60"
            }
        }
        sample.gyro -= bias
        motion = sample
    }

    func pulse(_ low: Bool, _ high: Bool) {
        drive((low || (model != .pro && high)) ? 44000 : 0, high ? 44000 : 0, duration: 0.38)
    }

    func drive(_ low: UInt16, _ high: UInt16, duration: Double) {
        guard motorReady else { return }
        let t = now
        motorUntil = low == 0 && high == 0 ? t : t + duration
        plan.set(low: low, high: high, at: t, duration: duration)
        if motorLoop == nil {
            let loop = Timer(timeInterval: 0.021, repeats: true) { [weak self] _ in self?.flushMotor() }
            motorLoop = loop
            RunLoop.main.add(loop, forMode: .common)
        }
        flushMotor()
    }

    private func flushMotor() {
        guard let active, let motor, active.state == .connected else { return }
        let t = now
        guard let raw = plan.poll(at: t, writable: active.canSendWriteWithoutResponse) else {
            if t >= motorUntil && active.canSendWriteWithoutResponse {
                motorLoop?.invalidate()
                motorLoop = nil
            }
            return
        }
        guard let packet = MotorPlan.transport(raw, model:model,
            limit:active.maximumWriteValueLength(for:.withoutResponse)) else { return }
        active.writeValue(packet, for: motor, type: .withoutResponse)
        motorText = t >= motorUntil ? "已发送停止指令" : "已发送震动指令"
        lastWrite = t
    }

    private func resetFeedback() {
        motorLoop?.invalidate()
        motorLoop = nil
        plan = MotorPlan()
        motor = nil
        motion = nil
        motorText = "等待连接"
        calibrationText = "将手柄平放后校准"
        bias = .zero
        sampler = nil
    }
    private func log(_ text: String) {
        if history.count >= 90 { history.removeFirst() }
        history.append(String(format: "%6.1f  ", now - origin) + text)
    }
    private func change(_ value: LinkStage, _ note: String, timeout: Double = 0) {
        stage = value
        message = note
        deadline = timeout > 0 ? now + timeout : 0
        log(value.rawValue + " · " + note)
    }
    private func clearTransport() {
        resetFeedback()
        connectionMS = nil
        command = nil
        reply = nil
        standard = nil
        compact = nil
        sample = nil
        kind = .standard
        handshake = Handshake()
        test = ButtonCheck()
        meter = RateMeter()
        lastWrite = 0
        nextRSSI = 0
        loggedSteps = 0
        invalid = 0
        keepCount = 0
        publishedCount = 0
        elapsed = 0
        stale = false
    }
    private func close(_ reason: String, as goal: LinkStage = .error) {
        retryID = UUID()
        if motorLoop != nil { pulse(false, false) }
        resetFeedback()
        active?.delegate = nil
        if let active, active.state != .disconnected, central?.state == .poweredOn {
            central?.cancelPeripheralConnection(active)
        }
        // 使前一轮扫描或连接的延迟回调失效。
        central = nil
        active = nil
        test.interrupt()
        command = nil
        reply = nil
        standard = nil
        compact = nil
        sample = nil
        stale = false
        signal = nil
        change(goal, reason)
    }
    func begin() {
        guard let central, central.state == .poweredOn else { return }
        clearTransport()
        retries = RetryPlan()
        connectStart = now
        active = device
        device.delegate = self
        change(.connecting, "保持手柄靠近 iPad，等待连接", timeout: 12)
        if device.state == .connected { connected(device) }
        else { central.connect(device) }
    }
    func connected(_ peripheral: CBPeripheral) {
        guard peripheral === active, stage == .connecting else { return }
        change(.discovering, "正在查找手柄服务", timeout: 6)
        peripheral.discoverServices([GATT.service])
    }
    func lost(_ manager: CBCentralManager, _ device: CBPeripheral, _ error: Error?) {
        guard manager === central, device === active, device.state == .disconnected else { return }
        let code = error.map { " · \($0._domain) \($0._code)" } ?? ""
        log(stage.rawValue + "期间断开" + code)
        if manager.state == .poweredOn && (stage == .live || stage.isBusy),
           let delay = retries.nextDelay(at: now, wasLive: stage == .live) {
            let token = UUID()
            retryID = token
            connectStart = now
            clearTransport()
            change(.connecting, "连接中断，正在自动重连。必要时长按 SYNC。", timeout: 10)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.retryID == token, self.active === device,
                      self.central === manager, self.stage == .connecting,
                      manager.state == .poweredOn else { return }
                manager.connect(device)
            }
        } else {
            close("手柄连接已断开，请长按 SYNC 后重连。" + code)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === active, stage == .discovering else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == GATT.service }) else {
            close("没有找到 Switch 2 手柄服务，请确认型号后重试。")
            return
        }
        change(.discovering, "正在检查输入和命令通道", timeout: 6)
        peripheral.discoverCharacteristics(GATT.all, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === active, stage == .discovering, service.uuid == GATT.service else { return }
        func channel(_ id: CBUUID, _ property: CBCharacteristicProperties) -> CBCharacteristic? {
            service.characteristics?.first(where: { $0.uuid == id && $0.properties.contains(property) })
        }
        standard = channel(GATT.report05, .notify)
        compact = channel(GATT.backup(model), .notify)
        let proof = PadKind.allCases.filter {
            channel(GATT.backup($0), .notify) != nil || channel(GATT.motorID($0), .writeWithoutResponse) != nil
        }
        if proof.contains(where: { $0 != model }) || (checkModel && !proof.contains(model)) {
            close("专属通道与广播型号不符，已停止连接。")
            return
        }
        command = channel(GATT.command, .writeWithoutResponse)
        let mtu = peripheral.maximumWriteValueLength(for: .withoutResponse)
        motor = mtu >= (model == .pro ? 33 : 17) ? channel(GATT.motorID(model), .writeWithoutResponse) : nil
        motorText = motor == nil ? "无可用震动通道" : "震动通道就绪"
        let cached = cachedCalibration.flatMap { $0.0 == peripheral.identifier ? ($0.1, $0.2) : nil }
        handshake = Handshake(cached: cached, maxWrite: mtu, model: model)
        reply = channel(GATT.reply, .notify)
        guard error == nil, let reply, command != nil, standard != nil || compact != nil,
              peripheral.maximumWriteValueLength(for: .withoutResponse) >= 16 else {
            close("手柄服务缺少必要的通信通道，请重新搜索。")
            return
        }
        change(.replies, "正在订阅命令应答", timeout: 5)
        peripheral.setNotifyValue(true, for: reply)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === active else { return }
        if characteristic === reply {
            guard error == nil, characteristic.isNotifying else { close("命令应答通道不可用，请重试。"); return }
            guard stage == .replies else { return }
            change(.setup, "正在读取摇杆校准并启用按键", timeout: 18)
            runHandshake()
        } else if characteristic === standard && stage == .switching {
            subscribe(.compact)
        } else if characteristic === input && (stage == .waiting || stage == .live) {
            if error != nil || !characteristic.isNotifying { switchInput("无法订阅输入") }
            else { log("输入通道 " + channelName + " 已订阅") }
        }
    }

    private func runHandshake() {
        guard stage == .setup, let active, let command else { return }
        let t = now
        let action = handshake.poll(at: t, writable: active.canSendWriteWithoutResponse)
        for entry in handshake.events.dropFirst(loggedSteps) { log(entry) }
        loggedSteps = handshake.events.count
        switch action {
        case .wait: break
        case .failed(let error): close(error)
        case .complete: subscribe(standard != nil ? .standard : .compact)
        case .write(let step):
            lastWrite = t
            active.writeValue(step.frame, for: command, type: .withoutResponse)
        }
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral === active {
            runHandshake()
            if motorLoop != nil { flushMotor() }
        }
    }
    private func subscribe(_ report: ReportKind) {
        kind = report
        guard let active, let input else { close("没有可用的输入通道。"); return }
        change(.waiting, "正在等待首份有效输入 · " + channelName, timeout: 4)
        active.setNotifyValue(true, for: input)
    }
    private func switchInput(_ reason: String) {
        if motorLoop != nil { pulse(false, false) }
        motion = nil
        sampler = nil
        guard kind == .standard, let standard, compact != nil else {
            close(reason + "。请长按 SYNC 并重新连接。")
            return
        }
        change(.switching, reason + "，正在切换到备用通道 " + model.backup, timeout: 2)
        sample = nil
        test.interrupt()
        stale = false
        if standard.isNotifying { active?.setNotifyValue(false, for: standard) }
        else { subscribe(.compact) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === active else { return }
        if characteristic === reply {
            if stage == .setup, error == nil, let bytes = characteristic.value {
                handshake.receive(bytes, at: now)
                runHandshake()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.026) { [weak self] in
                    guard self?.active === peripheral, self?.reply === characteristic else { return }
                    self?.runHandshake()
                }
            }
            return
        }
        guard characteristic === input, stage == .waiting || stage == .live else { return }
        guard error == nil, let bytes = characteristic.value, let pad = PadSample.decode(bytes, kind: kind, model: model) else {
            invalid += 1
            if invalid <= 3 { log("已忽略异常输入 · \(characteristic.value?.count ?? 0) B") }
            return
        }
        let t = now
        meter.record(at: t)
        test.update(pad.buttons)
        sample = pad
        stale = false
        sense(bytes)
        retries.healthy(at: t)
        if stage == .waiting {
            let id = peripheral.identifier
            if connectionMS == nil { connectionMS = Int((t - connectStart) * 1000) }
            if let l = handshake.left, let r = (model == .pro ? handshake.right : handshake.left) { cachedCalibration = (id,l,r) }
            log("首帧 \(connectionMS ?? 0) ms · \(motorText) · 掩码 \(String(handshake.mask, radix: 16))")

            hasPlayed = true
            change(.live, "输入通道 \(channelName) 工作正常")
        }
        onInput?(id)
    }
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === active, stage == .live else { return }
        if error == nil, RSSI.intValue != 127 { signal = RSSI.intValue }
    }
    func tick() {
        guard active != nil else { return }
        let t = now
        if deadline > 0 && t >= deadline {
            switch stage {
            case .switching: subscribe(.compact)
            case .waiting: switchInput("未收到有效输入")
            default: close(stage.rawValue + "超时。请长按 SYNC 并重新搜索。")
            }
            return
        }
        if stage == .setup { runHandshake() }
        guard stage == .live, let active, let command, let last = meter.latest else { return }
        if t - last >= 4 { switchInput("输入中断"); return }
        let delayed = t - last > 0.35
        if let first = meter.first { elapsed = Int(t - first) }
        if publishedCount != meter.total || delayed != stale {
            if delayed && !stale {
                test.interrupt()
                if motorLoop != nil { pulse(false, false) }
                motion = nil
                sampler = nil
            }
            stale = delayed
                publishedCount = meter.total

        }
        if t >= nextRSSI {
            nextRSSI = t + 3.5
            active.readRSSI()
        }
        if keepAlive, t - lastWrite >= 3, active.canSendWriteWithoutResponse {
            active.writeValue(PadCommand.led.frame, for: command, type: .withoutResponse)
            keepCount += 1
            lastWrite = t
        }
    }
}
