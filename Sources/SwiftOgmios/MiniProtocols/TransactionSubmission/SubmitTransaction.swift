import Foundation
import Logging

/// Submit a signed and serialized transaction to the network.
public struct SubmitTransaction {
    private let client: OgmiosClient
    
    private static let method: String = "submitTransaction"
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
            self.method = SubmitTransaction.method
            self.jsonrpc = SubmitTransaction.jsonrpc
            self.params = params
        }
    }
    
    // MARK: - Params
    public struct Params: JSONSerializable {
        public let transaction: Transaction
        
        /// Creates a new Params with the given transaction.
        /// - Parameter transaction: The transaction to submit.
        public init(transaction: Transaction) {
            self.transaction = transaction
        }
        
        public struct Transaction: JSONSerializable {
            /// CBOR-serialized signed transaction (base16)
            public let cbor: String
            
            /// Creates a new Transaction with the given CBOR hex string.
            /// - Parameter cbor: The CBOR-serialized signed transaction in base16 (hex) format.
            public init(cbor: String) {
                self.cbor = cbor
            }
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
            self.method = SubmitTransaction.method
            self.jsonrpc = SubmitTransaction.jsonrpc
        }
    }
    
    // MARK: - Result
    public struct Result: JSONSerializable {
        public let transaction: TransactionIdWrapper
    }
    
    // MARK: - Public Methods
    public func result(id: JSONRPCId? = nil, params: Params) async throws -> Result {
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
        try client.decodeReply(Response.self, to: SubmitTransaction.method, from: data, failure: Self.failureType)
    }
    
    /// The type of the `error` member for each error code in the Ogmios schema.
    static func failureType(_ code: Int) -> (any JSONRPCError.Type)? {
        switch code {
        case -32602: DeserialisationFailure.self
        case 3005: SubmitTransactionFailureEraMismatch.self
        case 3100: SubmitTransactionFailureInvalidSignatories.self
        case 3101: SubmitTransactionFailureMissingSignatories.self
        case 3102: SubmitTransactionFailureMissingScripts.self
        case 3103: SubmitTransactionFailureFailingNativeScript.self
        case 3104: SubmitTransactionFailureExtraneousScripts.self
        case 3105: SubmitTransactionFailureMissingMetadataHash.self
        case 3106: SubmitTransactionFailureMissingMetadata.self
        case 3107: SubmitTransactionFailureMetadataHashMismatch.self
        case 3108: SubmitTransactionFailureInvalidMetadata.self
        case 3109: SubmitTransactionFailureMissingRedeemers.self
        case 3110: SubmitTransactionFailureExtraneousRedeemers.self
        case 3111: SubmitTransactionFailureMissingDatums.self
        case 3112: SubmitTransactionFailureExtraneousDatums.self
        case 3113: SubmitTransactionFailureScriptIntegrityHashMismatch.self
        case 3114: SubmitTransactionFailureOrphanScriptInputs.self
        case 3115: SubmitTransactionFailureMissingCostModels.self
        case 3116: SubmitTransactionFailureMalformedScripts.self
        case 3117: SubmitTransactionFailureUnknownOutputReference.self
        case 3118: SubmitTransactionFailureOutsideOfValidityInterval.self
        case 3119: SubmitTransactionFailureTransactionTooLarge.self
        case 3120: SubmitTransactionFailureValueTooLarge.self
        case 3121: SubmitTransactionFailureEmptyInputSet.self
        case 3122: SubmitTransactionFailureTransactionFeeTooSmall.self
        case 3123: SubmitTransactionFailureValueNotConserved.self
        case 3124: SubmitTransactionFailureNetworkMismatch.self
        case 3125: SubmitTransactionFailureInsufficientlyFundedOutputs.self
        case 3126: SubmitTransactionFailureBootstrapAttributesTooLarge.self
        case 3127: SubmitTransactionFailureMintingOrBurningAda.self
        case 3128: SubmitTransactionFailureInsufficientCollateral.self
        case 3129: SubmitTransactionFailureCollateralLockedByScript.self
        case 3130: SubmitTransactionFailureUnforeseeableSlot.self
        case 3131: SubmitTransactionFailureTooManyCollateralInputs.self
        case 3132: SubmitTransactionFailureMissingCollateralInputs.self
        case 3133: SubmitTransactionFailureNonAdaCollateral.self
        case 3134: SubmitTransactionFailureExecutionUnitsTooLarge.self
        case 3135: SubmitTransactionFailureTotalCollateralMismatch.self
        case 3136: SubmitTransactionFailureSpendsMismatch.self
        case 3137: SubmitTransactionFailureUnauthorizedVotes.self
        case 3138: SubmitTransactionFailureUnknownGovernanceProposals.self
        case 3139: SubmitTransactionFailureInvalidProtocolParametersUpdate.self
        case 3140: SubmitTransactionFailureUnknownStakePool.self
        case 3141: SubmitTransactionFailureIncompleteWithdrawals.self
        case 3142: SubmitTransactionFailureRetirementTooLate.self
        case 3143: SubmitTransactionFailureStakePoolCostTooLow.self
        case 3144: SubmitTransactionFailureMetadataHashTooLarge.self
        case 3145: SubmitTransactionFailureCredentialAlreadyRegistered.self
        case 3146: SubmitTransactionFailureUnknownCredential.self
        case 3147: SubmitTransactionFailureNonEmptyRewardAccount.self
        case 3148: SubmitTransactionFailureInvalidGenesisDelegation.self
        case 3149: SubmitTransactionFailureInvalidMIRTransfer.self
        case 3150: SubmitTransactionFailureForbiddenWithdrawal.self
        case 3151: SubmitTransactionFailureCredentialDepositMismatch.self
        case 3152: SubmitTransactionFailureDRepAlreadyRegistered.self
        case 3153: SubmitTransactionFailureDRepNotRegistered.self
        case 3154: SubmitTransactionFailureUnknownConstitutionalCommitteeMember.self
        case 3155: SubmitTransactionFailureGovernanceProposalDepositMismatch.self
        case 3156: SubmitTransactionFailureConflictingCommitteeUpdate.self
        case 3157: SubmitTransactionFailureInvalidCommitteeUpdate.self
        case 3158: SubmitTransactionFailureTreasuryWithdrawalMismatch.self
        case 3159: SubmitTransactionFailureInvalidOrMissingPreviousProposals.self
        case 3160: SubmitTransactionFailureVotingOnExpiredActions.self
        case 3161: SubmitTransactionFailureExecutionBudgetOutOfBounds.self
        case 3162: SubmitTransactionFailureInvalidHardForkVersionBump.self
        case 3163: SubmitTransactionFailureConstitutionGuardrailsHashMismatch.self
        case 3164: SubmitTransactionFailureConflictingInputsAndReferences.self
        case 3165: SubmitTransactionFailureUnauthorizedGovernanceAction.self
        case 3166: SubmitTransactionFailureReferenceScriptsTooLarge.self
        case 3167: SubmitTransactionFailureUnknownVoters.self
        case 3168: SubmitTransactionFailureEmptyTreasuryWithdrawal.self
        case 3997: SubmitTransactionFailureUnexpectedMempoolError.self
        case 3998: SubmitTransactionFailureUnrecognizedCertificateType.self
        default: nil
        }
    }
}
