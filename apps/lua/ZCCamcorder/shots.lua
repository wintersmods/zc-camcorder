-- Splits moments into shots and finds a place for the camera in each.

local operator = require('operator')

local shots = {}

shots.names = { roadside = 'From the roadside', guardrail = 'Low by the guardrail', chase = 'From the chase car', passenger = 'Passenger seat' }
local ORDER = { 'roadside', 'chase', 'guardrail', 'passenger' }
local UP = vec3(0, 1, 0)

local function random(seed) local s = math.sin(seed * 12.9898 + 4.1) * 43758.5453 return s - math.floor(s) end

--- Cuts each moment into shots of about 2.5 to 5 seconds, with a different camera each time.
function shots.split(moments, seed)
  local list = {}
  local turn = math.floor(random(seed) * 2) * 2  -- starts with the roadside or the guardrail
  for m, moment in ipairs(moments) do
    local length = moment.to - moment.from
    local count = math.max(1, math.floor(length / 3.7 + 0.5))
    local cuts = { moment.from }
    for i = 1, count - 1 do
      cuts[i + 1] = moment.from + length * (i + (random(seed + m * 10 + i) - 0.5) * 0.35) / count
    end
    cuts[count + 1] = moment.to
    for i = 1, count do
      list[#list + 1] = { moment = m, from = cuts[i], to = cuts[i + 1], type = ORDER[turn % 4 + 1], seed = seed + #list * 17 + 1 }
      turn = turn + 1
    end
  end
  return list
end

--- Gives one shot a different camera, not the same as the shots around it if possible.
function shots.another(list, index)
  local shot = list[index]
  local at = 1
  for i, t in ipairs(ORDER) do if t == shot.asked or t == shot.type then at = i break end end
  local before, after = list[index - 1], list[index + 1]
  local pick
  for i = 1, 3 do
    local t = ORDER[(at + i - 1) % 4 + 1]
    pick = pick or t
    if not (before and before.type == t) and not (after and after.type == t) then pick = t break end
  end
  shot.type, shot.asked, shot.seed = pick, nil, shot.seed + 1000
  shot.track, shot.fov = nil, nil  -- so that it is filmed anew
end

-- Finding a place to stand ---------------------------------------------------------------------------

--- The ground below, from up to 3 m above to 6 m under pos.
function shots.ground(track, pos)
  local down = vec3(0, -1, 0)
  local from = pos + UP * 3
  local distance = physics.raycastTrack(from, down, 9)
  if distance < 0 then distance = track:raycast(render.createRay(from, down, 9)) end
  return distance >= 0 and from - UP * distance or nil
end

local function clear(track, from, to)
  local v = to - from
  local distance = v:length()
  if distance < 3 then return true end
  local hit = track:raycast(render.createRay(from, v / distance, distance - 2.5))
  return hit < 0 or hit > distance - 2.5
end

local function findPlace(world, shot, pause)
  local low = shot.type == 'guardrail'
  local path = world.paths[world.main]
  local length = shot.to - shot.from
  local best, bestScore = nil, 2.2
  local start = path:velocity(shot.from, 0.2)
  local finish = path:velocity(shot.to, 0.2)
  local bend = start.z * finish.x - start.x * finish.z  -- which way the road turns
  for try = 1, low and 18 or 26 do
    local r1, r2, r3 = random(shot.seed + try * 3), random(shot.seed + try * 5 + 1), random(shot.seed + try * 7 + 2)
    local t = shot.from + length * (0.45 + r1 * 0.4)  -- the car comes closer for most of the shot
    local way = path:velocity(t, 0.2)
    way = vec3(way.x, 0, way.z)
    if way:length() > 1 then
      way = way:normalize()
      local right = vec3(way.z, 0, -way.x)
      local outside = bend > 0 and -1 or 1
      local side = try % 4 == 0 and -outside or outside
      local away = low and 2.6 + r2 * 2.6 or 4.5 + r2 * 8
      local spot = path:pos(t) + right * side * away + way * (r3 - 0.5) * 4
      local stand = shots.ground(world.track, spot)
      if stand and math.abs(stand.y - path:pos(t).y) < (low and 1.2 or 3.5) then
        local eye = stand + UP * (low and 0.45 or 1.6)
        local seen, safe = 0, true
        for i = 0, 7 do
          if clear(world.track, eye, path:pos(shot.from + length * i / 7) + UP * 0.7) then seen = seen + 1 end
        end
        for _, p in pairs(world.paths) do
          if p:covers(shot.from, shot.to) then
            for i = 0, 40 do
              if p:pos(shot.from + length * i / 40):distance(stand) < (low and 2.3 or 3) then safe = false break end
            end
          end
        end
        local score = seen / 8 * 3 + (side == outside and 0.35 or 0) + r3 * 0.25
        if safe and score > bestScore then best, bestScore = eye, score end
      end
    end
    pause()
  end
  return best
end

-- Filming --------------------------------------------------------------------------------------------

local function fromPlace(world, shot, eye)
  local low = shot.type == 'guardrail'
  local path = world.paths[world.main]
  shot.fovMin, shot.fovMax, shot.fill, shot.shake, shot.quick = low and 28 or 7, low and 62 or 48, low and 0.5 or 0.42, 1, low and 7 or 5
  if world.aspect < 1 then shot.fill = shot.fill * 1.7 end
  shot.track = operator.film(shot, function(t)
    return eye + vec3(operator.noise(shot.seed + 5, t * 0.7), operator.noise(shot.seed + 6, t * 0.8), operator.noise(shot.seed + 7, t * 0.6)) * 0.03
  end, function(t) return path:pos(t) + UP * 0.6 end, world.aspect)
end

--- Another car that stays close behind for the whole shot, to film from.
local function follower(world, shot)
  local main = world.paths[world.main]
  local best, bestGap
  for index, p in pairs(world.paths) do
    if index ~= world.main and p:covers(shot.from - 1, shot.to) then
      local good, sum = true, 0
      for i = 0, 6 do
        local t = shot.from + (shot.to - shot.from) * i / 6
        local v = main:pos(t) - p:pos(t)
        local gap = v:length()
        sum = sum + gap
        if gap > 30 or gap < 3.5 or v:dot(p:look(t)) < 0 then good = false break end
      end
      if good and (not bestGap or sum < bestGap) then best, bestGap = index, sum end
    end
  end
  return best
end

local function fromChase(world, shot)
  local main = world.paths[world.main]
  shot.fovMin, shot.fovMax, shot.fill, shot.shake, shot.quick = 22, 55, world.aspect < 1 and 0.8 or 0.45, 1.5, 6
  local index = follower(world, shot)
  local eye
  if index then
    local eyes = ac.getCar(index).driverEyesPosition
    -- out of the passenger's window
    shot.mount = { car = index, offset = vec3(eyes.x > 0 and -1.15 or 1.15, eyes.y + 0.08, eyes.z + 0.25) }
    local p = world.paths[index]
    eye = function(t) return p:pos(t) + UP * eyes.y end
  else
    local side = random(shot.seed) > 0.5 and 0.9 or -0.9
    eye = function(t)
      local back = main:behind(t, 7)
      local way = main:velocity(back, 0.3)
      way = way:length() > 0.5 and way:normalize() or main:look(back)
      return main:smooth(back, 0.3) + vec3(way.z, 0, -way.x) * side + UP * (1.35 + operator.noise(shot.seed + 5, t * 2) * 0.03)
    end
  end
  shot.track = operator.film(shot, eye, function(t) return main:pos(t) + UP * 0.6 end, world.aspect)
end

local function fromPassenger(world, shot)
  shot.mount = { car = world.main, inside = true }
  shot.fov = world.aspect < 1 and 72 or 58
end

--- Finds the camera for a shot. Call from a coroutine: pause() is called now and then, as this can take a while.
--- world: track (scene), paths (by car index), main (car index), aspect
function shots.prepare(world, shot, pause)
  if shot.track or shot.fov then return end
  shot.mount, shot.fov = nil, nil
  if shot.type == 'roadside' or shot.type == 'guardrail' then
    local eye = findPlace(world, shot, pause)
    if eye then return fromPlace(world, shot, eye) end
    shot.asked, shot.type = shot.type, 'chase'  -- nowhere good to stand
  end
  if shot.type == 'passenger' then fromPassenger(world, shot) else fromChase(world, shot) end
end

--- Position, direction, up, field of view and blur for the camera now.
function shots.camera(shot, t)
  local car = shot.mount and ac.getCar(shot.mount.car)
  if shot.type == 'passenger' then
    local eyes = car.driverEyesPosition
    local offset = vec3(-eyes.x, eyes.y + 0.02, eyes.z - 0.12)
    -- Looks where the car is going, and over at the driver for a moment.
    local body = car.bodyTransform
    local velocity = car.velocity
    local ahead = body:transformVector(vec3(0, -0.06, 1)):normalize()
    local speed = velocity:length()
    if speed > 2 then ahead = (ahead + velocity / speed * 0.7 * math.min(1, (speed - 2) / 6)):normalize() end
    local driver = body:transformVector(eyes + vec3(0, -0.22, 0.3) - offset):normalize()
    local middle = shot.from + (shot.to - shot.from) * 0.5
    local glance = math.max(0, 1 - math.abs(t - middle) / 0.9)
    glance = glance * glance * (3 - 2 * glance) * 0.75
    local n = operator.noise
    local shake = vec3(n(shot.seed, t * 1.1), n(shot.seed + 1, t * 1.3), n(shot.seed + 2, t * 1.2)) * 0.02
      + vec3(n(shot.seed + 3, t * 6), n(shot.seed + 4, t * 7), n(shot.seed + 5, t * 6)) * 0.004
    return body:transformPoint(offset), (ahead * (1 - glance) + driver * glance + shake):normalize(), car.up, shot.fov, 0
  end
  local pos, look, fov, blur = operator.at(shot.track, t)
  if shot.mount then pos = car.bodyTransform:transformPoint(shot.mount.offset) end
  local tilt = math.rad(operator.noise(shot.seed + 8, t * 0.5) * 1.2)
  local side = vec3(look.z, 0, -look.x)
  return pos, look, (UP + side * math.sin(tilt)):normalize(), fov, blur
end

return shots
