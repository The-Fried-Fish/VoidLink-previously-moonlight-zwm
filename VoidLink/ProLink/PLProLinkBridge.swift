import Foundation
#if canImport(UIKit)
import UIKit
#endif

@objc protocol ProLinkSink: AnyObject {
    func proNativeMask() -> UInt16
    @objc(proLayout:motion:motors:)
    func proLayout(_ active: UInt16, motion: UInt16, motors: UInt16)
    @objc(proMotion:type:x:y:z:)
    func proMotion(_ player: UInt8, type: UInt8, x: Float, y: Float, z: Float)
    @objc(proInput:flags:lt:rt:lx:ly:rx:ry:)
    func proInput(_ player: UInt8, flags: UInt32, lt: UInt8, rt: UInt8, lx: Int16, ly: Int16, rx: Int16, ry: Int16)
}

@objc(ProLinkBridge) final class ProLinkBridge: NSObject {
    @objc static let shared = ProLinkBridge()
    private static let neutral = ProInput(flags:0, lt:0, rt:0, lx:0, ly:0, rx:0, ry:0)
    private final class Port {
        let index: UInt8
        let ids: [UUID]
        let motion: Bool
        let motor: Bool
        var gyro = MotionGate()
        var accel = MotionGate()
        var gyroHz: UInt16 = 0
        var accelHz: UInt16 = 0
        var sending = false
        var last: ProInput?
        var lastSent = 0.0
        init(_ number: UInt8, _ ids: [UUID], motion: Bool, motor: Bool) {
            index = number
            self.ids = ids
            self.motion = motion
            self.motor = motor
        }
        func send(_ sink:ProLinkSink, _ input:ProInput, _ time:Double, force:Bool) {
            guard force || last != input || time - lastSent >= 0.25 else { return }
            last = input
            lastSent = time
            sink.proInput(index, flags:input.flags, lt:input.lt, rt:input.rt,
                          lx:input.lx, ly:input.ly, rx:input.rx, ry:input.ry)
        }
        func sense(_ sink: ProLinkSink, _ sample: PadMotion?, _ time: Double, sideways: PadKind?) {
            guard let sample else {
                guard sending else { return }
                if gyroHz > 0 { sink.proMotion(index,type:2,x:0,y:0,z:0) }
                if accelHz > 0 { sink.proMotion(index,type:1,x:0,y:0,z:0) }
                gyro.reset()
                accel.reset()
                sending = false
                return
            }
            func send(_ v:SIMD3<Float>, _ type:UInt8) {
                // Rotate horizontal Joy-Con axes before converting to SDL coordinates.
                var x = v.x, y = v.y
                if sideways == .left { x = -v.y; y = v.x }
                if sideways == .right { x = v.y; y = -v.x }
                sink.proMotion(index,type:type,x:x,y:v.z,z:-y)
                sending = true
            }
            if gyro.allow(at:time,hz:gyroHz) { send(sample.gyro,2) }
            if accel.allow(at:time,hz:accelHz) { send(sample.accel,1) }
        }
    }

    let hub = PadHub()
    private let lock = NSLock()
    private var count = 0
    private weak var sink: ProLinkSink?
    private var ports = [Port]()
    private var testing = false
    private var letters = UserDefaults.standard.bool(forKey:"proLinkLetters")
    private var useMotion = true
    private var observer: NSObjectProtocol?

    private override init() {
        super.init()
        hub.onInput = { [weak self] source in self?.deliver(source) }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object:nil,queue:.main) { [weak self] _ in self?.hub.background() }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private static func slots(_ count:Int, _ native:UInt16) -> [UInt8] {
        // OSC shares P1 as before. Skip players reserved for native multiplayer controllers.
        (UInt8(0)..<16).filter { $0 == 0 || native & (1 << $0) == 0 }.prefix(count).map { $0 }
    }
    @objc(maskAlongside:)
    class func mask(alongside native:UInt16) -> UInt16 {
        shared.lock.lock()
        let n = shared.count
        shared.lock.unlock()
        return slots(n,native).reduce(UInt16(0)) { $0 | (1 << $1) }
    }
    @objc class func isLive() -> Bool { mask(alongside:0) != 0 }
    func number(_ order:Int) -> Int {
        ports.indices.contains(order) ? Int(ports[order].index)+1 : order+1
    }
    func pauseForTesting(_ value: Bool) {
        for s in hub.sessions { s.drive(0,0,duration:0) }
        testing = value
        deliver(nil,force:true)
    }
    class func setLetters(_ value: Bool) {
        shared.letters = value
        UserDefaults.standard.set(value,forKey:"proLinkLetters")
        shared.deliver(nil,force:true)
    }
    @objc(rumbleFrom:player:low:high:)
    class func rumble(from source:ProLinkSink, player:UInt8, low:UInt16, high:UInt16) {
        guard shared.sink === source, !shared.testing,
              let port = shared.ports.first(where:{ $0.index == player }) else { return }
        for pad in shared.devices(port.ids) {
            if pad.model == .pro {
                pad.drive(low,high,duration:2)
            } else {
                // Single-motor packets contain only the first 17 bytes.
                let level = port.ids.count == 1 ? max(low,high) : (pad.model == .left ? low : high)
                pad.drive(level,0,duration:2)
            }
        }
    }
    @objc(motionFrom:player:type:hz:)
    class func motion(from source:ProLinkSink, player:UInt8, type:UInt8, hz:UInt16) {
        guard shared.sink === source, let port = shared.ports.first(where:{ $0.index == player }), port.motion else { return }
        switch type {
        case 1: port.accelHz = hz; port.accel.reset()
        case 2: port.gyroHz = hz; port.gyro.reset()
        default: return
        }
        for pad in shared.devices(port.ids) {
            pad.motionInfo = "P\(Int(player)+1) · 陀螺仪 \(port.gyroHz) Hz · 加速度 \(port.accelHz) Hz"
        }
    }
    @objc class func attach(_ sink:ProLinkSink) {
        onMain {
            if shared.sink !== sink {
                shared.clear()
                shared.useMotion = UserDefaults.standard.object(forKey:"proLinkStreamMotion") as? Bool ?? true
                shared.sink = sink
            }
            shared.deliver(nil,force:true)
        }
    }
    @objc class func detach(_ sink:ProLinkSink) {
        onMain { if shared.sink === sink { shared.clear() } }
    }
    private static func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.sync(execute:body) }
    }
    private func devices(_ ids:[UUID]) -> [LabSession] {
        ids.compactMap { id in hub.sessions.first { $0.id == id } }
    }
    private func release(_ port:Port, _ target:ProLinkSink) {
        port.sense(target,nil,0,sideways:nil)
        port.send(target,Self.neutral,0,force:true)
        for s in devices(port.ids) {
            s.drive(0,0,duration:0)
            s.motionInfo = "等待主机请求"
        }
    }
    private func clear() {
        if let sink, !ports.isEmpty {
            for port in ports { release(port,sink) }
            sink.proLayout(0,motion:0,motors:0)
        }
        ports.removeAll()
        sink = nil
    }
    private func deliver(_ source:UUID?,force:Bool = false) {
        guard Thread.isMainThread else { return }
        let players = hub.players
        lock.lock()
        count = players.count
        lock.unlock()
        guard let sink else { return }
        let indices = Self.slots(players.count,sink.proNativeMask())
        let changed = ports.count != indices.count || indices.indices.contains {
            ports[$0].index != indices[$0] || ports[$0].ids != players[$0].ids
        }
        if changed {
            var next = [Port]()
            var active:UInt16 = 0, motion:UInt16 = 0, motors:UInt16 = 0
            for (i,index) in indices.enumerated() {
                let ids = players[i].ids
                let pads = devices(ids)
                let old = ports.first { $0.index == index }
                let port:Port
                if let old, old.ids == ids { port = old }
                else {
                    port = Port(index,ids,motion:useMotion && pads.contains { $0.motion != nil },
                                motor:pads.contains { $0.motorReady })
                    // Sunshine keeps subscriptions on a player index that remains present.
                    port.gyroHz = old?.gyroHz ?? 0
                    port.accelHz = old?.accelHz ?? 0
                }
                active |= 1 << index
                if port.motion { motion |= 1 << index }
                if port.motor { motors |= 1 << index }
                next.append(port)
            }
            for old in ports where !next.contains(where:{ $0 === old }) { release(old,sink) }
            ports = next
            sink.proLayout(active,motion:motion,motors:motors)
        }
        let now = ProcessInfo.processInfo.systemUptime
        for (i,port) in ports.enumerated() {
            if let source, !changed && !force && !port.ids.contains(source) { continue }
            let f = players[i].frame
            let input = testing ? Self.neutral : ProInput.map(f.keys, left:(f.left.x,f.left.y),
                                                              right:(f.right.x,f.right.y),letters:letters)
            port.send(sink,input,now,force:force || changed)
            guard port.motion else { continue }
            let pad = devices(port.ids).last { $0.live && $0.motion != nil }
            if testing || pad == nil { port.sense(sink,nil,now,sideways:nil) }
            else if source == pad?.id || force || changed {
                port.sense(sink,pad?.motion,now,sideways:port.ids.count == 1 ? pad?.model : nil)
            }
        }
    }
}
