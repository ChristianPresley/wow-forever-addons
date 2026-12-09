local _, ns = ...

-- Price graph: the lowest price of each day of one item, as bars, for a range of dates.
-- The data is the daily lows that the addon keeps for each item (the "days of prices" option).

local DAY = 86400
local FRAME_NAME = "ForeverAuctionsGraphFrame"
local WIDTH, HEIGHT = 600, 380
local PLOT_LEFT, PLOT_RIGHT, PLOT_TOP, PLOT_BOTTOM = 96, 20, 92, 52
local PLOT_WIDTH = WIDTH - PLOT_LEFT - PLOT_RIGHT
local PLOT_HEIGHT = HEIGHT - PLOT_TOP - PLOT_BOTTOM
-- Ranges of the buttons, in days. Nil is everything that is stored.
local RANGES = { { 7, "7 days" }, { 14, "14 days" }, { 30, "30 days" }, { 90, "90 days" }, { nil, "All" } }

local frame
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

local function texture(layer, r, g, b, a)
  local t = frame.plot:CreateTexture(nil, layer)
  t:SetColorTexture(r, g, b, a)
  return t
end

local function draw()
  if not (frame and frame:IsShown() and current.itemID) then
    return
  end
  frame.TitleText:SetText("Price graph: " .. (C_Item.GetItemInfo and C_Item.GetItemInfo(current.itemID) or ("item " .. current.itemID)))
  for i, button in ipairs(frame.rangeButtons) do
    button:SetEnabled(RANGES[i][1] ~= current.days)
  end
  for _, bar in ipairs(frame.bars) do
    bar:Hide()
  end
  local points, low, high, average = ns.GraphData(current.itemID, current.days)
  local today = math.floor(time() / DAY)
  frame.avgLine:SetShown(points ~= nil)
  if not points then
    frame.empty:Show()
    frame.summary:SetText("")
    frame.topLabel:SetText("")
    frame.bottomLabel:SetText("")
    frame.startLabel:SetText("")
    frame.endLabel:SetText("")
    return
  end
  frame.empty:Hide()
  -- The days on the axis: the whole range, or from the first stored day for "All".
  local first = current.days and (today - current.days + 1) or points[1].day
  local span = today - first + 1
  local slot = PLOT_WIDTH / span
  local top = high > 0 and high or 1
  for i, point in ipairs(points) do
    local bar = frame.bars[i]
    if not bar then
      bar = texture("ARTWORK", 0.85, 0.65, 0.34, 0.9)
      frame.bars[i] = bar
    end
    local height = math.max(1, PLOT_HEIGHT * point.price / top)
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", (point.day - first) * slot + slot * 0.15, 0)
    bar:SetSize(math.max(1, slot * 0.7), height)
    if point.price == low then
      bar:SetColorTexture(0.3, 0.85, 0.3, 0.95)
    else
      bar:SetColorTexture(0.85, 0.65, 0.34, 0.9)
    end
    bar:Show()
  end
  frame.avgLine:ClearAllPoints()
  frame.avgLine:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", 0, PLOT_HEIGHT * average / top)
  frame.avgLine:SetSize(PLOT_WIDTH, 1)
  frame.topLabel:SetText(ns.Money(high))
  frame.bottomLabel:SetText("0")
  frame.startLabel:SetText(dateOf(first))
  frame.endLabel:SetText(dateOf(today))
  frame.summary:SetText(string.format("%d days with a price. Lowest %s, highest %s, average %s (the line).",
    #points, ns.Money(low), ns.Money(high), ns.Money(average)))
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

  frame.plot = CreateFrame("Frame", nil, content)
  frame.plot:SetPoint("TOPLEFT", PLOT_LEFT, -PLOT_TOP)
  frame.plot:SetSize(PLOT_WIDTH, PLOT_HEIGHT)
  local background = frame.plot:CreateTexture(nil, "BACKGROUND")
  background:SetAllPoints()
  background:SetColorTexture(1, 1, 1, 0.04)
  local axis = texture("BORDER", 0.6, 0.6, 0.6, 0.8)
  axis:SetPoint("BOTTOMLEFT")
  axis:SetSize(PLOT_WIDTH, 1)
  frame.avgLine = texture("OVERLAY", 0.4, 0.8, 1, 0.9)
  frame.bars = {}

  frame.topLabel = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  frame.topLabel:SetPoint("TOPRIGHT", frame.plot, "TOPLEFT", -6, 0)
  frame.bottomLabel = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  frame.bottomLabel:SetPoint("BOTTOMRIGHT", frame.plot, "BOTTOMLEFT", -6, 0)
  frame.startLabel = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.startLabel:SetPoint("TOPLEFT", frame.plot, "BOTTOMLEFT", 0, -6)
  frame.endLabel = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.endLabel:SetPoint("TOPRIGHT", frame.plot, "BOTTOMRIGHT", 0, -6)

  frame.empty = content:CreateFontString(nil, "ARTWORK", "GameFontDisable")
  frame.empty:SetPoint("CENTER", frame.plot, "CENTER")
  frame.empty:SetWidth(PLOT_WIDTH - 40)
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
