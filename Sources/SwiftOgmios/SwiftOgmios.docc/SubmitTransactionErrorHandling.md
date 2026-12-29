# SubmitTransaction Enhanced Error Handling

The `SubmitTransaction` process method returns the appropriate `SubmitTransactionError` based on the error code received from Ogmios.

## Supported Error Codes

The following SubmitTransactionFailure error codes are handled:

### Era and Signature Errors
- **3005**: `SubmitTransactionFailureEraMismatch` - Failed to submit in current era
- **3100**: `SubmitTransactionFailureInvalidSignatories` - Invalid signatures  
- **3101**: `SubmitTransactionFailureMissingSignatories` - Missing required signatures

### Script and Witness Errors
- **3102**: `SubmitTransactionFailureMissingScripts` - Missing script witnesses
- **3103**: `SubmitTransactionFailureFailingNativeScript` - Failing native scripts
- **3104**: `SubmitTransactionFailureExtraneousScripts` - Unnecessary scripts included

### Metadata Errors
- **3105**: `SubmitTransactionFailureMissingMetadataHash` - Missing metadata hash
- **3106**: `SubmitTransactionFailureMissingMetadata` - Missing metadata
- **3107**: `SubmitTransactionFailureMetadataHashMismatch` - Metadata hash mismatch
- **3108**: `SubmitTransactionFailureInvalidMetadata` - Invalid metadata format

### Redeemer and Datum Errors
- **3109**: `SubmitTransactionFailureMissingRedeemers` - Missing Plutus redeemers
- **3110**: `SubmitTransactionFailureExtraneousRedeemers` - Unnecessary redeemers
- **3111**: `SubmitTransactionFailureMissingDatums` - Missing Plutus datums
- **3112**: `SubmitTransactionFailureExtraneousDatums` - Unnecessary datums

### Script Integrity and Validation Errors
- **3113**: `SubmitTransactionFailureScriptIntegrityHashMismatch` - Script integrity hash mismatch
- **3114**: `SubmitTransactionFailureOrphanScriptInputs` - Unspendable script inputs
- **3115**: `SubmitTransactionFailureMissingCostModels` - Missing cost models for Plutus versions
- **3116**: `SubmitTransactionFailureMalformedScripts` - Invalid Plutus script encoding

### UTxO and Validation Errors
- **3117**: `SubmitTransactionFailureUnknownOutputReference` - Unknown UTxO references
- **3118**: `SubmitTransactionFailureOutsideOfValidityInterval` - Outside validity time window
- **3119**: `SubmitTransactionFailureTransactionTooLarge` - Transaction exceeds size limit

### Input and Fee Errors
- **3121**: `SubmitTransactionFailureEmptyInputSet` - No transaction inputs
- **3122**: `SubmitTransactionFailureTransactionFeeTooSmall` - Insufficient transaction fee
- **3123**: `SubmitTransactionFailureValueNotConserved` - Input/output value mismatch

### Other Ledger Errors
- **3120**: `SubmitTransactionFailureValueTooLarge` - Value Too Large
- **3124**: `SubmitTransactionFailureNetworkMismatch` - Network Mismatch
- **3125**: `SubmitTransactionFailureInsufficientlyFundedOutputs` - Insufficiently Funded Outputs
- **3126**: `SubmitTransactionFailureBootstrapAttributesTooLarge` - Bootstrap Attributes Too Large
- **3127**: `SubmitTransactionFailureMintingOrBurningAda` - Minting Or Burning Ada
- **3128**: `SubmitTransactionFailureInsufficientCollateral` - Insufficient Collateral
- **3129**: `SubmitTransactionFailureCollateralLockedByScript` - Collateral Locked By Script
- **3130**: `SubmitTransactionFailureUnforeseeableSlot` - Unforeseeable Slot
- **3131**: `SubmitTransactionFailureTooManyCollateralInputs` - Too Many Collateral Inputs
- **3132**: `SubmitTransactionFailureMissingCollateralInputs` - Missing Collateral Inputs
- **3133**: `SubmitTransactionFailureNonAdaCollateral` - Non Ada Collateral
- **3134**: `SubmitTransactionFailureExecutionUnitsTooLarge` - Execution Units Too Large
- **3135**: `SubmitTransactionFailureTotalCollateralMismatch` - Total Collateral Mismatch
- **3136**: `SubmitTransactionFailureSpendsMismatch` - Spends Mismatch
- **3137**: `SubmitTransactionFailureUnauthorizedVotes` - Unauthorized Votes
- **3138**: `SubmitTransactionFailureUnknownGovernanceProposals` - Unknown Governance Proposals
- **3139**: `SubmitTransactionFailureInvalidProtocolParametersUpdate` - Invalid Protocol Parameters Update
- **3140**: `SubmitTransactionFailureUnknownStakePool` - Unknown Stake Pool
- **3141**: `SubmitTransactionFailureIncompleteWithdrawals` - Incomplete Withdrawals
- **3142**: `SubmitTransactionFailureRetirementTooLate` - Retirement Too Late
- **3143**: `SubmitTransactionFailureStakePoolCostTooLow` - Stake Pool Cost Too Low
- **3144**: `SubmitTransactionFailureMetadataHashTooLarge` - Metadata Hash Too Large
- **3145**: `SubmitTransactionFailureCredentialAlreadyRegistered` - Credential Already Registered
- **3146**: `SubmitTransactionFailureUnknownCredential` - Unknown Credential
- **3147**: `SubmitTransactionFailureNonEmptyRewardAccount` - Non Empty Reward Account
- **3148**: `SubmitTransactionFailureInvalidGenesisDelegation` - Invalid Genesis Delegation
- **3149**: `SubmitTransactionFailureInvalidMIRTransfer` - Invalid MIRTransfer
- **3150**: `SubmitTransactionFailureForbiddenWithdrawal` - Forbidden Withdrawal
- **3151**: `SubmitTransactionFailureCredentialDepositMismatch` - Credential Deposit Mismatch
- **3152**: `SubmitTransactionFailureDRepAlreadyRegistered` - DRep Already Registered
- **3153**: `SubmitTransactionFailureDRepNotRegistered` - DRep Not Registered
- **3154**: `SubmitTransactionFailureUnknownConstitutionalCommitteeMember` - Unknown Constitutional Committee Member
- **3155**: `SubmitTransactionFailureGovernanceProposalDepositMismatch` - Governance Proposal Deposit Mismatch
- **3156**: `SubmitTransactionFailureConflictingCommitteeUpdate` - Conflicting Committee Update
- **3157**: `SubmitTransactionFailureInvalidCommitteeUpdate` - Invalid Committee Update
- **3158**: `SubmitTransactionFailureTreasuryWithdrawalMismatch` - Treasury Withdrawal Mismatch
- **3159**: `SubmitTransactionFailureInvalidOrMissingPreviousProposals` - Invalid Or Missing Previous Proposals
- **3160**: `SubmitTransactionFailureVotingOnExpiredActions` - Voting On Expired Actions
- **3162**: `SubmitTransactionFailureInvalidHardForkVersionBump` - Invalid Hard Fork Version Bump
- **3163**: `SubmitTransactionFailureConstitutionGuardrailsHashMismatch` - Constitution Guardrails Hash Mismatch
- **3164**: `SubmitTransactionFailureConflictingInputsAndReferences` - Conflicting Inputs And References
- **3165**: `SubmitTransactionFailureUnauthorizedGovernanceAction` - Unauthorized Governance Action
- **3166**: `SubmitTransactionFailureReferenceScriptsTooLarge` - Reference Scripts Too Large
- **3167**: `SubmitTransactionFailureUnknownVoters` - Unknown Voters
- **3168**: `SubmitTransactionFailureEmptyTreasuryWithdrawal` - Empty Treasury Withdrawal

### Execution and System Errors
- **3161**: `SubmitTransactionFailureExecutionBudgetOutOfBounds` - Plutus execution budget exceeded
- **3997**: `SubmitTransactionFailureUnexpectedMempoolError` - Custom mempool rejection
- **3998**: `SubmitTransactionFailureUnrecognizedCertificateType` - Invalid certificate type

A code that is not listed gives the same error, without a typed payload.

## Usage

`SubmitTransaction.execute()` throws every answer that is an error as
`OgmiosError.responseError`, with the code and the message Ogmios sent:

```swift
do {
    let response = try await submitTransaction.execute(
        id: .generateNextNanoId(),
        params: params
    )
    // Success - transaction submitted
} catch OgmiosError.responseError(let message) {
    print("Transaction refused: \(message ?? "")")
} catch {
    // The connection failed or no reply came in time. The transaction may
    // have been accepted: look for it before building another one.
    print("Outcome unknown: \(error)")
}
```
