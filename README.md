# KEEPER Gatehouse Badges

A five-tier **ERC-721 achievement badge** collection on **Elysium** (chain id 99901), built for players of the free [$KEEPER browser games](https://keepercat.xyz/games/).

- Contract: [`0x68d0c13d8a2a4c16937da7133facf5110551a193`](https://elysium.kinetiq.xyz/address/0x68d0c13d8a2a4c16937da7133facf5110551a193)
- Name / symbol: **KEEPER Gatehouse Badges** / **KGATE**
- Source: [`contracts/KeeperGatehouseBadges.sol`](contracts/KeeperGatehouseBadges.sol)
- Claim page: [keepercat.xyz/games](https://keepercat.xyz/games/)

The badges were a limited-time Week 5 claim (Dec 14 to Dec 20, 2026). The claim window is closed, and the badges stay tradable.

## Badge tiers

| Tier | Badge | How it was earned | Max supply |
| --- | --- | --- | --- |
| 1 | Guard the Bridge | Telegram-verified player with a score in Guard the Bridge | 50 |
| 2 | Founding Holder | Telegram-verified player with a score in any game, and the claiming wallet held at least 1,000,000 $KEEPER at claim time | 50 |
| 3 | Guard the Bridge 2 | Telegram-verified player with a score in Guard the Bridge 2 | 50 |
| 4 | Tower Maze Defense | Telegram-verified player with a score in Tower Maze Defense | 50 |
| 5 | Gate Runner | Telegram-verified player with a score in Gate Runner | 50 |

## How claiming worked

1. The player opened [Keeper Gatehouse Bot](https://t.me/KeeperGatehouseBot?start=nft) in Telegram and verified their account.
2. The keeper-scores Cloudflare Worker checked that the verified Telegram account had a score in that tier's game, then returned a short-lived claim pass.
3. The player called `claim(tier, tgHash, deadline, signature)` from their wallet on the Game Hub.
4. The contract verified the pass on-chain and minted the badge.

The Telegram user id is never stored on-chain. The pass carries `tgHash = keccak256("keeper-tg-v1:" + telegramUserId)`.

## Rules enforced on-chain

- **Fixed claim window.** Claims only work while `claimStart <= block.timestamp <= claimEnd`. Nobody can mint after `claimEnd`, and the window cannot be changed.
- **One badge per wallet per tier, and one badge per Telegram account per tier.**
- **Signed claim passes.** EIP-191 signatures from `claimSigner`, bound to the chain id, the contract, the claiming wallet, the tier, the Telegram hash, and a deadline. High-s signatures are rejected to prevent malleable copies.
- **Hard supply cap.** `MAX_PER_TIER = 50` is a compile-time constant with no setter.
- **Founding Holder balance check.** Tier 2 checks the wallet's $KEEPER balance live at claim time.
- **No owner powers.** There is no admin mint, no payable function, and the contract holds no funds. `owner` is informational only, so marketplaces can show who deployed the collection.

## Metadata

`tokenURI` returns `baseURI + <slug>.json`, where the slug is one of `gtb1`, `founding-holder`, `gtb2`, `tmd`, or `gate-runner`. Copies of the metadata JSON are in [`metadata/`](metadata/). The live metadata and images are served from `https://keepercat.xyz/nft/`.

## Build

The contract is self-contained with no imports.

1. Open [Remix](https://remix.ethereum.org/) and paste `contracts/KeeperGatehouseBadges.sol`.
2. Compile with Solidity 0.8.24 or later.
3. Deploy with the constructor arguments: `keeperToken`, `claimSigner`, `claimStart`, `claimEnd`, `minKeeperForHolder`, `baseURI`.

## License

MIT (see the SPDX identifier in the contract).
