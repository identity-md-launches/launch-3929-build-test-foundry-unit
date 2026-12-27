// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {MockArtRung, MockSoundRung, MockRung} from "../src/mocks/MockRungs.sol";

uint256 constant FIXED_PLAYERS = 2996;
uint256 constant CONTESTED = 4;
uint256 constant PLAYERS = 9;

/// @dev Keep a receipt journal and rank the players by pairwise comparison, independent of the heap.
contract ScoreActions is Test, RehearsalKey {
    struct Entry {
        address player;
        address owner;
        address collection;
        uint256 token;
        bytes32 replay;
        uint256 score;
        uint8 level;
    }

    ScoreboardHook private immutable board;
    MockRung private immutable art;
    MockRung private immutable sound;
    Entry[] private journal;
    uint256[PLAYERS] private scores;
    uint256[PLAYERS] private bestIds;

    constructor(ScoreboardHook board_, MockRung art_, MockRung sound_) {
        board = board_;
        art = art_;
        sound = sound_;
    }

    function _player(uint256 index) private pure returns (address) {
        return address(bytes20(keccak256(abi.encode("contestant", index))));
    }

    function play(uint256 seed, uint256 points, uint8 stage, bool useSound) public {
        uint256 index = seed % PLAYERS;
        address player = _player(index);
        MockRung rung = useSound ? sound : art;
        // A small score domain deliberately produces equal scores and repeated personal bests.
        uint256 score = points % 16;
        uint8 level = 1 + stage % 6;
        uint256 expectedId = FIXED_PLAYERS + journal.length + 1;
        bytes32 replay = keccak256(abi.encode("play", player, expectedId));
        vm.startPrank(player);
        uint256 token = rung.mint();
        _attest(board, player, level, score, replay);
        uint256 id = board.scoreboardMint(level, score, replay, "ein:move", address(rung), token);
        vm.stopPrank();
        assertEq(id, expectedId);
        journal.push(Entry(player, player, address(rung), token, replay, score, level));
        if (bestIds[index] == 0 || score > scores[index]) {
            scores[index] = score;
            bestIds[index] = id;
        }
    }

    function moveReceipt(uint256 seed, uint256 to) external {
        if (journal.length == 0) play(seed, 1, 0, true);
        uint256 offset = seed % journal.length;
        Entry storage entry = journal[offset];
        address next = _player(to % PLAYERS);
        vm.prank(entry.owner);
        board.transferFrom(entry.owner, next, FIXED_PLAYERS + offset + 1);
        entry.owner = next;
    }

    function attemptDuplicate(uint256 seed, bool copyReplay) external {
        if (journal.length == 0) play(seed, 0, 0, false);
        Entry memory entry = journal[seed % journal.length];
        if (copyReplay) {
            address other = _player((seed % PLAYERS + 1) % PLAYERS);
            vm.startPrank(other);
            uint256 fresh = sound.mint();
            vm.expectRevert(ScoreboardHook.ReplayAlreadyUsed.selector);
            board.scoreboardMint(6, type(uint256).max, entry.replay, "copy", address(sound), fresh);
            vm.stopPrank();
            assertEq(board.sourceReceipt(address(sound), fresh), 0);
        } else {
            bytes32 fresh = keccak256(abi.encode("duplicate", seed));
            vm.prank(entry.player);
            vm.expectRevert(ScoreboardHook.SourceAlreadyRedeemed.selector);
            board.scoreboardMint(1, type(uint256).max, fresh, "redo", entry.collection, entry.token);
            assertEq(board.replayReceipt(fresh), 0);
        }
    }

    /// @dev A source owner with no attestation, or with one issued to another wallet, changes nothing.
    function spam(uint256 seed, uint256 points, bool copyPending) external {
        address player = _player(seed % PLAYERS);
        bytes32 replay = keccak256(abi.encode("spam", seed, points, journal.length));
        if (copyPending) _attest(board, _player((seed % PLAYERS + 1) % PLAYERS), 6, points, replay);
        vm.startPrank(player);
        uint256 fresh = sound.mint();
        vm.expectRevert(HouseCollections.ScoreNotAttested.selector);
        board.scoreboardMint(6, points, replay, "spam", address(sound), fresh);
        vm.stopPrank();
        assertEq(board.replayReceipt(replay), 0);
        assertEq(board.sourceReceipt(address(sound), fresh), 0);
    }

    function checkJournal() external view {
        assertEq(board.totalSupply(), FIXED_PLAYERS + journal.length);
        assertEq(board.masterNFT().masterCount(), FIXED_PLAYERS + journal.length);
        for (uint256 i; i < journal.length; ++i) {
            Entry memory entry = journal[i];
            uint256 id = FIXED_PLAYERS + i + 1;
            assertEq(board.ownerOf(id), entry.owner);
            assertEq(board.replayReceipt(entry.replay), id);
            assertEq(board.sourceReceipt(entry.collection, entry.token), id);
            ScoreboardHook.Receipt memory receipt = board.receiptOf(id);
            assertEq(receipt.player, entry.player);
            assertEq(receipt.score, entry.score);
            assertEq(receipt.level, entry.level);
            assertEq(receipt.replayHash, entry.replay);
            assertEq(receipt.pointer, "ein:move");
            assertEq(receipt.sourceCollection, entry.collection);
            assertEq(receipt.sourceTokenId, entry.token);
        }
    }

    function checkRanking() external view {
        uint256 winners;
        uint256 cutoff;
        for (uint256 i; i < PLAYERS; ++i) {
            address player = _player(i);
            assertEq(board.bestScore(player), scores[i]);
            assertEq(board.bestReceiptId(player), bestIds[i]);
            if (bestIds[i] == 0) {
                assertFalse(board.isQualifiedTopScorer(player));
                continue;
            }
            uint256 ahead;
            for (uint256 j; j < PLAYERS; ++j) {
                if (bestIds[j] == 0) continue;
                bool earlierTie = scores[j] == scores[i] && bestIds[j] < bestIds[i];
                if (scores[j] > scores[i] || earlierTie) ++ahead;
            }
            assertEq(board.isQualifiedTopScorer(player), ahead < CONTESTED);
            if (ahead < CONTESTED) ++winners;
            if (ahead == CONTESTED - 1) {
                cutoff = scores[i];
                assertEq(board.leaderAt(1), player);
            }
        }
        assertEq(board.qualifiedCount(), FIXED_PLAYERS + winners);
        assertEq(board.liveCutoff(), cutoff);
    }
}

contract ScoreboardInvariantTest is Test, RehearsalKey {
    ScoreboardHook private board;
    MockArtRung private art;
    ScoreActions private actions;
    mapping(address => bool) private seen;

    function setUp() public {
        art = new MockArtRung();
        MockSoundRung sound = new MockSoundRung();
        board = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        // Fill all but four real slots above every randomized score. No reduced-cap implementation.
        for (uint256 i; i < FIXED_PLAYERS; ++i) {
            bytes32 replay = keccak256(abi.encode("fixed player", i));
            address player = address(bytes20(replay));
            vm.startPrank(player);
            uint256 token = art.mint();
            _attest(board, player, 1, 100 + i, replay);
            board.scoreboardMint(1, 100 + i, replay, "ein:fixed", address(art), token);
            vm.stopPrank();
        }
        actions = new ScoreActions(board, art, sound);
        bytes4[] memory selectors = new bytes4[](4);
        selectors[0] = ScoreActions.play.selector;
        selectors[1] = ScoreActions.moveReceipt.selector;
        selectors[2] = ScoreActions.attemptDuplicate.selector;
        selectors[3] = ScoreActions.spam.selector;
        targetSelector(FuzzSelector(address(actions), selectors));
        targetContract(address(actions));
    }

    function invariant_countOwnershipAndUniqueRedemptionsMatchJournal() public view {
        actions.checkJournal();
    }

    function invariant_topScorersMatchIndependentRanking() public view {
        actions.checkRanking();
    }

    function test_tiesImprovementReplacementAndSlotUniqueness() public {
        address[5] memory players;
        for (uint256 i; i < players.length; ++i) {
            players[i] = address(bytes20(keccak256(abi.encode("tied", i))));
            _score(players[i], 20);
        }
        assertEq(board.leaderAt(1), players[3]);
        assertFalse(board.isQualifiedTopScorer(players[4]));
        emit log_named_uint("Gas for seated improvement", _score(players[3], type(uint256).max));
        assertEq(board.leaderAt(1), players[2]);
        emit log_named_uint("Gas for challenger", _score(players[4], type(uint256).max));
        assertFalse(board.isQualifiedTopScorer(players[2]));
        assertTrue(board.isQualifiedTopScorer(players[4]));
        assertEq(board.leaderAt(1), players[1]);
        assertEq(board.liveCutoff(), 20);
        assertEq(board.qualifiedCount(), 3000);
        for (uint256 i = 1; i <= 3000; ++i) {
            address player = board.leaderAt(i);
            assertTrue(board.isQualifiedTopScorer(player));
            assertFalse(seen[player]);
            seen[player] = true;
        }
    }

    function _score(address player, uint256 score) private returns (uint256 used) {
        bytes memory pointer = new bytes(256);
        for (uint256 i; i < pointer.length; ++i) {
            pointer[i] = "p";
        }
        vm.startPrank(player);
        uint256 token = art.mint();
        bytes32 replay = keccak256(abi.encode(player, token));
        _attest(board, player, 1, score, replay);
        uint256 beforeCall = gasleft();
        board.scoreboardMint(1, score, replay, string(pointer), address(art), token);
        used = beforeCall - gasleft();
        vm.stopPrank();
        assertLt(used, 1_200_000);
    }
}
