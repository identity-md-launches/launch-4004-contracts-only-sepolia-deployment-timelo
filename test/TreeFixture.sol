// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropFixture} from "./DropTestBase.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

/// @dev No leaf of the real root is available, so a non-empty proof can only succeed against an
///      instance whose 32-byte root constant is replaced. Nothing else in its runtime changes.
///      The hashing here is written without the contract's library and without leafFor.
abstract contract TreeFixture is DropFixture {
    /// @dev Deploys the real contract and replaces its root constant with `root`.
    function deployWithRoot(bytes32 root) internal returns (TimeLockMerkleDropH14 target) {
        target = new TimeLockMerkleDropH14();
        bytes memory code = address(target).code;
        uint256 hits;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 32), i))
            }
            if (word != ROOT) continue;
            assembly ("memory-safe") {
                mstore(add(add(code, 32), i), root)
            }
            ++hits;
        }
        assert(hits != 0);
        vm.etch(address(target), code);
        assert(target.MERKLE_ROOT() == root);
    }

    /// @dev Sorted-pair parent: the smaller hash goes first.
    function parent(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(bytes.concat(a, b)) : keccak256(bytes.concat(b, a));
    }

    /// @dev Leaf of (index, account). Under OpenRecords leaves are opaque, so any hash will do.
    function memberLeaf(TimeLockMerkleDropH14.LeafScheme scheme, uint256 index, address account)
        internal
        pure
        returns (bytes32)
    {
        bytes32 word = bytes32(uint256(uint160(account)));
        if (scheme == TimeLockMerkleDropH14.LeafScheme.StandardIndexAccount) {
            return keccak256(bytes.concat(keccak256(bytes.concat(bytes32(index), word))));
        }
        if (scheme == TimeLockMerkleDropH14.LeafScheme.StandardAccountIndex) {
            return keccak256(bytes.concat(keccak256(bytes.concat(word, bytes32(index)))));
        }
        if (scheme == TimeLockMerkleDropH14.LeafScheme.PackedIndexAccount) {
            return keccak256(bytes.concat(bytes32(index), bytes20(account)));
        }
        if (scheme == TimeLockMerkleDropH14.LeafScheme.PackedAccountIndex) {
            return keccak256(bytes.concat(bytes20(account), bytes32(index)));
        }
        return keccak256(bytes.concat("opaque gift", bytes32(index), word));
    }

    /// @dev Root of a full binary tree over a power-of-two number of leaves.
    function rootOf(bytes32[] memory leaves) internal pure returns (bytes32) {
        bytes32[] memory level = leaves;
        while (level.length > 1) level = parents(level);
        return level[0];
    }

    /// @dev Siblings of `leaves[i]` from the bottom of the tree to the top.
    function proofFor(bytes32[] memory leaves, uint256 i) internal pure returns (bytes32[] memory proof) {
        uint256 depth;
        while ((1 << depth) < leaves.length) ++depth;
        proof = new bytes32[](depth);
        bytes32[] memory level = leaves;
        for (uint256 d; d < depth; ++d) {
            proof[d] = level[i ^ 1];
            level = parents(level);
            i >>= 1;
        }
    }

    function parents(bytes32[] memory level) private pure returns (bytes32[] memory up) {
        up = new bytes32[](level.length / 2);
        for (uint256 i; i < up.length; ++i) {
            up[i] = parent(level[2 * i], level[2 * i + 1]);
        }
    }
}
