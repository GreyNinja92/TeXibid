import SwiftUI
import AppKit

/// SwiftUI's Table turns on NSTableView automatic row heights, which makes AppKit
/// build and measure a hosting view for *every* inserted row whenever the rows
/// change (opening, sorting, filtering). With 20k publications that froze the
/// main thread for a minute. Rows here are single-line, so a fixed height is
/// exact and AppKit only creates views for visible rows.
struct FixedRowHeightTable: NSViewRepresentable {
    var rowHeight: CGFloat = 24
    /// Called once the table uses fixed row heights, so rows can be shown then.
    var onReady: () -> Void = {}

    func makeNSView(context: Context) -> NSView {
        let v = ProbeView()
        v.rowHeight = rowHeight
        v.onReady = onReady
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        guard let probe = v as? ProbeView else { return }
        probe.rowHeight = rowHeight
        // Not during SwiftUI's update: that can run inside an NSTableView delegate
        // callback, and changing row heights there is a reentrant table operation.
        probe.scheduleApply()
    }

    final class ProbeView: NSView {
        var rowHeight: CGFloat = 24
        var onReady: () -> Void = {}
        private var reported = false
        weak var table: NSTableView?

        private var scheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleApply()
        }

        /// Applies once, on the next turn of the run loop, however many updates ask.
        func scheduleApply() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                self?.apply()
            }
        }

        func apply() {
            if table == nil { table = findTable() }
            guard let t = table else { return }
            if t.usesAutomaticRowHeights { t.usesAutomaticRowHeights = false }
            if t.rowHeight != rowHeight { t.rowHeight = rowHeight }
            if !reported { reported = true; onReady() }
        }

        /// The table this probe sits behind: the nearest NSTableView among the
        /// ancestors' descendants whose frame contains the probe.
        func findTable() -> NSTableView? {
            var ancestor = superview
            while let a = ancestor {
                if let t = Self.firstTable(in: a, containing: self) { return t }
                ancestor = a.superview
            }
            return nil
        }

        static func firstTable(in view: NSView, containing probe: NSView) -> NSTableView? {
            if let t = view as? NSTableView, !(t is NSOutlineView && t.enclosingScrollView?.superview == nil) {
                let r = t.enclosingScrollView ?? t
                if r.convert(r.bounds, to: nil).intersects(probe.convert(probe.bounds, to: nil)) { return t }
            }
            for s in view.subviews { if let t = firstTable(in: s, containing: probe) { return t } }
            return nil
        }
    }
}
