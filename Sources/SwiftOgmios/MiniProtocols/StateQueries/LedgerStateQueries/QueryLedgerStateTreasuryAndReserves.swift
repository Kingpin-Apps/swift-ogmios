import Foundation

/// Query the Ada value of the treasury and reserves of the protocol.
public struct QueryLedgerStateTreasuryAndReserves {
    private let client: OgmiosClient
    private static let method: String = "queryLedgerState/treasuryAndReserves"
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
            self.method = QueryLedgerStateTreasuryAndReserves.method
            self.jsonrpc = QueryLedgerStateTreasuryAndReserves.jsonrpc
            self.params = nil
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: Result
        public let id: JSONRPCId?
        
        init(result: Result, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateTreasuryAndReserves.method
            self.jsonrpc = QueryLedgerStateTreasuryAndReserves.jsonrpc
        }
    }
    
    // MARK: - Result
    public struct Result: JSONSerializable, Sendable {
        public let treasury: ValueAdaOnly
        public let reserves: ValueAdaOnly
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
        try client.decodeReply(Response.self, to: QueryLedgerStateTreasuryAndReserves.method, from: data)
    }
}
