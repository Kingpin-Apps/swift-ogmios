import Testing
@testable import SwiftOgmios

@Test func testQueryLedgerStateRewardsProvenance() async throws {
    let httpClient = try await OgmiosClient(
        httpOnly: true,
        httpConnection: MockHTTPConnection()
    )
    let wsClient = try await OgmiosClient(
        httpOnly: false,
        webSocketConnection: MockWebSocketConnection()
    )
    
    let rewardsProvenanceHTTP = try await httpClient
        .ledgerStateQuery
        .rewardsProvenance
        .execute(
            id: JSONRPCId.generateNextNanoId()
        )
    let rewardsProvenanceWS = try await wsClient
        .ledgerStateQuery
        .rewardsProvenance
        .execute(
            id: JSONRPCId.generateNextNanoId()
        )
    
    for result in [rewardsProvenanceHTTP.result, rewardsProvenanceWS.result] {
        #expect(result.efficiency.value == "73/96")
        #expect(result.stakePools.count == 2)
        let pool = try #require(result.stakePools[StakePoolId("pool12yrhvezsrqxlafahf02ka28a4a3qxgcgkylku4vqjg385jh60wa")])
        #expect(pool.blocksMade == 177)
        #expect(pool.delegators.count == 2)
    }
}
