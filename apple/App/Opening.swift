import AppLogic
import Core
import Design
import SwiftUI

/// From the first launch to Today: one button, Apple's own question, and the weeks of the past falling into place.
/// No forms. What the app wants to know besides, it asks later, one thing at a time (`NextQuestion`).
struct Opening: View {
    /// To Today.
    let goOn: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.local.hasBegun { WeeksFallIntoPlace(goOn: goOn) } else { FirstPage() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.paper)
    }
}

private struct FirstPage: View {
    @State private var isBringingIn = false
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                // Very large text needs the room.
                if !size.isAccessibilitySize { WeekCover().frame(maxWidth: 300) }
                VStack(spacing: 12) {
                    ScreenTitle("Start with your history")
                    Text("Your recent workouts and sleep help pick your daily workout.")
                        .font(.title3)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button(action: model.begin) { Label("Use Apple Health", systemImage: "heart.fill") }
                    .buttonStyle(.main)
                // Only a copy has a week by now.
                if model.week == nil {
                    Button("Bring in a saved copy") { isBringingIn = true }
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                        .frame(minHeight: 44)
                } else {
                    Text("Your saved copy is in. What is newer comes from Apple Health.")
                        .font(.subheadline)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                }
            }
            // The largest text would leave no room for what the button is for.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .background(.paper)
        }
        .copyImporter(isPresented: $isBringingIn)
    }
}
