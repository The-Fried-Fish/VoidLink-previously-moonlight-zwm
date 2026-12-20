import SwiftUI

struct PlayerCard: View {
    let number: Int
    let pad: PlayerPad

    private let bg = Color(red: 0.07, green: 0.10, blue: 0.15)
    private let panel = Color(red: 0.14, green: 0.19, blue: 0.26)
    private let line = Color(red: 0.25, green: 0.33, blue: 0.43)
    private let mint = Color(red: 0.42, green: 0.92, blue: 0.76)
    private let amber = Color(red: 0.98, green: 0.62, blue: 0.30)
    private let blue = Color(red: 0.38, green: 0.64, blue: 0.98)
    private let ink = Color(red: 0.60, green: 0.69, blue: 0.79)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            sticks
            diamonds
            secondary
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(line.opacity(0.75), lineWidth: 1))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("P\(number)")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundColor(bg)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(mint))
            Text(pad.title.isEmpty ? "未命名手柄" : pad.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text("\(pad.ids.count) 台")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(ink)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(panel))
        }
    }

    private var sticks: some View {
        HStack(alignment: .top, spacing: 10) {
            stick("左摇杆", pad.frame.left, mint)
            stick("右摇杆", pad.frame.right, amber)
        }
    }

    private func stick(_ name: String, _ v: SIMD2<Double>, _ tint: Color) -> some View {
        let idle = v.x == 0 && v.y == 0
        return VStack(spacing: 5) {
            StickDisc(vector: v, tint: tint, ring: line)
                .frame(height: 84)
            HStack(spacing: 5) {
                Text(name)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(ink)
                Text("X\(pct(v.x)) Y\(pct(v.y))")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(idle ? ink.opacity(0.55) : tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private var diamonds: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            grid(.up, .left, .right, .down, glyph: "十字", tint: mint)
            grid(.x, .y, .a, .b, glyph: "ABXY", tint: amber)
            Spacer(minLength: 0)
        }
    }

    private func grid(_ up: ProButton, _ left: ProButton, _ right: ProButton,
                      _ down: ProButton, glyph: String, tint: Color) -> some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Color.clear.frame(width: 30, height: 26)
                cell(up, tint)
                Color.clear.frame(width: 30, height: 26)
            }
            GridRow {
                cell(left, tint)
                Text(glyph)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundColor(ink.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 30, height: 26)
                cell(right, tint)
            }
            GridRow {
                Color.clear.frame(width: 30, height: 26)
                cell(down, tint)
                Color.clear.frame(width: 30, height: 26)
            }
        }
    }

    private func cell(_ b: ProButton, _ tint: Color) -> some View {
        let on = pad.frame.keys.contains(b)
        return Text(b.label)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: 30, height: 26)
            .foregroundColor(on ? bg : ink)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(on ? tint : panel))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(on ? tint : line, lineWidth: 1))
    }

    private func key(_ b: ProButton, _ tint: Color) -> some View {
        let on = pad.frame.keys.contains(b)
        return Text(b.label)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity, minHeight: 22)
            .foregroundColor(on ? bg : ink)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(on ? tint : panel))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(on ? tint : line, lineWidth: 1))
    }

    private var secondary: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) { ForEach([ProButton.l, .r, .zl, .zr], id: \.self) { key($0, blue) } }
            HStack(spacing: 4) { ForEach([ProButton.ls, .rs, .minus, .plus, .home, .capture], id: \.self) { key($0, mint) } }
            HStack(spacing: 4) { ForEach([ProButton.c, .gl, .gr], id: \.self) { key($0, amber) } }
        }
    }

    private func pct(_ value: Double) -> String {
        let n = Int((min(max(value, -1), 1) * 100).rounded())
        return n > 0 ? "+\(n)%" : "\(n)%"
    }
}

private struct StickDisc: View {
    let vector: SIMD2<Double>
    let tint: Color
    let ring: Color

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let r = d / 2
            let knob = max(10, d * 0.24)
            ZStack {
                Circle().fill(Color.white.opacity(0.04))
                Circle().strokeBorder(ring, lineWidth: 1)
                Circle().strokeBorder(ring.opacity(0.45), lineWidth: 1).padding(d * 0.20)
                Path { p in
                    p.move(to: CGPoint(x: r, y: 0))
                    p.addLine(to: CGPoint(x: r, y: d))
                    p.move(to: CGPoint(x: 0, y: r))
                    p.addLine(to: CGPoint(x: d, y: r))
                }
                .stroke(ring.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                Circle()
                    .fill(tint)
                    .frame(width: knob, height: knob)
                    .offset(x: CGFloat(clamp(vector.x)) * (r - knob / 2) * 0.92,
                            y: CGFloat(-clamp(vector.y)) * (r - knob / 2) * 0.92)
                    .shadow(color: tint.opacity(0.65), radius: 5)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func clamp(_ v: Double) -> Double { min(max(v, -1), 1) }
}
