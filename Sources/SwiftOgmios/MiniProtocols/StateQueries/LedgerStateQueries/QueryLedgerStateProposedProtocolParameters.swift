import Foundation

/// Query the last update proposal w.r.t. protocol parameters, if any.
public struct QueryLedgerStateProposedProtocolParameters {
    private let client: OgmiosClient
    private static let method: String = "queryLedgerState/proposedProtocolParameters"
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
            self.method = QueryLedgerStateProposedProtocolParameters.method
            self.jsonrpc = QueryLedgerStateProposedProtocolParameters.jsonrpc
            self.params = nil
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: [ProposedProtocolParameters]
        public let id: JSONRPCId?
        
        init(result: [ProposedProtocolParameters], id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateProposedProtocolParameters.method
            self.jsonrpc = QueryLedgerStateProposedProtocolParameters.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil) async throws -> [ProposedProtocolParameters] {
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
        try client.decodeReply(Response.self, to: QueryLedgerStateProposedProtocolParameters.method, from: data)
    }
}
