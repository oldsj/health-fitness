import AppLogic
import Core
import Design
import SwiftUI

/// From the first launch to Today: one button, Apple's own question, and the weeks of the past falling into place.
/// No forms. What the app wants to know besides, it asks later, one thing at a time (`NextQuestion`).
struct Opening: View {
    /// To Today.
    let goOn: () -> Void
    #if DEBUG
        @State private var isAskingClaude = false
    #endif
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            #if DEBUG
                if isAskingClaude { ClaudeQuestion(goOn: goOn) } else { pages }
            #else
                pages
            #endif
        }
        // On a wide screen, such as an open iPhone Duo, a column in the middle that is easy to read.
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.paper)
    }

    @ViewBuilder private var pages: some View {
        if model.local.hasBegun { WeeksFallIntoPlace(goOn: afterTheWeeks) } else { FirstPage() }
    }

    private func afterTheWeeks() {
        #if DEBUG
            if model.asksAboutClaude {
                isAskingClaude = true
                return
            }
        #endif
        goOn()
    }
}

private struct FirstPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    @State private var pictureWidth = 300.0

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Very large text needs the room.
                if !size.isAccessibilitySize { WeekCover().frame(maxWidth: pictureWidth) }
                VStack(spacing: 12) {
                    ScreenTitle("Start with your history")
                    Text("Your recent workouts and sleep help pick your daily workout.")
                        .font(.title3)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                }
                // No question: it holds nobody up.
                Text(
                    "Heart or kidney disease, or pregnant? Ask your doctor before you train. This is not medical advice."
                )
                .font(.subheadline)
                .foregroundStyle(.quietText)
                .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Smaller where the screen is short, so that the line about a doctor isn't below the edge.
        .onGeometryChange(for: Double.self) {
            min(300, max(150, ($0.size.height - 290) / 1.1))
        } action: {
            pictureWidth = $0
        }
        // Not with very large text: after closing an iPhone Duo, the title would be above the edge.
        .defaultScrollAnchor(size.isAccessibilitySize ? .top : .center, for: .alignment)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button(action: model.begin) { Label("Use Apple Health", systemImage: "heart.fill") }
                    .buttonStyle(.main)
                Text(
                    model.local.hasCopy == true
                        ? "Your copy is in. What is newer comes from Apple Health."
                        : "Next you can add lifts from StrongLifts, or a copy saved by this app."
                )
                .font(.subheadline)
                .foregroundStyle(.quietText)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
            }
            // The largest text would leave no room for what the button is for.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .background(.paper)
        }
    }
}
