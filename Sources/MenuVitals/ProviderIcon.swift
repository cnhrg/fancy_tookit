import AppKit
import SwiftUI

enum ProviderIcon: String, CaseIterable {
    case deepseek, minimax, copilot

    private static let images: [ProviderIcon: NSImage] = {
        let bundle: Bundle
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let url = Bundle.main.url(forResource: "MenuVitals_MenuVitals", withExtension: "bundle"),
                  let packaged = Bundle(url: url) else {
                preconditionFailure("Missing packaged provider icon bundle")
            }
            bundle = packaged
        } else {
            bundle = .module
        }
        return Dictionary(uniqueKeysWithValues: allCases.map { provider in
            guard let url = bundle.url(forResource: provider.rawValue, withExtension: "png"),
                  let image = NSImage(contentsOf: url) else {
                preconditionFailure("Missing bundled provider icon: \(provider.rawValue)")
            }
            image.isTemplate = provider == .copilot
            return (provider, image)
        })
    }()

    var image: NSImage {
        Self.images[self]!
    }

    var name: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .minimax: return "MiniMax"
        case .copilot: return "GitHub Copilot"
        }
    }

    func draw(in rect: NSRect) {
        let source = image
        let rendered = NSImage(size: rect.size, flipped: false) { bounds in
            source.draw(in: bounds)
            if self == .copilot {
                NSColor.labelColor.setFill()
                bounds.fill(using: .sourceAtop)
            }
            return true
        }
        rendered.draw(in: rect)
    }
}

struct ProviderIconView: View {
    let provider: ProviderIcon

    var body: some View {
        Image(nsImage: provider.image)
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)
            .accessibilityLabel(provider.name)
    }
}
