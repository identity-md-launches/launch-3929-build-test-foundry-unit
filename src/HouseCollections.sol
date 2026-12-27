// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ERC165Checker} from "@openzeppelin/contracts/utils/introspection/ERC165Checker.sol";

/// @notice Append-only house membership. Anyone may relay a collection certificate.
abstract contract HouseCollections is EIP712 {
    error InvalidAuthority();
    error InvalidCollection(address collection);
    error AlreadyRegistered(address collection);
    error UnregisteredCollection(address collection);
    error InvalidCertificate();
    error NotSourceOwner();

    event CollectionRegistered(address indexed collection);

    bytes32 private constant COLLECTION_TYPEHASH = keccak256("HouseCollection(address collection)");
    address public immutable collectionAuthority;
    mapping(address collection => bool) public registeredCollection;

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
