import Foundation
import Logging


/// Request the next transaction from an acquired mempools napshot.
public struct NextTransaction {
    private let client: OgmiosClient
    
    private static let method: String = "nextTransaction"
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
        
        public init(id: JSONRPCId? = nil, params: Params? = nil) {
            self.id = id
            self.method = NextTransaction.method
            self.jsonrpc = NextTransaction.jsonrpc
            // Ogmios refuses this request without `params`, although its schema calls them optional.
            self.params = params ?? Params(fields: nil)
        }
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable {
        /// `"all"` for whole transactions, `nil` for their ids only.
        public let fields: String?
        
        public init(fields: String? = "all") {
            self.fields = fields
        }
    }

    
    // MARK: - Response
    /// Response to a 'NextTransaction' request.
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: Result
        public let id: JSONRPCId?
        
        public init(result: Result, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = NextTransaction.method
            self.jsonrpc = NextTransaction.jsonrpc
        }
    }
    
    // MARK: - Result
    /// A transaction (or id) or an empty object if there's no more transactions.
    public struct Result: JSONSerializable {
        public let transaction: NextTransactionResult
        
        public init(transaction: NextTransactionResult) {
            self.transaction = transaction
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Result {
        let response = try await self.execute(id: id, params: params)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Response {
        let data = try await self.send(id: id, params: params)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Data {
        let request = Request(id: id, params: params)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: NextTransaction.method, from: data)
    }
}
