# TimeLockMerkleDropH14

Secret Santa (#simsanta) for cee.wtf, hour 14 of 24. The theme is “Circle of Fifths — Stride 7 Visits Every Pitch Class Once.”

This Sepolia contract records the first successful submission at each index during a fixed day. Claims cost no protocol fee, mint nothing and pay nothing. There is no token, pool, pause, proxy, upgrade or owner change. There is one configuration step, described next.

**Claims are closed until the owner sets the leaf scheme, once.** See [After launch](#after-launch). A fresh deployment rejects every claim with `LeafSchemeNotSet()`, including `claim(index, MERKLE_ROOT, [])`.

## Decision taken without the requester: the leaf scheme

**What was open.** The brief gives the root and asks for `MerkleProof.verify(proof, MERKLE_ROOT, leaf)` on a raw `leaf`. It does not say how the organizer's tree derives a leaf. Review showed that the raw check alone is not a gate. The public root with an empty proof, any interior node and any sibling from a published proof all verify, for any caller at any index. One observed proof could be replayed at every other index or front-run. The fix is to require that the leaf commits to `(index, msg.sender)`, and that needs the encoding the fixed root was built with. Only the organizer knows it. The question was asked and will not be answered before launch.

**What was chosen.** The encoding is a setting the owner writes once after launch with `setLeafScheme`. Nothing is guessed in the bytecode. Until it is written, claims stay closed. Under a bound scheme `claim` reverts `InvalidProof()` unless `leaf == leafFor(scheme, index, msg.sender)`, and then runs the requested Merkle check. A bound scheme can only be written together with a witness, one real `(index, account)` entry and its proof, so a scheme the root was not built with cannot be set by mistake.

**Why.** A hardcoded guess that did not match the tree would leave an immutable drop that nobody can ever claim. Leaving the raw check as the only gate would ship the two reported defects. This adds one owner action that the brief's "no global admin beyond the sweep" did not list. It is write-once, emits `LeafSchemeSet`, cannot be undone and gives the owner no power over individual claims.

| `LeafScheme` | Value | Leaf of `(index, account)` |
| --- | --- | --- |
| `Unset` | `0` | None. Claims revert `LeafSchemeNotSet()`. Default. |
| `StandardIndexAccount` | `1` | `keccak256(bytes.concat(keccak256(abi.encode(index, account))))`. OpenZeppelin `StandardMerkleTree` with `["uint256", "address"]`. |
| `StandardAccountIndex` | `2` | `keccak256(bytes.concat(keccak256(abi.encode(account, index))))`. `StandardMerkleTree` with `["address", "uint256"]`. |
| `PackedIndexAccount` | `3` | `keccak256(abi.encodePacked(index, account))`, a 52-byte preimage. |
| `PackedAccountIndex` | `4` | `keccak256(abi.encodePacked(account, index))`, a 52-byte preimage. |
| `OpenRecords` | `5` | Not derived. The raw check of the brief is the only check. |

`OpenRecords` is the owner's on-chain statement that the tree's leaves do not commit to an index and an account and that records are open. Under it anyone can record itself at any unused index with any node of the tree, including the root with an empty proof, and can copy or replay another caller's proof. Use it only if the tree matches none of the four bound schemes. Treat its records as evidence of submission only, never as an allowlist, an identity or an entitlement.

If the tree matches none of the bound schemes and open records are not acceptable, do not set a scheme. The drop then stays closed and a new deployment with the right encoding is needed.

## Sepolia launch

| Parameter | Fixed value |
| --- | --- |
| Network | Sepolia, chain ID `11155111` |
| Launch | `evm_contracts`, only `src/TimeLockMerkleDropH14.sol:TimeLockMerkleDropH14` |
| Constructor | No arguments, nonpayable, zero ETH |
| `owner()` | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |
| `symbol()` / `totalSupply()` | `TLMD14` / `0` |
| `DROP_HOUR` | `14` |
| `UNLOCK_AT` | `1798700400` · 2026-12-31 07:00:00 UTC, inclusive |
| `EXPIRES_AT` | `1798786800` · 2027-01-01 07:00:00 UTC, exclusive for claims |
| `MERKLE_ROOT` | `0xc33d7716fe8907bcd451116fbddf5f1b3ace1e1a9eae2b2ef54a9d4940eba865` |

The launch owner's address is compiled into the contract to preserve the zero-argument constructor. It is the owner this launch names. The contract cannot show that the wallet is controlled by the requester; that is checked by the launch service. The owner has two powers: the one-time `setLeafScheme` and the post-expiry sweep. The deployer receives no authority. The constructor initializes the reentrancy guard without consulting the clock or other contracts. Late deployment shortens or eliminates the available claim time. It never moves the deadlines.

## Claims

1. Read `isWindowOpen()` and `isClaimed(index)`. Inclusion time on chain determines the result. A pending transaction can miss the 86,400-second window.
2. Supply a `bytes32` leaf and a `bytes32[]` of sibling hashes ordered from the leaf toward the root. Under a bound scheme the leaf is `leafFor(leafScheme(), index, yourAddress)`. `verifyLeaf(leaf, proof)` uses OpenZeppelin's sorted-pair Keccak verifier at any time. It does no leaf encoding or additional hashing and returns true for every node of the tree, so a true result alone does not mean `claim` will succeed.
3. Send `claim(uint256 index, bytes32 leaf, bytes32[] proof)` with zero ETH from the account the leaf was issued to. Checks run in the order `NotYetUnlocked()`, `DropExpired()`, `AlreadyClaimed()`, `LeafSchemeNotSet()`, `InvalidProof()`. `InvalidProof()` covers both a leaf that is not the one derived for `(index, msg.sender)` and a failed Merkle check. An unsuccessful call leaves the bit and record unchanged.
4. Read `claimRecord(index)` for `(address claimant, bytes32 leaf, uint64 claimedAt)`. An unused index returns three zero values. A successful claim sets one bit in a 256-index word and emits `DropClaimed(uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt)`. The record remains readable after expiry.

## ETH and operations

Anyone may send optional native ETH with empty calldata. Deposits create no entitlement or refund. Only the fixed owner can call `sweepAfterExpiry(address payable to)`, starting at `EXPIRES_AT`. This sends the full balance to a recipient chosen by the owner. The zero address and the vault itself are rejected. A zero balance causes no external call. A failed payment reverts with `SweepFailed()` and preserves the balance for retry. Successful payments emit `Swept(to, amount)`. Further deposits can be swept again.

### Before launch

The IMD operator should confirm the chain, owner, dates and root with the organizer, and that the owner is ready to set the leaf scheme. The organizer should check the intended tree and distribute any campaign proofs separately. Only the network deployer launches the reviewed bytecode through the factory after the separate manifest and review steps. Use an empty constructor argument list. No linked libraries, setup calls or deployment funds are needed.

### After launch

The owner `0x293a101C65A367263141E0F354f1c6fCD190CEf3` must make one call before `UNLOCK_AT` (2026-12-31 07:00:00 UTC). It may be made later, but claims stay closed until it is mined and the window does not move.

| Setter | Set it to | Where the value comes from |
| --- | --- | --- |
| `setLeafScheme(uint8 scheme, uint256 index, address account, bytes32[] proof)` | The `LeafScheme` value from the table above that the hour-14 tree was built with, plus any one entry of that tree and its proof as the witness | The organizer's tree generator for root `0xc33d…a865`: its leaf encoding and its proof file |

1. Take one entry `(index, account, proof)` from the tree's proof file.
2. For each of the values 1 to 4 call `leafFor(scheme, index, account)` and then `verifyLeaf(leaf, proof)`. Both are free reads. The scheme whose leaf verifies is the one to set. `leafFor` reverts for 0 and 5.
3. Send `setLeafScheme(scheme, index, account, proof)` from the owner. It reverts `InvalidProof()` if the witness does not verify under that scheme, `LeafSchemeAlreadySet()` on any second call, `InvalidLeafScheme()` for 0 and `NotOwner()` for any other sender. Success emits `LeafSchemeSet(scheme)`.
4. Only if no bound scheme verifies and open records are intended: send `setLeafScheme(5, 0, 0x0000000000000000000000000000000000000000, [])`. The witness arguments are ignored for this value.

The choice is permanent. The witness entry becomes public in that transaction, which is harmless under a bound scheme because only its own account can use it.

The operator should verify the source and bytecode on Sepolia and publish the confirmed address after checking the getters above. `setLeafScheme` is the only setter. The owner must retain control of the stated address and check the destination before sweeping. Loss of owner access leaves ETH locked. There is no token rescue function.

## Offline checks

Use Foundry with Solidity 0.8.24 already installed. The default build targets Cancun with 200 optimizer runs and disabled CBOR metadata. The compiler version is pinned in `foundry.toml`. The four imported OpenZeppelin sources are included under `lib/openzeppelin-contracts/contracts` from [Contracts v5.4.0](https://github.com/OpenZeppelin/openzeppelin-contracts/tree/v5.4.0/contracts) with its [MIT license](lib/openzeppelin-contracts/LICENSE). No network, wallet, environment values, filesystem cheatcodes or dependency installation are required by the tests.

```sh
forge build --offline --sizes
forge test --offline --fuzz-seed 0x79ecd27bf38a81ec2b351df8b5407fd0095d6bf30d2806a598f4a94304fe157e
forge fmt --check
forge inspect TimeLockMerkleDropH14 abi
```

See [REVIEW.md](REVIEW.md) for coverage, findings and limits of the local checks.
