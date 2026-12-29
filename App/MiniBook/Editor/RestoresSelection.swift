// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import SwiftUI

extension View {
    /// Text being edited gets its caret or selection back after an alert. The system returns the focus
    /// alone, with the caret at the end. `isEditing` says that a field here has the focus: other windows
    /// report their fields too.
    func restoresSelection(after showsAlert: Bool, isEditing: Bool) -> some View {
        modifier(SelectionRestoration(showsAlert: showsAlert, isEditing: isEditing))
    }
}

private struct SelectionRestoration: ViewModifier {
    let showsAlert: Bool
    let isEditing: Bool
    @State private var interrupted: (input: any UITextInput, selection: UITextRange)?

    private static let ended = NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)
        .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification))
    private static let began = NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)
        .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification))

    func body(content: Content) -> some View {
        content
            .onReceive(Self.ended) { notification in
                guard showsAlert, isEditing, let input = notification.object as? any UITextInput, input.isSecureTextEntry != true else { return }
                interrupted = input.selectedTextRange.map { (input, $0) }
            }
            .onReceive(Self.began) { notification in
                guard let (input, selection) = interrupted else { return }
                guard input === notification.object as AnyObject else {
                    // Behind the alert it is another window's.
                    if !showsAlert { interrupted = nil }
                    return
                }
                interrupted = nil
                // The system places the caret after this.
                Task { input.selectedTextRange = selection }
            }
    }
}
