import Foundation
import Logging

/// Evaluate execution units of scripts in a well-formed transaction.
public struct EvaluateTransaction {
    private let client: OgmiosClient
    
    private static let method: String = "evaluateTransaction"
    private static let jsonrpc: String = JSONRPCVersion
    
    public init(client: OgmiosClient) {
        self.client = client
    }
    
    // MARK: - Request
    public struct Request: JSONRPCRequest {
        public let jsonrpc: String
        public let method: String
        public let params: Params
        public let id: JSONRPCId?
        
        init(id: JSONRPCId? = nil, params: Params) {
            self.id = id
            self.method = EvaluateTransaction.method
            self.jsonrpc = EvaluateTransaction.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable {
        public let transaction: TransactionCBOR
        public let additionalUtxo: Utxo?
        
        /// Creates a new Params for evaluating a transaction.
        /// - Parameters:
        ///   - transaction: The transaction to evaluate.
        ///   - additionalUtxo: Additional UTxOs to consider for evaluation (optional).
        public init(transaction: TransactionCBOR, additionalUtxo: Utxo? = nil) {
            self.transaction = transaction
            self.additionalUtxo = additionalUtxo
        }
    }
    
    // MARK: - Response
    public struct Response: JSONRPCResponse {
        public let jsonrpc: String
        public let method: String
        public let result: [Result]
        public let id: JSONRPCId?
        
        init(result: [Result], id: JSONRPCId? = nil) {
            self.result = result
            self.id = id
            self.method = EvaluateTransaction.method
            self.jsonrpc = EvaluateTransaction.jsonrpc
        }
    }
    
    // MARK: - Result
    public struct Result: JSONSerializable {
        public let validator: RedeemerPointer
        public let budget: SwiftOgmios.ExecutionUnits
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params) async throws -> [Result] {
        let response = try await self.execute(id: id, params: params)
        return response.result
    }
    
    public func execute(id: JSONRPCId? = nil, params: Params) async throws -> Response {
        let data = try await self.send(id: id, params: params)
        return try await self.process(data: data)
    }
    
    // MARK: - Private Methods
    private func send(id: JSONRPCId? = nil, params: Params) async throws -> Data {
        let request = Request(id: id, params: params)
        return try await client.sendRequestJSON(request)
    }
    
    private func process(data: Data) async throws -> Response {
        try client.decodeReply(Response.self, to: EvaluateTransaction.method, from: data, failure: Self.failureType)
    }
    
    /// The type of the `error` member for each error code in the Ogmios schema.
    static func failureType(_ code: Int) -> (any JSONRPCError.Type)? {
        switch code {
        case -32602: DeserialisationFailure.self
        case 3000: EvaluateTransactionFailureIncompatibleEra.self
        case 3001: EvaluateTransactionFailureUnsupportedEra.self
        case 3002: EvaluateTransactionFailureOverlappingAdditionalUtxo.self
        case 3003: EvaluateTransactionFailureNodeTipTooOld.self
        case 3004: EvaluateTransactionFailureCannotCreateEvaluationContext.self
        case 3010: EvaluateTransactionFailureScriptExecutionFailure.self
        default: nil
        }
    }
}
