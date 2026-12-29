import Foundation
import Logging


/// Query current delegation settings and rewards of some given reward accounts.
public struct QueryLedgerStateRewardAccountSummaries {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/rewardAccountSummaries"
    private static let jsonrpc: String = JSONRPCVersion
    
    public init(client: OgmiosClient) {
        self.client = client
    }
    
    // MARK: - Request
    public struct Request: JSONRPCRequest {
        public let jsonrpc: String
        public let method: String
        public let params: Params?
        public let id: JSONRPCId?
        
        init(id: JSONRPCId? = nil, params: Params) {
            self.id = id
            self.method = QueryLedgerStateRewardAccountSummaries.method
            self.jsonrpc = QueryLedgerStateRewardAccountSummaries.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable, Sendable {
        public let scripts: [AnyStakeCredential]?
        public let keys: [AnyStakeCredential]?
        
        public init(scripts: [AnyStakeCredential]? = nil, keys: [AnyStakeCredential]? = nil) {
            self.scripts = scripts
            self.keys = keys
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: [RewardAccountSummary]
        public let id: JSONRPCId?
        
        init(result: [RewardAccountSummary], id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateRewardAccountSummaries.method
            self.jsonrpc = QueryLedgerStateRewardAccountSummaries.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params) async throws -> [RewardAccountSummary] {
        let response = try await self.execute(id: id, params: params)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil, params: Params) async throws -> Response {
        let data = try await self.send(id: id, params: params)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(id: JSONRPCId? = nil, params: Params) async throws -> Data {
        let request = Request(id: id, params: params)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: QueryLedgerStateRewardAccountSummaries.method, from: data)
    }
}
