import Foundation

/// 只处理私有协议的请求和应答。CoreBluetooth 的流控由调用者提供。
struct Handshake {
    enum Action { case wait, write(PadCommand), complete, failed(String) }
    private struct Step {
        let name: String
        let command: PadCommand
        let address: UInt32?
        let essential: Bool
        init(_ name: String, _ command: PadCommand, address: UInt32? = nil, essential: Bool = false) {
            self.name = name
            self.command = command
            self.address = address
            self.essential = essential
        }
    }

    private static func features(_ mask: UInt8) -> [Step] {
        let config: [UInt8] = [mask, 0, 0, 0]
        var list = [
            Step("选择输入功能", PadCommand(id: 12, sub: 2, payload: config), essential: true),
            Step("启用输入功能", PadCommand(id: 12, sub: 4, payload: config), essential: true)
        ]
        if mask == 0x2f || mask == 0x37 {
            let profile: [UInt8] = [1] + Array(repeating: 255, count: 8) + [0x35, 0, 0x46, 0, 0, 0, 0, 0, 0, 0, 0]
            list.insert(Step("准备震动", PadCommand(id: 10, sub: 8, payload: profile)), at: 1)
        }
        return list
    }
    private static let light = Step("设置玩家灯", .led)
    private static func factoryStep(_ address: UInt32) -> Step {
        let name = (address < 0x130c0 ? "左" : "右") + "摇杆校准"
        // 地址来自下方两个固定的工厂块或各自的 +0x28 子记录。
        return Step(name, PadCommand.factoryRead(address)!, address: address)
    }
    private var steps = [
        Step("请求设备状态", PadCommand(id: 7, sub: 1, payload: [])),
        Handshake.factoryStep(0x13080),
        Handshake.factoryStep(0x130c0)
    ] + Handshake.features(0x2f) + [Handshake.light]
    init(cached: (StickCalibration, StickCalibration)? = nil, maxWrite: Int = 42, model: PadKind = .pro) {
        if model != .pro {
            mask = 0x37
            steps = [steps[0], Self.factoryStep(0x13080)] + Self.features(mask) + [Self.light]
        }
        if let cached {
            left = cached.0
            right = cached.1
            steps.removeAll { $0.address != nil }
            events.append("复用本次运行中同一手柄的工厂校准")
        }
        steps.removeAll { $0.command.frame.count > maxWrite && !$0.essential }
    }
    private var waitingUntil: Double?
    private var nextWrite = 0.0
    private var writes = 0
    private(set) var mask: UInt8 = 0x2f
    private var failure: String?
    private(set) var left: StickCalibration?
    private(set) var right: StickCalibration?
    private(set) var events = [String]()

    mutating func poll(at now: Double, writable: Bool) -> Action {
        if let failure { return .failed(failure) }
        guard let current = steps.first else { return .complete }
        if let timeout = waitingUntil {
            if now >= timeout { advance(at: now, error: "应答超时") }
            return .wait
        }
        guard now >= nextWrite, writable else { return .wait }
        writes += 1
        waitingUntil = now + (current.essential ? 1.5 : (current.address == nil ? 0.45 : 0.85))
        return .write(current.command)
    }

    mutating func receive(_ reply: Data, at now: Double) {
        guard waitingUntil != nil, let current = steps.first, current.command.matches(reply) else { return }
        let status = reply[reply.startIndex + 1]
        guard status == 1 else {
            advance(at: now, error: String(format: "状态 0x%02X", status))
            return
        }
        if let address = current.address {
            guard let cal = StickCalibration.decode(reply, address: address) else {
                advance(at: now, error: "未取得有效校准")
                return
            }
            if address < 0x130c0 { left = cal } else { right = cal }
        }
        advance(at: now, error: nil)
    }

    private mutating func advance(at now: Double, error: String?) {
        guard let step = steps.first else { return }
        waitingUntil = nil
        nextWrite = now + 0.025
        events.append(step.name + " · " + (error ?? "成功"))
        if error != nil, let address = step.address, step.command.payload.first == 0x40 {
            events.append("改为读取 9 字节校准记录")
            steps[0] = Self.factoryStep(address + 0x28)
        } else if error != nil && step.essential {
            if writes < 2 {
                nextWrite = now + 0.16
                events.append("重试" + step.name)
                return
            }
            if mask != 3 {
                mask = mask == 0x2f ? 0x2b : (mask == 0x37 ? 0x33 : 3)
                events.append(mask == 3 ? "改用基础按键与摇杆掩码 03" : "体感不可用，回退基础输入")
                steps = Self.features(mask) + [Self.light]
            } else {
                failure = step.name + "失败，请长按 SYNC 后重试"
            }
        } else {
            steps.removeFirst()
        }
        writes = 0
    }
}

/// 统计通过校验的报告，独立于屏幕重绘频率。
struct RateMeter {
    private(set) var total = 0
    private(set) var rate = 0.0
    private(set) var first: Double?
    private(set) var latest: Double?
    private var windowStart = 0.0
    private var baseline = 0

    mutating func record(at now: Double) {
        total += 1
        latest = now
        if first == nil {
            first = now
            windowStart = now
            baseline = total
        }
        if now - windowStart >= 1 {
            rate = Double(total - baseline) / (now - windowStart)
            windowStart = now
            baseline = total
        }
    }
}
