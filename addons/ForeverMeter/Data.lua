local _, ns = ...

-- The game's damage data (C_DamageMeter) and the helpers that show its numbers.
--
-- Every call is in a pcall: a client without the API, or a call that the game refuses during a
-- fight, gives nil and the meter shows less, not an error.

local CVAR = "damageMeterEnabled" -- the switch of the game's own damage meter

local function api()
  return C_DamageMeter and C_DamageMeter.GetCombatSessionFromType and C_DamageMeter
end

-- Returns true, or false and the reason, for the damage data of the game.
function ns.Available()
  local meter = api()
  if not meter then
    return false, "This game client has no damage data for addons."
  end
  if meter.IsDamageMeterAvailable then
    local ok, available, reason = pcall(meter.IsDamageMeterAvailable)
    if ok and available == false then
      return false, type(reason) == "string" and reason ~= "" and reason or "The game does not allow the damage meter now."
    end
  end
  return true
end

-- True, false, or nil if this client has no such switch.
function ns.GameMeterEnabled()
  local get = C_CVar and C_CVar.GetCVar or GetCVar
  if not get then
    return nil
  end
  local ok, value = pcall(get, CVAR)
  if not ok or value == nil then
    return nil
  end
  return value == "1"
end

-- Turns on the damage meter of the game. Its own window can be hidden in the Edit Mode of the game.
function ns.EnableGameMeter()
  local set = C_CVar and C_CVar.SetCVar or SetCVar
  if not set then
    return false
  end
  return (pcall(set, CVAR, "1"))
end

local function modeID(mode)
  local enum = Enum and Enum.DamageMeterType
  local id = enum and enum[mode.type]
  return id == nil and mode.id or id
end

-- The data of a fight for a mode: { combatSources = { ... }, maxAmount, totalAmount }, or nil.
-- The sources are in the order of the game: the highest first.
function ns.GetSession(mode, segment)
  if segment.history then
    return ns.HistorySession(mode, segment)
  end
  local meter = api()
  if not meter then
    return nil
  end
  local ok, session
  if segment.id then
    ok, session = pcall(meter.GetCombatSessionFromID, segment.id, modeID(mode))
  else
    ok, session = pcall(meter.GetCombatSessionFromType, segment.type, modeID(mode))
  end
  if ok and type(session) == "table" and type(session.combatSources) == "table" then
    return session
  end
  return nil
end

-- The spells of one source: { combatSpells = { ... }, maxAmount, totalAmount }, or nil.
-- The game refuses this during a fight for a source whose identity is secret.
function ns.GetSource(mode, segment, guid, creatureID)
  if segment.history then
    return ns.HistorySource(mode, segment, guid)
  end
  local meter = api()
  if not (meter and meter.GetCombatSessionSourceFromType) then
    return nil
  end
  local ok, source
  if segment.id then
    ok, source = pcall(meter.GetCombatSessionSourceFromID, segment.id, modeID(mode), guid, creatureID)
  else
    ok, source = pcall(meter.GetCombatSessionSourceFromType, segment.type, modeID(mode), guid, creatureID)
  end
  if ok and type(source) == "table" and type(source.combatSpells) == "table" then
    return source
  end
  return nil
end

-- The fights that the game remembers: { { sessionID, name, durationSeconds }, ... }, the oldest first.
function ns.Sessions()
  local meter = api()
  if not (meter and meter.GetAvailableCombatSessions) then
    return {}
  end
  local ok, sessions = pcall(meter.GetAvailableCombatSessions)
  return ok and type(sessions) == "table" and sessions or {}
end

-- Seconds that a fight lasted, or nil.
function ns.Duration(segment)
  if segment.history then
    local entry = ns.HistoryEntry(segment.history)
    return entry and entry.duration or nil
  end
  local meter = api()
  if not meter then
    return nil
  end
  if segment.id then
    for _, session in ipairs(ns.Sessions()) do
      -- The test of secrecy comes first: a comparison with a secret value is an error.
      if ns.Usable(session.sessionID) and session.sessionID == segment.id then
        return ns.Usable(session.durationSeconds) and session.durationSeconds or nil
      end
    end
    return nil
  end
  if not meter.GetSessionDurationSeconds then
    return nil
  end
  local ok, seconds = pcall(meter.GetSessionDurationSeconds, segment.type)
  return ok and ns.Usable(seconds) and seconds or nil
end

function ns.ResetData()
  if ForeverMeterDB then
    ForeverMeterDB.history = {}
  end
  local meter = api()
  if not (meter and meter.ResetAllCombatSessions) then
    return false
  end
  local ok = pcall(meter.ResetAllCombatSessions)
  ns.segment = { type = 1 }
  ns.Changed(nil)
  return ok
end

function ns.SegmentName(segment)
  if segment.history then
    local entry = ns.HistoryEntry(segment.history)
    return entry and entry.name or "Saved fight"
  end
  if segment.id then
    return type(segment.name) == "string" and segment.name ~= "" and segment.name or ("Fight " .. segment.id)
  end
  return segment.type == 0 and "Whole session" or "Current fight"
end

---------------------------------------------------------------------------------------------------
-- Numbers and text

-- 1234 -> "1.2K". For a number that the addon can calculate with.
function ns.Short(value)
  local size = math.abs(value)
  if size >= 1e9 then
    return string.format("%.2fB", value / 1e9)
  elseif size >= 1e6 then
    return string.format("%.2fM", value / 1e6)
  elseif size >= 1e4 then
    return string.format("%.1fK", value / 1e3)
  elseif size >= 1e3 then
    return string.format("%.2fK", value / 1e3)
  end
  return string.format("%d", math.floor(value + 0.5))
end

function ns.Clock(seconds)
  seconds = math.max(0, math.floor(seconds + 0.5))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- The text of a number: short for a number that the addon can read. For a secret number, the
-- text comes from the game's own function, which can read it, and is secret too.
-- Returns true and the text, or false. (A secret text cannot be compared, not even with nil,
-- so the first result says if there is a text.)
--
-- A number on the screen never has more than two decimals. The addon cannot round a secret
-- number, so it gives the game's function its own rules, the same as ns.Short: 2.50M, 12.3K,
-- 1.23K, and a whole number below 1000. Without rules the game's function leaves a small
-- number as it is, with all its decimals.
local BREAKPOINTS = { -- from the largest to the smallest, as the game wants them
  { breakpoint = 1e9, abbreviation = "B", significandDivisor = 1e7, fractionDivisor = 100, abbreviationIsGlobal = false },
  { breakpoint = 1e6, abbreviation = "M", significandDivisor = 1e4, fractionDivisor = 100, abbreviationIsGlobal = false },
  { breakpoint = 1e4, abbreviation = "K", significandDivisor = 100, fractionDivisor = 10, abbreviationIsGlobal = false },
  { breakpoint = 1e3, abbreviation = "K", significandDivisor = 10, fractionDivisor = 100, abbreviationIsGlobal = false },
  { breakpoint = 0, abbreviation = "", significandDivisor = 1, fractionDivisor = 1, abbreviationIsGlobal = false },
}
-- Client 1.60.1 takes these rules (seen in the game with /fmeter status). Another client may
-- not, so the addon tries them once, with numbers that it can read: the rules are
-- used only if every text that comes back has two decimals at most. If not, the same test
-- decides if the game's own rules are good enough, and if not, the font string formats the
-- number itself, with two decimals.
local SAMPLES = { 0.123456, 345.678901, 999.999, 1234.56789, 12345.6789, 2567890.123, 3500000000.123 }
local function twoDecimalsAtMost(text)
  return type(text) == "string" and text ~= "" and not text:find("%.%d%d%d") and not text:find("[eE][+-]?%d")
end
-- Returns true, or false and why not: the error of the game, or the text that is too long.
local function rulesWork(options)
  for _, sample in ipairs(SAMPLES) do
    local ok, text = pcall(AbbreviateNumbers, sample, options)
    if not ok then
      return false, tostring(text)
    end
    if not twoDecimalsAtMost(text) then
      return false, sample .. " gives " .. tostring(text)
    end
  end
  return true
end

-- How a secret number gets its text. nil: not tried yet.
--   "rules": the game's function with the rules of the addon (abbreviateOptions).
--   "game":  the game's function with its own rules, as the game's own damage meter does it
--            (Blizzard_DamageMeter/DamageMeterEntry.lua): 1.2K and 12K.
--   "plain": two decimals, by the font string, without K and M.
local numberWay
local abbreviateOptions
local refusals = {} -- why a way was not taken: { "name: reason", ... }, for /fmeter status

local function chooseRules()
  numberWay, abbreviateOptions, refusals = "plain", nil, {}
  if type(AbbreviateNumbers) ~= "function" then
    refusals[1] = "no AbbreviateNumbers"
    return
  end
  local function try(name, way, options)
    local ok, reason = rulesWork(options)
    if ok then
      numberWay, abbreviateOptions = way, options
      return true
    end
    refusals[#refusals + 1] = name .. ": " .. reason
    return false
  end
  -- The rules go with each call. A config object (CreateAbbreviateConfig) would make the calls
  -- cheaper, but client 1.60.1 refuses it for these rules ("Invalid Breakpoint - must be greater
  -- than zero and finite", for the row below 1000) and takes the same rules here.
  if try("rules", "rules", { breakpointData = BREAKPOINTS }) then
    return
  end
  try("game", "game", nil)
end

-- "rules", "game" or "plain": see above. For /fmeter status and the tests.
function ns.NumberWay()
  if numberWay == nil then
    chooseRules()
  end
  return numberWay
end

-- Why the ways before the chosen one were not taken, one text for each. For /fmeter status.
function ns.NumberWayRefusals()
  ns.NumberWay()
  return refusals
end

-- Tries the rules again (after a change of the game's functions; for the tests).
function ns.ResetNumberWay()
  numberWay = nil
end

local function numberText(value)
  if ns.Usable(value) then
    return true, ns.Short(value)
  end
  if not ns.IsSecret(value) then
    return false
  end
  if ns.NumberWay() ~= "plain" then
    local ok, text = pcall(AbbreviateNumbers, value, abbreviateOptions)
    if ok then
      return true, text
    end
  end
  return false
end

-- A number that a font string can format: one that the addon can read, or a secret one.
local function isNumber(value)
  return ns.IsSecret(value) or ns.Usable(value)
end

-- Shows a number in a font string. With hasSecond, a second number follows in brackets. The
-- suffix is a text of the addon that goes at the end. Works for secret numbers.
--
-- The font string puts the parts together (SetFormattedText, which the game's documentation
-- opens to addons for secret values). The addon itself joins no secret text and formats no
-- secret number: no source says that the game lets an addon do that.
function ns.SetNumber(fontString, value, hasSecond, second, suffix)
  suffix = suffix or ""
  local found, text = numberText(value)
  local foundSecond, secondText = false, nil
  if hasSecond then
    foundSecond, secondText = numberText(second)
  end
  if found then
    if foundSecond then
      if pcall(fontString.SetFormattedText, fontString, "%s (%s)%s", text, secondText, suffix) then
        return
      end
    elseif not hasSecond or not isNumber(second) then
      if pcall(fontString.SetFormattedText, fontString, "%s%s", text, suffix) then
        return
      end
    end
  end
  -- Without a text from the game's function: the font string formats the numbers, two decimals.
  if isNumber(value) then
    if hasSecond and isNumber(second) and pcall(fontString.SetFormattedText, fontString, "%.2f (%.2f)%s", value, second, suffix) then
      return
    end
    if pcall(fontString.SetFormattedText, fontString, "%.2f%s", value, suffix) then
      return
    end
  end
  if not (found and pcall(fontString.SetText, fontString, text)) then
    fontString:SetText("")
  end
end

-- The numbers at the right of a bar have a column of a fixed width, and the name ends where
-- the column starts. A font string with a secret text has a secret width, and what hangs on
-- it could not be placed (the game's own code gives such texts a fixed width for that:
-- Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.lua).
-- row: { value = , name = , bar = }. wide: two numbers and a share; else one number.
function ns.SetValueColumn(row, wide)
  local width = wide and 132 or 78
  if row.valueWidth ~= width then
    row.valueWidth = width
    row.value:SetWidth(width)
    row.name:SetPoint("RIGHT", row.bar, "RIGHT", -(width + 10), 0)
  end
end
-- Shows a text that can be secret (a player name during a fight), with an optional number before it.
function ns.SetName(fontString, name, rank)
  if rank then
    if not ns.IsSecret(name) and type(name) == "string" then
      fontString:SetText(rank .. ". " .. name)
      return
    end
    if pcall(fontString.SetFormattedText, fontString, "%d. %s", rank, name) then
      return
    end
  end
  if not pcall(fontString.SetText, fontString, name) then
    fontString:SetText("")
  end
end

-- Fills a status bar. Works for secret numbers.
function ns.SetBar(bar, value, max)
  if ns.Usable(max) and max <= 0 then
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    return
  end
  if not (pcall(bar.SetMinMaxValues, bar, 0, max) and pcall(bar.SetValue, bar, value)) then
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
  end
end

-- Red, green and blue for a source: the colour of its class, or grey.
function ns.SourceColor(classFilename)
  if ns.GetOption("classColors") and type(classFilename) == "string" and not ns.IsSecret(classFilename) then
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFilename]
    if color then
      return color.r, color.g, color.b
    end
  end
  return 0.55, 0.55, 0.6
end

---------------------------------------------------------------------------------------------------
-- Saved fights: a copy of each fight in ForeverMeterDB, so that the list survives a log out.
-- Only plain values are kept: the game refuses secret values in saved data, so a secret value is
-- left out (a name becomes "?", a number is missing). Each fight keeps the four main modes.

local HISTORY_MAX = 15 -- fights kept
local HISTORY_MODES = { "dps", "damage", "hps", "healing" }
local SPELLS_MAX = 15 -- spells kept for each player

local function plainNumber(value)
  return ns.Usable(value) and value or nil
end

local function plainText(value)
  return (not ns.IsSecret(value) and type(value) == "string") and value or nil
end

function ns.History()
  local list = ForeverMeterDB and ForeverMeterDB.history
  return type(list) == "table" and list or {}
end

function ns.HistoryEntry(id)
  for _, entry in ipairs(ns.History()) do
    if entry.id == id then
      return entry
    end
  end
  return nil
end

-- The data of one mode of a fight, as plain values: the same shape as ns.GetSession.
local function copySession(mode, segment)
  local session = ns.GetSession(mode, segment)
  if not session then
    return nil
  end
  local copy = {
    maxAmount = plainNumber(session.maxAmount),
    totalAmount = plainNumber(session.totalAmount),
    combatSources = {},
  }
  for _, source in ipairs(session.combatSources) do
    local row = {
      name = plainText(source.name) or "?",
      classFilename = plainText(source.classFilename),
      isLocalPlayer = source.isLocalPlayer == true,
      totalAmount = plainNumber(source.totalAmount),
      amountPerSecond = plainNumber(ns.Rate(source.totalAmount, source.amountPerSecond, segment)),
      deathTimeSeconds = plainNumber(source.deathTimeSeconds),
      sourceGUID = plainText(source.sourceGUID),
      sourceCreatureID = plainNumber(source.sourceCreatureID),
      spells = {},
    }
    local detail = row.sourceGUID and ns.GetSource(mode, segment, row.sourceGUID, row.sourceCreatureID)
    if detail then
      row.maxAmount = plainNumber(detail.maxAmount)
      for _, spell in ipairs(detail.combatSpells) do
        if #row.spells >= SPELLS_MAX then
          break
        end
        row.spells[#row.spells + 1] = {
          spellID = plainNumber(spell.spellID),
          totalAmount = plainNumber(spell.totalAmount),
          amountPerSecond = plainNumber(ns.Rate(spell.totalAmount, spell.amountPerSecond, segment)),
        }
      end
    end
    copy.combatSources[#copy.combatSources + 1] = row
  end
  return copy
end

-- Keeps the fight that the game has just finished, if it has data. Returns true when it was kept.
function ns.SaveFight()
  if not ForeverMeterDB or not ns.GetOption("keepFights") then
    return false
  end
  local segment = { type = 1 }
  local probe = ns.GetSession(ns.ModeByKey.dps, segment)
  if not probe or #probe.combatSources == 0 then
    return false
  end
  -- A moment after a fight the game can still give secret values. A copy then would keep
  -- nothing: the caller tries again (ns.SaveFightWhenPlain).
  if not ns.Usable(probe.totalAmount) then
    return false, "secret"
  end
  for _, source in ipairs(probe.combatSources) do
    if not ns.Usable(source.totalAmount) or plainText(source.name) == nil then
      return false, "secret"
    end
  end
  local clock = ""
  local okDate, text = pcall(date, "%H:%M")
  if okDate and type(text) == "string" then
    clock = text
  end
  local entry = {
    id = tostring(time and time() or 0) .. "-" .. tostring(math.random(100000, 999999)),
    name = "Fight at " .. clock,
    duration = plainNumber(ns.Duration(segment)),
    modes = {},
  }
  for _, key in ipairs(HISTORY_MODES) do
    entry.modes[key] = copySession(ns.ModeByKey[key], segment)
  end
  if type(ForeverMeterDB.history) ~= "table" then
    ForeverMeterDB.history = {}
  end
  local list = ForeverMeterDB.history
  table.insert(list, 1, entry)
  while #list > HISTORY_MAX do
    table.remove(list)
  end
  return true
end

-- Keeps the fight that has just ended, once its values are plain: a try every half second, for
-- five seconds at most. A new fight stops the tries. done(saved) runs after the last try.
local SAVE_INTERVAL, SAVE_TRIES = 0.5, 10
local saveRun = 0

function ns.StopSaving()
  saveRun = saveRun + 1
end

function ns.SaveFightWhenPlain(done)
  saveRun = saveRun + 1
  local run, tries = saveRun, 0
  local function try()
    if run ~= saveRun then
      return
    end
    tries = tries + 1
    local ok, saved, why = pcall(ns.SaveFight)
    if ok and not saved and why == "secret" and tries < SAVE_TRIES and C_Timer and C_Timer.After then
      C_Timer.After(SAVE_INTERVAL, try)
      return
    end
    if done then
      done(ok and saved or false)
    end
  end
  try()
end

-- The amount per second of a source or a spell. The game can leave it out; after a fight it is
-- then the total over the duration of the fight. In a fight the numbers are secret and nothing
-- is calculated: the rate stays as the game gives it.
function ns.Rate(total, rate, segment)
  if ns.Usable(rate) or ns.IsSecret(rate) then
    return rate
  end
  if not ns.Usable(total) then
    return rate
  end
  local duration = ns.Duration(segment)
  if ns.Usable(duration) and duration > 0 then
    return total / duration
  end
  return rate
end

-- The data of a saved fight for a mode, as ns.GetSession gives it.
function ns.HistorySession(mode, segment)
  local entry = ns.HistoryEntry(segment.history)
  return entry and entry.modes and entry.modes[mode.key] or nil
end

-- The spells of a player in a saved fight, as ns.GetSource gives them.
function ns.HistorySource(mode, segment, guid)
  local session = ns.HistorySession(mode, segment)
  if not session or guid == nil then
    return nil
  end
  for _, row in ipairs(session.combatSources) do
    if row.sourceGUID ~= nil and row.sourceGUID == guid then
      return { combatSpells = row.spells, maxAmount = row.maxAmount, totalAmount = row.totalAmount }
    end
  end
  return nil
end

-- The source of the player in a fight, and its place in the list. Nil if the player did nothing.
function ns.OwnSource(session)
  for index, source in ipairs(session.combatSources) do
    if source.isLocalPlayer == true then
      return source, index
    end
  end
  return nil
end
