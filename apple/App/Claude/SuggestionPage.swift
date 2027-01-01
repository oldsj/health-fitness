#if DEBUG
    import AppLogic
    import Core
    import Design
    import SwiftUI

    /// The pictures use the same page with a separate, invented week.
    @MainActor
    protocol SuggestionSource: AnyObject {
        var suggestion: Suggestion? { get }
        var used: UsedSuggestion? { get }
        func leaveOut(_ day: LocalDate)
        func take(_ day: LocalDate)
        func use(_ shown: Suggestion) throws -> SuggestionFlow.Outcome
        func notNow(_ shown: Suggestion) throws
        func undo(_ used: UsedSuggestion) throws -> Bool
    }

    extension SuggestionModel: SuggestionSource {}

    struct SuggestionRow: View {
        struct Destination: Hashable {}
        let suggestion: Suggestion?
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            if let suggestion {
                NavigationLink(value: Destination()) {
                    let layout =
                        size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading))
                        : AnyLayout(HStackLayout())
                    layout {
                        Text(suggestion.row)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 4) {
                            Text("Look").bold()
                            Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(
                                true)
                        }
                    }
                    .font(.callout.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 4)
                    .frame(minHeight: 52)
                    .overlay(alignment: .top) { Divider() }
                    .overlay(alignment: .bottom) { Divider() }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    struct SuggestionPage: View {
        let source: any SuggestionSource
        let unit: WeekSettings.DistanceUnit
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var size
        @Environment(\.verticalSizeClass) private var height
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var changed = false
        @State private var seen: [LocalDate: [DayReason]] = [:]
        @State private var problem: String?
        @State private var receipt: Receipt?
        @State private var opened: Suggestion.Day?
        @State private var position: LocalDate?

        private struct Receipt {
            let days: [Suggestion.Day]
            let useID: String?
        }

        private var pinned: Bool { !size.isAccessibilitySize && height != .compact }

        var body: some View {
            Group {
                if let receipt {
                    updated(receipt)
                } else if let shown = source.suggestion {
                    ScrollViewReader { scroll in review(shown, scroll: scroll) }
                } else {
                    Text("Your week changed. There’s no suggestion waiting.")
                        .padding(22)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.paper)
            .navigationTitle(receipt != nil ? "Plan" : source.suggestion?.title ?? "Suggestion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .onChange(of: source.suggestion?.id, initial: true) { old, new in
                seen = [:]
                seeReasons()
                if old != nil, new != nil, old != new, receipt == nil { needsReview() }
            }
            .onChange(of: source.suggestion?.days) { old, _ in
                if seeReasons(), old != nil, receipt == nil { needsReview() }
            }
        }

        /// A new check can give the same suggestion a new warning. One that was on the screen before, such as of a day
        /// that the user left out and takes back, isn't new.
        /// - Returns: Whether there was a new one.
        @discardableResult private func seeReasons() -> Bool {
            var isNew = false
            for day in source.suggestion?.days ?? [] where day.state == .taken {
                for reason in day.word?.reasons ?? [] where seen[day.day]?.contains(reason) != true {
                    seen[day.day, default: []].append(reason)
                    isNew = true
                }
            }
            return isNew
        }

        private func review(_ shown: Suggestion, scroll: ScrollViewProxy) -> some View {
            let hasDays = !shown.days.isEmpty && !shown.isFromOlderPlan
            return ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if shown.days.isEmpty {
                        Text("These days are over.")
                    } else if shown.isFromOlderPlan {
                        Text("Your week changed since Claude looked. Ask Claude again.")
                            .fontWeight(.medium)
                    } else {
                        if shown.hasUnseenDays {
                            Text(
                                "Claude didn’t see every day of your plan. You can still use this suggestion."
                            )
                        }
                        if shown.isWholeWeek {
                            weeks(shown.days, suggestion: shown)
                        } else {
                            comparisons(shown)
                        }
                    }
                    if !pinned || !hasDays { decision(shown, scroll: scroll) }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .scrollPosition(id: $position, anchor: .top)
            .safeAreaInset(edge: .bottom) {
                if pinned && hasDays {
                    decision(shown, scroll: scroll)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(.paper)
                        .overlay(alignment: .top) { Divider() }
                }
            }
            .sheet(item: $opened) { day in
                DayExplanation(day: day, unit: unit, suggestion: shown)
            }
        }

        private func decision(_ shown: Suggestion, scroll: ScrollViewProxy) -> some View {
            let hasDays = !shown.days.isEmpty && !shown.isFromOlderPlan
            return VStack(spacing: 8) {
                if let problem { Text(problem) }
                if hasDays {
                    if changed {
                        Text("Your week changed. Look at the new suggestion before using it.")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    } else if !shown.canUse {
                        Text("Your plan stays the same.").font(.subheadline).foregroundStyle(.quietText)
                    } else if shown.isWholeWeek {
                        Text("Tap a checkmark to leave a day out.")
                            .font(.subheadline).foregroundStyle(.quietText)
                    }
                }
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    Button("Not now") {
                        do {
                            try source.notNow(shown)
                            dismiss()
                        } catch {
                            problem = "Couldn’t put the suggestion away. Try again."
                        }
                    }
                    .buttonStyle(.quiet)
                    if hasDays {
                        if changed {
                            Button("Show the new one") { showNew(shown, scroll: scroll) }
                                .buttonStyle(.main)
                        } else {
                            Button("Use it") { use(shown) }.buttonStyle(.main).disabled(!shown.canUse)
                        }
                    }
                }
            }
            .frame(maxWidth: .widestButton)
            .frame(maxWidth: .infinity)
        }

        private func needsReview() {
            opened = nil
            problem = nil
            guard !changed else { return }
            changed = true
            AccessibilityNotification.Announcement("Your week changed.").post()
        }

        private func showNew(_ shown: Suggestion, scroll: ScrollViewProxy) {
            let first = shown.days.first { shown.isWholeWeek || $0.state != .same }?.day
            guard let first, source.suggestion == shown else { return }
            withAnimation(reduceMotion ? nil : .default, completionCriteria: .removed) {
                scroll.scrollTo(first, anchor: .top)
            } completion: {
                if source.suggestion == shown { changed = false }
            }
        }

        private func use(_ shown: Suggestion) {
            guard !changed, shown.canUse else { return }
            guard source.suggestion == shown else { return needsReview() }
            problem = nil
            do {
                switch try source.use(shown) {
                case .used:
                    receipt = Receipt(days: shown.days, useID: source.used?.id)
                case .changed:
                    needsReview()
                }
            } catch {
                problem = "Couldn’t update the week. Try again."
            }
        }

        private func updated(_ receipt: Receipt) -> some View {
            ScrollView {
                VStack(spacing: 14) {
                    WeekUpdated(source: source, id: receipt.useID) { dismiss() }
                    weeks(receipt.days, suggestion: nil)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .onAppear { AccessibilityNotification.Announcement("Week updated.").post() }
        }

        private func weeks(_ days: [Suggestion.Day], suggestion: Suggestion?) -> some View {
            let updated = suggestion == nil
            let weeks = Dictionary(grouping: days, by: { $0.day.weekStart })
            return ForEach(weeks.keys.sorted(), id: \.self) { start in
                let week = weeks[start] ?? []
                TrainingColumns {
                    VStack(alignment: .leading, spacing: 10) {
                        dateLine(start, updated: updated)
                        SuggestionPuzzle(days: week, unit: unit, updated: updated) { opened = $0 }
                        if start == days.first?.day { claudeSays(suggestion?.claudeSays) }
                    }
                } second: {
                    VStack(spacing: 0) {
                        ForEach(week) { day in
                            SuggestionDayRow(day: day, unit: unit, suggestion: suggestion) {
                                toggle(day)
                            } explain: {
                                opened = day
                            }
                            .id(day.day)
                            Divider()
                        }
                    }
                    .scrollTargetLayout()
                }
            }
        }

        private func comparisons(_ shown: Suggestion) -> some View {
            VStack(alignment: .leading, spacing: 18) {
                if let first = shown.days.first, shown.days.last?.day.weekStart == first.day.weekStart {
                    dateLine(first.day.weekStart, updated: false)
                }
                claudeSays(shown.claudeSays)
                ForEach(shown.changes, id: \.days) { change in
                    let days = shown.days.filter { change.days.contains($0.day) }
                    if let first = days.first {
                        ChangeComparison(text: change.text, days: days, unit: unit) {
                            toggle(first)
                        }
                        .id(first.day)
                    }
                }
            }
        }

        private func dateLine(_ monday: LocalDate, updated: Bool) -> some View {
            let range = (monday.date..<monday.adding(days: 6).date)
                .formatted(.interval.month(.abbreviated).day())
            return HStack {
                Text(range).foregroundStyle(.quietText)
                if !updated { Text("· Not in use").fontWeight(.semibold) }
            }
            .font(.callout.weight(.medium))
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder private func claudeSays(_ words: String?) -> some View {
            if let words {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Claude says").fontWeight(.semibold).foregroundStyle(.quietText)
                    Text(verbatim: words).textSelection(.disabled)
                }
                .font(.subheadline)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.quietText.opacity(0.5)).frame(width: 3) }
                .accessibilityElement(children: .combine)
            }
        }

        private func toggle(_ day: Suggestion.Day) {
            guard day.canBeLeftOut else { return }
            if day.state == .taken { source.leaveOut(day.day) } else { source.take(day.day) }
        }
    }

    /// Also on Plan, so going back from the receipt doesn't cost the user Undo.
    struct WeekUpdated: View {
        let source: any SuggestionSource
        let id: String?
        var onUndo: (() -> Void)?
        @State private var problem: String?
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            // Plan keeps this view even if the reread after a failed Undo
            // removes the button. Only the receipt always needs a heading.
            if onUndo != nil || source.used?.canUndo == true {
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text("Week updated.").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    if let used = source.used, used.id == id, used.canUndo {
                        Button {
                            do {
                                if try source.undo(used) {
                                    problem = nil
                                    AccessibilityNotification.Announcement("Previous week restored.").post()
                                    onUndo?()
                                } else {
                                    problem = "Your week changed. It can’t be put back now."
                                }
                            } catch {
                                problem = "Couldn’t put the week back. Try again."
                            }
                        } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(TextButton())
                    }
                }
            }
            if let problem { Text(problem).foregroundStyle(.quietText) }
        }
    }
#endif
