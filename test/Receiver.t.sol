// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {MockArtRung, MockSoundRung} from "../src/mocks/MockRungs.sol";

contract ReceiverTest is Test, IERC721Receiver, RehearsalKey {
    error ReceiptRefused();

    ScoreboardHook internal hook;
    MockArtRung internal art;
    bytes32 internal constant FIRST = keccak256("first");
    bytes32 internal constant SECOND = keccak256("second");
    bool internal refuse;
    bool internal blocked;

    function setUp() public {
        art = new MockArtRung();
        hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(new MockSoundRung()));
        art.mint();
        art.mint();
        _attest(hook, address(this), 1, 10, FIRST);
        _attest(hook, address(this), 6, 20, SECOND);
    }

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        if (msg.sender == address(hook)) {
            if (refuse) revert ReceiptRefused();
            assertEq(hook.ownerOf(id), address(this));
            assertEq(hook.totalSupply(), id);
            assertEq(hook.sourceReceipt(address(art), id), id);
            assertEq(hook.bestReceiptId(address(this)), id);
            assertTrue(hook.isQualifiedTopScorer(address(this)));
            if (id == 1) {
                // Fresh source AND fresh replay, so the guard is the only reason for failure.
                try hook.scoreboardMint(6, 20, SECOND, "two", address(art), 2) {
                    revert("re-entered mint");
                } catch (bytes memory reason) {
                    assertEq(reason, abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector));
                    blocked = true;
                }
            }
        }
        return IERC721Receiver.onERC721Received.selector;
    }

    function test_receiverSeesSettledBoardAndCannotReenter() public {
        hook.scoreboardMint(1, 10, FIRST, "one", address(art), 1);
        assertTrue(blocked);
        assertEq(hook.totalSupply(), 1);
        assertEq(hook.replayReceipt(SECOND), 0);
        assertEq(hook.sourceReceipt(address(art), 2), 0);
        hook.scoreboardMint(6, 20, SECOND, "two", address(art), 2);
        assertEq(hook.totalSupply(), 2);
        assertEq(hook.bestScore(address(this)), 20);
        assertEq(hook.qualifiedCount(), 1);
    }

    function test_refusalRollsBackBothContractsAndAllowsRetry() public {
        refuse = true;
        vm.expectRevert(ReceiptRefused.selector);
        hook.scoreboardMint(1, 10, FIRST, "one", address(art), 1);
        assertEq(hook.masterNFT().masterCount(), 0);
        assertEq(hook.replayReceipt(FIRST), 0);
        assertEq(hook.sourceReceipt(address(art), 1), 0);
        assertEq(hook.balanceOf(address(this)), 0);
        assertEq(hook.bestScore(address(this)), 0);
        assertEq(hook.bestReceiptId(address(this)), 0);
        assertEq(hook.qualifiedCount(), 0);
        assertFalse(hook.isQualifiedTopScorer(address(this)));
        refuse = false;
        assertEq(hook.scoreboardMint(1, 10, FIRST, "one", address(art), 1), 1);
    }
}
