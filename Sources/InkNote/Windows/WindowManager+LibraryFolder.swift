import AppKit
import InkNoteCore

/// Thư mục lưu sổ: nơi đặt thư viện (biến môi trường > thư mục đã lưu > Application Support), hộp thoại khi thư mục đã
/// lưu không còn, và việc đổi thư mục (chuyển thư viện sang chỗ mới, hoặc dùng một thư viện có sẵn).
extension WindowManager {
    #if DEBUG
    /// Probe: không chặn bằng hộp thoại (nút đầu được coi là đã bấm; thư mục đã lưu mất thì dùng mặc định).
    static var suppressAlerts = false
    #endif

    static let libraryChangeFailedTitle = "Không đổi được thư mục lưu sổ"
    static let libraryMoveMessage = "Đang chuyển thư viện…"

    /// Nơi đặt thư viện, tính ở lần hỏi đầu. Thư mục đã lưu không còn (ổ đĩa chưa cắm) → hỏi lại cho tới khi chọn được
    /// thư mục khác hoặc dùng mặc định; không bao giờ tạo thư viện rỗng ở đường dẫn đã mất.
    var libraryLocation: LibraryLocation.Resolution {
        if let cachedLocation { return cachedLocation }
        var resolution = LibraryLocation.resolve(environment: ProcessInfo.processInfo.environment,
                                                 storedPath: AppSettingsStore.shared.libraryPath,
                                                 currentDirectory: FileManager.default.currentDirectoryPath,
                                                 applicationSupport: LibraryStore.applicationSupportRoot())
        if case .storedMissing(let missing) = resolution { resolution = resolveMissingFolder(missing) }
        cachedLocation = resolution
        return resolution
    }

    /// Thư mục của thư viện đã nạp; chưa nạp thì nơi đặt đã tính (không nạp thư viện).
    var libraryRoot: URL { loadedLibrary?.root ?? libraryLocation.url }

    /// `INKNOTE_LIBRARY_ROOT` đang quyết định thư mục: Cài đặt không đổi được.
    var isLibraryLocationLocked: Bool {
        if case .environment = libraryLocation { return true }
        return false
    }

    var isLibraryAtDefaultLocation: Bool { Self.samePath(libraryRoot, LibraryStore.applicationSupportRoot()) }

    /// Không đổi thư mục được giữa chừng một lần đổi khác: báo ở `tab` và trả `true`.
    func refuseIfChangingLibrary(_ tab: TabModel?) -> Bool {
        guard isChangingLibrary else { return false }
        tab?.errorMessage = Self.libraryBusyMessage
        return true
    }

    // MARK: - Thư mục đã lưu không còn

    /// "Chọn thư mục khác…" (huỷ, hoặc thư mục bị từ chối) → hỏi lại. "Dùng thư mục mặc định" → bỏ thư mục đã lưu,
    /// dùng Application Support (chỉ đổi sang, không chuyển gì: thư viện cũ đang ở chỗ không đọc được).
    private func resolveMissingFolder(_ missing: URL) -> LibraryLocation.Resolution {
        let fallback = LibraryStore.applicationSupportRoot()
        if alertsSuppressed {
            NSLog("InkNote: không tìm thấy thư mục lưu sổ \(missing.path); dùng thư mục mặc định.")
            return .applicationSupport(fallback)
        }
        while true {
            let response = runModalAlert("Không tìm thấy thư mục lưu sổ “\(Self.display(missing))”",
                                         "Có thể ổ đĩa chứa thư mục này chưa được cắm.",
                                         buttons: ["Chọn thư mục khác…", "Dùng thư mục mặc định"])
            if response == .alertSecondButtonReturn {
                AppSettingsStore.shared.libraryPath = nil
                return .applicationSupport(fallback)
            }
            let panel = Self.folderPanel()
            guard panel.runModal() == .OK, let url = panel.url else { continue }
            // Không có thư viện hiện tại: thư mục rỗng hay có thư viện đều là đổi sang, không bao giờ chuyển.
            guard case .switchTo(let target) = LibraryLocation.change(choosing: url, currentRoot: nil) else { continue }
            if Self.samePath(target, fallback) {
                AppSettingsStore.shared.libraryPath = nil
                return .applicationSupport(target)
            }
            AppSettingsStore.shared.libraryPath = target.path
            return .stored(target)
        }
    }

    // MARK: - Đổi thư mục

    /// "Đổi…": chọn thư mục rồi đổi theo quy tắc của `LibraryLocation.change(choosing:currentRoot:)`.
    func chooseLibraryFolder(from window: NSWindow?) {
        guard !isLibraryLocationLocked else { return }
        let panel = Self.folderPanel()
        presentPanel(panel, in: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            let change = LibraryLocation.change(choosing: url, currentRoot: library.root)
            Task { await applyLibraryChange(change, sheetParent: window) }
        }
    }

    /// "Mặc định": về Application Support (chuyển nếu ở đó trống, có thư viện thì đổi sang).
    func resetLibraryFolder(from window: NSWindow?) {
        guard !isLibraryLocationLocked else { return }
        let change = LibraryLocation.change(toDefault: LibraryStore.applicationSupportRoot(), currentRoot: library.root)
        Task { await applyLibraryChange(change, sheetParent: window) }
    }

    /// Đổi thư mục lưu sổ. Từ chối khi đang có tác vụ thư viện hay tab bận. Lưu rồi đóng mọi sổ đang mở ở tab và sổ ẩn
    /// của lớp vẽ màn hình (lưu lỗi → báo, không đóng gì), rồi chuyển (chép, kiểm tra, rồi mới xoá bản gốc; chạy nền,
    /// có sheet tiến độ) hoặc đổi sang thư viện có sẵn (`confirm`: hỏi trước). Lỗi → báo, vẫn dùng thư mục cũ. Xong →
    /// lưu thư mục mới, nạp lại thư viện và "Tab đã đóng" từ đó, mở lại các sổ còn trong thư viện mới ở đúng tab cũ.
    @discardableResult
    func applyLibraryChange(_ change: LibraryLocation.Change, sheetParent: NSWindow?, confirm: Bool = true) async -> Bool {
        let destination: URL, moving: Bool
        switch change {
        case .none: return true
        case .refuse(let message):
            await libraryAlert(message, in: sheetParent)
            return false
        case .switchTo(let url): destination = url; moving = false
        case .moveTo(let url): destination = url; moving = true
        }
        guard !refuseCloseIfBusy(windows.flatMap(\.orderedTabs), quitting: true), libraryBusy == nil,
              !isChangingLibrary else { return false }

        let old = library.root
        // Tab không ai sở hữu: khoá thao tác thư viện và hoãn tự xoá thùng rác, không tab nào hiện lớp phủ bận.
        libraryBusy = LibraryBusy(message: Self.libraryMoveMessage, tab: UUID())
        isChangingLibrary = true
        var remembered: [(tab: TabModel, notebook: UUID)] = []
        var leftovers: [String] = []
        func finish(_ ok: Bool) async -> Bool {
            isChangingLibrary = false
            for (tab, id) in remembered where controller(containing: tab.id) != nil && tab.isLibrary
                && library.notebooks.contains(where: { $0.id == id }) {
                open(id, in: tab)
            }
            if ok, !leftovers.isEmpty {
                await libraryAlert("Đã chuyển thư viện sang “\(Self.display(destination))”, nhưng không xoá được ở thư mục cũ: "
                    + leftovers.joined(separator: ", ") + ".", in: sheetParent)
            }
            libraryBusy = nil
            return ok
        }

        if case .switchTo = change, confirm {
            let answer = await libraryAlert("Dùng thư viện có sẵn?",
                                            "Thư mục “\(Self.display(destination))” đã có sổ InkNote. InkNote sẽ dùng thư viện đó; "
                                                + "thư viện hiện tại vẫn ở “\(Self.display(old))”.",
                                            buttons: ["Dùng thư viện này", "Huỷ"], in: sheetParent)
            guard answer == .alertFirstButtonReturn else { return await finish(false) }
        }

        // Sổ đang mở dở (từ trước khi bắt đầu; mở mới bị chặn): đợi mở xong để được lưu và đóng như các tab khác.
        func anyOpening() -> Bool {
            windows.flatMap(\.orderedTabs).contains { if case .opening = $0.content { return true } else { return false } }
        }
        for _ in 0..<200 where anyOpening() { try? await Task.sleep(for: .milliseconds(50)) }
        if anyOpening() {
            await libraryAlert(Self.libraryChangeFailedTitle, Self.libraryBusyMessage, in: sheetParent)
            return await finish(false)
        }

        // Lưu hết trước, chỉ đóng khi mọi sổ lưu được.
        let editing = windows.flatMap(\.orderedTabs).compactMap { tab in tab.editor.map { (tab: tab, editor: $0) } }
        if let failed = editing.first(where: { !$0.editor.flushAll() }) {
            reveal(tabID: failed.tab.id)
            await libraryAlert(Self.libraryChangeFailedTitle, Self.saveFailureMessage(failed.editor), in: sheetParent)
            return await finish(false)
        }
        for item in editing {
            remembered.append((item.tab, item.editor.id))
            backToLibrary(item.tab, force: true)   // vừa lưu xong: không còn gì để mất
        }

        let overlay = ScreenOverlayController.shared
        await overlay.openTask?.value
        if let editor = overlay.editor, !overlay.shutDown() {
            await libraryAlert(Self.libraryChangeFailedTitle, Self.saveFailureMessage(editor), in: sheetParent)
            return await finish(false)
        }

        let defaultRoot = LibraryStore.applicationSupportRoot()
        let isDefault = Self.samePath(destination, defaultRoot)
        if moving {
            let sheet = LibraryMoveProgressSheet(message: Self.libraryMoveMessage)
            sheet.begin(on: sheetParent)
            let mover = currentMover()
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try mover.move(from: old, to: destination, progress: { value in
                        Task { @MainActor in sheet.progress = value }
                    }, commit: {
                        // Lưu vị trí mới trước khi xoá bản gốc: nếu app chết giữa chừng, lần mở sau vẫn thấy đủ sổ.
                        DispatchQueue.main.sync {
                            MainActor.assumeIsolated {
                                AppSettingsStore.shared.libraryPath = isDefault ? nil : destination.path
                                self.cachedLocation = isDefault ? .applicationSupport(destination) : .stored(destination)
                            }
                        }
                    })
                }.value
                sheet.end()
                leftovers = result.leftovers
            } catch {
                sheet.end()
                await libraryAlert("Không chuyển được thư viện",
                                   "\(error.localizedDescription) Thư viện vẫn ở “\(Self.display(old))”.", in: sheetParent)
                return await finish(false)
            }
        }

        AppSettingsStore.shared.libraryPath = isDefault ? nil : destination.path
        library.relocate(to: destination)
        recentlyClosed.relocate(to: FileRecentlyClosedStorage(url: destination.appendingPathComponent(Self.recentlyClosedFile)))
        cachedLocation = isDefault ? .applicationSupport(destination) : .stored(destination)
        return await finish(true)
    }

    private func currentMover() -> LibraryMover {
        #if DEBUG
        return makeMover()
        #else
        return LibraryMover()
        #endif
    }

    // MARK: - Hộp thoại

    private var alertsSuppressed: Bool {
        #if DEBUG
        return Self.suppressAlerts
        #else
        return false
        #endif
    }

    private func recordAlert(_ title: String, _ text: String?) {
        #if DEBUG
        lastAlertText = text.map { "\(title)\n\($0)" } ?? title
        #endif
    }

    private static func makeAlert(_ title: String, _ text: String?, buttons: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        if let text { alert.informativeText = text }
        for name in buttons {
            let button = alert.addButton(withTitle: name)
            if name == "Huỷ" { button.keyEquivalent = "\u{1b}" }
        }
        return alert
    }

    /// Hộp thoại dạng sheet trên `window` (nếu còn hiện và chưa có sheet), không thì modal.
    @discardableResult
    private func libraryAlert(_ title: String, _ text: String? = nil, buttons: [String] = ["OK"],
                              in window: NSWindow?) async -> NSApplication.ModalResponse {
        recordAlert(title, text)
        guard !alertsSuppressed else { return .alertFirstButtonReturn }
        let alert = Self.makeAlert(title, text, buttons: buttons)
        if let window, window.isVisible, window.attachedSheet == nil {
            return await alert.beginSheetModal(for: window)
        }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    private func runModalAlert(_ title: String, _ text: String?, buttons: [String]) -> NSApplication.ModalResponse {
        recordAlert(title, text)
        NSApp.activate(ignoringOtherApps: true)
        return Self.makeAlert(title, text, buttons: buttons).runModal()
    }

    // MARK: - Tiện ích

    private static func folderPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Chọn"
        return panel
    }

    static func samePath(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Đường dẫn rút gọn bằng `~` để hiện cho người dùng.
    static func display(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
}
