// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {DeploySepolia, RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {MasterCountNFT} from "../src/MasterCountNFT.sol";
import {MasterScoreboardHook, ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {MockArtRung, MockSoundRung} from "../src/mocks/MockRungs.sol";

contract DeploymentTest is Test, RehearsalKey {
    DeploySepolia internal plan;

    function setUp() public {
        plan = new DeploySepolia();
    }

    function test_wrongChainRejected() public {
        vm.chainId(1);
        vm.expectRevert(DeploySepolia.WrongChain.selector);
        plan.run();
    }

    function test_sepoliaBundle() public {
        vm.chainId(11_155_111);
        vm.prank(makeAddr("script caller"));
        (MockArtRung art, MockSoundRung sound, MasterScoreboardHook hook) = plan.run();
        assertTrue(hook.registeredCollection(address(art)));
        assertTrue(hook.registeredCollection(address(sound)));
        assertEq(hook.totalSupply(), 0);
        assertEq(hook.collectionAuthority(), 0x293a101C65A367263141E0F354f1c6fCD190CEf3);
        assertEq(address(hook.masterNFT()), vm.computeCreateAddress(address(hook), 1));
        assertEq(MasterCountNFT(address(hook.masterNFT())).scoreboard(), address(hook));
        assertLt(address(hook).code.length, 24_577);
        assertLt(address(hook.masterNFT()).code.length, 24_577);
    }

    function test_rehearsalNeedsSepoliaToo() public {
        vm.chainId(1);
        vm.expectRevert(DeploySepolia.WrongChain.selector);
        plan.rehearse();
    }

    function test_scriptOverCapacityAndReentry() public {
        vm.chainId(11_155_111);
        (uint256 mints, uint256 leaders, uint256 cutoff) = plan.rehearse();
        assertEq(mints, 3004);
        assertEq(leaders, 3000);
        assertEq(cutoff, 4);
    }

    function test_constructorRejectsZeroAndDuplicateRungs() public {
        address first = address(new MockArtRung());
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.InvalidCollection.selector, address(0)));
        new MasterScoreboardHook(first, address(0));
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.AlreadyRegistered.selector, first));
        new MasterScoreboardHook(first, first);
    }

    function test_predictedEmptyChainAddressesCheckedAtUse() public {
        address first = makeAddr("future rung");
        address second = makeAddr("another future rung");
        MasterScoreboardHook launched = new MasterScoreboardHook(first, second);
        assertTrue(launched.registeredCollection(first) && launched.registeredCollection(second));
        ScoreboardHook hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), first, second);
        _attest(hook, address(this), 1, 1, keccak256("test"));
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.InvalidCollection.selector, first));
        hook.scoreboardMint(1, 1, keccak256("test"), "p", first, 0);
        assertEq(hook.totalSupply(), 0);
    }
}
