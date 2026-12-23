import Testing
import Foundation
@testable import Convoy

/// Tests must never reach production Supabase: they used to create real guest accounts and rides there
/// and sign the simulator's real session out ("permission denied for function claim_profile").
@MainActor
struct BackendIsolationTests {
    /// Live-backend tests run only against a staging project, never production.
    nonisolated static let stagingConfigured = ProcessInfo.processInfo.environment["CONVOY_TEST_SUPABASE_URL"] != nil

    @Test func appUsesProductionOutsideTests() {
        let b = SupabaseManager.backend(environment: [:])
        #expect(b.url == SupabaseManager.productionURL)
    }

    @Test func testsNeverUseProduction() {
        let b = SupabaseManager.backend(environment: ["XCTestConfigurationFilePath": "/x"])
        #expect(b.url.host != SupabaseManager.productionURL.host)
        #expect(b.url == SupabaseManager.unreachableTestURL)
    }

    @Test func testsCanOptIntoStagingButNotProduction() {
        let staging = SupabaseManager.backend(environment: ["XCTestSessionIdentifier": "1",
                                                            "CONVOY_TEST_SUPABASE_URL": "https://staging.example.test"])
        #expect(staging.url.host == "staging.example.test")
        let sneaky = SupabaseManager.backend(environment: ["XCTestBundlePath": "/x",
                                                           "CONVOY_TEST_SUPABASE_URL": SupabaseManager.productionURL.absoluteString])
        #expect(sneaky.url == SupabaseManager.unreachableTestURL)
    }

    @Test func thisRunIsIsolated() {
        #expect(SupabaseManager.backend(environment: ProcessInfo.processInfo.environment).url.host != SupabaseManager.productionURL.host)
        #expect(SupabaseManager.functionURL("groq-proxy-v2").host != SupabaseManager.productionURL.host)
    }
}

/// Debug builds can be pointed at staging for device tests; Release builds never can.
@MainActor
struct StagingSwitchTests {
    private func freshDefaults() -> UserDefaults {
        let d = UserDefaults(suiteName: "staging-switch-\(UUID())")!
        return d
    }
    private let staging = ["CONVOY_SUPABASE_URL": "https://abcd.supabase.co", "CONVOY_SUPABASE_KEY": "sb_publishable_x"]

    @Test func releaseAlwaysUsesProduction() {
        let d = freshDefaults()
        #expect(SupabaseManager.backend(environment: staging, defaults: d, isDebugBuild: false).url == SupabaseManager.productionURL)
    }

    @Test func debugSwitchIsRememberedAcrossLaunches() {
        let d = freshDefaults()
        #expect(SupabaseManager.backend(environment: staging, defaults: d, isDebugBuild: true).url.host == "abcd.supabase.co")
        // Relaunched from the home screen: no environment, still staging.
        #expect(SupabaseManager.backend(environment: [:], defaults: d, isDebugBuild: true).url.host == "abcd.supabase.co")
        // Explicit switch back.
        #expect(SupabaseManager.backend(environment: ["CONVOY_SUPABASE_URL": "production"], defaults: d, isDebugBuild: true).url
                == SupabaseManager.productionURL)
        #expect(SupabaseManager.backend(environment: [:], defaults: d, isDebugBuild: true).url == SupabaseManager.productionURL)
    }

    @Test func badValuesAreIgnored() {
        let d = freshDefaults()
        #expect(SupabaseManager.backend(environment: ["CONVOY_SUPABASE_URL": "http://insecure.example", "CONVOY_SUPABASE_KEY": "k"],
                                        defaults: d, isDebugBuild: true).url == SupabaseManager.productionURL)
        #expect(SupabaseManager.backend(environment: ["CONVOY_SUPABASE_URL": "https://abcd.supabase.co"],
                                        defaults: d, isDebugBuild: true).url == SupabaseManager.productionURL, "a URL without its key is ignored")
    }

    @Test func testsIgnoreTheAppSwitch() {
        let d = freshDefaults()
        var env = staging; env["XCTestBundlePath"] = "/x"
        #expect(SupabaseManager.backend(environment: env, defaults: d, isDebugBuild: true).url == SupabaseManager.unreachableTestURL)
    }
}
