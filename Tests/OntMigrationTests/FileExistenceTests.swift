import Foundation
import Testing

/// The Go helper maps directly to Foundation; there is no redundant SDK file
/// API or wallet disk fallback. Verify boundary semantics on caller-owned files.
@Test func callerManagedFileExistenceMatchesGo() throws {
    let fixtureURL = try #require(
        Bundle.module.url(forResource: "file-existence", withExtension: "json", subdirectory: "Fixtures"))
    var fixture = try JSONDecoder().decode(FileExistenceFixture.self, from: Data(contentsOf: fixtureURL))
    #expect(fixture.records.count == 8)
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(
        "ont-swift-file-existence-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    try Data("nonsecret fixture".utf8).write(to: root.appendingPathComponent("file"))
    try files.createDirectory(at: root.appendingPathComponent("directory"), withIntermediateDirectories: false)
    for (link, destination) in ["file-link": "file", "directory-link": "directory", "dangling-link": "absent"] {
        try files.createSymbolicLink(atPath: root.appendingPathComponent(link).path, withDestinationPath: destination)
    }
    for index in fixture.records.indices {
        let record = fixture.records[index]
        let actual = files.fileExists(atPath: root.appendingPathComponent(record.path).path)
        #expect(actual == record.exists)
        fixture.records[index].exists = actual
    }
    if let path = ProcessInfo.processInfo.environment["ONT_FILE_EXISTENCE_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

private struct FileExistenceFixture: Codable {
    struct Record: Codable {
        let path: String
        var exists: Bool
    }
    let goSDKRevision: String
    let source: String
    var records: [Record]
}
