import Design
import SwiftUI

/// The one thing to do on a screen. On Today it has the day's color.
struct MainButton: ButtonStyle {
    var fill = AnyShapeStyle(.white)
    var ink = Color.black
    var minHeight = 50.0
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(fill, in: .rect(cornerRadius: 25))
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == MainButton {
    static var main: MainButton { MainButton() }
}

/// Every other choice.
struct QuietButton: ButtonStyle {
    var minHeight: CGFloat = 40
    var sides: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .multilineTextAlignment(.center)
            .foregroundStyle(.mainText)
            .padding(.horizontal, sides)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(.quietFill, in: .rect(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == QuietButton {
    static var quiet: QuietButton { QuietButton() }
}

/// A few words in the middle of the screen, with what to do below them.
struct Message<Actions: View>: View {
    let title: String
    var text: String?
    var style = SurfaceStyle.mainText
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(title)
                    .font(.system(.title3, weight: .heavy).width(.expanded))
                    .foregroundStyle(style)
                    .accessibilityAddTraits(.isHeader)
                if let text { Text(text) }
                actions
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .scenePadding(.horizontal)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

extension View {
    /// Says that something wasn't saved. Every sheet needs one of its own, because only the screen on top
    /// can show it.
    func showsProblem(of model: WatchModel, if isShown: Bool = true) -> some View {
        modifier(ProblemAlert(model: model, isShown: isShown))
    }
}

private struct ProblemAlert: ViewModifier {
    let model: WatchModel
    let isShown: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear {
                model.screens.removeAll { $0 == id }
                model.screens.append(id)
            }
            .onDisappear { model.screens.removeAll { $0 == id } }
            .alert(
                "That wasn't saved",
                isPresented: Binding {
                    isShown && model.hasProblem && model.screens.last == id
                } set: { isPresented in
                    if !isPresented { model.hasProblem = false }
                }
            ) {
                Button("OK") {}
            } message: {
                Text("Try again.")
            }
    }
}
