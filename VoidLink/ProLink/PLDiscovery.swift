import Foundation

extension PadKind {

    private enum Switch2 {
        static let companyLow: UInt8 = 0x53
        static let companyHigh: UInt8 = 0x05
        static let vendorLow: UInt8 = 0x7E
        static let vendorHigh: UInt8 = 0x05
        static let pidLeft: UInt16 = 0x2067
        static let pidRight: UInt16 = 0x2066
        static let pidPro: UInt16 = 0x2069
        static let minimumLength = 9
    }

    private static let exactNames: [String: PadKind] = [
        "Joy-Con 2 (L)": .left,
        "Joy-Con 2 (R)": .right,
        "JoyCon2-L": .left,
        "JoyCon2-R": .right,
        "Nintendo Switch 2 Pro Controller": .pro,
        "Switch 2 Pro Controller": .pro,
        "JoyCon 2 (L)": .left,
        "JoyCon 2 (R)": .right,
        "Pro Controller 2": .pro
    ]

    private static let exactNamesLowercased: [String: PadKind] = Dictionary(
        uniqueKeysWithValues: exactNames.map { ($0.key.lowercased(), $0.value) }
    )

    private static let legacyNames: Set<String> = [
        "Joy-Con",
        "Joy-Con (L)",
        "Joy-Con (R)",
        "Joy-Con (L) (Left)",
        "Joy-Con (R) (Right)",
        "JoyCon-L",
        "JoyCon-R",
        "Pro Controller",
        "Nintendo Switch Pro Controller"
    ]

    private static let legacyNamesLowercased: Set<String> = Set(legacyNames.map { $0.lowercased() })

    static func match(_ bytes: Data?, name: String?, hint: PadKind?) -> PadKind? {
        let data = bytes ?? Data()
        let start = data.startIndex
        let count = data.count

        func byte(_ offset: Int) -> UInt8 { data[start + offset] }

        if count >= Switch2.minimumLength {
            guard byte(0) == Switch2.companyLow,
                  byte(1) == Switch2.companyHigh,
                  byte(5) == Switch2.vendorLow,
                  byte(6) == Switch2.vendorHigh else { return nil }
            let pid = UInt16(byte(7)) | (UInt16(byte(8)) << 8)
            if pid == Switch2.pidLeft { return .left }
            if pid == Switch2.pidRight { return .right }
            if pid == Switch2.pidPro { return .pro }
            return nil
        }

        if count >= 1, byte(0) != Switch2.companyLow { return nil }
        if count >= 2, byte(1) != Switch2.companyHigh { return nil }

        if let hint = hint { return hint }
        return matchName(name)
    }

    private static func matchName(_ name: String?) -> PadKind? {
        guard let raw = name else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if legacyNames.contains(trimmed) { return nil }
        if let kind = exactNames[trimmed] { return kind }
        let lowered = trimmed.lowercased()
        if legacyNamesLowercased.contains(lowered) { return nil }
        return exactNamesLowercased[lowered]
    }

    #if JOY_TEST
    static func scanTests() {
        func manufacturer(
            pid: UInt16,
            company: (UInt8, UInt8) = (Switch2.companyLow, Switch2.companyHigh),
            vendor: (UInt8, UInt8) = (Switch2.vendorLow, Switch2.vendorHigh)
        ) -> Data {
            var bytes: [UInt8] = [company.0, company.1, 0x01, 0x00, 0x00, vendor.0, vendor.1, 0x00, 0x00]
            bytes[7] = UInt8(pid & 0xFF)
            bytes[8] = UInt8(pid >> 8)
            return Data(bytes)
        }

        let short = Data([0x53, 0x05])

        precondition(manufacturer(pid: Switch2.pidLeft).count == Switch2.minimumLength, "fixture must be full length")

        // Full manufacturer data decides the kind.
        precondition(match(manufacturer(pid: 0x2067), name: nil, hint: nil) == .left, "pid 2067 is left")
        precondition(match(manufacturer(pid: 0x2066), name: nil, hint: nil) == .right, "pid 2066 is right")
        precondition(match(manufacturer(pid: 0x2069), name: nil, hint: nil) == .pro, "pid 2069 is pro")

        // Full data is authoritative: name and hint never override it.
        precondition(match(manufacturer(pid: 0x2067), name: "Joy-Con 2 (R)", hint: .pro) == .left, "data beats name and hint")
        precondition(match(manufacturer(pid: 0x2009), name: "Joy-Con 2 (L)", hint: .left) == nil, "unknown pid is rejected")
        precondition(match(manufacturer(pid: 0x2006), name: "Joy-Con (L)", hint: nil) == nil, "gen1 pid is rejected")
        precondition(match(manufacturer(pid: 0x2066, company: (0x4C, 0x00)), name: "Pro Controller 2", hint: .pro) == nil, "foreign company is rejected")
        precondition(match(manufacturer(pid: 0x2069, vendor: (0x7E, 0x06)), name: "Pro Controller 2", hint: .pro) == nil, "wrong vid is rejected")
        precondition(match(Data([0x53, 0x05, 0x01, 0x00, 0x00, 0x7E, 0x05, 0x20, 0x67]), name: "Joy-Con 2 (L)", hint: .left) == nil, "big endian pid is rejected")

        // Short data: exact names.
        precondition(match(nil, name: "Joy-Con 2 (L)", hint: nil) == .left, "exact left name")
        precondition(match(nil, name: "Joy-Con 2 (R)", hint: nil) == .right, "exact right name")
        precondition(match(nil, name: "JoyCon2-L", hint: nil) == .left, "left alias")
        precondition(match(nil, name: "JoyCon2-R", hint: nil) == .right, "right alias")
        precondition(match(nil, name: "Nintendo Switch 2 Pro Controller", hint: nil) == .pro, "exact pro name")
        precondition(match(nil, name: "Pro Controller 2", hint: nil) == .pro, "pro alias")
        precondition(match(nil, name: "  Joy-Con 2 (R) ", hint: nil) == .right, "names are trimmed")
        precondition(match(nil, name: "joy-con 2 (l)", hint: nil) == .left, "names ignore case")

        // Short data: dedicated UUID hint wins over the name.
        precondition(match(short, name: nil, hint: .right) == .right, "hint alone is enough")
        precondition(match(short, name: "Joy-Con 2 (L)", hint: .pro) == .pro, "hint beats name")
        precondition(match(short, name: nil, hint: nil) == nil, "nintendo company alone is not enough")

        // Short data: non Nintendo company is rejected even with a hint or name.
        precondition(match(Data([0x4C, 0x00]), name: "Joy-Con 2 (L)", hint: .left) == nil, "foreign company short rejects")
        precondition(match(Data([0x4C]), name: nil, hint: .pro) == nil, "single foreign byte rejects")

        // First generation names never match.
        precondition(match(nil, name: "Joy-Con (L)", hint: nil) == nil, "gen1 left name rejects")
        precondition(match(nil, name: "Joy-Con (R)", hint: nil) == nil, "gen1 right name rejects")
        precondition(match(nil, name: "Pro Controller", hint: nil) == nil, "gen1 pro name rejects")
        precondition(match(nil, name: "Nintendo Switch Pro Controller", hint: nil) == nil, "gen1 long pro name rejects")
        precondition(match(nil, name: "JoyCon-L", hint: nil) == nil, "gen1 alias rejects")
        precondition(match(short, name: "Pro Controller", hint: nil) == nil, "gen1 name rejects with nintendo company")

        precondition(match(nil, name: nil, hint: nil) == nil, "nothing to match")
        precondition(match(Data(), name: "", hint: nil) == nil, "empty inputs")

        // Data slices with a non zero start index.
        let fullSlice = (Data([0xAA, 0xBB]) + manufacturer(pid: 0x2066)).dropFirst(2)
        precondition(fullSlice.startIndex == 2 && fullSlice.count == Switch2.minimumLength, "full slice fixture")
        precondition(match(fullSlice, name: "Joy-Con 2 (L)", hint: .left) == .right, "slice full data")

        let shortSlice = (Data([0x99]) + short).dropFirst(1)
        precondition(shortSlice.startIndex == 1 && shortSlice.count == 2, "short slice fixture")
        precondition(match(shortSlice, name: "Pro Controller 2", hint: nil) == .pro, "short slice name")
        precondition(match(shortSlice, name: nil, hint: .left) == .left, "short slice hint")

        let foreignSlice = (Data([0x00]) + Data([0x4C, 0x00])).dropFirst(1)
        precondition(foreignSlice.startIndex == 1, "foreign slice fixture")
        precondition(match(foreignSlice, name: "Joy-Con 2 (R)", hint: .right) == nil, "foreign slice rejects")
    }
    #endif
}
