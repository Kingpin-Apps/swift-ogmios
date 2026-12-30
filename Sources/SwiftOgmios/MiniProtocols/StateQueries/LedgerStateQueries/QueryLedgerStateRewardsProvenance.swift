import Foundation
import Logging


/// Query details about rewards calculation for the ongoing epoch. Needs Ogmios 6.13 or later.
public struct QueryLedgerStateRewardsProvenance {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/rewardsProvenance"
    private static let jsonrpc: String = JSONRPCVersion
    
    public init(client: OgmiosClient) {
        self.client = client
    }
    
    // MARK: - Request
    public struct Request: JSONRPCRequest {
        public let jsonrpc: String
        public let method: String
        public let params: Never?
        public let id: JSONRPCId?
        
        init(id: JSONRPCId? = nil) {
            self.id = id
            self.method = QueryLedgerStateRewardsProvenance.method
            self.jsonrpc = QueryLedgerStateRewardsProvenance.jsonrpc
            self.params = nil
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: RewardsProvenance
        public let id: JSONRPCId?
        
        init(result: RewardsProvenance, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateRewardsProvenance.method
            self.jsonrpc = QueryLedgerStateRewardsProvenance.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil) async throws -> RewardsProvenance {
        let response = try await self.execute(id: id)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil) async throws -> Response {
        let data = try await self.send(id: id)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(id: JSONRPCId? = nil) async throws -> Data {
        let request = Request(id: id)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: QueryLedgerStateRewardsProvenance.method, from: data)
    }
}
