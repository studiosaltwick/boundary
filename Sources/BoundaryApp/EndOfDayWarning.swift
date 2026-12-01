import AppKit
import BoundaryCore
import SwiftUI

/// borderless panels can't be typed into by default
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class EndOfDayWarning {
    static let leadMinutes = 10

    private var panel: KeyablePanel?
    private var shownFor: Date?

    func check(status: DaemonStatus?, model: AppModel) {
        guard let s = status, s.enabled, s.workTime, !s.blocking, let start = s.nextChange else { return }
        if let u = s.unlock, u.until > start { return }
        let lead = start.timeIntervalSinceNow
        guard lead > 0, lead <= TimeInterval(Self.leadMinutes * 60), shownFor != start,
              // only the end of a working day, not e.g. Home starting
              model.activeConfig.nextBlockStart(after: Date())?.0.when == .outsideHours else { return }
        shownFor = start
        show(start: start, model: model)
    }

    /// BOUNDARY_PREVIEW_WARNING=1
    func preview(model: AppModel) {
        show(start: Date().addingTimeInterval(9 * 60), model: model)
    }

    private func show(start: Date, model: AppModel) {
        panel?.orderOut(nil)
        let view = EndOfDayView(start: start, model: model, close: { [weak self] in self?.hide() },
                                wantsKeyboard: { [weak self] in
                                    NSApp.activate(ignoringOtherApps: true)
                                    self?.panel?.makeKey()
                                })
        let host = NSHostingView(rootView: view)
        host.setFrameSize(host.fittingSize)

        let p = KeyablePanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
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
        p.orderFrontRegardless()
        panel = p

        // grows when the extend form opens
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: host, queue: .main) { _ in
            Task { @MainActor in
                let size = host.fittingSize
                var f = p.frame
                f.origin.y += f.height - size.height
                f.size = size
                p.setFrame(f, display: true, animate: false)
            }
        }
        host.postsFrameChangedNotifications = true
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

// default buttons grey out when the panel isn't key
struct PanelButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(prominent ? .semibold : .regular))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? AnyShapeStyle(brandGreen) : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

struct EndOfDayView: View {
    let start: Date
    @ObservedObject var model: AppModel
    let close: () -> Void
    let wantsKeyboard: () -> Void

    @State private var extending = false
    @State private var minutes = 30
    @State private var phrase = ""

    private var phraseOK: Bool { Phrase.matches(phrase, model.activePhrase) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "sunset.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.orange)
                    .frame(width: 52, height: 52)
                    .background(Color.orange.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nearly done for the day").font(.system(.title2, design: .rounded).weight(.semibold))
                    TimelineView(.periodic(from: .now, by: 15)) { ctx in
                        let mins = max(1, Int((start.timeIntervalSince(ctx.date) / 60).rounded(.up)))
                        Text("Wrapping up at \(start.formatted(.dateTime.hour().minute())), in \(mins) minute\(mins == 1 ? "" : "s"). Time to save your work.")
                            .font(.body).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            if extending {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Extend by", selection: $minutes) {
                        Text("15 min").tag(15)
                        Text("30 min").tag(30)
                        Text("1 hour").tag(60)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text("Type this phrase:").font(.callout).foregroundStyle(.secondary)
                    Text(model.activePhrase)
                        .font(.callout)
                        .textSelection(.disabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    TextField("Type it here", text: $phrase)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(extend)
                    HStack {
                        Button("Back") { extending = false; phrase = "" }
                            .buttonStyle(PanelButtonStyle())
                        Spacer()
                        Button("Work until \(start.addingTimeInterval(TimeInterval(minutes * 60)).formatted(.dateTime.hour().minute()))", action: extend)
                            .buttonStyle(PanelButtonStyle(prominent: true))
                            .disabled(!phraseOK)
                    }
                    Text("Counts as a slip in your stats.").font(.caption).foregroundStyle(.tertiary)
                }
            } else {
                HStack {
                    Button("I need longer…") {
                        extending = true
                        wantsKeyboard()
                    }
                    .buttonStyle(PanelButtonStyle())
                    Spacer()
                    Button("OK", action: close)
                        .buttonStyle(PanelButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 470)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    LinearGradient(colors: [Color.orange.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                )
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .padding(28)
    }

    private func extend() {
        guard phraseOK else { return }
        model.extend(minutes: minutes, phrase: phrase)
        close()
    }
}
