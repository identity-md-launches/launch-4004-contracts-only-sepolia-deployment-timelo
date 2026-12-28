// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TreeFixture} from "./TreeFixture.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

/// @dev Drives a vault whose tree has eight known entries, from before the scheme is set until
///      after expiry, with every caller, index and proof mixed. Each action predicts its exact
///      outcome from this model before calling.
contract BoundHandler is TreeFixture {
    TimeLockMerkleDropH14.LeafScheme public constant SCHEME = TimeLockMerkleDropH14.LeafScheme.StandardAccountIndex;
    uint256 public constant MEMBERS = 8;

    TimeLockMerkleDropH14 public vault;
    bytes32[] private leaves;

    uint256 public received;
    uint256 public swept;
    uint256 public recorded;
    TimeLockMerkleDropH14.LeafScheme public chosen;
    mapping(uint256 member => uint64) public claimedAt;

    constructor() {
        for (uint256 i; i < MEMBERS; ++i) {
            leaves.push(memberLeaf(SCHEME, indexOf(i), accountOf(i)));
        }
        vault = deployWithRoot(rootOf(leaves));
    }

    function indexOf(uint256 i) public pure returns (uint256) {
        return i == MEMBERS - 1 ? type(uint256).max : 253 + i;
    }

    function accountOf(uint256 i) public pure returns (address) {
        return address(uint160(0xE1F00 + i));
    }

    function leafOf(uint256 i) external view returns (bytes32) {
        return leaves[i];
    }

    function advance(uint256 secondsForward) external {
        vm.warp(block.timestamp + secondsForward % 6 hours);
    }

    function deposit(uint96 amount) external {
        vm.deal(address(this), amount);
        (bool ok,) = address(vault).call{value: amount}("");
        assert(ok);
        received += amount;
    }

    /// @dev Only the true scheme, or a wrong one the witness check must refuse. OpenRecords is the
    ///      other suite's configuration.
    function setScheme(uint8 schemeSeed, uint8 member, bool asOwner) external {
        member %= uint8(MEMBERS);
        TimeLockMerkleDropH14.LeafScheme scheme = TimeLockMerkleDropH14.LeafScheme(schemeSeed % 5);
        bytes4 expected;
        if (!asOwner) expected = TimeLockMerkleDropH14.NotOwner.selector;
        else if (uint8(chosen) != 0) expected = TimeLockMerkleDropH14.LeafSchemeAlreadySet.selector;
        else if (uint8(scheme) == 0) expected = TimeLockMerkleDropH14.InvalidLeafScheme.selector;
        else if (scheme != SCHEME) expected = TimeLockMerkleDropH14.InvalidProof.selector;
        bytes memory data =
            abi.encodeCall(vault.setLeafScheme, (scheme, indexOf(member), accountOf(member), proofFor(leaves, member)));
        send(asOwner ? OWNER : accountOf(member), data, expected);
        if (expected == 0) chosen = scheme;
    }

    /// @dev Three runs in four are a member's own claim; the rest mix one foreign part in.
    function claim(uint8 member, uint8 other, uint8 twist) external {
        member %= uint8(MEMBERS);
        other %= uint8(MEMBERS);
        uint256 at = twist % 16 == 0 ? other : member;
        uint256 from = twist % 16 == 1 ? other : member;
        uint256 path = twist % 16 == 2 ? other : member;
        bool honest = at == member && from == member && path == member && twist % 16 != 3;

        bytes4 expected;
        if (block.timestamp < START) expected = TimeLockMerkleDropH14.NotYetUnlocked.selector;
        else if (block.timestamp >= END) expected = TimeLockMerkleDropH14.DropExpired.selector;
        else if (claimedAt[at] != 0) expected = TimeLockMerkleDropH14.AlreadyClaimed.selector;
        else if (uint8(chosen) == 0) expected = TimeLockMerkleDropH14.LeafSchemeNotSet.selector;
        else if (!honest) expected = TimeLockMerkleDropH14.InvalidProof.selector;
        // Twist 3 submits the public root with an empty proof.
        bytes32 leaf = twist % 16 == 3 ? vault.MERKLE_ROOT() : leaves[member];
        bytes32[] memory proof = twist % 16 == 3 ? new bytes32[](0) : proofFor(leaves, path);
        send(accountOf(from), abi.encodeCall(vault.claim, (indexOf(at), leaf, proof)), expected);
        if (expected == 0) {
            claimedAt[at] = uint64(block.timestamp);
            ++recorded;
        }
    }

    function sweep(bool asOwner, uint8 to) external {
        address recipient = to % 8 == 0 ? address(0) : to % 8 == 1 ? address(vault) : BOB;
        bytes4 expected;
        if (!asOwner) expected = TimeLockMerkleDropH14.NotOwner.selector;
        else if (block.timestamp < END) expected = TimeLockMerkleDropH14.NotExpired.selector;
        else if (recipient != BOB) expected = TimeLockMerkleDropH14.InvalidRecipient.selector;
        send(asOwner ? OWNER : ALICE, abi.encodeCall(vault.sweepAfterExpiry, (payable(recipient))), expected);
        if (expected == 0) swept = received;
    }

    function send(address from, bytes memory data, bytes4 expected) private {
        vm.prank(from);
        (bool ok, bytes memory reason) = address(vault).call(data);
        assert(ok == (expected == 0));
        if (!ok) assert(bytes4(reason) == expected);
    }
}

contract BoundInvariantTest is TreeFixture {
    BoundHandler private handler;
    TimeLockMerkleDropH14 private vault;

    function setUp() public {
        vm.warp(START - 1 hours);
        vm.deal(BOB, 0);
        handler = new BoundHandler();
        vault = handler.vault();
    }

    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    /// forge-config: default.invariant.runs = 256
    function invariant_OnlyEntitledPairsRecordedAndEveryWeiAccountedFor() public view {
        // What came in is in the vault or was swept to the owner's recipient. Claims move nothing.
        assert(address(vault).balance + BOB.balance == handler.received());
        assert(BOB.balance == handler.swept());
        // A chosen scheme never changes, and no record exists without one.
        assert(vault.leafScheme() == handler.chosen());
        uint256 records;
        for (uint256 i; i < handler.MEMBERS(); ++i) {
            (address who, bytes32 leaf, uint64 at) = vault.claimRecord(handler.indexOf(i));
            assert(at == handler.claimedAt(i) && vault.isClaimed(handler.indexOf(i)) == (at != 0));
            if (at == 0) {
                assert(who == address(0) && leaf == 0);
                continue;
            }
            assert(who == handler.accountOf(i) && leaf == handler.leafOf(i));
            assert(at >= START && at < END);
            ++records;
        }
        assert(records == handler.recorded());
        assert(records == 0 || uint8(vault.leafScheme()) != 0);
        // Neighbours of issued indices stay empty.
        assert(!vault.isClaimed(252) && !vault.isClaimed(260) && !vault.isClaimed(type(uint256).max - 1));
    }

    /// The handler reaches every phase, so the invariant above is not checked only on an idle vault.
    function testHandlerReachesClaimsAndSweeps() public {
        handler.deposit(3 ether);
        handler.claim(0, 0, 4);
        handler.advance(1 hours);
        handler.claim(0, 0, 4);
        assert(handler.recorded() == 0);
        handler.setScheme(1, 0, true);
        handler.setScheme(2, 0, false);
        handler.setScheme(2, 0, true);
        for (uint8 i; i < 7; ++i) {
            for (uint8 twist; twist < 4; ++twist) {
                handler.claim(i, i + 1, twist);
            }
            handler.claim(i, i, 4);
            handler.claim(i, i, 4);
        }
        assert(handler.recorded() == 7);
        handler.sweep(true, 2);
        assert(handler.swept() == 0);
        for (uint256 i; i < 5; ++i) {
            handler.advance(5 hours);
        }
        handler.claim(7, 7, 4);
        handler.sweep(false, 2);
        handler.sweep(true, 0);
        handler.sweep(true, 1);
        handler.sweep(true, 2);
        assert(handler.recorded() == 7 && handler.swept() == 3 ether && address(vault).balance == 0);
        invariant_OnlyEntitledPairsRecordedAndEveryWeiAccountedFor();
    }
}
