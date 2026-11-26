import AppKit
import InkNoteCore
import UniformTypeIdentifiers

/// Hiện hộp thoại dạng sheet gắn vào `window` (không chặn cả app, đúng cửa sổ của tab); không có cửa sổ → `runModal()`.
@MainActor
func presentPanel(_ panel: NSSavePanel, in window: NSWindow?, completion: @escaping (NSApplication.ModalResponse) -> Void) {
    if let window {
        panel.beginSheetModal(for: window, completionHandler: completion)
    } else {
        completion(panel.runModal())
    }
}

/// Các hộp thoại mở/lưu file (NSOpenPanel/NSSavePanel) — thuộc về app, gọi các API thuần của InkNoteCore.
extension NotebookEditor {
    func importDocumentsWithPanel(in window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = DocumentImporter.allowedTypes
        panel.message = notebook.isWhiteboard
            ? "Chọn PDF, Word, RTF, TXT/MD hoặc ảnh để chèn vào bảng (mỗi trang thành một ảnh)"
            : "Chọn PDF, Word, RTF, TXT/MD hoặc ảnh để chèn thành trang mới"
        presentPanel(panel, in: window) { [self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            if notebook.isWhiteboard, let pid = currentPage?.id {
                let at = viewportCenter ?? .zero
                Task { await insertDocumentsAsImages(urls, on: pid, at: at) }
                return
            }
            let at = currentPageIndex
            Task { await insertDocuments(urls, after: at) }
        }
    }

    func insertImagesWithPanel(in window: NSWindow?) {
        guard let pid = currentPage?.id else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        presentPanel(panel, in: window) { [self] response in
            guard response == .OK else { return }
            for url in panel.urls { addImageElement(from: url, to: pid, at: nil) }
        }
    }

    func exportPDFWithPanel(in window: NSWindow?) {
        endAllTextEditing()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = notebook.title + ".pdf"
        presentPanel(panel, in: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await exportPDF(to: url)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch {
                    errorMessage = "Xuất PDF thất bại: \(error.localizedDescription)"
                }
            }
        }
    }

    func exportCurrentPagePNG(in window: NSWindow?) {
        endAllTextEditing()
        let index = currentPageIndex
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = notebook.isWhiteboard ? "\(notebook.title).png" : "\(notebook.title) - trang \(index + 1).png"
        presentPanel(panel, in: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    let out = try await exportPNG(at: index, to: url, scale: 3)
                    if out.scaledDown {
                        errorMessage = "Trang quá lớn nên ảnh được thu nhỏ còn \(Int(out.pixelSize.width)) × \(Int(out.pixelSize.height)) px (giới hạn \(Int(PageRenderer.maxExportSide)) px mỗi cạnh, ~\(Int(PageRenderer.maxExportPixels / 1_000_000)) megapixel)."
                    }
                } catch {
                    errorMessage = "Xuất PNG thất bại: \(error.localizedDescription)"
                }
            }
        }
    }
}
