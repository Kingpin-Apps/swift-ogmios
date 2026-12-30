import Foundation
import Testing
@testable import SwiftOgmios

/// What a real Ogmios 7 sends and takes, where it is not what its schema or older versions say.
@Suite("Ogmios 7")
struct Ogmios7Tests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func object(_ value: some Encodable) throws -> NSObject {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed) as! NSObject
    }

    private func object(_ json: String) throws -> NSObject {
        try JSONSerialization.jsonObject(with: Data(json.utf8)) as! NSObject
    }

    private let pool = "pool1qqa8tkycj4zck4sy7n8mqr22x5g7tvm8hnp9st95wmuvvtw28th"

    @Test("nextTransaction always has params")
    func nextTransaction() throws {
        #expect(try object(NextTransaction.Request()) == object(#"{"jsonrpc":"2.0","method":"nextTransaction","params":{}}"#))
        #expect(try object(NextTransaction.Request(params: .init()))
            == object(#"{"jsonrpc":"2.0","method":"nextTransaction","params":{"fields":"all"}}"#))
    }

    @Test("Pools are asked for as objects")
    func stakePoolsParams() throws {
        let params = QueryLedgerStateStakePools.Params(includeStake: true, stakePools: [try StakePoolId(pool)])
        #expect(try object(params) == object(#"{"includeStake":true,"stakePools":[{"id":"\#(pool)"}]}"#))
        #expect(try decode(QueryLedgerStateStakePools.Params.self, params.toJSONString() ?? "").stakePools?.count == 1)
    }

    private func stakePools(_ entry: String) throws -> QueryLedgerStateStakePools.Response {
        try decode(QueryLedgerStateStakePools.Response.self,
            #"{"jsonrpc":"2.0","method":"queryLedgerState/stakePools","result":{"\#(pool)":\#(entry)}}"#)
    }

    @Test("A pool that has just retired comes without parameters")
    func retiredPool() throws {
        let response = try stakePools(#"{"id":"\#(pool)","stake":{"ada":{"lovelace":7}}}"#)
        #expect(response.result.isEmpty)
        #expect(response.retired[try StakePoolId(pool)]?.stake?.ada.lovelace == 7)
        #expect(try stakePools(#"{"id":"\#(pool)"}"#).retired.count == 1)
        #expect(try object(response) == object(
            #"{"jsonrpc":"2.0","method":"queryLedgerState/stakePools","result":{"\#(pool)":{"id":"\#(pool)","stake":{"ada":{"lovelace":7}}}}}"#))
    }

    @Test("A pool with only some of its parameters is an error")
    func brokenPool() {
        #expect(throws: DecodingError.self) { try stakePools(#"{"id":"\#(pool)","margin":"1/2"}"#) }
    }

    @Test("Projected rewards stay an object")
    func projectedRewards() throws {
        let json = #"{"1000000000":{"\#(pool)":{"ada":{"lovelace":228838}}}}"#
        #expect(try object(decode(ProjectedRewards.self, json)) == object(json))
    }

    @Test("The reference script limit is read under both of its names", arguments: [
        "maxReferenceScriptsSize", "maxReferenceScriptsSizePerTransaction",
    ])
    func referenceScripts(name: String) throws {
        let json = #"{"\#(name)":{"bytes":204800}}"#
        let parameters = try decode(ProposedProtocolParameters.self, json)
        #expect(parameters.maxReferenceScriptsSize?.bytes == 204800)
        #expect(parameters.maxReferenceScriptsSizePerBlock == nil)
        #expect(try object(parameters) == object(json))

        var reply = try #require(JSONSerialization.jsonObject(with: protocolParameters) as? [String: Any])
        var result = try #require(reply["result"] as? [String: Any])
        result["maxReferenceScriptsSize"] = nil
        result[name] = ["bytes": 204800]
        reply["result"] = result
        let current = try JSONDecoder().decode(
            QueryLedgerStateProtocolParameters.Response.self, from: JSONSerialization.data(withJSONObject: reply))
        #expect(current.result.maxReferenceScriptsSize?.bytes == 204800)
    }

    @Test("The predefined DReps list their delegators", arguments: ["abstain", "noConfidence"])
    func delegators(type: String) throws {
        let credential = String(repeating: "ab", count: 28)
        let json = #"{"type":"\#(type)","stake":{"ada":{"lovelace":1}},"delegators":[{"from":"script","credential":"\#(credential)"}]}"#
        #expect(try object(decode(DelegateRepresentativeSummary.self, json)) == object(json))
        let old = #"{"type":"\#(type)","stake":{"ada":{"lovelace":1}}}"#
        #expect(try object(decode(DelegateRepresentativeSummary.self, old)) == object(old))
    }

    @Test("Byron parameters and votes are read")
    func byron() throws {
        let parameters = """
        {"scriptVersion": 0, "slotDuration": 20000, "maxBlockBodySize": {"bytes": 2000000}, "maxBlockHeaderSize": {"bytes": 2000000}, "maxTransactionSize": {"bytes": 4096}, "maxUpdateProposalSize": {"bytes": 700}, "multiPartyComputationThreshold": "1/50", "heavyDelegationThreshold": "3/10000", "updateVoteThreshold": "1/1000", "updateProposalThreshold": "1/10", "updateProposalTimeToLive": 10000, "unlockStakeEpoch": 18446744073709551615, "softForkInitThreshold": "9/10", "softForkMinThreshold": "3/5", "softForkDecrementThreshold": "1/20", "minFeeConstant": {"ada": {"lovelace": 155381}}, "minFeeCoefficient": 44}
        """
        #expect(try object(decode(ByronProtocolParameters.self, parameters)) == object(parameters))
        let key = String(repeating: "ab", count: 64), id = String(repeating: "cd", count: 32)
        let vote = #"{"voter":{"verificationKey":"\#(key)"},"proposal":{"id":"\#(id)"}}"#
        #expect(try object(decode(BootstrapVote.self, vote)) == object(vote))
    }

    @Test("Votes before Conway are read, with and without the origin of the genesis delegate")
    func genesisDelegateVotes() throws {
        let id = String(repeating: "ab", count: 28)
        for origin in ["", #","from":"verificationKey""#] {
            let vote = #"{"issuer":{"role":"genesisDelegate","id":"\#(id)"\#(origin)},"vote":"yes"}"#
            #expect(try object(decode(GovernanceVote.self, vote)) == object(vote))
        }
    }

    @Test("A transaction that leaves nothing over has no outputs")
    func transactionWithoutOutputs() throws {
        let id = String(repeating: "ab", count: 32)
        let transaction = try decode(
            Transaction.self,
            #"{"id":"\#(id)","spends":"inputs","inputs":[{"transaction":{"id":"\#(id)"},"index":0}],"fee":{"ada":{"lovelace":200000}},"signatories":[]}"#)
        #expect(transaction.outputs.isEmpty)
        #expect(transaction.fee?.ada.lovelace == 200_000)
        #expect(transaction.certificates == nil)
    }
}
