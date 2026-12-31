import Design
import SwiftUI

/// The one thing to do on a screen.
struct MainButton: ButtonStyle {
    var fill = SurfaceStyle.mainText
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.paper)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            // On a wide screen, such as an open iPhone Duo, it would go from edge to edge.
            .frame(maxWidth: .widestButton, minHeight: 52)
            .background(fill, in: .rect(cornerRadius: 16))
            .opacity(!isEnabled ? 0.3 : configuration.isPressed ? 0.7 : 1)
    }
}

extension CGFloat {
    /// A button, or a row of answers, is never wider than this.
    static let widestButton: CGFloat = 440
}

extension ButtonStyle where Self == MainButton {
    static var main: MainButton { MainButton() }
    static var mainStop: MainButton { MainButton(fill: .stop) }
}

extension ButtonStyle where Self == QuietButton {
    static var quiet: QuietButton { QuietButton() }
}

/// Something else to do, beside or below the main button.
struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(.quietFill, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Keep the tap area inside the button, even when its label is one short word.
struct TextButton: ButtonStyle {
    var fullWidth = false
    var minHeight: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A page of questions with its button at the bottom.
struct Page<Content: View>: View {
    let title: String
    var note: String?
    var button = "Next"
    var isReady = true
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            Section {
            } header: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.system(.largeTitle, weight: .heavy).width(.expanded))
                        .foregroundStyle(.mainText)
                        .accessibilityAddTraits(.isHeader)
                    if let note { Text(note).font(.body).foregroundStyle(.quietText) }
                }
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            content
        }
        // Or what scrolls up would be readable behind Cancel, and Cancel wouldn't.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaInset(edge: .bottom) {
            Button(button, action: action)
                .buttonStyle(.main)
                .disabled(!isReady)
                .padding(.horizontal, 22)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A question in a form, with its answers below it.
struct Ask<Content: View>: View {
    let text: String
    let note: String?
    let content: Content

    init(_ text: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        (self.text, self.note, self.content) = (text, note, content())
    }

    var body: some View {
        Section {
            content
        } header: {
            Text(text).font(.headline).foregroundStyle(.mainText).textCase(nil)
        } footer: {
            if let note { Text(note) }
        }
    }
}

/// A few answers, none of them chosen in advance. Side by side if they are short, and otherwise, or
/// with large text, one per line.
struct Choice<Value: Hashable>: View {
    let label: String
    @Binding var value: Value?
    let options: [(name: String, value: Value)]
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize || options.count > 3 || options.contains(where: { $0.name.count > 16 }) {
            ForEach(options, id: \.value) { option in
                Button {
                    value = option.value
                } label: {
                    HStack {
                        Text(option.name).foregroundStyle(.mainText)
                        Spacer()
                        if value == option.value { Image(systemName: "checkmark").bold() }
                    }
                }
                .accessibilityAddTraits(value == option.value ? .isSelected : [])
            }
        } else {
            Picker(label, selection: $value) {
                ForEach(options, id: \.value) { Text($0.name).tag(Value?.some($0.value)) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

extension Choice where Value == Bool {
    init(_ label: String, yes: String = "Yes", no: String = "No", value: Binding<Bool?>) {
        self.init(label: label, value: value, options: [(yes, true), (no, false)])
    }
}

/// Pain from 0 to 10. Every number is one tap. With large text it is a stepper.
struct PainScale: View {
    let label: String
    @Binding var value: Int?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            Stepper {
                Text(value.map(String.init) ?? "–").font(.title.weight(.heavy)).monospacedDigit()
            } onIncrement: {
                value = min(10, (value ?? -1) + 1)
            } onDecrement: {
                value = max(0, (value ?? 1) - 1)
            }
            .accessibilityLabel(label)
            .accessibilityValue(value.map { "\($0) of 10" } ?? "Not answered")
        } else {
            VStack(spacing: 8) {
                row(0...5)
                row(6...10)
                HStack {
                    Text("0 is none")
                    Spacer()
                    Text("10 is the worst")
                }
                .font(.footnote)
                .foregroundStyle(.quietText)
            }
            .padding(.vertical, 4)
        }
    }

    private func row(_ numbers: ClosedRange<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(numbers, id: \.self) { number in
                let isChosen = value == number
                Button {
                    value = number
                } label: {
                    Text(number, format: .number)
                        .font(.headline.monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(isChosen ? SurfaceStyle.paper : .mainText)
                        .background(isChosen ? SurfaceStyle.mainText : .quietFill, in: .rect(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(number)")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}

// MARK: Sheets and messages

extension View {
    /// Cancel and Save for a sheet, which closes only if saving worked.
    ///
    /// - Parameter staysInSight: Save is also at the bottom as soon as it can be used. On a closed iPhone Duo the one at
    ///   the top scrolls away, and nobody may think that a report about pain was saved when it wasn't.
    func sheetButtons(isReady: Bool = true, staysInSight: Bool = false, save: @escaping () -> Bool)
        -> some View
    {
        modifier(SheetButtons(isReady: isReady, staysInSight: staysInSight, save: save))
    }

    /// Shows what went wrong, or what was brought in.
    func problemAlert(_ problem: Binding<AppModel.Problem?>) -> some View {
        alert(
            problem.wrappedValue?.title ?? "",
            isPresented: Binding(
                get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } }),
            presenting: problem.wrappedValue, actions: { _ in }, message: { Text($0.text) })
    }
}

private struct SheetButtons: ViewModifier {
    let isReady: Bool
    let staysInSight: Bool
    let save: () -> Bool
    /// The sheet shows its own, because the screen below it can't.
    @State private var problem: AppModel.Problem?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private func saveAndClose() {
        if save() { dismiss() } else { (problem, model.problem) = (model.problem, nil) }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if staysInSight, isReady {
                    Button("Save", action: saveAndClose)
                        .buttonStyle(.main)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveAndClose).disabled(!isReady)
                }
            }
            .problemAlert($problem)
    }
}

/// Hides everything while the app isn't in front, so that nothing shows in the app switcher. It is a
/// window of its own, because sheets lie above anything the app itself draws.
@MainActor
final class Cover {
    private var windows: [UIWindow] = []

    /// - Parameter isAsking: Whether a question of the system is on screen. That makes the app inactive
    ///   too, and the cover would hide it.
    init(isAsking: @escaping @MainActor () -> Bool) {
        observe(UIScene.willDeactivateNotification) { [weak self] in if !isAsking() { self?.show($0) } }
        observe(UIScene.didEnterBackgroundNotification) { [weak self] in self?.show($0) }
        observe(UIScene.didActivateNotification) { [weak self] _ in self?.windows = [] }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (UIWindowScene) -> Void) {
        // Without a queue it runs at once, before the system takes its picture.
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated { if let scene { action(scene) } }
        }
    }

    private func show(_ scene: UIWindowScene) {
        guard windows.isEmpty else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: Rectangle().fill(.paper).ignoresSafeArea())
        window.isHidden = false
        windows = [window]
    }
}
