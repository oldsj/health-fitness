import SwiftUI

/// One sample in seconds and meters. Speed is vertical, positive on the way up.
public struct BarPoint: Sendable {
    public let time: Double
    public let right: Double
    public let height: Double
    public let speed: Double

    public init(time: Double, right: Double, height: Double, speed: Double) {
        self.time = time
        self.right = right
        self.height = height
        self.speed = speed
    }
}

/// Use the same bounds when choosing a rep or putting sets side by side.
public struct BarScale: Sendable {
    let floorStart: Bool
    let low: Double
    let high: Double
    let side: Double

    public init(paths: [[BarPoint]], floorStart: Bool) {
        self.floorStart = floorStart
        let points = paths.joined()
        let bottom = points.lazy.map(\.height).min() ?? 0
        let top = points.lazy.map(\.height).max() ?? 1
        low = floorStart ? 0 : (bottom * 4).rounded(.down) / 4
        high = max(low + 0.25, (top * 4).rounded(.up) / 4 + (floorStart ? 0 : 0.05))
        side = max(0.01, points.lazy.map { abs($0.right) }.max() ?? 0)
    }
}

private func ink(_ index: Int) -> SurfaceStyle {
    switch index % 3 {
    case 0: .init(light: 0xEEB322, dark: 0xFFCA46, strongLight: 0xAB7400)
    case 1: .init(light: 0x387299, dark: 0x89BFDF)
    default: .init(light: 0x343D46, dark: 0xE1E8EB)
    }
}

private func marker(_ index: Int, at p: CGPoint, radius r: Double) -> Path {
    var path = Path()
    let box = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
    switch index % 3 {
    case 0: path.addEllipse(in: box)
    case 1:
        path.addLines([
            CGPoint(x: p.x, y: p.y - 1.2 * r), CGPoint(x: p.x + 1.2 * r, y: p.y),
            CGPoint(x: p.x, y: p.y + 1.2 * r), CGPoint(x: p.x - 1.2 * r, y: p.y),
        ])
        path.closeSubpath()
    default: path.addRect(box.insetBy(dx: 0.5, dy: 0.5))
    }
    return path
}

/// The key matches both the shape and the color at the end of a path.
public struct BarKey: View {
    let index: Int
    public init(_ index: Int) { self.index = index }

    public var body: some View {
        Canvas { context, size in
            let point = CGPoint(x: size.width / 2, y: size.height / 2)
            context.fill(marker(index, at: point, radius: 5), with: .style(ink(index)))
        }
        .frame(width: 13, height: 13)
        .accessibilityHidden(true)
    }
}

public struct BarPath: View {
    let paths: [[BarPoint]]
    let indices: [Int]
    let bounds: BarScale
    let enlarged: Bool
    let elapsed: Double?
    let miniature: Bool
    @ScaledMetric(relativeTo: .footnote) private var typeSize = 14.0

    public init(
        paths: [[BarPoint]], indices: [Int], bounds: BarScale, enlarged: Bool, elapsed: Double? = nil,
        miniature: Bool = false
    ) {
        self.paths = paths
        self.indices = indices
        self.bounds = bounds
        self.enlarged = enlarged
        self.elapsed = elapsed
        self.miniature = miniature
    }

    public var body: some View {
        Canvas { context, size in
            guard size.width > 24, size.height > 40 else { return }
            let chart = BarDrawing(size, bounds, enlarged, miniature, typeSize)
            chart.draw(&context, paths: paths, indices: indices, elapsed: elapsed)
        }
    }
}

private struct BarDrawing {
    let width: Double
    let zero: Double
    let bottom: Double
    let scale: Double
    let horizontal: Double
    let bounds: BarScale
    let mini: Bool
    let font: Double

    init(_ size: CGSize, _ bounds: BarScale, _ enlarged: Bool, _ mini: Bool, _ typeSize: Double) {
        self.bounds = bounds
        self.mini = mini
        width = size.width
        zero = width * (mini ? 0.5 : 0.515)
        font = min(typeSize, width / 21)
        let margin = mini ? 10 : font + 2
        let factor = enlarged ? 4.0 : 1.0
        let span = bounds.high - bounds.low
        let room = width * 0.48 - (mini ? 7 : font * 3.8)
        scale = min((size.height - 2 * margin) / span, room / (bounds.side * factor))
        horizontal = scale * factor
        bottom = (size.height + span * scale) / 2
    }

    private func y(_ height: Double) -> Double { bottom - (height - bounds.low) * scale }

    private func project(_ sample: BarPoint) -> CGPoint {
        CGPoint(x: zero + sample.right * horizontal, y: y(sample.height))
    }

    func draw(_ context: inout GraphicsContext, paths: [[BarPoint]], indices: [Int], elapsed: Double?) {
        let shown = indices.filter { paths.indices.contains($0) && !paths[$0].isEmpty }
        guard let index = shown.first, let start = paths[index].first else { return }
        let chosen = paths[index]
        let multiple = shown.count > 1
        let head = elapsed.flatMap { seconds in chosen.last { $0.time <= start.time + seconds } }
        guides(&context, start: start, head: head.map(project))
        for i in shown.reversed() {
            let visible = head.map { point in paths[i].prefix { $0.time <= point.time } } ?? paths[i][...]
            let color = multiple || mini ? ink(i) : ink(0)
            ribbon(&context, visible, color, multiple)
            if multiple, let end = visible.last {
                mark(&context, project(end), mini ? 3.4 : 6.5, shape: i, color: color)
            }
        }
        if mini {
            if bounds.floorStart { mark(&context, project(start), 2.8) }
            return
        }
        if let head {
            let p = project(head)
            mark(&context, p, 8)
            let speed = abs(head.speed).formatted(.number.precision(.fractionLength(2)))
            label(&context, (head.speed < 0 ? "↓ " : "↑ ") + speed + " m/s", at: p, left: true, live: true)
        } else if bounds.floorStart {
            label(&context, "Start", at: project(start))
            if !multiple, let peak = chosen.max(by: { $0.speed < $1.speed }) {
                label(&context, "Peak speed", at: project(peak), left: true)
                mark(&context, project(peak), 5)
            }
            if let end = chosen.last {
                label(&context, "Catch", at: project(end))
                if !multiple { mark(&context, project(end), 7) }
            }
        } else if let turn = chosen.indices.min(by: { chosen[$0].height < chosen[$1].height }) {
            let point = project(chosen[turn])
            label(&context, "Bottom", at: point)
            if !multiple { mark(&context, point, 5) }
            label(&context, "↓ Down", at: project(chosen[turn / 3]), left: true)
            label(&context, "↑ Up", at: project(chosen[turn + (chosen.count - 1 - turn) * 2 / 3]))
        }
        if bounds.floorStart || !multiple { mark(&context, project(start), 6, hollow: true) }
    }

    private func guides(_ context: inout GraphicsContext, start: BarPoint, head: CGPoint?) {
        let gutter = mini ? 0 : font * 3.9
        for tick in stride(from: Int(bounds.low * 4), through: Int(bounds.high * 4), by: 1) {
            let row = y(Double(tick) / 4)
            var rule = Path()
            rule.move(to: CGPoint(x: gutter, y: row))
            rule.addLine(to: CGPoint(x: width, y: row))
            context.stroke(
                rule, with: .style(SurfaceStyle.quietText.opacity(0.23)), lineWidth: tick == 0 ? 1.5 : 0.8)
            if !mini, head.map({ abs($0.y - row) > font * 1.5 }) ?? true {
                let unit = tick == Int(bounds.high * 4) ? " cm" : ""
                let title = tick == 0 ? (bounds.floorStart ? "Floor" : "Start") : "\(tick * 25)" + unit
                context.draw(
                    Text(title).font(.system(size: font)).foregroundStyle(.quietText),
                    at: CGPoint(x: 0, y: row), anchor: .leading)
            }
        }
        var guide = Path()
        guide.move(to: CGPoint(x: zero, y: y(bounds.high)))
        guide.addLine(to: CGPoint(x: zero, y: bounds.floorStart ? y(start.height) : bottom))
        context.stroke(
            guide, with: .style(SurfaceStyle.quietText.opacity(0.58)),
            style: StrokeStyle(lineWidth: mini ? 0.8 : 1.2, dash: mini ? [2, 4] : [4, 5]))
    }

    private func label(
        _ context: inout GraphicsContext, _ words: String, at p: CGPoint,
        left: Bool = false, live: Bool = false
    ) {
        let x = left ? (live ? 0 : font * 3.9) : width - 1
        let room = (left ? p.x - x : x - p.x) - 12
        let size = live ? min(font * 1.16, room / 5.4) : font
        let text = context.resolve(
            Text(words).font(.system(size: size, weight: .semibold))
                .monospacedDigit().foregroundStyle(.mainText))
        let length = text.measure(in: CGSize(width: width, height: 100)).width
        guard room >= length || live else { return }
        let end = x + (left ? length : -length)
        let background = CGRect(
            x: min(x, end) - 3, y: p.y - size * 0.7, width: length + 6, height: size * 1.4)
        context.fill(Path(background), with: .style(.paper))
        context.draw(text, at: CGPoint(x: x, y: p.y), anchor: left ? .leading : .trailing)
        if !live && room > length + 9 {
            var rule = Path()
            rule.move(to: CGPoint(x: end + (left ? 6 : -6), y: p.y))
            rule.addLine(to: CGPoint(x: p.x + (left ? -12 : 12), y: p.y))
            context.stroke(rule, with: .style(SurfaceStyle.quietText.opacity(0.55)), lineWidth: 1)
        }
    }

    private func mark(
        _ context: inout GraphicsContext, _ p: CGPoint, _ radius: Double,
        shape: Int = 0, color: SurfaceStyle = .mainText, hollow: Bool = false
    ) {
        let point = marker(shape, at: p, radius: radius)
        context.fill(point, with: .style(hollow ? .paper : color))
        context.stroke(point, with: .style(hollow ? color : .paper), lineWidth: mini ? 1.2 : 2.3)
    }

    /// A single outline with both edges offset along the local normal. Speed is
    /// absolute here so a quick descent is as wide as a quick pull.
    private func ribbon(
        _ context: inout GraphicsContext, _ points: ArraySlice<BarPoint>,
        _ color: SurfaceStyle, _ multiple: Bool
    ) {
        guard points.count > 1 else { return }
        let positions = points.map(project)
        var left = [CGPoint]()
        var right = [CGPoint]()
        for (i, point) in points.enumerated() {
            let a = positions[max(0, i - 1)]
            let b = positions[min(i + 1, positions.count - 1)]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let speed = abs(point.speed) / (bounds.floorStart ? 2.05 : 1.1)
            let thickness = mini ? 1.8 + speed * 2.3 : multiple ? 2.4 + speed * 4.1 : 3.3 + speed * 10.4
            let offset = thickness / (2 * max(hypot(dx, dy), 0.00001))
            let p = positions[i]
            left.append(CGPoint(x: p.x - dy * offset, y: p.y + dx * offset))
            right.append(CGPoint(x: p.x + dy * offset, y: p.y - dx * offset))
        }
        var shape = Path()
        shape.addLines(left + right.reversed())
        shape.closeSubpath()
        context.fill(shape, with: .style(color))
        let edge = SurfaceStyle(light: 0xA97000, dark: 0xFFC241, strongLight: 0x583800)
        context.stroke(
            shape, with: .style(multiple || mini ? .paper : edge),
            style: StrokeStyle(lineWidth: mini ? 0.5 : 0.9, lineJoin: .round))
    }
}
