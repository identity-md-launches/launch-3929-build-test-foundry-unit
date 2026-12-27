# Game-Board Master Scoreboard

Solidity implementation of [the scoreboard mint hook, section 3](https://pds.ein.place/drop/launch-20261223/game-board-scoring-hook-spec.md) for Sepolia. The hook issues transferable [ERC-721](https://eips.ethereum.org/EIPS/eip-721) receipts and supplies live eligibility to a separate `GAME_LEADERS` consumer. This project contains the contracts, local rehearsal and tests. The scoring engine and badge contracts are separate deliverables.

**Verification boundary.** The contract verifies the current source owner, house membership, input bounds, one-time use and that the direct key signed this exact run (wallet, level, score, replay hash) for the minting wallet. A score the wallet chose itself, or a replay hash copied from someone else's pending mint, is refused. The contract does not replay the game. The direct key holder reproduces each run off chain before signing, so a score is as trustworthy as that check. See [review and operational risks](REVIEW.md) before relying on it for badges.

## Launch settings

| Setting | Value |
| --- | --- |
| Network | Sepolia, chain ID `11155111` |
| Receipt name and symbol | Master Scoreboard Counter · `MCOUNT` |
| Supply | Starts at 0, maximum 100,000, sequential IDs 1 through 100,000 |
| Mint cost | 0 ETH plus network gas. All application entry points reject ETH. |
| Direct key for house collections and verified runs | `0x293a101C65A367263141E0F354f1c6fCD190CEf3`, read as `collectionAuthority()` |
| Play levels | 1 through 6 inclusive |
| Pointer | 1 through 256 bytes inclusive |
| Qualification capacity | 3,000 distinct wallets, matching the public GAME_LEADERS cohort |
| Mock rung supply | 3,500 source tokens per mock (`MOCK_SUPPLY_LIMIT`), 7,000 in total, at most 7% of the receipts |

There is no owner account, upgrade path, pause, removal, score override, manual mint, treasury, withdrawal, ERC-20, pool or Safe. The direct key signs two kinds of statement and can do nothing else: that a collection belongs to the house, and that a wallet achieved a score in a run. Anyone may relay either signature. Both are permanent once relayed. The key cannot remove a seat, change a recorded score, mint, pause or move a receipt. Neither the factory nor the deployment wallet acquires a role.

## Deployment order

The launch service deploys three named applications in order, sending zero ETH. Constructor arguments reference earlier addresses.

| Order | Solidity contract | Constructor arguments |
| --- | --- | --- |
| 1 | [MockArtRung](src/mocks/MockRungs.sol) | None |
| 2 | [MockSoundRung](src/mocks/MockRungs.sol) | None |
| 3 | [MasterScoreboardHook](src/MasterScoreboardHook.sol) | `$contract:MockArtRung`, `$contract:MockSoundRung` |

The hook constructor creates the single [MasterCountNFT](src/MasterCountNFT.sol) counter with the hook's own address as its immutable caller. Read the child address from `hook.masterNFT()`. A second, independently deployed counter would have no connection to the hook. This arrangement works without a circular constructor reference or an initialization transaction. The ERC-721 ledger lives at the hook address.

Both initial collection addresses must be distinct and nonzero. The hook checks their ERC-721 interfaces at redemption so constructors work on an empty chain. Each mock lets anyone mint until 3,500 of its tokens exist and refuses after that. Both remain registered for the lifetime of this Sepolia instance, so together they can back at most 7,000 of the 100,000 receipts and the rest stay available to collections the direct key registers later. Keep them out of deployments meant for real gameplay.

`MasterScoreboardHook` adds only the fixed direct key to the abstract `ScoreboardHook` in the same file, which holds all behavior. The split exists so tests and the rehearsal can run the same code under a key a local VM can sign with.

## Mint and query

1. On either mock, call `mint()` from the playing wallet. Use its returned token ID or the ID in the mint's `Transfer` event. A source may instead be obtained by transfer before redemption.
2. Send the run to the direct key holder, who reproduces it and signs the EIP-712 message `VerifiedScore(address player,uint8 level,uint256 score,bytes32 replayHash)` naming the playing wallet. Anyone then calls `attestScore(address player, uint8 level, uint256 score, bytes32 replayHash, bytes certificate)` with the 65-byte signature. `scoreDigest(...)` returns the digest to sign and `isScoreAttested(...)` reports whether a statement has been relayed. Relaying the same statement twice is harmless.
3. From the attested wallet, which must be the current source owner, call `scoreboardMint(uint8 level, uint256 score, bytes32 replayHash, string pointer, address sourceCollection, uint256 sourceTokenId)` on the hook, with zero value and the attested level, score and hash. Any other wallet, level or score reverts with `ScoreNotAttested`. An approved operator alone cannot score. The hash should be the nonzero Keccak-256 digest of the game's canonical replay. A smart wallet must accept safe ERC-721 delivery.
4. Read the returned receipt ID or index `ScoreboardMinted`. The source stays with its holder. A global replay hash and a collection/token-ID pair can each be used once. ID 0 is valid for a source, and separate collections can reuse the same numeric ID.
5. Inspect `receiptOf(id)` for the six submission fields and original player. `tokenURI(id)` returns the pointer verbatim. `replayReceipt(hash)` and `sourceReceipt(collection, id)` return the corresponding receipt ID or 0. `totalSupply()` reads `masterNFT().masterCount()`. A reverted mint consumes neither key and rolls back both contracts.

The attested `score` is the game's final composite for one run. All six levels share the same scale. The contract applies no additional weighting, summation or multiplier. It accepts zero and keeps the first receipt for an equal personal best. Transferring a source or receipt leaves the score attached to the original submitting wallet.

### Live qualification

- `bestScore(wallet)` and `bestReceiptId(wallet)` include players below the cut. A best receipt ID of zero means the wallet has never scored.
- `isQualifiedTopScorer(wallet)` is the badge consumer's eligibility query. A wallet can occupy one slot. While space remains, every first score qualifies. At capacity, a challenger must strictly beat `liveCutoff()`. For equal scores, the earlier receipt achieving the score wins.
- An improved incumbent keeps one slot. A displaced player can return by posting a sufficiently high new best. Lower scores and losing ties still mint receipts. `liveCutoff()` is zero until full and can also be zero on a full board. Check `qualifiedCount()` for vacancies.
- `leaderAt(slot)` enumerates slots 1 through `qualifiedCount()` in heap order. Slot 1 contains the weakest seated player. Use `PersonalBest` and `QualificationChanged` to update an index. Read the live predicate again when a badge is claimed. The consumer must enforce its own supply and one-claim rules.

## After launch

The launch service handles the manifest, independent review, transaction simulation, signing, deployment and address handoff. This worker's script runs locally. No live transaction or explorer verification is asserted here.

* The launch operator should publish the confirmed addresses, verify the sources including the counter child, and check the two `registeredCollection` entries, `collectionAuthority()`, the counter's `scoreboard()`, supply cap and cohort cap. No setter or ownership transfer is required.
* The direct key holder signs every run that may be minted. Without a signature nobody can mint, so the signing service is part of running the game. Before signing, reproduce the replay and its score, confirm the requester controls the wallet being named, and sign each replay hash for one wallet only. A signed run cannot be withdrawn or expire. If the key is lost, minting and house extension stop for good. If it leaks, its holder can attest any score to any wallet, and seats taken that way cannot be removed.
* To extend the house, the direct key holder should review the exact Sepolia ERC-721, including its issuance, upgrade controls and `ownerOf` semantics. Sign the EIP-712 type `HouseCollection(address collection)` for that address. The domain has name `Master Scoreboard Counter`, version `1`, chain ID `11155111` and verifying contract equal to the confirmed hook. Compare the digest with `collectionDigest(collection)` and inspect `eip712Domain()`.
* Any relayer can call `registerCollection(address collection, bytes certificate)` with the 65-byte signature in r, s, v order (v of 27 or 28). Each approved address can be added once. Check `CollectionRegistered`. Certificates have no expiry or cancellation. The signed address stays trusted even if that collection later changes its behavior.
* Game operators should preserve the canonical replay and treat pointers as untrusted data. The signature covers the wallet, level, score and replay hash. It does not cover the pointer text the player submits, so compare a receipt's pointer with the replay before displaying it. Nothing can change the on-chain standings after a mint.
* The mock sources are first come, first served. Once 3,500 of a mock exist, obtain a source by transfer or have the direct key register another collection.

## Build and rehearse

Run at repository root with Foundry and solc 0.8.26 installed. The optimizer uses 200 runs, Cancun and no metadata hash. Libraries are ordinary source files, including the imported subset of [OpenZeppelin Contracts 5.4.0](lib/openzeppelin-contracts/LICENSE) and [forge-std 1.9.7](lib/forge-std/LICENSE-MIT) ([alternate license](lib/forge-std/LICENSE-APACHE)). No dependency installation, keys or network are needed.

```sh
forge build
FOUNDRY_FUZZ_SEED=0xfb38438fb5a942fb872b729eb8f6b9d1f19fb21302abae2c4e199cf9b1b4d967 forge test
forge fmt --check
forge script script/DeploySepolia.s.sol:DeploySepolia --chain 11155111 --sig "rehearse()"
```

[DeploySepolia](script/DeploySepolia.s.sol) checks the chain ID. Its `run()` constructs the empty bundle as launched. The local-only `rehearse()` cannot sign as the direct key, so it deploys both mocks with `RehearsalHook`, the same `ScoreboardHook` code under a key that exists only in the Foundry VM. It first sends unsigned maximum-score spam and checks that none is recorded. It then plays 3,004 signed runs from 3,002 simulated wallets across both rungs, and checks that a second wallet cannot mint a run signed for another. Expect 3,004 mints, 3,000 leaders and a cutoff of 4. `RehearsalHook` and its key are never part of a launch. The test gas limit in [foundry.toml](foundry.toml) accommodates thousands of separate actions inside a single local test, including the 100,000-step counter boundary. The launch contains only contract creation. None of the simulated players or scores ships with it.
