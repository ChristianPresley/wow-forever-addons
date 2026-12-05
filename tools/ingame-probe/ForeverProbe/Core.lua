-- Forever Probe: asks the game client what it does in the cases that neither Blizzard's
-- documentation, the game's own UI code nor the public reference settles.
--
-- Use: copy this folder to Interface/AddOns, log in, type /foreverprobe. Each line is one
-- case with what the game answered. The same lines are saved in ForeverProbeDB.lines
-- (WTF/Account/<account>/SavedVariables/ForeverProbe.lua after /reload or logout).
-- Target an enemy NPC before /foreverprobe for the cases of a target out of a fight, and
-- one that casts for UnitCastingInfo. Then attack it: two seconds into the fight the probe runs the cases
-- about secret values once more by itself and saves them in ForeverProbeDB.fight.
-- docs/addon-development.md, "Where the sources say nothing", says how the answers are used:
-- tools/ingame-probe/answers.txt has them, and a test compares the stand-in with them.

local lines = {}

local function show(value)
  if type(value) == "table" and value.GetObjectType then
    return "<" .. value:GetObjectType() .. ">"
  end
  return tostring(value)
end

-- Runs one case. The line says "ok" with the results, or "error" with the text of the game.
-- `into` is the list for the line; without it, the list of /foreverprobe.
local function case(name, fn, into)
  local results = { pcall(fn) }
  local parts = {}
  for index = 2, #results do
    parts[#parts + 1] = show(results[index])
  end
  into = into or lines
  into[#into + 1] = name .. " = " .. (results[1] and "ok" or "error") .. (#parts > 0 and (": " .. table.concat(parts, ", ")) or "")
end

---------------------------------------------------------------------------------------------------
-- Secret values
--
-- Blizzard's documentation marks the functions whose results can be secret, and names the
-- restriction. For many it does not say in which state of the game, or for which units, the
-- result is secret in fact. These cases ask. They run twice: with /foreverprobe, and by
-- themselves two seconds after the start of a fight (once in each session). For the fight:
-- target an enemy NPC, attack it, and wait for the line "cases of the fight are saved".
--
-- A case gives only "secret", "plain" or "nil" for each result, never the value: a secret
-- value cannot be joined into the line.

local function secrecy(...)
  local count = select("#", ...)
  if count == 0 then
    return "nothing"
  end
  local parts = {}
  for index = 1, count do
    local value = select(index, ...)
    -- The order matters: a secret value cannot be compared, not even with nil.
    parts[index] = issecretvalue(value) and "secret" or (value == nil and "nil" or "plain")
  end
  return table.concat(parts, " ")
end

local function secretCases(into)
  local state = InCombatLockdown() and "secret, in a fight: " or "secret, out of a fight: "
  local function ask(name, fn)
    case(state .. name, fn, into)
  end
  ask("the target", function()
    if not UnitExists("target") then
      return "none"
    end
    return UnitIsPlayer("target") and "a player" or "an NPC"
  end)
  ask("UnitHealth('player')", function() return secrecy(UnitHealth("player")) end)
  ask("UnitHealth('target')", function() return secrecy(UnitHealth("target")) end)
  ask("UnitHealthMax('player')", function() return secrecy(UnitHealthMax("player")) end)
  ask("UnitHealthMax('target')", function() return secrecy(UnitHealthMax("target")) end)
  ask("UnitName('player')", function() return secrecy(UnitName("player")) end)
  ask("UnitName('target')", function() return secrecy(UnitName("target")) end)
  ask("UnitGUID('target')", function() return secrecy(UnitGUID("target")) end)
  ask("UnitClass('target')", function() return secrecy(UnitClass("target")) end)
  ask("UnitPower('player')", function() return secrecy(UnitPower("player")) end)
  ask("UnitArmor('player')", function() return secrecy(UnitArmor("player")) end)
  ask("GetCritChance()", function() return secrecy(GetCritChance()) end)
  ask("UnitThreatSituation('player')", function() return secrecy(UnitThreatSituation("player")) end)
  ask("UnitThreatSituation('player', 'target')", function() return secrecy(UnitThreatSituation("player", "target")) end)
  ask("UnitCastingInfo('target')", function() return secrecy(UnitCastingInfo("target")) end)
  ask("UnitIsUnit('player', 'target')", function() return secrecy(UnitIsUnit("player", "target")) end)
  ask("UnitInRange('player')", function() return secrecy(UnitInRange("player")) end)
  ask("the first buff of the player: name, duration, spellId", function()
    local aura = C_UnitAuras.GetAuraDataByIndex("player", 1, "HELPFUL")
    if issecretvalue(aura) then
      return "the table is secret"
    elseif not aura then
      return "no buff"
    end
    return secrecy(aura.name, aura.duration, aura.spellId)
  end)
  ask("C_Spell.GetSpellCooldown(6603): startTime, duration", function()
    local info = C_Spell.GetSpellCooldown(6603)
    if issecretvalue(info) then
      return "the table is secret"
    elseif not info then
      return "nothing"
    end
    return secrecy(info.startTime, info.duration)
  end)

  -- What the game does with a secret number. Without one (out of a fight, if the health is
  -- plain there) the line says so.
  local function withSecret(name, fn)
    ask(name, function()
      local health = UnitHealth("player")
      if not issecretvalue(health) then
        return "no secret number to try"
      end
      return fn(health)
    end)
  end
  withSecret("a secret number == 1", function(health) return secrecy(health == 1) end)
  withSecret("a secret number ~= nil", function(health) return secrecy(health ~= nil) end)
  withSecret("a secret number as a table key", function(health)
    local t = {}
    t[health] = true
  end)
  withSecret("type of a secret number", function(health)
    local kind = type(health)
    return issecretvalue(kind) and "secret" or kind
  end)
  withSecret("tostring of a secret number", function(health) return secrecy(tostring(health)) end)
  withSecret("string.format('%d') of a secret number", function(health) return secrecy(string.format("%d", health)) end)
  withSecret("a secret number .. ''", function(health) return secrecy(health .. "") end)
  withSecret("AbbreviateNumbers of a secret number", function(health) return secrecy(AbbreviateNumbers(health)) end)
  -- The debug tools of the game with a secret value: can an addon's error handler or a trace
  -- show one?
  withSecret("print of a secret number", function(health)
    print("|cff66ccffForever Probe|r print of a secret number:", health)
    return "printed"
  end)
  withSecret("select('#', a secret number) and string.len of a secret text", function(health)
    return select("#", health), secrecy(string.len(tostring(health)))
  end)
  withSecret("error() with a secret number as the message", function(health)
    local ok, message = pcall(error, health)
    return ok, secrecy(message)
  end)
  withSecret("a secret number in debugstack() of a function that has it as a local", function(health)
    local function inner(value)
      return debugstack(1, 1, 0)
    end
    local stack = inner(health)
    return secrecy(stack), type(stack)
  end)
  ask("if with a secret boolean", function()
    local inRange = UnitInRange("player")
    if not issecretvalue(inRange) then
      return "no secret boolean to try"
    end
    if inRange then
      return "the test is true"
    end
    return "the test is false"
  end)
end

-- The cases of the fight, once in each session, two seconds after the fight starts.
local fightDone = false
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_REGEN_DISABLED")
watcher:SetScript("OnEvent", function()
  if fightDone then
    return
  end
  fightDone = true
  C_Timer.After(2, function()
    local fight = {}
    secretCases(fight)
    ForeverProbeDB = ForeverProbeDB or {}
    ForeverProbeDB.fight = fight
    print("|cff66ccffForever Probe|r " .. #fight .. " cases of the fight are saved. Type /reload after the fight.")
  end)
end)

-- The events of the game while an auction case runs: a call that the game refuses to an addon
-- fires ADDON_ACTION_FORBIDDEN or ADDON_ACTION_BLOCKED, and an error of the game is UI_ERROR_MESSAGE.
-- The call itself can return without an error, so the events are the answer.
local captured = nil
local listener = CreateFrame("Frame")
listener:RegisterEvent("ADDON_ACTION_FORBIDDEN")
listener:RegisterEvent("ADDON_ACTION_BLOCKED")
listener:RegisterEvent("UI_ERROR_MESSAGE")
listener:SetScript("OnEvent", function(_, event, ...)
  if captured then
    local values = {}
    for index = 1, select("#", ...) do
      values[#values + 1] = tostring((select(index, ...)))
    end
    captured[#captured + 1] = event .. " " .. table.concat(values, " ")
  end
end)

-- Prints one line of the probe. A line of a refused call says "error" because the game answered
-- with an error text, which is an answer of the game and not a fault of the probe: it is grey.
local function printLine(line)
  local text = "|cff66ccffForever Probe|r "
  if line:find(" = error", 1, true) then
    print(text .. "|cffaaaaaa" .. line .. "|r")
  else
    print(text .. line)
  end
end

local auctionCases = {
  { "the auction house window is shown", function()
    return tostring(AuctionHouseFrame ~= nil and AuctionHouseFrame:IsShown())
  end },
  { "C_AuctionHouse.PlaceBid(0, 0) from a timer, no click", function()
    C_AuctionHouse.PlaceBid(0, 0)
    return "ran"
  end },
  { "C_AuctionHouse.PostItem({}, 0, 0) from a timer, no click", function()
    C_AuctionHouse.PostItem({}, 0, 0)
    return "ran"
  end },
  { "C_AuctionHouse.SendBrowseQuery({ searchString = '' }) from a timer, no click", function()
    C_AuctionHouse.SendBrowseQuery({ searchString = "", sorts = {}, filters = {} })
    return "ran"
  end },
  -- A slot that does not exist (bag 99): the game refuses or ignores it, and the events say which.
  { "C_Container.UseContainerItem(99, 99) from a timer, no click", function()
    C_Container.UseContainerItem(99, 99)
    return "ran"
  end },
  -- The same call from a button of the addon that the probe clicks itself: the path of the Bags
  -- window, where Blizzard's click code calls UseContainerItem after the addon's own code ran.
  { "C_Container.UseContainerItem(99, 99) from an addon's own OnClick, clicked by the probe", function()
    local button = CreateFrame("Button", nil, UIParent)
    button:SetScript("OnClick", function()
      C_Container.UseContainerItem(99, 99)
    end)
    button:Click()
    return "ran"
  end },
}

-- The auction cases and the item case, one after another in the same timer, so that the probe
-- can be reloaded two seconds later. The events of a call come during the call (recorded in
-- its line); an event that comes later is added to the last line after one second.
local function runAuctionCases()
  for _, probe in ipairs(auctionCases) do
    local events = {}
    captured = events
    case(probe[1], probe[2], lines)
    captured = nil
    if #events > 0 then
      lines[#lines] = lines[#lines] .. " | the game fired: " .. table.concat(events, "; ")
    end
  end
  local late = {}
  captured = late
  C_Timer.After(1, function()
    captured = nil
    if #late > 0 then
      lines[#lines] = lines[#lines] .. " | later, the game fired: " .. table.concat(late, "; ")
    end
    local first = #lines - #auctionCases + 1
    for line = first, #lines do
      printLine(lines[line])
    end
    print("|cff66ccffForever Probe|r all cases ran; lines with 'error' are the game's answers, not faults. Wait two seconds before /reload.")
  end)
end

local function run()
  wipe(lines)
  local host = CreateFrame("Frame", nil, UIParent)
  host:SetSize(100, 100)
  host:SetPoint("CENTER")

  -- A name in another letter case.
  case("SetPoint with a lower-case point", function()
    local f = CreateFrame("Frame", nil, host)
    f:SetPoint("topleft")
    return f:GetPoint(1)
  end)
  case("CreateAnimation with a lower-case type", function()
    return host:CreateAnimationGroup():CreateAnimation("alpha"):GetObjectType()
  end)
  case("SetOwner with a lower-case anchor", function()
    GameTooltip:SetOwner(host, "anchor_right")
    GameTooltip:Hide()
  end)
  case("SetFrameStrata with a lower-case strata", function()
    local f = CreateFrame("Frame", nil, host)
    f:SetFrameStrata("dialog")
    return f:GetFrameStrata()
  end)
  case("CreateTexture with a lower-case draw layer", function()
    return host:CreateTexture(nil, "artwork"):GetDrawLayer()
  end)
  case("SetJustifyH with a lower-case value", function()
    local text = host:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    text:SetJustifyH("right")
    return text:GetJustifyH()
  end)

  -- A value outside the range.
  case("StatusBar:SetValue above the range, then GetValue", function()
    local bar = CreateFrame("StatusBar", nil, host)
    bar:SetMinMaxValues(0, 10)
    bar:SetValue(50)
    return bar:GetValue()
  end)
  case("StatusBar: the range made smaller than the value, then GetValue", function()
    local bar = CreateFrame("StatusBar", nil, host)
    bar:SetMinMaxValues(0, 100)
    bar:SetValue(80)
    bar:SetMinMaxValues(0, 10)
    return bar:GetValue()
  end)
  case("Slider: the range made smaller than the value: GetValue, calls of OnValueChanged", function()
    local slider = CreateFrame("Slider", nil, host)
    slider:SetMinMaxValues(0, 100)
    slider:SetValue(80)
    local calls = 0
    slider:SetScript("OnValueChanged", function() calls = calls + 1 end)
    slider:SetMinMaxValues(0, 10)
    return slider:GetValue(), calls
  end)
  case("Slider:SetValue above the range, then GetValue", function()
    local slider = CreateFrame("Slider", nil, host)
    slider:SetMinMaxValues(0, 10)
    slider:SetValue(50)
    return slider:GetValue()
  end)
  case("Slider:SetValue between two steps, then GetValue", function()
    local slider = CreateFrame("Slider", nil, host)
    slider:SetMinMaxValues(0, 100)
    slider:SetValueStep(5)
    slider:SetObeyStepOnDrag(true)
    slider:SetValue(7)
    return slider:GetValue()
  end)

  -- Cases that the stand-in takes from a reference outside the game's files. A different
  -- answer here means that the stand-in is wrong for this client.
  case("GetObjectType of an ItemButton, an EventFrame, a DropdownButton", function()
    return CreateFrame("ItemButton", nil, host):GetObjectType(), CreateFrame("EventFrame", nil, host):GetObjectType(), CreateFrame("DropdownButton", nil, host):GetObjectType()
  end)
  case("IsObjectType('ItemButton') and ('Button') of an ItemButton", function()
    local button = CreateFrame("ItemButton", nil, host)
    return button:IsObjectType("ItemButton"), button:IsObjectType("Button")
  end)
  case("SetAlpha(2), then GetAlpha", function()
    local f = CreateFrame("Frame", nil, host)
    f:SetAlpha(2)
    return f:GetAlpha()
  end)
  case("SetAllPoints with the name of a frame", function()
    local f = CreateFrame("Frame", nil, host)
    f:SetAllPoints("UIParent")
    return f:GetNumPoints(), select(2, f:GetPoint(1))
  end)
  case("SetAllPoints(true)", function()
    CreateFrame("Frame", nil, host):SetAllPoints(true)
  end)
  case("SetParent with the name of a frame", function()
    CreateFrame("Frame", nil, host):SetParent("UIParent")
  end)
  case("Two frames anchored to each other", function()
    local a, b = CreateFrame("Frame", nil, host), CreateFrame("Frame", nil, host)
    a:SetPoint("LEFT", b, "RIGHT")
    b:SetPoint("LEFT", a, "RIGHT")
  end)
  case("A frame anchored to itself", function()
    local f = CreateFrame("Frame", nil, host)
    f:SetPoint("CENTER", f, "CENTER")
  end)
  case("SetFrameStrata('WORLD')", function()
    CreateFrame("Frame", nil, host):SetFrameStrata("WORLD")
  end)
  case("SetOwner with ANCHOR_CURSOR_LEFT", function()
    GameTooltip:SetOwner(host, "ANCHOR_CURSOR_LEFT")
    GameTooltip:Hide()
  end)
  case("SetScript with a script that the frame does not have", function()
    CreateFrame("Frame", nil, host):SetScript("OnClick", function() end)
  end)
  case("HookScript of OnTooltipSetItem on a tooltip", function()
    GameTooltip:HookScript("OnTooltipSetItem", function() end)
  end)
  case("A hidden parent and its child: the scripts in order", function()
    local order = ""
    local parent = CreateFrame("Frame", nil, host)
    local child = CreateFrame("Frame", nil, parent)
    parent:SetScript("OnHide", function() order = order .. "parent hides, " end)
    child:SetScript("OnHide", function() order = order .. "child hides, " end)
    parent:SetScript("OnShow", function() order = order .. "parent shows, " end)
    child:SetScript("OnShow", function() order = order .. "child shows, " end)
    parent:Hide()
    parent:Show()
    return order
  end)
  case("The same point set twice: GetNumPoints", function()
    local f = CreateFrame("Frame", nil, host)
    f:SetPoint("CENTER")
    f:SetPoint("CENTER", 5, 5)
    return f:GetNumPoints()
  end)
  case("GetText of a font string and of a button without a text", function()
    return host:CreateFontString(nil, "ARTWORK", "GameFontNormal"):GetText(), CreateFrame("Button", nil, host):GetText()
  end)
  case("A tooltip after SetOwner and AddLine: IsShown", function()
    GameTooltip:SetOwner(host, "ANCHOR_RIGHT")
    GameTooltip:AddLine("A line")
    local shown = GameTooltip:IsShown()
    GameTooltip:Hide()
    return shown
  end)
  case("Click of a disabled button: calls of OnClick", function()
    local calls = 0
    local button = CreateFrame("Button", nil, host)
    button:SetScript("OnClick", function() calls = calls + 1 end)
    button:Disable()
    button:Click()
    return calls
  end)
  -- Number texts. Forever Meter gives the game's function its own rules, so that a number of
  -- a fight (secret, the addon cannot round it) has two decimals at most. No source says if
  -- the game takes a rule for the numbers below 1000 (a breakpoint of 0).
  local rules = {
    { breakpoint = 1e9, abbreviation = "B", significandDivisor = 1e7, fractionDivisor = 100, abbreviationIsGlobal = false },
    { breakpoint = 1e6, abbreviation = "M", significandDivisor = 1e4, fractionDivisor = 100, abbreviationIsGlobal = false },
    { breakpoint = 1e4, abbreviation = "K", significandDivisor = 100, fractionDivisor = 10, abbreviationIsGlobal = false },
    { breakpoint = 1e3, abbreviation = "K", significandDivisor = 10, fractionDivisor = 100, abbreviationIsGlobal = false },
    { breakpoint = 0, abbreviation = "", significandDivisor = 1, fractionDivisor = 1, abbreviationIsGlobal = false },
  }
  local function texts(options)
    return AbbreviateNumbers(0.123456, options), AbbreviateNumbers(345.678901, options), AbbreviateNumbers(1234.56789, options),
      AbbreviateNumbers(12345.6789, options), AbbreviateNumbers(2567890.123, options)
  end
  case("AbbreviateNumbers without rules: 0.123456, 345.678901, 1234.56789, 12345.6789, 2567890.123", function()
    return texts(nil)
  end)
  case("CreateAbbreviateConfig with a breakpoint of 0", function()
    return type(CreateAbbreviateConfig(rules))
  end)
  case("AbbreviateNumbers with a config with a breakpoint of 0: the same five numbers", function()
    return texts({ config = CreateAbbreviateConfig(rules) })
  end)
  case("AbbreviateNumbers with breakpointData with a breakpoint of 0: the same five numbers", function()
    return texts({ breakpointData = rules })
  end)
  case("string.format('%.2f') and '..' of a text from AbbreviateNumbers", function()
    return string.format("%.2f", 345.678901), AbbreviateNumbers(1234.56789) .. "!"
  end)
  -- The quest log gives a quest its objective lines if this CVar is on
  -- (Blizzard_UIPanels_Game/Mainline/QuestMapFrame.lua). No file gives its default.
  case("The CVar showQuestObjectivesInLog: its default, its value now", function()
    return C_CVar.GetCVarDefault("showQuestObjectivesInLog"), C_CVar.GetCVar("showQuestObjectivesInLog")
  end)
  -- The ranged slot (Forever Gear compares ranged weapons with GetInventoryItemID("player", 18)).
  case("C_PaperDollInfo.IsRangedSlotShown()", function()
    return C_PaperDollInfo.IsRangedSlotShown()
  end)
  case("GetInventorySlotInfo('RangedSlot') (the global, not in the documentation)", function()
    return GetInventorySlotInfo("RangedSlot")
  end)
  case("C_PaperDollInfo.GetInventorySlotInfo('RangedSlot')", function()
    return C_PaperDollInfo.GetInventorySlotInfo("RangedSlot")
  end)
  case("GetInventoryItemID('player', 18): the item in the ranged slot", function()
    return GetInventoryItemID("player", 18)
  end)
  -- The equip location (the fourth result of C_Item.GetItemInfoInstant) of each weapon in the
  -- bags, at most five: a bow or a wand if one is there.
  case("The weapons in the bags: name, subclass, equip location", function()
    local found = {}
    for bag = 0, 4 do
      for slot = 1, C_Container.GetContainerNumSlots(bag) do
        local itemID = C_Container.GetContainerItemID(bag, slot)
        if itemID and #found < 5 then
          local _, _, subclass, equipLoc, _, classID = C_Item.GetItemInfoInstant(itemID)
          if classID == 2 then
            found[#found + 1] = tostring(itemID) .. " " .. tostring(subclass) .. " " .. tostring(equipLoc)
          end
        end
      end
    end
    return #found > 0 and table.concat(found, "; ") or "no weapon in the bags"
  end)
  -- Tracing: the CVar that writes Logs/taint.log, and the profiler calls (no source says
  -- what they give to an addon).
  case("The CVar taintLog: its default, its value now", function()
    return C_CVar.GetCVarDefault("taintLog"), C_CVar.GetCVar("taintLog")
  end)
  case("C_AddOnProfiler.IsEnabled(), GetTicksPerSecond()", function()
    return C_AddOnProfiler.IsEnabled(), C_AddOnProfiler.GetTicksPerSecond()
  end)
  case("C_AddOnProfiler.GetAddOnMetric('ForeverProbe', 1), GetOverallMetric(1)", function()
    return C_AddOnProfiler.GetAddOnMetric("ForeverProbe", 1), C_AddOnProfiler.GetOverallMetric(1)
  end)
  case("C_AddOnProfiler.MeasureCall(a function that returns 7): the table's fields, then the results", function()
    local results = { C_AddOnProfiler.MeasureCall(function() return 7 end) }
    local fields = {}
    if type(results[1]) == "table" then
      for key, value in pairs(results[1]) do
        fields[#fields + 1] = tostring(key) .. "=" .. type(value)
      end
      table.sort(fields)
    end
    return table.concat(fields, " "), select(2, unpack(results))
  end)
  case("debugprofilestop() twice: both numbers, and is the second larger", function()
    local first, second = debugprofilestop(), debugprofilestop()
    return type(first), second >= first
  end)
  case("GetAddOnCPUUsage('ForeverProbe') and the CVar scriptProfile", function()
    return GetAddOnCPUUsage("ForeverProbe"), C_CVar.GetCVar("scriptProfile")
  end)
  -- The colours of the quest tracker (Blizzard_ObjectiveTrackerShared.lua takes them from colours
  -- of the client by name, which no file holds). Needs the tracker's addon to be loaded.
  case("OBJECTIVE_TRACKER_COLOR: Header, HeaderHighlight, Normal, NormalHighlight, Complete (r g b)", function()
    local colors = OBJECTIVE_TRACKER_COLOR
    if not colors then
      return "not loaded"
    end
    local parts = {}
    for _, name in ipairs({ "Header", "HeaderHighlight", "Normal", "NormalHighlight", "Complete" }) do
      local c = colors[name]
      parts[#parts + 1] = c and string.format("%.3f %.3f %.3f", c.r, c.g, c.b) or "none"
    end
    return unpack(parts)
  end)
  host:Hide()
  secretCases(lines)

  -- Three calls of the auction house from a timer, with no click, after a line that says whether
  -- the auction house window is open. The arguments are ones that the game cannot accept: no
  -- auction 0, no item at an empty location, and a browse query with no search. Nothing is bought,
  -- sold or posted. A line says what the call returned, then the events the game fired (a refused
  -- call from an addon, or an error message of the game) during the second after the call.
  C_Timer.After(0.5, runAuctionCases)

  -- The cases of a fight of this session or an earlier one stay.
  local fight = ForeverProbeDB and ForeverProbeDB.fight
  local old = type(ForeverProbeDB) == "table" and ForeverProbeDB or {}
  ForeverProbeDB = { client = (select(4, GetBuildInfo())), build = (select(2, GetBuildInfo())), lines = lines, fight = fight, loads = old.loads, empty = old.empty, live = old.live }
  for _, line in ipairs(lines) do
    printLine(line)
  end
  print("|cff66ccffForever Probe|r " .. #lines .. " cases. They are saved after /reload.")
end

---------------------------------------------------------------------------------------------------
-- Live cases for the observability app (research/observability/design.md, P1 and P3): how soon
-- a line reaches a file on disk. Each writes a marker "FPROBE-<time()>-<kind>"; on the computer,
-- `cargo dev observe-probe` watches Logs/WoWChatLog.txt, Logs/taint.log and the saved variables
-- of this probe and prints how many seconds after its time each marker appeared.
--   chat:   joins a private channel of its own, turns chat logging on, sends the marker there,
--           and turns chat logging back off after 60 seconds if it was off
--   taint:  needs /console taintLog 1; sets a global named after the marker and reads it in
--           securecallfunction, as Blizzard's code reads an addon's global
--   reload: the marker is saved in ForeverProbeDB.live; type /reload after it
-- Saved variables at startup: ForeverProbeDB.loads counts each ADDON_LOADED that found the
-- saved table, and ForeverProbeDB.empty each one that did not.

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(_, _, name)
  if name ~= "ForeverProbe" then
    return
  end
  if type(ForeverProbeDB) == "table" then
    ForeverProbeDB.loads = (ForeverProbeDB.loads or 0) + 1
  else
    ForeverProbeDB = { empty = 1 }
  end
end)

local function marker(kind)
  return "FPROBE-" .. time() .. "-" .. kind
end

local function live()
  ForeverProbeDB = ForeverProbeDB or {}
  local lines = {}
  case("saved variables at startup: loads, empty", function()
    return ForeverProbeDB.loads or 0, ForeverProbeDB.empty or 0
  end, lines)
  case("the CVar taintLog now", function() return C_CVar.GetCVar("taintLog") end, lines)

  local chatMark = marker("chat")
  case("chat: a private channel, chat logging on, the marker sent", function()
    local wasLogging = LoggingChat()
    local channel = "FProbe" .. (time() % 100000)
    JoinTemporaryChannel(channel)
    LoggingChat(true)
    -- JoinTemporaryChannel, LoggingChat, GetChannelName and LeaveChannelByName are old globals
    -- of the client that Blizzard's documentation does not list: an error is printed.
    C_Timer.After(2, function()
      local ok, err = pcall(function()
        local id = GetChannelName(channel)
        SendChatMessage(chatMark, "CHANNEL", nil, id)
        print("|cff66ccffForever Probe|r sent " .. chatMark .. " to channel " .. tostring(id))
      end)
      if not ok then
        print("|cff66ccffForever Probe|r chat case failed: " .. tostring(err))
      end
      C_Timer.After(60, function()
        pcall(LeaveChannelByName, channel)
        if not wasLogging then
          pcall(LoggingChat, false)
        end
      end)
    end)
    return chatMark, wasLogging
  end, lines)

  local taintMark = marker("taint")
  case("taint: a global read by securecallfunction", function()
    local name = taintMark:gsub("-", "_")
    _G[name] = true
    securecallfunction(function() return _G[name] end)
    return name
  end, lines)

  local reloadMark = marker("reload")
  ForeverProbeDB.live = reloadMark
  lines[#lines + 1] = "reload: " .. reloadMark .. " is saved; type /reload now"

  for _, line in ipairs(lines) do
    printLine(line)
  end
end

SLASH_FOREVERPROBE1 = "/foreverprobe"
SlashCmdList["FOREVERPROBE"] = function(arg)
  if arg == "live" then
    live()
  else
    run()
  end
end
