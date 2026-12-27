// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {MasterScoreboardHook, ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook} from "../script/DeploySepolia.s.sol";
import {MockArtRung, MockSoundRung} from "../src/mocks/MockRungs.sol";

/// @dev Exercise the deployed registry logic with a local signer, separately from the fixed launch key.
contract RegistryHarness is HouseCollections {
    constructor(address authority, address first, address second) HouseCollections(authority, first, second) {}

    function verify(address collection, uint256 tokenId) external view {
        _verifySource(collection, tokenId);
    }
}

contract ZeroBasedRung is ERC721 {
    constructor(address player) ERC721("Zero-based", "ZERO") {
        _mint(player, 0);
    }
}

contract OwnerOnly {
    function ownerOf(uint256) external view returns (address) {
        return msg.sender;
    }
}

contract HouseCollectionsTest is Test {
    address internal issuer;
    uint256 internal issuerKey;
    address internal art;
    address internal sound;
    address internal extra;
    address internal player;
    RegistryHarness internal registry;

    function setUp() public {
        vm.chainId(11_155_111);
        (issuer, issuerKey) = makeAddrAndKey("fixture issuer");
        player = makeAddr("player");
        art = address(new MockArtRung());
        sound = address(new MockSoundRung());
        extra = address(new ZeroBasedRung(player));
        registry = new RegistryHarness(issuer, art, sound);
    }

    function _certificate(bytes32 digest) private view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(issuerKey, digest);
        return abi.encodePacked(r, s, v);
    }

    function test_anyoneMayRelayOnceAndOwnerOfTokenZeroIsAccepted() public {
        bytes memory cert = _certificate(registry.collectionDigest(extra));
        vm.expectEmit(true, false, false, false, address(registry));
        emit HouseCollections.CollectionRegistered(extra);
        vm.prank(makeAddr("relayer"));
        registry.registerCollection(extra, cert);
        assertTrue(registry.registeredCollection(extra));
        assertTrue(registry.registeredCollection(art));
        assertTrue(registry.registeredCollection(sound));
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.AlreadyRegistered.selector, extra));
        registry.registerCollection(extra, cert);
        vm.prank(player);
        registry.verify(extra, 0);
        vm.expectRevert(HouseCollections.NotSourceOwner.selector);
        registry.verify(extra, 0);
    }

    function test_launchDomainAndSignerCannotBeSubstituted() public {
        MasterScoreboardHook hook = new MasterScoreboardHook(art, sound);
        bytes32 domain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("Master Scoreboard Counter"),
                keccak256("1"),
                uint256(11_155_111),
                address(hook)
            )
        );
        bytes32 message = keccak256(abi.encode(keccak256("HouseCollection(address collection)"), extra));
        bytes32 digest = keccak256(abi.encodePacked(hex"1901", domain, message));
        assertEq(hook.collectionDigest(extra), digest);
        bytes memory cert = _certificate(digest);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        hook.registerCollection(extra, cert);
        vm.expectRevert(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureLength.selector, 0));
        hook.registerCollection(extra, "");
        assertFalse(hook.registeredCollection(extra));
    }

    function test_certificateBindsCollectionHookAndChain() public {
        bytes memory cert = _certificate(registry.collectionDigest(extra));
        RegistryHarness another = new RegistryHarness(issuer, art, sound);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        another.registerCollection(extra, cert);
        address different = address(new MockArtRung());
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        registry.registerCollection(different, cert);
        vm.chainId(1);
        vm.expectRevert(HouseCollections.InvalidCertificate.selector);
        registry.registerCollection(extra, cert);
        assertFalse(registry.registeredCollection(extra));
        assertFalse(registry.registeredCollection(different));
        assertFalse(another.registeredCollection(extra));
    }

    function test_ownerOfAloneIsNotAnERC721() public {
        address incomplete = address(new OwnerOnly());
        bytes memory cert = _certificate(registry.collectionDigest(incomplete));
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.InvalidCollection.selector, incomplete));
        registry.registerCollection(incomplete, cert);
        assertFalse(registry.registeredCollection(incomplete));
    }

    function test_sourceTokenZeroHasOneRedemption() public {
        ScoreboardHook hook = new RehearsalHook(issuer, art, extra);
        bytes32 digest = hook.scoreDigest(player, 6, type(uint256).max, keccak256("first"));
        hook.attestScore(player, 6, type(uint256).max, keccak256("first"), _certificate(digest));
        vm.startPrank(player);
        hook.scoreboardMint(6, type(uint256).max, keccak256("first"), "p", extra, 0);
        vm.expectRevert(ScoreboardHook.SourceAlreadyRedeemed.selector);
        hook.scoreboardMint(2, 1, keccak256("second"), "q", extra, 0);
        vm.stopPrank();
        assertEq(hook.bestScore(player), type(uint256).max);
        assertEq(hook.sourceReceipt(extra, 0), 1);
    }
}
