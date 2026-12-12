import AppKit
import MenuVitalsCore

final class BatteryStatusView: NSView {
    static let width: CGFloat = 130
    static let balanceFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    var accounts: [(provider: ProviderIcon, value: String)] = [] {
        didSet { needsDisplay = true }
    }
    private var accountWidth: CGFloat {
        accounts.reduce(0) { $0 + 18 + 4 + ($1.value as NSString)
            .size(withAttributes: [.font: Self.balanceFont]).width + 10 }
    }
    var requiredWidth: CGFloat {
        Self.width + accountWidth
    }
    var balanceRect: NSRect {
        NSRect(x: Self.width, y: bounds.midY - 9, width: accountWidth, height: 18)
    }
    var readings = SystemReadings() {
        didSet { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let gauges = BatteryGauge.indicators(readings)
        let origin = (Self.width - 120) / 2
        let y = ((bounds.height - 13) / 2).rounded()
        for (index, gauge) in gauges.enumerated() {
            let x = origin + CGFloat(index) * 41
            let label = gauge.label as NSString
            let labelAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
            let labelSize = label.size(withAttributes: labelAttributes)
            label.draw(at: NSPoint(x: x, y: bounds.midY - labelSize.height / 2),
                       withAttributes: labelAttributes)

            let body = NSRect(x: x + 10, y: y, width: 25, height: 13)
            let inside = body.insetBy(dx: 2, dy: 2)
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: inside, xRadius: 1, yRadius: 1).fill()
            if gauge.fraction > 0 {
                color(gauge.tone).setFill()
                let fill = NSRect(x: inside.minX, y: inside.minY,
                                  width: inside.width * gauge.fraction, height: inside.height)
                NSBezierPath(roundedRect: fill, xRadius: 1, yRadius: 1).fill()
            }
            let outlineColor = gauge.tone == .neutral
                ? NSColor.secondaryLabelColor : color(gauge.tone)
            outlineColor.setStroke()
            let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5),
                                       xRadius: 2, yRadius: 2)
            outline.lineWidth = 1
            outline.stroke()
            outlineColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: body.maxX + 1, y: y + 4, width: 2, height: 5),
                         xRadius: 1, yRadius: 1).fill()
            if let marker = gauge.marker {
                let text = marker as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                    .foregroundColor: NSColor.labelColor,
                    .strokeColor: NSColor.windowBackgroundColor,
                    .strokeWidth: -3,
                ]
                let size = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: body.midX - size.width / 2,
                                      y: bounds.midY - size.height / 2),
                          withAttributes: attributes)
            }
        }
        var x = Self.width
        for account in accounts {
            account.provider.draw(in: NSRect(x: x, y: bounds.midY - 9, width: 18, height: 18))
            x += 22
            let text = account.value as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Self.balanceFont, .foregroundColor: NSColor.labelColor,
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: x, y: bounds.midY - size.height / 2),
                      withAttributes: attributes)
            x += size.width + 10
        }
    }

    private func color(_ tone: BatteryGauge.Tone) -> NSColor {
        switch tone {
        case .green: return .systemGreen
        case .yellow: return .systemYellow
        case .red: return .systemRed
        case .neutral: return .systemGray
        }
    }
}
