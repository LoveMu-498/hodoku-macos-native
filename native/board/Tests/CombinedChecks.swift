import Foundation

@main
enum CombinedChecks {
    static func main() throws {
        try BoardChecks.main()
        try ToolChecks.main()
        try InkReasoningChecks.main()
        try ChainToolChecks.main()
        HeldHypothesisDraftChecks.main()
        let profile = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HODOKU_NATIVE_DATA_DIR"]!, isDirectory: true)
        let ledger = profile.appendingPathComponent("hypothesis-ledger-" + UUID().uuidString, isDirectory: true)
        print("temporary hypothesis ledger: \(ledger.path); remove after test")
        defer { try? FileManager.default.removeItem(at: ledger) }
        try HypothesisLedgerChecks.run(in: ledger)
        AnnotationOverlayChecks.main()
        try ReplayRecordingChecks.main()
        try ReplayWorkbenchChecks.main()
        try NativeStorageChecks.main()
        try WorkspaceChecks.main()
        try WorkspaceSharingChecks.run()
        try FilterOptionsChecks.run()
    }
}
