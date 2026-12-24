import Design
import SwiftUI

/// Until setup is built (step 6) the app knows nothing about anyone, and says so.
struct NothingYet: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ScreenTitle("No plan yet")
                Text("This version can't set up a week or read your workouts, so there is nothing to show.")
                    .foregroundStyle(.quietText)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .background(.paper)
    }
}
