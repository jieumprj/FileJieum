import AppKit

// A separate process never posts FileJieum's own .filesChanged notification.
private func external(_ executable: String, _ arguments: String...) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: executable)
    task.arguments = arguments
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw FileIssue("Fixture failed: " + executable) }
}

@MainActor private func expectRefresh(_ name: String, timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
    let start = ProcessInfo.processInfo.systemUptime
    while !condition() {
        if ProcessInfo.processInfo.systemUptime - start > timeout { throw FileIssue("Timeout: " + name) }
        try await Task.sleep(nanoseconds: 30_000_000)
    }
    print("OK", name, Int((ProcessInfo.processInfo.systemUptime - start) * 1000), "ms")
}

@MainActor func checkRefresh(_ local: Pane) async throws {
    let folder = home.appendingPathComponent("MockShare", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let remote = Pane(folder, volumeIsLocal: { _ in false })
    remote.load()
    try await expectRefresh("empty simulated network folder") { !remote.loading && remote.rows.isEmpty }
    let file = local.dir.appendingPathComponent("index.html")
    guard let index = local.rows.firstIndex(where: { $0.name == file.lastPathComponent }) else { throw FileIssue("Local fixture missing") }
    local.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    let initial = local.rows[index]
    let a = folder.appendingPathComponent("a.txt")
    let b = folder.appendingPathComponent("b.txt")
    try external("/usr/bin/touch", a.path)
    try await expectRefresh("poll detects remote creation") { remote.rows.first?.name == "a.txt" }
    try external("/bin/sh", "-c", "printf test >> \"$1\"; printf more >> \"$2\"", "append", file.path, a.path)
    try await expectRefresh("in-place append changes local size and mtime", timeout: 2.5) {
        local.rows[index].size == (initial.size ?? 0) + 4 && local.rows[index].date != initial.date
    }
    let appended = local.rows[index]
    try external("/bin/sh", "-c", "printf '%*s' \"$2\" '' > \"$1\"", "overwrite", file.path, String(appended.size!))
    try await expectRefresh("same-length local overwrite changes mtime", timeout: 2.5) {
        local.rows[index].size == appended.size && local.rows[index].date != appended.date && local.selected.first?.path == file.path
    }
    try await expectRefresh("poll detects remote append") { remote.rows.first?.size == 4 }
    remote.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    let previous = remote.rows.first?.date
    try external("/bin/sh", "-c", "printf same > \"$1\"", "overwrite", a.path)
    try await expectRefresh("poll detects same-length remote overwrite, preserves selection") {
        remote.rows.first?.size == 4 && remote.rows.first?.date != previous && remote.selected.first?.path == a.path
    }
    try external("/bin/mv", a.path, b.path)
    try await expectRefresh("poll detects rename without item count change") { remote.rows.first?.name == "b.txt" }
    try external("/bin/rm", b.path)
    try await expectRefresh("poll detects deletion") { remote.rows.isEmpty && remote.table.numberOfRows == 0 }
    let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: [.skipHiddenVolumes]) ?? []
    let networks = volumes.filter { !DirectoryWatch.isLocal($0) }
    print("Mounted nonlocal or unknown volumes using polling:", networks.count)
}
