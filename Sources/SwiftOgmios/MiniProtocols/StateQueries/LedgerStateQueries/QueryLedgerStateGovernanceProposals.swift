import Foundation
import Logging


/// Query currently active governance proposals, optionally restricted to specific governance proposal references.
public struct QueryLedgerStateGovernanceProposals {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/governanceProposals"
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
            self.method = QueryLedgerStateGovernanceProposals.method
            self.jsonrpc = QueryLedgerStateGovernanceProposals.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable, Sendable {
        public let proposals: [GovernanceProposalReference]
        
        public init(proposals: [GovernanceProposalReference]) {
            self.proposals = proposals
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: [GovernanceProposalState]
        public let id: JSONRPCId?
        
        init(result: [GovernanceProposalState], id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateGovernanceProposals.method
            self.jsonrpc = QueryLedgerStateGovernanceProposals.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil) async throws -> [GovernanceProposalState] {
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
        try client.decodeReply(Response.self, to: QueryLedgerStateGovernanceProposals.method, from: data)
    }
}
