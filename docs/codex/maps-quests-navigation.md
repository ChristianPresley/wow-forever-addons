# Maps, quests, navigation, coordinates and pins

Sources checked: 2026-12-05. Claims marked **(confirmed)** were read from the source named; claims
marked **(unverified)** come from memory of the addon and were not found in the pages fetched.
Techniques only: no third-party code or data is copied into this project.

Covers ForeverAtlas, ForeverQuests, ForeverCompass and ForeverGather.

## How leading addons do it

**Coordinates: HereBeDragons (HBD).** One library gives the player's zone position, world
coordinates from a zone position, the distance between two zone points, translation of a point
from one zone to another, and a `PlayerZoneChanged` callback fired on zone change **(confirmed,
HereBeDragons-2.0.lua)**. It also handles maps that sit inside instances or on floors, and maps
with no parent; its fixes for single maps are many **(unverified: no changelog was read)**.
Licence: not stated on the pages read.

**Pins: HereBeDragons-Pins.** World map and minimap icons go through one module
(`AddWorldMapIconMap/World`, `AddMinimapIconMap/World`). On the world map it registers a data
provider built on `MapCanvasDataProviderMixin` with `WorldMapFrame:AddDataProvider`, and its pins
use `MapCanvasPinMixin`, so the game's canvas positions and scales them **(confirmed,
HereBeDragons-Pins-2.0.lua)**. On the minimap it updates pins from the player's world position,
`GetPlayerFacing` when the minimap rotates, `C_Minimap.GetViewRadius`, and the `GetMinimapShape`
convention for clamping pins to the edge **(unverified in detail)**.

**HandyNotes.** A framework for note plugins. It embeds HereBeDragons; that it uses the Pins module
is **unverified** (its dependency page lists Ace3, HereBeDragons and LibStub). All Rights Reserved.

**GatherMate2.** Learns nodes from gathering and shows them on the world map and minimap. It
embeds HereBeDragons core but **not** HereBeDragons-Pins; the TOC lists only Ace3, LibDataBroker
and HereBeDragons **(confirmed, GatherMate2.toc)**, so it draws its own pins. That it stores nodes
under a packed integer coordinate key per zone is **unverified**. Licence: `LICENSE.txt` says
GPL-2.0-or-later, the TOC says `X-License: ARR`; treat it as unclear and do not reuse code.

**TomTom.** Waypoints and a floating "crazy-taxi" arrow that points to the next one **(confirmed,
CurseForge page)**. It credits HereBeDragons; that it depends on HBD and has an arrival distance is
**unverified** (its GitHub repository returned 404). All Rights Reserved.

**Questie.** GPL-3.0 **(confirmed)**. Has its own quest tracker **(confirmed, README)**. Its quest,
NPC and object database moved into a separate QuestieDB addon from version 12.0.0 **(confirmed,
README)**. Its release notes show the cost of replacing Blizzard UI: 12.13.0 fixed a taint when
opening the map from its tracker, and 12.14.0 added "TaintWatch" to report how Questie taints
Blizzard's UI **(confirmed, GitHub releases)**. Map icon clustering and throttling are
**unverified**.

**Map resizers (Mapster, OpenMap forks).** They resize and move `WorldMapFrame` instead of
replacing it, and change how the game manages the window (`UIPanelWindows`), which is a known
source of taint on map open **(unverified)**.

**Compass bars.** They place bearings from `GetPlayerFacing` on a strip, update 20–30 times a
second, and hide when facing is nil **(unverified, general pattern)**.

## How this client restricts it

- Interface 16001 with the Midnight addon restrictions. There is no combat log, so nodes and kills
  cannot be learned from combat events; gathering is learned from the player's own spellcasts.
- Health, power, auras and casts of units are secret values. Map and position APIs used here
  (`C_Map.GetPlayerMapPosition`, `UnitPosition`, `GetPlayerFacing`) can return nil, for example in
  instances; code checks every value with `ns.Usable` before maths. Lua 5.1 cannot be made to raise
  an error on `==` or `if` with a secret value without rewriting the source, so the checks must be
  explicit (see the debugging topic).
- Protected frames are tainted by addon writes. A data provider added to `WorldMapFrame` runs addon
  code inside the game's map refresh, so its errors and writes reach the map. Changing mouse input
  (`SetPassThroughButtons`, `SetMouseClickEnabled`) and bindings is refused in combat.
- The quest tracker (`QuestObjectiveTracker`) and the quest log are Blizzard frames: writing into
  their tables taints actions such as abandoning a quest. `hooksecurefunc` runs after the game's
  function and does not taint it.

## What our addons do today

| Area | Our technique | File |
|---|---|---|
| World map pins | Own layer frame on `WorldMapFrame:GetCanvas()`, no data provider. An `OnUpdate` checks map ID, scale and size every frame, rebuilds from providers on change, counter-scales pins, and scans all pins with `IsMouseOver()` every 0.1 s for tooltips. Public `ForeverAtlasAPI.AddPinProvider` / `RefreshPins`. | `addons/ForeverAtlas/Pins.lua` |
| Own map window | A map window of the addon, all tile layers on one canvas, opened by an override binding out of combat; the game's map is untouched. | `addons/ForeverAtlas/Map.lua` |
| Minimap | Square mask, scale and coordinates only when the player turns them on; sets `GetMinimapShape` only when no addon has; stands back for SexyMap. | `addons/ForeverAtlas/Minimap.lua` |
| Waypoints and arrow | World position from `C_Map.GetWorldPosFromMapPos`, cached per waypoint; arrow from `UnitPosition` and `GetPlayerFacing`. | `addons/ForeverAtlas/Waypoints.lua` |
| Gather world pins | Uses `ForeverAtlasAPI` when ForeverAtlas is loaded (`OptionalDeps: ForeverAtlas`), else a layer of its own; right-click turned on out of combat with `SetPassThroughButtons`. | `addons/ForeverGather/WorldPins.lua` |
| Gather minimap pins | Map placement from three `GetWorldPosFromMapPos` corners, nodes of other zones of the same continent projected in, node list cached 5 s, update every 0.1 s, square shape honoured. | `addons/ForeverGather/MinimapPins.lua` |
| Gather data | Nodes learned from `UNIT_SPELLCAST_SENT/SUCCEEDED` plus loot; a table per node per map ID; merge radius in yards. | `addons/ForeverGather/Nodes.lua` |
| Compass | Bar from `GetPlayerFacing`, throttled `OnUpdate` in `pcall`, hidden in combat if chosen, hidden when facing is nil. | `addons/ForeverCompass/Compass.lua`, `Core.lua` |
| Quest tracker | Post-hook on `QuestObjectiveTracker:Update`; reads fields, adds its own textures and buttons, writes nothing into the game's tables. | `addons/ForeverQuests/Tracker.lua` |
| Quest log | Post-hooks on `QuestLogQuests_Update`, `QuestMapFrame_ShowQuestDetails`, `QuestMapQuestOptions_AbandonQuest`; no shipped quest database. Quest positions come from the game (`C_QuestLog.GetNextWaypointForMap`, quest POIs). | `addons/ForeverQuests/ZoneFilter.lua`, `Chains.lua`, `Abandon.lua`; `addons/ForeverAtlas/MapKinds.lua` |

Coordinate maths exists three times: Atlas `Waypoints.lua`, Gather `MinimapPins.lua` (`ns.MapFrame`)
and Compass `Core.lua` (`ns.UnitWorld`). Each listens to zone events itself.

## Known defects

Of the leading addons:
- Questie: taint from its own tracker opening the map, fixed in 12.13.0; TaintWatch added in 12.14.0
  to find more ([releases](https://github.com/Questie/Questie/releases)) **(confirmed)**.
- HereBeDragons and its users: no position, so no pins, in instances where the client hides the
  position **(unverified)**.
- GatherMate2: slow map open with large imported databases **(unverified)**.
- Map resizers: taint on map open from window-management changes **(unverified)**.
- Compass bars: "broken" reports when facing is nil in instances **(unverified)**.

Of ours (from reading the code):
- `Pins.lua` runs an `OnUpdate` all the time the map is shown and scans every pin for hover every
  0.1 s; pins outside the visible part of a zoomed map are still laid out.
- Gather's minimap refresh runs every 0.1 s even when the player stands still, and `NodesAround`
  walks every node of every map every 5 s.
- The three copies of coordinate maths have already diverged on instances (Atlas 0.5.18 fixed
  recording an instance as a visited area without a map place; the others have their own cases).
- The compass hides without a reason when the game gives no facing.

## Agreed changes

| Rank | Owner | Change |
|---|---|---|
| 1 | Atlas | One shared coordinate service (map placement from three corners, zone-to-zone translation, distance and bearing, instance-to-parent map, one zone-changed callback) used by Atlas waypoints, Gather and Compass. |
| 2 | Atlas | Make the pin layer event-driven: post-hooks on map change and canvas scale, lay out only pins inside the visible part, tooltips through `OnEnter` on pins that take mouse motion but no clicks. |
| 3 | Gather | Index nodes per map in coarse cells (in yards) so merging, `NodesAround` and minimap selection do not walk every node; refresh the minimap only when the player moved, turned or zoomed. |
| 4 | Compass | Show a dim reason ("no direction here", "other continent") instead of hiding the bar. |
| 5 | Quests | Keep the tracker hook-only; add a harness test that `Tracker.lua` never assigns into the game's tracker tables. |
| 6 | Atlas | Harness cases for map IDs on floors, in instances, without a parent and on transports: each gives a place or a clean nil. |
| 7 | Gather (low) | Optional compact storage of node positions if shared or imported databases grow. |

Done already, not a change: Gather drawing world pins through `ForeverAtlasAPI`.
