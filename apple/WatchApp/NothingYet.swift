import SwiftUI

/// Until the phone can send a day (step 7) there is no pick, and the watch says so.
struct NothingYet: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("No plan yet").font(.system(.title3, weight: .heavy).width(.expanded))
                Text("This version can't get one from your phone.").foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}
