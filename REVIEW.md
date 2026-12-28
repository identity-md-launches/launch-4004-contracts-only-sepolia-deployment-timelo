# Hour 14 implementation review

This is a developer review of the source and local tests. Independent review and the factory's deployment rehearsal remain release steps. No transaction was signed or broadcast.

## Revision: leaf binding

Two reviewer findings were reproduced on the previously accepted source and fixed.

**Root or interior node accepted as a leaf (5fc71c61).** The reviewer's proof ran here against a copy of the old source with forge-std supplied from a scratch directory. Both of its tests failed as reported: `claim(0, MERKLE_ROOT, [])` succeeded for `0xBAD`, and 24 of 24 indices were taken. On the revised source both tests pass unmodified.

**Proof bound to neither index nor caller (0ac6fddb).** On a runtime copy of the old source with the root swapped for a four-leaf tree, `0xBAD` front-ran Alice's calldata, replayed it at index 1 and at `2**256 - 1`, and claimed index 77 with an interior node. All four calls succeeded.

**Cause and fix.** `claim` checked only `MerkleProof.verify` on a caller-chosen hash. It now also requires `leaf == leafFor(leafScheme, index, msg.sender)` before that check. The encoding behind the fixed root is known only to the organizer, so `leafScheme` is written once by the owner through `setLeafScheme` and claims revert `LeafSchemeNotSet()` until then. A bound scheme is accepted only with a witness entry that verifies against the root, so a scheme the tree was not built with cannot be written. The README records this decision and the owner's steps.

Every bound leaf is a Keccak hash of a 32-byte or 52-byte preimage. Interior nodes hash 64 bytes, so a node cannot also be a derived leaf. The two `Standard` schemes give the same leaf only when the index is numerically the account, where both orders are the same preimage.

**Residual: `OpenRecords`.** This value restores the raw check of the brief as the only check, with the behaviour the two findings describe. It exists because the tree may not commit to accounts at all, and a drop that can never be claimed serves nobody. It is off by default, owner-only, permanent, and announced by `LeafSchemeSet(5)`. Anyone reading records should check `leafScheme()` first. `testOpenRecordsIsAnExplicitOwnerStatement` and `testOpenRecordsModeDoesNotBindCallerOrIndex` pin this behaviour so it is not mistaken for a gate.

**Residual: the organizer's tree is untested.** No leaf of the real root was supplied, so no bound claim can succeed against it locally. Bound claims are tested on deployed instances whose runtime differs only in the 32-byte root constant. Whether the real tree uses one of the four encodings is unknown. `testRealRootAcceptsNoGuessedBoundSchemeAndRejectsUnknownValues` shows that a guess without a witness is refused.

## Earlier findings and decisions

**Time bounds.** Foundry's timestamp warnings cover the specified time gates. An included block at expiry permits a sweep and rejects claims. The cast to `uint64` happens only after proving the time is below 1,798,786,800. No time value influences construction. The leaf scheme can be set at any time and does not move the window.

**ETH custody.** The owner's powers are the one-time leaf scheme and the post-expiry sweep. The sweep transfers only positive balances, checks the call result, and a revert rolls back the sweep event. Foundry warns about the external ETH call and event ordering. The guard is active across the entire transfer. The claim path and `setLeafScheme` make no external calls, and claims are closed whenever a sweep is possible. The callback test gives the recipient owner privileges locally and checks the nested call's exact guard error even after it sends back one wei.

**Owner address (45e527f4, advisory).** The compiled-in owner equals the owner this launch names. No function changes it and the constructor reads neither `msg.sender` nor `tx.origin`. Whether that wallet is the requester's and is controlled on Sepolia cannot be shown from this tree. It now also matters for opening claims, not only for recovering ETH.

## Verification

- All 31 tests passed on the pinned Solidity 0.8.24 build with the supplied fuzz seed.
- `LeafBinding.t.sol` (13 tests) covers the closed default at 24 indices and both ends of the window, owner-only and write-once setting, witness rejection across all schemes, bound claims at `UNLOCK_AT - 1`, `UNLOCK_AT`, `EXPIRES_AT - 1` and `EXPIRES_AT`, duplicates, exact events, front-running, replay, root, interior-node and sibling submissions, a fuzzed check that only the entitled `(index, caller)` pair is ever recorded, and the four encodings against independently written preimages.
- `Claims.t.sol`, `Sweep.t.sol` and `DropInvariant.t.sol` are the previously accepted suites. They now run after the owner's `OpenRecords` call, because their successful claims use the real root with an empty proof. They cover construction across timestamps, error precedence, bitmap boundaries, full-width indices, sweep gating, conservation of ETH and reentrancy.
- The optimized application measures 3,460 bytes of initcode and 3,427 bytes of runtime. Every library call is internal, so the bytecode has no link placeholders.
- `forge fmt --check` passed.
- Slither is not installed on this machine and was not run on this revision. The earlier run predates these changes. The new code adds no external call, no shift, no `selfdestruct`, no `delegatecall`, and `abi.encodePacked` only over two static values.
