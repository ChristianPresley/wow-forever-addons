-- What Forever Compass does, with checks. T is the test table of the driver (see driver.lua).
local T = ...
local H, ns, expect = T.H, T.ns, T.expect

local function names(kind)
  local out = {}
  for _, target in ipairs(ns.FindTargets(kind)) do
    out[#out + 1] = target[4]
  end
  table.sort(out)
  return table.concat(out, ", ")
end

-- What each kind of tracker finds in the world of the stand-in.
expect(names("questObjectives") == "Wanted: Hogger", "quest objectives: the quest that is not complete, got " .. names("questObjectives"))
expect(names("questTurnIns") == "A Fishy Peril", "quest turn-ins: the quest that is complete, got " .. names("questTurnIns"))
expect(names("questGivers") == "Shipment to Stormwind", "quest givers: not the hidden one and not the one on another floor, got " .. names("questGivers"))
expect(names("trackedQuest") == "Wanted: Hogger", "the tracked quest, got " .. names("trackedQuest"))
expect(names("rares") == "Gruff Swiftbite, Rare", "rares: a marker without a name is \"Rare\", got " .. names("rares"))
-- A rare whose name and icon the game hides (a secret value) is "Rare" with the skull, and nothing errors.
local vignetteInfo = C_VignetteInfo.GetVignetteInfo
C_VignetteInfo.GetVignetteInfo = function() return { name = H.secret("Hidden"), atlasName = H.secret("VignetteKill"), isDead = false } end
local hidden = ns.FindTargets("rares")
C_VignetteInfo.GetVignetteInfo = vignetteInfo
local allRare = #hidden >= 1
for _, target in ipairs(hidden) do
  allRare = allRare and target[4] == "Rare" and target[6] == nil
end
expect(allRare and ns.KindByKey.rares.look ~= nil, "a hidden rare is Rare, and has no icon of its own so it takes the skull of its kind, got " .. #hidden .. " targets")
-- A quest with every objective done, not yet flagged complete, is ready to hand in.
local objectives = C_QuestLog.GetQuestObjectives
C_QuestLog.GetQuestObjectives = function(questID) if questID == 176 then return { { finished = true }, { finished = true } } end return objectives(questID) end
expect(names("questTurnIns") == "A Fishy Peril, Wanted: Hogger" and names("questObjectives") == "", "a quest with every objective done is ready to hand in, got turn-ins " .. names("questTurnIns") .. " and objectives " .. names("questObjectives"))
C_QuestLog.GetQuestObjectives = objectives
expect(names("questTurnIns") == "A Fishy Peril" and names("questObjectives") == "Wanted: Hogger", "with an objective left the quest is an objective again")
expect(names("flight") == "Goldshire", "flight masters: of the player's faction only, got " .. names("flight"))
expect(names("mapPin") == "Map pin", "the map pin, got " .. names("mapPin"))
expect(names("party") == "" and names("corpse") == "", "no party member and no corpse when alone and alive")
T.world.group = "party"
expect(names("party") == "Friend", "the party member, got " .. names("party"))
T.world.group = nil
T.world.dead = true
expect(names("corpse") == "Your corpse", "the corpse of a ghost, got " .. names("corpse"))
T.world.dead = false
-- Each target is a world position: continent, north, west, name.
local target = ns.FindTargets("flight")[1]
expect(type(target[1]) == "number" and type(target[2]) == "number" and type(target[3]) == "number", "a target has a continent and two world coordinates")

-- Places are learned: a vendor that repairs is a vendor and a repairer.
expect(#ns.Places("vendor") == 0, "no vendor is known at first")
T.world.npc = "Brog Hamfist"
T.fire("MERCHANT_SHOW")
expect(#ns.Places("vendor") == 1 and ns.Places("vendor")[1].name == "Brog Hamfist", "the vendor is remembered with its name")
expect(#ns.Places("repair") == 1, "a vendor that repairs is also a repairer")
T.fire("MERCHANT_SHOW")
expect(#ns.Places("vendor") == 1, "the same vendor at the same place is one place")
expect(names("vendor") == "Brog Hamfist", "a tracker for vendors points to the learned vendor")
T.fire("MAIL_SHOW")
expect(#ns.Places("mailbox") == 1, "a mailbox is remembered")
-- A bank that opens from an object of the world is no banker: its name is not remembered, but a
-- banker that is a creature still is.
expect(#ns.Places("bank") == 0, "no banker is known at first")
local realGUID = UnitGUID
UnitGUID = function(unit)
  if unit == "npc" then
    return "GameObject-0-1-0-0-240-0000000002"
  end
  return realGUID(unit)
end
T.world.npc = "Uninspected Shipment"
T.fire("BANKFRAME_OPENED")
UnitGUID = realGUID
expect(#ns.Places("bank") == 0 and not T.printed("Uninspected Shipment"), "a bank that opens from an object is not remembered")
T.world.npc = "Real Banker"
T.fire("BANKFRAME_OPENED")
expect(#ns.Places("bank") == 1 and ns.Places("bank")[1].name == "Real Banker", "a banker that is a creature is remembered")
T.world.npc = nil

-- A place inside an instance is read on the continent map: a continent is not a place, so the
-- window of a vendor there remembers nothing.
local bestMap = C_Map.GetBestMapForUnit
C_Map.GetBestMapForUnit = function() return 13 end
T.world.npc = "Continent Vendor"
T.fire("MERCHANT_SHOW")
C_Map.GetBestMapForUnit = bestMap
T.world.npc = nil
expect(#ns.Places("vendor") == 1 and not T.printed("Continent Vendor"), "a place on the continent map is not remembered")
-- A place stored on a continent before that check is dropped, the places of zones are kept.
table.insert(ForeverCompassDB.places.vendor, { mapID = 13, x = 0.5, y = 0.5, name = "Stale" })
expect(ns.DropLargePlaces() == 1 and #ns.Places("vendor") == 1 and ns.Places("vendor")[1].name == "Brog Hamfist", "a stored place on the continent is dropped, the others are kept")
expect(ns.DropLargePlaces() == 0, "with none left there is nothing to drop")

-- The trackers: each one can be set to each kind.
for index = 1, ns.COUNT do
  expect(ns.SetCompass(index, "enabled", true) == true, "tracker " .. index .. " turns on")
end
for _, kind in ipairs(ns.KINDS) do
  expect(ns.SetCompass(1, "kind", kind.key) == true, "tracker 1 takes the kind " .. kind.key)
  T.advance(1)
  expect(type(ns.TrackerStatus(1)) == "string", "tracker 1 has a status text for " .. kind.key)
end
expect(ns.SetCompass(1, "kind", "noSuchKind") == false, "a kind that does not exist is refused")
expect(ns.SetCompass(1, "color", "noSuchColour") == false, "a colour that does not exist is refused")
ns.SetCompass(1, "kind", "questObjectives")
ns.SetCompass(2, "kind", "flight")
ns.SetCompass(3, "kind", "rares")
ns.SetCompass(4, "kind", "vendor")

-- The numbers stay in their ranges.
ns.SetOption("barAlpha", 500)
expect(ns.GetOption("barAlpha") == 100, "the opacity of the bar stays at 100 or lower")
ns.SetOption("barWidth", 1)
expect(ns.GetOption("barWidth") == 30, "the width of the bar stays at 30 or higher")
ns.SetOption("barAlpha", 75)
ns.SetOption("barWidth", 67)

-- The commands with a tracker number.
T.slash("/fcompass", "2 vendor")
expect(ns.GetCompass(2, "kind") == "vendor", "/fcompass 2 vendor sets the kind of tracker 2")
T.slash("/fcompass", "2 off")
expect(ns.GetCompass(2, "enabled") == false, "/fcompass 2 off turns tracker 2 off")
T.slash("/fcompass", "2 on")
T.slash("/fcompass", "2 opacity 40")
expect(ns.GetCompass(2, "alpha") == 40, "/fcompass 2 opacity 40 sets the opacity of the marker")
T.slash("/fcompass", "kinds")
T.slash("/fcompass", "")
T.advance(2)

-- A marker of a quest of the log takes a click, which opens the quest in the quest log.
ns.SetCompass(1, "kind", "questObjectives")
ns.SetCompass(2, "kind", "flight")
T.advance(2)
local questMarker, flightMarker
for _, frame in ipairs(H.frames) do
  if frame.dot and frame.index == 1 then
    questMarker = frame
  elseif frame.dot and frame.index == 2 then
    flightMarker = frame
  end
end
expect(ns.TrackerQuest(1) == 176, "the marker of the quest objectives points to quest 176 (Wanted: Hogger), got " .. tostring(ns.TrackerQuest(1)))
-- A marker is the icon of what its tracker points to, not a dot.
expect(ns.TrackerIcon(1) == "Quest-In-Progress-Icon-yellow" and questMarker.icon:IsShown() and not questMarker.dot:IsShown() and not questMarker.number:IsShown(), "the marker of a quest objective is the icon of an objective, got " .. tostring(ns.TrackerIcon(1)))
expect(ns.TrackerIcon(2) == "FlightMaster", "the marker of a flight master is its icon, got " .. tostring(ns.TrackerIcon(2)))
-- With the option off the marker is the round dot with the number of the tracker.
ns.SetCompass(1, "icon", false)
T.advance(2)
expect(ns.TrackerIcon(1) == nil and questMarker.dot:IsShown() and questMarker.number:IsShown() and not questMarker.icon:IsShown(), "with the option off the marker is the dot with the number")
ns.SetCompass(1, "icon", true)
-- A kind without an icon of the game (party members) keeps the dot.
expect(ns.KindByKey.party.look == nil and ns.KindByKey.vendor.look ~= nil and ns.KindByKey.corpse.look.coords ~= nil, "party members have no icon; a vendor and a corpse have one")
-- A quest that is ready has the icon of a turn-in on the tracker for one quest.
ns.SetCompass(1, "kind", "questTurnIns")
T.advance(2)
expect(ns.TrackerQuest(1) == 40 and ns.TrackerIcon(1) == "UI-QuestPoi-QuestBangTurnIn", "the marker of a turn-in is the icon of a turn-in, got " .. tostring(ns.TrackerIcon(1)))
-- The tracker for one quest has the icon of the state of its quest: ready, or not yet.
ns.SetCompass(1, "kind", "quest")
ns.SetCompass(1, "questID", 40)
T.advance(2)
expect(ns.TrackerIcon(1) == "UI-QuestPoi-QuestBangTurnIn", "one quest that is ready has the icon of a turn-in, got " .. tostring(ns.TrackerIcon(1)))
ns.SetCompass(1, "questID", 176)
T.advance(2)
expect(ns.TrackerIcon(1) == "Quest-In-Progress-Icon-yellow", "one quest with something left to do has the icon of an objective, got " .. tostring(ns.TrackerIcon(1)))
ns.SetCompass(1, "questID", 0)
ns.SetCompass(1, "kind", "questObjectives")
T.advance(2)
expect(questMarker ~= nil and questMarker:IsMouseEnabled(), "the marker of a quest takes the mouse")
H.run(questMarker, "OnMouseUp", "LeftButton")
expect(H.count("open quest") == 1 and H.did[#H.did][2] == 176, "a click on the marker opens quest 176 in the quest log")
-- In a fight the game refuses an addon that opens a window: the click says so and asks nothing of the game.
T.world.secret = true
H.run(questMarker, "OnMouseUp", "LeftButton")
T.world.secret = false
expect(H.count("open quest") == 1 and T.printed("cannot open in a fight"), "in a fight a click on the marker opens nothing and says why")
expect(ns.TrackerQuest(2) == nil and flightMarker ~= nil and not flightMarker:IsMouseEnabled(), "the marker of a flight master is not a quest and lets a click through")
H.run(flightMarker, "OnMouseUp", "LeftButton")
expect(H.count("open quest") == 1, "a click on a marker that is not a quest opens nothing")
ns.SetCompass(2, "kind", "vendor")

-- For other addons: ForeverCompass.TrackQuest makes a tracker point to one quest of the log.
-- Forever Quests calls it from the compass symbol of a quest.
local kept = { ns.GetCompass(3, "kind"), ns.GetCompass(4, "kind") }
ns.SetCompass(3, "enabled", false)
ns.SetCompass(4, "enabled", false)
expect(type(ForeverCompass) == "table" and ForeverCompass.QuestTracker(40) == nil, "no tracker points to quest 40 at first")
expect(ForeverCompass.TrackQuest(40) == 3, "the first tracker that is off takes the quest")
expect(ns.GetCompass(3, "enabled") == true and ns.GetCompass(3, "kind") == "quest" and ns.GetCompass(3, "questID") == 40, "that tracker is on, of the kind for one quest, with the quest")
expect(ForeverCompass.QuestTracker(40) == 3 and ForeverCompass.TrackQuest(40) == 3, "a quest that is on the compass keeps its tracker")
T.advance(2)
expect(ns.TrackerQuest(3) == 40, "the marker of that tracker points to quest 40, got " .. tostring(ns.TrackerQuest(3)) .. " (" .. ns.TrackerStatus(3) .. ")")
expect(ForeverCompass.TrackQuest(176) == 4, "a second quest takes the next tracker that is off")
local none, why = ForeverCompass.TrackQuest(12345)
expect(none == nil and type(why) == "string" and why:find("in use"), "with every tracker on, a third quest is refused with the reason, got " .. tostring(why))
expect(ForeverCompass.TrackQuest("40") == nil and ForeverCompass.TrackQuest(0) == nil, "what is not a quest is refused")
expect(ForeverCompass.UntrackQuest(40) == true and ForeverCompass.QuestTracker(40) == nil and ns.GetCompass(3, "enabled") == false, "taking the quest off turns its tracker off")
expect(ForeverCompass.UntrackQuest(40) == false, "a quest that is not on the compass has nothing to take off")
-- A tracker of the kind for one quest without a quest points to nothing.
ns.SetCompass(3, "enabled", true)
T.advance(2)
expect(ns.TrackerQuest(3) == nil and ns.TrackerStatus(3) == "no quest chosen", "a tracker for one quest with no quest set shows nothing and says so, got " .. ns.TrackerStatus(3))
-- A quest that the game shows no place for: the tracker says so.
ns.SetCompass(3, "questID", 12345)
T.advance(2)
expect(ns.TrackerQuest(3) == nil and ns.TrackerStatus(3):find("no place for this quest"), "a quest without a place on the map says why, got " .. ns.TrackerStatus(3))
ns.SetCompass(3, "questID", 0)
-- A quest that leaves the log (turned in or abandoned) gives its tracker back.
ns.SetCompass(3, "enabled", false)
expect(ForeverCompass.TrackQuest(40) == 3, "quest 40 is on the compass again")
T.fire("QUEST_REMOVED", 41, false)
expect(ForeverCompass.QuestTracker(40) == 3, "another quest that leaves the log changes nothing")
T.fire("QUEST_REMOVED", 40, false)
expect(ForeverCompass.QuestTracker(40) == nil and ns.GetCompass(3, "enabled") == false and ns.GetCompass(3, "questID") == 0 and T.printed("free again"), "a quest that leaves the log frees its tracker")
ns.SetCompass(3, "enabled", false)
ForeverCompass.UntrackQuest(176)

-- For other addons: ForeverCompass.TrackMapPin makes a tracker point to the map pin.
ns.SetCompass(4, "enabled", false)
expect(ForeverCompass.TrackMapPin() == 3, "the first tracker that is off takes the map pin")
expect(ns.GetCompass(3, "enabled") == true and ns.GetCompass(3, "kind") == "mapPin", "that tracker is on, of the kind map pin")
expect(ForeverCompass.TrackMapPin() == 3, "the map pin keeps its tracker")
T.advance(2)
expect(ns.TrackerStatus(3):find("Map pin"), "the tracker points to the map pin, got " .. ns.TrackerStatus(3))
ns.SetCompass(3, "enabled", false)
ns.SetCompass(1, "enabled", true)
ns.SetCompass(2, "enabled", true)
ns.SetCompass(4, "enabled", true)
ns.SetCompass(4, "kind", "vendor")
ns.SetCompass(3, "kind", "rares")
ns.SetCompass(3, "enabled", true)
local noPin, whyPin = ForeverCompass.TrackMapPin()
expect(noPin == nil and type(whyPin) == "string" and whyPin:find("in use"), "with every tracker on another kind, the map pin is refused with the reason")
ns.SetCompass(3, "enabled", false)
ns.SetCompass(4, "enabled", false)
ns.SetCompass(3, "kind", kept[1])
ns.SetCompass(4, "kind", kept[2])
-- Where the game gives no direction, the bar stays, dimmed, and says why.
expect(ns.BarReason() == nil, "with a direction the bar shows the heading, not a reason")
local facing = GetPlayerFacing
GetPlayerFacing = function() return nil end
T.advance(1)
expect(ns.BarReason() == "The game gives no direction here" and ForeverCompassBar:IsShown(), "without a direction the bar stays and says why, got " .. tostring(ns.BarReason()))
local onTaxi = UnitOnTaxi
UnitOnTaxi = function() return true end
T.advance(1)
expect(ns.BarReason() == "No direction on a flight", "on a flight the bar says so, got " .. tostring(ns.BarReason()))
UnitOnTaxi = onTaxi
GetPlayerFacing = facing
T.advance(1)
expect(ns.BarReason() == nil and ForeverCompassBar:GetAlpha() == 1, "with the direction back the bar shows the heading again")
