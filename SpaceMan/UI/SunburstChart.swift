import AppKit
import SwiftUI

struct SunburstChart: View {
    let layout: SunburstLayout
    let palette: SunburstPalette
    let title: String
    let size: Int64
    let selectedID: StorageItem.ID?
    let cleanup: CleanupList
    let highlightedID: SunburstSegment.ID?
    @Binding var hovered: SunburstSegment?
    let activate: (SunburstSegment) -> Void
    let deselect: () -> Void
    /// `nil` at the top level.
    let goUp: (() -> Void)?
    /// Unlike `hovered`, kept when the pointer leaves, so it survives the context menu opening over the chart.
    @State private var menuSegment: SunburstSegment?

    var body: some View {
        GeometryReader { proxy in
            let rings = RingGeometry(size: proxy.size, depth: layout.depth)
            let markedIDs = markedForCleanup
            Canvas { context, _ in
                let separator = Color(nsColor: .windowBackgroundColor)
                for segment in layout.segments {
                    let path = rings.path(for: segment)
                    let isMarked = markedIDs.contains(segment.id)
                    let colour = segment.colour(palette: palette, hueSpan: layout.itemsEnd)
                    context.fill(path, with: .color(isMarked ? colour.opacity(CleanupList.includedOpacity) : colour))
                    if isMarked {
                        var hatched = context
                        hatched.clip(to: path)
                        hatched.stroke(
                            .hatching(in: path.boundingRect), with: .color(separator.opacity(0.8)), lineWidth: 1.5
                        )
                    }
                    if segment.id == highlightedID {
                        context.fill(path, with: .color(.white.opacity(0.3)))
                    }
                    context.stroke(path, with: .color(separator), lineWidth: 1)
                }
                if let selected = layout.segments.first(where: { $0.id == selectedID }) {
                    context.stroke(rings.path(for: selected), with: .color(.primary), lineWidth: 2)
                }
            }
            .overlay {
                CentreLabel(
                    title: hovered?.content.title ?? title,
                    size: hovered?.content.size ?? size,
                    showsUpArrow: goUp != nil && hovered == nil
                )
                .frame(width: rings.holeRadius * 1.6)
                .position(rings.centre)
                .allowsHitTesting(false)
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case let .active(location):
                    let segment = rings.segment(at: location, in: layout)
                    if segment?.id != hovered?.id {
                        hovered = segment
                        menuSegment = segment
                    }
                case .ended:
                    hovered = nil
                }
            }
            .contextMenu {
                if let item = menuSegment?.content.item {
                    ItemMenuItems(item: item, cleanup: cleanup)
                }
            }
            .onTapGesture { location in
                if rings.isInHole(location) {
                    goUp?()
                } else if let segment = rings.segment(at: location, in: layout) {
                    activate(segment)
                } else {
                    deselect()
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Chart of \(title)")
    }

    /// Read outside the canvas so changes to the Clean Up list redraw it.
    private var markedForCleanup: Set<SunburstSegment.ID> {
        Set(layout.segments.compactMap { segment in
            segment.content.item.flatMap { cleanup.includes($0) ? segment.id : nil }
        })
    }
}

private extension Path {
    /// Diagonal stripes aligned to the view rather than the rect, so neighbouring segments' stripes line up.
    static func hatching(in rect: CGRect, spacing: CGFloat = 6) -> Path {
        var path = Path()
        var offset = ((rect.minX - rect.maxY) / spacing).rounded(.down) * spacing
        while offset <= rect.maxX - rect.minY {
            path.move(to: CGPoint(x: offset + rect.minY, y: rect.minY))
            path.addLine(to: CGPoint(x: offset + rect.maxY, y: rect.maxY))
            offset += spacing
        }
        return path
    }
}

private struct CentreLabel: View {
    let title: String
    let size: Int64
    let showsUpArrow: Bool

    var body: some View {
        VStack(spacing: 2) {
            if showsUpArrow {
                Image(systemName: "chevron.up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.callout)
                .lineLimit(2)
                .truncationMode(.middle)
            Text(size.formatted(.byteCount(style: .file)))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.6)
    }
}

/// Converts between segments and points in the view, with fractions of the circle running clockwise from the top.
private struct RingGeometry {
    let centre: CGPoint
    let holeRadius: CGFloat
    let ringWidth: CGFloat

    init(size: CGSize, depth: Int) {
        centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = max(0, min(size.width, size.height) / 2)
        holeRadius = radius * 0.3
        ringWidth = depth > 0 ? (radius - holeRadius) / CGFloat(depth) : 0
    }

    func path(for segment: SunburstSegment) -> Path {
        let inner = holeRadius + ringWidth * CGFloat(segment.depth - 1)
        let start = Angle.radians(segment.start * 2 * .pi - .pi / 2)
        let delta = Angle.radians((segment.end - segment.start) * 2 * .pi)
        var path = Path()
        path.addRelativeArc(center: centre, radius: inner + ringWidth, startAngle: start, delta: delta)
        path.addRelativeArc(center: centre, radius: inner, startAngle: start + delta, delta: .radians(-delta.radians))
        path.closeSubpath()
        return path
    }

    func isInHole(_ point: CGPoint) -> Bool {
        distance(to: point) < holeRadius
    }

    func segment(at point: CGPoint, in layout: SunburstLayout) -> SunburstSegment? {
        let distance = distance(to: point)
        guard ringWidth > 0, distance >= holeRadius else { return nil }
        let depth = Int((distance - holeRadius) / ringWidth) + 1
        var fraction = (atan2(point.y - centre.y, point.x - centre.x) + .pi / 2) / (2 * .pi)
        if fraction < 0 {
            fraction += 1
        }
        return layout.segment(atFraction: Double(fraction), depth: depth)
    }

    private func distance(to point: CGPoint) -> CGFloat {
        hypot(point.x - centre.x, point.y - centre.y)
    }
}

enum SunburstPalette {
    /// Matches the usage bar and the categories' icons.
    case category
    /// Hue follows the segment's position around the circle, so children stay close to their parent's colour.
    case position
}

extension StorageViewMode {
    var chartPalette: SunburstPalette {
        switch self {
        case .categories: .category
        case .folders: .position
        }
    }
}

extension SunburstSegment {
    /// `hueSpan` is the share of the circle the items cover.
    func colour(palette: SunburstPalette, hueSpan: Double) -> Color {
        switch content {
        case let .item(item):
            switch item.kind {
            case .remainder:
                return .gray.opacity(0.5)
            case .category, .group, .entry:
                return itemColour(item, palette: palette, hueSpan: hueSpan)
            }
        case .unlisted:
            return .gray.opacity(0.3)
        case .freeSpace:
            return .secondary.opacity(0.12)
        }
    }

    private func itemColour(_ item: StorageItem, palette: SunburstPalette, hueSpan: Double) -> Color {
        let ring = Double(depth - 1)
        switch palette {
        case .category:
            return item.category.colour
                .mix(with: .white, by: min(0.6, ring * 0.15))
                .mix(with: .black, by: siblingIndex.isMultiple(of: 2) ? 0 : 0.12)
        case .position:
            let hue = hueSpan > 0 ? midpoint / hueSpan * 0.85 : 0
            return Color(hue: hue, saturation: max(0.25, 0.65 - ring * 0.1), brightness: min(1, 0.85 + ring * 0.04))
        }
    }
}
