import AppKit
import InkNoteCore
import SwiftUI

/// Thư mục lưu sổ: đường dẫn hiện tại (rút gọn `~`, chọn được, di chuột thấy đường dẫn đầy đủ) và các nút "Đổi…",
/// "Mặc định", "Hiện trong Finder". Đang dùng `INKNOTE_LIBRARY_ROOT` → chỉ hiện, không đổi được.
struct LibraryFolderRow: View {
    @ObservedObject var manager: WindowManager
    /// Quan sát để hàng cập nhật khi thư viện đổi thư mục (`root` là `@Published`).
    @ObservedObject var library: LibraryStore
    @Environment(\.hostWindow) private var hostWindow

    static let lockedNote = "Đang dùng INKNOTE_LIBRARY_ROOT, không đổi được ở đây."

    var body: some View {
        let root = manager.libraryRoot
        let locked = manager.isLibraryLocationLocked
        let busy = manager.libraryBusy != nil
        SettingsCard {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "folder")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous).fill(Theme.accentSoft))
                    .accessibilityHidden(true)
                Text((root.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(root.path)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.m)
            .frame(minHeight: 52)
            SettingsDivider()
            HStack(spacing: Theme.Space.s) {
                PillButton(title: "Đổi…") { manager.chooseLibraryFolder(from: window) }
                    .disabled(locked || busy)
                PillButton(title: "Mặc định", kind: .subtle) { manager.resetLibraryFolder(from: window) }
                    .disabled(locked || busy || manager.isLibraryAtDefaultLocation)
                Spacer(minLength: Theme.Space.m)
                PillButton(title: "Hiện trong Finder", symbol: "arrow.up.forward.app", kind: .subtle) {
                    NSWorkspace.shared.activateFileViewerSelecting([root])
                }
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.m)
            if locked {
                SettingsDivider()
                Text(Self.lockedNote)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.vertical, Theme.Space.m)
            }
        }
    }

    /// Cửa sổ đang hiện Cài đặt: sheet chọn thư mục và sheet tiến độ gắn vào đó.
    private var window: NSWindow? {
        hostWindow ?? manager.settingsTab.flatMap { manager.controller(containing: $0.id)?.window }
    }
}

/// Sheet tiến độ khi chuyển thư viện: một cửa sổ nhỏ có dòng "Đang chuyển thư viện…" và thanh tiến độ.
/// Không có cửa sổ cha (probe) → không hiện gì.
@MainActor
final class LibraryMoveProgressSheet: ObservableObject {
    @Published var progress: Double = 0
    let message: String
    private var sheet: NSWindow?
    private weak var parent: NSWindow?

    init(message: String) { self.message = message }

    func begin(on parent: NSWindow?) {
        guard let parent, parent.isVisible else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 96), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: LibraryMoveProgressView(model: self))
        self.parent = parent
        sheet = window
        parent.beginSheet(window)
    }

    func end() {
        guard let sheet else { return }
        parent?.endSheet(sheet)
        sheet.orderOut(nil)
        self.sheet = nil
    }
}

private struct LibraryMoveProgressView: View {
    @ObservedObject var model: LibraryMoveProgressSheet

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(model.message)
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.textPrimary)
            ProgressView(value: model.progress)
                .progressViewStyle(.linear)
                .tint(Theme.accent)
        }
        .padding(Theme.Space.xl)
        .frame(width: 320, alignment: .leading)
    }
}
