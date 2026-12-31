// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import TipKit
import UIKit
import MiniBookKit

/// The toolbar's one Paste. A tap pastes this device's clipboard. Held, it offers the password the computer was signed in to
/// with too, and another from the system's password picker (``PasswordEntryBar``).
struct PasteKey: View {
    let session: SessionModel
    /// Where it is, for its tip.
    var onMove: (CGRect) -> Void = { _ in }
    @Environment(\.hasPasteButton) private var hasButton

    var body: some View {
        let command = SessionCommand.paste
        Color.clear
            .overlay {
                if !hasButton {
                    Image(systemName: command.systemImage ?? "").font(.system(size: PasteButton.symbolSize, weight: .medium))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .bottomTrailing) { HoldMark().environment(\.layoutDirection, .leftToRight) }
                }
            }
            .controlStripTarget()
            .anchorPreference(key: PastePlace.self, value: .bounds) { $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: ControlStrip.stage) } action: { onMove($0) }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(command.title)
            .accessibilityHint("Pastes this device’s clipboard. Hold for passwords.")
            .accessibilityAction { session.pasteDeviceClipboard() }
            .accessibilityActions {
                if session.hasLoginPassword { Button("Login Password") { session.pasteLoginPassword() } }
                Button("Password…") { session.setPasswordEntryPresented(true) }
            }
            .accessibilityShowsLargeContentViewer { Label(command.title, systemImage: command.systemImage ?? "") }
            .accessibilityIdentifier("paste-menu")
    }
}

private struct PastePlace: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension EnvironmentValues {
    /// ``PasteKey`` only has a picture of the button otherwise.
    @Entry fileprivate var hasPasteButton = true
}

extension View {
    /// What is pressed at ``PasteKey``. A menu grows out of the glass around its button, which would be all of the toolbar,
    /// so the button is over the glass and not in it.
    /// - Parameter isShown: Not while the toolbar is dragged, as it would not fade and turn with the rest.
    func pasteButton(of session: SessionModel, isShown: Bool = true) -> some View {
        environment(\.hasPasteButton, isShown).overlayPreferenceValue(PastePlace.self) { place in
            GeometryReader { proxy in
                if let place, isShown {
                    let frame = proxy[place]
                    PasteButton(session: session)
                        .frame(width: frame.width, height: frame.height)
                        .takesInput(of: session)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            // The place is from the left, and `position` would count from the right.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
        }
    }
}

/// UIKit's button, which asks what is in its menu each time it opens. SwiftUI's `Menu` keeps what it first
/// showed, and with clipboard sharing off nothing says that there is something else on the clipboard.
private struct PasteButton: UIViewRepresentable {
    let session: SessionModel
    static let symbolSize: CGFloat = 17

    /// The button outlives a change of session, which must not leave the other one's password in its menu.
    @MainActor final class Coordinator {
        weak var session: SessionModel?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let command = SessionCommand.paste
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        // A tall symbol: at the 19 points of ``ControlStripGlyph`` it stands out from the others. A fixed size, which the
        // button does not scale.
        let size = UIImage.SymbolConfiguration(pointSize: Self.symbolSize, weight: .medium, scale: .medium)
        configuration.image = UIImage(systemName: command.systemImage ?? "", withConfiguration: size)
        configuration.preferredSymbolConfigurationForImage = size
        // The toolbar dims it itself.
        configuration.imageColorTransformer = UIConfigurationColorTransformer { _ in .label }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [coordinator = context.coordinator] _ in
            coordinator.session?.pasteDeviceClipboard()
        })
        // In the button, so that it goes with it as the menu opens.
        let mark = CAShapeLayer()
        mark.path = HoldMark.path.applying(CGAffineTransform(translationX: ToolbarPlan.button - 14, y: ToolbarPlan.button - 14)).cgPath
        mark.fillColor = UIColor.white.cgColor
        button.layer.addSublayer(mark)
        button.configurationUpdateHandler = { $0.alpha = $0.isHighlighted ? 0.6 : 1 }
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [coordinator = context.coordinator] completion in
            completion(coordinator.session.map(Self.choices) ?? [])
        }])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.session = session
        button.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: ToolbarPlan.button, height: ToolbarPlan.button)
    }

    /// One that cannot be used says why.
    private static func choices(for session: SessionModel) -> [UIAction] {
        func choice(_ title: String, _ symbol: String, _ identifier: String, unavailable: String? = nil,
                    action: @escaping (SessionModel) -> Void) -> UIAction {
            let choice = UIAction(title: title, subtitle: unavailable, image: UIImage(systemName: symbol),
                                  attributes: unavailable == nil ? [] : .disabled) { [weak session] _ in
                if let session { action(session) }
            }
            choice.accessibilityIdentifier = identifier
            return choice
        }
        // Whether there is text can be asked without iOS's question.
        let hasText = UIPasteboard.general.hasStrings
        return [
            choice(SessionCommand.paste.title, SessionCommand.paste.systemImage ?? "", "paste-clipboard",
                   unavailable: hasText ? nil : String(localized: "No text on the clipboard")) { $0.pasteDeviceClipboard() },
            choice(String(localized: "Login Password"), "person.badge.key", "paste-login-password",
                   unavailable: session.hasLoginPassword ? nil : String(localized: "Not available in this session")) { $0.pasteLoginPassword() },
            choice(String(localized: "Password…"), "key", "paste-password") { $0.setPasswordEntryPresented(true) },
        ]
    }
}

/// iOS asks about each new copy until its setting for the app says otherwise, which it has only once it has asked.
struct PasteSettingTip: Tip {
    @Parameter static var hasBeenAsked: Bool = false

    var title: Text { Text("Paste without being asked") }
    var message: Text? { Text("In Settings, set Paste from Other Apps to Allow.") }
    var actions: [Action] {
        Action(title: String(localized: "Open Settings")) {
            invalidate(reason: .actionPerformed)
            UIApplication.shared.openAppSettings()
        }
    }

    var rules: [Rule] {
        #Rule(Self.$hasBeenAsked) { $0 }
    }
}

extension UIApplication {
    func openAppSettings() {
        if let url = URL(string: Self.openSettingsURLString) { open(url) }
    }
}

extension SessionModel {
    /// Pastes this device's clipboard, read here and now: a press is the moment iOS may ask "Allow Paste?".
    @discardableResult
    func pasteDeviceClipboard() -> CommandResult { paste(DeviceClipboard.read) }
}

@MainActor enum DeviceClipboard {
    /// A clipboard without text is not read, since iOS's question would be for nothing.
    static func read() -> DeviceClipboardRead {
        if let simulated { return simulated() }
        let pasteboard = UIPasteboard.general, count = pasteboard.changeCount
        guard pasteboard.hasStrings else { return .nothing }
        // Nothing says what the setting is, but only a person takes this long to answer.
        let start = ContinuousClock.now
        let text = pasteboard.string
        let wasAsked = start.duration(to: .now) > .milliseconds(400)
        if let text {
            if wasAsked { PasteSettingTip.hasBeenAsked = true }
            return text.isEmpty ? .nothing : .text(text, changeCount: pasteboard.changeCount == count ? count : nil)
        }
        // Someone may just have said no. Asking for it again could bring the question back.
        guard !wasAsked else { return .failed }
        guard let provider = pasteboard.itemProviders.first(where: { $0.canLoadObject(ofClass: String.self) }) else { return .nothing }
        return .waiting(load(from: provider, changeCount: count))
    }

    /// Asked for in the press as well, and unlike the pasteboard's own string it says what went wrong.
    private static func load(from provider: NSItemProvider, changeCount: Int) -> Task<DeviceClipboardRead, Never> {
        let (answers, answer) = AsyncStream<Result<String?, any Error>>.makeStream()
        let progress = provider.loadObject(ofClass: String.self) { text, error in
            answer.yield(error.map(Result.failure) ?? .success(text))
            answer.finish()
        }
        return Task {
            let result = await withTaskCancellationHandler {
                for await answer in answers { return answer as Result<String?, any Error>? }
                return nil
            } onCancel: { progress.cancel() }
            switch result {
            case .success(let text?) where !text.isEmpty: return .text(text, changeCount: UIPasteboard.general.changeCount == changeCount ? changeCount : nil)
            case .success: return .nothing
            case .failure(let error): return isRefusal(error) ? .refused : .failed
            case nil: return .failed
            }
        }
    }

    /// The pasteboard's "Operation not authorized", which can be inside another error.
    private static func isRefusal(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == "PBErrorDomain" && error.code == 13 || error.underlyingErrors.contains(where: isRefusal)
    }

    /// For UI tests, where iOS neither asks nor refuses: `-MiniBookClipboardRead asked|slow|refused|failed`.
    private static let simulated: (() -> DeviceClipboardRead)? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-MiniBookUITestMode"), let index = arguments.firstIndex(of: "-MiniBookClipboardRead"), index + 1 < arguments.count else { return nil }
        func later(_ read: DeviceClipboardRead) -> DeviceClipboardRead {
            .waiting(Task {
                try? await Task.sleep(for: .milliseconds(1500))
                return Task.isCancelled ? .failed : read
            })
        }
        return switch arguments[index + 1] {
        case "asked": {
            PasteSettingTip.hasBeenAsked = true
            return .text("Copied here", changeCount: nil)
        }
        case "slow": { later(.text("Copied elsewhere", changeCount: nil)) }
        case "refused": { later(.refused) }
        default: { later(.failed) }
        }
    }()
}
