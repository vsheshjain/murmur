import SwiftUI

final class HUDModel: ObservableObject {
    enum Phase { case listening, working, message }
    @Published var phase = Phase.listening
    @Published var text = ""
    @Published var levels = [Float](repeating: 0, count: 18)
    func push(_ level: Float) { levels.removeFirst(); levels.append(level) }
}

private struct HUDView: View {
    @ObservedObject var model: HUDModel
    var body: some View {
        HStack(spacing: 12) {
            switch model.phase {
            case .listening:
                HStack(spacing: 2.5) {
                    ForEach(model.levels.indices, id: \.self) { i in
                        Capsule().fill(.white).frame(width: 3, height: 4 + 20 * CGFloat(model.levels[i]))
                    }
                }
                .frame(height: 26)
                .animation(.linear(duration: 0.08), value: model.levels)
            case .working: ProgressView().controlSize(.small).colorScheme(.dark)
            case .message: Image(systemName: "exclamationmark.circle").foregroundStyle(.white)
            }
            if !model.text.isEmpty {
                Text(model.text).font(.system(size: 14)).foregroundStyle(.white)
                    .lineLimit(model.phase == .message ? 3 : 1)
                    .truncationMode(model.phase == .message ? .tail : .head)
                    .frame(maxWidth: 420, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(.black.opacity(0.88), in: Capsule())
        .frame(width: 560, height: 90, alignment: .bottom)
        .accessibilityElement(children: .combine)
    }
}

/// The small pill at the bottom of the screen. It never takes focus from the app you are typing in.
@MainActor final class HUD {
    let model = HUDModel()
    private let panel: NSPanel
    private var hiding: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 90), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
    }

    func show(_ phase: HUDModel.Phase, _ text: String = "") {
        hiding?.cancel()
        if phase == .listening { model.levels = model.levels.map { _ in 0 } }
        model.phase = phase
        model.text = text
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame { panel.setFrameOrigin(NSPoint(x: f.midX - 280, y: f.minY + 28)) }
        panel.orderFrontRegardless()
        if phase == .message { hide(after: 4) }
    }

    func hide(after seconds: Double = 0) {
        hiding?.cancel()
        let work = DispatchWorkItem { [panel] in panel.orderOut(nil) }
        hiding = work
        if seconds == 0 { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
    }
}
