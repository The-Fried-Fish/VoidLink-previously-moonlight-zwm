import Foundation

// Exercise production routing and the actual Swift/ObjC bridge with fake BLE endpoints.
enum UIApplication {
    static let didEnterBackgroundNotification = Notification.Name("background")
}
final class LabSession {
    let id = UUID()
    let model:PadKind
    var frame:JoyFrame
    var live = true
    var motion:PadMotion? = PadMotion(accel:SIMD3(1,2,3),gyro:SIMD3(4,5,6))
    var motionInfo = ""
    var motorReady = true
    var motors = [UInt16]()
    init(_ model:PadKind, _ frame:JoyFrame) { self.model = model; self.frame = frame }
    func drive(_ l:UInt16,_ r:UInt16,duration:Double) { motors = [l,r] }
}
final class PadHub {
    var sessions = [LabSession]()
    var joined = true
    var onInput:((UUID?) -> Void)?
    var players:[PlayerPad] {
        JoyRouting.players(sessions.map { PhysicalPad(id:$0.id,kind:$0.model,frame:$0.live ? $0.frame : JoyFrame()) },joined:joined)
    }
    func background() { sessions = []; onInput?(nil) }
}
final class Receiver:NSObject,ProLinkSink {
    var native:UInt16 = 0
    var mask:UInt16 = 0
    var motionMask:UInt16 = 0
    var motors:UInt16 = 0
    var sensors = [UInt8:SIMD3<Float>]()
    var inputs = [UInt8:ProInput]()
    var history = [String]()
    func proNativeMask() -> UInt16 { native }
    func proLayout(_ active:UInt16,motion:UInt16,motors:UInt16) {
        mask = active
        motionMask = motion
        self.motors = motors
        history.append("mask\(active)")
    }
    func proMotion(_ player:UInt8,type:UInt8,x:Float,y:Float,z:Float) {
        if type == 2 { sensors[player] = SIMD3(x,y,z) }
    }
    func proInput(_ player:UInt8,flags:UInt32,lt:UInt8,rt:UInt8,lx:Int16,ly:Int16,rx:Int16,ry:Int16) {
        precondition(mask & (1 << player) != 0)
        inputs[player] = ProInput(flags:flags,lt:lt,rt:rt,lx:lx,ly:ly,rx:rx,ry:ry)
        history.append("p\(player):\(flags)")
    }
}
@main struct BridgeTests {
    static func main() {
        let hub = ProLinkBridge.shared.hub
        let l = LabSession(.left,JoyFrame(keys:[.up,.sl],left:SIMD2(1,0)))
        let r = LabSession(.right,JoyFrame(keys:[.a,.sr],right:SIMD2(0,1)))
        let p = LabSession(.pro,JoyFrame(keys:[.b,.zr]))
        let a = Receiver(), b = Receiver()
        let zero = ProInput(flags:0,lt:0,rt:0,lx:0,ly:0,rx:0,ry:0)
        ProLinkBridge.setLetters(false)
        hub.sessions = [l]
        hub.onInput?(l.id)
        precondition(ProLinkBridge.mask(alongside:0) == 1)
        ProLinkBridge.attach(a)
        precondition(a.inputs[0]?.flags == 0x4100 && a.inputs[0]?.ly == 32767)
        hub.sessions = [l,r,p]
        hub.onInput?(r.id)
        precondition(a.mask == 3 && a.motors == 3 && a.motionMask == 3)
        precondition(a.inputs[0]?.flags == 0x2001 && a.inputs[0]?.lx == 32767 && a.inputs[0]?.ry == 32767)
        precondition(a.inputs[1]?.flags == 0x1000 && a.inputs[1]?.rt == 255)
        ProLinkBridge.rumble(from:a,player:0,low:70,high:80)
        precondition(l.motors == [70,0] && r.motors == [80,0] && p.motors.isEmpty)
        ProLinkBridge.motion(from:a,player:0,type:2,hz:100)
        hub.onInput?(l.id)
        precondition(a.sensors[0] == nil)
        hub.onInput?(r.id)
        precondition(a.sensors[0] == SIMD3<Float>(4,6,-5))
        hub.joined = false
        hub.onInput?(nil)
        precondition(a.mask == 7 && a.motors == 7 && a.motionMask == 7)
        precondition(a.inputs[1]?.flags == 0x1200 && a.inputs[1]?.lx == 32767 && a.inputs[2]?.rt == 255)
        precondition(l.motors == [0,0] && r.motors == [0,0])
        ProLinkBridge.rumble(from:a,player:1,low:70,high:80)
        ProLinkBridge.rumble(from:a,player:2,low:111,high:222)
        precondition(l.motors == [0,0] && r.motors == [80,0] && p.motors == [111,222])
        ProLinkBridge.motion(from:a,player:1,type:2,hz:100)
        hub.onInput?(r.id)
        precondition(a.sensors[1] == SIMD3<Float>(5,6,4))
        r.live = false
        hub.onInput?(nil)
        precondition(a.inputs[1] == zero && a.inputs[2]?.rt == 255 && a.sensors[1] == .zero)
        r.live = true
        ProLinkBridge.shared.pauseForTesting(true)
        precondition(a.inputs.values.allSatisfy { $0 == zero })
        ProLinkBridge.rumble(from:a,player:1,low:999,high:333)
        precondition(r.motors == [0,0])
        ProLinkBridge.shared.pauseForTesting(false)
        a.history.removeAll()
        hub.joined = true
        hub.onInput?(nil)
        precondition(a.mask == 3 && a.inputs[2] == zero && a.inputs[1]?.rt == 255)
        precondition(a.history.firstIndex(of:"p2:0")! < a.history.firstIndex(of:"mask3")!)
        precondition(ProLinkBridge.mask(alongside:2) == 5)
        b.native = 2
        ProLinkBridge.attach(b)
        ProLinkBridge.detach(a)
        ProLinkBridge.rumble(from:a,player:0,low:555,high:555)
        precondition(a.mask == 0 && b.mask == 5 && l.motors == [0,0])
        hub.sessions = [r]
        hub.onInput?(nil)
        precondition(b.mask == 1 && b.inputs[0]?.flags == 0x1200)
        NotificationCenter.default.post(name:UIApplication.didEnterBackgroundNotification,object:nil)
        precondition(!ProLinkBridge.isLive() && b.mask == 0 && b.inputs[0] == zero)
        print("PASS: Joy-Con single/pair/split + Pro, native slots, rumble, gyro, stale, neutral before removal, background")
    }
}
