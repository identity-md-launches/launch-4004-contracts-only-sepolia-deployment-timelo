# TimeLockMerkleDropH14

Secret Santa (#simsanta) for cee.wtf, hour 14 of 24. The theme is “Circle of Fifths — Stride 7 Visits Every Pitch Class Once.”

This Sepolia contract records the first successful submission at each index during a fixed day. Claims cost no protocol fee, mint nothing and pay nothing. There is no token, pool, pause, proxy, upgrade, owner change or configuration step.

**Anyone can reserve any unused index during the window.** The requested verifier accepts a raw hash supplied by the caller. In particular, `verifyLeaf(MERKLE_ROOT, [])` returns true. Neither the index nor the sender participates in verification. A caller can reuse a proof across indices or submit another person's proof first. Treat a record as evidence of submission only. Do not rely on it to authorize rewards, establish identity or enforce a private allowlist.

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

The launch owner's address is compiled into the contract to preserve the zero-argument constructor. The deployer receives no authority. The constructor initializes the reentrancy guard without consulting the clock or other contracts. Late deployment shortens or eliminates the available claim time. It never moves the deadlines.

## Claims

1. Read `isWindowOpen()` and `isClaimed(index)`. Inclusion time on chain determines the result. A pending transaction can miss the 86,400-second window.
2. Supply a `bytes32` leaf and a `bytes32[]` of sibling hashes ordered from the leaf toward the root. `verifyLeaf(leaf, proof)` uses OpenZeppelin's sorted-pair Keccak verifier at any time. It does no leaf encoding or additional hashing of the input before processing the proof.
3. Send `claim(uint256 index, bytes32 leaf, bytes32[] proof)` with zero ETH. Checks run in the order `NotYetUnlocked()`, `DropExpired()`, `AlreadyClaimed()`, `InvalidProof()`. An unsuccessful call leaves the bit and record unchanged.
4. Read `claimRecord(index)` for `(address claimant, bytes32 leaf, uint64 claimedAt)`. An unused index returns three zero values. A successful claim sets one bit in a 256-index word and emits `DropClaimed(uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt)`. The record remains readable after expiry.

## ETH and operations

Anyone may send optional native ETH with empty calldata. Deposits create no entitlement or refund. Only the fixed owner can call `sweepAfterExpiry(address payable to)`, starting at `EXPIRES_AT`. This sends the full balance to a recipient chosen by the owner. The zero address and the vault itself are rejected. A zero balance causes no external call. A failed payment reverts with `SweepFailed()` and preserves the balance for retry. Successful payments emit `Swept(to, amount)`. Further deposits can be swept again.

### Before launch

The IMD operator should confirm the chain, owner, dates, root and public claim semantics with the organizer. The organizer should check the intended tree and distribute any campaign proofs separately. Only the network deployer launches the reviewed bytecode through the factory after the separate manifest and review steps. Use an empty constructor argument list. No linked libraries, setup calls or deployment funds are needed.

### After launch

The operator should verify the source and bytecode on Sepolia and publish the confirmed address after checking the getters above. There are no setters. The owner must retain control of the stated address and check the destination before sweeping. Loss of owner access leaves ETH locked. There is no token rescue function.

## Offline checks

Use Foundry with Solidity 0.8.24 already installed. The default build targets Cancun with 200 optimizer runs and disabled CBOR metadata. The compiler version is pinned in `foundry.toml`. The four imported OpenZeppelin sources are included under `lib/openzeppelin-contracts/contracts` from [Contracts v5.4.0](https://github.com/OpenZeppelin/openzeppelin-contracts/tree/v5.4.0/contracts) with its [MIT license](lib/openzeppelin-contracts/LICENSE). No network, wallet, environment values, filesystem cheatcodes or dependency installation are required by the tests.

```sh
forge build --offline --sizes
forge test --offline --fuzz-seed 0x79ecd27bf38a81ec2b351df8b5407fd0095d6bf30d2806a598f4a94304fe157e
forge fmt --check
forge inspect TimeLockMerkleDropH14 abi
```

See [REVIEW.md](REVIEW.md) for coverage, findings and limits of the local checks.
