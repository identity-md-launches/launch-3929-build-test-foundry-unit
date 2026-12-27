// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {MockArtRung, MockSoundRung, MockRung} from "../src/mocks/MockRungs.sol";

/// @dev Track both sides of redemption from issuance. Owners are indices in the same four-wallet
/// population, so every balance on all three ERC-721 ledgers can be reconstructed after each call.
contract LedgerActions is Test, RehearsalKey {
    struct Source {
        uint256 rung;
        uint256 tokenId;
        uint256 owner;
        uint256 receiptId;
    }

    struct TrackedReceipt {
        uint256 player;
        uint256 owner;
        address approved;
    }

    ScoreboardHook private immutable hook;
    MockRung[2] private rungs;
    address[4] private players;
    uint256[2] private issued;
    Source[] private sources;
    TrackedReceipt[] private receipts;

    constructor(ScoreboardHook hook_, MockRung art, MockRung sound) {
        hook = hook_;
        rungs = [art, sound];
        players = [makeAddr("Ada"), makeAddr("Ben"), makeAddr("Cal"), makeAddr("Dee")];
    }

    function mintSource(uint256 who, bool sound) public {
        uint256 owner = who % players.length;
        uint256 rung = sound ? 1 : 0;
        vm.prank(players[owner]);
        uint256 id = rungs[rung].mint();
        assertEq(id, ++issued[rung]);
        sources.push(Source(rung, id, owner, 0));
    }

    function transferSource(uint256 pick, uint256 to) external {
        Source storage s = sources[pick % sources.length];
        uint256 next = to % players.length;
        MockRung rung = rungs[s.rung];
        vm.prank(players[s.owner]);
        rung.transferFrom(players[s.owner], players[next], s.tokenId);
        s.owner = next;
        if (s.receiptId != 0) {
            // Changing hands must never refresh a spent source, even if the receipt also moved.
            bytes32 fresh = _replay(receipts.length + 1);
            vm.prank(players[next]);
            vm.expectRevert(ScoreboardHook.SourceAlreadyRedeemed.selector);
            hook.scoreboardMint(1, 1, fresh, "retry", address(rung), s.tokenId);
            assertEq(hook.replayReceipt(fresh), 0);
        }
    }

    function _unspent(uint256 pick) private returns (Source storage s) {
        s = sources[pick % sources.length];
        if (s.receiptId != 0) {
            mintSource(s.owner, s.rung == 1);
            s = sources[sources.length - 1];
        }
    }

    function operatorAttempt(uint256 pick, uint256 offset) external {
        Source storage s = _unspent(pick);
        MockRung rung = rungs[s.rung];
        address owner = players[s.owner];
        address operator = players[(s.owner + bound(offset, 1, players.length - 1)) % players.length];
        bytes32 fresh = _replay(receipts.length + 1);
        vm.prank(owner);
        rung.setApprovalForAll(operator, true);
        // Even with a run signed for the operator, an approved operator is not the source owner.
        _attest(hook, operator, 6, 100, fresh);
        vm.prank(operator, owner);
        vm.expectRevert(HouseCollections.NotSourceOwner.selector);
        hook.scoreboardMint(6, 100, fresh, "operator", address(rung), s.tokenId);
        assertEq(hook.replayReceipt(fresh), 0);
        vm.prank(owner);
        rung.setApprovalForAll(operator, false);
    }

    function _replay(uint256 id) private pure returns (bytes32) {
        return keccak256(abi.encode("ledger run", id));
    }

    function redeem(uint256 pick, uint8 rawLevel, uint256 score) external {
        Source storage s = _unspent(pick);
        uint256 id = receipts.length + 1;
        uint8 level = 1 + rawLevel % 6;
        _attest(hook, players[s.owner], level, score, _replay(id));
        vm.prank(players[s.owner]);
        uint256 actual = hook.scoreboardMint(level, score, _replay(id), "ein:ledger", address(rungs[s.rung]), s.tokenId);
        assertEq(actual, id);
        s.receiptId = id;
        receipts.push(TrackedReceipt(s.owner, s.owner, address(0)));
    }

    /// @dev The owner of an unspent source sends a run nobody signed for them: either a self-chosen
    ///      score, a signed run raised by one point, or a run the direct key signed for another wallet.
    function unsignedAttempt(uint256 pick, uint256 score, uint256 mode, uint256 offset) external {
        Source storage s = _unspent(pick);
        address owner = players[s.owner];
        bytes32 fresh = _replay(receipts.length + 1);
        score = bound(score, 0, type(uint256).max - 1);
        mode %= 3;
        if (mode == 1) {
            _attest(hook, owner, 3, score, fresh);
            ++score;
        } else if (mode == 2) {
            address author = players[(s.owner + bound(offset, 1, players.length - 1)) % players.length];
            _attest(hook, author, 3, score, fresh);
        }
        vm.prank(owner);
        vm.expectRevert(HouseCollections.ScoreNotAttested.selector);
        hook.scoreboardMint(3, score, fresh, "unsigned", address(rungs[s.rung]), s.tokenId);
        assertEq(hook.replayReceipt(fresh), 0);
        assertEq(hook.sourceReceipt(address(rungs[s.rung]), s.tokenId), 0);
    }

    function approveReceipt(uint256 pick, uint256 offset, bool revoke) external {
        uint256 index = pick % receipts.length;
        TrackedReceipt storage r = receipts[index];
        address delegate = players[(r.owner + bound(offset, 1, players.length - 1)) % players.length];
        address next = revoke ? address(0) : delegate;
        vm.prank(players[r.owner]);
        hook.approve(next, index + 1);
        r.approved = next;
    }

    function transferReceipt(uint256 pick, uint256 to) external {
        uint256 index = pick % receipts.length;
        TrackedReceipt storage r = receipts[index];
        address owner = players[r.owner];
        uint256 next = to % players.length;
        address sender = r.approved == address(0) ? owner : r.approved;
        vm.prank(sender);
        hook.safeTransferFrom(owner, players[next], index + 1);
        r.owner = next;
        r.approved = address(0);
    }

    function unauthorizedTransfer(uint256 pick) external {
        uint256 index = pick % receipts.length;
        TrackedReceipt memory r = receipts[index];
        address other = players[(r.owner + 1) % players.length];
        if (other == r.approved) other = players[(r.owner + 2) % players.length];
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, other, index + 1));
        hook.transferFrom(players[r.owner], other, index + 1);
    }

    function checkSources() external view {
        uint256[4][2] memory balances;
        uint256 spent;
        for (uint256 i; i < sources.length; ++i) {
            Source memory s = sources[i];
            MockRung rung = rungs[s.rung];
            ++balances[s.rung][s.owner];
            assertEq(rung.ownerOf(s.tokenId), players[s.owner]);
            assertEq(hook.sourceReceipt(address(rung), s.tokenId), s.receiptId);
            if (s.receiptId != 0) ++spent;
        }
        assertEq(spent, receipts.length);
        for (uint256 i; i < rungs.length; ++i) {
            uint256 total;
            for (uint256 j; j < players.length; ++j) {
                uint256 balance = rungs[i].balanceOf(players[j]);
                assertEq(balance, balances[i][j]);
                total += balance;
            }
            assertEq(rungs[i].totalSupply(), total);
            assertEq(total, issued[i]);
        }
    }

    function checkReceipts() external view {
        uint256[4] memory balances;
        bool[4] memory played;
        for (uint256 i; i < receipts.length; ++i) {
            TrackedReceipt memory r = receipts[i];
            ++balances[r.owner];
            played[r.player] = true;
            assertEq(hook.ownerOf(i + 1), players[r.owner]);
            assertEq(hook.getApproved(i + 1), r.approved);
            assertEq(hook.receiptOf(i + 1).player, players[r.player]);
            assertEq(hook.replayReceipt(_replay(i + 1)), i + 1);
        }
        uint256 total;
        uint256 leaders;
        for (uint256 i; i < players.length; ++i) {
            uint256 balance = hook.balanceOf(players[i]);
            assertEq(balance, balances[i]);
            total += balance;
            // With vacancies, everyone who has played qualifies regardless of current holdings.
            assertEq(hook.isQualifiedTopScorer(players[i]), played[i]);
            if (played[i]) ++leaders;
        }
        assertEq(hook.qualifiedCount(), leaders);
        assertEq(total, receipts.length);
        assertEq(hook.totalSupply(), total);
        assertEq(hook.masterNFT().masterCount(), total);
    }
}

contract LedgerInvariantTest is Test, RehearsalKey {
    LedgerActions private actions;

    function setUp() public {
        vm.chainId(11_155_111);
        MockArtRung art = new MockArtRung();
        MockSoundRung sound = new MockSoundRung();
        ScoreboardHook hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        actions = new LedgerActions(hook, art, sound);
        // Both collections start at token 1, with one spent and one still redeemable.
        actions.mintSource(0, false);
        actions.mintSource(1, true);
        actions.redeem(0, 0, 0);
        bytes4[] memory selectors = new bytes4[](8);
        selectors[0] = actions.mintSource.selector;
        selectors[1] = actions.transferSource.selector;
        selectors[2] = actions.redeem.selector;
        selectors[3] = actions.operatorAttempt.selector;
        selectors[4] = actions.approveReceipt.selector;
        selectors[5] = actions.transferReceipt.selector;
        selectors[6] = actions.unauthorizedTransfer.selector;
        selectors[7] = actions.unsignedAttempt.selector;
        targetContract(address(actions));
        targetSelector(FuzzSelector(address(actions), selectors));
    }

    function invariant_sourceBalancesAndRedemptionsFollowEachToken() public view {
        actions.checkSources();
    }

    function invariant_receiptsConserveSupplyAndKeepCreditWithPlayers() public view {
        actions.checkReceipts();
    }
}
