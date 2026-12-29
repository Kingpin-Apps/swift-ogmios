import Foundation

/// A block number, the i-th block to be minted is number i.
public typealias BlockHeight = UInt128

/// An epoch number or length.
public typealias Epoch = UInt64

/// An absolute slot number.
public typealias Slot = UInt128

/// A hash digest from an unspecified algorithm and length.
public typealias DigestAny = String

/// Number of slots from the tip of the ledger in which it is guaranteed that no hard fork can take place.
/// This should be (at least) the number of slots in which we are guaranteed to have k blocks.
public typealias SafeZone = UInt64

/// A Blake2b 32-byte hash digest of a transaction body
public typealias TransactionId = String

/// An EdDSA signature
public typealias Signature = String

/// An Ed25519-BIP32 chain-code for key deriviation
public typealias ChainCode = String

/// Extra attributes carried by Byron addresses (network magic and/or HD payload)
public typealias AddressAttributes = String

/// Assets as a nested object structure with policy IDs and asset names
public typealias Assets = [String: [String: AssetQuantity]]

/// A signed number of an asset, negative when burning (the ledger's mint quantity, `Int64`).
/// Output quantities are non-negative and use `UInt64` (see ``Value``).
public typealias AssetQuantity = Int64

/// Withdrawals as an object mapping stake addresses to Ada-only values
public typealias Withdrawals = [String: ValueAdaOnly]

/// Metadata associated with the transaction
public struct Metadata: Codable, Sendable, Equatable, Hashable {
    /// Hash of the metadata
    public let hash: DigestBlake2b256
    /// Labels mapping metadata keys to values
    public let labels: [String: MetadataLabel]
    
    public init(hash: DigestBlake2b256, labels: [String: MetadataLabel]) {
        self.hash = hash
        self.labels = labels
    }
}

/// A metadata label entry
public struct MetadataLabel: Codable, Sendable, Equatable, Hashable {
    /// CBOR-encoded metadata
    public let cbor: String?
    /// The metadatum as JSON text: `42`, `"text"` with its quotes, `{"msg":["hello"]}`.
    ///
    /// Kept as text because anybody can put metadata on chain that is nested too deeply to
    /// decode, and so that its integers stay exact.
    public let json: String?
    
    public init(cbor: String? = nil, json: String? = nil) {
        self.cbor = cbor
        self.json = json
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cbor = try container.decodeIfPresent(String.self, forKey: .cbor)
        json = container.contains(.json)
            ? try JSONText.decode(from: container.superDecoder(forKey: .json)) : nil
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(cbor, forKey: .cbor)
        if let json {
            try JSONText.encode(json, to: container.superEncoder(forKey: .json))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case cbor, json
    }
}

/// A datum (script data)
public typealias Datum = String

/// A redeemer for script validation
public struct Redeemer: Codable, Sendable, Equatable, Hashable {
    /// The redeemer pointer (validator reference)
    public let validator: RedeemerPointer
    /// The actual redeemer data
    public let datum: Datum
    /// Execution units budget (references the ExecutionUnits from ProposedProtocolParameters.swift)
    public let executionUnits: SwiftOgmios.ExecutionUnits?
    
    public init(validator: RedeemerPointer, datum: Datum, executionUnits: SwiftOgmios.ExecutionUnits? = nil) {
        self.validator = validator
        self.datum = datum
        self.executionUnits = executionUnits
    }

    private enum CodingKeys: String, CodingKey {
        case validator
        case datum = "redeemer"
        case executionUnits
    }
}

public enum CredentialOrigin : String, JSONSerializable {
    case verificationKey = "verificationKey"
    case script = "script"
}

/// Certificate types for transaction certificates
public enum Certificate: Codable, Sendable, Equatable, Hashable {
    case stakeDelegation(StakeDelegation)
    case stakeCredentialRegistration(StakeCredentialRegistration)
    case stakeCredentialDeregistration(StakeCredentialDeregistration)
    case stakePoolRegistration(StakePoolRegistration)
    case stakePoolRetirement(StakePoolRetirement)
    case genesisDelegation(GenesisDelegation)
    case constitutionalCommitteeDelegation(ConstitutionalCommitteeDelegation)
    case constitutionalCommitteeRetirement(ConstitutionalCommitteeRetirement)
    case delegateRepresentativeRegistration(DelegateRepresentativeRegistration)
    case delegateRepresentativeUpdate(DelegateRepresentativeUpdate)
    case delegateRepresentativeRetirement(DelegateRepresentativeRetirement)

    private enum CodingKeys: String, CodingKey {
        case type
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "stakeDelegation":
            self = .stakeDelegation(try .init(from: decoder))
        case "stakeCredentialRegistration":
            self = .stakeCredentialRegistration(try .init(from: decoder))
        case "stakeCredentialDeregistration":
            self = .stakeCredentialDeregistration(try .init(from: decoder))
        case "stakePoolRegistration":
            self = .stakePoolRegistration(try .init(from: decoder))
        case "stakePoolRetirement":
            self = .stakePoolRetirement(try .init(from: decoder))
        case "genesisDelegation":
            self = .genesisDelegation(try .init(from: decoder))
        case "constitutionalCommitteeDelegation":
            self = .constitutionalCommitteeDelegation(try .init(from: decoder))
        case "constitutionalCommitteeRetirement":
            self = .constitutionalCommitteeRetirement(try .init(from: decoder))
        case "delegateRepresentativeRegistration":
            self = .delegateRepresentativeRegistration(try .init(from: decoder))
        case "delegateRepresentativeUpdate":
            self = .delegateRepresentativeUpdate(try .init(from: decoder))
        case "delegateRepresentativeRetirement":
            self = .delegateRepresentativeRetirement(try .init(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown certificate type: \(type)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        let (type, body): (String, any Encodable) = switch self {
        case .stakeDelegation(let body): ("stakeDelegation", body)
        case .stakeCredentialRegistration(let body): ("stakeCredentialRegistration", body)
        case .stakeCredentialDeregistration(let body): ("stakeCredentialDeregistration", body)
        case .stakePoolRegistration(let body): ("stakePoolRegistration", body)
        case .stakePoolRetirement(let body): ("stakePoolRetirement", body)
        case .genesisDelegation(let body): ("genesisDelegation", body)
        case .constitutionalCommitteeDelegation(let body): ("constitutionalCommitteeDelegation", body)
        case .constitutionalCommitteeRetirement(let body): ("constitutionalCommitteeRetirement", body)
        case .delegateRepresentativeRegistration(let body): ("delegateRepresentativeRegistration", body)
        case .delegateRepresentativeUpdate(let body): ("delegateRepresentativeUpdate", body)
        case .delegateRepresentativeRetirement(let body): ("delegateRepresentativeRetirement", body)
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try body.encode(to: encoder)
    }
    
    public struct StakeDelegation: Codable, Sendable, Equatable, Hashable {
        public let credential: DigestBlake2b224
        public let from: CredentialOrigin
        public let stakePool: StakePoolRef?
        public let delegateRepresentative: DelegateRepresentative?
    }
    
    public struct StakeCredentialRegistration: Codable, Sendable, Equatable, Hashable {
        public let credential: DigestBlake2b224
        public let from: CredentialOrigin
        public let deposit: ValueAdaOnly?
    }
    
    public struct StakeCredentialDeregistration: Codable, Sendable, Equatable, Hashable {
        public let credential: DigestBlake2b224
        public let from: CredentialOrigin
        public let deposit: ValueAdaOnly?
    }
    
    public struct StakePoolRegistration: Codable, Sendable, Equatable, Hashable {
        public let stakePool: StakePool
    }
    
    public struct StakePoolRetirement: Codable, Sendable, Equatable, Hashable {
        public let stakePool: Retirement

        public struct Retirement: Codable, Sendable, Equatable, Hashable {
            public let id: StakePoolId
            public let retirementEpoch: Epoch
        }
    }
    
    public struct GenesisDelegation: Codable, Sendable, Equatable, Hashable {
        public let delegate: Delegate
        public let issuer: Issuer

        public struct Delegate: Codable, Sendable, Equatable, Hashable {
            public let id: DigestBlake2b224
            public let vrfVerificationKeyHash: DigestBlake2b256
        }

        public struct Issuer: Codable, Sendable, Equatable, Hashable {
            public let id: DigestBlake2b224
        }
    }
    
    public struct ConstitutionalCommitteeDelegation: Codable, Sendable, Equatable, Hashable {
        public let member: CommitteeMember
        public let delegate: ConstitutionalCommitteeDelegate
    }
    
    public struct ConstitutionalCommitteeRetirement: Codable, Sendable, Equatable, Hashable {
        public let member: CommitteeMember
        public let metadata: Anchor?
    }
    
    public struct DelegateRepresentativeRegistration: Codable, Sendable, Equatable, Hashable {
        public let delegateRepresentative: DelegateRepresentative
        public let deposit: ValueAdaOnly
        public let metadata: Anchor?
    }
    
    public struct DelegateRepresentativeUpdate: Codable, Sendable, Equatable, Hashable {
        public let delegateRepresentative: DelegateRepresentative
        public let metadata: Anchor?
    }
    
    public struct DelegateRepresentativeRetirement: Codable, Sendable, Equatable, Hashable {
        public let delegateRepresentative: DelegateRepresentative
        public let deposit: ValueAdaOnly
    }
    
    // Supporting types
    public struct StakePoolRef: Codable, Sendable, Equatable, Hashable {
        public let id: StakePoolId
    }
    
    public struct CommitteeMember: Codable, Sendable, Equatable, Hashable {
        public let id: DigestBlake2b224
        public let from: CredentialOrigin
    }
}

public struct Delegators: JSONSerializable {
    public let credential: DigestBlake2b224
    public let from: CredentialOrigin
}

public struct Members: JSONSerializable {
    public let id: DigestBlake2b224
    public let from: CredentialOrigin
}

/// A ratio of two integers, to express exact fractions.
public struct Ratio: StringCallable {
    public let value: String
    
    public init(_ value: String) throws {
        guard value.split(separator: "/").count == 2 else {
            throw OgmiosError.invalidFormat("Ratio must be in the format 'numerator/denominator'")
        }
                      
        self.value = value
    }
}

public struct UtcTime: StringCallable {
    public let value: Date
    
    public init(_ value: Date) throws {
        self.value = value
    }
    
    public init(from string: String) throws {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: string) else {
            throw OgmiosError.invalidFormat("UtcTime must be in ISO 8601 format")
        }
        self.value = date
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let dateString = try container.decode(String.self)
        try self.init(from: dateString)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(toString())
    }
    
    public var description: String {
        return toString()
    }
    
    private func toString() -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: value)
    }
}

public struct Mandate: JSONSerializable {
    public let epoch: Epoch
}

public struct NumberOfBytes: JSONSerializable {
    public let bytes: UInt64
}
