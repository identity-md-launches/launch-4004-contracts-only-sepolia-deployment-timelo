// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {DropTestBase} from "./DropTestBase.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

/// @dev Installed at the authorized address for one test so access control alone
///      cannot explain the nested call's failure.
contract ReenteringOwner {
    receive() external payable {
        TimeLockMerkleDropH14 vault = TimeLockMerkleDropH14(payable(msg.sender));
        (bool returned,) = msg.sender.call{value: 1}("");
        require(returned);
        (bool ok, bytes memory reason) =
            msg.sender.call(abi.encodeCall(vault.sweepAfterExpiry, (payable(address(this)))));
        require(!ok && bytes4(reason) == ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
    }
}

contract SweepTest is DropTestBase {
    event Swept(address indexed to, uint256 amount);

    function testOwnerCannotSweepBeforeOrDuringWindow() public {
        deposit(2 ether);
        vm.warp(START - 1);
        expectSweepRevert(OWNER, BOB, TimeLockMerkleDropH14.NotExpired.selector);
        vm.warp(START);
        expectSweepRevert(OWNER, BOB, TimeLockMerkleDropH14.NotExpired.selector);
        vm.warp(END - 1);
        expectSweepRevert(OWNER, BOB, TimeLockMerkleDropH14.NotExpired.selector);
        assert(address(drop).balance == 2 ether);
    }

    function testOnlyOwnerCanSweepAtExpiryAndLater() public {
        deposit(1 ether);
        vm.warp(END);
        expectSweepRevert(address(this), BOB, TimeLockMerkleDropH14.NotOwner.selector);
        expectSweepRevert(ALICE, ALICE, TimeLockMerkleDropH14.NotOwner.selector);
        vm.warp(END + 1);
        expectSweepRevert(BOB, OWNER, TimeLockMerkleDropH14.NotOwner.selector);
        assert(address(drop).balance == 1 ether);
    }

    function testClaimAndSweepKeepRecordsSeparateFromETH() public {
        deposit(1 ether);
        vm.warp(START);
        vm.deal(ALICE, 1 wei);
        vm.prank(ALICE);
        (bool paid,) = address(drop).call{value: 1}(abi.encodeCall(drop.claim, (14, ROOT, new bytes32[](0))));
        assert(!paid && !drop.isClaimed(14));
        vm.prank(ALICE);
        drop.claim(14, ROOT, new bytes32[](0));
        assert(ALICE.balance == 1 wei && address(drop).balance == 1 ether);

        vm.warp(END);
        uint256 before = BOB.balance;
        vm.expectEmit(true, false, false, true, address(drop));
        emit Swept(BOB, 1 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(BOB));
        assert(BOB.balance == before + 1 ether && address(drop).balance == 0);
        checkRecord(14, ALICE, ROOT, START);
        assert(drop.totalSupply() == 0);
    }

    function testInvalidRecipientsAndFailedTransferPreserveBalanceForRetry() public {
        vm.warp(END);
        deposit(1 ether);
        expectSweepRevert(OWNER, address(0), TimeLockMerkleDropH14.InvalidRecipient.selector);
        expectSweepRevert(OWNER, address(drop), TimeLockMerkleDropH14.InvalidRecipient.selector);
        // The test contract has no payable receive function.
        expectSweepRevert(OWNER, address(this), TimeLockMerkleDropH14.SweepFailed.selector);
        assert(address(drop).balance == 1 ether);
        uint256 before = ALICE.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(ALICE));
        assert(ALICE.balance == before + 1 ether && address(drop).balance == 0);
    }

    function testReentryBlockedEvenWhenRecipientIsOwner() public {
        deposit(1 ether);
        vm.warp(END);
        vm.etch(OWNER, type(ReenteringOwner).runtimeCode);
        uint256 before = OWNER.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(OWNER));
        assert(OWNER.balance == before + 1 ether - 1 && address(drop).balance == 1);

        // The guard is released on return and the one wei sent back remains recoverable.
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(BOB));
        assert(address(drop).balance == 0);
    }

    function testFuzz_FullBalanceAndLateDeposits(uint96 a, uint96 b, uint32 delay) public {
        deposit(a);
        vm.warp(END + uint256(delay));
        uint256 before = ALICE.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(ALICE));
        assert(ALICE.balance == before + a && address(drop).balance == 0);
        // An empty sweep does not invoke the recipient.
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(this)));
        deposit(b);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(ALICE));
        assert(ALICE.balance == before + a + b && address(drop).balance == 0);
    }

    function expectSweepRevert(address caller, address recipient, bytes4 reason) private {
        vm.expectRevert(reason);
        vm.prank(caller);
        drop.sweepAfterExpiry(payable(recipient));
    }

    function deposit(uint256 amount) private {
        vm.deal(address(this), amount);
        (bool ok,) = address(drop).call{value: amount}("");
        assert(ok);
    }
}
