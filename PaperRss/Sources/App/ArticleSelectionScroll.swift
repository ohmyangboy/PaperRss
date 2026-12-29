#if os(macOS)
import AppKit
import QuartzCore

/// Critically damped motion. Retargeting preserves velocity.
struct ArticleScrollMotion {
    var position: CGFloat
    private(set) var velocity: CGFloat = 0
    private var remainingDelay: TimeInterval = 0.13

    init(position: CGFloat) {
        self.position = position
    }

    mutating func advance(to target: CGFloat, elapsed: TimeInterval, repeating: Bool) -> Bool {
        // Soften a late reader frame, but don't stretch the entire scroll
        // indefinitely if the main thread keeps missing display intervals.
        let elapsed = max(0, elapsed)
        let delay = min(remainingDelay, max(0, elapsed - (repeating ? 0.05 : 0.025)))
        remainingDelay -= delay
        let dt = elapsed - delay
        let rate: CGFloat = repeating ? 36 : 24
        let offset = position - target
        if velocity * offset > 0 { velocity = 0 }
        let slope = velocity + rate * offset
        let decay = exp(-rate * dt)
        let remaining = (offset + slope * dt) * decay
        if abs(remaining) < 0.75 || remaining * offset <= 0 {
            position = target
            velocity = 0
            return true
        }
        position = target + remaining
        velocity = (velocity - rate * slope * dt) * decay
        return false
    }
}

/// A single in-flight scroll belongs to the middle column of one window.
@MainActor
final class ArticleSelectionScroll: NSObject {
    private weak var table: NSTableView?
    private var clock: CADisplayLink?
    private var motion = ArticleScrollMotion(position: 0)
    private var lastTime: TimeInterval = 0
    private var selection = -1
    private var direction = 0
    private var repeating = false

    func cancel() {
        clock?.invalidate()
        clock = nil
        table = nil
    }

    func cancelIfInteractingWithList(at windowPoint: CGPoint) {
        guard let scroll = table?.enclosingScrollView,
              scroll.bounds.contains(scroll.convert(windowPoint, from: nil)) else { return }
        cancel()
    }

    func follow(_ row: Int, in table: NSTableView, direction: Int, repeating: Bool, reduceMotion: Bool) {
        guard let scroll = table.enclosingScrollView, table.selectedRow == row else { cancel(); return }
        if self.table !== table || self.direction != direction || reduceMotion { cancel() }
        let visible = scroll.documentVisibleRect
        let inset = min(scroll.contentInsets.top, visible.height / 2)
        let readingArea = CGRect(x: visible.minX, y: visible.minY + inset, width: visible.width, height: visible.height - inset)
        let selected = table.rect(ofRow: row)
        let following = min(max(row + direction, 0), table.numberOfRows - 1)
        let next = table.rect(ofRow: following)
        // During key repeat, start following before the selection reaches
        // the last readable row. A single press keeps the normal edge rule.
        let approachingEdge = repeating && !reduceMotion
            && CGFloat(direction) * (selected.midY - readingArea.midY) > readingArea.height / 6
        guard clock != nil || approachingEdge || !readingArea.contains(selected) || !readingArea.intersects(next) else { return }

        self.selection = row
        self.direction = direction
        self.repeating = repeating
        let clip = scroll.contentView
        guard !reduceMotion, let screen = table.window?.screen else {
            cancel()
            clip.scroll(to: destination(for: next, in: scroll).origin)
            scroll.reflectScrolledClipView(clip)
            return
        }
        guard clock == nil else { return }
        self.table = table
        motion = ArticleScrollMotion(position: clip.bounds.minY)
        lastTime = CACurrentMediaTime()
        let clock = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let refreshRate = Float(max(60, screen.maximumFramesPerSecond))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: refreshRate, preferred: refreshRate)
        self.clock = clock
        clock.add(to: .main, forMode: .common)

        // Commit the first display interval with the selection highlight,
        // before switching the reader can occupy the next main-loop turn.
        advance(toward: next, in: scroll, at: lastTime + 1 / Double(refreshRate))
    }

    private func destination(for row: CGRect, in scroll: NSScrollView) -> CGRect {
        var bounds = scroll.contentView.bounds
        bounds.origin.y += floor(row.midY - scroll.documentVisibleRect.midY)
        return scroll.contentView.constrainBoundsRect(bounds)
    }

    @objc private func tick(_ clock: CADisplayLink) {
        guard let table, table.window != nil, let scroll = table.enclosingScrollView,
              table.selectedRow == selection, selection < table.numberOfRows else { cancel(); return }
        // Actual row heights become available as the table mounts new cells.
        let following = min(max(selection + direction, 0), table.numberOfRows - 1)
        advance(toward: table.rect(ofRow: following), in: scroll, at: clock.targetTimestamp)
    }

    private func advance(toward row: CGRect, in scroll: NSScrollView, at time: TimeInterval) {
        guard time > lastTime else { return }
        let target = destination(for: row, in: scroll)
        let finished = motion.advance(to: target.minY, elapsed: time - lastTime, repeating: repeating)
        lastTime = time
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: motion.position))
        scroll.reflectScrolledClipView(clip)
        if finished { cancel() }
    }
}
#endif
