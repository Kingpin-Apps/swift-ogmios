import Foundation
import Logging


/// Query details about pools performances indicators for the ongoing epoch.
public struct QueryLedgerStateStakePoolsPerformances {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/stakePoolsPerformances"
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
            self.method = QueryLedgerStateStakePoolsPerformances.method
            self.jsonrpc = QueryLedgerStateStakePoolsPerformances.jsonrpc
            self.params = nil
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: StakePoolsPerformances
        public let id: JSONRPCId?
        
        init(result: StakePoolsPerformances, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateStakePoolsPerformances.method
            self.jsonrpc = QueryLedgerStateStakePoolsPerformances.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil) async throws -> StakePoolsPerformances {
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
        try client.decodeReply(Response.self, to: QueryLedgerStateStakePoolsPerformances.method, from: data)
    }
}
