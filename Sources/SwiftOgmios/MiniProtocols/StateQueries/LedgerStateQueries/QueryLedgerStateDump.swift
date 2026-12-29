import Foundation
import Logging


/// Get a dump of the entire Cardano ledger state (CBOR) corresponding to the 'NewEpochState'.
/// Takes some time.
public struct QueryLedgerStateDump {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/dump"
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
            self.method = QueryLedgerStateDump.method
            self.jsonrpc = QueryLedgerStateDump.jsonrpc
            self.params = params
        }
    }
    
    public struct Params: JSONSerializable, Sendable {
        /// A filepath to dump the ledger state to disk, relative to the server's location.
        public let to: String
        
        public init(to: String) {
            self.to = to
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: Never?
        public let id: JSONRPCId?
        
        init(result: Never? = nil, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateDump.method
            self.jsonrpc = QueryLedgerStateDump.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Never? {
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
        try client.decodeReply(Response.self, to: QueryLedgerStateDump.method, from: data)
    }
}


