# Map, quest and navigation addons: how they work, and what it means for ours

Research session, 2026-12-04. Read-only. Third-party addons were studied from memory of their
public source and documentation, not run or copied; their code and data must not enter this
project (Questie is GPL-3.0; GatherMate2, HandyNotes and HereBeDragons are "All Rights Reserved"
on CurseForge with source on GitHub; TomTom is All Rights Reserved). Ideas below are techniques,
not code. Links point to the public repositories and issue trackers; issue numbers are not
quoted where I could not verify them in this session, so each "known defect" names the tracker
to search, not a fabricated number.

Sources (public):
- Questie: https://github.com/Questie/Questie (issues, CHANGELOG.md)
- HereBeDragons (HBD): https://github.com/Nevcairiel/HereBeDragons
- GatherMate2: https://github.com/Nevcairiel/GatherMate2
- HandyNotes: https://www.curseforge.com/wow/addons/handynotes (source mirror on GitHub/WowAce)
- TomTom: https://github.com/jnwhiteh/TomTom (changelog in the CurseForge page)
- MapsterOpenMap / OpenMap forks: CurseForge pages; Mapster: https://github.com/Nevcairiel/Mapster
- Compass bars: "Compass" / "QuestCompass" style addons and HUD bars (e.g. "Compass Navigation")

Our code read: `addons/ForeverAtlas/{Pins,Map,MapKinds,Minimap,Coords,Waypoints}.lua`,
`addons/ForeverGather/{Nodes,WorldPins,MinimapPins}.lua`, `addons/ForeverCompass/{Compass,Core}.lua`,
`addons/ForeverQuests/{Tracker,ZoneFilter,Abandon,Chains}.lua`.

---

## 1. World map pins

| | Technique | Known limits |
|---|---|---|
| HandyNotes, GatherMate2, TomTom, Questie (retail/modern builds) | Register a **MapCanvas data provider** (`WorldMapFrame:AddDataProvider(mixin)`) and acquire pins from the canvas's **pin pool** via `map:AcquirePin(template)`; `RefreshAllData` on `OnMapChanged`; pins get `SetPosition(x,y)` and `UsePinFrameLevel`/scale rules (`SetScalingLimits`) so the canvas handles zoom/pan. HBD-Pins wraps this so one call works for world map + minimap. | Data-provider mixins and pin templates created by addon code run inside Blizzard's map refresh: an error or a write to a Blizzard table spreads taint to the map (historic "Action blocked" when clicking quest POIs / `SetPassThroughButtons` in combat; HBD-Pins and HandyNotes changelogs repeatedly mention combat-time `SetPassThroughButtons` fixes after 10.x). Pools of thousands of pins make `RefreshAllData` slow on map switch (GatherMate2 issue tracker: lag opening big zones with imported databases). |
| Questie (classic) | Its own frame pool (`QuestieFramePool`) of icon frames attached through HBD-Pins; icons cluster ("spawn clustering") and are throttled into batches per frame. | Famous for map-open hitches and memory growth with all quest givers shown; changelog has repeated "performance improvements for map icons" and "reduced memory". |
| **ForeverAtlas** (`Pins.lua`) | Own layer frame on `WorldMapFrame:GetCanvas()` with an **OnUpdate that polls** map ID / scale / size each frame, rebuilds from providers on change, and does hover detection by iterating all pins with `IsMouseOver()` every 0.1 s. Pins counter-scale (`1/scale`). Exposes `ForeverAtlasAPI.AddPinProvider`. | No taint path (good: nothing is handed to Blizzard). Costs: an OnUpdate always running while the map is shown; O(n) hover scan; no culling of off-screen pins at deep zoom. |
| **ForeverGather** (`WorldPins.lua`) | A **second, separate** layer on the same canvas ("ForeverAtlas keeps its pin layer to itself"), with its own pool. Right-click enabled via `SetPassThroughButtons`, deferred out of combat. | Two polling layers; the deferred `takeClicks` is the same combat problem HandyNotes hit, handled correctly. |

**Take-away:** our polling design deliberately avoids the taint class that data providers bring,
which is right under Midnight restrictions. Swap the polling for `hooksecurefunc(WorldMapFrame,
"OnMapChanged")` + `ScrollContainer` `OnCanvasScaleChanged`-style hooks (post-hooks are taint-safe)
and cull pins outside the visible rect; Gather should register through `ForeverAtlasAPI` when
present rather than run a second layer.

## 2. Minimap pins

| | Technique | Known limits |
|---|---|---|
| HBD-Pins (used by GatherMate2, HandyNotes, TomTom, Questie) | One central OnUpdate computes player world pos (`UnitPosition`), minimap radius from `C_Minimap.GetViewRadius` (older: zoom tables, indoor/outdoor), rotation from `GetPlayerFacing` when `rotateMinimap` CVar is on, shape from `GetMinimapShape` for edge clamping ("floating on edge"). Only updates pins when the player moved/turned/zoomed. Pins are parented to `Minimap`. | Known issues: wrong placement when minimap addons resize/reshape without setting `GetMinimapShape`; indoor/outdoor zoom mismatch; instance maps have no world coords (pins hidden). |
| **ForeverGather** (`MinimapPins.lua`) | Same idea, self-written: map frame from three `GetWorldPosFromMapPos` corners (no axis assumption, nice), cross-zone projection on the same continent, list cached 5 s, update every 0.1 s, square shape via `GetMinimapShape`. | Update at fixed 0.1 s even when standing still; `NodesAround` walks every map of the DB every 5 s (scales with DB size); no edge-clamped "arrow on the rim" mode. |
| **ForeverAtlas** (`Minimap.lua`) | Only shape/scale/coords; sets `GetMinimapShape` cooperatively. | Matches convention. |

## 3. Coordinates and transitions

| | Technique | Known limits |
|---|---|---|
| HereBeDragons | One library: `GetPlayerZonePosition`, `GetWorldCoordinatesFromZone`, `GetZoneDistance`, `TranslateZoneCoordinates`, caches map data per uiMapID, fires a callback `PlayerZoneChanged` (from `ZONE_CHANGED*`, `PLAYER_ENTERING_WORLD`, and a check on `WorldMapFrame` close since the map can change `GetBestMapForUnit` results), handles **instance → continent mapping** and micro-dungeon/floor maps. | Changelog has many fixes for specific maps (transports, phased zones, map IDs missing parents); returns nil in instances where the client hides position. |
| TomTom | Uses HBD; crazy-arrow uses world yards; waypoints keyed by uiMapID; "arrival distance" and auto-clear. Cross-continent waypoints show "no path" instead of distance. | Arrow jitter at very short range; historic bugs with waypoints on maps that have no world position (cities with floors). |
| **Ours** | **Three copies** of the same maths: Atlas `Waypoints.lua` (`GetWorldPosFromMapPos` per waypoint, weak cache), Gather `MinimapPins.lua` (`ns.MapFrame`), Compass `Core.lua` (`UnitPosition` + its own conversions); each listens to zone events itself. | Risk of drift (one fixed for instances, others not — see Atlas 0.5.18 "an instance is recorded as a visited area without a map place"). |

## 4. Quest data and the quest tracker

| | Technique | Known limits |
|---|---|---|
| Questie | Ships a large **compiled database** (NPCs, objects, items, quests) as Lua tables, compiled at login into a compact form and stored in SavedVariables between sessions to save load time (`QuestieDB`/`QuestieCompile`); per-expansion "corrections" files patch the base data. Computes availability (level, class, race, prereqs) itself. Own tracker replaces/hides the Blizzard one. | Load time and memory (hundreds of MB reported on low-end), recompile after patches, many data-correction issues. The custom tracker is the main source of taint/combat bug reports (protected item buttons in combat, "Interface action failed because of an AddOn"), and it breaks with each Blizzard tracker rewrite. |
| Blizzard tracker + light add-ons (e.g. Kaliel's Tracker is a full replacement; most light ones only hook) | Post-hooks (`hooksecurefunc`) on module `Update`, add own textures. | Light approach survives patches best. |
| **ForeverQuests** (`Tracker.lua`) | Hooks `QuestObjectiveTracker:Update`, reads fields, adds own regions, never writes Blizzard tables. Quest positions come from the game (`C_QuestLog.GetNextWaypointForMap`, quest POIs in Atlas `MapKinds.lua`). No shipped DB. | Correct for taint. Limit: with no DB, no quest givers / objective areas beyond what the client gives; that is a product decision (and avoids Questie's licence/data issue). |

## 5. Gathering node data

| | Technique | Known limits |
|---|---|---|
| GatherMate2 | Stores nodes per zone keyed by an **integer coordinate** (`x*10000 + y` style packed key) — dedupe by key neighbourhood, tiny SavedVariables; optional separately downloaded data addon (GatherMate2_Data) for imports; detection via spell cast + tooltip/loot. Minimap via HBD-Pins with distance culling. | Large imported DBs slow map open; data-addon goes stale; packed keys lose precision (~1/10000 of a zone). |
| **ForeverGather** (`Nodes.lua`) | Learned from `UNIT_SPELLCAST_SENT/SUCCEEDED` + loot; nodes as tables `{x,y,kind,count,last,...}` per mapID; merge radius in yards. | Richer per node, but table-per-node memory; linear scans for merge and for `NodesAround`. A per-zone grid (cell of ~50 yd) would make both O(1)-ish. |

## 6. Compass bar

Compass-bar addons project bearings from `GetPlayerFacing` onto a strip, throttle ~20–30 Hz, and
hide when facing is nil (some instances, taxis). **ForeverCompass** does the same, with `pcall`
around the update, combat hiding, and quest markers. Known limits for this class: `GetPlayerFacing`
returns nil in instances in modern clients (bar disappears — users report it as "broken");
targets on another continent have no bearing. Ours hides silently; showing a short reason
("no direction here") is what better bars do.

## 7. World map replacement

Mapster/OpenMap-style addons **don't replace** the map: they resize/move `WorldMapFrame`, keep
it open while moving (`UIPanelWindows` tweaks), add scale/alpha. Their recurring defect is taint
from editing `UIPanelWindows` / `WorldMapFrame` attributes (combat "blocked" on map open, and the
"map can't open in combat" class of reports). **ForeverAtlas** builds its own window and uses an
override binding out of combat — taint-free by design; cost is maintaining layers/terrain itself.

---

## Ranked changes for owners

1. **Atlas owner — one shared coordinate service.** Expose from ForeverAtlas (or a small
   embedded file each addon ships with identical tests) the world/zone maths: map frame from three
   corners (Gather's method), zone→zone translate, distance/bearing, instance→parent map, one
   `PlayerZoneChanged` callback. Compass, Gather and Atlas Waypoints use it. Removes three copies
   that already diverged on instances (HBD's core value).
2. **Atlas owner — event-driven world-map layer.** Replace the per-frame poll in `Pins.lua` with
   post-hooks on map change and canvas scale/pan, plus cull pins outside the visible canvas rect;
   replace the 0.1 s hover scan with `OnEnter` on mouse-motion-only pins
   (`SetMouseMotionEnabled(true)`, `SetMouseClickEnabled(false)` as Gather already does).
3. **Gather owner — draw world pins through `ForeverAtlasAPI.AddPinProvider` when Atlas is
   loaded**, keeping its own layer only as a fallback. One layer, one pool, one hover path.
4. **Gather owner — spatial grid for nodes.** Index nodes per map by a coarse cell (yards) so
   merge, `NodesAround` and minimap selection don't walk every node of every map; move the minimap
   refresh to "player moved/turned/zoomed" instead of a fixed 0.1 s.
5. **Compass owner — say why the bar is empty.** When `GetPlayerFacing` or position is nil
   (instance, taxi), show a dim "no direction here" instead of hiding; for a target on another
   continent show "other continent" (TomTom's behaviour).
6. **Quests owner — keep the hook-only tracker; add a guard test.** Questie's history shows
   replacing the tracker is the main taint source. Add a harness test asserting `Tracker.lua`
   never assigns into Blizzard tracker tables (only `hooksecurefunc` + own regions).
7. **Atlas owner — map-ID edge cases list.** Seed harness cases from the HBD changelog classes:
   floors/micro-dungeons, maps without parent, transports, instances; assert each returns a
   place or a clean nil.
8. **Gather owner (low) — compact storage.** Optionally pack x/y into an integer key per node
   (GatherMate2's idea) to shrink SavedVariables if databases grow from sharing/imports.
