import Foundation

struct ProInput: Equatable {

    let flags: UInt32
    let lt: UInt8
    let rt: UInt8
    let lx: Int16
    let ly: Int16
    let rx: Int16
    let ry: Int16

    static func map(
        _ keys: Set<ProButton>,
        left: (x: Double, y: Double),
        right: (x: Double, y: Double),
        letters: Bool
    ) -> ProInput {
        var flags: UInt32 = 0

        func flag(_ bit: UInt32, _ key: ProButton) {
            if keys.contains(key) { flags |= bit }
        }

        flag(0x0001, .up)
        flag(0x0002, .down)
        flag(0x0004, .left)
        flag(0x0008, .right)
        flag(0x0010, .plus)
        flag(0x0020, .minus)
        flag(0x0040, .ls)
        flag(0x0080, .rs)
        flag(0x0100, .l)
        flag(0x0200, .r)
        flag(0x0400, .home)

        if letters {
            flag(0x1000, .a)
            flag(0x2000, .b)
            flag(0x4000, .x)
            flag(0x8000, .y)
        } else {
            flag(0x1000, .b)
            flag(0x2000, .a)
            flag(0x4000, .y)
            flag(0x8000, .x)
        }

        flag(0x10000, .gl)
        flag(0x20000, .gr)
        flag(0x200000, .capture)

        return ProInput(
            flags: flags,
            lt: keys.contains(.zl) ? 255 : 0,
            rt: keys.contains(.zr) ? 255 : 0,
            lx: axis(left.x),
            ly: axis(left.y),
            rx: axis(right.x),
            ry: axis(right.y)
        )
    }

    private static func axis(_ value: Double) -> Int16 {
        if value.isNaN { return 0 }
        let scaled = value * 32767
        if scaled >= 32767 { return 32767 }
        if scaled <= -32767 { return -32767 }
        return Int16(scaled.rounded())
    }
}
