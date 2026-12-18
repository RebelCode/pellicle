import AppKit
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
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.title = "Pellicle History"
        window.contentMinSize = NSSize(width: 520, height: 360)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingController(rootView: HistoryView(store: HistoryStore.shared))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 820, height: 600))
        if !QuietMode.isOn {
            window.setFrameAutosaveName("PellicleHistory")
        }
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { nil }
}

private struct HistoryView: View {
    let store: HistoryStore
    @State private var confirmingClear = false

    var body: some View {
        Group {
            if store.records.isEmpty {
                ContentUnavailableView(
                    "No captures yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Screenshots and recordings you take show up here.")
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 18)], spacing: 20) {
                        ForEach(store.records) { record in
                            HistoryCell(store: store, record: record)
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 360)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear History", systemImage: "trash") { confirmingClear = true }
                    .disabled(store.records.isEmpty)
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { store.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every capture from History. Files you saved elsewhere aren't touched.")
        }
    }
}

private struct HistoryCell: View {
    let store: HistoryStore
    let record: HistoryRecord
    @State private var thumbnail: CGImage?
    @State private var hovering = HistoryCell.startsHovering

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .padding(10)
                }
                if record.kind == .video {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.55), in: Circle())
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay(alignment: .bottom) {
                if hovering { actionBar.padding(8).transition(.opacity) }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { open() }

            VStack(alignment: .leading, spacing: 2) {
                Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contextMenu {
            Button("Open in Editor", systemImage: "pencil.tip.crop.circle", action: open)
            Button("Copy", systemImage: "doc.on.doc", action: copy)
            if record.kind == .image {
                Button("Pin", systemImage: "pin", action: pin)
            }
            Button("Reveal in Finder", systemImage: "folder", action: reveal)
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
        .task(id: record.id) {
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

    private var actionBar: some View {
        HStack(spacing: 2) {
            barButton("doc.on.doc", "Copy", copy)
            if record.kind == .image { barButton("pin", "Pin", pin) }
            barButton("pencil.tip.crop.circle", "Open in Editor", open)
            barButton("folder", "Reveal in Finder", reveal)
            barButton("trash", "Delete", delete)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
    }

    private func barButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var detail: String {
        switch record.kind {
        case .image:
            return "\(record.pointWidth) \u{00D7} \(record.pointHeight)"
        case .video:
            let seconds = Int((record.duration ?? 0).rounded())
            return "Video, \(seconds / 60):\(String(format: "%02d", seconds % 60))"
        }
    }

    private func open() {
        switch record.kind {
        case .image:
            guard let capture = store.capture(for: record) else { return }
            AppCoordinator.shared.perform(.annotate(capture), userInitiated: true)
        case .video:
            AppCoordinator.shared.perform(.editVideo(store.fileURL(for: record), createdAt: record.createdAt), userInitiated: true)
        }
    }

    private func copy() {
        guard let capture = store.capture(for: record) else { return }
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
    }

    private func pin() {
        guard let capture = store.capture(for: record) else { return }
        AppCoordinator.shared.perform(.pin(capture), userInitiated: true)
    }

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: record)])
    }

    private func delete() {
        store.delete(record)
    }
}
