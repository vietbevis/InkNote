import Combine
import Foundation

/// Mỗi sổ chỉ mở trong tối đa một tab. Chủ sở hữu là id của tab (không đổi khi tab chuyển cửa sổ).
@MainActor
public final class OpenNotebookRegistry: ObservableObject {
    /// notebook id → tab id
    @Published public private(set) var owners: [UUID: UUID] = [:]
    /// Mỗi lần claim có một token riêng, để `open` biết claim của mình còn nguyên sau khi `load` xong.
    private var tokens: [UUID: UUID] = [:]

    public init() {}

    public enum Claim: Equatable { case claimed, alreadyOpen(tab: UUID) }

    public func claim(_ notebook: UUID, for tab: UUID) -> Claim {
        if let owner = owners[notebook] { return owner == tab ? .claimed : .alreadyOpen(tab: owner) }
        owners[notebook] = tab
        tokens[notebook] = UUID()
        return .claimed
    }

    public func release(_ notebook: UUID, from tab: UUID) {
        guard owners[notebook] == tab else { return }
        owners[notebook] = nil
        tokens[notebook] = nil
    }

    public func releaseAll(tab: UUID) {
        for (notebook, owner) in owners where owner == tab {
            owners[notebook] = nil
            tokens[notebook] = nil
        }
    }

    public func owner(of notebook: UUID) -> UUID? { owners[notebook] }

    public enum OpenOutcome<Value> { case opened(Value), alreadyOpen(tab: UUID), failed(Error), abandoned(Value) }

    /// Claim đồng bộ trước khi `await load`; nếu sổ đã có chủ (kể cả chính `tab`) thì trả `.alreadyOpen` mà không nạp. Lỗi nạp thì nhả claim. Nếu claim bị nhả trong lúc nạp thì trả `.abandoned`
    /// và người gọi phải đóng thứ đã nạp.
    public func open<Value>(_ notebook: UUID, in tab: UUID,
                            load: () async throws -> Value) async -> OpenOutcome<Value> {
        // Chủ đang giữ sổ (đang nạp hoặc đã mở), kể cả chính tab này: không nạp lần hai và không đụng tới claim cũ.
        if let owner = owners[notebook] { return .alreadyOpen(tab: owner) }
        _ = claim(notebook, for: tab)
        let token = tokens[notebook]
        do {
            let value = try await load()
            guard owners[notebook] == tab, tokens[notebook] == token else { return .abandoned(value) }
            return .opened(value)
        } catch {
            if owners[notebook] == tab, tokens[notebook] == token { release(notebook, from: tab) }
            return .failed(error)
        }
    }
}
