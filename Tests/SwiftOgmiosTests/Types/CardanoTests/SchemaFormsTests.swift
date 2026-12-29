import Foundation
import Testing
@testable import SwiftOgmios

private let hash28 = String(repeating: "ab", count: 28)
private let hash32 = String(repeating: "cd", count: 32)
private let pool = "pool1qqqqqdk4zhsjuxxd8jyvwncf5eucfskz0xjjjj64fdmlgj735lr9"
private let anchor = #"{"url":"https://a.example","hash":"\#(hash32)"}"#
private let ada = #"{"ada":{"lovelace":500}}"#

/// Decodes the way every reply is decoded.
private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: JSONText.markingFreeFormValues(in: Data(json.utf8)))
}

/// Decodes `json`, encodes the value and compares the two as JSON. Members that are `null` are ignored.
private func roundTrip<T: Codable>(_ type: T.Type, _ json: String) throws {
    func object(_ data: Data) throws -> NSObject {
        func strip(_ value: Any) -> Any {
            if let value = value as? [String: Any] { return value.filter { !($0.value is NSNull) }.mapValues(strip) }
            if let value = value as? [Any] { return value.map(strip) }
            return value
        }
        return strip(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as! NSObject
    }
    let encoded = try JSONEncoder().encode(try decode(type, json))
    #expect(try object(encoded) == object(Data(json.utf8)), "\(String(decoding: encoded, as: UTF8.self))")
}

@Suite("Values in the forms of the Ogmios schema")
struct SchemaFormsTests {
    @Test("Every kind of certificate", arguments: [
        #"{"type":"stakeDelegation","credential":"\#(hash28)","from":"verificationKey","stakePool":{"id":"\#(pool)"}}"#,
        #"{"type":"stakeDelegation","credential":"\#(hash28)","from":"script","delegateRepresentative":{"type":"abstain"}}"#,
        #"{"type":"stakeDelegation","credential":"\#(hash28)","from":"script","stakePool":{"id":"\#(pool)"},"delegateRepresentative":{"type":"registered","id":"\#(hash28)","from":"script"}}"#,
        #"{"type":"stakeCredentialRegistration","credential":"\#(hash28)","from":"script","deposit":\#(ada)}"#,
        #"{"type":"stakeCredentialRegistration","credential":"\#(hash28)","from":"script"}"#,
        #"{"type":"stakeCredentialDeregistration","credential":"\#(hash28)","from":"script","deposit":\#(ada)}"#,
        #"{"type":"stakePoolRetirement","stakePool":{"id":"\#(pool)","retirementEpoch":7}}"#,
        #"{"type":"genesisDelegation","delegate":{"id":"\#(hash28)","vrfVerificationKeyHash":"\#(hash32)"},"issuer":{"id":"\#(hash28)"}}"#,
        #"{"type":"constitutionalCommitteeDelegation","member":{"id":"\#(hash28)","from":"script"},"delegate":{"status":"authorized","id":"\#(hash28)","from":"script"}}"#,
        #"{"type":"constitutionalCommitteeRetirement","member":{"id":"\#(hash28)","from":"script"},"metadata":\#(anchor)}"#,
        #"{"type":"constitutionalCommitteeRetirement","member":{"id":"\#(hash28)","from":"script"}}"#,
        #"{"type":"delegateRepresentativeRegistration","delegateRepresentative":{"type":"registered","id":"\#(hash28)","from":"script"},"deposit":\#(ada),"metadata":\#(anchor)}"#,
        #"{"type":"delegateRepresentativeUpdate","delegateRepresentative":{"type":"registered","id":"\#(hash28)","from":"script"},"metadata":null}"#,
        #"{"type":"delegateRepresentativeRetirement","delegateRepresentative":{"type":"registered","id":"\#(hash28)","from":"script"},"deposit":\#(ada)}"#,
    ])
    func certificates(json: String) throws { try roundTrip(Certificate.self, json) }

    @Test func poolRegistration() throws {
        let json = #"""
        {"type":"stakePoolRegistration","stakePool":{"id":"\#(pool)","vrfVerificationKeyHash":"\#(hash32)",
         "pledge":\#(ada),"cost":\#(ada),"margin":"1/100","owners":["\#(hash28)"],
         "rewardAccount":"stake1u9pjzjh2fkyj4upswekn9xdhu2kgx7h8jlvqlz0g2qxhsjsu0kpx5",
         "relays":[{"type":"ipAddress","ipv4":"1.2.3.4","port":3001},{"type":"hostname","hostname":"r.example"}]}}
        """#
        guard case .stakePoolRegistration = try decode(Certificate.self, json) else {
            Issue.record("another kind")
            return
        }
    }

    @Test func unknownCertificateIsAnError() {
        #expect(throws: (any Error).self) { try decode(Certificate.self, #"{"type":"somethingNew"}"#) }
    }

    @Test("Relays", arguments: [
        #"{"type":"ipAddress","ipv4":"1.2.3.4","ipv6":"::1","port":3001}"#,
        #"{"type":"hostname","hostname":"relay.example.com","port":3001}"#,
        #"{"type":"hostname","hostname":"relay.example.com"}"#,
    ])
    func relays(json: String) throws { try roundTrip(Relay.self, json) }

    @Test("The origin is a plain string, where it is sent and where it is read")
    func origin() throws {
        try roundTrip(PointOrOrigin.self, #""origin""#)
        try roundTrip(TipOrOrigin.self, #""origin""#)
        let request = FindIntersection.Request(params: .init(points: [.origin(.origin)]))
        #expect(String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains(#""points":["origin"]"#))
    }

    @Test func committeeMembers() throws {
        try roundTrip(ConstitutionalCommitteeDelegate.self, #"{"status":"resigned"}"#)
        try roundTrip(ConstitutionalCommitteeDelegate.self, #"{"status":"resigned","metadata":\#(anchor)}"#)
        for status in ["toBeEnacted", "toBeRemoved", "expiring", "adjustingMandate"] {
            #expect(throws: Never.self) {
                try decode([ConstitutionalCommitteeMemberChangeStatus].self, "[\"\(status)\"]")
            }
        }
    }

    @Test func noCommittee() throws {
        let response = try decode(
            QueryLedgerStateConstitutionalCommittee.Response.self,
            #"{"jsonrpc":"2.0","method":"queryLedgerState/constitutionalCommittee","result":null,"id":null}"#)
        #expect(response.result.members.isEmpty)
        #expect(response.result.quorum == nil)
    }

    @Test("Script purposes", arguments: [
        #"{"purpose":"spend","outputReference":{"transaction":{"id":"\#(hash32)"},"index":0}}"#,
        #"{"purpose":"mint","policy":"\#(hash28)"}"#,
        #"{"purpose":"publish","certificate":{"type":"stakePoolRetirement","stakePool":{"id":"\#(pool)","retirementEpoch":7}}}"#,
    ])
    func purposes(json: String) throws { try roundTrip(ScriptPurpose.self, json) }

    @Test func redeemers() throws {
        try roundTrip(
            Redeemer.self,
            #"{"redeemer":"d87980","executionUnits":{"memory":1,"cpu":2},"validator":{"purpose":"spend","index":0}}"#)
    }

    // MARK: Free-form values

    @Test("Metadata of every form", arguments: [
        "42", #""text""#, "[1,\"a\",{\"k\":2}]", #"{"msg":["hello \"you\"","a\\b"]}"#,
        "340282366920938463463374607431768211455", #""\u00e9\n""#,
    ])
    func metadata(json: String) throws {
        let label = try decode(MetadataLabel.self, #"{"json": \#(json) ,"cbor":"01"}"#)
        #expect(label.json == json)
        #expect(label.cbor == "01")
    }

    @Test func metadataIsWrittenBackAsAValue() throws {
        try roundTrip(MetadataLabel.self, #"{"json":{"msg":["hello",1]}}"#)
        try roundTrip(MetadataLabel.self, #"{"cbor":"01"}"#)
    }

    @Test func nativeScripts() throws {
        let json = #"{"language":"native","json":{"clause":"any","from":[{"clause":"signature","from":"\#(hash28)"},{"clause":"before","slot":7}]},"cbor":"8201"}"#
        try roundTrip(Script.self, json)
        guard case .native(let script) = try decode(Script.self, json) else {
            Issue.record("not native")
            return
        }
        #expect(script.json.hasPrefix(#"{"clause":"any","from":[{"#))
    }

    @Test("Script text prepared by the caller is accepted")
    func quotedNativeScript() throws {
        let text = #"{"clause":"before","slot":7}"#
        let quoted = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        guard case .native(let script) = try decode(Script.self, #"{"language":"native","json":\#(quoted)}"#) else {
            Issue.record("not native")
            return
        }
        #expect(script.json == text || script.json == quoted)
    }

    @Test("A value nested too deeply for a decoder does not stop the rest", arguments: [600, 100_000])
    func deepNesting(depth: Int) throws {
        let clauses = String(repeating: #"{"clause":"all","from":["#, count: depth)
            + #"{"clause":"before","slot":7}"# + String(repeating: "]}", count: depth)
        guard case .native(let script) = try decode(Script.self, #"{"language":"native","json":\#(clauses)}"#) else {
            Issue.record("not native")
            return
        }
        #expect(script.json == clauses)
        let list = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        let label = try decode(MetadataLabel.self, #"{"json":\#(list)}"#)
        #expect(label.json == list)
        // Too deep to be written as a value again, which must not crash.
        #expect(throws: Never.self) { try JSONEncoder().encode(label) }
    }

    @Test("Text that only looks like a json member is left alone")
    func lookalikes() throws {
        for json in [#"{"a":"\"json\":1"}"#, #"["json",1]"#, #"{"a":"json"}"#, #"{"json"#, #"{"json":"#, #"{"json":"open"#] {
            #expect(JSONText.markingFreeFormValues(in: Data(json.utf8)) == Data(json.utf8))
        }
    }
}
