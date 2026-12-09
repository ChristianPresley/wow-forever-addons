# Bags

Sources checked: 2026-12-05. Techniques only; no third-party code is copied here.

## How leading addons do it

Read: the CurseForge pages of [Baganator](https://www.curseforge.com/wow/addons/baganator), [Syndicator](https://www.curseforge.com/wow/addons/syndicator), [Bagnon](https://www.curseforge.com/wow/addons/bagnon) and [AdiBags](https://www.curseforge.com/wow/addons/adibags) (description, licence, file list; no changelog text), and the wiki page [BAG_UPDATE](https://warcraft.wiki.gg/wiki/Event:BAG_UPDATE).

- Licences (confirmed, CurseForge): Baganator, Syndicator, Bagnon are All Rights Reserved; AdiBags is GPLv3. Ideas only.
- Versions seen (confirmed): Baganator and Syndicator 12.1.7 (2026-12-01), Bagnon 12.1.16 (2026-12-03), AdiBags 1.10.29 (2024-09-08, stale; its page says alt bags and banks are not supported).
- Their pages claim (confirmed as claims, not tested): Baganator has no taint or protected-action errors and browses any character's bags, bank and guild bank; Syndicator tracks bags, banks, mails, auctions, guilds and warbands for other addons; Bagnon shows owners in item tooltips.
- (unverified) Internals: the game's item-button template for secure use; redraw on the delayed bag event; wait for late item data and re-categorise; bank counts cached after the bank closes; separate readers for the character and warband bank.

## How this client restricts it

- `BAG_UPDATE` fires per bag and the APIs can be unreliable inside it; `BAG_UPDATE_DELAYED` is the safe event (wiki).
- Bank slots read as empty when the bank is closed or not viewable. `C_Bank.CanViewBank` and `FetchBankLockedReason` exist per bank type (character, account/warband).
- Item data arrives late after login (`GET_ITEM_INFO_RECEIVED`); `GetItemInfoInstant` gives the class at once.
- Selling and using items needs a player click; the game's own item button keeps that untainted.

## What our addons do today

- `addons/ForeverBags/Store.lua`: counts `{[itemID]=count}` per character (bags, bank, equipped), money, shared bank. The bank is read only while open and only when `ownBankReadable` / `sharedBankReadable` say the tabs are real, so saved counts are not overwritten by "empty". The realm is resolved in the same order as ForeverAuctions.
- `addons/ForeverBags/Window.lua`: slots are `ContainerFrameItemButtonTemplate` buttons; the game's windows are hidden and hooked with `hooksecurefunc`. Events: `BAG_UPDATE_DELAYED`, `ITEM_LOCK_CHANGED`, `BAG_UPDATE_COOLDOWN`, `PLAYER_MONEY`, `MERCHANT_SHOW`, `GET_ITEM_INFO_RECEIVED`. Redraws are batched by `scheduleRefresh` (line 421), so event bursts give one redraw.
- Categories by item class (`categoryOf`), junk and quest items; `SellJunk` uses `UseContainerItem` from a click, capped by `SELL_LIMIT` so each item can be bought back.

## Known defects

- (unverified) Items stuck in a wrong category until reload (late item data); overlay addons breaking after a patch; taint at the bank after a UI change; lag with many updates. No changelog or issue text could be read (GitHub 404, Wago page empty, CurseForge pages hold no changelogs). Our design already covers the late data, bank taint and burst cases by construction.

## Agreed changes

| Rank | Owner | Change |
|---|---|---|
| 1 | Bags | Store mail and the character's own auctions in the cross-character counts (Syndicator does, unverified), with the same "only while open" guard as the bank. |
| 2 | Harness | A scenario with a burst of 300 item-data events that checks one redraw, so `scheduleRefresh` batching stays. |
| 3 | Bags | Decide whether per-item detail (item level) is wanted; if not, leave the counts as they are. |

## Sources

- CurseForge pages: baganator, syndicator, bagnon, adibags (read 2026-12-05).
- https://warcraft.wiki.gg/wiki/Event:BAG_UPDATE (CC BY-SA 4.0).
- Not readable: GitHub repositories and issues (404), Wago (empty page), WoWInterface AdiBags (dead link).
- Our code: `addons/ForeverBags/Store.lua`, `addons/ForeverBags/Window.lua`.
