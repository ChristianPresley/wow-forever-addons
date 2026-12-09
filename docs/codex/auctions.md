# Auctions

Sources checked: 2026-12-05. Techniques only; no third-party code is copied here.

## How leading addons do it

Read: CurseForge pages of [Auctionator](https://www.curseforge.com/wow/addons/auctionator) and [TradeSkillMaster](https://www.curseforge.com/wow/addons/tradeskill-master) (licence, versions, description). Not readable: GitHub, the TSM throttling blog (redirects to a news index), Wago, changelogs.

- Licences (confirmed, CurseForge): Auctionator and TSM are All Rights Reserved. Ideas only.
- Versions seen (confirmed): Auctionator 12.1.7 (2026-12-01); TSM v4.15.12 (2026-12-04).
- Auctionator's page (confirmed): full scan is a button in the Auction House tab; autoscan on open is an option; undercut scan and one-click cancelling are listed.
- (unverified) Auctionator removed its `ReplicateItems` scan (the wiki links a pull request "PR 928"); both addons wait for the throttle-ready signal before queries; both bound their price history.

## How this client restricts it

From the wiki: [ReplicateItems](https://warcraft.wiki.gg/wiki/API:C_AuctionHouse.ReplicateItems), [PostCommodity](https://warcraft.wiki.gg/wiki/API:C_AuctionHouse.PostCommodity), [CancelAuction](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.CancelAuction), [ConfirmCommoditiesPurchase](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.ConfirmCommoditiesPurchase), [IsThrottledMessageSystemReady](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.IsThrottledMessageSystemReady).

- `ReplicateItems`: 15-minute account-wide throttle between successful calls; result via `REPLICATE_ITEM_LIST_UPDATE`; about 2000 info reads per frame at most (2022 note); houses above 80k listings once disconnected clients (hotfix 9.0.2).
- `PostCommodity` and `CancelAuction` need a hardware event and are not callable from macros; `StartCommoditiesPurchase` needs a hardware event.
- `PostCommodity` unit price: gold and silver only; a non-zero copper part fails silently.
- `IsThrottledMessageSystemReady()` and `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` let an addon wait; the events `_MESSAGE_QUEUED`, `_DROPPED`, `_SENT` exist (payloads not read).

## What our addons do today

- `addons/ForeverAuctions/FullScan.lua`: one `ReplicateItems`; the 15-minute cooldown is saved; waits up to 10 s for the throttle-ready signal; warns when no answer comes in 30 s; reads a slice per frame (6 ms budget); stores lowest unit prices; marks prices as possibly high when the house closes mid-scan.
- `addons/ForeverAuctions/Actions.lua`: one action per click. Buy by `StartCommoditiesPurchase` then `ConfirmCommoditiesPurchase` with a timeout and cancel; post by `PostCommodity` / `PostItem` with the confirm step; cancel by `CancelAuction` guarded by `CanCancelAuction`. Prices are rounded to whole silver except the post-queue fallback with no listings (line ~235; its comment says it is rounded like an undercut, so the owner should confirm).
- `addons/ForeverAuctions/Scanner.lua` sends no queries of its own, so it cannot hit the query throttle. `addons/ForeverAuctions/History.lua` keeps per-day low, high and average per item; no cap on it was found (owner to confirm).

## Known defects

- Large-house disconnects on `ReplicateItems`, fixed by hotfix 9.0.2 (wiki). A post with copper in the unit price fails silently (wiki). Macro protection for posting and cancelling since 9.1.5 (wiki).
- (unverified) Slow or unreliable full scans (reason for the Auctionator removal); lost requests right after the house opens; very large price databases. The "blocked from an action" text was on no page read; check the game's own error before adding a message for it.

## Agreed changes

| Rank | Owner | Change |
|---|---|---|
| 1 | Auctions | Cap the price history (days per item, drop items not seen for N days) and show the saved size in the status command. |
| 2 | Auctions | Round the post-queue fallback price to whole silver too. |
| 3 | Auctions | Listen for `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED` during scan and actions and say so at once; the existing 30 s warning stays. |

## Sources

- CurseForge pages: auctionator, tradeskill-master (read 2026-12-05).
- warcraft.wiki.gg pages linked in "How this client restricts it" (CC BY-SA 4.0), all read.
- Not readable: GitHub repositories (404), the TSM throttling blog (redirects to a news index), Wago.
- Our code: `addons/ForeverAuctions/FullScan.lua`, `Actions.lua`, `Scanner.lua`, `History.lua`.
