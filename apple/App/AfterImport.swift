import AppLogic
import SwiftUI

/// The moment after the past came in, and before Today. The opening that the owner chooses replaces only this
/// view. For now it goes straight on.
///
/// - `found` has at least the newest weeks. It grows while this is on screen, because the rest is still being read.
/// - `goOn` leads to Today. Call it once. Until then nothing else is on screen, and nothing is lost if the app
///   is closed here: the next launch comes back to this moment.
/// - `AppModel` has today's pick and the week by now (`pick`, `picture()`), but only if `known.hasPlan`. With little
///   in Health there is none, and Today says what is missing.
struct AfterImport: View {
    let found: PastFound
    let goOn: () -> Void

    var body: some View {
        Color.clear.onAppear(perform: goOn)
    }
}
