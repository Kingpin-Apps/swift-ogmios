import Foundation
import Logging


/// Get the state of the constitutional committee (only available from Conway onwards).
public struct QueryLedgerStateConstitutionalCommittee {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/constitutionalCommittee"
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
            self.method = QueryLedgerStateConstitutionalCommittee.method
            self.jsonrpc = QueryLedgerStateConstitutionalCommittee.jsonrpc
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
            self.method = QueryLedgerStateConstitutionalCommittee.method
            self.jsonrpc = QueryLedgerStateConstitutionalCommittee.jsonrpc
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            jsonrpc = try container.decode(String.self, forKey: .jsonrpc)
            method = try container.decode(String.self, forKey: .method)
            // The schema allows null for a ledger without a committee.
            result = try container.decodeNil(forKey: .result)
                ? Result(members: []) : container.decode(Result.self, forKey: .result)
            id = try container.decodeIfPresent(JSONRPCId.self, forKey: .id)
        }
    }
    
    /// The committee. No members and no quorum when the ledger has no committee.
    public struct Result: JSONSerializable {
        public let members: [ConstitutionalCommitteeMember]
        public let quorum: Ratio?
        
        init(members: [ConstitutionalCommitteeMember], quorum: Ratio? = nil) {
            self.members = members
            self.quorum = quorum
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
        try client.decodeReply(Response.self, to: QueryLedgerStateConstitutionalCommittee.method, from: data)
    }
}


