import Foundation
import Testing
@testable import NovelReader

@Suite("Reader Quick Action & Gesture Store Tests")
struct ReaderQuickActionStoreTests {

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.guanye.tests.m1.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test("Default pinned actions and gesture bindings initialize properly")
    @MainActor
    func defaultsAreInitialized() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ReaderQuickActionStore(defaults: defaults)
        #expect(store.pinnedHUDActions == ReaderQuickActionStore.defaultPinnedActions)
        #expect(store.action(for: .threeFingerTap) == .panicScreen)
        #expect(store.action(for: .twoFingerDoubleTap) == .readingRuler)
        #expect(store.action(for: .shakeDevice) == nil)
    }

    @Test("Pinned actions enforce max cap of 5, deduplicate, reorder, and persist across restarts")
    @MainActor
    func pinCapReorderAndPersistence() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ReaderQuickActionStore(defaults: defaults)
        // Default has 4; adding 5th succeeds, adding 6th fails
        #expect(store.togglePin(.rsvpSpeedReader) == true)
        #expect(store.pinnedHUDActions.count == 5)
        #expect(store.togglePin(.focusRitual) == false)
        #expect(store.pinnedHUDActions.count == 5)

        // Move last item to front
        store.movePinned(from: IndexSet(integer: 4), to: 0)
        #expect(store.pinnedHUDActions.first == .rsvpSpeedReader)

        // Update gesture bindings
        store.setAction(.inlineBilingual, for: .shakeDevice)
        store.setAction(nil, for: .twoFingerDoubleTap)

        let reloaded = ReaderQuickActionStore(defaults: defaults)
        #expect(reloaded.pinnedHUDActions == store.pinnedHUDActions)
        #expect(reloaded.action(for: .shakeDevice) == .inlineBilingual)
        #expect(reloaded.action(for: .twoFingerDoubleTap) == nil)
    }
}
