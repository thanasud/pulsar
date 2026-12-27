import XCTest
#if NOOP_CORE_TESTS
import StrandCore
import WhoopStore
@testable import NoopCore
#else
@testable import Strand

/// A vault in memory, with the same contract as the Keychain one: one item per service and account,
/// replaced whole.
final class CoachMemoryVault: SecretVault {
    var items: [String: Data] = [:]
    private func key(_ service: String, _ account: String) -> String { service + "|" + account }
    func read(service: String, account: String) -> Data? { items[key(service, account)] }
    func write(_ data: Data, service: String, account: String) -> Bool {
        items[key(service, account)] = data
        return true
    }
    func delete(service: String, account: String) { items[key(service, account)] = nil }
}

#endif

class CoachModelTestCase: XCTestCase {
    override func invokeTest() {
        let defaults = UserDefaults.standard
        func settings() -> [String: Any] { defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("ai.") } }
        let saved = settings()
        for key in saved.keys { defaults.removeObject(forKey: key) }
        #if !NOOP_CORE_TESTS
        let vault = secretVaultOverride
        secretVaultOverride = CoachMemoryVault()
        defer { secretVaultOverride = vault }
        #endif
        defer {
            for key in settings().keys { defaults.removeObject(forKey: key) }
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }
        super.invokeTest()
    }

    #if NOOP_CORE_TESTS
    @MainActor
    func makeCoreCoach() async throws -> (StoreReader, AICoachEngine) {
        CoreCoach.resetForTesting()
        addTeardownBlock { @MainActor in CoreCoach.resetForTesting() }
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "models", registeredWhoopIds: [])
        let settings = CoreGoals.Settings(profileSex: "female", lastSync: nil, agelessEnabled: false, dismissedWorkoutSpans: [])
        let coach = await CoreCoach.engineForTesting(reader: reader, settings: settings, op: "coach.models", now: Date())
        return (reader, coach)
    }
    #endif

    @MainActor
    func makeEngine() async throws -> AICoachEngine {
        #if NOOP_CORE_TESTS
        let engine = try await makeCoreCoach().1
        #else
        let engine = AICoachEngine(repo: Repository(deviceId: UUID().uuidString))
        #endif
        engine.provider = .custom
        engine.model = ""
        return engine
    }
}
