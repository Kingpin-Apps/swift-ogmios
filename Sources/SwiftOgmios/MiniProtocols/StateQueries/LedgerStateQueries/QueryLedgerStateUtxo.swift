import Foundation
import Logging


/// Query the current Utxo set, restricted to some output references or addresses.
public struct QueryLedgerStateUtxo {
    private let client: OgmiosClient
    
    private static let method: String = "queryLedgerState/utxo"
    private static let jsonrpc: String = JSONRPCVersion
    
    public init(client: OgmiosClient) {
        self.client = client
    }
    
    // MARK: - Params
    public enum Params: JSONSerializable, Sendable {
        case outputReferences([TransactionOutputReference])
        case addresses([Address])
        case wholeUtxo
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            if let outputReferences = try? container.decode([TransactionOutputReference].self, forKey: .outputReferences) {
                self = .outputReferences(outputReferences)
            } else if let addresses = try? container.decode([Address].self, forKey: .addresses) {
                self = .addresses(addresses)
            } else {
                self = .wholeUtxo
            }
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            switch self {
            case .outputReferences(let refs):
                try container.encode(refs, forKey: .outputReferences)
            case .addresses(let addrs):
                try container.encode(addrs, forKey: .addresses)
            case .wholeUtxo:
                break
            }
        }
        
        private enum CodingKeys: String, CodingKey {
            case outputReferences
            case addresses
        }
    }
    
    // MARK: - Request
    public struct Request: JSONRPCRequest {
        public let jsonrpc: String
        public let method: String
        public let params: Params?
        public let id: JSONRPCId?
        
        init(params: Params? = nil, id: JSONRPCId? = nil) {
            self.id = id
            self.method = QueryLedgerStateUtxo.method
            self.jsonrpc = QueryLedgerStateUtxo.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: Utxo
        public let id: JSONRPCId?
        
        init(result: Utxo, id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = QueryLedgerStateUtxo.method
            self.jsonrpc = QueryLedgerStateUtxo.jsonrpc
        }
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Utxo {
        let response = try await self.execute(id: id, params: params)
        return response.result
    }
    
    public func result(id: JSONRPCId? = nil, outputReferences: [TransactionOutputReference]) async throws -> Utxo {
        let response = try await self.execute(id: id, params: .outputReferences(outputReferences))
        return response.result
    }
    
    public func result(id: JSONRPCId? = nil, addresses: [Address]) async throws -> Utxo {
        let response = try await self.execute(id: id, params: .addresses(addresses))
        return response.result
    }
    
    public func result(id: JSONRPCId? = nil, wholeUtxo: Bool = true) async throws -> Utxo {
        let response = try await self.execute(id: id, params: .wholeUtxo)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil, params: Params? = nil) async throws -> Response {
        let data = try await self.send(params: params, id: id)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(params: Params? = nil, id: JSONRPCId? = nil) async throws -> Data {
        let request = Request(params: params, id: id)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: QueryLedgerStateUtxo.method, from: data)
    }
}
