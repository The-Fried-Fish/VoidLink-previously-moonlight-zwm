import Foundation

@main
struct JoyLabTests {


    static func makePad(
        _ id: UUID,
        _ kind: PadKind,
        keys: Set<ProButton> = [],
        left: SIMD2<Double> = .zero,
        right: SIMD2<Double> = .zero
    ) -> PhysicalPad {
        PhysicalPad(id: id, kind: kind, frame: JoyFrame(keys: keys, left: left, right: right))
    }

    static func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ tol: Double = 1e-9) -> Bool {
        abs(a.x - b.x) <= tol && abs(a.y - b.y) <= tol
    }

    static func require(_ condition: Bool, _ message: @autoclosure () -> String) {
        precondition(condition, message())
    }

    static func allZero(_ frame: JoyFrame) -> Bool {
        frame.keys.isEmpty && near(frame.left, .zero) && near(frame.right, .zero)
    }


    static func main() {
        PadKind.scanTests()
        let l = UUID(), r = UUID(), p = UUID()
        let left = makePad(l, .left, keys:[.up,.sl,.minus,.capture,.zl], left:SIMD2(0.5,0.4))
        let right = makePad(r, .right, keys:[.x,.rs,.sr,.plus,.c], right:SIMD2(0.7,-0.9))
        let pro = makePad(p, .pro, keys:[.a,.gr], left:SIMD2(1,-1), right:SIMD2(0,1))
        let both = JoyRouting.players([left,right,pro],joined:true)
        require(both.count == 2 && both[0].ids == [l,r], "left and right must pair")
        require(both[0].frame.keys == [.up,.minus,.capture,.zl,.x,.rs,.plus,.c], "pair button union")
        require(both[0].frame.left == left.frame.left && both[0].frame.right == right.frame.right, "pair sticks")
        require(both[1].frame == pro.frame, "Pro stays independent")
        let split = JoyRouting.players([left,right,pro],joined:false)
        require(split.count == 3 && split.map(\.ids) == [[l],[r],[p]], "split routing")
        require(split[0].frame.keys == [.y,.l,.plus,.home,.zl], "left sideways")
        require(split[1].frame.keys == [.a,.ls,.r,.plus,.c], "right sideways")
        require(near(split[0].frame.left,SIMD2(-0.4,0.5)) && near(split[1].frame.left,SIMD2(-0.9,-0.7)), "rotation")
        require(split[0].frame.right == .zero && split[1].frame.right == .zero && split[2].frame == pro.frame,"axis isolation")
        require(JoyRouting.players([right,pro,left],joined:true)[0].ids == [l,r], "reversed order")
        require(JoyRouting.players([left,makePad(UUID(),.left)],joined:true).count == 2, "same side")
        require(JoyRouting.players([right],joined:true)[0].frame == split[1].frame, "single right")
        require(JoyRouting.players([left],joined:true)[0].frame == split[0].frame, "single left")
        let drop = JoyRouting.players([makePad(l,.left),right],joined:true)[0]
        require(drop.frame.left == .zero && !drop.frame.keys.contains(.up), "stale half")
        require(allZero(JoyRouting.players([makePad(l,.left),makePad(r,.right)],joined:true)[0].frame), "neutral")
        require(JoyRouting.players([],joined:false).isEmpty,"empty")
        var b = Data(repeating:0,count:63)
        b[0] = 0x09; b[4] = 0x38; b[6] = 0x32
        b[10] = 0x55; b[11] = 0x13; b[12] = 0x72
        b[13] = 0x23; b[14] = 0x84; b[15] = 0x52
        let a = PadSample.decode(b,kind:.standard,model:.left)!
        let z = PadSample.decode(b,kind:.standard,model:.right)!
        precondition(a.buttons == [.up,.sl,.sr] && z.buttons == [.a,.sl,.sr])
        precondition(a.left.x == 0x355 && z.right.x == 0x423)
        precondition(PadSample.decode(b,kind:.standard,model:.pro)!.buttons == [.up,.a])
        b[2] = 0x80; b[3] = 0xd1; b[5] = 0x25; b[6] = 0x45
        let cl = PadSample.decode(b,kind:.compact,model:.left)!
        let cr = PadSample.decode(b,kind:.compact,model:.right)!
        precondition(cl.buttons == [.ls,.capture,.sl,.sr] && cr.buttons == [.rs,.home,.sl,.sr,.c])
        precondition(cl.left.x == 0x525 && cr.right.x == 0x525)
        for model in [PadKind.left,.right] {
            var h = Handshake(cached:(.fallback,.fallback),model:model)
            var t = 0.0
            for sub: UInt8 in [1,2,8,4,7] {
                guard case .write(let cmd) = h.poll(at:t,writable:true) else { fatalError("write") }
                precondition(cmd.sub == sub)
                if cmd.id == 12 { precondition(cmd.payload.first == 0x37) }
                h.receive(Data([cmd.id,1,1,sub,0,0,0,0]),at:t)
                t += 0.1
            }
            guard case .complete = h.poll(at:t,writable:true) else { fatalError("handshake") }
        }
        print("PASS: JoyLab discovery, BLE 05/07/08, Joy-Con setup, single, pair, split, same side, neutral, Pro 2 coexistence")
    }
}
