import AppKit
import MenuVitalsCore

enum AppCatalog {
    static func running() -> [AppIdentity] {
        var result: [String: AppIdentity] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let bundleURL = app.bundleURL else { continue }
            let resolved = bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            let components = resolved.pathComponents
            guard let outerIndex = components.firstIndex(where: { $0.hasSuffix(".app") }) else { continue }
            let root = NSString.path(withComponents: Array(components.prefix(outerIndex + 1)))
            guard result[root] == nil else { continue }
            let bundle = Bundle(url: URL(fileURLWithPath: root))
            let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? URL(fileURLWithPath: root).deletingPathExtension().lastPathComponent
            result[root] = AppIdentity(path: root, name: name)
        }
        return Array(result.values)
    }
}
