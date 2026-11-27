import AppKit
import SwiftUI

/// Lớp nhận chuột của một tab (nằm dưới nhãn của tab, nhãn đặt `.allowsHitTesting(false)`): bấm, bấm chuột giữa,
/// rê chuột, cuộn, menu chuột phải. Không kéo cửa sổ và nhận cả cú bấm đầu tiên vào cửa sổ chưa active.
struct TabMouseView: NSViewRepresentable {
    var onPress: (NSEvent) -> Void
    var onMiddleClick: () -> Void
    var onHover: (Bool) -> Void
    var onScroll: (CGFloat) -> Void
    var menu: () -> NSMenu?
    /// Tooltip (tên đầy đủ của tab): đặt trên NSView vì `.help` của SwiftUI không hiện trên view AppKit nằm dưới.
    var toolTip: String?

    /// Đang kéo tab (`TabDragController`): mọi tab bỏ tooltip, để tooltip không hiện đè lên cửa sổ chạy theo con trỏ.
    @MainActor static var suppressToolTips = false {
        didSet {
            guard suppressToolTips != oldValue else { return }
            for view in MouseView.live.allObjects { view.applyToolTip() }
        }
    }

    func makeNSView(context: Context) -> MouseView {
        let view = MouseView()
        view.handlers = self
        view.wantedToolTip = toolTip
        return view
    }

    func updateNSView(_ view: MouseView, context: Context) {
        view.handlers = self
        view.wantedToolTip = toolTip
    }

    /// `NSControl`, không phải `NSView`: thanh tab nằm trong vùng thanh tiêu đề, nơi WindowServer tự kéo cửa sổ ngay khi
    /// bấm-kéo, trước khi app nhận sự kiện (`mouseDownCanMoveWindow` = false không ngăn được). AppKit chỉ khoét khỏi vùng
    /// kéo đó rect "chặn kéo trong thanh tiêu đề" của view, mà `NSView` thường luôn trả rỗng còn `NSControl` trả cả khung
    /// khi nhận first responder (`acceptsFirstResponder`, mặc định true: không ghi đè thành false). Cửa sổ không tự chuyển
    /// first responder sang view này khi bấm (`mouseDown` không gọi super), nên bấm tab không lấy focus của canvas.
    final class MouseView: NSControl {
        static let live = NSHashTable<MouseView>.weakObjects()
        var handlers: TabMouseView?
        /// Tooltip của tab; hiện trên view khi không bị bỏ (`suppressToolTips`, hoặc vừa bấm tab tới khi con trỏ rời).
        var wantedToolTip: String? { didSet { applyToolTip() } }
        private var pressed = false
        private var tracking: NSTrackingArea?
        private var inside = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            Self.live.add(self)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) không dùng") }

        func applyToolTip() {
            let value = TabMouseView.suppressToolTips || pressed ? nil : wantedToolTip
            if toolTip != value { toolTip = value }
        }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// Bấm tab bỏ tooltip của nó (như Chrome) tới khi con trỏ rời tab.
        override func mouseDown(with event: NSEvent) {
            pressed = true
            applyToolTip()
            handlers?.onPress(event)
        }

        override func otherMouseDown(with event: NSEvent) {
            if event.buttonNumber != 2 { super.otherMouseDown(with: event) }
        }

        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { handlers?.onMiddleClick() } else { super.otherMouseUp(with: event) }
        }

        override func menu(for event: NSEvent) -> NSMenu? { handlers?.menu() }

        override func scrollWheel(with event: NSEvent) { handlers?.onScroll(event.tabBarScrollDelta) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) { setInside(true) }
        override func mouseExited(with event: NSEvent) {
            setInside(false)
            if pressed {
                pressed = false
                applyToolTip()
            }
        }

        /// Gỡ khỏi cửa sổ (tab đóng/chuyển đi): không còn sự kiện mouseExited → quên trạng thái rê (không báo ra
        /// ngoài: view SwiftUI chứa nó đang bị gỡ).
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                inside = false
                pressed = false
                applyToolTip()
            }
        }

        private func setInside(_ value: Bool) {
            guard inside != value else { return }
            inside = value
            handlers?.onHover(value)
        }
    }
}

extension NSEvent {
    /// Độ cuộn của thanh tab (point): ngang nếu có, không thì dọc (bánh xe chuột thường chỉ có dọc).
    /// Dương = cuộn về đầu dải tab. Bánh xe không chính xác (theo dòng) được nhân lên thành point.
    var tabBarScrollDelta: CGFloat {
        let delta = scrollingDeltaX != 0 ? scrollingDeltaX : scrollingDeltaY
        return hasPreciseScrollingDeltas ? delta : delta * 12
    }
}
