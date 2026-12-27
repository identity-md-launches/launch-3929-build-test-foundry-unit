# Scoreboard review

This is a local implementation review with an independent reference calculation. The separate contributor review of the final source and launch manifest remains a release step. No live contract or deployment transaction was reviewed.

## What the qualification signal means

**Scores are the direct key's statements.** The six-argument mint carries no replay moves, so the contract cannot recompute a score. It accepts a run only when the direct key signed `VerifiedScore(player, level, score, replayHash)` for the calling wallet and that statement was relayed through `attestScore`. An ERC-721 owner who picks a score, raises an attested one or changes its level is refused with `ScoreNotAttested`. The predicate is therefore as good as the off-chain replay check behind each signature. A signed run cannot be revoked and a recorded score cannot be evicted. A leaked key could seat 3,000 wallets at the maximum score for good. A lost key ends minting.

**A run belongs to the wallet it names.** Replay uniqueness is still global and first come. Because the statement names the player, a wallet that copies a pending replay hash has no attestation of its own and reverts without consuming the hash. The author's mint then succeeds. This holds only if the signer names one wallet per replay hash and checks that the requester controls it. Two signatures for the same hash would again let the first minter win.

**Ties still favor the earlier receipt.** A challenger must strictly beat the cutoff. If 3,000 signed runs ever reached the game's highest possible score, later equal scores would not enter. That needs 3,000 statements from the direct key and is a property of the game's score scale, which is outside these contracts.

**One wallet can occupy one slot.** It can still mint multiple receipts, and an individual may control many wallets. The qualification view makes no claim about unique people. Each mock rung stops at 3,500 tokens, so the open test sources back at most 7,000 receipts and every one of those still needs a signed run. Anyone can mint out a mock's remaining sources for gas. That blocks further test sources from that mock and nothing else.

**The pointer is the player's text.** The signature does not cover it. The spec's replay hash commits to the pointer, so a consumer can compare the two off chain.

**Registration is permanent.** A compromised issuer could certify a collection whose `ownerOf` lies. A proxy collection could change behavior after certification. The [ERC-165](https://eips.ethereum.org/EIPS/eip-165) checks test interface support only. The issuer must review collection semantics, custody and change controls before signing. Key loss stops extensions but leaves existing sources usable. Signatures can be relayed by anyone and cannot be cancelled.

## Review of state transitions

| Path | Checks and observations |
| --- | --- |
| Deployment | The hook creates its counter and supplies its own address. The factory has no binding or initialization right. Neither registered predecessor is called in the constructor. |
| Source verification | Membership precedes the ERC-721 interface and owner reads. These run in static context. An unregistered collection, missing token, non-owner or operator fails. A source transfer before redemption changes who can claim. Transfer after redemption leaves the key consumed. |
| Verified run | Anyone relays the signature. The domain binds chain and hook, and the type hash differs from the collection certificate. A repeated relay returns without a second event, so it cannot be used to make another relay fail. The mint checks the statement for `msg.sender` after the two uniqueness checks and before any external call. |
| Receipt issuance | Both redemption indices, provenance and heap changes precede the counter write. The assigned ID must match the next count. Only the hook can call the counter. Both enforce the shared cap. The counter has no outbound calls. |
| Receiver callback | Safe minting gives the receiver a settled count, receipt and standing. A second mint with fresh keys hits the guard. Rejecting delivery rolls back the count, both keys, the heap, token ownership and logs. A retry can reuse the same inputs. |
| Receipt transfer | Standard approval and transfer affect ownership only. The original submitter and their best receipt remain in the journal. No public burn, source custody, value transfer or withdrawal path exists. ETH forced into an address would be stranded. |
| Collection extension | The signature covers the collection and is scoped to the chain and hook by the domain. Permanent membership prevents repeating an accepted certificate. Tests use a local signing key for successful recovery and check the launched hook's digests and its rejection of other signers. |
| Mint cost | The pointer is bounded by bytes. Ranking stores a single indexed heap entry per qualified player. Even at 3,000 entries a move crosses at most 11 parent/child edges. No mint scans the board or previous submissions. |

### Ranking cross-check

A seated player can only improve, so their entry can only move down the min-heap. New players fill vacancies from the bottom. Once full, only a score greater than the weakest player's can replace the root. The latest receipt is weakest among tied scores. Updating both directions of the slot index on each move lets a displaced player re-enter without leaving a stale slot.

[The invariant test](test/ScoreboardInvariant.t.sol) reserves 2,996 slots through actual signed mint calls and gives nine changing players four contested slots. A fourth action sends unsigned runs, and runs signed for a different wallet, and requires each to be refused with nothing recorded. Its reference model counts every other player's higher or earlier equal best without using a heap. After each randomized action it compares membership, personal bests, cutoff and the weakest incumbent, then checks the journal against receipt ownership, provenance, both indices and the counter. A separate tied-score test walks all 3,000 slots to check uniqueness.

## Local verification

* Foundry 1.8.3, solc 0.8.26, optimizer 200. Build, formatting, offline tests and seeded unit, fuzz and invariant runs passed. An extended run exercised 10,000 cases per fuzz test. The stateful campaign ran 64 sequences of depth 48, with 3,072 calls and no unexpected reverts.
* The supply test advances the real counter as its authorized caller through 99,999, mints receipt 100,000 through the hook and checks that both paths refuse another increment. It avoids fabricating 99,999 complete receipt records.
* The Sepolia-ID rehearsal refused the unsigned spam and the copied run, ran 3,004 accepted mints and ended with exactly 3,000 leaders. A 256-byte-pointer test on a full board measured 672,201 gas for an incumbent improvement and 704,625 for a challenger in the local test VM, excluding the separate `attestScore` relay. Actual gas depends on the source, receiver, storage and data.
* A local CREATE2 factory rehearsal checked the hook prediction, child address, factory exclusion and deployed runtime opcodes. The compiled runtimes were 11,045 bytes for the hook, 385 for the counter and 3,988 per mock. All were below the launch limits. The scan found no reachable DELEGATECALL, CALLCODE or SELFDESTRUCT, no library link placeholders and no payable entry points.
* Foundry lint flags events following external checks and a write to `_status` after the counter call. The event paths follow read-only checks, including ECDSA recovery for both certificate kinds, ERC-165 and ownership queries. The status write is the OpenZeppelin guard unlocking after successful completion. The immutable counter cannot call back. [Receiver tests](test/Receiver.t.sol) exercise the untrusted callback and rejection paths. These warnings remain visible. Slither and Mythril were unavailable locally.

The rehearsal uses no production keys, RPC state, actual factory, launch salts or signed manifest. The launch service still needs to check the final bytecode and constructor arguments, simulate the complete launch under its gas ceiling, deploy, verify and report the confirmed addresses.

## Revision after independent review

Three reported defects were reproduced on the previous tree and fixed. The six-argument mint, the 100,000 supply, the 3,000-seat cohort, the two-argument hook constructor and the absence of any admin are unchanged.

| Report | Reproduced | Change |
| --- | --- | --- |
| 3,000 wallets with free mock sources and score `type(uint256).max` close the cohort for good | The reviewer's proof failed on the previous tree | Scores must be signed by the direct key for the minting wallet (`attestScore`, then `scoreboardMint`). A bound was not added, because 3,000 wallets at any bound win every tie. The proof passes, and [VerifiedRuns](test/VerifiedRuns.t.sol) repeats the attempt against the launched hook. |
| A mempool copier takes a pending run, its score and seat | A local test on the previous tree passed with the copier seated and the author reverting | The signed statement names the player, so the copy reverts and the author's mint succeeds (`test_copiedPendingRunIsRefusedAndTheAuthorRecordsIt`). |
| Unlimited mock sources can exhaust the 100,000 receipts | 5,300 mints from one wallet and 300 redemptions succeeded on the previous tree | `MockRung` stops at 3,500 tokens per mock. The limit cannot go below 3,000, since the reviewer's proof mints 3,000 sources from one mock. |

The direct key has become a requirement for every mint. That is the cost of a score the contract can trust, and the brief already names this key as the launch's authority. The responsibilities it brings are listed in the README under "After launch".
