-- Picks the best parts of a replay.

local moments = {}

local function clamp01(x) return math.max(0, math.min(1, x)) end
local function flat(v) return vec3(v.x, 0, v.z) end

--- How much is going on in each sample. Returns a list of scores, with false where the car was moved to
--- another place (back to the pits, for example), and what stood out.
function moments.score(samples, main, frameTime)
  local scores, kinds = {}, {}
  local lastDir
  for i, s in ipairs(samples) do
    local a, b = samples[math.max(1, i - 1)], samples[math.min(#samples, i + 1)]
    local dt = (b.frame - a.frame) * frameTime
    local ca, c, cb = a.cars[main], s.cars[main], b.cars[main]
    scores[i], kinds[i] = false, 'driving'
    if ca and c and cb and dt > 0 then
      local moved = flat(cb.pos - ca.pos)
      local speed = moved:length() / dt
      if speed < 110 then
        local score = clamp01(speed / 45) * 0.25
        if speed > 6 then
          local dir = moved / (speed * dt)
          local look = flat(c.look):normalize()
          local angle = math.deg(math.acos(math.max(-1, math.min(1, dir:dot(look)))))
          if angle > 90 then angle = 0 end  -- driving backwards
          local drift = clamp01((angle - 8) / 35) * clamp01(speed / 14)
          local corner = 0
          if lastDir then
            local turn = math.acos(math.max(-1, math.min(1, dir:dot(lastDir)))) / (dt / 2)
            corner = clamp01(turn * speed / 9.81)
          end
          lastDir = dir
          local tandem, near = 0, 0
          for index, other in pairs(s.cars) do
            local oa, ob = a.cars[index], b.cars[index]
            if index ~= main and oa and ob then
              local theirs = flat(ob.pos - oa.pos) / dt
              local gap = other.pos:distance(c.pos)
              local together = clamp01(1 - (theirs - moved / dt):length() / 12)
              tandem = math.max(tandem, clamp01((22 - gap) / 16) * together * clamp01(theirs:length() / 10))
              near = math.max(near, clamp01((6 - gap) / 3) * (1 - together))
            end
          end
          score = score + drift + corner * 0.35 + tandem * (0.4 + drift * 0.6) + near * 0.6
          local best = 0.3
          for kind, value in pairs({ drift = drift, tandem = tandem, corner = corner * 0.6, ['near miss'] = near }) do
            if value > best then best, kinds[i] = value, kind end
          end
        else
          lastDir = nil
        end
        scores[i] = score
      else
        lastDir = nil
      end
    end
  end
  return scores, kinds
end

--- Chooses windows that together last about this many seconds, in the order they happened.
function moments.pick(samples, scores, kinds, frameTime, seconds)
  local dt = (samples[2].frame - samples[1].frame) * frameTime
  local total = (#samples - 1) * dt
  local count = math.max(1, math.floor(seconds / 8 + 0.5))
  local length = seconds / count
  if total < seconds + 4 then  -- a short replay: use what there is
    count = math.max(1, math.floor((total - 4) / 5))
    length = math.min(seconds / count, (total - 4) / count)
  end
  if length < 2 then return {} end
  local n = math.max(1, math.floor(length / dt + 0.5))
  local lead = math.ceil(2 / dt)  -- played before each moment, so that smoke has built up

  local sums = { [0] = 0 }
  local broken = { [0] = 0 }
  for i = 1, #samples do
    sums[i] = sums[i - 1] + (scores[i] or 0)
    broken[i] = broken[i - 1] + (scores[i] and 0 or 1)
  end
  local taken, chosen = {}, {}
  for _ = 1, count do
    local best, at = -1, nil
    for i = 1 + lead, #samples - n - 1 do
      if broken[i + n] - broken[i - lead - 1] == 0 then
        local free = true
        for _, t in ipairs(taken) do if i < t + n + 1 and t < i + n + 1 then free = false break end end
        local score = (sums[i + n] - sums[i - 1]) / (n + 1)
        if free and score > best then best, at = score, i end
      end
    end
    if not at then break end
    taken[#taken + 1] = at
    local kind, votes = 'driving', {}
    for i = at, at + n do votes[kinds[i]] = (votes[kinds[i]] or 0) + 1 end
    votes.driving = (votes.driving or 0) * 0.3
    for k, v in pairs(votes) do if v > (votes[kind] or 0) then kind = k end end
    local from = samples[at].frame * frameTime
    chosen[#chosen + 1] = { from = from, to = from + length, score = best, kind = kind }
  end
  table.sort(chosen, function(a, b) return a.from < b.from end)
  return chosen
end

return moments
