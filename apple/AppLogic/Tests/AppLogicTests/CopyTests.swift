import Core
import Foundation
import Store
import Testing

@testable import AppLogic

@Test func aCopyWithSettingsThatAreTooLooseChangesNothing() throws {
    func save(_ phone: Phone, runStep: Double, at time: Date) throws {
        try phone.store.write(now: time) {
            try $0.saveConfig(["training": .object(["runStep": .number(runStep)])])
        }
    }
    let (phone, other) = (try Phone(), try Phone())
    try save(phone, runStep: 0.05, at: now)
    let before = try phone.store.export()

    try save(other, runStep: 0.2, at: now + 60)
    #expect(throws: StoreError.damaged("the settings")) {
        try phone.store.bringIn(other.store.export())
    }
    #expect(try phone.store.export() == before)
    #expect(try phone.known().config.training.runStep == 0.05)

    // Only the settings that count are asked about, and stricter ones are fine.
    try save(other, runStep: 0.04, at: now + 120)
    #expect(try phone.store.bringIn(other.store.export()).added == 2)
    #expect(try phone.known().config.training.runStep == 0.04)
}
