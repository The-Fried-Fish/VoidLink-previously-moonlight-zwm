import Foundation

// 这里只处理 BLE 字节序列。CoreBluetooth 的 Data 切片可能不从下标 0 开始。
// 各解码入口先检查长度，再按相对偏移读取。避免对未对齐的地址做整数加载。
private extension Data {
    func proByte(_ offset: Int) -> UInt8 {
        self[startIndex + offset]
    }

    func proLE16(_ offset: Int) -> Int {
        Int(proByte(offset)) | (Int(proByte(offset + 1)) << 8)
    }

    func proLE32(_ offset: Int) -> UInt32 {
        UInt32(proLE16(offset)) | (UInt32(proLE16(offset + 2)) << 16)
    }

    func proStick(_ offset: Int) -> Stick {
        let middle = Int(proByte(offset + 1))
        return Stick(x: Int(proByte(offset)) | ((middle & 15) << 8),
                     y: (middle >> 4) | (Int(proByte(offset + 2)) << 4))
    }
}

enum ProButton: String, CaseIterable, Hashable {
    case a, b, x, y, up, down, left, right, l, r, zl, zr
    case minus, plus, ls, rs, home, capture, c, gl, gr, sl, sr

    var label: String {
        switch self {
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .minus: return "−"
        case .plus: return "+"
        case .ls: return "L3"
        case .rs: return "R3"
        case .capture: return "截图"
        default: return rawValue.uppercased()
        }
    }
}

struct Stick: Equatable {
    let x: Int
    let y: Int
}

struct StickCalibration {
    private let center: Stick
    private let above: Stick
    private let below: Stick

    // 读不到校准时使用标称值，避免把连接瞬间已推偏的摇杆当成中心。
    static let fallback = StickCalibration(center: Stick(x: 2048, y: 2048),
                                           above: Stick(x: 1536, y: 1536),
                                           below: Stick(x: 1536, y: 1536))

    // 支持两种读法。0x13080 / 0x130C0 工厂块内偏移 0x28 即为九字节摇杆记录。
    // https://github.com/ndeadly/switch2_controller_research/blob/master/commands.md#subcommand-0x04---memory-read
    // https://github.com/wcc526/S2Arm/blob/main/runtime/ns2pro/NS2Transport.m#L557-L577
    static func decode(_ reply: Data, address: UInt32) -> StickCalibration? {
        guard let request = PadCommand.factoryRead(address),
              reply.count >= 16 + Int(request.payload[0]), reply.proByte(1) == 0x01,
              request.matches(reply), reply.proByte(8) == request.payload[0] else {
            return nil
        }
        // 8 是读取长度，9...11 保留，12...15 是小端地址，16 才是数据。
        let offset = 16 + (request.payload[0] == 0x40 ? 0x28 : 0)
        let center = reply.proStick(offset)
        let above = reply.proStick(offset + 3)
        let below = reply.proStick(offset + 6)
        func valid(_ zero: Int, _ positive: Int, _ negative: Int) -> Bool {
            positive > 0 && negative > 0 && zero + positive <= 4095 && zero >= negative
        }
        guard valid(center.x, above.x, below.x), valid(center.y, above.y, below.y) else {
            return nil
        }
        return StickCalibration(center: center, above: above, below: below)
    }

    func normalize(_ raw: Stick) -> (x: Double, y: Double) {
        // 两个量程均是相对中心的距离。中心 8% 设为死区，剩余部分线性缩放。
        func axis(_ value: Int, _ zero: Int, _ positive: Int, _ negative: Int) -> Double {
            let delta = Double(value) - Double(zero)
            let fraction = delta / Double(delta >= 0 ? positive : negative)
            let scaled = min(1.0, max(0.0, (abs(fraction) - 0.08) / 0.92))
            return fraction < 0 ? -scaled : scaled
        }
        return (axis(raw.x, center.x, above.x, below.x),
                axis(raw.y, center.y, above.y, below.y))
    }
}

enum ReportKind: String {
    case standard = "05", compact = "09"

    // 每组八位从低位到高位排列。05 的 4/5 是 Joy-Con 侧键，6/7 才是 R/ZR。
    // https://github.com/ndeadly/switch2_controller_research/blob/master/hid_reports.md
    fileprivate static let standardBits: [ProButton?] = [
        .y, .x, .b, .a, nil, nil, .r, .zr,
        .minus, .plus, .rs, .ls, .home, .capture, .c, nil,
        .down, .up, .right, .left, nil, nil, .l, .zl,
        .gr, .gl
    ]
    fileprivate static let compactBits: [ProButton?] = [
        .b, .a, .y, .x, .r, .zr, .plus, .rs,
        .down, .right, .left, .up, .l, .zl, .minus, .ls,
        .home, .capture, .gr, .gl, .c
    ]
}

struct PadSample {
    let buttons: Set<ProButton>
    let left: Stick
    let right: Stick
    let voltageMV: Int?
    let batteryLevel: Int?
    let counter: UInt32

    static func decode(_ data: Data, kind: ReportKind, model: PadKind = .pro) -> PadSample? {
        guard (63...80).contains(data.count) else { return nil }
        // BLE 通知无报告 ID。首字节即使碰巧是 05 或 09 也属于计数器。
        let counter: UInt32
        let bits: UInt32
        let layout: [ProButton?]
        let stickOffset: Int
        let voltage: Int?
        let level: Int?
        switch kind {
        case .standard:
            counter = data.proLE32(0)
            bits = data.proLE32(4)
            var table = ReportKind.standardBits
            if model != .pro {
                let base = model == .left ? 16 : 0
                table[base+4] = .sr
                table[base+5] = .sl
            }
            layout = table
            stickOffset = 10
            let mv = data.proLE16(31)
            voltage = mv == 0 || mv == 0xFFFF ? nil : mv
            level = nil
        case .compact:
            counter = UInt32(data.proByte(0))
            bits = UInt32(data.proLE16(2)) | (UInt32(data.proByte(4)) << 16)
            switch model {
            case .pro: layout = ReportKind.compactBits
            case .left: layout = [.down,.right,.left,.up,.l,.zl,.minus,.ls,.capture,nil,nil,nil,nil,nil,.sr,.sl]
            case .right: layout = [.b,.a,.y,.x,.r,.zr,.plus,.rs,.home,nil,nil,nil,.c,nil,.sr,.sl]
            }
            stickOffset = 5
            voltage = nil
            let value = Int((data.proByte(1) >> 2) & 15)
            level = value <= 9 ? value : nil
        }
        var pressed = Set<ProButton>()
        for (index, button) in layout.enumerated() {
            if let button = button, bits & (UInt32(1) << index) != 0 {
                pressed.insert(button)
            }
        }
        pressed.formIntersection(model.buttons)
        let neutral = Stick(x:2048, y:2048)
        let rightOffset = model == .right && kind == .compact ? stickOffset : stickOffset + 3
        return PadSample(buttons: pressed, left: model == .right ? neutral : data.proStick(stickOffset),
                         right: model == .left ? neutral : data.proStick(rightOffset), voltageMV: voltage,
                         batteryLevel: level, counter: counter)
    }
}

struct PadCommand {
    let id: UInt8
    let sub: UInt8
    let payload: [UInt8]

    var frame: Data {
        guard let size = UInt8(exactly: payload.count) else { return Data() }
        return Data([id, 0x91, 0x01, sub, 0, size, 0, 0] + payload)
    }

    // 只判断回复是否属于此请求。忙或拒绝也属于匹配回复，由调用方处理状态。
    func matches(_ reply: Data) -> Bool {
        guard reply.count >= 8, reply.proByte(0) == id, reply.proByte(3) == sub,
              reply.proByte(1) != 0x91 else { return false }
        if id == 0x02 && sub == 0x04 && reply.proByte(1) == 0x01 {
            // 左右摇杆的命令号相同。迟到的左侧回复不能被当成右侧校准。
            guard payload.count == 8, reply.count >= 16 else { return false }
            return (0..<4).allSatisfy { reply.proByte(12 + $0) == payload[4 + $0] }
        }
        return true
    }

    static func factoryRead(_ address: UInt32) -> PadCommand? {
        let count: UInt8
        switch address {
        case 0x13080, 0x130C0: count = 0x40
        case 0x130A8, 0x130E8: count = 9
        default: return nil
        }
        let bytes = [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: address >> $0) }
        return PadCommand(id: 0x02, sub: 0x04, payload: [count, 0x7E, 0, 0] + bytes)
    }

    static let led = PadCommand(id: 0x09, sub: 0x07, payload: [1, 0, 0, 0, 0, 0, 0, 0])
}

/// 每一帧都记录边沿。连续按住只计一次，只有观察到按下后又松开才算测完。
struct ButtonCheck {
    private(set) var held = Set<ProButton>()
    private(set) var completed = Set<ProButton>()
    private(set) var counts = [ProButton: Int]()
    private(set) var recent = [String]()
    private var pending = Set<ProButton>()

    mutating func update(_ buttons: Set<ProButton>) {
        guard buttons != held else { return }
        let start = buttons.subtracting(held)
        let end = held.subtracting(buttons)
        for button in ProButton.allCases {
            if start.contains(button) {
                counts[button, default: 0] += 1
                pending.insert(button)
                recent.insert(button.label + " 按下", at: 0)
            } else if end.contains(button) {
                if pending.remove(button) != nil { completed.insert(button) }
                recent.insert(button.label + " 松开", at: 0)
            }
        }
        recent = Array(recent.prefix(8))
        held = buttons
    }

    mutating func interrupt() {
        held.removeAll()
        pending.removeAll()
    }
    mutating func reset() {
        let current = held
        self = ButtonCheck()
        held = current
    }
}

enum PadKind: String, CaseIterable {
    case left, right, pro
    var name: String {
        switch self {
        case .left: return "Joy-Con 2 左"
        case .right: return "Joy-Con 2 右"
        case .pro: return "Pro 2"
        }
    }
    var buttons: [ProButton] {
        switch self {
        case .left: return [.up,.down,.left,.right,.l,.zl,.ls,.minus,.capture,.sl,.sr]
        case .right: return [.a,.b,.x,.y,.r,.zr,.rs,.plus,.home,.c,.sl,.sr]
        case .pro: return ProButton.allCases.filter { $0 != .sl && $0 != .sr }
        }
    }
    var backup: String { self == .left ? "07" : (self == .right ? "08" : "09") }
}

struct JoyFrame: Equatable {
    var keys = Set<ProButton>()
    var left = SIMD2<Double>.zero
    var right = SIMD2<Double>.zero
}
struct PhysicalPad {
    let id: UUID
    let kind: PadKind
    let frame: JoyFrame
}
struct PlayerPad {
    let ids: [UUID]
    let frame: JoyFrame
    let title: String
}
