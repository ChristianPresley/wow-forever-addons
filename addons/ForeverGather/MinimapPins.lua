local _, ns = ...

-- Pins of the learned nodes on the minimap. The minimap shows C_Minimap.GetViewRadius() yards
-- around the player. Where a map lies in the world comes from ns.Position (Position.lua, the
-- shared copy of Forever Atlas). With that, a node of another zone of the same continent has a
-- place on the player's map too (outside 0 to 1), and shows on the minimap near the border.

local UPDATE_SECONDS = 0.1
local LIST_SECONDS = 5 -- the list of nodes is built again after this long (the skill can change)
local FALLBACK_RADIUS = 150 -- yards, when the client gives no radius

local layer
local pins, shown = {}, 0

-- The width and height of a map in yards, or nil for a map without a place in the world.
function ns.MapYards(mapID)
  local P = ns.Position
  local continent, n0, w0 = P.World(mapID, 0, 0)
  if not continent then
    return nil
  end
  local _, nx, wx = P.World(mapID, 100, 0)
  local _, ny, wy = P.World(mapID, 0, 100)
  local width, height = P.Distance(n0, w0, nx, wx), P.Distance(n0, w0, ny, wy)
  if not width or width <= 0 or not height or height <= 0 then
    return nil
  end
  return width, height
end

-- A point of one map (0 to 1) as a point of another map of the same continent (it can be
-- outside 0 to 1), or nil.
function ns.OnOtherMap(fromMap, x, y, toMap)
  local tx, ty = ns.Position.Translate(fromMap, x * 100, y * 100, toMap, true)
  if not tx then
    return nil
  end
  return tx / 100, ty / 100
end
-- The nodes that can show on the minimap of a player on mapID, each with its place on that
-- map: { { node = node, mapID = n, x = n, y = n }, ... }. The nodes of the map itself, and the
-- nodes of the other zones of its continent. With the player's place px, py and a reach in
-- yards, only the nodes within about that reach: the grid of each map gives them, and a map
-- whose nodes are all farther is passed over.
function ns.NodesAround(mapID, px, py, yards)
  local out = {}
  local function add(node, fromMap, x, y)
    if ns.Visible(node) then
      out[#out + 1] = { node = node, mapID = fromMap, x = x, y = y }
    end
  end
  local all = ForeverGatherDB and ForeverGatherDB.nodes or {}
  for otherMap, list in pairs(all) do
    if type(list) == "table" and ns.Usable(otherMap) and (otherMap == mapID or not ns.MapTooLarge(otherMap)) then
      local cx, cy = px, py
      if otherMap ~= mapID and px then
        -- The player's place on the other map; nil when it has no place on this continent.
        cx, cy = ns.OnOtherMap(mapID, px, py, otherMap)
      end
      local width, height = ns.MapYards(otherMap)
      if px and cx and width then
        local rx, ry = yards / width, yards / height
        -- A map that the reach does not touch has no node near.
        if cx + rx >= 0 and cx - rx <= 1 and cy + ry >= 0 and cy - ry <= 1 then
          ns.GridOf(list, otherMap):Near(cx, cy, rx, ry, function(node)
            if otherMap == mapID then
              add(node, mapID, node.x, node.y)
            else
              local x, y = ns.OnOtherMap(otherMap, node.x, node.y, mapID)
              if x then
                add(node, otherMap, x, y)
              end
            end
          end)
        end
      elseif not px then
        for _, node in ipairs(list) do
          if otherMap == mapID then
            add(node, mapID, node.x, node.y)
          else
            local x, y = ns.OnOtherMap(otherMap, node.x, node.y, mapID)
            if not x then
              break -- the map has no place on this continent
            end
            add(node, otherMap, x, y)
          end
        end
      end
    end
  end
  return out
end

-- The list of the nodes within reach + MARGIN yards of a place. It is kept while the player
-- stays within MARGIN yards of that place and the reach is the same, until the nodes or the
-- options change, the player is on another map, or LIST_SECONDS passed. Without a place, all
-- nodes around. The second result is a number that changes with each new list.
local MARGIN = 100
local list, listMap, listTime, listX, listY, listYards
local listDirty, listNumber = true, 0
function ns.NearList(mapID, px, py, yards)
  local now = GetTime()
  local moved = false
  if px and listX then
    local width, height = ns.MapYards(mapID)
    if width then
      local east, north = (px - listX) * width, (py - listY) * height
      moved = east * east + north * north > MARGIN * MARGIN
    end
  end
  if listDirty or mapID ~= listMap or now - listTime > LIST_SECONDS or moved or (px == nil) ~= (listX == nil) or (yards or 0) > (listYards or 0) then
    list = ns.NodesAround(mapID, px, py, yards and (yards + MARGIN))
    listMap, listTime, listX, listY, listYards = mapID, now, px, py, yards
    listDirty = false
    listNumber = listNumber + 1
  end
  return list, listNumber
end
ns.OnChange(function()
  listDirty = true
end)
-- Where a node is on the minimap, in pixels from its centre (right, up), or nil off the minimap.
-- facing is the player's facing in radians when the minimap turns with the player, else nil.
-- square is true for a square minimap: its corners show too.
function ns.MinimapOffset(node, px, py, width, height, radius, half, facing, square)
  local east = (node.x - px) * width
  local north = (py - node.y) * height
  if not square and east * east + north * north > radius * radius then
    return nil
  end
  if facing then
    local c, s = math.cos(facing), math.sin(facing)
    east, north = east * c + north * s, north * c - east * s
  end
  if square and (math.abs(east) > radius or math.abs(north) > radius) then
    return nil
  end
  return east / radius * half, north / radius * half
end

-- Addons that change the form of the minimap say so with the global function GetMinimapShape
-- (a convention among addons; the game has no such function).
local function isSquare()
  local shape = rawget(_G, "GetMinimapShape")
  return type(shape) == "function" and shape() == "SQUARE"
end

local function hideAll()
  for index = 1, shown do
    pins[index]:Hide()
  end
  shown = 0
end

-- What the pins were last placed for. Nothing is done while none of it changes.
local last = {}
local dirty = true

local function draw()
  if not layer then
    return
  end
  local mapID, px, py
  if ns.GetOption("minimap") then
    mapID, px, py = ns.PlayerPosition()
  end
  local width, height
  if mapID then
    width, height = ns.MapYards(mapID)
  end
  if not width then
    if shown > 0 or dirty then
      hideAll()
      wipe(last)
    end
    return
  end
  local radius = C_Minimap.GetViewRadius()
  if not ns.Usable(radius) or radius <= 0 then
    radius = FALLBACK_RADIUS
  end
  local half = Minimap:GetWidth() / 2
  local facing = false
  if GetCVar("rotateMinimap") == "1" then
    facing = GetPlayerFacing()
    if not ns.Usable(facing) then
      -- The game hides the facing here; a wrong turn would put pins in wrong places.
      hideAll()
      wipe(last)
      return
    end
  end
  local size = ns.GetOption("size")
  local square = isSquare()
  -- A square minimap shows its corners, at 1.42 times the radius.
  local near, number = ns.NearList(mapID, px, py, radius * 1.42)
  if not dirty and last.number == number and last.px == px and last.py == py and last.radius == radius
    and last.half == half and last.facing == facing and last.size == size and last.square == square then
    return
  end
  dirty = false
  last.number = number
  last.px, last.py, last.radius, last.half, last.facing, last.size, last.square = px, py, radius, half, facing, size, square
  local count = 0
  for _, entry in ipairs(near) do
    local x, y = ns.MinimapOffset(entry, px, py, width, height, radius, half, facing or nil, square)
    if x then
      count = count + 1
      local pin = pins[count]
      if not pin then
        pin = ns.NewPin(layer)
        pins[count] = pin
      end
      ns.SetPinNode(pin, entry.node, size, entry.mapID)
      pin:ClearAllPoints()
      pin:SetPoint("CENTER", layer, "CENTER", x, y)
      pin:Show()
    end
  end
  for index = count + 1, shown do
    pins[index]:Hide()
  end
  shown = count
end

function ns.MinimapPinCount()
  return shown
end

function ns.RefreshMinimapPins()
  dirty = true
  draw()
end

if Minimap then
  layer = CreateFrame("Frame", nil, Minimap)
  layer:SetAllPoints(Minimap)
  layer:SetFrameLevel(Minimap:GetFrameLevel() + 5)
  local since = 0
  layer:SetScript("OnUpdate", function(_, elapsed)
    since = since + elapsed
    if since >= UPDATE_SECONDS then
      since = 0
      draw()
    end
  end)
  ns.OnChange(ns.RefreshMinimapPins)
end
