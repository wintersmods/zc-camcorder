-- Splits moments into shots and finds a place for the camera in each.

local operator = require('operator')
local heads = require('heads')

local shots = {}

shots.names = { roadside = 'From the roadside', guardrail = 'Low by the guardrail', chase = 'From the chase car', passenger = 'Passenger seat', helmet = 'Helmet cam', carcam = 'Camera in the car', dashcam = 'Dash cam' }
local ORDER = { 'roadside', 'chase', 'guardrail', 'helmet', 'passenger' }
local INSIDE = { 'helmet', 'carcam', 'passenger' }
local UP = vec3(0, 1, 0)

local function random(seed) local s = math.sin(seed * 12.9898 + 4.1) * 43758.5453 return s - math.floor(s) end

--- Cuts each moment into shots of about 2.5 to 5 seconds, with a different camera each time.
--- cameras: 'mixed', 'helmet' or 'dashcam' (each moment is one shot from there) or 'incar' (helmet and cameras fixed in the car).
function shots.split(moments, seed, cameras)
  local only = (cameras == 'helmet' or cameras == 'dashcam') and cameras
  local inside = cameras == 'incar'
  local list = { inside = inside, fixed = cameras == 'dashcam' }  -- a dash cam has no other angle
  local turn = math.floor(random(seed) * 2) * 2  -- starts with the roadside or the guardrail
  for m, moment in ipairs(moments) do
    local length = moment.to - moment.from
    local count = only and 1 or math.max(1, math.floor(length / 3.7 + 0.5))
    local cuts = { moment.from }
    for i = 1, count - 1 do
      cuts[i + 1] = moment.from + length * (i + (random(seed + m * 10 + i) - 0.5) * 0.35) / count
    end
    cuts[count + 1] = moment.to
    for i = 1, count do
      list[#list + 1] = { moment = m, from = cuts[i], to = cuts[i + 1], type = only or inside and INSIDE[#list % 2 + 1] or ORDER[turn % #ORDER + 1], seed = seed + #list * 17 + 1 }
      turn = turn + 1
    end
  end
  return list
end

--- Gives one shot a different camera, not the same as the shots around it if possible.
function shots.another(list, index)
  local shot = list[index]
  local order = list.inside and INSIDE or ORDER
  local at = 1
  for i, t in ipairs(order) do if t == shot.asked or t == shot.type then at = i break end end
  local before, after = list[index - 1], list[index + 1]
  local pick
  for i = 1, #order - 1 do
    local t = order[(at + i - 1) % #order + 1]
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

--- One long shot of a type that doesn't need a scan: 'helmet' or 'dashcam'.
function shots.long(type, world, seed)
  local shot = { type = type, seed = seed }
  shots.prepare(world, shot)
  return shot
end

--- The lens of the helmet cam look makes the middle of the picture bigger, so the game has to show more.
local function throughLens(world, fov)
  return world.lens and math.min(98, math.deg(2 * math.atan(math.tan(math.rad(fov / 2)) * 1.4))) or fov
end

local function fromHelmet(world, shot)
  shot.mount = { car = world.main, inside = true, helmet = true }
  shot.fov = throughLens(world, world.aspect < 1 and 84 or 68)
end

--- Cameras that are screwed to the car. x is towards the middle of the car, all from the driver's eyes, in metres.
local MOUNTS = {
  { at = vec3(0.34, -0.06, 0.62), to = vec3(0, -0.06, 0), fov = 58 },  -- on the dashboard, facing the driver
  { at = vec3(0.36, 0.06, -0.55), to = vec3(0.16, -0.12, 1), fov = 62 },  -- behind the seats, over the driver's shoulder
  { at = vec3(0.98, 0.0, 0.3), to = vec3(0, -0.18, 0.12), fov = 54 }  -- at the passenger's window, across to the driver
}

local function fromCar(world, shot)
  local car = ac.getCar(world.main)
  local eyes, body = car.driverEyesPosition, car.bodyTransform
  local side = eyes.x > 0 and -1 or 1
  local function place(v) return vec3(eyes.x + v.x * side, eyes.y + v.y, eyes.z + v.z) end
  local best
  for i = 0, #MOUNTS - 1 do  -- the next one if something in the car is in the way
    local m = MOUNTS[(shot.seed + i) % #MOUNTS + 1]
    local spot = place(m.at)
    local from, way = body:transformPoint(eyes), body:transformVector(spot - eyes)
    local distance = way:length()
    local hit = ac.findNodes('carRoot:' .. world.main):raycast(render.createRay(from, way / distance, distance + 0.08))
    local free = hit < 0 and distance or math.min(distance, hit - 0.08)
    if not best or free / distance > best.share + 0.15 then
      best = { share = free / distance, spot = eyes + (spot - eyes) * math.max(0.4, free / distance), to = place(m.to), fov = m.fov }
    end
    if free / distance > 0.85 then break end
  end
  shot.mount = { car = world.main, inside = true, offset = best.spot, look = (best.to - best.spot):normalize() }
  shot.fov = throughLens(world, world.aspect < 1 and best.fov + 14 or best.fov)
end

--- Stuck to the inside of the windscreen, next to the mirror.
local function fromWindscreen(world, shot)
  local car = ac.getCar(world.main)
  local eyes, body = car.driverEyesPosition, car.bodyTransform
  local model = ac.findNodes('carRoot:' .. world.main)
  local x = eyes.x > 0 and -0.1 or 0.1
  local z, y = 0.55, eyes.y + 0.06  -- if there is no windscreen
  local below
  for i = 0, 4 do  -- from low to high, until the mirror or the roof is in the way
    local height = eyes.y - 0.06 + i * 0.05
    local distance = model:raycast(render.createRay(body:transformPoint(vec3(x, height, eyes.z)), body:transformVector(vec3(0, 0, 1)), 1.6), nil, nil, nil, nil, -1)
    if distance < 0.25 or below and distance < below - 0.22 then break end
    below, y, z = distance, height, math.min(distance - 0.07, 1.1)
  end
  shot.mount = { car = world.main, inside = true, offset = vec3(x, y, eyes.z + z), look = vec3(0, -0.07, 1):normalize() }
  shot.fov = world.aspect < 1 and 92 or 72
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
  if shot.type == 'helmet' then fromHelmet(world, shot) elseif shot.type == 'carcam' then fromCar(world, shot) elseif shot.type == 'dashcam' then fromWindscreen(world, shot) elseif shot.type == 'passenger' then fromPassenger(world, shot) else fromChase(world, shot) end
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
  if shot.type == 'carcam' or shot.type == 'dashcam' then  -- fixed, it only shakes with the car
    local n, speed = operator.noise, math.min(1, car.velocity:length() / 40)
    local shake = vec3(n(shot.seed, t * 13), n(shot.seed + 1, t * 15), n(shot.seed + 2, t * 14)) * 0.003 * speed
    return car.bodyTransform:transformPoint(shot.mount.offset), (car.bodyTransform:transformVector(shot.mount.look) + shake):normalize(), car.up, shot.fov, 0
  end
  if shot.type == 'helmet' then
    local n, speed = operator.noise, math.min(1, car.velocity:length() / 40)
    local yaw, pitch = heads.look(shot.mount.car)
    local pos, look, up = heads.mounted(shot.mount.car)
    if pos then
      local buzz = vec3(n(shot.seed + 1, t * 11), n(shot.seed + 3, t * 12), n(shot.seed + 4, t * 10)) * 0.003 * speed
      return pos, (look + buzz):normalize(), up, shot.fov, 0
    end
    pos, up = heads.camera(shot.mount.car, yaw)
    yaw = yaw + n(shot.seed, t * 1.7) * 0.004 + n(shot.seed + 1, t * 11) * 0.005 * speed
    pitch = pitch - 0.03 + n(shot.seed + 2, t * 1.9) * 0.004 + n(shot.seed + 3, t * 12) * 0.006 * speed
    return pos, vec3(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)), up, shot.fov, 0
  end
  local pos, look, fov, blur = operator.at(shot.track, t)
  if shot.mount and shot.mount.helmet then
    local eye, up = heads.camera(shot.mount.car, math.atan2(look.x, look.z))
    return eye, look, up, fov, blur
  end
  if shot.mount then pos = car.bodyTransform:transformPoint(shot.mount.offset) end
  local tilt = math.rad(operator.noise(shot.seed + 8, t * 0.5) * 1.2)
  local side = vec3(look.z, 0, -look.x)
  return pos, look, (UP + side * math.sin(tilt)):normalize(), fov, blur
end

return shots
