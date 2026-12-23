import Testing

@testable import Core

@Test func readsOnlyRealDates() {
    #expect(LocalDate("2028-02-29") == LocalDate(year: 2028, month: 2, day: 29))
    for text in ["2026-02-29", "2100-02-29", "2026-13-01", "2026-04-31", "2026-4-01", "2026/04/01", ""] {
        #expect(LocalDate(text) == nil, "\(text)")
    }
}

@Test(arguments: [
    ("2026-03-01", "2026-02-28", 1),
    ("2028-03-01", "2028-02-28", 2),
    ("2027-01-01", "2026-12-31", 1),
    ("2026-01-01", "2027-01-01", -365),
    ("2000-03-01", "1970-01-01", 11017),
])
func countsCalendarDays(later: String, earlier: String, days: Int) throws {
    let a = try #require(LocalDate(later))
    let b = try #require(LocalDate(earlier))
    #expect(a.days(since: b) == days)
    #expect((b < a) == (days > 0))
}
