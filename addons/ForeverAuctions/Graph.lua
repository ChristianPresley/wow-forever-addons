local _, ns = ...

-- Price graph: the lowest price of each day of one item, as bars, for a range of dates.
-- The data is the daily lows that the addon keeps for each item (the "days of prices" option).
-- Two places show it: a window (/fah graph, a click in the price window) and a small graph beside the
-- item tooltip at the auction house.

local DAY = 86400
local FRAME_NAME = "ForeverAuctionsGraphFrame"
local WIDTH, HEIGHT = 600, 380
-- Ranges of the buttons, in days. Nil is everything that is stored.
local RANGES = { { 7, "7 days" }, { 14, "14 days" }, { 30, "30 days" }, { 90, "90 days" }, { nil, "All" } }
local TIP_WIDTH, TIP_HEIGHT = 230, 120

local frame, tip
local hooked = {} -- the tooltips whose hiding hides the small graph
local current = { itemID = nil, days = 14 }

-- The daily lows of an item in the last number of days (nil: all), the oldest first.
-- Returns { { day = day number, price = copper } ... }, low, high, average; nil if there is none.
function ns.GraphData(itemID, days)
  local entry = ns.Prices()[itemID]
  if type(entry) ~= "table" or type(entry.days) ~= "table" then
    return nil
  end
  local today = math.floor(time() / DAY)
  local first = days and (today - days + 1) or -math.huge
  local points = {}
  for day, price in pairs(entry.days) do
    if type(day) == "number" and type(price) == "number" and day >= first and day <= today then
      points[#points + 1] = { day = day, price = price }
    end
  end
  if #points == 0 then
    return nil
  end
  table.sort(points, function(a, b)
    return a.day < b.day
  end)
  local low, high, sum = math.huge, 0, 0
  for _, point in ipairs(points) do
    low, high, sum = math.min(low, point.price), math.max(high, point.price), sum + point.price
  end
  return points, low, high, math.floor(sum / #points + 0.5)
end

local function dateOf(day)
  return date("%b %d", day * DAY + DAY / 2)
end

---------------------------------------------------------------------------------------------------
-- A plot: bars, the average line and the labels of the axes, on a frame of a given size.

local function createPlot(parent, width, height, left, top)
  local view = { width = width, height = height, bars = {} }
  view.plot = CreateFrame("Frame", nil, parent)
  view.plot:SetPoint("TOPLEFT", left, -top)
  view.plot:SetSize(width, height)
  local background = view.plot:CreateTexture(nil, "BACKGROUND")
  background:SetAllPoints()
  background:SetColorTexture(1, 1, 1, 0.04)
  local axis = view.plot:CreateTexture(nil, "BORDER")
  axis:SetColorTexture(0.6, 0.6, 0.6, 0.8)
  axis:SetPoint("BOTTOMLEFT")
  axis:SetSize(width, 1)
  view.avgLine = view.plot:CreateTexture(nil, "OVERLAY")
  view.avgLine:SetColorTexture(0.4, 0.8, 1, 0.9)
  view.topLabel = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  view.topLabel:SetPoint("TOPRIGHT", view.plot, "TOPLEFT", -6, 0)
  view.startLabel = parent:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  view.startLabel:SetPoint("TOPLEFT", view.plot, "BOTTOMLEFT", 0, -4)
  view.endLabel = parent:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  view.endLabel:SetPoint("TOPRIGHT", view.plot, "BOTTOMRIGHT", 0, -4)
  return view
end

-- Draws the graph of an item into a plot. Returns what GraphData returns.
local function drawPlot(view, itemID, days)
  for _, bar in ipairs(view.bars) do
    bar:Hide()
  end
  local points, low, high, average = ns.GraphData(itemID, days)
  view.avgLine:SetShown(points ~= nil)
  if not points then
    view.topLabel:SetText("")
    view.startLabel:SetText("")
    view.endLabel:SetText("")
    return nil
  end
  local today = math.floor(time() / DAY)
  -- The days on the axis: the whole range, or from the first stored day for "All".
  local first = days and (today - days + 1) or points[1].day
  local slot = view.width / (today - first + 1)
  local top = high > 0 and high or 1
  for i, point in ipairs(points) do
    local bar = view.bars[i]
    if not bar then
      bar = view.plot:CreateTexture(nil, "ARTWORK")
      view.bars[i] = bar
    end
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMLEFT", view.plot, "BOTTOMLEFT", (point.day - first) * slot + slot * 0.15, 0)
    bar:SetSize(math.max(1, slot * 0.7), math.max(1, view.height * point.price / top))
    if point.price == low then
      bar:SetColorTexture(0.3, 0.85, 0.3, 0.95)
    else
      bar:SetColorTexture(0.85, 0.65, 0.34, 0.9)
    end
    bar:Show()
  end
  view.avgLine:ClearAllPoints()
  view.avgLine:SetPoint("BOTTOMLEFT", view.plot, "BOTTOMLEFT", 0, view.height * average / top)
  view.avgLine:SetSize(view.width, 1)
  view.topLabel:SetText(ns.Money(high))
  view.startLabel:SetText(dateOf(first))
  view.endLabel:SetText(dateOf(today))
  return points, low, high, average
end

local function itemName(itemID)
  local name = C_Item.GetItemInfo and C_Item.GetItemInfo(itemID)
  return type(name) == "string" and name or ("item " .. itemID)
end

---------------------------------------------------------------------------------------------------
-- The window

local function draw()
  if not (frame and frame:IsShown() and current.itemID) then
    return
  end
  frame.TitleText:SetText("Price graph: " .. itemName(current.itemID))
  for i, button in ipairs(frame.rangeButtons) do
    button:SetEnabled(RANGES[i][1] ~= current.days)
  end
  local points, low, high, average = drawPlot(frame.view, current.itemID, current.days)
  frame.empty:SetShown(points == nil)
  frame.summary:SetText(points and string.format("%d days with a price. Lowest %s, highest %s, average %s (the line).",
    #points, ns.Money(low), ns.Money(high), ns.Money(average)) or "")
end

local function createWindow()
  local ok, window = pcall(CreateFrame, "Frame", FRAME_NAME, UIParent, "BasicFrameTemplateWithInset")
  if not ok then
    window = CreateFrame("Frame", FRAME_NAME, UIParent)
    local background = window:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.05, 0.05, 0.05, 0.95)
    window.TitleText = window:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    window.TitleText:SetPoint("TOP", 0, -6)
  end
  frame = window
  frame:Hide()
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetPoint("CENTER")
  frame:SetToplevel(true)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  tinsert(UISpecialFrames, FRAME_NAME)

  local content = CreateFrame("Frame", nil, frame)
  content:SetAllPoints()
  content:SetFrameLevel(frame:GetFrameLevel() + 10)

  frame.rangeButtons = {}
  for i, range in ipairs(RANGES) do
    local button = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    button:SetSize(80, 22)
    button:SetPoint("TOPLEFT", 16 + (i - 1) * 86, -32)
    button:SetText(range[2])
    button:SetScript("OnClick", function()
      current.days = range[1]
      draw()
    end)
    frame.rangeButtons[i] = button
  end

  frame.summary = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  frame.summary:SetPoint("TOPLEFT", 16, -64)
  frame.summary:SetPoint("RIGHT", content, "RIGHT", -16, 0)
  frame.summary:SetJustifyH("LEFT")

  frame.view = createPlot(content, WIDTH - 116, HEIGHT - 144, 96, 92)

  frame.empty = content:CreateFontString(nil, "ARTWORK", "GameFontDisable")
  frame.empty:SetPoint("CENTER", frame.view.plot, "CENTER")
  frame.empty:SetWidth(WIDTH - 160)
  frame.empty:SetText("No prices of this item in these dates. Search for it at the auction house, or choose a longer range.")

  local note = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  note:SetPoint("BOTTOMLEFT", 16, 12)
  note:SetPoint("RIGHT", content, "RIGHT", -16, 0)
  note:SetJustifyH("LEFT")
  note:SetText("One bar per day: the lowest price seen that day. Green: the lowest day. Keep more days with /fah days.")

  frame:SetScript("OnShow", draw)
end

-- Opens the graph of an item. days: the range to start with (nil keeps the last one).
function ns.ShowGraph(itemID, days)
  if not ForeverAuctionsDB or type(itemID) ~= "number" then
    return
  end
  if not frame then
    local ok, problem = pcall(createWindow)
    if not ok then
      frame = nil
      ns.Print("the price graph could not be made: " .. tostring(problem))
      return
    end
  end
  current.itemID = itemID
  if days ~= nil then
    current.days = days > 0 and days or nil
  end
  frame:Show()
  if frame.Raise then
    frame:Raise()
  end
  draw()
end

---------------------------------------------------------------------------------------------------
-- Beside the tooltip at the auction house: the same graph, small, for the range last chosen in the
-- window. Only while the auction house is open, the tooltip's owner is part of its window and the
-- player is not in a fight.

local function isSecret(value)
  return issecretvalue and issecretvalue(value) or false
end

local function ownedByAuctionHouse(tooltip)
  local house = AuctionHouseFrame
  if not (house and house:IsShown()) then
    return false
  end
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  for _ = 1, 30 do
    if not owner then
      return false
    end
    if owner == house then
      return true
    end
    owner = owner.GetParent and owner:GetParent()
  end
  return false
end

local function createTip()
  tip = CreateFrame("Frame", "ForeverAuctionsTooltipGraph", UIParent)
  tip:SetSize(TIP_WIDTH + 70, TIP_HEIGHT + 44)
  tip:SetFrameStrata("TOOLTIP")
  tip:Hide()
  local background = tip:CreateTexture(nil, "BACKGROUND")
  background:SetAllPoints()
  background:SetColorTexture(0.03, 0.03, 0.03, 0.92)
  tip.title = tip:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  tip.title:SetPoint("TOPLEFT", 8, -6)
  tip.title:SetPoint("RIGHT", tip, "RIGHT", -8, 0)
  tip.title:SetJustifyH("LEFT")
  tip.view = createPlot(tip, TIP_WIDTH, TIP_HEIGHT, 62, 22)
end

function ns.HideTooltipGraph()
  if tip then
    tip:Hide()
    tip.itemID = nil
  end
end

-- Shows the small graph of an item beside a tooltip. Returns true if it is shown.
function ns.ShowTooltipGraph(tooltip, itemID)
  if not (ForeverAuctionsDB and ns.GetOption("tooltipGraph")) then
    return false
  end
  if type(itemID) ~= "number" or isSecret(itemID) or (InCombatLockdown and InCombatLockdown()) then
    return false
  end
  if not ownedByAuctionHouse(tooltip) or not ns.GraphData(itemID, current.days) then
    ns.HideTooltipGraph()
    return false
  end
  if not tip then
    local ok = pcall(createTip)
    if not ok then
      tip = nil
      return false
    end
  end
  if not hooked[tooltip] then
    hooked[tooltip] = true
    tooltip:HookScript("OnHide", ns.HideTooltipGraph)
    -- The tooltip is cleared before it shows something else; the item data comes after that.
    pcall(tooltip.HookScript, tooltip, "OnTooltipCleared", ns.HideTooltipGraph)
  end
  tip.itemID = itemID
  tip.title:SetText(string.format("Lowest price per day, %s", current.days and ("last " .. current.days .. " days") or "all days"))
  drawPlot(tip.view, itemID, current.days)
  tip:ClearAllPoints()
  -- Beside the tooltip, on the side with room.
  local right = tooltip:GetRight()
  local screen = UIParent:GetRight()
  if right and screen and right + tip:GetWidth() > screen then
    tip:SetPoint("TOPRIGHT", tooltip, "TOPLEFT", -2, 0)
  else
    tip:SetPoint("TOPLEFT", tooltip, "TOPRIGHT", 2, 0)
  end
  tip:Show()
  return true
end

function ns.TooltipGraphShown()
  return tip ~= nil and tip:IsShown(), tip and tip.itemID
end

ns.OnOptionChanged(function(key, value)
  if key == "tooltipGraph" and not value then
    ns.HideTooltipGraph()
  end
end)

local events = CreateFrame("Frame")
ns.SafeRegister(events, "AUCTION_HOUSE_CLOSED")
ns.SafeRegister(events, "PLAYER_REGEN_DISABLED")
events:SetScript("OnEvent", ns.HideTooltipGraph)
