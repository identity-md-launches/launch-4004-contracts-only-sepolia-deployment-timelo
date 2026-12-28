// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {BitMaps} from "@openzeppelin/contracts/utils/structs/BitMaps.sol";

/// @notice Hour 14 of the Secret Santa drop for cee.wtf. Claims only record submissions.
/// @dev A raw leaf is independent of the sender and index. In particular, the root
///      itself verifies with an empty proof. Records cannot establish eligibility.
contract TimeLockMerkleDropH14 is ReentrancyGuard {
    using BitMaps for BitMaps.BitMap;

    uint8 public constant DROP_HOUR = 14;
    uint256 public constant UNLOCK_AT = 1_798_700_400;
    uint256 public constant EXPIRES_AT = 1_798_786_800;
    bytes32 public constant MERKLE_ROOT = 0xc33d7716fe8907bcd451116fbddf5f1b3ace1e1a9eae2b2ef54a9d4940eba865;
    address private constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct Record {
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    BitMaps.BitMap private _claimed;
    mapping(uint256 index => Record) private _records;

    error NotYetUnlocked();
    error DropExpired();
    error AlreadyClaimed();
    error InvalidProof();
    error NotOwner();
    error NotExpired();
    error InvalidRecipient();
    error SweepFailed();

    event DropClaimed(
        uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt
    );
    event Swept(address indexed to, uint256 amount);

    /// @dev The inherited zero-argument constructor only initializes the reentrancy guard.
    constructor() {}

    /// @notice ETH sent here can only leave via the owner's post-expiry sweep.
    receive() external payable {}

    function owner() external pure returns (address) {
        return OWNER;
    }

    function symbol() external pure returns (string memory) {
        return "TLMD14";
    }

    function totalSupply() external pure returns (uint256) {
        return 0;
    }

    function isWindowOpen() external view returns (bool) {
        return block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT;
    }

    function isClaimed(uint256 index) external view returns (bool) {
        return _claimed.get(index);
    }

    /// @return claimant The first successful caller for this index, or zero if unclaimed.
    /// @return leaf The raw hash submitted by that caller.
    /// @return claimedAt The timestamp of inclusion in seconds.
    function claimRecord(uint256 index) external view returns (address claimant, bytes32 leaf, uint64 claimedAt) {
        Record storage record = _records[index];
        return (record.claimant, record.leaf, record.claimedAt);
    }

    /// @notice Checks the sorted proof independently of the claim window and bitmap.
    function verifyLeaf(bytes32 leaf, bytes32[] calldata proof) public pure returns (bool) {
        return MerkleProof.verify(proof, MERKLE_ROOT, leaf);
    }

    /// @notice Record msg.sender once per index. This neither pays ETH nor mints tokens.
    function claim(uint256 index, bytes32 leaf, bytes32[] calldata proof) external {
        if (block.timestamp < UNLOCK_AT) revert NotYetUnlocked();
        if (block.timestamp >= EXPIRES_AT) revert DropExpired();
        if (_claimed.get(index)) revert AlreadyClaimed();
        if (!verifyLeaf(leaf, proof)) revert InvalidProof();

        // Every timestamp in the fixed window fits in uint64.
        uint64 claimedAt = uint64(block.timestamp);
        _claimed.set(index);
        _records[index] = Record(msg.sender, claimedAt, leaf);
        emit DropClaimed(DROP_HOUR, index, msg.sender, leaf, claimedAt);
    }

    /// @notice Forward the entire current balance. Later deposits can be swept separately.
    function sweepAfterExpiry(address payable to) external nonReentrant {
        if (msg.sender != OWNER) revert NotOwner();
        if (block.timestamp < EXPIRES_AT) revert NotExpired();
        if (to == address(0) || to == address(this)) revert InvalidRecipient();

        uint256 amount = address(this).balance;
        if (amount > 0) {
            emit Swept(to, amount);
            (bool success,) = to.call{value: amount}("");
            if (!success) revert SweepFailed();
        }
    }
}
