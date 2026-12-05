local _, ns = ...

-- A grid of the nodes of one map, in square cells of CELL_YARDS. A look for the nodes near a
-- point reads only the cells that the reach touches, not every node of the map. Grids are not
-- saved: one is built when it is first needed, and dropped at each change of the nodes.

local CELL_YARDS = 50
-- The cell as a part of the map where the game gives no yards for it. At least the widest reach
-- of a merge (ns.SAME in Nodes.lua), so a merge looks at no more than 3 by 3 cells.
local CELL_PART = 0.012

-- The size of a cell of a map, as parts of its width and its height.
function ns.CellSize(mapID)
  local width, height
  if mapID then
    width, height = ns.MapYards(mapID)
  end
  if width then
    return CELL_YARDS / width, CELL_YARDS / height
  end
  return CELL_PART, CELL_PART
end

local Grid = {}
Grid.__index = Grid

local function key(cx, cy)
  return cx .. ":" .. cy
end

function Grid:Cell(x, y)
  return math.floor(x / self.cw), math.floor(y / self.ch)
end

function Grid:Add(node)
  local k = key(self:Cell(node.x, node.y))
  local cell = self.cells[k]
  if not cell then
    cell = {}
    self.cells[k] = cell
  end
  cell[#cell + 1] = node
end

function Grid:Remove(node, x, y)
  local cell = self.cells[key(self:Cell(x or node.x, y or node.y))]
  for index = #(cell or {}), 1, -1 do
    if cell[index] == node then
      table.remove(cell, index)
      return
    end
  end
end

-- After a node moved from x, y.
function Grid:Move(node, x, y)
  local ax, ay = self:Cell(x, y)
  local bx, by = self:Cell(node.x, node.y)
  if ax ~= bx or ay ~= by then
    self:Remove(node, x, y)
    self:Add(node)
  end
end

-- Calls fn(node) for each node in the cells that a box of rx, ry around x, y touches. A true
-- result of fn stops the look and is returned.
function Grid:Near(x, y, rx, ry, fn)
  local x1, y1 = self:Cell(x - rx, y - ry)
  local x2, y2 = self:Cell(x + rx, y + ry)
  for cx = x1, x2 do
    for cy = y1, y2 do
      local cell = self.cells[key(cx, cy)]
      if cell then
        for _, node in ipairs(cell) do
          local result = fn(node)
          if result then
            return result
          end
        end
      end
    end
  end
  return nil
end

-- A new grid of a list of nodes of a map.
function ns.NewGrid(list, mapID)
  local cw, ch = ns.CellSize(mapID)
  local grid = setmetatable({ cw = cw, ch = ch, cells = {}, size = #list, mapID = mapID }, Grid)
  for _, node in ipairs(list) do
    grid:Add(node)
  end
  return grid
end

-- The grid of a list, kept until the nodes change. A grid of another size than the list (nodes
-- added or removed without a change notice, as in the middle of an import) is built again.
local grids = setmetatable({}, { __mode = "k" })
function ns.GridOf(list, mapID)
  local grid = grids[list]
  if not grid or grid.size ~= #list or grid.mapID ~= mapID then
    grid = ns.NewGrid(list, mapID)
    grids[list] = grid
  end
  return grid
end

-- A node was added to a list that has a grid.
function ns.GridAdded(list, node)
  local grid = grids[list]
  if grid then
    grid:Add(node)
    grid.size = #list
  end
end

-- A node of a list moved from x, y.
function ns.GridMoved(list, node, x, y)
  local grid = grids[list]
  if grid then
    grid:Move(node, x, y)
  end
end

ns.OnChange(function()
  wipe(grids)
end)
