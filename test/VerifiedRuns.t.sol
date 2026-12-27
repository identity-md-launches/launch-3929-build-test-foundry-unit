// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {MasterScoreboardHook, ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {MockArtRung, MockSoundRung, MockRung} from "../src/mocks/MockRungs.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";

/// @dev Scores count only when the direct key signed them for the minting wallet, and the open
///      mock sources come in a fixed quantity.
contract VerifiedRunsTest is Test, RehearsalKey {
    bytes32 private constant RUN = keccak256("alice canonical replay");

    ScoreboardHook private hook;
    MasterScoreboardHook private launched;
    MockArtRung private art;
    MockSoundRung private sound;
    address private alice;
    address private mallory;

    function setUp() public {
        vm.chainId(11_155_111);
        alice = makeAddr("Alice");
        mallory = makeAddr("Mallory");
        art = new MockArtRung();
        sound = new MockSoundRung();
        hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        launched = new MasterScoreboardHook(address(art), address(sound));
    }

    function _source(MockRung rung, address player) private returns (uint256) {
        vm.prank(player);
        return rung.mint();
    }

    function _refused(ScoreboardHook board, address player, uint8 level, uint256 score, bytes32 replay, MockRung rung)
        private
    {
        uint256 token = _source(rung, player);
        vm.expectRevert(HouseCollections.ScoreNotAttested.selector);
        vm.prank(player);
        board.scoreboardMint(level, score, replay, "x", address(rung), token);
        assertEq(board.sourceReceipt(address(rung), token), 0);
    }

    function test_launchedHookRefusesSelfChosenScores() public {
        for (uint256 i = 1; i <= 40; ++i) {
            address sybil = address(uint160(0x100000 + i));
            _refused(launched, sybil, 6, type(uint256).max, keccak256(abi.encode("sybil", i)), art);
            assertFalse(launched.isQualifiedTopScorer(sybil));
            assertEq(launched.bestReceiptId(sybil), 0);
        }
        assertEq(launched.totalSupply(), 0);
        assertEq(launched.qualifiedCount(), 0);
        assertEq(launched.liveCutoff(), 0);
    }

    function test_launchedHookAcceptsOnlyTheDirectKey() public {
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("VerifiedScore(address player,uint8 level,uint256 score,bytes32 replayHash)"),
                alice,
                uint8(6),
                uint256(9000),
                RUN
            )
        );
        bytes32 domain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("Master Scoreboard Counter"),
                keccak256("1"),
                uint256(11_155_111),
                address(launched)
            )
        );
        bytes32 digest = keccak256(abi.encodePacked(hex"1901", domain, structHash));
        assertEq(launched.scoreDigest(alice, 6, 9000, RUN), digest);
        assertEq(launched.collectionAuthority(), 0x293a101C65A367263141E0F354f1c6fCD190CEf3);

        bytes memory wrongSigner = _sign(digest);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        launched.attestScore(alice, 6, 9000, RUN, wrongSigner);
        vm.expectRevert(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureLength.selector, 0));
        launched.attestScore(alice, 6, 9000, RUN, "");
        assertFalse(launched.isScoreAttested(alice, 6, 9000, RUN));
        _refused(launched, alice, 6, 9000, RUN, art);
    }

    function test_copiedPendingRunIsRefusedAndTheAuthorRecordsIt() public {
        uint256 a = _source(art, alice);
        _attest(hook, alice, 6, 9000, RUN);
        // Mallory sees Alice's pending mint and submits the same run first with a source of her own.
        _refused(hook, mallory, 6, 9000, RUN, sound);
        // Burning the run with a different score is refused as well.
        _refused(hook, mallory, 6, 0, RUN, sound);
        assertEq(hook.replayReceipt(RUN), 0);
        assertEq(hook.bestReceiptId(mallory), 0);
        assertFalse(hook.isQualifiedTopScorer(mallory));

        vm.prank(alice);
        uint256 id = hook.scoreboardMint(6, 9000, RUN, "ein:alice-run", address(art), a);
        assertEq(hook.ownerOf(hook.replayReceipt(RUN)), alice);
        assertEq(hook.bestReceiptId(alice), id);
        assertEq(hook.bestScore(alice), 9000);
        assertTrue(hook.isQualifiedTopScorer(alice));
    }

    function test_playerCannotRaiseOrMoveAnAttestedScore() public {
        _attest(hook, alice, 3, 500, RUN);
        _refused(hook, alice, 3, 501, RUN, art);
        _refused(hook, alice, 3, type(uint256).max, RUN, art);
        _refused(hook, alice, 4, 500, RUN, art);
        _refused(hook, alice, 3, 500, keccak256("another run"), art);
        assertEq(hook.totalSupply(), 0);
    }

    function test_relayIsOpenAndRepeatable() public {
        bytes memory certificate = _sign(hook.scoreDigest(alice, 2, 77, RUN));
        assertFalse(hook.isScoreAttested(alice, 2, 77, RUN));
        vm.recordLogs();
        vm.expectEmit(true, true, false, true, address(hook));
        emit HouseCollections.ScoreAttested(alice, RUN, 2, 77);
        vm.prank(mallory);
        hook.attestScore(alice, 2, 77, RUN, certificate);
        // A second relay neither fails nor records anything new.
        vm.prank(alice);
        hook.attestScore(alice, 2, 77, RUN, certificate);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 emitted;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(hook)) ++emitted;
        }
        assertEq(emitted, 1);
        assertTrue(hook.isScoreAttested(alice, 2, 77, RUN));
        assertFalse(hook.isScoreAttested(mallory, 2, 77, RUN));
        assertEq(hook.totalSupply(), 0);
    }

    function test_certificateBindsStatementHookChainAndCanonicalForm() public {
        bytes32 digest = hook.scoreDigest(alice, 2, 77, RUN);
        bytes memory certificate = _sign(digest);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.attestScore(mallory, 2, 77, RUN, certificate);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.attestScore(alice, 3, 77, RUN, certificate);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.attestScore(alice, 2, 78, RUN, certificate);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.attestScore(alice, 2, 77, keccak256("other"), certificate);

        ScoreboardHook another = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        another.attestScore(alice, 2, 77, RUN, certificate);

        // A collection certificate is a different statement and cannot stand in for a run.
        bytes memory collectionCertificate = _sign(hook.collectionDigest(alice));
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.attestScore(alice, 2, 77, RUN, collectionCertificate);

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(REHEARSAL_KEY, digest);
        bytes32 flipped = bytes32(SECP256K1_ORDER - uint256(s));
        vm.expectRevert(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureS.selector, flipped));
        hook.attestScore(alice, 2, 77, RUN, abi.encodePacked(r, flipped, v == 27 ? uint8(28) : uint8(27)));

        vm.chainId(1);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.attestScore(alice, 2, 77, RUN, certificate);
        assertFalse(hook.isScoreAttested(alice, 2, 77, RUN));
        vm.chainId(11_155_111);
        hook.attestScore(alice, 2, 77, RUN, certificate);
        assertTrue(hook.isScoreAttested(alice, 2, 77, RUN));
    }

    function testFuzz_onlyTheExactAttestedRunMints(
        address other,
        uint8 rawLevel,
        uint256 score,
        bytes32 replay,
        uint256 change,
        uint8 field
    ) public {
        vm.assume(replay != bytes32(0) && uint160(other) > 0xffff && other.code.length == 0 && other != alice);
        uint8 level = 1 + rawLevel % 6;
        change = bound(change, 1, type(uint256).max);
        _attest(hook, alice, level, score, replay);

        address caller = alice;
        uint8 tryLevel = level;
        uint256 tryScore = score;
        bytes32 tryReplay = replay;
        if (field % 4 == 0) caller = other;
        else if (field % 4 == 1) tryLevel = 1 + (level + uint8(change % 5)) % 6;
        else if (field % 4 == 2) tryScore = score ^ change;
        else tryReplay = replay ^ bytes32(change);
        if (tryReplay == bytes32(0)) tryReplay = bytes32(uint256(1));
        vm.assume(caller != alice || tryLevel != level || tryScore != score || tryReplay != replay);

        _refused(hook, caller, tryLevel, tryScore, tryReplay, art);
        assertEq(hook.totalSupply(), 0);
        assertEq(hook.qualifiedCount(), 0);

        uint256 token = _source(sound, alice);
        vm.prank(alice);
        assertEq(hook.scoreboardMint(level, score, replay, "x", address(sound), token), 1);
        assertEq(hook.bestScore(alice), score);
        assertTrue(hook.isQualifiedTopScorer(alice));
    }

    function test_mockRungsStopAtTheirLimit() public {
        uint256 limit = art.MOCK_SUPPLY_LIMIT();
        vm.startPrank(mallory);
        for (uint256 i = 1; i <= limit; ++i) {
            assertEq(art.mint(), i);
        }
        vm.expectRevert(MockRung.MockSupplyExhausted.selector);
        art.mint();
        vm.stopPrank();
        assertEq(art.totalSupply(), limit);
        assertEq(art.balanceOf(mallory), limit);
        // The other rung has its own allowance.
        assertEq(_source(sound, alice), 1);
    }

    function test_mockSourcesCoverTheExerciseAndLeaveTheReceiptsToTheHouse() public view {
        uint256 limit = art.MOCK_SUPPLY_LIMIT();
        assertEq(sound.MOCK_SUPPLY_LIMIT(), limit);
        // Enough for an over-capacity run, and at most 7% of the receipts between both mocks.
        assertGt(2 * limit, hook.TOP_SCORER_CAP() + 4);
        assertLe(2 * limit * 100, 7 * hook.MAX_SUPPLY());
    }
}
