import SwiftUI

/// The outline around a set of rectangles, as one shape: flat where they meet, every corner rounded,
/// and holes left open (fill it even-odd), so a key taken out of the middle shows the desktop.
enum Outline {
    static func path(_ rects: [CGRect], radius: CGFloat) -> Path {
        var path = Path()
        for loop in loops(rects) {
            let n = loop.count
            for (i, v) in loop.enumerated() {
                let a = loop[(i + n - 1) % n], b = loop[(i + 1) % n]
                let lengthIn = hypot(v.x - a.x, v.y - a.y), lengthOut = hypot(b.x - v.x, b.y - v.y)
                let r = min(radius, lengthIn / 2, lengthOut / 2)
                let from = CGPoint(x: v.x - (v.x - a.x) / lengthIn * r, y: v.y - (v.y - a.y) / lengthIn * r)
                let to = CGPoint(x: v.x + (b.x - v.x) / lengthOut * r, y: v.y + (b.y - v.y) / lengthOut * r)
                if i == 0 { path.move(to: from) } else { path.addLine(to: from) }
                path.addQuadCurve(to: to, control: v)
            }
            path.closeSubpath()
        }
        return path
    }

    /// The union's boundary as closed loops of corner points.
    // ponytail: a grid of the rectangles' edges, O(cells × rects). A few hundred keys at most; a sweep line if decks grow.
    static func loops(_ rects: [CGRect]) -> [[CGPoint]] {
        let snapped = rects.map { r in // half points, so float noise can't open hairline gaps
            CGRect(x: half(r.minX), y: half(r.minY), width: half(r.maxX) - half(r.minX), height: half(r.maxY) - half(r.minY))
        }
        guard !snapped.isEmpty else { return [] }
        let xs = Array(Set(snapped.flatMap { [$0.minX, $0.maxX] })).sorted()
        let ys = Array(Set(snapped.flatMap { [$0.minY, $0.maxY] })).sorted()
        let nx = xs.count - 1, ny = ys.count - 1
        var covered = [[Bool]](repeating: [Bool](repeating: false, count: max(ny, 0)), count: max(nx, 0))
        for i in 0..<nx {
            for j in 0..<ny {
                let center = CGPoint(x: (xs[i] + xs[i + 1]) / 2, y: (ys[j] + ys[j + 1]) / 2)
                covered[i][j] = snapped.contains { $0.contains(center) }
            }
        }
        func inside(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < nx && j < ny && covered[i][j] }

        // Every boundary edge, with the shape on its left; an edge's end is the next edge's start.
        var next: [Corner: Corner] = [:]
        for i in 0..<nx {
            for j in 0..<ny where inside(i, j) {
                if !inside(i, j - 1) { next[Corner(xs[i + 1], ys[j])] = Corner(xs[i], ys[j]) }
                if !inside(i - 1, j) { next[Corner(xs[i], ys[j])] = Corner(xs[i], ys[j + 1]) }
                if !inside(i, j + 1) { next[Corner(xs[i], ys[j + 1])] = Corner(xs[i + 1], ys[j + 1]) }
                if !inside(i + 1, j) { next[Corner(xs[i + 1], ys[j + 1])] = Corner(xs[i + 1], ys[j]) }
            }
        }
        var loops: [[CGPoint]] = []
        while let start = next.keys.first {
            var points: [CGPoint] = []
            var corner = start
            while let to = next.removeValue(forKey: corner) {
                points.append(CGPoint(x: corner.x, y: corner.y))
                corner = to
            }
            // Keep only real corners: drop points in the middle of a straight run.
            let n = points.count
            let corners = points.enumerated().filter { i, v in
                let a = points[(i + n - 1) % n], b = points[(i + 1) % n]
                return !((a.x == v.x && v.x == b.x) || (a.y == v.y && v.y == b.y))
            }.map(\.element)
            if corners.count >= 4 { loops.append(corners) }
        }
        return loops
    }

    private static func half(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }

    private struct Corner: Hashable {
        var x: CGFloat
        var y: CGFloat
        init(_ x: CGFloat, _ y: CGFloat) { self.x = x; self.y = y }
    }
}
