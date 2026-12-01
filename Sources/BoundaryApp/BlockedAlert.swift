import AppKit
import BoundaryCore
import SwiftUI

@MainActor
final class BlockedAlertController {
    private var timer: Timer?
    private var lastSeen: Date
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    init() {
        lastSeen = Store.read(BlockedAttempt.self, from: Paths.attempt)?.at ?? Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    private func check() {
        guard let a = Store.read(BlockedAttempt.self, from: Paths.attempt), a.at > lastSeen else { return }
        lastSeen = a.at
        guard Date().timeIntervalSince(a.at) < 15 else { return } // stale
        show(a)
    }

    func show(_ attempt: BlockedAttempt) {
        panel?.orderOut(nil)
        hideWork?.cancel()

        let profile = Store.read(Config.self, from: Paths.pendingConfig) ?? Store.read(Config.self, from: Paths.activeConfig)
        let view = BlockedAlertView(attempt: attempt, why: profile?.why ?? "", instead: profile?.intentions.randomElement()) { [weak self] in self?.hide() }
        let host = NSHostingView(rootView: view)
        host.setFrameSize(host.fittingSize)

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = host
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = true

        if let screen = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: screen.midX - p.frame.width / 2, y: screen.midY - p.frame.height / 2 + screen.height * 0.1))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.35; p.animator().alphaValue = 1 }
        panel = p

        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    func hide() {
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 }) {
            p.orderOut(nil)
        }
    }
}

struct BlockedAlertView: View {
    let attempt: BlockedAttempt
    var why = ""
    var instead: String?
    let dismiss: () -> Void

    private var isFocus: Bool { attempt.reason == "focus" }
    private var tint: Color { isFocus ? Color(red: 0.55, green: 0.45, blue: 0.85) : Color(red: 0.36, green: 0.62, blue: 0.58) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: isFocus ? "leaf.fill" : "moon.stars.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 52, height: 52)
                    .background(tint.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(.title2, design: .rounded).weight(.semibold))
                    Text(detail).font(.body).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if instead != nil || !why.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let instead {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").foregroundStyle(.yellow)
                            Text("Maybe **\(instead.lowercasedFirst)** instead?")
                        }
                        .font(.system(.title3, design: .rounded))
                    }
                    if !why.isEmpty {
                        Text(why)
                            .font(.body.italic())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack {
                Text(isFocus ? "Need it? End focus from the menu bar." : "Really need it? Unlock from the menu bar.")
                    .font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button(action: dismiss) {
                    Text("Got it")
                        .font(.body.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(tint.opacity(0.22), in: Capsule())
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 470)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    LinearGradient(colors: [tint.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                )
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .padding(28) // room for the shadow
    }

    private var title: String {
        isFocus ? "Stay with it" : "\(attempt.app) can wait"
    }

    private var detail: String {
        if isFocus {
            guard let until = attempt.availableAt else { return "\(attempt.app) is paused while you focus." }
            return "\(attempt.app) is paused until \(until.formatted(.dateTime.hour().minute()))."
        }
        let boundary = attempt.reason.flatMap { $0.hasPrefix("boundary:") ? String($0.dropFirst(9)) : nil }
        guard let next = attempt.availableAt else {
            return boundary.map { "Your \($0) boundary is on." } ?? "You're off the clock."
        }
        let cal = Calendar.current
        let when = cal.isDateInToday(next) ? "until " + next.formatted(.dateTime.hour().minute())
            : cal.isDateInTomorrow(next) ? "until tomorrow at " + next.formatted(.dateTime.hour().minute())
            : "until " + next.formatted(.dateTime.weekday(.wide).hour().minute())
        if let boundary { return "Your \(boundary) boundary is on \(when)." }
        return "You're off the clock \(when)."
    }
}

extension String {
    // "Go for a walk" -> "go for a walk", leaves "TV" alone
    var lowercasedFirst: String {
        guard let f = first, count > 1, !self.dropFirst().first!.isUppercase else { return self }
        return f.lowercased() + dropFirst()
    }
}
