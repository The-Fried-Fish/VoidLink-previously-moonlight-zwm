import Foundation

@main
struct HandshakeTests {
    static func main() {
        var flow = Handshake()
        var now = 2.0
        func write() -> PadCommand {
            guard case .write(let command) = flow.poll(at: now, writable: true) else {
                fatalError("Expected write at \(now)")
            }
            return command
        }
        func ack(_ cmd: PadCommand, _ status: UInt8 = 1) {
            flow.receive(Data([cmd.id, status, 1, cmd.sub, 0, 0x78, 0, 0]), at: now)
        }
        func timeout() {
            now += 1.6
            guard case .wait = flow.poll(at: now, writable: true) else { fatalError("timeout") }
            now += 0.2
        }
        if case .wait = flow.poll(at: now, writable: false) {} else { fatalError("backpressure") }
        let wake = write()
        precondition(wake.id == 7)
        ack(.led)
        if case .wait = flow.poll(at: now + 0.2, writable: true) {} else { fatalError("stray ack") }
        now += 0.3
        ack(wake)
        if case .wait = flow.poll(at: now + 0.02, writable: true) {} else { fatalError("write gap") }
        now += 0.1
        for address: UInt32 in [0x13080, 0x130a8, 0x130c0, 0x130e8] {
            precondition(write().frame == PadCommand.factoryRead(address)?.frame)
            timeout()
        }
        let mask = write()
        precondition(mask.id == 12 && mask.sub == 2 && mask.payload[0] == 0x2f)
        ack(mask, 2)
        now += 0.2
        precondition(write().frame == mask.frame)
        timeout()
        for _ in 0..<2 {
            precondition(write().payload[0] == 0x2b)
            timeout()
        }
        let basic = write()
        precondition(basic.payload[0] == 3)
        ack(basic)
        now += 0.1
        let enable = write()
        precondition(enable.sub == 4 && enable.payload[0] == 3)
        ack(enable)
        now += 0.1
        precondition(write().frame == PadCommand.led.frame)
        timeout()
        guard case .complete = flow.poll(at: now, writable: true) else { fatalError("LED optional") }
        flow = Handshake()
        for _ in 0..<11 { _ = write(); timeout() }
        guard case .failed = flow.poll(at: now, writable: true) else { fatalError("must fail closed") }
        flow = Handshake()
        ack(write())
        now += 0.08
        for address: UInt32 in [0x13080, 0x130c0] {
            let cmd = write()
            precondition(cmd.frame == PadCommand.factoryRead(address)?.frame)
            var reply = Data([2,1,1,4,0,0x78,0,0,64,0,0,0])
            reply.append(contentsOf: cmd.payload.suffix(4))
            reply.append(Data(repeating: 0, count: 64))
            reply.replaceSubrange(56..<65, with: [0,8,128,0,4,64,0,6,96] as [UInt8])
            flow.receive(reply, at: now)
            now += 0.08
        }
        precondition(flow.left != nil && flow.right != nil)
        for sub: UInt8 in [2,8,4,7] {
            let cmd = write()
            precondition(cmd.sub == sub)
            if sub == 8 { precondition(cmd.id == 10 && cmd.frame.count == 28) }
            ack(cmd)
            now += 0.08
        }
        guard case .complete = flow.poll(at: now, writable: true) else { fatalError("normal sequence") }
        flow = Handshake(cached: (flow.left!, flow.right!), maxWrite: 20)
        for sub: UInt8 in [1,2,4,7] {
            let cmd = write()
            precondition(cmd.sub == sub && cmd.frame.count <= 20)
            ack(cmd)
            now += 0.04
        }
        guard case .complete = flow.poll(at: now, writable: true) else { fatalError("fast reconnect") }
        var rate = RateMeter()
        for i in 0...200 { rate.record(at: Double(i)/100) }
        precondition(rate.total == 201 && rate.rate == 100 && rate.latest == 2)
        print("Handshake and report rate tests passed")
    }
}
