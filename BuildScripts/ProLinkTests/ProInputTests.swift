import Foundation

@main
struct ProInputTests {

    // MARK: - XInput 按键位掩码

    enum Mask {
        static let up: UInt32      = 0x0001
        static let down: UInt32    = 0x0002
        static let left: UInt32    = 0x0004
        static let right: UInt32   = 0x0008
        static let start: UInt32   = 0x0010
        static let back: UInt32    = 0x0020
        static let l3: UInt32      = 0x0040
        static let r3: UInt32      = 0x0080
        static let lb: UInt32      = 0x0100
        static let rb: UInt32      = 0x0200
        static let guide: UInt32   = 0x0400
        static let a: UInt32       = 0x1000
        static let b: UInt32       = 0x2000
        static let x: UInt32       = 0x4000
        static let y: UInt32       = 0x8000
        static let gl: UInt32      = 0x10000
        static let gr: UInt32      = 0x20000
        static let capture: UInt32 = 0x200000
    }

    // MARK: - 期望表

    /// letters = true：键名同名映射。
    static let letterTable: [(key: ProButton, bit: UInt32)] = [
        (.up, Mask.up), (.down, Mask.down), (.left, Mask.left), (.right, Mask.right),
        (.plus, Mask.start), (.minus, Mask.back),
        (.ls, Mask.l3), (.rs, Mask.r3),
        (.l, Mask.lb), (.r, Mask.rb),
        (.home, Mask.guide),
        (.a, Mask.a), (.b, Mask.b), (.x, Mask.x), (.y, Mask.y),
        (.gl, Mask.gl), (.gr, Mask.gr),
        (.capture, Mask.capture),
    ]

    /// letters = false（默认）：物理 Nintendo 面板 B→A、A→B、X→Y、Y→X。
    static let nintendoTable: [(key: ProButton, bit: UInt32)] = [
        (.up, Mask.up), (.down, Mask.down), (.left, Mask.left), (.right, Mask.right),
        (.plus, Mask.start), (.minus, Mask.back),
        (.ls, Mask.l3), (.rs, Mask.r3),
        (.l, Mask.lb), (.r, Mask.rb),
        (.home, Mask.guide),
        (.b, Mask.a), (.a, Mask.b), (.y, Mask.x), (.x, Mask.y),
        (.gl, Mask.gl), (.gr, Mask.gr),
        (.capture, Mask.capture),
    ]

    // MARK: - 输出快照

    struct Snapshot: Equatable, CustomStringConvertible {
        let flags: UInt32
        let lt: UInt8
        let rt: UInt8
        let lx: Int16
        let ly: Int16
        let rx: Int16
        let ry: Int16

        init(_ input: ProInput) {
            flags = input.flags
            lt = input.lt
            rt = input.rt
            lx = input.lx
            ly = input.ly
            rx = input.rx
            ry = input.ry
        }

        init(flags: UInt32 = 0, lt: UInt8 = 0, rt: UInt8 = 0,
             lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0) {
            self.flags = flags
            self.lt = lt
            self.rt = rt
            self.lx = lx
            self.ly = ly
            self.rx = rx
            self.ry = ry
        }

        static let neutral = Snapshot()

        var description: String {
            String(format: "flags=0x%06X lt=%u rt=%u lx=%d ly=%d rx=%d ry=%d",
                   flags, Int(lt), Int(rt), Int(lx), Int(ly), Int(rx), Int(ry))
        }
    }

    // MARK: - 断言脚手架

    static var passed = 0
    static var failed = 0
    static var failureLines: [String] = []

    static func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok {
            passed += 1
            print("  ok    \(name)")
        } else {
            failed += 1
            let extra = detail()
            let line = extra.isEmpty ? name : "\(name) · \(extra)"
            failureLines.append(line)
            print("  FAIL  \(line)")
        }
    }

    static func info(_ text: String) {
        print("  info  \(text)")
    }

    static func hex(_ value: UInt32) -> String {
        String(format: "%06X", value)
    }

    static func output(_ keys: Set<ProButton>,
                       letters: Bool = false,
                       left: (x: Double, y: Double) = (0, 0),
                       right: (x: Double, y: Double) = (0, 0)) -> Snapshot {
        Snapshot(ProInput.map(keys, left: left, right: right, letters: letters))
    }

    // MARK: - 用例

    // [1] 全部按键位掩码
    static func testAllBitMasks() {
        print("\n[1] 全部按键位掩码（letters: true，逐键单按）")

        for entry in letterTable {
            let out = output([entry.key], letters: true)
            expect("\(entry.key) → 0x\(hex(entry.bit))", out.flags == entry.bit, "实际 \(out)")
        }

        let bits = letterTable.map { $0.bit }
        expect("18 个键位互不重叠", Set(bits).count == bits.count, "实际不同位 \(Set(bits).count) 个")
        expect("每位都是单 bit 且非 0", bits.allSatisfy { $0 != 0 && ($0 & ($0 - 1)) == 0 })

        var union: UInt32 = 0
        for bit in bits { union |= bit }
        expect("18 位并集 = 0x23F7FF", union == 0x23F7FF, "实际 0x\(hex(union))")
    }

    // [2] 默认物理 Nintendo 布局
    static func testNintendoDefault() {
        print("\n[2] 默认物理 Nintendo 布局（letters: false）")

        let swapped: [(ProButton, UInt32, String)] = [
            (.b, 0x1000, "物理 B（下）→ XInput A"),
            (.a, 0x2000, "物理 A（右）→ XInput B"),
            (.x, 0x8000, "物理 X（上）→ XInput Y"),
            (.y, 0x4000, "物理 Y（左）→ XInput X"),
        ]
        for item in swapped {
            let out = output([item.0], letters: false)
            expect("letters=false \(item.0) → 0x\(hex(item.1))（\(item.2)）",
                   out.flags == item.1, "实际 \(out)")
        }

        for entry in nintendoTable
        where entry.key != .a && entry.key != .b && entry.key != .x && entry.key != .y {
            let out = output([entry.key], letters: false)
            expect("letters=false \(entry.key) → 0x\(hex(entry.bit))",
                   out.flags == entry.bit, "实际 \(out)")
        }

        var union: UInt32 = 0
        for entry in nintendoTable { union |= output([entry.key], letters: false).flags }
        expect("letters=false 全键并集 = 0x23F7FF", union == 0x23F7FF, "实际 0x\(hex(union))")
    }

    // [3] 同名布局
    static func testLetterNames() {
        print("\n[3] 同名布局（letters: true）")

        let same: [(ProButton, UInt32)] = [
            (.a, 0x1000), (.b, 0x2000), (.x, 0x4000), (.y, 0x8000),
        ]
        for item in same {
            let out = output([item.0], letters: true)
            expect("letters=true \(item.0) → 0x\(hex(item.1))", out.flags == item.1, "实际 \(out)")
        }

        expect("letters=true 面键组合 = 0xF000",
               output([.a, .b, .x, .y], letters: true).flags == 0xF000)
        expect("letters=false 面键组合 = 0xF000（交换后仍是同一组位）",
               output([.a, .b, .x, .y], letters: false).flags == 0xF000)

        let named = output(Set(ProButton.allCases), letters: true)
        let physical = output(Set(ProButton.allCases), letters: false)
        expect("全键掩码与布局无关",
               named.flags == physical.flags && named.lt == physical.lt,
               "left \(named) / right \(physical)")
    }

    // [4] c 不传
    static func testUnmappedC() {
        print("\n[4] c 不传")

        let only = output([.c])
        expect("c 单按 → 精确全零", only == Snapshot.neutral, "实际 \(only)")
        expect("c + a 与 a 完全相同", output([.c, .a]) == output([.a]))
        expect("c 不写 lt/rt", only.lt == 0 && only.rt == 0, "实际 \(only)")
        expect("全键掩码不含 c 的位", output(Set(ProButton.allCases)).flags == 0x23F7FF)
    }

    // [5] 斜向
    static func testDiagonals() {
        print("\n[5] 斜向")

        let diagonals: [(String, Set<ProButton>, UInt32)] = [
            ("↑+→", [.up, .right], 0x0009),
            ("↑+←", [.up, .left], 0x0005),
            ("↓+→", [.down, .right], 0x000A),
            ("↓+←", [.down, .left], 0x0006),
            ("↑+←+R", [.up, .left, .r], 0x0205),
        ]
        for diag in diagonals {
            let out = output(diag.1)
            expect("\(diag.0) → 0x\(hex(diag.2))", out.flags == diag.2, "实际 \(out)")
        }

        let sticks = output([], left: (1, -1), right: (-1, 1))
        expect("左摇杆斜向 (1,-1) → lx/ly 同时满偏",
               sticks.lx == 32767 && sticks.ly == -32767, "实际 \(sticks)")
        expect("右摇杆斜向 (-1,1) → rx/ry 同时满偏",
               sticks.rx == -32767 && sticks.ry == 32767, "实际 \(sticks)")
        expect("斜向不吞位：↑+→+A = 0x1009",
               output([.up, .right, .a], letters: true).flags == 0x1009)
    }

    // [6] 轴裁剪与 NaN
    static func testAxisClamp() {
        print("\n[6] 轴 ±32767 裁剪与 NaN 归 0")

        let cases: [(String, (x: Double, y: Double), Int16, Int16)] = [
            ("(0,0)", (0, 0), 0, 0),
            ("(1,1)", (1, 1), 32767, 32767),
            ("(-1,-1)", (-1, -1), -32767, -32767),
            ("(1.5,-3)", (1.5, -3), 32767, -32767),
            ("(-99,99)", (-99, 99), -32767, 32767),
            ("(+inf,-inf)", (Double.infinity, -Double.infinity), 32767, -32767),
            ("(nan,nan)", (Double.nan, Double.nan), 0, 0),
            ("(nan,1)", (Double.nan, 1), 0, 32767),
            ("(-1,nan)", (-1, Double.nan), -32767, 0),
        ]

        for item in cases {
            let out = output([], left: item.1, right: item.1)
            expect("左 \(item.0) → (\(item.2),\(item.3))",
                   out.lx == item.2 && out.ly == item.3,
                   "实际 lx=\(out.lx) ly=\(out.ly)")
            expect("右 \(item.0) → (\(item.2),\(item.3))",
                   out.rx == item.2 && out.ry == item.3,
                   "实际 rx=\(out.rx) ry=\(out.ry)")
        }

        let wild = output([], left: (32767, 32767), right: (-32767, 32767))
        expect("超大整数输入裁剪到 ±32767",
               wild.lx == 32767 && wild.ly == 32767 && wild.rx == -32767,
               "实际 \(wild)")
        expect("NaN 不污染另一轴与另一摇杆",
               output([], left: (Double.nan, 1), right: (1, Double.nan)).ly == 32767,
               "实际 \(output([], left: (Double.nan, 1), right: (1, Double.nan)))")
    }

    // [7] 扳机
    static func testTriggers() {
        print("\n[7] 扳机：zl/zr → lt/rt")

        expect("zl → lt=255 且不置位",
               output([.zl]) == Snapshot(lt: 255), "实际 \(output([.zl]))")
        expect("zr → rt=255 且不置位",
               output([.zr]) == Snapshot(rt: 255), "实际 \(output([.zr]))")
        expect("zl+zr → lt/rt 各 255",
               output([.zl, .zr]) == Snapshot(lt: 255, rt: 255), "实际 \(output([.zl, .zr]))")
        expect("l/r 只置位、不写 lt/rt",
               output([.l, .r]) == Snapshot(flags: 0x0300), "实际 \(output([.l, .r]))")
        expect("未按扳机时 lt/rt = 0",
               output([.a]).lt == 0 && output([.a]).rt == 0)
    }

    // [8] 特殊键位
    static func testSpecialBits() {
        print("\n[8] home / capture / gl / gr")

        let specials: [(ProButton, UInt32, String)] = [
            (.home, 0x0400, "home"),
            (.capture, 0x200000, "capture"),
            (.gl, 0x10000, "gl"),
            (.gr, 0x20000, "gr"),
        ]
        for item in specials {
            for letters in [true, false] {
                let out = output([item.0], letters: letters)
                expect("\(item.2) letters=\(letters) → 0x\(hex(item.1))",
                       out.flags == item.1, "实际 \(out)")
            }
        }

        let home = output([.home])
        expect("home 不混同 start(0x0010)", home.flags != 0x0010, "实际 \(home)")
        expect("home 不混同 back(0x0020)", home.flags != 0x0020, "实际 \(home)")
        expect("home+capture+gl+gr = 0x230400",
               output([.home, .capture, .gl, .gr]).flags == 0x230400,
               "实际 \(output([.home, .capture, .gl, .gr]))")
    }

    // [9] 组合与清零
    static func testCombosAndClear() {
        print("\n[9] 组合清零")

        expect("↑↓←→ 同按 → 0x000F（键之间互不清除）",
               output([.up, .down, .left, .right]).flags == 0x000F,
               "实际 \(output([.up, .down, .left, .right]))")
        expect("十字 + 肩键组合 = 0x030F",
               output([.up, .down, .left, .right, .l, .r]).flags == 0x030F,
               "实际 \(output([.up, .down, .left, .right, .l, .r]))")

        let full = output(Set(ProButton.allCases))
        expect("全键组合 → 0x23F7FF", full.flags == 0x23F7FF, "实际 \(full)")
        expect("全键组合 lt/rt = 255/255", full.lt == 255 && full.rt == 255, "实际 \(full)")

        expect("空集合 → 精确全零", output([]) == Snapshot.neutral, "实际 \(output([]))")
        expect("松开全部后回到精确全零",
               output([], letters: true, left: (0, 0), right: (0, 0)) == Snapshot.neutral)

        let held = output([.a, .b, .home], letters: true)
        let dropped = output([.a, .b], letters: true)
        expect("松开 home 只清 0x0400",
               held.flags == 0x3400 && dropped.flags == 0x3000,
               "实际 \(held) / \(dropped)")

        let plusMinus = output([.minus, .plus])
        expect("minus+plus", plusMinus.flags == 0x0030)
    }

    // MARK: - 入口

    static func main() {
        print("ProInputTests — XInput 映射自检")

        testAllBitMasks()
        testNintendoDefault()
        testLetterNames()
        testUnmappedC()
        testDiagonals()
        testAxisClamp()
        testTriggers()
        testSpecialBits()
        testCombosAndClear()

        print("")
        print("结果：通过 \(passed) 项，失败 \(failed) 项")
        if !failureLines.isEmpty {
            print("失败明细：")
            for line in failureLines { print("  - \(line)") }
        }
        exit(failed == 0 ? 0 : 1)
    }
}
