import Foundation

/// TeXibid was called BibStudio until 0.4: brings its settings and templates over, once.
enum FormerName {
    static func bringOver() {
        let defaults = UserDefaults.standard, domain = Bundle.main.bundleIdentifier ?? "dev.texibid.TeXibid"
        guard !defaults.bool(forKey: "BroughtOverFromBibStudio") else { return }
        let ours = defaults.persistentDomain(forName: domain) ?? [:]
        for (key, value) in defaults.persistentDomain(forName: "dev.bibstudio.BibStudio") ?? [:]
        where ours[key] == nil && !key.hasPrefix("NSWindow") && !key.hasPrefix("NSSplitView") {
            defaults.set(value, forKey: key)
        }
        let files = FileManager.default, support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = support.appendingPathComponent("BibStudio"), new = support.appendingPathComponent("TeXibid")
        for name in (try? files.contentsOfDirectory(atPath: old.path)) ?? [] {
            try? files.createDirectory(at: new, withIntermediateDirectories: true)
            // Fails, and so changes nothing, where TeXibid already has a file of that name.
            try? files.copyItem(at: old.appendingPathComponent(name), to: new.appendingPathComponent(name))
        }
        defaults.set(true, forKey: "BroughtOverFromBibStudio")
    }
}
