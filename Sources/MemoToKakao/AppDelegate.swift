import AppKit
import SwiftUI
import Carbon.HIToolbox
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings.shared
    private var store: OutboxStore!
    private var auth: KakaoAuth!
    private var pipeline: DeliveryPipeline!
    private var weeklyEcho: WeeklyEcho!
    private let hotkey = HotkeyManager()
    private let searchHotkey = HotkeyManager()
    private var statusItem: NSStatusItem!
    private var summaryItem: NSMenuItem!
    private var openCaptureItem: NSMenuItem!
    private var searchMenuItem: NSMenuItem!
    private var settingsMenuItem: NSMenuItem!
    private var retryMenuItem: NSMenuItem!
    private var quitMenuItem: NSMenuItem!
    private var capture: CapturePanelController!
    private var search: SearchPaletteController!
    private var viewer: NoteViewerController!
    private var viewerServer: NoteViewerServer!
    private var settingsWindow: NSWindow?
    private var lastHotkeyAt = Date.distantPast
    private var wasLoggedIn = false
    private var rhythmTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMainMenu()

        store = OutboxStore()
        auth = KakaoAuth()
        pipeline = DeliveryPipeline(store: store, auth: auth, settings: settings)

        viewer = NoteViewerController(store: store)
        viewerServer = NoteViewerServer(store: store)
        viewerServer.start()

        search = SearchPaletteController(store: store)
        search.onOpenNote = { [weak self] id in
            self?.viewer.show(noteID: id)
        }

        capture = CapturePanelController(settings: settings)
        capture.onSubmit = { [weak self] text, context, threadID in
            self?.handleCapture(text, context: context, threadID: threadID)
        }
        // 창을 닫을 때 더블 프레스 기준 시각을 초기화해, 바로 다시 열어도 자동 체이닝되지 않게 합니다.
        capture.onHide = { [weak self] in
            self?.lastHotkeyAt = .distantPast
        }

        weeklyEcho = WeeklyEcho(store: store, settings: settings)
        weeklyEcho.onCompose = { [weak self] summary in
            guard let self else { return }
            let note = self.store.enqueue(body: summary, frontApp: "MemoToKakao")
            self.store.update(id: note.id) { $0.isWeekly = true }
            Task { await self.pipeline.deliver(noteID: note.id) }
        }

        configureStatusItem()
        bindCaptureRhythm()
        bindLoginRetry()

        hotkey.onTrigger = { [weak self] in
            Task { @MainActor in
                guard let self else { return }

                let now = Date()
                let chainDelay = self.settings.chainDelay
                let isDoublePress = now.timeIntervalSince(self.lastHotkeyAt) < chainDelay
                self.lastHotkeyAt = now

                let last = self.lastChainNote()
                let tags = last?.tags.map { "#\($0) " }.joined() ?? ""
                let hint = self.hint(for: last)

                if self.capture.isVisible {
                    // 같은 단축키의 두 번째 입력은 체이닝, 그 외에는 창을 닫습니다.
                    // 체이닝은 캡처당 한 번만 적용하므로, 적용된 뒤에는 대기 없이 바로 닫습니다.
                    if isDoublePress, !self.capture.isChainApplied, let last {
                        self.capture.chain(prefill: tags, threadOf: last.id, threadHint: hint)
                    } else {
                        self.capture.hide()
                    }
                    return
                }

                // 보너스: 설정한 지연 시간 안에 두 번 누르면 마지막 메모의 태그를 이어 씁니다.
                if isDoublePress, let last {
                    self.capture.show(prefill: tags, threadOf: last.id, threadHint: hint)
                } else {
                    self.capture.show()
                }
            }
        }
        hotkey.register(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey), id: 1)

        // ⑥ 검색 팔레트: 설정 창을 열지 않고 기록을 꺼냅니다.
        searchHotkey.onTrigger = { [weak self] in
            Task { @MainActor in self?.search.toggle() }
        }
        searchHotkey.register(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey), id: 2)

        pipeline.start()
        weeklyEcho.start()

        if !settings.isConfigured {
            showSettingsWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pipeline.stop()
        weeklyEcho.stop()
        viewerServer.stop()
        hotkey.unregister()
        searchHotkey.unregister()
        rhythmTimer?.invalidate()
        cancellables.removeAll()
    }

    /// memotokakao://note/<id> 형태의 링크를 노트 뷰어로 엽니다.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme?.lowercased() == "memotokakao" else { continue }
            if url.host?.lowercased() == "search" {
                search.show()
                continue
            }
            if let id = UUID(uuidString: url.lastPathComponent) {
                viewer.show(noteID: id)
            }
        }
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "MemoToKakao 정보", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "MemoToKakao 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // ⌘W로 현재 창(메모 뷰어·검색 팔레트·설정·캡처 패널)을 닫을 수 있게 합니다.
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "파일")
        let closeItem = NSMenuItem(title: "닫기", action: #selector(closeKeyWindow), keyEquivalent: "w")
        closeItem.target = self
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu

        // 메인 메뉴가 없으면 ⌘V/⌘C/⌘A 같은 표준 편집 단축키가 텍스트 필드에 전달되지 않습니다.
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "다시 실행", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사하기", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "MemoToKakao")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.toolTip = "MemoToKakao · ⌃⌥M"
        }

        let menu = NSMenu()
        menu.delegate = self

        summaryItem = NSMenuItem(title: "대기 0건", action: nil, keyEquivalent: "")
        summaryItem.isEnabled = false
        menu.addItem(summaryItem)
        menu.addItem(.separator())

        openCaptureItem = NSMenuItem(title: "메모 열기 (⌃⌥M)", action: #selector(openCapture), keyEquivalent: "")
        openCaptureItem.target = self
        menu.addItem(openCaptureItem)

        searchMenuItem = NSMenuItem(title: "메모 검색 (⌘⇧M)", action: #selector(openSearch), keyEquivalent: "")
        searchMenuItem.target = self
        menu.addItem(searchMenuItem)

        settingsMenuItem = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settingsMenuItem.target = self
        menu.addItem(settingsMenuItem)

        retryMenuItem = NSMenuItem(title: "대기열 재전송", action: #selector(retryAll), keyEquivalent: "")
        retryMenuItem.target = self
        menu.addItem(retryMenuItem)

        menu.addItem(.separator())
        quitMenuItem = NSMenuItem(title: "종료", action: #selector(quit), keyEquivalent: "q")
        quitMenuItem.target = self
        menu.addItem(quitMenuItem)

        statusItem.menu = menu
        updateCaptureRhythmTitle()
    }

    private func bindCaptureRhythm() {
        store.$notes
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateCaptureRhythmTitle() }
            }
            .store(in: &cancellables)

        settings.$captureRhythmEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateCaptureRhythmTitle() }
            }
            .store(in: &cancellables)

        settings.$language
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateCaptureRhythmTitle() }
            }
            .store(in: &cancellables)

        // 자정이 지나도 메뉴바의 오늘 캡처 수/연속일이 갱신되도록 주기적으로 확인합니다.
        rhythmTimer?.invalidate()
        rhythmTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateCaptureRhythmTitle() }
        }
    }

    /// 로그인이 끝나면 설정 전에 쌓아 둔 큐만 자동으로 흘려보냅니다.
    /// (토큰 갱신 때마다 수동·중복 보류 노트를 다시 보내지 않도록 로그인 전이에서만 동작합니다.)
    private func bindLoginRetry() {
        auth.$tokens
            .receive(on: RunLoop.main)
            .sink { [weak self] tokens in
                guard let self else { return }
                let loggedIn = tokens != nil
                let justLoggedIn = loggedIn && !self.wasLoggedIn
                self.wasLoggedIn = loggedIn
                guard justLoggedIn else { return }
                Task { @MainActor in self.pipeline.retryDue() }
            }
            .store(in: &cancellables)
        wasLoggedIn = auth.isLoggedIn
    }

    private func updateCaptureRhythmTitle() {
        guard let button = statusItem?.button else { return }
        let today = store?.todayCount ?? 0
        let streak = store?.captureStreak ?? 0
        let issues = store?.issueCount ?? 0
        let warning = issues > 0 ? " ⚠︎\(issues)" : ""

        if settings.captureRhythmEnabled {
            button.title = L10n.t("\(today) · \(streak)일", "\(today) · \(streak)d") + warning
            var tooltip = L10n.t(
                "오늘 캡처 \(today)건 · 연속 \(streak)일",
                "\(today) captures today · \(streak)-day streak"
            )
            if issues > 0 {
                tooltip += L10n.t(" · 확인 필요 \(issues)건", " · \(issues) need attention")
            }
            button.toolTip = tooltip
        } else {
            button.title = issues > 0 ? "⚠︎\(issues)" : ""
            button.toolTip = issues > 0
                ? L10n.t("확인 필요 \(issues)건", "\(issues) need attention")
                : "MemoToKakao · ⌃⌥M"
        }
        button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateCaptureRhythmTitle()
        let failureText = store.issueCount > 0 ? L10n.t(" · 확인 필요 \(store.issueCount)건", " · \(store.issueCount) need attention") : ""
        summaryItem.title = L10n.t(
            "오늘 캡처 \(store.todayCount)건 · 연속 \(store.captureStreak)일 · 대기 \(store.pending.count)건 · 완료 \(store.sentCount)건\(failureText) · \(pipeline.lastStatus)",
            "Today \(store.todayCount) captures · \(store.captureStreak)-day streak · \(store.pending.count) pending · \(store.sentCount) sent\(failureText) · \(pipeline.lastStatus)"
        )
        openCaptureItem.title = L10n.t("메모 열기 (⌃⌥M)", "Open memo (⌃⌥M)")
        searchMenuItem.title = L10n.t("메모 검색 (⌘⇧M)", "Search memos (⌘⇧M)")
        settingsMenuItem.title = L10n.t("설정…", "Settings…")
        retryMenuItem.title = L10n.t("대기열 재전송", "Retry queue")
        quitMenuItem.title = L10n.t("종료", "Quit")
    }

    @objc private func openCapture() {
        Task { @MainActor in self.capture.toggle() }
    }

    @objc private func closeKeyWindow() {
        guard let key = NSApp.keyWindow else { return }
        if capture.isVisible, capture.isKeyWindow {
            capture.hide()
            return
        }
        if search.isVisible, search.isKeyWindow {
            search.hide()
            return
        }
        if viewer.owns(key) {
            viewer.close()
            return
        }
        key.performClose(nil)
    }

    @objc private func openSearch() {
        search.show()
    }

    @objc private func openSettings() {
        showSettingsWindow()
    }

    @objc private func retryAll() {
        pipeline.retryAll()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func lastChainNote() -> Note? {
        store.notes.first { $0.isWeekly != true }
    }

    private func hint(for note: Note?) -> String? {
        guard let note else { return nil }
        let line = note.body.components(separatedBy: .newlines).first ?? note.body
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(28))
    }

    private func showSettingsWindow() {
        if settingsWindow == nil {
            let view = SettingsView(
                settings: settings,
                auth: auth,
                store: store,
                onLogin: { [weak self] in self?.login() },
                onReconsent: { [weak self] in self?.reconsent() },
                onLogout: { [weak self] in self?.auth.logout() },
                onTestSend: { [weak self] in self?.sendTestNote() },
                onRetryAll: { [weak self] in self?.pipeline.retryAll() }
            )
            let hosting = NSHostingView(rootView: view)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MemoToKakao"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            // macOS 27의 네이티브 Liquid Glass 신호등이 이 타이틀바 스타일에서 렌더링됩니다.
            window.toolbarStyle = .unifiedCompact
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            window.backgroundColor = .windowBackgroundColor
            window.contentView = hosting
            window.center()
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 600, height: 640)
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func login() {
        guard settings.isConfigured else {
            auth.report(L10n.t("REST API 키를 먼저 저장하세요.", "Save the REST API key first."))
            return
        }
        showSettingsWindow()
        Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            do {
                try await auth.login(settings: settings)
            } catch {
                auth.report(error.localizedDescription)
            }
        }
    }

    private func reconsent() {
        guard settings.isConfigured else {
            auth.report(L10n.t("REST API 키를 먼저 저장하세요.", "Save the REST API key first."))
            return
        }
        showSettingsWindow()
        Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            do {
                try await auth.login(settings: settings, requestTalkScope: true)
            } catch {
                auth.report(error.localizedDescription)
            }
        }
    }

    private func sendTestNote() {
        handleCapture(
            L10n.t("테스트 메모 · MemoToKakao 연결 확인", "Test memo · MemoToKakao connection check"),
            context: NoteContext(appName: "MemoToKakao", windowTitle: nil, url: nil, filePath: nil)
        )
    }

    /// ⑩ 라우팅 → ⑪ 볼트 → ⑧ 아웃박스 → ③ Tier 0 전송의 단일 진입점.
    private func handleCapture(_ text: String, context: NoteContext?, threadID: UUID? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let routed = ActionRouter.route(trimmed)
        for action in routed.actions {
            ActionLog.append(action)
        }

        // 명령만 있는 메모는 슬래시 원문을 보내지 않고, 액션 초안/링크를 본문으로 사용합니다.
        let body = routed.messageBody(original: trimmed)
        let isVault = VaultTag.isVault(body: trimmed)
        let displayBody = isVault ? "🔒 볼트에 저장됨 (본문 숨김)" : body

        let note = store.enqueue(body: displayBody, frontApp: context?.appName, context: context)
        let validThread = threadID.flatMap { store.note(id: $0) != nil ? $0 : nil }
        store.update(id: note.id) {
            $0.tags = TagParser.tags(in: trimmed)
            $0.linkOverride = routed.linkOverride
            $0.isVault = isVault ? true : nil
            $0.threadID = validThread
            $0.routedAction = routed.actions.isEmpty
                ? nil
                : routed.actions.map(\.kind).joined(separator: ",")
        }

        if isVault {
            do {
                try VaultStore.save(trimmed, id: note.id)
            } catch {
                store.report("볼트 저장 실패: \(error.localizedDescription)")
                store.update(id: note.id) {
                    $0.state = .failed
                    $0.lastError = "볼트 저장 실패 — 전송하지 않았습니다."
                }
                return
            }
        }

        Task { await pipeline.deliver(noteID: note.id) }
    }
}
