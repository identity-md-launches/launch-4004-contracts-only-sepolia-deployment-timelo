# Hour 14 implementation review

This is a developer review of the source and local tests. Independent review and the factory's deployment rehearsal remain release steps. No transaction was signed or broadcast.

## Findings and decisions

**Claim integrity depends on the meaning of a claim.** The check in `verifyLeaf` compares the result of folding the proof over the supplied hash to the fixed root. With no siblings the result is the supplied hash. At unlock, a caller submitting the root with an empty proof can take index 0. A different caller can do the same for any fresh index. The first caller permanently blocks later submissions to index 0. `testRootWithEmptyProofCanBeReusedByDifferentCallers` and the duplicate tests reproduce this behavior. It follows the specified raw-leaf API. No claim transfers value or grants privileges.

If the organizer requires exclusive allocations, resolve that design before launch. It would require an agreed leaf encoding that binds the index and claimant, recomputing that leaf on chain and verifying a matching tree. Rejecting empty proofs alone would still allow reuse of a published proof.

**Time bounds.** Slither's three low-severity timestamp reports and Foundry's timestamp warnings cover the specified time gates. An included block at expiry permits a sweep and rejects claims. The cast to `uint64` happens only after proving the time is below 1,798,786,800. No time value influences construction.

**ETH custody.** The owner's only privilege is the post-expiry sweep. An earlier Slither warning on the empty-balance equality check was resolved by transferring only for positive balances. The transfer checks the call result, and a revert rolls back the sweep event. Foundry warns about the external ETH call and event ordering. The guard is active across the entire transfer. The claim path makes no external calls, and claims are closed whenever a sweep is possible. The callback test gives the recipient owner privileges locally and checks the nested call's exact guard error even after it sends back one wei.

## Verification

- All 18 tests passed on the pinned Solidity 0.8.24 build with the supplied seed. A second run used `--fuzz-seed 0x1407 --fuzz-runs 10000`. The same suite also passed with `--use 0.8.26` for compatibility with the protected harness.
- `Claims.t.sol` covers CREATE2 construction across timestamps, both ends of the time window, exact event topics and data, error precedence, duplicate protection, proof rejection, bitmap boundaries and full-width indices.
- No campaign leaf with a nonempty proof was supplied. Successful claims against the actual fixed root use the zero-sibling case. A separate positive control checks two-sibling proofs against independently computed sorted-pair roots. That control does not validate the organizer's tree.
- `Sweep.t.sol` checks ownership, timing, balance conservation, zero funds, later deposits, invalid recipients, failed payouts, retry and reentrancy. `DropInvariant.t.sol` models deposits, clock advances, claims and sweeps across 128 sequences of 48 calls each. It checks ETH conservation, expected recipient balance, permanent records, bitmap agreement and zero supply.
- The optimized application measures 2,252 bytes of initcode and 2,219 bytes of runtime. Local checks confirmed the ABI, no unresolved library links and no reachable forbidden opcodes under the supplied scan rules. The full protected deployment checks require the launch handoff.
- `forge fmt --check` passed. `slither . --exclude-informational --exclude-optimization --exclude-low` reported zero medium or high findings.
