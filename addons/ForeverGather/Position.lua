local _, ns = ...

-- Positions in the world and on maps. This file is the same in every Forever addon that needs it
-- (Forever Atlas, Forever Compass, Forever Gather): each addon has its own copy, so that none
-- depends on another. Change all copies together.
--
-- Map positions are x, y from 0 to 100 (left to right, top to bottom). World positions are
-- continent, north, west in yards, as C_Map.GetWorldPosFromMapPos and UnitPosition give them.
-- Every function returns nil where the game gives no usable value (an instance, a secret value,
-- a map without a place in the world); none raises an error.

local P = {}
ns.Position = P

local function usable(value)
  return type(value) == "number" and not (issecretvalue and issecretvalue(value))
end

-- The world position of one point of a map (0 to 1), or nil.
local function corner(mapID, x, y)
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
    return nil
  end
  local ok, continent, position = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
  if not ok or not usable(continent) or type(position) ~= "table" or type(position.GetXY) ~= "function" then
    return nil
  end
  local north, west = position:GetXY()
  if not usable(north) or not usable(west) then
    return nil
  end
  return continent, north, west
end

-- The place of each map in the world, from three of its points: the top left, the top right and
-- the bottom left. Maps do not move, so it is read once.
--   frames[mapID] = { continent, n0, w0, nx, wx, ny, wy, n1, w1 } or false
-- where n0, w0 is the top left, nx, wx the change for x from 0 to 1, ny, wy the change for y,
-- and n1, w1 the bottom right.
local frames = {}

local function frameOf(mapID)
  if not usable(mapID) then
    return nil
  end
  local known = frames[mapID]
  if known ~= nil then
    return known or nil
  end
  local result = false
  local continent, n0, w0 = corner(mapID, 0, 0)
  local continentX, nX, wX = corner(mapID, 1, 0)
  local continentY, nY, wY = corner(mapID, 0, 1)
  local continent1, n1, w1 = corner(mapID, 1, 1)
  if continent and continentX == continent and continentY == continent and continent1 == continent then
    result = { continent, n0, w0, nX - n0, wX - w0, nY - n0, wY - w0, n1, w1 }
    -- A map with no extent in the world cannot be turned back into map positions.
    local det = result[4] * result[7] - result[5] * result[6]
    if det == 0 then
      result = false
    end
  end
  frames[mapID] = result
  return result or nil
end

-- Forget what was read about the maps (for tests that change the stand-in's world).
function P.ClearCache()
  frames = {}
end

-- continent, north, west of x, y (0 to 100) on mapID.
function P.World(mapID, x, y)
  local f = frameOf(mapID)
  if not f or not usable(x) or not usable(y) then
    return nil
  end
  x, y = x / 100, y / 100
  return f[1], f[2] + f[4] * x + f[6] * y, f[3] + f[5] * x + f[7] * y
end

-- continent, north and west of the top left and of the bottom right of mapID: the place of the
-- map in the world, as the game gives the corners (0, 0) and (1, 1).
function P.MapRect(mapID)
  local f = frameOf(mapID)
  if not f then
    return nil
  end
  return f[1], f[2], f[3], f[8], f[9]
end

-- x, y (0 to 100) on mapID of a world position, or nil on another continent. Outside the map it
-- is nil too, unless unclipped is true: then x, y go past 0 and 100.
function P.ToMap(continent, north, west, mapID, unclipped)
  local f = frameOf(mapID)
  if not f or not usable(north) or not usable(west) or continent ~= f[1] then
    return nil
  end
  local dn, dw = north - f[2], west - f[3]
  local det = f[4] * f[7] - f[5] * f[6]
  local x = (dn * f[7] - dw * f[6]) / det
  local y = (f[4] * dw - f[5] * dn) / det
  if not unclipped and (x < 0 or x > 1 or y < 0 or y > 1) then
    return nil
  end
  return x * 100, y * 100
end

-- x, y on toMapID of x, y on fromMapID, through the world: across zones of one continent too.
function P.Translate(fromMapID, x, y, toMapID, unclipped)
  if fromMapID == toMapID and usable(x) and usable(y) then
    return x, y
  end
  local continent, north, west = P.World(fromMapID, x, y)
  if not continent then
    return nil
  end
  return P.ToMap(continent, north, west, toMapID, unclipped)
end

-- continent, north, west of the player.
function P.Player()
  if not UnitPosition then
    return nil
  end
  local ok, north, west, _, continent = pcall(UnitPosition, "player")
  if not ok or not usable(north) or not usable(west) or not usable(continent) then
    return nil
  end
  return continent, north, west
end

-- x, y (0 to 100) and the map of the player: on mapID, else on the map that the game gives for
-- the player.
function P.PlayerOnMap(mapID)
  if not (C_Map and C_Map.GetPlayerMapPosition) then
    return nil
  end
  if mapID == nil and C_Map.GetBestMapForUnit then
    local ok, best = pcall(C_Map.GetBestMapForUnit, "player")
    mapID = ok and best or nil
  end
  if not usable(mapID) then
    return nil
  end
  local ok, position = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
  if not ok or type(position) ~= "table" or type(position.GetXY) ~= "function" then
    return nil
  end
  local x, y = position:GetXY()
  if not usable(x) or not usable(y) then
    return nil
  end
  return x * 100, y * 100, mapID
end

-- Yards between two world positions of one continent.
function P.Distance(north1, west1, north2, west2)
  if not (usable(north1) and usable(west1) and usable(north2) and usable(west2)) then
    return nil
  end
  local dn, dw = north2 - north1, west2 - west1
  return math.sqrt(dn * dn + dw * dw)
end

-- The direction from the first world position to the second, in radians counterclockwise from
-- north, as GetPlayerFacing counts. An arrow turns by Bearing - GetPlayerFacing().
function P.Bearing(north1, west1, north2, west2)
  if not (usable(north1) and usable(west1) and usable(north2) and usable(west2)) then
    return nil
  end
  return math.atan2(west2 - west1, north2 - north1)
end

-- mapID, or the nearest map above it that has a place in the world (a cave or a floor of a
-- building has none of its own on some clients), or nil.
function P.WorldMap(mapID)
  local id = mapID
  for _ = 1, 10 do
    if not usable(id) or id == 0 then
      return nil
    end
    if frameOf(id) then
      return id
    end
    if not (C_Map and C_Map.GetMapInfo) then
      return nil
    end
    local ok, info = pcall(C_Map.GetMapInfo, id)
    id = ok and type(info) == "table" and info.parentMapID or nil
  end
  return nil
end

-- fn(mapID) runs when the player comes into another zone (and at login). Any number of fn.
local listeners, watcher = {}, nil
local ZONE_EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS" }

function P.OnZoneChanged(fn)
  if type(fn) ~= "function" then
    return
  end
  listeners[#listeners + 1] = fn
  if watcher or not CreateFrame then
    return
  end
  watcher = CreateFrame("Frame")
  for _, event in ipairs(ZONE_EVENTS) do
    pcall(watcher.RegisterEvent, watcher, event)
  end
  watcher:SetScript("OnEvent", function()
    local mapID
    if C_Map and C_Map.GetBestMapForUnit then
      local ok, best = pcall(C_Map.GetBestMapForUnit, "player")
      mapID = ok and usable(best) and best or nil
    end
    for _, listener in ipairs(listeners) do
      local ok, err = pcall(listener, mapID)
      if not ok then
        geterrorhandler()(err)
      end
    end
  end)
end
