import Foundation
import MenuVitalsCore

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: @autoclosure () -> Bool, file: StaticString = #filePath,
            line: UInt = #line) throws {
    if !condition() { throw CheckFailure(description: "\(file):\(line): condition failed") }
}

func expectEqual<T: Equatable>(_ actual: @autoclosure () throws -> T,
                               _ expected: T, file: StaticString = #filePath,
                               line: UInt = #line) throws {
    let value = try actual()
    if value != expected {
        throw CheckFailure(description: "\(file):\(line): \(value) != \(expected)")
    }
}

func expectClose(_ actual: Double, _ expected: Double, accuracy: Double = 0.001,
                 file: StaticString = #filePath, line: UInt = #line) throws {
    try expect(abs(actual - expected) <= accuracy, file: file, line: line)
}

func require<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
    guard let value else { throw CheckFailure(description: "\(file):\(line): missing value") }
    return value
}

@main
enum Checks {
    static func main() {
        let system = MonitoringTests()
        let apps = AggregationTests()
        let batteries = BatteryTests()
        let balance = BalanceTests()
        let usage = AccountUsageTests()
        let cases: [(String, () throws -> Void)] = [
            ("system deltas and units", system.testSystemDeltasAndUnits),
            ("rollback, long gap, wake", system.testCounterRollbackLongGapAndWakeReset),
            ("stale errors and recovery", system.testErrorsPreserveStaleValuesAndRecoverWithBaseline),
            ("invalid memory and pressure", system.testInvalidMemoryAndPressureDoNotInventValues),
            ("swap interval and rollback", system.testSwapCounterRollbackAndActualInterval),
            ("formatting and error markers", system.testFormattingAndErrorMarkers),
            ("helper aggregation and independent rankings", apps.testNestedHelperParentInheritanceAndIndependentRankings),
            ("unmapped, user filtering, cycles, path boundary", apps.testUnmappedOtherUsersCyclesAndPathBoundaryAreExcluded),
            ("PID reuse and CPU rollback", apps.testPIDReuseAndCounterRollbackCannotCreateCPU),
            ("partial failure and process exit", apps.testPartialResourceFailureAndExitedProcess),
            ("stable ties and top three", apps.testSameNameDifferentPathsStableTiesAndTopThree),
            ("reused parent", apps.testReusedParentDoesNotAdoptOlderChild),
            ("native bridge identity, memory and CPU units", system.testNativeSelfResources),
            ("process CPU invalid intervals and recovery", apps.testInvalidIntervalsAndResourceRecovery),
            ("battery CPU fill and thresholds", batteries.testCPUFillAndColorBoundaries),
            ("battery memory pressure color", batteries.testMemoryColorUsesFreshPressureNotFill),
            ("battery outgoing SWAP activity", batteries.testSwapUsesOutgoingActivityAndSaturates),
            ("battery unavailable and stale states", batteries.testMissingAndStaleValuesNeverLookHealthy),
            ("CNY decimals and account availability", balance.testCNYDecimalAndAvailability),
            ("balance rejects invalid currency and amounts", balance.testInvalidCurrencyAndAmounts),
            ("balance HTTP request and network failures", balance.testRequestAndHTTPFailures),
            ("balance invalid key and stale data", balance.testInvalidKeyAndStaleBalance),
            ("MiniMax percent and unlimited", usage.testMiniMaxPercentAndUnlimited),
            ("MiniMax invalid and business errors", usage.testMiniMaxInvalidAndBusinessError),
            ("Copilot credits precision and monthly period", usage.testCopilotCreditsPrecisionAndPeriod),
            ("Copilot empty and missing period", usage.testCopilotEmptyAndMissingMonth),
            ("usage authenticated endpoints and HTTP failures", usage.testAuthenticatedEndpointsAndHTTPFailures),
        ]
        var failures = 0
        for (name, run) in cases {
            do {
                try run()
                print("PASS \(name)")
            } catch {
                failures += 1
                fputs("FAIL \(name): \(error)\n", stderr)
            }
        }
        print("\(cases.count - failures)/\(cases.count) checks passed")
        if failures > 0 { exit(1) }
    }
}
