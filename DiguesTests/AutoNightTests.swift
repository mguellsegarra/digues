import Foundation
import Testing

@testable import Digues

struct AutoNightTests {
    @Test(arguments: [(1319, false), (1320, true), (0, true), (419, true), (420, false)])
    func overnightScheduleRunsFromStartUpToEnd(minute: Int, night: Bool) {
        let rule = NightRule(trigger: .schedule, start: 22 * 60, end: 7 * 60)
        #expect(rule.isNight(minute: minute, brightness: nil, wasNight: !night) == night)
    }

    @Test func daytimeScheduleStaysInsideItsHoursAndAnEmptyOneNeverStarts() {
        let day = NightRule(trigger: .schedule, start: 9 * 60, end: 17 * 60)
        #expect(day.isNight(minute: 12 * 60, brightness: nil, wasNight: false) == true)
        #expect(day.isNight(minute: 17 * 60, brightness: nil, wasNight: true) == false)
        let empty = NightRule(trigger: .schedule, start: 8 * 60, end: 8 * 60)
        #expect(empty.isNight(minute: 8 * 60, brightness: nil, wasNight: true) == false)
    }

    @Test func brightnessNeedsAMarginToLeaveTheNightAndKeepsItWhenUnreadable() {
        let rule = NightRule(trigger: .brightness, threshold: 0.4)
        #expect(rule.isNight(minute: 0, brightness: 0.39, wasNight: false) == true)
        #expect(rule.isNight(minute: 0, brightness: 0.41, wasNight: false) == false)
        #expect(rule.isNight(minute: 0, brightness: 0.41, wasNight: true) == true)
        #expect(rule.isNight(minute: 0, brightness: 0.44, wasNight: true) == false)
        #expect(rule.isNight(minute: 0, brightness: nil, wasNight: true) == nil)
        let highThreshold = NightRule(trigger: .brightness, threshold: 0.99)
        #expect(highThreshold.isNight(minute: 0, brightness: 1, wasNight: true) == false)
    }

    @Test func settingsFromBeforeAutoNightKeepTheirFixedTheme() throws {
        var old = AppearanceSettings()
        old.followsSystem = false
        old.fixedTheme = .nightBlue
        var settings = try JSONDecoder().decode(AppearanceSettings.self, from: JSONEncoder().encode(old))

        settings.applyNightRule(minute: 12 * 60, brightness: 1)

        #expect(settings == old)
        #expect(settings.autoNightMode == .disabled)
        settings.setNightMode(false)
        settings.setNightMode(true)
        #expect(settings.fixedTheme == .nightBlue)
    }

    @Test func scheduleSwapsTheThemeAndAHandPickedOneOfTheSameKindBecomesThePreference() {
        var settings = AppearanceSettings()
        settings.setAutoNightMode(.scheduled, currentlyDark: false)
        settings.applyNightRule(minute: 23 * 60, brightness: nil)
        #expect(settings.fixedTheme == .night && settings.autoNightMode == .scheduled)

        settings.select(.nightBlue, currentlyDark: true)
        settings.applyNightRule(minute: 23 * 60, brightness: nil)
        #expect(settings.darkTheme == .nightBlue && settings.autoNightMode == .scheduled)

        settings.applyNightRule(minute: 8 * 60, brightness: nil)
        #expect(settings.fixedTheme == .classic)
        settings.applyNightRule(minute: 23 * 60, brightness: nil)
        #expect(settings.fixedTheme == .nightBlue)
    }

    @Test func aHandPickedThemeOfTheOtherKindTurnsAutoNightOff() {
        var settings = AppearanceSettings()
        settings.setAutoNightMode(.scheduled, currentlyDark: false)
        settings.applyNightRule(minute: 23 * 60, brightness: nil)

        settings.select(.day, currentlyDark: true)
        settings.applyNightRule(minute: 23 * 60, brightness: nil)

        #expect(settings.autoNightMode == .disabled && settings.fixedTheme == .day)
    }

    @Test func profileColorsAreKeptPerAccountAndResetRemovesTheEntry() throws {
        var settings = AppearanceSettings()
        settings.setProfileColors(ProfileColors(profile: [0x2E73B8]), accountId: 1)
        settings.setProfileColors(ProfileColors(name: [0x66CDE8, 0x4682C6]), accountId: 2)
        var decoded = try JSONDecoder().decode(AppearanceSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.profileColors == [1: ProfileColors(profile: [0x2E73B8]), 2: ProfileColors(name: [0x66CDE8, 0x4682C6])])

        decoded.setProfileColors(ProfileColors(), accountId: 1)
        decoded.setProfileColors(ProfileColors(), accountId: 2)
        #expect(decoded.profileColors == nil)
    }
}
