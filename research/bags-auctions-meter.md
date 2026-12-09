# Bags, auctions, meter: how the leaders do it, and what to change

Read-only research, 2026-12-04. No tracked file was changed.

## Evidence quality (read this first)

- **Not reachable:** every GitHub URL for Baganator, Syndicator, Auctionator and TSM returned 404 (tried TheMouseNest/, plusmouse/, Auctionator/). The TSM throttling blog redirects to a news index. Baganator, AdiBags and Bagnon changelogs and issues were therefore **not read**.
- **Read (warcraft.wiki.gg, CC BY-SA 4.0):** `C_DamageMeter` API pages, Secret_Values, Patch 12.0.0 API changes (part), `ReplicateItems`, `PostCommodity`, `CancelAuction`, `ConfirmCommoditiesPurchase`, `IsThrottledMessageSystemReady`, `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`, `BAG_UPDATE`. Also the Details! issue list (titles only).
- **Marked "recall":** statements about Baganator, AdiBags, Bagnon, Auctionator, TSM and Details! internals that come from general knowledge, not from a source I read. Check them before acting.
- **Licences:** Details! shows "All rights reserved" on its repo page, so reuse nothing. The licences of the others are unknown, so reuse nothing. This report recommends ideas, not code.

## 1. Bags (ForeverBags vs Baganator / AdiBags / Bagnon)

| Topic | Leaders (recall unless noted) | ForeverBags now (read in code) |
|---|---|---|
| Event model | Wiki (read): `BAG_UPDATE` fires per bag, and the APIs can be unreliable during it; `BAG_UPDATE_DELAYED` is the safe one. AdiBags and Baganator batch to the delayed event. | Registers `BAG_UPDATE_DELAYED`, `ITEM_LOCK_CHANGED`, `GET_ITEM_INFO_RECEIVED` (Window.lua ~795-803). Good. |
| Late item data | They wait for item data (`Item:ContinueOnItemLoad` / `GET_ITEM_INFO_RECEIVED`) and re-sort or re-categorise when it arrives. A common bug is items stuck in "Other" or in the wrong section until a reload. | Re-reads on `GET_ITEM_INFO_RECEIVED`. `categoryOf` calls `GetItemInfoInstant` first (classID is instant, no wait). Reasonable. Unknown: whether a burst of events (hundreds after login) is coalesced into one redraw. |
| Categories | Baganator: user categories plus a search-term DSL; results are cached per item and invalidated on a data change. AdiBags: filter plugins. | Fixed `CATEGORIES` by classID, `isJunk`, quest check. No user categories, no cache. Fine for the scope. |
| Secure item use | Baganator and Bagnon use the game's `ContainerFrameItemButtonTemplate` buttons, so right-click use, equip and split stay the game's own and cause no taint. | Same approach (Window.lua:64) and hooks game windows with `hooksecurefunc`. `SellJunk` calls `C_Container.UseContainerItem` from a click handler at a merchant. Correct pattern. |
| Bank | Cache bank counts when the bank is open and keep them after it closes. Known defect class: reading the bank when closed gives "empty" and overwrites saved data. Warband and character bank are separate readers. | Store.lua guards this with `bankOpen`, `ownBankReadable`, `sharedBankReadable` (CanViewBank, FetchBankLockedReason). Strong. |
| Cross-character data | Syndicator keeps per-item counts per character, plus mail, auctions and equipped, and keeps all of it in saved variables. Size is its known cost. | `{[itemID]=count}` per character: bags, bank, equipped, plus money. Compact. Missing: mail and the character's own auctions (Syndicator has them), and per-slot detail (links, bonus IDs), so two items with the same itemID but different item levels count as one. |

Defects the leaders are known for (recall, unverified): stuck or empty slots after login until item data loads; overlapping addons (item level or transmog overlays) breaking on a patch; taint at the bank after a UI change; lag when many items fire updates at once; sort that fights the game's own sort. None of these could be checked in changelogs this session.

## 2. Auctions (ForeverAuctions vs Auctionator / TSM)

Read on the wiki:
- `ReplicateItems`: 15-minute account-wide throttle between successful calls; results via `REPLICATE_ITEM_LIST_UPDATE`; about 2000 info reads per frame at most (a 2022 note); large houses (80k+) once disconnected clients and were hotfixed in 9.0.2.
- `PostCommodity` and `CancelAuction` need a hardware event and are protected from macros. `StartCommoditiesPurchase` needs a hardware event; `ConfirmCommoditiesPurchase` has no tag on its page. `PostCommodity` takes a unit price in gold and silver only, and silently fails with a non-zero copper part. `needsConfirmation` return exists since 9.2.5.
- `IsThrottledMessageSystemReady()` and the event `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` exist for addons to wait on, instead of fixed delays.
- The wiki links Auctionator PR 928, "Remove C_AuctionHouse.ReplicateItems scan" (recall: because full scans were slow, unreliable or disconnecting; unread).

ForeverAuctions now (read in code):
- `FullScan.lua` sends `ReplicateItems` once per 15 minutes (cooldown saved), waits for `IsThrottledMessageSystemReady` up to 10 seconds, reads a slice per frame (6 ms budget, 200 listings per look at the clock), and stores lowest unit prices. It handles the house closing mid-scan. This matches the documented behaviour, and the throttle and read-rate points are covered.
- `Actions.lua`: one buy, post or cancel per click, with `Start`/`Confirm`/`Cancel CommoditiesPurchase`, a purchase timeout, `PostCommodity`/`PostItem` with a confirm step, and `CancelAuction` guarded by `CanCancelAuction`. This follows the hardware-event rules. `Scanner.lua` says it sends no queries of its own, so it avoids the query throttle.

Gaps and risks I can see:
1. Does the post path round the unit price to a whole silver? The wiki says a non-zero copper part fails silently. I did not read lines 150-300 of Actions.lua closely enough to confirm; the owner should check.
2. `ns.Print` and pcall around `ReplicateItems` mean a throttled or lost request ends in a 30-second timeout. Listening for `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED` would report it at once.
3. Price storage: History.lua keeps per-day stats per item with no pruning limit I could find (grep for prune, keep and limit found none). TSM and Auctionator both bound history (recall). Saved variables for a full realm (tens of thousands of items times days) can reach megabytes and slow login.
4. Auctionator removed its full scan (recall, PR 928) and moved to per-item browse queries that the player's clicks drive. Our full scan is the same risk, so a scan that is "optional and cancellable" is the safe shape.

## 3. Meter (ForeverMeter vs Details! / Midnight `C_DamageMeter`)

Read:
- `C_DamageMeter` has `GetCombatSessionFromType`, `GetCombatSessionFromID`, `GetCombatSessionSourceFromType/ID`, `GetAvailableCombatSessions`, `IsDamageMeterAvailable`, `ResetAllCombatSessions`; events `DAMAGE_METER_COMBAT_SESSION_UPDATED`, `DAMAGE_METER_CURRENT_SESSION_UPDATED`, `DAMAGE_METER_RESET`; CVar `damageMeterEnabled` (default 0). Session types: Overall 0, Current 1, Expired 2. Meter types 0-8 and 9 (Deaths), 10 (EnemyDamageTaken) from 12.0.1.
- Secret rules for tainted code: arithmetic, comparison, length, table keys and boolean tests on booleans raise errors. Storing, passing, concatenating, `string.format` and a truthiness test on non-booleans are fine. `StatusBar:SetValue` takes a secret; so do curve-based colours. Our in-game probe adds that `AbbreviateNumbers` returns a secret and takes breakpoint data, but `CreateAbbreviateConfig` with 0 errors.
- Details! open issues cluster in secret-value errors (GuessSpec, inspect, class_instance, breakdown), "Secret number value taint part 2", "stale combat flag blocking player breakdown". The lesson: any code that compares or indexes a field that can be secret eventually errors on some client.

ForeverMeter now: all calls are pcall-wrapped. Every comparison goes through `ns.Usable` first (e.g. Data.lua:124 comments this). Numbers are shown through `AbbreviateNumbers` with its own breakpoints, probed once at runtime with a fallback to the game's rules and then to plain two decimals. Bars use `SetMinMaxValues` and `SetValue` with secret amounts. The spell breakdown refuses sources with a secret identity during a fight, then re-finds the player after the fight by class. It listens for all three events and keeps its own saved history of fights. This is already more defensive than Details!'s recent issue list.

Gaps:
- Details! (recall) copes with post-combat values that stay secret or nil for a moment by polling until they resolve. We refresh on events plus a 2-second `C_Timer.After`; a short repeat loop after combat end would match.
- `amountPerSecond` can be nil, zero or secret even when `totalAmount` is set (another addon's changelog, via search). Window.lua:205-217 should be checked for a fallback of `totalAmount / durationSeconds` when `durationSeconds` is usable.
- Our saved fight history stores numbers; during a fight they are secret, so the save must wait until values are plain. Worth a test.
- Session IDs: no source found on their lifetime. `DAMAGE_METER_RESET` must clear any cached `segment.id`; Window.lua:484 handles the event. Confirm that a stored `ns.segment.id` is dropped.

## 4. Ranked changes for owners

1. **Auctions owner:** bound the price history (cap days per item, drop items not seen in N days) and report the saved-variable size in `/fah status`. The risk is a slow login and a large file as the store grows. Highest value, low effort.
2. **Auctions owner:** check that `PostCommodity` and `PostItem` prices are rounded to whole silver (the wiki says non-zero copper fails silently), and show the rounded price in the confirm text. A failed post with no message looks like a bug to the player.
3. **Auctions owner:** listen for `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED` and `_QUEUED` during the full scan and the buy and post flow, and say "the game dropped the request, try again in a moment" instead of waiting for the 30-second timeout. Cheap.
4. **Meter owner:** after combat ends, re-read the session on a short repeat (for example every 0.5 s for up to 5 s) until the values are plain, then save the fight to history. Add a fallback for a missing `amountPerSecond` (`total / duration`). Add a harness test where the secret value stays secret.
5. **Bags owner:** coalesce `GET_ITEM_INFO_RECEIVED` bursts into one redraw per frame or per 0.2 s, and verify with the harness that 300 events cause one redraw. Also keep per-item stored counts keyed by itemID plus a bonus or level hint only if a feature needs it; otherwise leave it.
6. **Bags owner:** add mail and the character's own auctions to the cross-character store (Syndicator does, recall), since the tooltip "you have N" is the feature players compare. Medium effort. Mail needs `MAIL_INBOX_UPDATE` and the same "only when open" guard as the bank.
7. **Meter owner:** add the Deaths (type 9) and EnemyDamageTaken (type 10) modes only after an in-game probe, since they exist from 12.0.1 and the client here is 1.60.1. Guard with `Enum.DamageMeterType` lookups, which `modeID` already does.
8. **Chief of Staff / harness:** extend the Lua stand-in so `==`, `<` and `if` on a secret value raise errors, as the probe showed they do in the game. Today the stand-in cannot catch the class of bug that fills Details!'s issue list (the probe notes in the shared folder say the same).

## 5. What I could not do

No game, no screen, no GitHub access for the bag and auction addons. Items marked "recall" above need a second source (the real changelogs) before an owner relies on them. If someone can paste the Baganator and Auctionator release notes, the defect lists in sections 1 and 2 can be made firm.
