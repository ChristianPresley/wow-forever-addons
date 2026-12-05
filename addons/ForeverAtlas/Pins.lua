local _, ns = ...

-- One pin layer on the world map canvas, shared by waypoints, visited areas and notes.
-- A provider is fn(mapID, add); it calls add(x, y, data) with x, y from 0 to 100 and
-- data = { look = , size = , tooltip = fn(tooltip), click = fn(button) }.
-- Pins without click take no mouse input, so the map under them still zooms on a click.

local HOVER_INTERVAL = 0.1

local providers = {}
local active, pool = {}, {}
local layer, hovered
local dirty = true
local shownMap, shownScale, shownWidth, shownHeight, shownLeft, shownTop
local sinceHover = 0
local scanning = false -- a pin needs the layer to look for the pointer (see add)

function ns.AddPinProvider(fn)
  providers[#providers + 1] = fn
end

-- The providers, for the Forever Atlas map (Map.lua), which shows the same pins.
function ns.PinProviders()
  return providers
end

-- The pins on the world map of the game now, for /fatlas status and the tests.
function ns.WorldMapPins()
  return active
end

function ns.RefreshPins()
  dirty = true
  if ns.RefreshMapPins then
    ns.RefreshMapPins()
  end
end

-- x, y (0 to 100) of a point of mapID on the shown map, when that is the same map or one above it.
function ns.ProjectToMap(mapID, x, y, shown)
  if mapID == shown then
    return x, y
  end
  if not C_Map.GetMapRectOnMap then
    return nil
  end
  local id = mapID
  for _ = 1, 8 do
    local ok, info = pcall(C_Map.GetMapInfo, id)
    id = ok and info and info.parentMapID
    if not id or id == 0 then
      return nil
    end
    if id == shown then
      local found, left, right, top, bottom = pcall(C_Map.GetMapRectOnMap, mapID, shown)
      if not found or not ns.Usable(left) or not ns.Usable(right) or not ns.Usable(top) or not ns.Usable(bottom) then
        return nil
      end
      if right <= left or bottom <= top then
        return nil
      end
      return (left + (right - left) * x / 100) * 100, (top + (bottom - top) * y / 100) * 100
    end
  end
  return nil
end

local function showTooltip(pin)
  if not pin.data or not pin.data.tooltip then
    return
  end
  GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
  pin.data.tooltip(GameTooltip)
  GameTooltip:Show()
end

local function hideTooltip(pin)
  if GameTooltip:IsOwned(pin) then
    GameTooltip:Hide()
  end
end

local function acquire()
  local pin = table.remove(pool)
  if not pin then
    pin = CreateFrame("Frame", nil, layer)
    pin.icon = pin:CreateTexture(nil, "ARTWORK")
    pin.icon:SetAllPoints()
    pin:SetScript("OnEnter", function(self)
      hovered = self
      showTooltip(self)
    end)
    pin:SetScript("OnLeave", function(self)
      if hovered == self then
        hovered = nil
      end
      hideTooltip(self)
    end)
    pin:SetScript("OnMouseUp", function(self, button)
      if self.data and self.data.click and self:IsMouseOver() then
        self.data.click(button)
      end
    end)
  end
  return pin
end

local function releaseAll()
  if hovered then
    hideTooltip(hovered)
    hovered = nil
  end
  for i = #active, 1, -1 do
    local pin = active[i]
    hideTooltip(pin)
    pin:Hide()
    pin.data = nil
    pool[#pool + 1] = pin
    active[i] = nil
  end
end

local function rebuild(mapID)
  releaseAll()
  if not mapID then
    return
  end
  local function add(x, y, data)
    if not ns.Usable(x) or not ns.Usable(y) or x < 0 or x > 100 or y < 0 or y > 100 then
      return
    end
    local pin = acquire()
    pin.x, pin.y, pin.data = x / 100, y / 100, data
    pin:SetSize(data.size or 16, data.size or 16)
    ns.SetIcon(pin.icon, data.look)
    -- A pin with a click takes the mouse. One without a click hears only the pointer (for its
    -- tooltip), so a click goes through to the map under it. A client without that split
    -- leaves such a pin deaf, and the layer looks for the pin under the pointer itself.
    if data.click or not pin.SetMouseClickEnabled then
      pin:EnableMouse(data.click ~= nil)
      if pin.SetMouseClickEnabled then
        pin:SetMouseClickEnabled(true)
      end
    else
      pin:EnableMouse(true)
      pin:SetMouseClickEnabled(false)
      pin:SetMouseMotionEnabled(true)
    end
    pin.scanned = not data.click and not pin.SetMouseClickEnabled
    pin:Show()
    active[#active + 1] = pin
  end
  for _, provider in ipairs(providers) do
    local ok, err = pcall(provider, mapID, add)
    if not ok then
      geterrorhandler()(err)
    end
  end
  scanning = false
  for _, pin in ipairs(active) do
    scanning = scanning or pin.scanned
  end
end

-- The part of the canvas that the map shows, in the units of the canvas (x from the left, y down
-- from the top), or nil where it cannot be told.
local function visibleRect(canvas)
  local container = WorldMapFrame.ScrollContainer
  if not container then
    return nil
  end
  local cl, ct = canvas:GetLeft(), canvas:GetTop()
  local l, r, t, b = container:GetLeft(), container:GetRight(), container:GetTop(), container:GetBottom()
  local own, outer = canvas:GetEffectiveScale(), container:GetEffectiveScale()
  local U = ns.Usable
  -- A frame without a place on screen yet has no edges.
  if not (U(cl) and U(ct) and U(l) and U(r) and U(t) and U(b) and U(own) and U(outer)) or own <= 0 then
    return nil
  end
  local k = outer / own
  return l * k - cl, r * k - cl, ct - t * k, ct - b * k
end

-- Pins keep their size on screen: the canvas scales with the zoom, each pin by the inverse.
-- A pin outside the part of the map that shows is hidden: at a deep zoom most of them are.
local function layout(canvas, scale, width, height)
  local left, right, top, bottom = visibleRect(canvas)
  for _, pin in ipairs(active) do
    pin:SetScale(1 / scale)
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", canvas, "TOPLEFT", width * pin.x * scale, -height * pin.y * scale)
    local shown = true
    if left then
      -- The pin's place and half its size, in the units of the canvas.
      local px, py, half = width * pin.x, height * pin.y, (pin.data.size or 16) / scale / 2
      shown = px + half >= left and px - half <= right and py + half >= top and py - half <= bottom
    end
    if not shown and pin == hovered then
      hideTooltip(pin)
      hovered = nil
    end
    pin:SetShown(shown)
  end
end

-- Only for pins that cannot hear the pointer without taking clicks (see add): the pin under it.
local function updateHover()
  local found
  local container = WorldMapFrame.ScrollContainer
  if not container or container:IsMouseOver() then
    for _, pin in ipairs(active) do
      if pin.scanned and pin:IsShown() and pin:IsMouseOver() then
        found = pin
        break
      end
    end
  end
  if found == hovered then
    return
  end
  if hovered then
    hideTooltip(hovered)
  end
  hovered = found
  if found then
    showTooltip(found)
  end
end

local function step(delta)
  local canvas = WorldMapFrame:GetCanvas()
  local mapID = WorldMapFrame:GetMapID()
  local scale = WorldMapFrame:GetCanvasScale()
  local width, height = canvas:GetWidth(), canvas:GetHeight()
  if not ns.Usable(scale) or scale <= 0 then
    return
  end
  if dirty or mapID ~= shownMap then
    dirty = false
    shownMap = mapID
    rebuild(mapID)
    shownScale = nil
  end
  -- The canvas moves when the player drags the map: the pins that show change with it.
  local left, top = canvas:GetLeft(), canvas:GetTop()
  if scale ~= shownScale or width ~= shownWidth or height ~= shownHeight or left ~= shownLeft or top ~= shownTop then
    shownScale, shownWidth, shownHeight, shownLeft, shownTop = scale, width, height, left, top
    layout(canvas, scale, width, height)
  end
  if scanning then
    sinceHover = sinceHover + delta
    if sinceHover >= HOVER_INTERVAL then
      sinceHover = 0
      updateHover()
    end
  end
end

local function frameLevel(canvas)
  local manager = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
  if manager and manager.GetValidFrameLevel then
    for _, name in ipairs({ "PIN_FRAME_LEVEL_WAYPOINT_LOCATION", "PIN_FRAME_LEVEL_MAP_HIGHLIGHT" }) do
      local ok, level = pcall(manager.GetValidFrameLevel, manager, name)
      if ok and ns.Usable(level) then
        return level
      end
    end
  end
  return math.min(9000, canvas:GetFrameLevel() + 2000)
end

local function build()
  if not (WorldMapFrame.GetCanvas and WorldMapFrame.GetCanvasScale and WorldMapFrame.GetMapID) then
    return
  end
  local canvas = WorldMapFrame:GetCanvas()
  if not canvas then
    return
  end
  layer = CreateFrame("Frame", nil, canvas)
  layer:SetAllPoints(canvas)
  layer:SetFrameLevel(frameLevel(canvas))
  layer:SetScript("OnUpdate", function(self, delta)
    local ok, err = pcall(step, delta)
    if not ok then
      -- A client without the expected map API: the pins go, the map stays.
      self:SetScript("OnUpdate", nil)
      self:Hide()
      geterrorhandler()(err)
    end
  end)
  layer:SetScript("OnHide", function()
    if hovered then
      hideTooltip(hovered)
      hovered = nil
    end
  end)
end

-- fn runs once the world map exists.
function ns.WhenMapReady(fn)
  if WorldMapFrame then
    fn()
    return
  end
  local waiter = CreateFrame("Frame")
  waiter:RegisterEvent("ADDON_LOADED")
  waiter:SetScript("OnEvent", function(self)
    if WorldMapFrame then
      self:UnregisterEvent("ADDON_LOADED")
      fn()
    end
  end)
end

ns.OnLogin(function()
  ns.WhenMapReady(build)
end)

-- For other addons: pins on the world map and on the Forever Atlas map, the same as the pins of
-- this addon. An addon that lists ForeverAtlas in OptionalDeps finds this table when it loads.
--   ForeverAtlasAPI.AddPinProvider(fn): fn(mapID, add) calls add(x, y, data) for each pin, with
--     x, y from 0 to 100 on that map and data = { look = { atlas =, texture =, coords =
--     { left, right, top, bottom }, color = { r, g, b } }, size = n, tooltip = fn(tooltip),
--     click = fn(button) }. A pin without click takes no mouse input.
--   ForeverAtlasAPI.RefreshPins(): the providers are asked again (their pins changed).
ForeverAtlasAPI = {
  version = 1,
  AddPinProvider = function(fn)
    if type(fn) ~= "function" then
      error("ForeverAtlasAPI.AddPinProvider: expected a function", 2)
    end
    ns.AddPinProvider(fn)
    ns.RefreshPins()
  end,
  RefreshPins = function()
    ns.RefreshPins()
  end,
}
