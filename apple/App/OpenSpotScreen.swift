import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Describes a new sore spot. The next question appears when the one before it is answered.
struct OpenSpotScreen: View {
    @State private var area: BodyArea?
    @State private var draft = SpotDraft(area: .knee)
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                Form {
                    Picker("Where is it?", selection: $area) {
                        if area == nil { Text("Choose").tag(BodyArea?.none) }
                        ForEach(BodyArea.allCases, id: \.self) {
                            Text($0.name.capitalizedFirst).tag(Optional($0))
                        }
                    }
                    .onChange(of: area) { if let area { draft = SpotDraft(area: area) } }
                    if area?.canBeHeart == true { Section { Text(BodyArea.canBeHeart).font(.headline) } }
                    if area != nil {
                        ForEach(draft.questions, id: \.self) { ask($0).id($0) }.id(draft.area)
                        if draft.isComplete, let status { result(status).id("result") }
                    }
                }
                .onChange(of: draft.questions.last) { _, newest in
                    withAnimation { page.scrollTo(newest, anchor: .center) }
                }
                .onChange(of: draft.isComplete) {
                    if draft.isComplete { withAnimation { page.scrollTo("result") } }
                }
            }
            .navigationTitle("What's sore?")
            .sheetButtons(isReady: area != nil && draft.isComplete, staysInSight: true) { model.save(save) }
        }
    }

    private func save(_ writer: Writer) throws { try writer.openSpot(draft, model.known) }

    private var status: PainStatus? {
        var id: RecordID?
        let after = model.preview { id = try $0.openSpot(draft, model.known) }
        return after?.spots.first { $0.id == id }?.status
    }

    @ViewBuilder
    private func ask(_ question: SpotDraft.Question) -> some View {
        switch question {
        case .side:
            Ask("Which side?") {
                Choice(label: "Side", value: $draft.side, options: [("Left", .left), ("Right", .right)])
            }
        case .isNew:
            Ask("Is it new?") {
                Choice("Is it new?", yes: "Yes, new", no: "Had it a while", value: $draft.isNew)
            }
        case .signs:
            SignQuestions(groups: draft.area.signGroups(isCheckIn: false), signs: $draft.signs)
        case .bone(let sign):
            Ask(sign.question) { Choice(sign.question, value: $draft.bone[sign]) }
        case .tissue:
            Ask(draft.area.tissueQuestion, note: "Not sure is fine. You get the careful limits for now.") {
                Choice(
                    label: "Where exactly", value: $draft.tissueAnswer,
                    options: draft.area == .shin
                        ? [
                            ("Yes", .yes), ("No, the fleshy part", .fleshy), ("No", .no),
                            ("Not sure", .notSure),
                        ]
                        : [("Yes", .yes), ("No", .no), ("Not sure", .notSure)])
            }
        case .shortStrip:
            Ask("Is the sore strip shorter than your hand is wide?") {
                Choice("Short strip", value: $draft.isShortStrip)
            }
        case .suddenly:
            Ask("Did it come on suddenly, with a sharp pain?") {
                Choice("Suddenly", value: $draft.cameSuddenly)
            }
        case .howLong:
            Ask("How long have you had it?") {
                Choice(
                    label: "How long", value: $draft.days,
                    // The shortest it can be, because having it for longer loosens the limits.
                    options: [
                        ("Less than 2 weeks", 1), ("2 to 6 weeks", 14), ("6 weeks to 3 months", 42),
                        ("Longer", 90),
                    ])
            }
        case .trend:
            Ask("How is it changing?") {
                Choice(
                    label: "How it changes", value: $draft.trend,
                    options: [("Better", .better), ("Steady", .steady), ("Worse", .worse)])
            }
        case .usualDuring:
            Ask("Usual pain while you train, lately") {
                PainScale(label: "Usual pain while you train", value: $draft.usualDuring)
            }
        case .usualMorning:
            Ask("Usual pain the next morning") {
                PainScale(label: "Usual pain the next morning", value: $draft.usualMorning)
            }
        }
    }

    @ViewBuilder
    private func result(_ status: PainStatus) -> some View {
        Ask("What that means", note: status.cause.words) {
            ResultLabel(status: status, runs: model.runs)
            ForEach(model.allowed(status), id: \.self) { Text($0) }
        }
        if status.tissue == .boneEdge, model.runs {
            Section {
                Toggle("No running until it's pain-free", isOn: $draft.waitsUntilPainFree)
            } footer: {
                Text(
                    """
                    Health services are more careful than this app. They say to stop running until it has been \
                    pain-free for two weeks. You can choose that here.
                    """)
            }
        }
    }
}
