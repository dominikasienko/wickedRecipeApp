import SwiftUI
import UIKit

/// Adds a dismissal action for keyboards without a Return key and lets the
/// enclosing form dismiss the keyboard as the user scrolls.
struct KeyboardEditingControls: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        dismissEditingKeyboard()
                    }
                    .accessibilityIdentifier("keyboard.dismiss")
                }
            }
    }
}

private struct InlineKeyboardDismissalKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    fileprivate var inlineKeyboardDismissal: Bool {
        get { self[InlineKeyboardDismissalKey.self] }
        set { self[InlineKeyboardDismissalKey.self] = newValue }
    }
}

/// Keeps the editor's dismissal control in the same safe area as its content,
/// including when a hardware keyboard is connected.
private struct EditorKeyboardControls: ViewModifier {
    @State private var isEditing = false

    func body(content: Content) -> some View {
        content
            .environment(\.inlineKeyboardDismissal, true)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isEditing {
                    HStack {
                        Spacer()
                        Button("Done", action: dismissEditingKeyboard)
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .tint(.wickedGreen)
                            .accessibilityIdentifier("keyboard.dismiss")
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(Color.darkBackground)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in
                isEditing = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { _ in
                isEditing = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in
                isEditing = false
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification)) { _ in
                isEditing = false
            }
            .onDisappear { isEditing = false }
    }
}

extension View {
    func keyboardEditingControls() -> some View {
        modifier(KeyboardEditingControls())
    }

    func editorKeyboardControls() -> some View {
        modifier(EditorKeyboardControls())
    }
}

func dismissEditingKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

private func makeKeyboardDismissToolbar(locale: Locale) -> UIToolbar {
    let toolbar = UIToolbar()
    toolbar.items = [
        UIBarButtonItem(systemItem: .flexibleSpace),
        UIBarButtonItem(
            title: AppLocalization.resolved("Done", locale: locale), style: .plain, target: nil,
            action: #selector(UIResponder.resignFirstResponder)
        )
    ]
    toolbar.sizeToFit()
    return toolbar
}

struct NativeTextField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var textColor: UIColor = .white
    var placeholderColor: UIColor = UIColor.white.withAlphaComponent(0.45)
    var font: UIFont = .preferredFont(forTextStyle: .body)
    var autocorrectionType: UITextAutocorrectionType = .default
    var autocapitalizationType: UITextAutocapitalizationType = .sentences
    var keyboardType: UIKeyboardType = .default
    var returnKeyType: UIReturnKeyType = .default

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField(frame: .zero)
        textField.delegate = context.coordinator
        if !context.environment.inlineKeyboardDismissal {
            textField.inputAccessoryView = makeKeyboardDismissToolbar(locale: context.environment.locale)
        }
        textField.text = text
        textField.textColor = textColor
        textField.tintColor = .systemGreen
        textField.font = font
        textField.backgroundColor = .clear
        textField.borderStyle = .none
        textField.autocorrectionType = autocorrectionType
        textField.autocapitalizationType = autocapitalizationType
        textField.keyboardType = keyboardType
        textField.returnKeyType = returnKeyType
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
        updatePlaceholder(for: textField, locale: context.environment.locale)
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        uiView.textColor = textColor
        uiView.font = font
        uiView.autocorrectionType = autocorrectionType
        uiView.autocapitalizationType = autocapitalizationType
        uiView.keyboardType = keyboardType
        uiView.returnKeyType = returnKeyType
        updatePlaceholder(for: uiView, locale: context.environment.locale)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    static func dismantleUIView(_ uiView: UITextField, coordinator: Coordinator) {
        uiView.delegate = nil
        uiView.removeTarget(
            coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
    }

    private func updatePlaceholder(for textField: UITextField, locale: Locale) {
        textField.attributedPlaceholder = NSAttributedString(
            string: AppLocalization.resolved(String.LocalizationValue(placeholder), locale: locale),
            attributes: [.foregroundColor: placeholderColor]
        )
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        @Binding private var text: String

        init(text: Binding<String>) {
            _text = text
        }

        @objc func textDidChange(_ sender: UITextField) {
            text = sender.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            text = textField.text ?? ""
        }
    }
}

struct NativeTextView: UIViewRepresentable {
    @Binding var text: String
    var minimumHeight: CGFloat = 0
    var textColor: UIColor = .white
    var font: UIFont = .preferredFont(forTextStyle: .body)
    var autocorrectionType: UITextAutocorrectionType = .default
    var autocapitalizationType: UITextAutocapitalizationType = .sentences

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView(frame: .zero)
        textView.delegate = context.coordinator
        if !context.environment.inlineKeyboardDismissal {
            textView.inputAccessoryView = makeKeyboardDismissToolbar(locale: context.environment.locale)
        }

        textView.text = text
        textView.textColor = textColor
        textView.font = font
        textView.backgroundColor = .clear
        textView.tintColor = .systemGreen
        textView.autocorrectionType = autocorrectionType
        textView.autocapitalizationType = autocapitalizationType
        textView.isScrollEnabled = false
        textView.contentInsetAdjustmentBehavior = .never
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 2, bottom: 8, right: 2)
        textView.textContainer.lineFragmentPadding = 0
        return textView
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(minimumHeight, size.height))
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        uiView.textColor = textColor
        uiView.font = font
        uiView.autocorrectionType = autocorrectionType
        uiView.autocapitalizationType = autocapitalizationType
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    static func dismantleUIView(_ uiView: UITextView, coordinator: Coordinator) {
        uiView.delegate = nil
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding private var text: String

        init(text: Binding<String>) {
            _text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text = textView.text
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            text = textView.text
        }
    }
}
