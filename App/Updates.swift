import SwiftUI
import AppKit
import BibCore

/// Checks GitHub for a newer BibStudio: from BibStudio ▸ Check for Updates…, and
/// once a day at launch unless turned off in Settings ▸ General.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    static let autoCheckKey = "CheckForUpdatesAutomatically"
    static let lastCheckKey = "LastUpdateCheck"
    static let skippedKey = "SkippedUpdateVersion"
    static let windowID = "software-update"

    enum State: Equatable {
        case idle, checking
        case upToDate
        case available(AppRelease)
        case failed(String)
    }

    var state: State = .idle
    private var launchCheckDone = false

    static var currentVersion: AppVersion {
        AppVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") ?? AppVersion("0")!
    }

    var lastCheck: Date? {
        let t = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    func check() async {
        state = .checking
        do {
            let release = try await UpdateChecker().latest()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            state = release.version > Self.currentVersion ? .available(release) : .upToDate
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// The daily check: shows the update window only for a newer, unskipped release.
    func checkAtLaunchIfDue(open: () -> Void) async {
        guard !launchCheckDone else { return }
        launchCheckDone = true
        let d = UserDefaults.standard
        guard d.object(forKey: Self.autoCheckKey) == nil || d.bool(forKey: Self.autoCheckKey) else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 24 * 3600 { return }
        await check()
        if case .available(let r) = state, d.string(forKey: Self.skippedKey) != r.tag { open() }
        else if case .failed = state { state = .idle }   // stay quiet about failed background checks
    }

    func skip(_ release: AppRelease) {
        UserDefaults.standard.set(release.tag, forKey: Self.skippedKey)
    }
}

/// BibStudio ▸ Check for Updates…
struct CheckForUpdatesButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Updates…") {
            openWindow(id: Updater.windowID)
            Task { await Updater.shared.check() }
        }
    }
}

/// Runs the daily check once the first window appears.
struct LaunchUpdateCheck: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            try? await Task.sleep(for: .seconds(3))
            await Updater.shared.checkAtLaunchIfDue { openWindow(id: Updater.windowID) }
        }
    }
}

/// The Software Update window.
struct UpdateView: View {
    @Environment(\.dismiss) private var dismiss
    private var updater = Updater.shared

    var body: some View {
        Group {
            switch updater.state {
            case .idle, .checking:
                status(icon: nil, title: "Checking for Updates…", detail: "Looking at the latest release on GitHub.")
            case .upToDate:
                status(icon: "checkmark.circle.fill", tint: .green, title: "BibStudio Is Up to Date",
                       detail: "Version \(Updater.currentVersion) is the newest release.")
            case .failed(let message):
                status(icon: "exclamationmark.triangle.fill", tint: .orange, title: "Couldn’t Check for Updates", detail: message,
                       retry: true)
            case .available(let release):
                available(release)
            }
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    func status(icon: String?, tint: Color = .accentColor, title: String, detail: String, retry: Bool = false) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let icon { Image(systemName: icon).foregroundStyle(tint) } else { ProgressView().controlSize(.small) }
                        Text(title).font(.headline)
                    }
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                if retry { Button("Try Again") { Task { await updater.check() } } }
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction).disabled(updater.state == .checking)
            }
        }
        .padding(20)
    }

    func available(_ r: AppRelease) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("A new version of BibStudio is available").font(.headline)
                    Text("BibStudio \(r.version) is out; you have \(Updater.currentVersion)." + (r.published.map { " Released \($0.formatted(date: .abbreviated, time: .omitted))." } ?? ""))
                        .foregroundStyle(.secondary)
                }
            }
            if !r.notes.isEmpty {
                ScrollView {
                    ReleaseNotesView(markdown: r.notes)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 240)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            }
            Text("The download opens in your browser. Unzip it and replace BibStudio in Applications; your libraries and settings are kept.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Skip This Version") { updater.skip(r); dismiss() }
                Spacer()
                Button("Release Page") { NSWorkspace.shared.open(r.pageURL) }
                Button("Remind Me Later") { dismiss() }
                Button("Download") {
                    NSWorkspace.shared.open(r.downloadURL ?? r.pageURL)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

/// GitHub release notes: headings, bullet lists and inline Markdown.
struct ReleaseNotesView: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty {
                    EmptyView()
                } else if line.hasPrefix("#") {
                    Text(inline(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                        .font(.headline).padding(.top, 4)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(String(line.dropFirst(2))))
                    }
                } else if line.hasPrefix("![") {
                    EmptyView()   // images aren't shown here
                } else {
                    Text(inline(line))
                }
            }
        }
        .textSelection(.enabled)
    }

    func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Settings ▸ General ▸ Updates.
struct UpdateSettingsSection: View {
    @AppStorage(Updater.autoCheckKey) private var autoCheck = true
    @Environment(\.openWindow) private var openWindow
    private var updater = Updater.shared

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: $autoCheck)
            LabeledContent("Current version") {
                HStack {
                    Text(Updater.currentVersion.description).monospacedDigit()
                    Button("Check Now") {
                        openWindow(id: Updater.windowID)
                        Task { await updater.check() }
                    }
                    .disabled(updater.state == .checking)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text((updater.lastCheck.map { "Last checked \($0.formatted(.relative(presentation: .named)))." } ?? "Not checked yet.")
                 + " Checks the BibStudio releases on GitHub at most once a day; nothing about you or your libraries is sent.")
        }
    }
}
