import Foundation
import Logging


/// Query the current distribution of the stake across all known stake pools, relative to the TOTAL stake in the network.
public struct QueryLedgerStateLiveStakeDistribution {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/liveStakeDistribution"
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
            self.method = QueryLedgerStateLiveStakeDistribution.method
            self.jsonrpc = QueryLedgerStateLiveStakeDistribution.jsonrpc
            self.params = nil
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: LiveStakeDistribution
        public let id: JSONRPCId?
        
        init(result: LiveStakeDistribution, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateLiveStakeDistribution.method
            self.jsonrpc = QueryLedgerStateLiveStakeDistribution.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil) async throws -> LiveStakeDistribution {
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
        try client.decodeReply(Response.self, to: QueryLedgerStateLiveStakeDistribution.method, from: data)
    }
}


