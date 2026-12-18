import AppKit
import KeyboardShortcuts
import SwiftUI
import Utilities

final class HistoryWindowController: NSWindowController {
    private static var shared: HistoryWindowController?

    static func show(sendToBack: Bool = false) {
        let controller = shared ?? HistoryWindowController()
        shared = controller
        HistoryStore.shared.load()
        guard let window = controller.window else { return }
        if sendToBack {
            window.orderBack(nil)
        } else if NSApp.isActive {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = "History"
        window.contentMinSize = NSSize(width: 600, height: 380)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        let hosting = NSHostingController(rootView: HistoryView(store: HistoryStore.shared))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 940, height: 640))
        if !QuietMode.isOn {
            window.setFrameAutosaveName("PellicleHistory")
        }
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { nil }
}

private struct PendingUndo: Equatable {
    let id = UUID()
    let message: String
    let records: [HistoryRecord]
}

private struct HistoryView: View {
    let store: HistoryStore
    @Bindable private var settings = SettingsStore.shared
    @State private var query = ""
    @State private var filter: HistoryFilter = .all
    @State private var pendingUndo: PendingUndo?
    @State private var showsSpinner = false

    #if DEBUG
    init(store: HistoryStore) {
        self.store = store
        let environment = ProcessInfo.processInfo.environment
        _query = State(initialValue: environment["PELLICLE_HISTORY_QUERY"] ?? "")
        _filter = State(initialValue: environment["PELLICLE_HISTORY_FILTER"].flatMap(HistoryFilter.init(rawValue:)) ?? .all)
    }
    #endif

    private var visible: [HistoryRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return store.records.filter { record in
            filter.includes(record) && (trimmed.isEmpty || HistorySearch.matches(record, query: trimmed, dateTexts: Self.dateTexts(for: record.createdAt)))
        }
    }

    var body: some View {
        let visible = visible
        content(visible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if let pendingUndo {
                    UndoToast(message: pendingUndo.message) {
                        store.restore(pendingUndo.records)
                        self.pendingUndo = nil
                    }
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: pendingUndo.id) {
                        try? await Task.sleep(for: .seconds(8))
                        guard !Task.isCancelled else { return }
                        self.pendingUndo = nil
                    }
                }
            }
            .animation(.snappy(duration: 0.25), value: pendingUndo)
            .navigationSubtitle(subtitle(visible))
            .searchable(text: $query, placement: .toolbar, prompt: "Search text, dates, sizes")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $filter) {
                        Text("All").tag(HistoryFilter.all)
                        Text("Screenshots").tag(HistoryFilter.screenshots)
                        Text("Recordings").tag(HistoryFilter.recordings)
                        Text("GIFs").tag(HistoryFilter.gifs)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(store.records.isEmpty)
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(200))
                showsSpinner = true
            }
    }

    @ViewBuilder
    private func content(_ visible: [HistoryRecord]) -> some View {
        if !store.isLoaded {
            if showsSpinner {
                ProgressView().controlSize(.small)
            }
        } else if store.records.isEmpty {
            if settings.historyLimit == 0 {
                ContentUnavailableView {
                    Label("History is off", systemImage: "clock.badge.xmark")
                } description: {
                    Text("Turn it on to keep your recent screenshots and recordings here.")
                } actions: {
                    Button("Turn On History") { settings.historyLimit = 100 }
                }
            } else {
                ContentUnavailableView {
                    Label("No captures yet", systemImage: "camera.viewfinder")
                } description: {
                    Text(emptyHint)
                }
            }
        } else if visible.isEmpty {
            ContentUnavailableView {
                Label(query.isEmpty ? "No \(filterNoun) yet" : "No results for \u{201C}\(query)\u{201D}", systemImage: query.isEmpty ? filterSymbol : "magnifyingglass")
            } description: {
                Text(query.isEmpty ? "Captures of this kind show up here." : "Search looks at the text in screenshots, the date and the size.")
            } actions: {
                if !query.isEmpty {
                    Button("Clear Search") { query = "" }
                }
                if filter != .all {
                    Button("Show All Captures") { filter = .all }
                }
            }
        } else {
            HistoryGrid(store: store, days: HistoryDays.group(visible)) { records in
                remove(records, message: records.count == 1 ? "Capture deleted" : "\(records.count) captures deleted")
            }
        }
    }

    private var emptyHint: String {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: .captureArea) else {
            return "Screenshots and recordings you take show up here."
        }
        return "Screenshots and recordings you take show up here. Press \(shortcut) to capture an area."
    }

    private var filterNoun: String {
        switch filter {
        case .all: "captures"
        case .screenshots: "screenshots"
        case .recordings: "recordings"
        case .gifs: "GIFs"
        }
    }

    private var filterSymbol: String {
        switch filter {
        case .all: "camera.viewfinder"
        case .screenshots: "photo"
        case .recordings: "video"
        case .gifs: "photo.stack"
        }
    }

    private func subtitle(_ visible: [HistoryRecord]) -> String {
        guard store.isLoaded, !store.records.isEmpty else { return "" }
        let total = store.records.count
        if visible.count == total { return total == 1 ? "1 capture" : "\(total) captures" }
        return "\(visible.count) of \(total)"
    }

    private func remove(_ records: [HistoryRecord], message: String) {
        guard !records.isEmpty else { return }
        store.delete(records)
        pendingUndo = PendingUndo(message: message, records: records)
    }

    static func dateTexts(for date: Date) -> [String] {
        var texts = [
            date.formatted(date: .abbreviated, time: .shortened),
            date.formatted(date: .numeric, time: .omitted),
            date.formatted(.dateTime.weekday(.wide).month(.wide).year()),
        ]
        if Calendar.current.isDateInToday(date) { texts.append("today") }
        if Calendar.current.isDateInYesterday(date) { texts.append("yesterday") }
        return texts
    }
}

private struct HistoryGrid: View {
    let store: HistoryStore
    let days: [HistoryDay]
    let delete: ([HistoryRecord]) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 184, maximum: 260), spacing: 16)], alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]) {
                ForEach(days, id: \.start) { day in
                    Section {
                        ForEach(day.records) { record in
                            HistoryCell(store: store, record: record) { delete([record]) }
                        }
                    } header: {
                        DayHeader(day: day)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }
}

private struct DayHeader: View {
    let day: HistoryDay

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.headline)
            Text(day.records.count == 1 ? "1 capture" : "\(day.records.count) captures")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(.bar)
        .padding(.horizontal, -20)
    }

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day.start) { return "Today" }
        if calendar.isDateInYesterday(day.start) { return "Yesterday" }
        let sameYear = calendar.isDate(day.start, equalTo: .now, toGranularity: .year)
        let format = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        return day.start.formatted(sameYear ? format : format.year())
    }
}

private struct UndoToast: View {
    let message: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(message)
                .font(.callout)
            Button("Undo", action: undo)
                .keyboardShortcut("z", modifiers: .command)
                .buttonStyle(.borderless)
                .font(.callout.weight(.semibold))
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

private struct ThumbnailKey: Hashable {
    let id: UUID
    let editedAt: Date?
}

private struct HistoryCell: View {
    let store: HistoryStore
    let record: HistoryRecord
    let delete: () -> Void
    @State private var thumbnail: CGImage?
    @State private var hovering = HistoryCell.startsHovering

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.quaternary.opacity(hovering ? 0.9 : 0.5))
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.08)))
                        .overlay(alignment: .bottomLeading) {
                            if let badge { badge.padding(6) }
                        }
                        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                        .padding(12)
                        .transition(.opacity)
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if hovering { actionBar.padding(6).transition(.opacity) }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(record.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.callout)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.15), value: thumbnail == nil)
        .onDrag { NSItemProvider(contentsOf: store.fileForDragging(record)) ?? NSItemProvider() }
        .help(helpText)
        .contextMenu {
            Button(record.kind == .image ? "Open in Editor" : "Open", systemImage: record.kind == .image ? "pencil.tip.crop.circle" : "play", action: open)
            Button("Copy", systemImage: "doc.on.doc", action: copy)
            if record.kind == .image {
                Button("Copy Text", systemImage: "text.viewfinder", action: copyText)
                Button("Pin to Screen", systemImage: "pin", action: pin)
            }
            Button("Show in Finder", systemImage: "folder", action: reveal)
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
        .task(id: ThumbnailKey(id: record.id, editedAt: record.editedAt)) {
            let url = store.thumbnailURL(for: record)
            thumbnail = await Task.detached { HistoryStore.loadThumbnail(at: url) }.value
        }
    }

    private static let startsHovering: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["PELLICLE_HISTORY_HOVER"] != nil
        #else
        false
        #endif
    }()

    private var helpText: String {
        record.kind == .image ? "Double-click to open in the editor" : "Double-click to play"
    }

    @ViewBuilder private var badge: (some View)? {
        if record.kind == .video {
            HStack(spacing: 4) {
                if !record.isGIF {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))
                }
                Text(record.isGIF ? "GIF" : duration)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.55), in: Capsule())
        }
    }

    private var actionBar: some View {
        HStack(spacing: 0) {
            barButton("doc.on.doc", "Copy", copy)
            if record.kind == .image { barButton("pin", "Pin to Screen", pin) }
            barButton(record.kind == .image ? "pencil.tip.crop.circle" : "play", record.kind == .image ? "Open in Editor" : "Open", open)
            barButton("folder", "Show in Finder", reveal)
            barButton("trash", "Delete", delete)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.6)))
        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
    }

    private func barButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var duration: String {
        let seconds = Int((record.duration ?? 0).rounded())
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }

    private var detail: String {
        let size = "\(record.pointWidth) \u{00D7} \(record.pointHeight)"
        switch record.kind {
        case .image: return record.editedAt == nil ? size : "Annotated, \(size)"
        case .video: return record.isGIF ? "GIF, \(size)" : "Recording, \(size)"
        }
    }

    private func open() {
        switch record.kind {
        case .image:
            guard let capture = store.capture(for: record) else { return HUD.show("The capture's file is missing", symbol: "exclamationmark.triangle") }
            AppCoordinator.shared.perform(.annotate(capture), userInitiated: true)
        case .video where record.isGIF:
            NSWorkspace.shared.open(store.fileURL(for: record))
        case .video:
            AppCoordinator.shared.perform(.editVideo(store.fileURL(for: record), createdAt: record.createdAt), userInitiated: true)
        }
    }

    private func copy() {
        guard let capture = store.flattenedCapture(for: record) else { return }
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
    }

    private func copyText() {
        Task {
            let text = await store.text(for: record)
            guard !text.isEmpty else {
                HUD.show("No text found", symbol: "text.viewfinder")
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            HUD.show("Copied text", symbol: "text.viewfinder")
        }
    }

    private func pin() {
        guard let capture = store.flattenedCapture(for: record) else { return }
        AppCoordinator.shared.perform(.pin(capture), userInitiated: true)
    }

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: record)])
    }
}
