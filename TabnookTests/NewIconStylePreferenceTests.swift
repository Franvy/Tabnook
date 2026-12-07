import Foundation
import Testing
@testable import Tabnook

struct NewIconStylePreferenceTests {
    private func makeDefaults() -> UserDefaults {
        let name = "NewIconStylePreferenceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test
    func unsetPreferenceKeepsExistingStyle() {
        #expect(NewIconStylePreference.current(in: makeDefaults()) == nil)
    }

    @Test
    func keepCurrentValueKeepsExistingStyle() {
        let defaults = makeDefaults()
        defaults.set(NewIconStylePreference.keepExistingValue, forKey: NewIconStylePreference.storageKey)
        #expect(NewIconStylePreference.current(in: defaults) == nil)
    }

    @Test(arguments: IconStyle.allCases)
    func selectedStyleIsReturned(style: IconStyle) {
        let defaults = makeDefaults()
        defaults.set(style.rawValue, forKey: NewIconStylePreference.storageKey)
        #expect(NewIconStylePreference.current(in: defaults) == style)
    }
}
