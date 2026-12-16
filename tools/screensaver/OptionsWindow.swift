import AppKit

/// The screen saver's Options window: the sheet in System Settings › Screen Saver, and
/// the window Screen Savior's Options… opens. Changes are saved as they're made.
final class OptionsWindow: NSWindow {
    private let onChange: (SaverOptions) -> Void
    private var options: SaverOptions
    private let style = NSSegmentedControl(labels: ["Globe", "Map"], trackingMode: .selectOne, target: nil, action: nil)
    private let time = NSSegmentedControl(labels: ["Day", "Night", "As Flown"], trackingMode: .selectOne, target: nil, action: nil)
    private let photos = NSButton(checkboxWithTitle: "Show photos from each trip", target: nil, action: nil)

    init(options: SaverOptions, feed: SaverFeedFile?, onChange: @escaping (SaverOptions) -> Void) {
        self.options = options
        self.onChange = onChange
        let width: CGFloat = 440, pad: CGFloat = 20
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: 300),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Jet Setter Options"
        isReleasedWhenClosed = false

        // Laid out from the bottom up.
        let content = NSView()
        var y: CGFloat = pad

        let done = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        done.keyEquivalent = "\r"
        done.sizeToFit()
        done.frame.size.width = max(done.frame.width, 80)
        done.frame.origin = NSPoint(x: width - pad - done.frame.width, y: y)
        content.addSubview(done)

        let status = Self.caption(Self.describe(feed), width: width - 3 * pad - done.frame.width)
        status.frame.origin = NSPoint(x: pad, y: y + (done.frame.height - status.frame.height) / 2)
        content.addSubview(status)
        y += done.frame.height + 16

        let line = NSBox(frame: NSRect(x: pad, y: y, width: width - 2 * pad, height: 1))
        line.boxType = .separator
        content.addSubview(line)
        y += 1 + 16

        let note = Self.caption("A few photos taken near each destination while you were there. "
                                + "Trips that look like holidays come up more often than home.", width: width - 2 * pad - 20)
        note.frame.origin = NSPoint(x: pad + 20, y: y)
        content.addSubview(note)
        y += note.frame.height + 4
        photos.target = self
        photos.action = #selector(changed)
        photos.sizeToFit()
        photos.frame.origin = NSPoint(x: pad, y: y)
        content.addSubview(photos)
        y += photos.frame.height + 18

        for (label, control) in [("Time of day", time), ("Show your routes on", style)] {
            control.target = self
            control.action = #selector(changed)
            control.segmentDistribution = .fillEqually
            control.frame = NSRect(x: width - pad - 210, y: y, width: 210, height: 24)
            content.addSubview(control)
            let l = NSTextField(labelWithString: label)
            l.sizeToFit()
            l.frame.origin = NSPoint(x: pad, y: y + (24 - l.frame.height) / 2)
            content.addSubview(l)
            y += 24 + 14
        }
        y += pad - 14

        contentView = content
        setContentSize(NSSize(width: width, height: y))
        show(options)
    }

    /// Shows these options (as last saved) in the controls.
    func show(_ o: SaverOptions) {
        options = o
        style.selectedSegment = o.style == "map" ? 1 : 0
        time.selectedSegment = ["day", "night", "sun"].firstIndex(of: o.time) ?? 2
        photos.state = o.photos ? .on : .off
    }

    @objc private func changed() {
        options.style = style.selectedSegment == 1 ? "map" : "globe"
        options.time = ["day", "night", "sun"][max(0, time.selectedSegment)]
        options.photos = photos.state == .on
        options.save()
        onChange(options)
    }

    @objc private func doneClicked() {
        if let parent = sheetParent {
            parent.endSheet(self)
        } else {
            close()
        }
    }

    private static func caption(_ text: String, width: CGFloat) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: text)
        t.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        t.textColor = .secondaryLabelColor
        t.preferredMaxLayoutWidth = width
        t.frame.size = NSSize(width: width, height: t.fittingSize.height)
        return t
    }

    private static func describe(_ feed: SaverFeedFile?) -> String {
        guard let feed, !feed.routes.isEmpty else {
            return "Open Jet Setter › Settings › Screen Saver to pick your routes."
        }
        let routes = feed.routes.count
        let photos = Set(feed.routes.flatMap { $0.visits.flatMap(\.photos) }).count
        return "\(routes) routes" + (photos > 0 ? " · \(photos) photos" : "") + ", picked by Jet Setter."
    }
}
