import Foundation

enum JoyRouting {
    static func players(_ pads: [PhysicalPad], joined: Bool) -> [PlayerPad] {
        var slots: [(order: Int, ids: [UUID], frame: JoyFrame)] = []

        if joined {
            let leftIndex = pads.firstIndex { $0.kind == .left }
            let rightIndex = pads.firstIndex { $0.kind == .right }

            var consumed = Set<Int>()
            if let leftIndex, let rightIndex, leftIndex != rightIndex {
                consumed = [leftIndex, rightIndex]
                var keys = pads[leftIndex].frame.keys.union(pads[rightIndex].frame.keys)
                keys.remove(.sl)
                keys.remove(.sr)
                slots.append((min(leftIndex, rightIndex),
                              [pads[leftIndex].id, pads[rightIndex].id],
                              JoyFrame(keys: keys,
                                       left: pads[leftIndex].frame.left,
                                       right: pads[rightIndex].frame.right)))
            }

            for (index, pad) in pads.enumerated() where !consumed.contains(index) {
                let frame = pad.kind == .pro ? pad.frame : sideways(pad)
                slots.append((index, [pad.id], frame))
            }
        } else {
            for (index, pad) in pads.enumerated() {
                slots.append((index, [pad.id], pad.kind == .pro ? pad.frame : sideways(pad)))
            }
        }

        return slots
            .sorted { $0.order < $1.order }
            .map { slot in
                let first = pads[slot.order]
                let title = slot.ids.count == 2 ? "Joy-Con 2 · 左右合一" :
                    first.kind.name + (first.kind == .pro ? "" : " · 横握") + " · " + String(first.id.uuidString.suffix(4))
                return PlayerPad(ids: slot.ids, frame: slot.frame, title: title)
            }
    }

    private static let sidewaysButtons: [ProButton: ProButton] = [
        .up: .y, .right: .x, .down: .a, .left: .b,
        .x: .a, .a: .b, .b: .y, .y: .x,
        .minus: .plus, .capture: .home,
        .rs: .ls,
        .sl: .l, .sr: .r
    ]

    private static func sideways(_ pad: PhysicalPad) -> JoyFrame {
        let frame = pad.frame
        var keys = Set<ProButton>()
        keys.reserveCapacity(frame.keys.count)
        for key in frame.keys {
            keys.insert(sidewaysButtons[key] ?? key)
        }
        let stick = pad.kind == .left ? SIMD2(-frame.left.y, frame.left.x) : SIMD2(frame.right.y, -frame.right.x)
        return JoyFrame(keys: keys, left: clamp(stick), right: .zero)
    }

    private static func clamp(_ value: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2(min(max(value.x, -1), 1), min(max(value.y, -1), 1))
    }
}
