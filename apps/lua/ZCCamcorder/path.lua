-- Where a car was at any time, from the samples of a scan.

local path = {}
path.__index = path

--- samples: from scan.lua, in order. frameTime: seconds per replay frame.
function path.new(samples, car, frameTime)
  local list = {}
  for _, s in ipairs(samples) do
    local c = s.cars[car]
    if c then list[#list + 1] = { t = s.frame * frameTime, pos = c.pos, look = c.look, up = c.up } end
  end
  return setmetatable({ list = list, last = 1 }, path)
end

function path:covers(from, to)
  return #self.list > 2 and self.list[1].t <= from + 0.1 and self.list[#self.list].t >= to - 0.1
end

local function find(self, t)
  local list, i = self.list, self.last
  while i > 1 and list[i].t > t do i = i - 1 end
  while i < #list - 1 and list[i + 1].t <= t do i = i + 1 end
  self.last = i
  local a, b = list[i], list[i + 1]
  return a, b, math.max(0, math.min(1, (t - a.t) / (b.t - a.t)))
end

function path:pos(t)
  local a, b, k = find(self, t)
  return a.pos + (b.pos - a.pos) * k
end

function path:look(t)
  local a, b, k = find(self, t)
  return (a.look + (b.look - a.look) * k):normalize()
end

function path:velocity(t, span)
  span = span or 0.1
  return (self:pos(t + span) - self:pos(t - span)) / (span * 2)
end

--- Without the small bumps, for a camera that follows.
function path:smooth(t, span)
  local sum = vec3()
  for i = -3, 3 do sum = sum + self:pos(t + span * i / 3) end
  return sum / 7
end

--- The time at which the car was this many metres back along its way.
function path:behind(t, metres)
  local back, step, last = 0, 0.05, self:pos(t)
  while back < 4 do
    back = back + step
    local p = self:pos(t - back)
    metres = metres - p:distance(last)
    if metres <= 0 then break end
    last = p
  end
  return t - back
end

return path
