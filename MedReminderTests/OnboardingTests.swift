import XCTest
@testable import MedReminder

final class OnboardingTests: XCTestCase {
    func testAtMostThreePagesInOrder() {
        XCTAssertEqual(Onboarding.Page.allCases, [.welcome, .permissions, .safety])
    }

    func testNextWalksEveryPageThenFinishes() {
        XCTAssertEqual(Onboarding.next(after: .welcome), .permissions)
        XCTAssertEqual(Onboarding.next(after: .permissions), .safety)
        XCTAssertNil(Onboarding.next(after: .safety))
    }

    func testSafetyPromiseIsTheLastPage() {
        XCTAssertEqual(Onboarding.Page.allCases.filter(\.isLast), [.safety])
    }

    func testFreshInstallIsNotCompletedAndCompletionPersists() {
        let suite = "OnboardingTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(Onboarding.isCompleted(in: defaults))
        defaults.set(true, forKey: Onboarding.Key.completed)     // what @AppStorage writes on Skip / Get started
        XCTAssertTrue(Onboarding.isCompleted(in: defaults))
    }
}
