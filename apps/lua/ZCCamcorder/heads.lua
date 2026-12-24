-- Where drivers look. In a drift they look where the car is going, on the grip further along the line. Used for the helmet
-- cam, and to turn the heads of the driver models for all the other cameras.

local heads = {}

local FAR = 80  -- metres from the camera within which driver models turn their heads
local MOST = 6  -- driver models at the same time
local states = {}
local enabled = true  -- false after an error with the driver models, so that the clip still gets made

local function limit(v, a, b) return math.max(a, math.min(b, v)) end
local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end
local function heading(v) return math.atan2(v.x, v.z) end
local function slope(v) return math.atan2(v.y, math.sqrt(v.x * v.x + v.z * v.z)) end
local function direction(yaw, pitch) return vec3(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)) end
local function flat(v) return vec3(v.x, 0, v.z) end

-- What is ahead ----------------------------------------------------------------------------------------

--- Where the car will be this many seconds from now. From the scan if there is one, else from the racing line that comes
--- with the track, else by going on turning like now.
local function ahead(state, car, seconds, path, t, drifting)
  if path and path:covers(t, t + seconds) then return path:pos(t + seconds) end
  local speed = state.velocity:length()
  local sim = ac.getSim()
  if drifting < 0.5 and ac.hasTrackSpline() and sim.trackLengthM > 100 then
    local at = ac.worldCoordinateToTrackProgress(car.position)
    if at >= 0 then
      local step = 1 / sim.trackLengthM
      local here, next = ac.trackProgressToWorldCoordinate(at), ac.trackProgressToWorldCoordinate((at + step * 5) % 1)
      local way = flat(next - here)
      if flat(here - car.position):length() < 14 and way:length() > 0.5 and way:normalize():dot(state.velocity) > speed * 0.7 then
        return ac.trackProgressToWorldCoordinate((at + step * speed * seconds) % 1)
      end
    end
  end
  local yaw = heading(state.velocity) + limit(state.turning * seconds / 2, -0.9, 0.9)
  return car.position + vec3(math.sin(yaw), slope(state.velocity), math.cos(yaw)) * (speed * seconds)
end

--- How far to turn the head from straight ahead: yaw and pitch.
local function wanted(state, car, path, t)
  local speed = state.velocity:length()
  if speed < 2 then return 0, 0, 0 end
  local look = heading(car.look)
  local angle = math.abs(wrap(heading(state.velocity) - look))
  if angle > math.rad(100) then return 0, 0, 0 end  -- in reverse or spinning
  local drifting = limit((math.deg(angle) - 8) / 14, 0, 1)
  local seconds = math.max(1.7 - drifting * 0.95, 8 / speed)
  local to = ahead(state, car, seconds, path, t, drifting) - car.position
  if flat(to):length() < 3 then return 0, 0, drifting end
  local awake = limit((speed - 2) / 5, 0, 1)
  return limit(wrap(heading(to) - look), -1.25, 1.25) * awake, limit(slope(to) - slope(car.look), -0.3, 0.3) * awake, drifting
end

-- The movement of the head -----------------------------------------------------------------------------

local function newState(car)
  return { yaw = 0, pitch = 0, yawRate = 0, pitchRate = 0, velocity = car.velocity:clone(), push = vec3(), turning = 0,
    pos = car.position:clone() }
end

local function updateState(index, car, dt, path, t)
  local state = states[index]
  if not state or state.pos:distance(car.position) > 15 then  -- the replay has jumped
    local neck = state and state.neck
    state = newState(car)
    state.neck = neck
    states[index] = state
    state.yaw, state.pitch = wanted(state, car, path, t)
  end
  state.pos = car.position:clone()
  if dt <= 0 then return state end

  local before = state.velocity
  state.velocity = before + (car.velocity - before) * (1 - math.exp(-dt / 0.08))
  local soft = 1 - math.exp(-dt / 0.2)
  if state.velocity:length() > 3 and before:length() > 3 then
    local turning = limit(wrap(heading(state.velocity) - heading(before)) / dt, -1.5, 1.5)
    state.turning = state.turning + (turning - state.turning) * soft
  else
    state.turning = 0
  end
  local force = (state.velocity - before) / dt
  if force:length() > 20 then force = force * (20 / force:length()) end
  state.push = state.push + (force - state.push) * soft

  -- Heads turn quickly, but not at once
  local yaw, pitch, drifting = wanted(state, car, path, t)
  state.drifting = drifting
  local w = 7
  local left = math.min(dt, 0.1)
  while left > 0 do
    local step = math.min(left, 0.01)
    state.yawRate = limit(state.yawRate + (w * w * (yaw - state.yaw) - 2 * w * state.yawRate) * step, -4.5, 4.5)
    state.pitchRate = state.pitchRate + (w * w * (pitch - state.pitch) - 2 * w * state.pitchRate) * step
    state.yaw, state.pitch = state.yaw + state.yawRate * step, state.pitch + state.pitchRate * step
    left = left - step
  end
  return state
end

-- The driver models ------------------------------------------------------------------------------------

--- Turns v like a turns to b. Works the same in left and right handed worlds.
local function turnLike(v, a, b)
  local axis = vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
  local s = axis:length()
  if s < 1e-5 then return v end
  axis = axis / s
  local c = a:dot(b)
  return v * c + vec3(axis.y * v.z - axis.z * v.y, axis.z * v.x - axis.x * v.z, axis.x * v.y - axis.y * v.x) * s + axis * (axis:dot(v) * (1 - c))
end

--- The car leans, the head only part of the way, and it leans with the forces.
local function upright(car, push) return (car.up * 0.6 + vec3(0, 0.4, 0) - push * 0.005):normalize() end

--- How far v goes along each axis of a pose.
local function along(v, pose) return vec3(v:dot(pose.side), v:dot(pose.up), v:dot(pose.look)) end

local function turnModel(index, car, state, dt)
  if state.neck == nil then
    local node = ac.findNodes('carRoot:' .. index):findNodes('DRIVER:RIG_Nek')
    state.neck = node:size() > 0 and { transform = node:getTransformationRaw(), parent = node:getParent() } or false
  end
  local neck = state.neck
  if not neck then return end
  ac.updateDriverModel(index)
  local now = neck.transform
  -- If the game has not posed the neck since the last time, start from what it was
  if not neck.written or neck.written:distance(now.look) > 1e-4 then
    neck.base = { look = now.look:clone(), up = now.up:clone(), side = now.side:clone(), position = now.position:clone() }
  end
  -- The game moves the neck with the forces, in steps. This follows it smoothly.
  local rest, soft = neck.rest, 1 - math.exp(-dt / 0.12)
  if not rest then
    rest = { look = neck.base.look:clone(), up = neck.base.up:clone(), side = neck.base.side:clone(), position = neck.base.position:clone() }
    neck.rest = rest
  end
  for key, v in pairs(neck.base) do
    rest[key] = rest[key] + (v - rest[key]) * soft
    if key ~= 'position' then rest[key] = rest[key]:normalize() end
  end
  local toParent = neck.parent:getWorldTransformationRaw():inverse()
  local function inside(v) return toParent:transformVector(v):normalize() end
  local from, top = inside(car.look), inside(car.up)
  -- What is ahead and up for this neck when nothing moves it. It changes too slowly to see: a camera on the helmet can't turn on its own
  local slow = 1 - math.exp(-dt / 4)
  local a, b = along(from, rest), along(top, rest)
  neck.ahead, neck.top = neck.ahead and neck.ahead + (a - neck.ahead) * slow or a, neck.top and neck.top + (b - neck.top) * slow or b
  -- The neck does most of it, the rest is left to the eyes
  local to = inside(direction(heading(car.look) + state.yaw * 0.85, slope(car.look) + state.pitch * 0.7))
  local leaning = inside(upright(car, state.push))
  for _, key in ipairs({ 'look', 'up', 'side' }) do now[key] = turnLike(turnLike(rest[key], from, to), top, leaning) end
  now.position = rest.position
  neck.written = now.look:clone()
end

--- Call once per game frame, before anything asks for a head. eye: where the camera is, or nil. main: a car that is always
--- included. paths (from the scan, or nil) are used at replay time t. models: whether driver models turn their heads.
function heads.update(dt, eye, main, paths, t, models)
  local near = {}
  for i = 0, ac.getSim().carsCount - 1 do
    local car = ac.getCar(i)
    if car and car.isActive then
      local distance = i == main and 0 or eye and car.position:distance(eye) or 1e9
      if distance < FAR then near[#near + 1] = { index = i, car = car, distance = distance } end
    end
  end
  table.sort(near, function(a, b) return a.distance < b.distance end)
  if models and enabled then ac.disableNeckFXDriverModelMovement(true) end
  for n = 1, math.min(#near, MOST) do
    local i, car = near[n].index, near[n].car
    local state = updateState(i, car, dt, paths and paths[i], t)
    if models and enabled then
      local ok, problem = pcall(turnModel, i, car, state, dt)
      if not ok then
        enabled = false
        ac.log('Turning the heads of the drivers does not work here: ' .. tostring(problem))
      end
    end
  end
end

--- Puts the driver models back.
function heads.release()
  for _, state in pairs(states) do
    local neck = state.neck
    if neck and neck.base and neck.written and neck.written:distance(neck.transform.look) < 1e-4 then
      neck.transform.look, neck.transform.up, neck.transform.side = neck.base.look, neck.base.up, neck.base.side
      neck.transform.position = neck.base.position
    end
  end
  states = {}
  ac.disableNeckFXDriverModelMovement(false)
end

-- The helmet cam ---------------------------------------------------------------------------------------

--- Which way the driver looks now, in the world: yaw and pitch.
function heads.look(index)
  local car, state = ac.getCar(index), states[index]
  return heading(car.look) + (state and state.yaw or 0), slope(car.look) + (state and state.pitch or 0)
end

--- 1 or -1: which way along the car's x axis the passenger is. The camera is on that side of the helmet.
local function inner(car) return car.driverEyesPosition.x > 0 and -1 or 1 end

--- Where a camera on the helmet is when the head points this way, and which way is up for it.
function heads.camera(index, yaw)
  local car, state = ac.getCar(index), states[index]
  local push = state and state.push or vec3()
  local eyes = car.driverEyesPosition
  local neck = car.bodyTransform:transformPoint(vec3(eyes.x, eyes.y - 0.13, eyes.z - 0.12))
  return neck + car.up * 0.19 + direction(yaw, slope(car.look)) * 0.055 + vec3(math.cos(yaw), 0, -math.sin(yaw)) * (0.19 * inner(car))
    - push * 0.0018, upright(car, push)
end

--- The camera on the helmet of the driver model, so that the edge of the helmet is in the picture: position, look and up. It is
--- fixed to the neck bone and gets everything from it, so it makes every movement of the head.
--- nil if the model does not turn its head, then the head has to stay hidden.
function heads.mounted(index)
  local car, state = ac.getCar(index), states[index]
  local neck = enabled and state and state.neck
  if not neck or not neck.written then return end
  local world, now = neck.parent:getWorldTransformationRaw(), neck.transform
  local pos = world:transformPoint(now.position)
  local eyes = car.driverEyesPosition
  if pos:distance(car.bodyTransform:transformPoint(vec3(eyes.x, eyes.y - 0.13, eyes.z - 0.12))) > 0.4 then return end
  local side, up, look = world:transformVector(now.side):normalize(), world:transformVector(now.up):normalize(), world:transformVector(now.look):normalize()
  local function out(v) return (side * v.x + up * v.y + look * v.z):normalize() end
  local way = side:dot(car.bodyTransform:transformVector(vec3(inner(car), 0, 0))) < 0 and -1 or 1
  -- All driver models have the same skeleton. Their helmets are up to 0.131 m wide on each side, and this is next to the temple, on a
  -- short mount.
  return pos + side * (0.19 * way) + up * 0.194 - look * 0.008, out(neck.ahead), out(neck.top)
end

return heads
