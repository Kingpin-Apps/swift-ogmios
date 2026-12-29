import Foundation
import Logging


/// Release a previously acquired mempool snapshot
public struct ReleaseMempool {
    private let client: OgmiosClient
    
    private static let method: String = "releaseMempool"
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
        
        public init(id: JSONRPCId? = nil) {
            self.id = id
            self.method = ReleaseMempool.method
            self.jsonrpc = ReleaseMempool.jsonrpc
            self.params = nil
        }
    }
    
    // MARK: - Response
    /// Response to a 'ReleaseMempool' request.
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: Result
        public let id: JSONRPCId?
        
        public init(result: Result, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = ReleaseMempool.method
            self.jsonrpc = ReleaseMempool.jsonrpc
        }
    }
    
    // MARK: - Result
    public struct Result: JSONSerializable {
        public let released: String
        
        public init(released: String = "mempool") {
            self.released = released
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil) async throws -> Result {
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
        try client.decodeReply(Response.self, to: ReleaseMempool.method, from: data)
    }
}
