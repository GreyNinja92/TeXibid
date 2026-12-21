import SwiftUI
import BibCore

struct PublicationTable: View {
    let rows: [EntryRow]
    let index: LibraryIndex
    @Bindable var session: Session
    @Binding var sortOrder: [KeyPathComparator<EntryRow>]
    let controller: DocumentController

    @AppStorage(Preferences.tableColumns) private var columnsSetting = Preferences.defaultColumns.joined(separator: "\n")
    @AppStorage(Preferences.tableFontSize) private var fontSize = 13.0
    @AppStorage(Preferences.tableFontName) private var fontName = ""
    /// Rows are shown once the table uses fixed row heights: filled with thousands of
    /// rows under AppKit's automatic heights first, the table estimates them all
    /// re-entrantly ("reentrant operation in its NSTableView delegate").
    @State private var tableReady = false

    var columns: [String] { columnsSetting.split(separator: "\n").map(String.init) }

    static let dateFormat: Date.FormatStyle = .dateTime.year().month(.abbreviated).day()

    var body: some View {
        Table(of: EntryRow.self, selection: $session.selection, sortOrder: $sortOrder) {
            TableColumn("", value: \.fileSortKey) { row in
                if row.hasFiles {
                    Image(systemName: "paperclip").foregroundStyle(.secondary).help("\(row.fileCount) linked file\(row.fileCount == 1 ? "" : "s")")
                } else if row.urlCount > 0 {
                    Image(systemName: "link").foregroundStyle(.tertiary).help("Has a link")
                }
            }
            .width(16)

            TableColumnForEach(columns, id: \.self) { name in
                TableColumn(name, value: \EntryRow.[sortKey: name]) { row in
                    cell(name, row)
                }
                .width(min: Self.minWidth(name), ideal: Self.idealWidth(name))
            }
        } rows: {
            ForEach(tableReady ? rows : []) { row in
                // Built lazily when a drag starts: computing it for every row on
                // every update cost ~20k string builds per redraw on large libraries.
                TableRow(row)
                    .itemProvider { [session, rows] in
                        let keys = session.selection.contains(row.id) && session.selection.count > 1
                            ? rows.filter { session.selection.contains($0.id) }.map(\.citeKey) : [row.citeKey]
                        return NSItemProvider(object: Preferences.citation(for: keys) as NSString)
                    }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if !ids.isEmpty { contextMenu }
        } primaryAction: { _ in
            controller.openFiles()
        }
        .contextMenu { columnsMenu }
        .font(Preferences.font(family: fontName, size: fontSize))
        .background(FixedRowHeightTable(rowHeight: max(24, (fontSize * 1.85).rounded())) { tableReady = true })
        .task {
            // Never leave the list empty if the table couldn't be found.
            try? await Task.sleep(for: .milliseconds(400))
            tableReady = true
        }
    }

    // MARK: Cells

    @ViewBuilder func cell(_ name: String, _ row: EntryRow) -> some View {
        switch name {
        case "Cite Key":
            HStack(spacing: 4) {
                if let c = row.color { Circle().fill(Color(bibDeskColor: c)).frame(width: 8, height: 8) }
                Text(row.citeKey).font(Preferences.font(family: fontName, size: fontSize, monospaced: true)).lineLimit(1)
                if index.duplicateKeys.contains(row.citeKey) && !row.isExternal {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Duplicate cite key")
                }
            }
        case "Title": Text(row.title).lineLimit(1).help(row.title)
        case "Authors": Text(row.authors).lineLimit(1).help(row.authors)
        case "Year": Text(row.year).monospacedDigit()
        case "Venue": Text(row.venue).lineLimit(1).foregroundStyle(.secondary)
        case "Type": Text(row.typeLabel).foregroundStyle(.secondary)
        case "Added":
            if row.dateAdded != .distantPast { Text(row.dateAdded, format: Self.dateFormat).foregroundStyle(.secondary).monospacedDigit() }
        case "Modified":
            if row.dateModified != .distantPast { Text(row.dateModified, format: Self.dateFormat).foregroundStyle(.secondary).monospacedDigit() }
        case "Rating":
            RatingView(rating: row.rating) { r in controller.setRating(r, field: Preferences.fields.ratingFields.first ?? "Rating", id: row.id) }
                .disabled(row.isExternal)
        case "Read":
            Toggle("", isOn: Binding(get: { row.isRead }, set: { _ in controller.toggleBoolean(Preferences.fields.booleanFields.first ?? "Read", id: row.id) }))
                .toggleStyle(.checkbox).labelsHidden().disabled(row.isExternal)
        case "Files": Text(row.fileCount == 0 ? "" : "\(row.fileCount)").monospacedDigit().foregroundStyle(.secondary)
        default:
            Text(row[field: name]).lineLimit(1).help(row[field: name])
        }
    }

    static func idealWidth(_ name: String) -> CGFloat {
        switch name {
        case "Title": return 320
        case "Authors", "Venue": return 180
        case "Cite Key": return 130
        case "Year", "Read", "Files": return 44
        case "Rating": return 80
        case "Added", "Modified": return 95
        default: return 120
        }
    }

    static func minWidth(_ name: String) -> CGFloat {
        switch name {
        case "Year", "Read", "Files": return 30
        case "Title": return 120
        default: return 60
        }
    }

    // MARK: Menus

    @ViewBuilder var contextMenu: some View {
        let external = session.isExternalSelected
        if external {
            Button("Import into Library") { controller.importSelectedExternal() }
            Button("Open Link") { controller.openURLs() }
            Divider()
        } else {
            Button("Open Linked File or URL") { controller.openFiles() }
            Button("Show Files in Finder") { controller.revealFiles() }
            Divider()
        }
        Menu("Copy As") {
            ForEach(DocumentController.CopyFormat.allCases) { f in Button(f.rawValue) { controller.copy(f) } }
        }
        if !TemplateLibrary.customTemplates.isEmpty {
            Menu("Copy Using Template") {
                ForEach(TemplateLibrary.customTemplates, id: \.self) { t in
                    Button(t.deletingPathExtension().lastPathComponent) { controller.copy(usingTemplate: t) }
                }
            }
        }
        Button("Copy Citation") { controller.copy(.cite) }
        ShareLink(item: controller.shareText, subject: Text("References"), preview: SharePreview("\(session.selection.count) reference\(session.selection.count == 1 ? "" : "s")")) {
            Label("Share…", systemImage: "square.and.arrow.up")
        }
        if !external {
            Divider()
            Button("Generate Cite Key") { controller.generateCiteKeys() }
            Button("AutoFile Files") { controller.autoFile() }
            Button("Download URLs") { controller.downloadURLs() }
            Button("Duplicate") { controller.duplicate() }
            if !index.staticGroups.isEmpty {
                Menu("Add to Group") {
                    ForEach(index.staticGroups) { g in Button(g.name) { controller.mutate { $0.addToGroup(g.name, keys: controller.selectedKeys) } } }
                }
            }
            switch session.sidebar {
            case .group(let g)?: Button("Remove from “\(g)”") { controller.requestRemoveFromCurrentGroup() }
            case .fieldValue(let f, let v)?: Button("Remove from “\(v)” (\(f))") { controller.requestRemoveFromCurrentGroup() }
            default: EmptyView()
            }
            Divider()
            Button("Delete…", role: .destructive) { session.confirmDelete = true }
        }
    }

    @ViewBuilder var columnsMenu: some View {
        Menu("Columns") { ColumnsMenu(index: index) }
    }
}

/// View ▸ Columns: toggle standard columns or add any field.
struct ColumnsMenu: View {
    let index: LibraryIndex
    @AppStorage(Preferences.tableColumns) private var columnsSetting = Preferences.defaultColumns.joined(separator: "\n")
    @AppStorage(Preferences.tableFontSize) private var fontSize = 13.0
    @State private var askOther = false
    @State private var other = ""

    static let standard = ["Cite Key", "Title", "Authors", "Year", "Venue", "Type", "Added", "Modified", "Rating", "Read", "Files",
                           "Journal", "Booktitle", "Publisher", "Keywords", "Volume", "Pages", "Doi"]

    var columns: [String] { columnsSetting.split(separator: "\n").map(String.init) }

    var body: some View {
        ForEach(Self.standard + columns.filter { !Self.standard.contains($0) }, id: \.self) { name in
            Toggle(name, isOn: Binding(get: { columns.contains(name) }, set: { on in
                var c = columns
                if on { c.append(name) } else { c.removeAll { $0 == name } }
                if c.isEmpty { c = ["Title"] }
                columnsSetting = c.joined(separator: "\n")
            }))
        }
        Divider()
        Menu("Add Other Field") {
            ForEach(index.allFieldNames.filter { name in !columns.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }.prefix(40), id: \.self) { f in
                Button(f) { columnsSetting = (columns + [f]).joined(separator: "\n") }
            }
        }
        Button("Reset Columns") { columnsSetting = Preferences.defaultColumns.joined(separator: "\n") }
    }
}

extension EntryRow {
    var fileSortKey: Int { hasFiles ? 0 : (urlCount > 0 ? 1 : 2) }

    /// One string sort key per column so all columns can share TableColumnForEach.
    subscript(sortKey name: String) -> String {
        let key = rawSortKey(name)
        // Empty values sort after everything else, as in Finder.
        return key.isEmpty ? "\u{FFFF}" : key
    }

    private func rawSortKey(_ name: String) -> String {
        switch name {
        case "Cite Key": return citeKey
        case "Title": return titleSort
        case "Authors": return authorsSort
        case "Year": return year
        case "Venue": return venueSort
        case "Type": return typeLabel
        case "Added": return dateAdded == .distantPast ? "" : BibSpecialFields.dateString(dateAdded).prefix(19).description
        case "Modified": return dateModified == .distantPast ? "" : BibSpecialFields.dateString(dateModified).prefix(19).description
        case "Rating": return String(rating)
        case "Read": return isRead ? "1" : "0"
        case "Files": return String(format: "%04d", fileCount)
        default:
            let v = self[field: name]
            // Numeric fields sort numerically.
            if let n = Double(v.prefix(while: { $0.isNumber || $0 == "." })), !v.isEmpty { return String(format: "%015.3f", n) }
            return v.lowercased()
        }
    }
}

struct RatingView: View {
    let rating: Int
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= rating ? "star.fill" : "star")
                    .font(.caption2)
                    .foregroundStyle(i <= rating ? AnyShapeStyle(.orange) : AnyShapeStyle(.quaternary))
                    .onTapGesture { onChange(i == rating ? 0 : i) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Rating")
        .accessibilityValue("\(rating) of 5")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: onChange(min(5, rating + 1))
            case .decrement: onChange(max(0, rating - 1))
            @unknown default: break
            }
        }
    }
}

extension Color {
    /// BibDesk stores colors as "r g b a" floats in Bdsk-Color.
    init(bibDeskColor s: String) {
        let c = s.split(separator: " ").compactMap { Double($0) }
        if c.count >= 3 { self = Color(red: c[0], green: c[1], blue: c[2], opacity: c.count > 3 ? c[3] : 1) }
        else if let n = Int(s) { self = [Color.red, .orange, .yellow, .green, .blue, .purple, .gray][max(0, min(6, n - 1))] }
        else { self = .accentColor }
    }

    var bibDeskString: String? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return String(format: "%.3f %.3f %.3f %.3f", c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }
}
