// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TreeFixture} from "./TreeFixture.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

/// @notice Claims the contract accepts through real sibling hashes, at every small tree size, at
///         fuzzed depths and against a tree published by OpenZeppelin.
contract ProofClaimsTest is TreeFixture {
    event DropClaimed(
        uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt
    );

    /// Trees of 2, 4 and 8 leaves (1, 2 and 3 siblings) under every scheme, every leaf claimed.
    /// Of two sibling leaves one always sorts below the other, so both hash orders are taken.
    function testEveryLeafOfSmallTreesClaimsWithOneTwoAndThreeSiblings() public {
        for (uint256 s = 1; s <= 5; ++s) {
            TimeLockMerkleDropH14.LeafScheme scheme = TimeLockMerkleDropH14.LeafScheme(s);
            for (uint256 depth = 1; depth <= 3; ++depth) {
                bytes32[] memory leaves = new bytes32[](1 << depth);
                for (uint256 i; i < leaves.length; ++i) {
                    leaves[i] = memberLeaf(scheme, slot(i), account(i));
                }
                TimeLockMerkleDropH14 drop = deployWithRoot(rootOf(leaves));
                configure(drop, scheme, slot(0), account(0), proofFor(leaves, 0));

                uint256 below;
                uint256 above;
                for (uint256 i; i < leaves.length; ++i) {
                    bytes32[] memory proof = proofFor(leaves, i);
                    assert(proof.length == depth);
                    if (proof[0] < leaves[i]) ++below;
                    else ++above;
                    claimAndCheck(drop, slot(i), account(i), leaves[i], proof, i % 2 == 0 ? START : END - 1);
                }
                assert(below == leaves.length / 2 && above == leaves.length / 2);
            }
        }
    }

    /// One path of 1 to 24 random siblings. Each way of damaging it is refused and leaves the
    /// index free, then the untouched path is recorded at the first or the last open second.
    function testFuzz_OnlyTheExactPathIsAccepted(
        uint256 seed,
        uint8 depthSeed,
        uint8 schemeSeed,
        uint256 index,
        address who,
        uint8 at,
        uint8 bit,
        bool last
    ) public {
        TimeLockMerkleDropH14.LeafScheme scheme = TimeLockMerkleDropH14.LeafScheme(1 + schemeSeed % 5);
        bytes32[] memory proof = new bytes32[](1 + depthSeed % 24);
        bytes32 leaf = memberLeaf(scheme, index, who);
        bytes32 root = leaf;
        for (uint256 i; i < proof.length; ++i) {
            proof[i] = keccak256(abi.encode(seed, i));
            root = parent(root, proof[i]);
        }
        TimeLockMerkleDropH14 drop = deployWithRoot(root);
        configure(drop, scheme, index, who, proof);
        vm.warp(last ? END - 1 : START);

        // One flipped bit in one sibling.
        bytes32[] memory bad = copyOf(proof, proof.length);
        bad[at % bad.length] ^= bytes32(uint256(1) << bit);
        refuse(drop, index, who, leaf, bad);
        // The top sibling missing, and one sibling too many.
        refuse(drop, index, who, leaf, copyOf(proof, proof.length - 1));
        refuse(drop, index, who, leaf, copyOf(proof, proof.length + 1));
        // The two lowest siblings in the wrong order.
        if (proof.length > 1) {
            bad = copyOf(proof, proof.length);
            (bad[0], bad[1]) = (bad[1], bad[0]);
            refuse(drop, index, who, leaf, bad);
        }
        // One flipped bit in the leaf.
        refuse(drop, index, who, leaf ^ bytes32(uint256(1) << bit), proof);

        claimAndCheck(drop, index, who, leaf, proof, last ? END - 1 : START);

        vm.expectRevert(TimeLockMerkleDropH14.AlreadyClaimed.selector);
        vm.prank(who);
        drop.claim(index, leaf, proof);
    }

    /// The example tree in OpenZeppelin's merkle-tree README: ["address", "uint256"] entries, with
    /// the uint256 used here as the index. Root and proof were produced by that library, not here.
    function testTreePublishedByOpenZeppelinIsClaimable() public {
        TimeLockMerkleDropH14 drop = deployWithRoot(0xd4dee0beab2d53f2cc83e567171bd2820e49898130a22622b10ead383e90bd77);
        address who = 0x1111111111111111111111111111111111111111;
        uint256 index = 5000000000000000000;
        bytes32[] memory proof = new bytes32[](1);
        proof[0] = 0xb92c48e9d7abe27fd8dfd6b5dfdbfb1c9a463f80c712b66f3a5180a090cccafc;
        configure(drop, TimeLockMerkleDropH14.LeafScheme.StandardAccountIndex, index, who, proof);

        bytes32 leaf = drop.leafFor(TimeLockMerkleDropH14.LeafScheme.StandardAccountIndex, index, who);
        claimAndCheck(drop, index, who, leaf, proof, START);
        // Its other entry, whose proof is the first entry's leaf.
        (bytes32 other, address second) = (proof[0], 0x2222222222222222222222222222222222222222);
        proof[0] = leaf;
        claimAndCheck(drop, 2500000000000000000, second, other, proof, END - 1);
    }

    function configure(
        TimeLockMerkleDropH14 drop,
        TimeLockMerkleDropH14.LeafScheme scheme,
        uint256 index,
        address who,
        bytes32[] memory proof
    ) private {
        vm.prank(OWNER);
        drop.setLeafScheme(scheme, index, who, proof);
    }

    function claimAndCheck(
        TimeLockMerkleDropH14 drop,
        uint256 index,
        address who,
        bytes32 leaf,
        bytes32[] memory proof,
        uint64 when
    ) private {
        vm.warp(when);
        assert(leaf != drop.MERKLE_ROOT() && drop.verifyLeaf(leaf, proof) && !drop.isClaimed(index));
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(14, index, who, leaf, when);
        vm.prank(who);
        drop.claim(index, leaf, proof);
        (address claimant, bytes32 stored, uint64 claimedAt) = drop.claimRecord(index);
        assert(claimant == who && stored == leaf && claimedAt == when && drop.isClaimed(index));
    }

    function refuse(TimeLockMerkleDropH14 drop, uint256 index, address who, bytes32 leaf, bytes32[] memory proof)
        private
    {
        assert(!drop.verifyLeaf(leaf, proof));
        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        vm.prank(who);
        drop.claim(index, leaf, proof);
        assert(!drop.isClaimed(index));
    }

    function copyOf(bytes32[] memory from, uint256 length) private pure returns (bytes32[] memory to) {
        to = new bytes32[](length);
        for (uint256 i; i < length && i < from.length; ++i) {
            to[i] = from[i];
        }
    }

    /// @dev Neighbours on both sides of a bitmap word boundary.
    function slot(uint256 i) private pure returns (uint256) {
        return 252 + i;
    }

    function account(uint256 i) private pure returns (address) {
        return address(uint160(0xC0DE00 + i));
    }
}
