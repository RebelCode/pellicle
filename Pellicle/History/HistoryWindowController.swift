import AppKit
import KeyboardShortcuts
import SwiftUI
import Utilities

final class HistoryWindowController: NSWindowController {
    private static var shared: HistoryWindowController?

    static func show(sendToBack: Bool = false, contentSize: CGSize? = nil) {
        let controller = shared ?? HistoryWindowController()
        shared = controller
        HistoryStore.shared.load()
        guard let window = controller.window else { return }
        if let contentSize {
            window.setContentSize(contentSize)
            window.center()
        }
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
    @State private var selection: UUID?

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

    private var hasCaptures: Bool { store.isLoaded && !store.records.isEmpty }

    var body: some View {
        let visible = visible
        VStack(spacing: 0) {
            if hasCaptures {
                filterBar
            }
            content(visible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
            .modifier(HistorySearchField(query: $query, isShown: hasCaptures))
            .task {
                try? await Task.sleep(for: .milliseconds(200))
                showsSpinner = true
            }
    }

    /// Lives under the toolbar so it never collapses into the toolbar's overflow menu in a narrow window.
    private var filterBar: some View {
        HStack {
            Picker("Show", selection: $filter) {
                Text("All").tag(HistoryFilter.all)
                Text("Screenshots").tag(HistoryFilter.screenshots)
                Text("Recordings").tag(HistoryFilter.recordings)
                Text("GIFs").tag(HistoryFilter.gifs)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            Spacer()
        }
        .padding(.horizontal, Design.Space.xl)
        .frame(height: Design.Bar.compactHeight)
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
                    Label {
                        Text("No captures yet")
                    } icon: {
                        Image(nsImage: StatusIcon.image(.idle))
                            .renderingMode(.template)
                            .resizable()
                            .frame(width: 48, height: 48)
                    }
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
            HistoryGrid(store: store, days: HistoryDays.group(visible), selection: $selection) { records in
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

/// Arrow keys move the selection, Return or Space opens it, Delete removes it, Command-C copies it and Escape
/// clears it. Clicking a tile selects it and gives the grid the keyboard.
private struct HistoryGrid: View {
    let store: HistoryStore
    let days: [HistoryDay]
    @Binding var selection: UUID?
    let delete: ([HistoryRecord]) -> Void
    @FocusState private var focused: Bool
    @State private var columns = 1
    @Environment(\.controlActiveState) private var activeState

    private static let minimumTileWidth: CGFloat = 184
    private static let spacing = Design.Space.lg
    private static let inset = Design.Space.xl

    private var records: [HistoryRecord] { days.flatMap(\.records) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: Self.minimumTileWidth, maximum: 260), spacing: Self.spacing)],
                    alignment: .leading, spacing: Self.spacing, pinnedViews: [.sectionHeaders]
                ) {
                    ForEach(days, id: \.start) { day in
                        Section {
                            ForEach(day.records) { record in
                                HistoryCell(
                                    store: store, record: record, selection: selectionStyle(for: record)
                                ) { delete([record]) }
                                    .id(record.id)
                                    .simultaneousGesture(TapGesture().onEnded {
                                        selection = record.id
                                        focused = true
                                    })
                            }
                        } header: {
                            DayHeader(day: day, showsCount: days.count > 1)
                        }
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.bottom, Design.Space.xxl)
                .background {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selection = nil
                            focused = true
                        }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                columns = GridNavigation.adaptiveColumns(
                    width: width - 2 * Self.inset, minimumItemWidth: Self.minimumTileWidth, spacing: Self.spacing
                )
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(phases: .down, action: handle)
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: Motion.layout)) { proxy.scrollTo(id) }
            }
            .onChange(of: records.map(\.id)) { _, ids in
                if let current = selection, !ids.contains(current) { selection = nil }
            }
            .onAppear(perform: applyDebugSelection)
        }
    }

    private func selectionStyle(for record: HistoryRecord) -> HistoryCell.Selection {
        guard selection == record.id else { return .none }
        return focused && activeState != .inactive || Self.debugEmphasis ? .emphasized : .unemphasized
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        let all = records
        let index = selection.flatMap { id in all.firstIndex { $0.id == id } }
        let navigation = GridNavigation(sectionCounts: days.map(\.records.count), columns: columns)
        let direction: GridNavigation.Direction? = switch press.key {
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        case .downArrow: .down
        default: nil
        }
        if let direction {
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            if let next = navigation.move(from: index, direction) { selection = all[next].id }
            return .handled
        }
        if press.key == .escape {
            guard selection != nil else { return .ignored }
            selection = nil
            return .handled
        }
        guard let index else { return .ignored }
        let record = all[index]
        switch press.key {
        case .return, .space:
            HistoryActions.open(record, store: store)
        case .delete, .deleteForward:
            let neighbour = all.indices.contains(index + 1) ? all[index + 1] : index > 0 ? all[index - 1] : nil
            delete([record])
            selection = neighbour?.id
        case KeyEquivalent("c") where press.modifiers == .command:
            HistoryActions.copy(record, store: store)
        case KeyEquivalent("p") where press.modifiers == .command:
            HistoryActions.print(record, store: store)
        default:
            return .ignored
        }
        return .handled
    }

    private static let debugEmphasis: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["PELLICLE_HISTORY_FOCUSED"] != nil
        #else
        false
        #endif
    }()

    private func applyDebugSelection() {
        #if DEBUG
        let all = records
        if let index = ProcessInfo.processInfo.environment["PELLICLE_HISTORY_SELECT"].flatMap(Int.init), all.indices.contains(index) {
            selection = all[index].id
        }
        #endif
    }
}

private struct DayHeader: View {
    let day: HistoryDay
    let showsCount: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.sm) {
            Text(title)
                .font(.headline)
            if showsCount {
                Text(day.records.count == 1 ? "1 capture" : "\(day.records.count) captures")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, Design.Space.xl)
        .padding(.top, Design.Space.sm)
        .padding(.bottom, Design.Space.xxs)
        .background(.bar)
        .padding(.horizontal, -Design.Space.xl)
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
    enum Selection {
        case none, unemphasized, emphasized
    }

    let store: HistoryStore
    let record: HistoryRecord
    let selection: Selection
    let delete: () -> Void
    @State private var thumbnail: CGImage?
    @State private var hovering = HistoryCell.startsHovering
    @State private var shareAnchor = ShareAnchor()
    @Environment(\.colorScheme) private var colorScheme

    private static let tileShape = RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous)
    private static let thumbnailShape = RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.sm) {
            ZStack {
                Self.tileShape
                    .fill(.quaternary.opacity(hovering || selection != .none ? 0.9 : 0.5))
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2)
                        .resizable()
                        .scaledToFit()
                        .clipShape(Self.thumbnailShape)
                        .overlay(Self.thumbnailShape.strokeBorder(.primary.opacity(0.08)))
                        .overlay(alignment: .bottomLeading) {
                            if let badge { badge.padding(Design.Space.xs) }
                        }
                        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                        .padding(Design.Space.md)
                        .transition(.opacity)
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .shareAnchor(shareAnchor)
            .overlay {
                if selection != .none {
                    Self.tileShape.strokeBorder(selectionColor, lineWidth: 2.5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if hovering { actionBar.padding(Design.Space.xs).transition(.opacity) }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(record.createdAt.formatted(HistoryCaption.clockTime))
                    .font(.callout)
                    .lineLimit(1)
                Text(HistoryCaption.detail(for: record))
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
        .animation(.easeOut(duration: Motion.hover), value: hovering)
        .animation(.easeOut(duration: Motion.hover), value: thumbnail == nil)
        .onDrag { NSItemProvider(contentsOf: store.fileForDragging(record)) ?? NSItemProvider() }
        .help(helpText)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selection == .none ? [] : .isSelected)
        .contextMenu {
            Button(openTitle, systemImage: openSymbol, action: open)
            Button("Copy", systemImage: Design.Symbol.copy, action: copy)
            if record.kind == .image {
                Button("Copy Text", systemImage: Design.Symbol.ocr, action: copyText)
                Button("Pin to Screen", systemImage: Design.Symbol.pin, action: pin)
            }
            Button("Show in Finder", systemImage: Design.Symbol.reveal, action: reveal)
            Divider()
            Button("Share\u{2026}", systemImage: Design.Symbol.share, action: share)
            if record.kind == .image {
                Button("Print\u{2026}", systemImage: "printer", action: print)
            }
            Divider()
            Button("Delete", systemImage: Design.Symbol.delete, role: .destructive, action: delete)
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

    private var selectionColor: Color {
        Color(nsColor: selection == .emphasized ? .controlAccentColor : .unemphasizedSelectedContentBackgroundColor)
    }

    private var openTitle: String {
        switch record.kind {
        case .image: "Open in Editor"
        case .video where record.isGIF: "Open"
        case .video: "Edit Video"
        }
    }

    private var openSymbol: String {
        switch record.kind {
        case .image: Design.Symbol.annotate
        case .video where record.isGIF: "play"
        case .video: "film"
        }
    }

    private var helpText: String {
        switch record.kind {
        case .image: "Double-click to open in the editor"
        case .video where record.isGIF: "\(HistoryCaption.size(of: record)). Double-click to play."
        case .video: "\(HistoryCaption.size(of: record)). Double-click to edit."
        }
    }

    @ViewBuilder private var badge: (some View)? {
        if record.kind == .video {
            Group {
                if record.isGIF {
                    Text("GIF")
                        .font(Design.Typography.caption.font)
                        .padding(.horizontal, Design.Space.sm)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 20)
                }
            }
            .foregroundStyle(.white)
            .frame(height: 20)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityHidden(true)
        }
    }

    private var actionBar: some View {
        let shape = RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous)
        return HStack(spacing: 0) {
            barButton(Design.Symbol.copy, "Copy", copy)
            if record.kind == .image { barButton(Design.Symbol.pin, "Pin to Screen", pin) }
            barButton(openSymbol, openTitle, open)
            barButton(Design.Symbol.reveal, "Show in Finder", reveal)
            barButton(Design.Symbol.delete, "Delete", delete)
        }
        .buttonStyle(IconButtonStyle(size: .small))
        .padding(Design.Space.xxs)
        .background {
            // A solid backing under the material keeps the bar one colour over any thumbnail.
            shape.fill(colorScheme == .dark ? Color.black.opacity(0.6) : Color.white)
            shape.fill(.regularMaterial)
        }
        .overlay(shape.strokeBorder(colorScheme == .dark ? .white.opacity(0.14) : .black.opacity(0.08), lineWidth: Design.Floating.hairlineWidth))
        .shadow(color: Design.Floating.contactShadow.color, radius: Design.Floating.contactShadow.radius, y: Design.Floating.contactShadow.y)
        .shadow(color: Design.Floating.ambientShadow.color, radius: Design.Floating.ambientShadow.radius, y: Design.Floating.ambientShadow.y)
    }

    private func barButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .help(help)
        .accessibilityLabel(help)
    }

    private func open() {
        HistoryActions.open(record, store: store)
    }

    private func copy() {
        HistoryActions.copy(record, store: store)
    }

    private func share() {
        guard let view = shareAnchor.view else { return }
        Sharing.show([store.fileForDragging(record)], from: view)
    }

    private func print() {
        HistoryActions.print(record, store: store)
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

/// The toolbar search field, left out until there's something to search.
private struct HistorySearchField: ViewModifier {
    @Binding var query: String
    let isShown: Bool

    func body(content: Content) -> some View {
        if isShown {
            content.searchable(
                text: $query, placement: .toolbar,
                prompt: SettingsStore.shared.historyTextSearch ? "Search text, dates, sizes" : "Search dates, sizes"
            )
        } else {
            content
        }
    }
}

/// What a History tile does, shared by its buttons, its menu and the grid's keyboard handling.
private enum HistoryActions {
    static func open(_ record: HistoryRecord, store: HistoryStore) {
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

    static func copy(_ record: HistoryRecord, store: HistoryStore) {
        guard let capture = store.flattenedCapture(for: record) else { return }
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
    }

    /// Prints a screenshot with its annotations, as a sheet on the History window.
    static func print(_ record: HistoryRecord, store: HistoryStore) {
        guard record.kind == .image else { return }
        guard let capture = store.flattenedCapture(for: record) else { return HUD.show("The capture's file is missing", symbol: "exclamationmark.triangle") }
        let title = store.fileURL(for: record).deletingPathExtension().lastPathComponent
        ImagePrinter.print(capture, title: title, from: NSApp.windows.first { $0.windowController is HistoryWindowController && $0.isVisible })
    }
}
