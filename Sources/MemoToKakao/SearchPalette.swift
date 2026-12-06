import AppKit
import SwiftUI
import Combine

@MainActor
final class SearchModel: ObservableObject {
    @Published var query = ""
    @Published var results: [Note] = []
    @Published var selected = 0

    let store: OutboxStore
    private var cancellables = Set<AnyCancellable>()

    init(store: OutboxStore) {
        self.store = store
        store.$notes
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            .store(in: &cancellables)
        refresh()
    }

    func refresh() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            results = Array(store.notes.prefix(40))
        } else {
            results = Array(store.search(trimmed).prefix(60))
        }
        if selected >= results.count {
            selected = max(results.count - 1, 0)
        }
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selected = min(max(selected + delta, 0), results.count - 1)
    }

    var selectedNote: Note? {
        guard results.indices.contains(selected) else { return nil }
        return results[selected]
    }
}

@MainActor
final class SearchPaletteController {
    private let store: OutboxStore
    private let model: SearchModel
    private let panel = SearchPalette()
    private var hosting: NSHostingView<SearchPaletteView>?
    private var resignObserver: NSObjectProtocol?

    var onOpenNote: ((UUID) -> Void)?
    var onDeleteNote: ((UUID) -> Void)?

    init(store: OutboxStore) {
        self.store = store
        self.model = SearchModel(store: store)
        panel.onCancel = { [weak self] in self?.hide() }
        // 바깥을 클릭하면 검색 팔레트를 닫습니다.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
    }

    deinit {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
    }

    var isVisible: Bool { panel.isVisible }
    var isKeyWindow: Bool { panel.isKeyWindow }

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    func show() {
        model.query = ""
        model.refresh()
        model.selected = 0

        if hosting == nil {
            let view = SearchPaletteView(
                model: model,
                onOpen: { [weak self] id in
                    self?.hide()
                    self?.onOpenNote?(id)
                },
                onDelete: { [weak self] id in
                    self?.store.delete(id: id)
                    self?.onDeleteNote?(id)
                },
                onClose: { [weak self] in self?.hide() }
            )
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(origin: .zero, size: panel.frame.size)
            hosting.autoresizingMask = [.width, .height]
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hosting
            self.hosting = hosting
        }

        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(
                x: screen.midX - panel.frame.width / 2,
                y: screen.midY - panel.frame.height / 2 + 60
            ))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel.orderOut(nil)
    }
}

final class SearchPalette: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 440),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .utilityWindow
        isReleasedWhenClosed = false
    }
}

struct SearchPaletteView: View {
    @ObservedObject var model: SearchModel
    let onOpen: (UUID) -> Void
    let onDelete: (UUID) -> Void
    let onClose: () -> Void

    @FocusState private var queryFocused: Bool

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.t("메모 검색 — 본문·태그·앱·URL", "Search memos — body, tags, app, URL"), text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($queryFocused)
                    .onSubmit { openSelected() }
                    .onChange(of: model.query) { _, _ in model.refresh() }
                Text("\(model.results.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.t("닫기 (esc)", "Close (esc)"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider().opacity(0.35)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if model.results.isEmpty {
                            Text(L10n.t("일치하는 메모가 없습니다.", "No matching memos."))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 30)
                                .frame(maxWidth: .infinity)
                        }
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, note in
                            row(note, selected: index == model.selected)
                                .id(note.id)
                                .onTapGesture {
                                    model.selected = index
                                    onOpen(note.id)
                                }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selected) { _, newValue in
                    if model.results.indices.contains(newValue) {
                        proxy.scrollTo(model.results[newValue].id, anchor: .center)
                    }
                }
            }

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                Text(L10n.t("↑↓ 선택 · ⏎ 열기 · 휴지통 삭제 · esc 닫기", "↑↓ select · ⏎ open · trash to delete · esc close"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(L10n.t("닫기", "Close"), action: onClose)
                    .memoGlassButton()
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(10)
        .memoGlassPanel(cornerRadius: 24)
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .padding(14)
        .onAppear {
            DispatchQueue.main.async {
                queryFocused = true
            }
        }
        .onKeyPress(.upArrow) {
            model.move(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            model.move(1)
            return .handled
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
        .onExitCommand(perform: onClose)
        .onKeyPress(.return) {
            openSelected()
            return .handled
        }
    }

    private func openSelected() {
        guard let note = model.selectedNote else { return }
        onOpen(note.id)
    }

    private func row(_ note: Note, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(note.body.replacingOccurrences(of: "\n", with: " ").prefix(120)))
                    .font(.system(size: 13))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(Self.stamp.string(from: note.createdAt))
                    if let app = note.sourceApp, !app.isEmpty {
                        Text("· \(app)")
                    }
                    ForEach(note.tags.prefix(2), id: \.self) { tag in
                        Text("#\(tag)")
                    }
                    if note.threadID != nil {
                        Text("↳")
                    }
                    if note.isVaultNote {
                        Text("🔒")
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }

            Button {
                onDelete(note.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(L10n.t("이 메모를 삭제", "Delete this memo"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}
