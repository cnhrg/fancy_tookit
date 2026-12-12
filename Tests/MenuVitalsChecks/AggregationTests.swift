import MenuVitalsCore

struct AggregationTests {
    private let app = AppIdentity(path: "/Applications/Browser.app", name: "Browser")
    private let other = AppIdentity(path: "/Applications/Editor.app", name: "Editor")

    private func process(_ pid: Int32, path: String = "/Applications/Browser.app/Contents/MacOS/Browser",
                         parent: Int32 = 0, start: UInt64 = 10, uid: UInt32 = 501,
                         cpu: UInt64 = 0, memory: UInt64 = 100, time: Double = 1,
                         error: Int32 = 0, pathError: Int32 = 0) -> ProcessSample {
        ProcessSample(identity: ProcessIdentity(pid: pid, seconds: start), parentPID: parent,
                      uid: uid, path: path, cpuNanoseconds: cpu, footprint: memory,
                      timestamp: time, resourceError: error, pathError: pathError)
    }

    func testNestedHelperParentInheritanceAndIndependentRankings() throws {
        var aggregator = AppAggregator()
        let apps = [app, other]
        let first = [
            process(1),
            process(2, path: app.path + "/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", parent: 1),
            process(3, path: "/usr/bin/worker", parent: 2),
            process(4, path: other.path + "/Contents/MacOS/Editor", memory: 1000),
        ]
        let baseline = aggregator.update(ProcessBatch(processes: first), apps: apps, uid: 501)
        try expect(baseline.cpuWarmingUp)
        try expectEqual(baseline.memory.first?.app, other)
        let next = [
            process(1, cpu: 2_000_000_000, time: 3),
            process(2, path: app.path + "/Contents/Frameworks/Helper.app/x",
                    parent: 1, cpu: 2_000_000_000, time: 3),
            process(3, path: "/usr/bin/worker", parent: 2, cpu: 1_000_000_000, time: 3),
            process(4, path: other.path + "/Contents/MacOS/Editor",
                    cpu: 100_000_000, memory: 1000, time: 3),
        ]
        let ranks = aggregator.update(ProcessBatch(processes: next), apps: apps, uid: 501)
        try expectEqual(ranks.cpu.count, 2)
        try expectEqual(ranks.cpu.first?.app, app)
        try expectClose(try require(ranks.cpu.first?.cpu), 250)
        try expectEqual(ranks.memory.first?.app, other)
        try expectEqual(ranks.memory.last?.memory, 300)
    }

    func testUnmappedOtherUsersCyclesAndPathBoundaryAreExcluded() throws {
        var aggregator = AppAggregator()
        let batch = ProcessBatch(processes: [
            process(1, uid: 502),
            process(2, path: "/usr/bin/unknown"),
            process(3, path: "/usr/bin/a", parent: 4),
            process(4, path: "/usr/bin/b", parent: 3),
            process(5, path: app.path + "Copy/Contents/MacOS/test"),
        ])
        let ranks = aggregator.update(batch, apps: [app], uid: 501)
        try expect(ranks.memory.isEmpty)
    }

    func testPIDReuseAndCounterRollbackCannotCreateCPU() throws {
        var aggregator = AppAggregator()
        _ = aggregator.update(ProcessBatch(processes: [process(1, cpu: 1000)]), apps: [app], uid: 501)
        var ranks = aggregator.update(ProcessBatch(processes: [
            process(1, start: 20, cpu: 2_000_000_000, time: 3),
        ]), apps: [app], uid: 501)
        try expect(ranks.cpu.isEmpty)
        try expectEqual(ranks.memory.count, 1)
        ranks = aggregator.update(ProcessBatch(processes: [
            process(1, start: 20, cpu: 1, time: 5),
        ]), apps: [app], uid: 501)
        try expect(ranks.cpu.isEmpty)
        aggregator.reset()
        ranks = aggregator.update(ProcessBatch(processes: [
            process(1, start: 20, cpu: 2_000_000_000, time: 7),
        ]), apps: [app], uid: 501)
        try expect(ranks.cpuWarmingUp)
    }

    func testPartialResourceFailureAndExitedProcess() throws {
        var aggregator = AppAggregator()
        let ranks = aggregator.update(ProcessBatch(processes: [
            process(1), process(2, error: 13), process(3, path: "/usr/bin/no-path", pathError: 13),
        ], denied: 1), apps: [app], uid: 501)
        try expectEqual(ranks.memory.count, 1)
        try expectEqual(ranks.memory.first?.partial, true)
        try expectEqual(ranks.memory.first?.memory, 100)
        try expect(ranks.notice?.contains("权限不足") == true)
        try expect(ranks.notice?.contains("路径不可读") == true)
        let empty = aggregator.update(ProcessBatch(processes: []), apps: [app], uid: 501)
        try expect(empty.memory.isEmpty)
        try expect(empty.notice == nil)
    }

    func testSameNameDifferentPathsStableTiesAndTopThree() throws {
        var aggregator = AppAggregator()
        let apps = (1...4).map { AppIdentity(path: "/Applications/App\($0).app", name: "Same") }
        let processes = apps.enumerated().map {
            process(Int32($0.offset + 1), path: $0.element.path + "/Contents/MacOS/test")
        }
        let ranks = aggregator.update(ProcessBatch(processes: processes.reversed()), apps: apps, uid: 501)
        try expectEqual(ranks.memory.map(\.app.path), Array(apps.prefix(3)).map(\.path))
    }

    func testReusedParentDoesNotAdoptOlderChild() throws {
        var aggregator = AppAggregator()
        let ranks = aggregator.update(ProcessBatch(processes: [
            process(1, start: 30),
            process(2, path: "/usr/bin/worker", parent: 1, start: 10),
        ]), apps: [app], uid: 501)
        try expectEqual(ranks.memory.first?.memory, 100)
    }

    func testInvalidIntervalsAndResourceRecovery() throws {
        var aggregator = AppAggregator()
        func update(_ sample: ProcessSample) -> Rankings {
            aggregator.update(ProcessBatch(processes: [sample]), apps: [app], uid: 501)
        }
        _ = update(process(1, time: 1))
        try expect(update(process(1, cpu: 1_000_000_000, time: 1)).cpu.isEmpty)
        try expect(update(process(1, cpu: 2_000_000_000, time: 20)).cpu.isEmpty)
        try expect(update(process(1, time: 22, error: 13)).memory.isEmpty)
        try expect(update(process(1, cpu: 3_000_000_000, time: 24)).cpu.isEmpty)
        let recovered = update(process(1, cpu: 4_000_000_000, time: 26))
        try expectClose(try require(recovered.cpu.first?.cpu), 50)
        try expectEqual(recovered.cpu.first?.partial, false)
    }
}
