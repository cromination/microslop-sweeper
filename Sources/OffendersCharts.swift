// SPDX-License-Identifier: GPL-3.0-or-later
//
// Interactive circle charts for "The Worst Offenders": a donut and a set of
// Activity-style rings. Hover a slice or ring to highlight it; click to keep
// it highlighted. Drawn with SwiftUI shapes so they work on macOS 13 (Swift
// Charts' pie charts need macOS 14).

import SwiftUI

struct ChartSlice: Identifiable, Equatable {
    let id: String
    let label: String
    let value: Double
    let color: Color
    let detail: String
}

enum OffenderPalette {
    static let colors: [Color] = [
        Color(red: 0.93, green: 0.41, blue: 0.29),   // coral
        Color(red: 0.25, green: 0.67, blue: 0.93),   // sky
        Color(red: 0.49, green: 0.77, blue: 0.29),   // lime
        Color(red: 0.96, green: 0.73, blue: 0.20),   // amber
        Color(red: 0.62, green: 0.45, blue: 0.96),   // violet
        Color(red: 0.93, green: 0.35, blue: 0.63),   // pink
    ]
    static let other = Color.white.opacity(0.35)

    /// A stable colour per app name, the same on every card
    static func color(for name: String, in ranking: [String]) -> Color {
        if let i = ranking.firstIndex(of: name) { return colors[i % colors.count] }
        return other
    }
}

// MARK: - Arc shape

/// An arc of a ring from `start` to `end` (fractions of a full turn,
/// clockwise from the top). Animatable, so it can sweep in.
struct RingArc: Shape {
    var start: Double
    var end: Double
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, end) }
        set { start = newValue.first; end = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let radius = min(rect.width, rect.height) / 2 - inset
        guard radius > 0, end > start else { return p }
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
                 startAngle: .degrees(start * 360 - 90), endAngle: .degrees(end * 360 - 90),
                 clockwise: false)
        return p
    }
}

/// Angle (0...1, clockwise from the top) and distance of a point from the
/// centre of a square of the given size.
private func polar(_ point: CGPoint, size: CGFloat) -> (fraction: Double, distance: CGFloat) {
    let dx = point.x - size / 2
    let dy = point.y - size / 2
    var degrees = atan2(Double(dy), Double(dx)) * 180 / .pi + 90
    if degrees < 0 { degrees += 360 }
    return (degrees / 360, sqrt(dx * dx + dy * dy))
}

// MARK: - Donut

struct DonutChart<Center: View>: View {
    let slices: [ChartSlice]
    @Binding var selection: String?
    let lineWidth: CGFloat
    let center: () -> Center

    @State private var progress: Double = 0
    @State private var pinned: String?

    // Written out: with private @State, the automatic initializer would be
    // private and unusable from other files
    init(slices: [ChartSlice], selection: Binding<String?>, lineWidth: CGFloat = 34,
         @ViewBuilder center: @escaping () -> Center) {
        self.slices = slices
        self._selection = selection
        self.lineWidth = lineWidth
        self.center = center
    }

    private var total: Double { max(slices.reduce(0) { $0 + $1.value }, 0.0001) }

    /// (start, end) fraction for each slice, with a small gap between them
    private var ranges: [(slice: ChartSlice, start: Double, end: Double)] {
        var result: [(ChartSlice, Double, Double)] = []
        var cursor = 0.0
        let gap = slices.count > 1 ? 0.006 : 0
        for slice in slices {
            let width = slice.value / total
            result.append((slice, cursor, max(cursor, cursor + width - gap)))
            cursor += width
        }
        return result.map { (slice: $0.0, start: $0.1, end: $0.2) }
    }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.08), lineWidth: lineWidth)
                    .padding(lineWidth / 2)
                ForEach(ranges, id: \.slice.id) { item in
                    let isSelected = selection == item.slice.id
                    RingArc(start: item.start * progress, end: item.end * progress,
                            inset: lineWidth / 2)
                        .stroke(item.slice.color,
                                style: StrokeStyle(lineWidth: isSelected ? lineWidth * 1.28 : lineWidth, lineCap: .butt))
                        .opacity(selection == nil || isSelected ? 1 : 0.45)
                        .shadow(color: isSelected ? item.slice.color.opacity(0.6) : .clear, radius: 12)
                        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selection)
                }
                center()
                    .frame(width: size - lineWidth * 2.6)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    selection = slice(at: point, size: size) ?? pinned
                case .ended:
                    selection = pinned
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                let hit = slice(at: value.location, size: size)
                pinned = (hit == pinned) ? nil : hit
                selection = pinned
            })
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            withAnimation(.easeOut(duration: 1.1).delay(0.15)) { progress = 1 }
        }
    }

    private func slice(at point: CGPoint, size: CGFloat) -> String? {
        let (fraction, distance) = polar(point, size: size)
        let outer = size / 2 + 6
        let inner = size / 2 - lineWidth * 1.4
        guard distance <= outer, distance >= inner else { return nil }
        return ranges.first { fraction >= $0.start && fraction < $0.end + 0.006 }?.slice.id
    }
}

// MARK: - Radial rings (one ring per app, like Activity rings)

struct RadialRings<Center: View>: View {
    /// Outermost first. Each ring's length is its value relative to the largest.
    let rings: [ChartSlice]
    @Binding var selection: String?
    let lineWidth: CGFloat
    let spacing: CGFloat
    let center: () -> Center

    @State private var progress: Double = 0
    @State private var pinned: String?

    init(rings: [ChartSlice], selection: Binding<String?>, lineWidth: CGFloat = 22, spacing: CGFloat = 6,
         @ViewBuilder center: @escaping () -> Center) {
        self.rings = rings
        self._selection = selection
        self.lineWidth = lineWidth
        self.spacing = spacing
        self.center = center
    }

    private var maxValue: Double { max(rings.map(\.value).max() ?? 1, 0.0001) }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                ForEach(Array(rings.enumerated()), id: \.element.id) { index, ring in
                    let inset = lineWidth / 2 + CGFloat(index) * (lineWidth + spacing)
                    let isSelected = selection == ring.id
                    // track
                    RingArc(start: 0, end: 1, inset: inset)
                        .stroke(ring.color.opacity(0.16), lineWidth: lineWidth)
                    // value, scaled so the largest ring is 90% of a turn
                    RingArc(start: 0, end: ring.value / maxValue * 0.9 * progress, inset: inset)
                        .stroke(ring.color, style: StrokeStyle(lineWidth: isSelected ? lineWidth * 1.18 : lineWidth, lineCap: .round))
                        .opacity(selection == nil || isSelected ? 1 : 0.45)
                        .shadow(color: isSelected ? ring.color.opacity(0.7) : .clear, radius: 10)
                        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selection)
                }
                center()
                    .frame(width: max(size - CGFloat(rings.count) * (lineWidth + spacing) * 2 - 12, 60))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): selection = ring(at: point, size: size) ?? pinned
                case .ended: selection = pinned
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                let hit = ring(at: value.location, size: size)
                pinned = (hit == pinned) ? nil : hit
                selection = pinned
            })
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            withAnimation(.easeOut(duration: 1.2).delay(0.15)) { progress = 1 }
        }
    }

    private func ring(at point: CGPoint, size: CGFloat) -> String? {
        let (_, distance) = polar(point, size: size)
        let fromEdge = size / 2 - distance
        guard fromEdge >= -4 else { return nil }
        let index = Int(fromEdge / (lineWidth + spacing))
        return rings.indices.contains(index) ? rings[index].id : nil
    }
}

// MARK: - Numbers that count up

struct CountUpText: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var decimals = 0

    var body: some View {
        Text(decimals == 0 ? "\(Int(value.rounded()))" : String(format: "%.\(decimals)f", value))
            .monospacedDigit()
    }
}

struct CountUp: View {
    let target: Double
    let decimals: Int
    let delay: Double
    @State private var shown: Double = 0

    init(target: Double, decimals: Int = 0, delay: Double = 0.2) {
        self.target = target
        self.decimals = decimals
        self.delay = delay
    }

    var body: some View {
        CountUpText(value: shown, decimals: decimals)
            .onAppear {
                withAnimation(.easeOut(duration: 1.3).delay(delay)) { shown = target }
            }
    }
}

// MARK: - App badge (no app icon: the apps have been removed)

struct OffenderBadge: View {
    let app: AppOffense
    let color: Color
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [color, color.opacity(0.65)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .stroke(Color.white.opacity(0.35), lineWidth: max(1, size / 28))
            Text(app.initial)
                .font(.system(size: size * 0.46, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.white)
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(0.5), radius: size / 6, y: size / 14)
    }
}
