import Foundation
import Logging


/// Ask whether a given transaction is present in the acquired mempool snapshot.
public struct HasTransaction {
    private let client: OgmiosClient
    
    private static let method: String = "hasTransaction"
    private static let jsonrpc: String = JSONRPCVersion
    
    public init(client: OgmiosClient) {
        self.client = client
    }
    
    // MARK: - Request
    public struct Request: JSONRPCRequest {
        public let jsonrpc: String
        public let method: String
        public let params: TransactionIdWrapper
        public let id: JSONRPCId?
        
        public init(id: JSONRPCId? = nil, params: TransactionIdWrapper) {
            self.id = id
            self.method = HasTransaction.method
            self.jsonrpc = HasTransaction.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Response
    /// Response to a 'HasTransaction' request.
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: Bool
        public let id: JSONRPCId?
        
        public init(result: Bool, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = HasTransaction.method
            self.jsonrpc = HasTransaction.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: TransactionIdWrapper) async throws -> Bool {
        let response = try await self.execute(id: id, params: params)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil, params: TransactionIdWrapper) async throws -> Response {
        let data = try await self.send(id: id, params: params)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(id: JSONRPCId? = nil, params: TransactionIdWrapper) async throws -> Data {
        let request = Request(id: id, params: params)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: HasTransaction.method, from: data)
    }
}
