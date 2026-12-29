import Foundation

// MARK: - Address
/// A Cardano address (either legacy format or new format)
public struct Address: Codable, Sendable, Equatable, Hashable {
    public let value: String
    
    public init(_ value: String) {
        self.value = value
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.value = try container.decode(String.self)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

// MARK: - Value
/// A multi-asset value (Ada and native tokens) held by a transaction output.
///
/// Output quantities are never negative, so both the Lovelace amount and every
/// token quantity are `UInt64` and decode exactly over `0...UInt64.max`.
/// Signed multi-asset amounts (minting, ledger deltas) use ``Assets`` or
/// ``SignedValue`` instead.
public struct Value: Codable, Sendable, Equatable, Hashable {
    public let ada: Ada
    public let assets: [String: [String: UInt64]]?
    
    public init(ada: Ada, assets: [String: [String: UInt64]]? = nil) {
        self.ada = ada
        self.assets = assets
    }
    
    public init(from decoder: Decoder) throws {
        let (ada, assets) = try decodeMultiAsset(Ada.self, UInt64.self, from: decoder)
        self.ada = ada
        self.assets = assets
    }
    
    public func encode(to encoder: Encoder) throws {
        try encodeMultiAsset(ada: ada, assets: assets, to: encoder)
    }
}

/// A multi-asset value whose amounts may be negative.
///
/// Used where the ledger reports a balance or difference rather than an
/// output's holdings (e.g. minted vs expected value in a submission failure).
/// Lovelace is a signed `Int64` and token quantities are ``AssetQuantity``.
public struct SignedValue: Codable, Sendable, Equatable, Hashable {
    public let ada: AdaDelta
    public let assets: Assets?
    
    public init(ada: AdaDelta, assets: Assets? = nil) {
        self.ada = ada
        self.assets = assets
    }
    
    public init(from decoder: Decoder) throws {
        let (ada, assets) = try decodeMultiAsset(AdaDelta.self, AssetQuantity.self, from: decoder)
        self.ada = ada
        self.assets = assets
    }
    
    public func encode(to encoder: Encoder) throws {
        try encodeMultiAsset(ada: ada, assets: assets, to: encoder)
    }
}

/// A dynamic key for the `ada` + policy-id shaped value objects.
private struct MultiAssetKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    
    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }
    
    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
    
    static let ada = MultiAssetKey(stringValue: "ada")!
}

private func decodeMultiAsset<A: Decodable, Q: Decodable>(
    _: A.Type,
    _: Q.Type,
    from decoder: Decoder
) throws -> (A, [String: [String: Q]]?) {
    let container = try decoder.container(keyedBy: MultiAssetKey.self)
    let ada = try container.decode(A.self, forKey: .ada)
    
    // Every other key is a policy id mapping asset names to quantities.
    var assets: [String: [String: Q]] = [:]
    for key in container.allKeys where key.stringValue != "ada" {
        assets[key.stringValue] = try container.decode([String: Q].self, forKey: key)
    }
    return (ada, assets.isEmpty ? nil : assets)
}

private func encodeMultiAsset<A: Encodable, Q: Encodable>(
    ada: A,
    assets: [String: [String: Q]]?,
    to encoder: Encoder
) throws {
    var container = encoder.container(keyedBy: MultiAssetKey.self)
    try container.encode(ada, forKey: .ada)
    
    // Encode assets as additional properties
    if let assets = assets {
        for (policyId, assetMap) in assets {
            if let key = MultiAssetKey(stringValue: policyId) {
                try container.encode(assetMap, forKey: key)
            }
        }
    }
}

// MARK: - Script
/// A script (native or Plutus)
public enum Script: Codable, Sendable, Equatable, Hashable {
    case native(NativeScript)
    case plutus(PlutusScript)
    
    public struct NativeScript: Codable, Sendable, Equatable, Hashable {
        public let language: String
        /// The clauses of the script as JSON text, for example
        /// `{"clause":"signature","from":"3c07…"}`.
        ///
        /// Kept as text because anybody can put a script on chain that is nested too deeply
        /// to decode. Check the depth before reading it with a recursive decoder.
        public let json: String
        public let cbor: String?
        
        public init(language: String = "native", json: String, cbor: String? = nil) {
            self.language = language
            self.json = json
            self.cbor = cbor
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            language = try container.decode(String.self, forKey: .language)
            // Text is accepted too, from callers that prepare the reply themselves.
            if let text = try? container.decode(String.self, forKey: .json) {
                json = text
            } else {
                json = try JSONText.decode(from: container.superDecoder(forKey: .json))
            }
            cbor = try container.decodeIfPresent(String.self, forKey: .cbor)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(language, forKey: .language)
            try JSONText.encode(json, to: container.superEncoder(forKey: .json))
            try container.encodeIfPresent(cbor, forKey: .cbor)
        }

        private enum CodingKeys: String, CodingKey {
            case language, json, cbor
        }
    }
    
    public struct PlutusScript: Codable, Sendable, Equatable, Hashable {
        public let language: String
        public let cbor: String
        
        public init(language: String, cbor: String) {
            self.language = language
            self.cbor = cbor
        }
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let language = try container.decode(String.self, forKey: .language)
        
        if language == "native" {
            let script = try NativeScript(from: decoder)
            self = .native(script)
        } else {
            let script = try PlutusScript(from: decoder)
            self = .plutus(script)
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .native(let script):
            try script.encode(to: encoder)
        case .plutus(let script):
            try script.encode(to: encoder)
        }
    }
    
    private enum CodingKeys: String, CodingKey {
        case language
    }
}

// MARK: - TransactionOutputReference
/// Reference to a transaction output
public struct TransactionOutputReference: Codable, Sendable, Equatable, Hashable {
    public let transaction: TransactionReference
    public let index: UInt64
    
    public init(transaction: TransactionReference, index: UInt64) {
        self.transaction = transaction
        self.index = index
    }
    
    public struct TransactionReference: Codable, Sendable, Equatable, Hashable {
        public let id: String
        
        public init(id: String) {
            self.id = id
        }
    }
}

// MARK: - TransactionOutput
/// A transaction output
public struct TransactionOutput: Codable, Sendable, Equatable, Hashable {
    public let address: Address
    public let value: Value
    public let datumHash: String?
    public let datum: String?
    public let script: Script?
    
    public init(
        address: Address,
        value: Value,
        datumHash: String? = nil,
        datum: String? = nil,
        script: Script? = nil
    ) {
        self.address = address
        self.value = value
        self.datumHash = datumHash
        self.datum = datum
        self.script = script
    }
}

// MARK: - Utxo
/// UTXO entry combining reference and output information
public struct UtxoEntry: Codable, Sendable, Equatable, Hashable {
    public let transaction: TransactionOutputReference.TransactionReference
    public let index: UInt32
    public let address: Address
    public let value: Value
    public let datumHash: String?
    public let datum: String?
    public let script: Script?
    
    public init(
        transaction: TransactionOutputReference.TransactionReference,
        index: UInt32,
        address: Address,
        value: Value,
        datumHash: String? = nil,
        datum: String? = nil,
        script: Script? = nil
    ) {
        self.transaction = transaction
        self.index = index
        self.address = address
        self.value = value
        self.datumHash = datumHash
        self.datum = datum
        self.script = script
    }
}

// MARK: - Utxo Array
/// Array of UTXO entries
public typealias Utxo = [UtxoEntry]
public typealias PolicyId = DigestBlake2b224

public enum ScriptPurpose: JSONSerializable {
    case spend(Spend)
    case mint(Mint)
    case publish(Publish)
    case withdraw(Withdraw)
    case propose(Propose)
    case vote(Vote)

    private enum CodingKeys: String, CodingKey {
        case purpose
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(RedeemerPurpose.self, forKey: .purpose) {
        case .spend: self = .spend(try .init(from: decoder))
        case .mint: self = .mint(try .init(from: decoder))
        case .publish: self = .publish(try .init(from: decoder))
        case .withdraw: self = .withdraw(try .init(from: decoder))
        case .propose: self = .propose(try .init(from: decoder))
        case .vote: self = .vote(try .init(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .spend(let purpose): try purpose.encode(to: encoder)
        case .mint(let purpose): try purpose.encode(to: encoder)
        case .publish(let purpose): try purpose.encode(to: encoder)
        case .withdraw(let purpose): try purpose.encode(to: encoder)
        case .propose(let purpose): try purpose.encode(to: encoder)
        case .vote(let purpose): try purpose.encode(to: encoder)
        }
    }
    
    public struct Spend: JSONSerializable {
        public let purpose: String
        public let outputReference: TransactionOutputReference
        
        public init(outputReference: TransactionOutputReference, purpose: String = "spend") {
            self.outputReference = outputReference
            self.purpose = purpose
        }
    }
    
    public struct Mint: JSONSerializable {
        public let purpose: String
        public let policy: PolicyId
        
        public init(policy: PolicyId, purpose: String = "mint") {
            self.policy = policy
            self.purpose = purpose
        }
    }
    
    public struct Publish: JSONSerializable {
        public let purpose: String
        public let certificate: Certificate
        
        public init(certificate: Certificate, purpose: String = "publish") {
            self.certificate = certificate
            self.purpose = purpose
        }
    }
    
    public struct Propose: JSONSerializable {
        public let purpose: String
        public let proposal: GovernanceProposal
        
        public init(proposal: GovernanceProposal, purpose: String = "propose") {
            self.proposal = proposal
            self.purpose = purpose
        }
    }
    
    public struct Vote: JSONSerializable {
        public let purpose: String
        public let issuer: GovernanceVoter
        
        public init(issuer: GovernanceVoter, purpose: String = "vote") {
            self.issuer = issuer
            self.purpose = purpose
        }
    }
    
    public struct Withdraw: JSONSerializable {
        public let purpose: String
        public let rewardAccount: RewardAccount
        
        public init(rewardAccount: RewardAccount, purpose: String = "withdraw") {
            self.rewardAccount = rewardAccount
            self.purpose = purpose
        }
    }
}

public enum Language: String, JSONSerializable {
    case plutusV1 = "plutus:v1"
    case plutusV2 = "plutus:v2"
    case plutusV3 = "plutus:v3"
}

public struct ValidityInterval: JSONSerializable {
    public let invalidBefore: Slot?
    public let invalidAfter: Slot?
}

public struct RedeemerPointer: JSONSerializable {
    public let purpose: RedeemerPurpose
    public let index: UInt64
}

public enum RedeemerPurpose: String, JSONSerializable {
    case spend
    case mint
    case publish
    case withdraw
    case vote
    case propose
}
