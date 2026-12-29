import Foundation
import Logging


/// Query currently registered delegate representatives, their stake (i.e. voting powers) and metadata about them.
/// Note that 'params' is optional and can be used to filter out delegates. When omitted, ALL delegates are returned.
/// Pre-defined options (always abstain and always no confidence) are ALWAYS returned.
public struct QueryLedgerStateDelegateRepresentatives {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/delegateRepresentatives"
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
        
        init(id: JSONRPCId? = nil, params: Params? = nil) {
            self.id = id
            self.method = QueryLedgerStateDelegateRepresentatives.method
            self.jsonrpc = QueryLedgerStateDelegateRepresentatives.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable {
        public let scripts: [AnyDelegateRepresentativeCredential]
        public let keys: [AnyDelegateRepresentativeCredential]
        
        public init(scripts: [AnyDelegateRepresentativeCredential] = [], keys: [AnyDelegateRepresentativeCredential] = []) {
            self.scripts = scripts
            self.keys = keys
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: [DelegateRepresentativeSummary]
        public let id: JSONRPCId?
        
        init(result: [DelegateRepresentativeSummary], id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateDelegateRepresentatives.method
            self.jsonrpc = QueryLedgerStateDelegateRepresentatives.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params? = nil) async throws -> [DelegateRepresentativeSummary] {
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
        try client.decodeReply(Response.self, to: QueryLedgerStateDelegateRepresentatives.method, from: data)
    }
}


