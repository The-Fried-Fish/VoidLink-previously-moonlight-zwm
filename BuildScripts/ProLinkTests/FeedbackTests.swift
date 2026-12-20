import Foundation

@main
struct FeedbackTests {
    static func eq(_ a: Float, _ b: Float) -> Bool { abs(a - b) <= 1e-2 }
    static func frame(_ f: [Int: Int] = [:], count: Int = 63, id: UInt8 = 0x05) -> Data {
        var b = [UInt8](repeating: 0, count: count)
        if count > 0 { b[0] = id }
        for (i, v) in f { let u = UInt16(bitPattern: Int16(clamping: v)); b[i] = UInt8(u & 0xFF); b[i + 1] = UInt8(u >> 8) }
        return Data(b)
    }
    static func value(_ d: Data, _ o: Int) -> UInt64 {
        var v: UInt64 = 0
        for k in 0..<5 { v |= UInt64(d[o + 1 + k]) << (8 * UInt64(k)) }
        return v
    }
    static func repeated(_ d: Data, _ o: Int) -> Bool {
        let base = Array(d[(o + 1)..<(o + 6)])
        return (0..<3).allSatisfy { Array(d[(o + 1 + $0 * 5)..<(o + 6 + $0 * 5)]) == base }
    }

    static func main() {
        precondition(PadMotion.decode(frame([48: 32767]), kind: .standard) != nil)
        precondition(PadMotion.decode(frame([48: 32767], count: 80), kind: .standard) != nil)
        precondition(PadMotion.decode(frame([48: 32767], count: 62), kind: .standard) == nil)
        precondition(PadMotion.decode(frame([48: 32767], count: 81), kind: .standard) == nil)
        precondition(PadMotion.decode(frame([48: 32767], id: 0x09), kind: .standard) != nil)
        precondition(PadMotion.decode(frame([48: 32767]), kind: .compact) == nil)
        precondition(PadMotion.decode(Data(), kind: .standard) == nil)
        precondition(PadMotion.decode(frame([:], count: 64), kind: .standard) == nil)

        let full = PadMotion.decode(frame([48: 32767, 50: -32767, 52: 16384, 54: 32767, 56: -32767, 58: 1000]), kind: .standard)!
        precondition(eq(full.accel.x, 8 * 9.80665) && eq(full.accel.y, -(8 * 9.80665)) && eq(full.accel.z, 8 * 9.80665 / 2))
        precondition(eq(full.gyro.x, 2000) && eq(full.gyro.y, -2000) && eq(full.gyro.z, 2000 * 1000 / 32767))

        let padded = Data([9]) + frame([48: 4096])
        precondition(PadMotion.decode(padded.dropFirst(), kind: .standard) != nil)
        var zero = MotionZero()
        let still = PadMotion(accel: SIMD3(0,0,9.8), gyro: SIMD3(1,0,-1))
        for _ in 0..<59 { precondition(zero.add(still) == nil) }
        precondition(zero.add(full) == nil && zero.count == 0)
        for _ in 0..<59 { precondition(zero.add(still) == nil) }
        precondition(zero.add(still) == still.gyro)
        RetryPlan.test()
        MotionGate.test()
        var p = MotorPlan()
        precondition(p.poll(at: 0, writable: true) == nil)
        p.set(low: 65535, high: 0, at: 0, duration: 1)
        let d0 = p.poll(at: 0, writable: true)!
        precondition(d0.count == 33 && d0[0] == 0x00 && d0[1] == 0x50 && d0[17] == 0x50)
        precondition(value(d0, 1) == (385 | 192 << 10 | 481 << 20) && value(d0, 17) == 0)
        for kind in [PadKind.left, .right] {
            precondition(MotorPlan.transport(d0,model:kind,limit:16) == nil)
            let short = MotorPlan.transport(d0,model:kind,limit:20)!
            let padded = MotorPlan.transport(d0,model:kind,limit:42)!
            precondition(short.count == 17 && short == Data(d0.prefix(17)))
            precondition(padded.count == 42 && padded.starts(with:short) && padded.dropFirst(17).allSatisfy { $0 == 0 })
        }
        precondition(MotorPlan.transport(d0,model:.pro,limit:32) == nil)
        precondition(MotorPlan.transport(d0,model:.pro,limit:33) == d0)
        print("PASS: left/right Joy-Con single motor packets and Pro dual motor MTU limits")
        precondition(repeated(d0, 1) && repeated(d0, 17))
        precondition(p.poll(at: 0.01, writable: true) == nil)
        let d1 = p.poll(at: 0.02, writable: true)!
        precondition(d1[1] == 0x51 && d1[17] == 0x51 && value(d1, 1) == (385 | 192 << 10 | 481 << 20))

        precondition(p.poll(at: 5, writable: false) == nil)
        p.set(low: 0, high: 21845, at: 5, duration: 1)
        precondition(p.poll(at: 5, writable: false) == nil)
        let d2 = p.poll(at: 5.1, writable: true)!
        precondition(d2[1] == 0x52 && value(d2, 1) == 0 && value(d2, 17) == (385 | 64 << 10 | 481 << 20))

        p.set(low: 40000, high: 40000, at: 5.21, duration: 10)
        precondition(p.poll(at: 5.21, writable: true) != nil)
        p.set(low: 0, high: 0, at: 5.213, duration: 10)
        let st = p.poll(at: 5.213, writable: true)!
        precondition(value(st, 1) == 0 && value(st, 17) == 0)
        precondition(p.poll(at: 5.22, writable: true) == nil)

        var q = MotorPlan()
        q.set(low: 1, high: 2, at: 0, duration: 0.04)
        precondition(q.poll(at: 0.02, writable: true) != nil)
        let ex = q.poll(at: 0.04, writable: true)!
        precondition(value(ex, 1) == 0 && value(ex, 17) == 0)
        precondition(q.poll(at: 0.05, writable: true) == nil && q.poll(at: 9, writable: true) == nil)

        var r = MotorPlan()
        r.set(low: 300, high: 300, at: 0, duration: 0.02)
        precondition(r.poll(at: 0, writable: true) != nil)
        precondition(r.poll(at: 1, writable: false) == nil)
        let late = r.poll(at: 1.5, writable: true)!
        precondition(value(late, 1) == 0 && value(late, 17) == 0 && r.poll(at: 2, writable: true) == nil)

        var t = MotorPlan()
        t.set(low: 900, high: 900, at: 0, duration: 1000)
        var seqs: [UInt8] = []
        for i in 0..<17 {
            let d = t.poll(at: Double(i) * 0.02, writable: true)!
            seqs.append(d[1] & 0x0F)
            precondition(d.count == 33 && d[1] & 0xF0 == 0x50 && d[17] == d[1])
        }
        print("PASS: BLE motion, calibration, cadence, retries, motor waveform, expiry and backpressure")
        precondition(seqs == (0..<16).map { UInt8($0) } + [0])
    }
}


extension RetryPlan {
    static func test() {
        precondition(zip(schedule, schedule.dropFirst()).allSatisfy { $0.0 < $0.1 },
                     "退避必须严格递增")
        precondition(healthyFloor >= 10, "健康窗口不得少于 10 s")
        precondition(schedule.count == 3, "最多 3 次")

        // 1) 三次后耗尽
        var plan = RetryPlan()
        precondition(plan.nextDelay(at: 0, wasLive: false) == 0.25)
        precondition(plan.nextDelay(at: 0.5, wasLive: false) == 0.75)
        precondition(plan.nextDelay(at: 1.5, wasLive: false) == 1.5)
        precondition(plan.nextDelay(at: 3.5, wasLive: false) == nil, "第 4 次必须放弃")
        precondition(plan.nextDelay(at: 4.5, wasLive: true) == nil, "短掉线不得返还预算")
        precondition(plan.consumed == 3)

        // 2) 短连循环：每次 live 仅 2 s 就掉，只能重试 3 次
        var flappy = RetryPlan()
        var now = 0.0
        var granted: [Double] = []
        for _ in 0..<12 {
            flappy.healthy(at: now)
            flappy.healthy(at: now + 2)
            now += 2
            guard let delay = flappy.nextDelay(at: now, wasLive: true) else { break }
            granted.append(delay)
            now += delay
        }
        precondition(granted == [0.25, 0.75, 1.5], "短连循环只能重试 3 次")
        precondition(flappy.nextDelay(at: now, wasLive: true) == nil)

        // 3) 连续正常满 10 s 才重置
        var steady = RetryPlan()
        _ = steady.nextDelay(at: 0, wasLive: false)
        _ = steady.nextDelay(at: 0.25, wasLive: false)
        _ = steady.nextDelay(at: 1, wasLive: false)
        precondition(steady.nextDelay(at: 2.5, wasLive: false) == nil)
        steady.healthy(at: 3)
        steady.healthy(at: 12.9)
        precondition(steady.nextDelay(at: 13, wasLive: false) == nil, "9.9 s 不足以重置")
        steady.healthy(at: 14)
        steady.healthy(at: 23.9)
        precondition(steady.nextDelay(at: 24, wasLive: false) == nil, "9.9 s 仍不足以重置")
        steady.healthy(at: 25)
        steady.healthy(at: 35)
        precondition(steady.nextDelay(at: 35.5, wasLive: false) == 0.25, "满 10 s 应重置")
        precondition(steady.nextDelay(at: 36, wasLive: false) == 0.75)
        precondition(steady.nextDelay(at: 36.5, wasLive: false) == 1.5)

        // 4) 长时间稳定后掉线，调用方未及时轮询 healthy(at:) 也能结算
        var drop = RetryPlan()
        _ = drop.nextDelay(at: 0, wasLive: false)
        _ = drop.nextDelay(at: 1, wasLive: false)
        drop.healthy(at: 2)
        precondition(drop.nextDelay(at: 12.5, wasLive: true) == 0.25, "掉线时按 wasLive 结算")
        precondition(drop.nextDelay(at: 13, wasLive: true) == 0.75)
        precondition(drop.nextDelay(at: 14, wasLive: true) == 1.5)
        precondition(drop.nextDelay(at: 16, wasLive: true) == nil)

        // 5) 从未 live 的连接失败不结算健康窗口（保守，防止误返还）
        var cold = RetryPlan()
        _ = cold.nextDelay(at: 0, wasLive: false)
        cold.healthy(at: 0.1)
        precondition(cold.nextDelay(at: 11, wasLive: false) == 0.75)
    }
}


extension MotionGate {
    static func test() {
        // 125 Hz 输入、100 Hz 主机：每秒恰好 100 帧，且不在同一输入周期内连发。
        do {
            var gate = MotionGate()
            let inputHz = 125.0
            let seconds = 4
            let sampleCount = Int(inputHz) * seconds
            var forwarded = 0
            var perSecond = [Int](repeating: 0, count: seconds)
            var previous: Double?
            var smallestGap = Double.infinity
            for i in 0...sampleCount {
                let now = Double(i) / inputHz
                guard gate.allow(at: now, hz: 100) else { continue }
                forwarded += 1
                if let previous { smallestGap = min(smallestGap, now - previous) }
                previous = now
                let second = Int(now)
                if second < seconds { perSecond[second] += 1 }
            }
            precondition(forwarded == 401, "125 Hz 输入 100 Hz 输出应转发 401 帧，实测 \(forwarded)")
            precondition(perSecond == [100, 100, 100, 100], "每秒应转发 100 帧，实测 \(perSecond)")
            precondition(smallestGap > 1 / inputHz - 1e-6, "同一输入周期内重复转发，最小间隔 \(smallestGap)")
        }

        // 输入与目标同频时每帧都通过。
        do {
            var gate = MotionGate()
            var forwarded = 0
            for i in 0...200 {
                if gate.allow(at: Double(i) / 100, hz: 100) { forwarded += 1 }
            }
            precondition(forwarded == 201, "100 Hz 输入 100 Hz 输出应全部转发，实测 \(forwarded)")
        }

        // 同一时间不重复、频率变化立即复位。
        do {
            var gate = MotionGate()
            precondition(gate.allow(at: 100, hz: 200), "首帧应转发")
            precondition(!gate.allow(at: 100, hz: 200), "同一时间不能重复通过")
            precondition(!gate.allow(at: 100.002, hz: 200), "200 Hz 下 2 ms 内不应再转发")
            precondition(gate.allow(at: 100.002, hz: 100), "频率变化应立刻重置")
            precondition(!gate.allow(at: 100.002, hz: 100), "重置后同一时间仍不能重复通过")
            precondition(!gate.allow(at: 100.005, hz: 100), "100 Hz 下 3 ms 内不应再转发")
            precondition(gate.allow(at: 100.012, hz: 100), "满一个周期后应转发")
        }

        // 0 禁用并复位，之后重新启用立刻生效。
        do {
            var gate = MotionGate()
            precondition(gate.allow(at: 50, hz: 100), "首帧应转发")
            precondition(!gate.allow(at: 50.02, hz: 0), "0 Hz 必须禁用")
            precondition(!gate.allow(at: 50.03, hz: 0), "0 Hz 持续禁用")
            precondition(gate.hz == 0, "禁用后 hz 应为 0")
            precondition(gate.allow(at: 50.031, hz: 100), "从 0 恢复后应立刻转发")
            precondition(!gate.allow(at: 50.032, hz: 100), "恢复后仍按 100 Hz 节流")
        }

        // 超长停顿：只放行一帧，之后按新节奏转发，不补发积压。
        do {
            var gate = MotionGate()
            precondition(gate.allow(at: 0, hz: 100), "首帧应转发")
            var forwarded = 1
            for i in 1...10 {
                if gate.allow(at: Double(i) * 0.005, hz: 100) { forwarded += 1 }
            }
            precondition(forwarded == 6, "200 Hz 输入 100 Hz 输出前 50 ms 应转发 6 帧，实测 \(forwarded)")

            let resume = 500.0
            precondition(gate.allow(at: resume, hz: 100), "长停顿后的第一帧应转发")
            precondition(!gate.allow(at: resume + 0.005, hz: 100), "长停顿后不应在一个周期内补发")
            var afterPause = 1
            var t = resume
            while t < resume + 0.1 {
                t += 0.0025
                if gate.allow(at: t, hz: 100) { afterPause += 1 }
            }
            precondition((10...11).contains(afterPause), "长停顿后 0.1 s 内发了 \(afterPause) 帧，应约为 10 帧")
        }

        // 时间倒退：不通过，时钟恢复后继续工作。
        do {
            var gate = MotionGate()
            precondition(gate.allow(at: 10, hz: 100), "首帧应转发")
            precondition(!gate.allow(at: 9.5, hz: 100), "倒退的时间不能转发")
            precondition(!gate.allow(at: 9.99, hz: 100), "倒退的时间不能转发")
            precondition(!gate.allow(at: 10, hz: 100), "同一时间不能重复通过")
            precondition(!gate.allow(at: 10.005, hz: 100), "未满一个周期不应转发")
            precondition(gate.allow(at: 10.01, hz: 100), "时钟恢复后应继续转发")
        }

        // 上限 200 Hz：请求 4000 Hz 被夹到 200 Hz。
        do {
            var gate = MotionGate()
            var forwarded = 0
            var previous: Double?
            var smallestGap = Double.infinity
            for i in 0...2000 {
                let now = Double(i) / 1000
                guard gate.allow(at: now, hz: 4000) else { continue }
                forwarded += 1
                if let previous { smallestGap = min(smallestGap, now - previous) }
                previous = now
            }
            precondition(gate.hz == MotionGate.maximumHz, "请求 4000 Hz 应被夹到 200 Hz，实测 \(gate.hz)")
            precondition(forwarded == 401, "200 Hz 上限下 2 s 应转发 401 帧，实测 \(forwarded)")
            precondition(smallestGap > 0.005 - 1e-6, "超过 200 Hz 转发，最小间隔 \(smallestGap)")
        }
    }
}
