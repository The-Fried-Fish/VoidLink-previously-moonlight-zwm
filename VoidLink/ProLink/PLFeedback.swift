import Foundation



struct PadMotion: Equatable {
    var accel: SIMD3<Float>
    var gyro: SIMD3<Float>

    init(accel: SIMD3<Float> = .zero, gyro: SIMD3<Float> = .zero) {
        self.accel = accel
        self.gyro = gyro
    }
}

extension PadMotion {
    static let standardMinLength = 63
    static let standardMaxLength = 80

    private static let accelOffset = 48
    private static let gyroOffset = 54

    // ±8 g 全量程映射到 m/s^2
    private static let accelScale = Float(8.0 * 9.80665 / 32767.0)
    // ±2000 dps 全量程映射到 deg/s
    private static let gyroScale = Float(2000.0 / 32767.0)

    static func decode(_ data: Data, kind: ReportKind) -> PadMotion? {
        switch kind {
        case .compact:
            return nil
        case .standard:
            guard data.count >= standardMinLength, data.count <= standardMaxLength else {
                return nil
            }
            guard
                let ax = readInt16LE(data, at: accelOffset),
                let ay = readInt16LE(data, at: accelOffset + 2),
                let az = readInt16LE(data, at: accelOffset + 4),
                let gx = readInt16LE(data, at: gyroOffset),
                let gy = readInt16LE(data, at: gyroOffset + 2),
                let gz = readInt16LE(data, at: gyroOffset + 4)
            else {
                return nil
            }

            guard ax != 0 || ay != 0 || az != 0 || gx != 0 || gy != 0 || gz != 0 else {
                return nil
            }

            return PadMotion(
                accel: SIMD3(
                    Float(ax) * accelScale,
                    Float(ay) * accelScale,
                    Float(az) * accelScale
                ),
                gyro: SIMD3(
                    Float(gx) * gyroScale,
                    Float(gy) * gyroScale,
                    Float(gz) * gyroScale
                )
            )
        }
    }

    private static func readInt16LE(_ data: Data, at offset: Int) -> Int16? {
        guard offset >= 0, offset <= data.count - 2 else { return nil }
        let start = data.startIndex + offset
        let low = UInt16(data[start])
        let high = UInt16(data[start + 1])
        return Int16(bitPattern: low | (high << 8))
    }
}

struct MotionZero {
    static let requiredFrames = 60
    static let gravity: Float = 9.80665

    private(set) var count: Int = 0
    private(set) var bias: SIMD3<Float>?

    var accelTolerance: Float
    var gyroTolerance: Float

    private var gyroSum: SIMD3<Float> = .zero

    init(accelTolerance: Float = 0.5, gyroTolerance: Float = 2.0) {
        self.accelTolerance = accelTolerance
        self.gyroTolerance = gyroTolerance
    }

    @discardableResult
    mutating func add(_ sample: PadMotion) -> SIMD3<Float>? {
        guard isStationary(sample) else {
            count = 0
            gyroSum = .zero
            return nil
        }

        gyroSum += sample.gyro
        count += 1

        guard count >= MotionZero.requiredFrames else { return nil }

        let averaged = gyroSum / Float(count)
        bias = averaged
        count = 0
        gyroSum = .zero
        return averaged
    }

    mutating func reset() {
        count = 0
        gyroSum = .zero
        bias = nil
    }

    func isStationary(_ sample: PadMotion) -> Bool {
        guard abs(magnitude(sample.accel) - MotionZero.gravity) <= accelTolerance else {
            return false
        }
        return magnitude(sample.gyro) <= gyroTolerance
    }

    private func magnitude(_ v: SIMD3<Float>) -> Float {
        (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
    }
}

// MARK: - MotorPlan

/// BLE 33-byte rumble frame: 0x00 + left block(16) + right block(16).
/// Each block: (0x50 | seq) followed by the same 40-bit little-endian value three times:
/// value = 385 | (amp << 10) | (481 << 20), amp = round(192 * x / 65535), amp 0 stops the motor.
struct MotorPlan {
    static let maxDuration: Double = 3
    static let minInterval: Double = 1 / 50
    static let packetSize = 33

    // Each Joy-Con has one motor, addressed by its own GATT characteristic.
    static func transport(_ raw:Data, model:PadKind, limit:Int) -> Data? {
        let count = model == .pro ? 33 : 17
        guard raw.count == packetSize && limit >= count else { return nil }
        var packet = Data(raw.prefix(count))
        if limit >= 42 { packet.append(Data(repeating:0,count:42-count)) }
        return packet
    }

    private var seq: UInt8 = 0
    private var lastSent: Double = -.infinity
    private var deadline: Double = -.infinity
    private var active = false
    private var pendingLow: UInt16 = 0
    private var pendingHigh: UInt16 = 0

    private var stopQueued = false

    init() {}

    /// Records the newest intent. Duration is clamped into 0...3 s; a zero span or a
    /// zero/zero request is an explicit stop, flushed once on the next writable poll.
    mutating func set(low: UInt16, high: UInt16, at now: Double, duration: Double) {
        let span = duration.isFinite ? min(max(duration, 0), Self.maxDuration) : 0

        guard span > 0, low != 0 || high != 0 else {
            active = false

            deadline = now
            stopQueued = true
            return
        }

        pendingLow = low
        pendingHigh = high

        active = true
        stopQueued = false
        deadline = now + span
    }

    /// Emits at most one frame per call. Non-zero frames are throttled to 50 Hz; expiry and
    /// explicit stops bypass the throttle and go out once, immediately, when the link is
    /// writable. Under back-pressure nothing is consumed and only the newest intent is kept;
    /// once the deadline has passed no non-zero frame can be produced.
    mutating func poll(at now: Double, writable: Bool) -> Data? {
        if active, now >= deadline {
            active = false

            stopQueued = true
        }

        guard writable else { return nil }

        if stopQueued {
            stopQueued = false

            return emit(left: 0, right: 0, at: now)
        }

        guard active, now < deadline else { return nil }
        guard now - lastSent + 1e-9 >= Self.minInterval else { return nil }


        return emit(left: pendingLow, right: pendingHigh, at: now)
    }

    private mutating func emit(left: UInt16, right: UInt16, at now: Double) -> Data {
        var packet = Data(capacity: Self.packetSize)
        packet.append(0x00)
        packet.append(Self.block(seq: seq, amplitude: Self.amplitude(left)))
        packet.append(Self.block(seq: seq, amplitude: Self.amplitude(right)))

        seq = (seq &+ 1) & 0x0F
        lastSent = now
        return packet
    }

    private static func amplitude(_ raw: UInt16) -> Int {
        guard raw != 0 else { return 0 }
        let scaled = (192 * Double(raw) / 65535).rounded()
        return min(max(Int(scaled), 0), 192)
    }

    private static func block(seq: UInt8, amplitude: Int) -> Data {
        let value: UInt64 = amplitude == 0 ? 0 : UInt64(385) | (UInt64(amplitude) << 10) | (UInt64(481) << 20)
        var block = Data(capacity: 16)
        block.append(UInt8(0x50) | (seq & 0x0F))
        for _ in 0..<3 {
            for shift in stride(from: 0, to: 40, by: 8) {
                block.append(UInt8((value >> UInt64(shift)) & 0xFF))
            }
        }
        return block
    }
}

struct RetryPlan {

    static let schedule: [Double] = [0.25, 0.75, 1.5]
    static let healthyFloor: Double = 10

    private(set) var consumed: Int = 0
    private var healthySince: Double?

    mutating func nextDelay(at now: Double, wasLive: Bool) -> Double? {
        if wasLive, let start = healthySince, now - start >= Self.healthyFloor {
            consumed = 0
        }
        healthySince = nil
        guard consumed < Self.schedule.count else { return nil }
        let delay = Self.schedule[consumed]
        consumed += 1
        return delay
    }

    mutating func healthy(at now: Double) {
        guard let start = healthySince else {
            healthySince = now
            return
        }
        guard now - start >= Self.healthyFloor else { return }
        consumed = 0
        healthySince = now
    }
}

struct MotionGate {
    static let maximumHz: UInt16 = 200

    private static let timeEpsilon: Double = 1e-9

    private(set) var hz: UInt16 = 0

    private var nextAllowed: Double = -Double.infinity

    private var lastForwarded: Double?

    mutating func allow(at now: Double, hz requestedHz: UInt16) -> Bool {
        let rate = min(requestedHz, Self.maximumHz)

        guard rate != 0 else {
            reset()
            return false
        }
        guard now.isFinite else { return false }

        if rate != hz {
            hz = rate
            nextAllowed = now
        }

        if let lastForwarded, now <= lastForwarded { return false }
        guard now + Self.timeEpsilon >= nextAllowed else { return false }

        let interval = 1.0 / Double(hz)
        lastForwarded = now
        nextAllowed += interval
        if nextAllowed <= now {
            nextAllowed = now + interval
        }
        return true
    }

    mutating func reset() {
        hz = 0
        nextAllowed = -Double.infinity
        lastForwarded = nil
    }
}
