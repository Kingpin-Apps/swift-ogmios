import Foundation
import Logging


/// Query the list of all stake pools currently registered and active, optionally filtered by ids.
public struct QueryLedgerStateStakePools {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/stakePools"
    private static let jsonrpc: String = JSONRPCVersion
    
    public init(client: OgmiosClient) {
        self.client = client
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable, Sendable {
        /// When provided and set to 'true', the result will also include the voting stake associated to each pool.
        public let includeStake: Bool?
        
        /// Optional array of stake pool IDs to filter the results
        public let stakePools: [StakePoolId]?
        
        public init(includeStake: Bool? = nil, stakePools: [StakePoolId]? = nil) {
            self.includeStake = includeStake
            self.stakePools = stakePools
        }
        
        private enum CodingKeys: String, CodingKey {
            case includeStake, stakePools
        }
        
        /// Ogmios takes each pool as an object with an `id`.
        private struct PoolReference: Codable {
            let id: StakePoolId
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            includeStake = try container.decodeIfPresent(Bool.self, forKey: .includeStake)
            stakePools = try container.decodeIfPresent([PoolReference].self, forKey: .stakePools)?.map(\.id)
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(includeStake, forKey: .includeStake)
            try container.encodeIfPresent(stakePools?.map(PoolReference.init(id:)), forKey: .stakePools)
        }
    }
    
    // MARK: - RetiredStakePool
    /// A pool that has just retired, but whose stake still counts for the votes of this epoch.
    public struct RetiredStakePool: JSONSerializable, Sendable {
        public let id: StakePoolId
        
        /// Only when the request asked for the stake.
        public let stake: ValueAdaOnly?
        
        public init(id: StakePoolId, stake: ValueAdaOnly? = nil) {
            self.id = id
            self.stake = stake
        }
    }
    
    // MARK: - Request
    public struct Request: JSONRPCRequest {
        public let jsonrpc: String
        public let method: String
        public let params: Params?
        public let id: JSONRPCId?
        
        init(params: Params? = nil, id: JSONRPCId? = nil) {
            self.id = id
            self.method = QueryLedgerStateStakePools.method
            self.jsonrpc = QueryLedgerStateStakePools.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        /// The registered pools.
        public let result: [StakePoolId: StakePool]
        
        /// Pools that Ogmios 6.14 and later list without their parameters, because they have
        /// just retired.
        public let retired: [StakePoolId: RetiredStakePool]
        public let id: JSONRPCId?
        
        init(result: [StakePoolId: StakePool], retired: [StakePoolId: RetiredStakePool] = [:], id: JSONRPCId? = nil) {
            self.result = result
            self.retired = retired
            self.id = id
            self.method = QueryLedgerStateStakePools.method
            self.jsonrpc = QueryLedgerStateStakePools.jsonrpc
        }
        
        // Custom decoding to handle the dictionary keys properly
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            jsonrpc = try container.decode(String.self, forKey: .jsonrpc)
            method = try container.decode(String.self, forKey: .method)
            id = try container.decodeIfPresent(JSONRPCId.self, forKey: .id)
            
            // Decode result from string keys to StakePoolId keys
            var result: [StakePoolId: StakePool] = [:]
            var retired: [StakePoolId: RetiredStakePool] = [:]
            for (key, entry) in try container.decode([String: Entry].self, forKey: .result) {
                switch entry {
                case .registered(let pool): result[try StakePoolId(key)] = pool
                case .retired(let pool): retired[try StakePoolId(key)] = pool
                }
            }
            self.result = result
            self.retired = retired
        }
        
        // Custom encoding to handle the dictionary keys properly
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            try container.encode(jsonrpc, forKey: .jsonrpc)
            try container.encode(method, forKey: .method)
            try container.encodeIfPresent(id, forKey: .id)
            
            // Encode result with string keys
            var entries: [String: Entry] = [:]
            for (key, pool) in retired { entries[key.value] = .retired(pool) }
            for (key, pool) in result { entries[key.value] = .registered(pool) }
            try container.encode(entries, forKey: .result)
        }
        
        private enum Entry: Codable {
            case registered(StakePool)
            case retired(RetiredStakePool)
            
            private enum Keys: String, CodingKey, CaseIterable {
                case vrfVerificationKeyHash, owners, cost, margin, pledge, rewardAccount, relays
            }
            
            init(from decoder: Decoder) throws {
                // Only a pool without any of its parameters is a retired one; with some of
                // them missing the reply is wrong, and the error should say so.
                let keys = try decoder.container(keyedBy: Keys.self)
                if Keys.allCases.contains(where: keys.contains) {
                    self = .registered(try StakePool(from: decoder))
                } else {
                    self = .retired(try RetiredStakePool(from: decoder))
                }
            }
            
            func encode(to encoder: Encoder) throws {
                switch self {
                case .registered(let pool): try pool.encode(to: encoder)
                case .retired(let pool): try pool.encode(to: encoder)
                }
            }
        }
        
        private enum CodingKeys: String, CodingKey {
            case jsonrpc
            case method
            case result
            case id
        }
    }
    
    // MARK: - Public Methods
    /// The registered pools. Use ``execute(id:params:)`` for the ones that have just retired too.
    public func result(id: JSONRPCId? = nil, params: Params? = nil) async throws -> [StakePoolId: StakePool] {
        let response = try await self.execute(id: id, params: params)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Response {
        let data = try await self.send(params: params, id: id)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(params: Params? = nil, id: JSONRPCId? = nil) async throws -> Data {
        let request = Request(params: params, id: id)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: QueryLedgerStateStakePools.method, from: data)
    }
}
