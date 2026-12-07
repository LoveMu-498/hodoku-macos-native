// SPDX-License-Identifier: GPL-3.0-or-later
import Darwin
import Foundation

/// Optimistic concurrency is per independent save target. Serialize its final comparison
/// and atomic replacement with the same directory flock used by NativeBoardStore.
final class WorkspaceFile {
    let url: URL
    private let store: NativeBoardStore
    private var observed: Data?
    private var loaded = false
    init(_ name: String, store: NativeBoardStore) {
        self.store = store
        url = store.directory.appendingPathComponent(name)
    }
    private func bytes(_ file: URL) throws -> Data? {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil { throw BoardFileError.unsafeLocation }
        do { return try Data(contentsOf: file) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return nil }
    }
    func read() throws -> Data? {
        try store.checkDirectory()
        let value = try bytes(url)
        observed = value
        loaded = true
        return value
    }
    func write(_ data: Data) throws {
        try store.checkDirectory()
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let fd = open(store.directory.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(.EIO) }
        defer { flock(fd, LOCK_UN) }
        let current = try bytes(url)
        guard loaded ? current == observed : current == nil else { throw BoardFileError.concurrentChange }
        if current != data { try data.write(to: url, options: .atomic) }
        observed = data
        loaded = true
    }
    func write<T: Encodable>(_ item: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try write(encoder.encode(item))
    }
}

struct NativeWorkspacePreferences: Codable, Equatable {
    var version = 1
    var difficulty = 1
    var mode = "PLAYING"
    var appearance = "SYSTEM"
    var historyLimit = 50
    var history: [NativePuzzleHistoryEntry] = []
    var training: Set<String> = []
    var solverEdits: NativeSolverOverrides?
    var legacyXML: Data?
    var generatorPatterns: NativePatternSettings?
    var visual: NativeBoardAppearance?

    func resolvedVisual() throws -> NativeBoardAppearance {
        if let visual = visual { return visual }
        if let xml = legacyXML, let options = try LegacySessionXML.objects(xml).first { return try NativeBoardAppearance(options) }
        return NativeBoardAppearance()
    }

    func resolvedPatterns() throws -> NativePatternSettings {
        if let patterns = generatorPatterns { return patterns }
        if let xml = legacyXML, let options = try LegacySessionXML.objects(xml).first { return try NativePatternSettings(options) }
        return NativePatternSettings()
    }

    var general: NativeGeneralOptions?
    func resolvedGeneralOptions() throws -> NativeGeneralOptions {
        if let general { return general }
        if let xml = legacyXML, let options = try LegacySessionXML.objects(xml).first { return try NativeGeneralOptions(options) }
        return NativeGeneralOptions()
    }

    var mouse: NativeMouseOptions?

    func resolvedMouseOptions() throws -> NativeMouseOptions {
        if let mouse = mouse { return mouse }
        if let xml = legacyXML, let options = try LegacySessionXML.objects(xml).first { return try NativeMouseOptions(options) }
        return NativeMouseOptions()
    }

    func validate() throws {
        try general?.validate()
        guard version == 1 else { throw BoardFileError.version }
        guard (1...5).contains(difficulty), ["PLAYING", "PRACTISING", "LEARNING"].contains(mode),
              ["SYSTEM", "LIGHT", "DARK"].contains(appearance), historyLimit >= 0 else { throw BoardFileError.invalid }
        try solverEdits?.validate()
        try generatorPatterns?.validate()
        try visual?.validate()
        for entry in history { _ = try NativePuzzleHistoryEntry.parse(entry.encode()) }
    }

    // Allow room for the base64 form of a legacy settings snapshot plus native settings.
    static let nativeImportByteLimit = 128 * 1024 * 1024

    static func importNative(_ url: URL, byteLimit: Int = nativeImportByteLimit) throws -> Self {
        let invalid = WorkspaceProblem("设置文件为空、过大或不可读。")
        guard url.isFileURL, (1...nativeImportByteLimit).contains(byteLimit) else { throw invalid }
        // Validate the same open file we read, and don't block opening a FIFO.
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOCTTY)
        guard fd >= 0 else { throw invalid }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= byteLimit else { throw invalid }

        var bytes = Data()
        while true {
            // Read at most one extra byte to detect growth without truncating valid JSON.
            let count = min(256 * 1024, byteLimit - bytes.count + 1)
            guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else { break }
            guard chunk.count <= byteLimit - bytes.count else { throw invalid }
            bytes.append(chunk)
        }
        guard !bytes.isEmpty else { throw invalid }
        let preferences = try JSONDecoder().decode(Self.self, from: bytes)
        try preferences.validate()
        return preferences
    }

    static func importJava(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, (1...LegacySettingsFile.maxSize).contains(size) else {
            throw WorkspaceProblem("设置文件为空、过大或不可读。")
        }
        return try LegacySettingsFile(Data(contentsOf: url)).preferences
    }

    func exportJava() throws -> Data { try LegacySettingsFile.export(self) }
}
