// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ERC165Checker} from "@openzeppelin/contracts/utils/introspection/ERC165Checker.sol";

/// @notice Append-only house membership and verified runs. Anyone may relay the direct key's certificates.
/// @dev The direct key signs two statements and holds no other power: "this collection is a house
///      collection" and "this wallet achieved this score in this run". Neither can be withdrawn.
abstract contract HouseCollections is EIP712 {
    error InvalidAuthority();
    error InvalidCollection(address collection);
    error AlreadyRegistered(address collection);
    error UnregisteredCollection(address collection);
    error InvalidCertificate();
    error NotSourceOwner();
    error ScoreNotAttested();

    event CollectionRegistered(address indexed collection);
    event ScoreAttested(address indexed player, bytes32 indexed replayHash, uint8 level, uint256 score);

    bytes32 private constant COLLECTION_TYPEHASH = keccak256("HouseCollection(address collection)");
    bytes32 private constant SCORE_TYPEHASH =
        keccak256("VerifiedScore(address player,uint8 level,uint256 score,bytes32 replayHash)");
    address public immutable collectionAuthority;
    mapping(address collection => bool) public registeredCollection;
    mapping(bytes32 run => bool) private _attested;

    constructor(address authority, address first, address second) EIP712("Master Scoreboard Counter", "1") {
        if (authority == address(0)) revert InvalidAuthority();
        collectionAuthority = authority;
        // Launch constructors must work with just the predicted addresses.
        // Check the ERC-721 interface at redemption, including for these two.
        _register(first);
        _register(second);
    }

    function collectionDigest(address collection) public view returns (bytes32) {
        return _hashTypedDataV4(keccak256(abi.encode(COLLECTION_TYPEHASH, collection)));
    }

    /// @dev The domain binds chain and hook. Membership consumes the certificate permanently.
    function registerCollection(address collection, bytes calldata certificate) external {
        if (ECDSA.recover(collectionDigest(collection), certificate) != collectionAuthority) {
            revert InvalidCertificate();
        }
        _requireERC721(collection);
        _register(collection);
    }

    function scoreDigest(address player, uint8 level, uint256 score, bytes32 replayHash) public view returns (bytes32) {
        return _hashTypedDataV4(_run(player, level, score, replayHash));
    }

    function isScoreAttested(address player, uint8 level, uint256 score, bytes32 replayHash)
        public
        view
        returns (bool)
    {
        return _attested[_run(player, level, score, replayHash)];
    }

    /// @notice Record the direct key's statement that `player` achieved `score` at `level` in the run
    ///         `replayHash`. Only that wallet can then mint that run, with exactly that level and score.
    /// @dev The domain binds chain and hook. Relaying the same statement again changes nothing, so
    ///      a relayer who gets there first cannot make the player's own relay fail.
    function attestScore(address player, uint8 level, uint256 score, bytes32 replayHash, bytes calldata certificate)
        external
    {
        bytes32 run = _run(player, level, score, replayHash);
        if (ECDSA.recover(_hashTypedDataV4(run), certificate) != collectionAuthority) revert InvalidCertificate();
        if (_attested[run]) return;
        _attested[run] = true;
        emit ScoreAttested(player, replayHash, level, score);
    }

    function _run(address player, uint8 level, uint256 score, bytes32 replayHash) private pure returns (bytes32) {
        return keccak256(abi.encode(SCORE_TYPEHASH, player, level, score, replayHash));
    }

    function _requireAttested(uint8 level, uint256 score, bytes32 replayHash) internal view {
        if (!_attested[_run(msg.sender, level, score, replayHash)]) revert ScoreNotAttested();
    }

    function _register(address collection) private {
        if (collection == address(0) || collection == address(this)) revert InvalidCollection(collection);
        if (registeredCollection[collection]) revert AlreadyRegistered(collection);
        registeredCollection[collection] = true;
        emit CollectionRegistered(collection);
    }

    function _verifySource(address collection, uint256 tokenId) internal view {
        if (!registeredCollection[collection]) revert UnregisteredCollection(collection);
        _requireERC721(collection);
        if (IERC721(collection).ownerOf(tokenId) != msg.sender) revert NotSourceOwner();
    }

    function _requireERC721(address collection) private view {
        if (!ERC165Checker.supportsInterface(collection, type(IERC721).interfaceId)) {
            revert InvalidCollection(collection);
        }
    }
}
