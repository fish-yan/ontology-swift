import Foundation
import OntSDK
import Testing

@Test func fixtureBaselineMatchesSDK() throws {
    let url = try #require(Bundle.module.url(forResource: "baseline", withExtension: "json", subdirectory: "Fixtures"))
    let fixture = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: url))
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.protocolVersion == OntBaseline.protocolVersion)
}

private struct Baseline: Decodable {
    let goSDKRevision: String
    let protocolVersion: String
}
