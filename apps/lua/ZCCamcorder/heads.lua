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

--- The car leans, the head only part of the way, and it leans with the forces.
local function upright(car, push) return (car.up * 0.6 + vec3(0, 0.4, 0) - push * 0.005):normalize() end

--- 1 or -1: which way along the car's x axis the passenger is. The camera is on that side of the helmet.
local function inner(car) return car.driverEyesPosition.x > 0 and -1 or 1 end

--- Where the body of the car is, to get from the world into the car and back.
local function bodyOf(car)
  local b = car.bodyTransform
  return { pos = b:transformPoint(vec3()), x = b:transformVector(vec3(1, 0, 0)):normalize(), y = b:transformVector(vec3(0, 1, 0)):normalize(),
    z = b:transformVector(vec3(0, 0, 1)):normalize() }
end
local function into(body, v) return vec3(v:dot(body.x), v:dot(body.y), v:dot(body.z)) end
local function outOf(body, v) return body.x * v.x + body.y * v.y + body.z * v.z end

-- The axes of the neck bone when the head looks straight ahead: x to the side, y up, z ahead. All driver models have the same skeleton.
local BONE = { side = vec3(0.99992, 0.00009, 0.01243), up = vec3(-0.00315, 0.9692, 0.24624), look = vec3(-0.01203, -0.24626, 0.96913) }

local count = 0  -- updates so far

local function turnModel(index, car, state)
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
    neck.base = { look = now.look:clone(), up = now.up:clone(), side = now.side:clone() }
  end

  -- The neck does most of it, the rest is left to the eyes. The game turns the neck a little too, so this sets all of it.
  local body = bodyOf(car)
  local z = direction(heading(car.look) + state.yaw * 0.85, slope(car.look) + state.pitch * 0.7)
  local y = upright(car, state.push)
  y = (y - z * y:dot(z)):normalize()
  local x = vec3(y.y * z.z - y.z * z.y, y.z * z.x - y.x * z.z, y.x * z.y - y.y * z.x)
  if x:dot(body.x) < 0 then x = x * -1 end

  -- The game gives the place of nodes in the world as it was in the last frame. So go from there into the car as it was then, and out of
  -- the car as it is now. Without this the camera is behind the head, by more the faster the car goes.
  local world, before = neck.parent:getWorldTransformationRaw(), neck.count == count - 1 and neck.body or body
  local toParent = world:inverse()
  for key, v in pairs(BONE) do
    now[key] = toParent:transformVector(outOf(before, into(body, x * v.x + y * v.y + z * v.z))):normalize()
  end
  neck.pos = body.pos + outOf(body, into(before, world:transformPoint(now.position) - before.pos))
  neck.x, neck.y, neck.z, neck.body, neck.count = x, y, z, body, count
  neck.written = now.look:clone()
end

--- Call once per game frame, before anything asks for a head. eye: where the camera is, or nil. main: a car that is always
--- included. paths (from the scan, or nil) are used at replay time t. models: whether driver models turn their heads.
function heads.update(dt, eye, main, paths, t, models)
  count = count + 1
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
      local ok, problem = pcall(turnModel, i, car, state)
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

--- Where a camera on the helmet is when the head points this way, and which way is up for it.
function heads.camera(index, yaw)
  local car, state = ac.getCar(index), states[index]
  local push = state and state.push or vec3()
  local eyes = car.driverEyesPosition
  local neck = car.bodyTransform:transformPoint(vec3(eyes.x, eyes.y - 0.13, eyes.z - 0.12))
  return neck + car.up * 0.19 + vec3(math.cos(yaw), 0, -math.sin(yaw)) * (0.31 * inner(car))
    - push * 0.0018, upright(car, push)
end

--- The camera on the helmet of the driver model, so that the edge of the helmet is in the picture: position, look and up. It goes
--- by the neck bone, so it makes every movement of the head. nil if the model does not turn its head.
function heads.mounted(index)
  local car, state = ac.getCar(index), states[index]
  local neck = enabled and state and state.neck
  if not neck or neck.count ~= count then return end
  local eyes = car.driverEyesPosition
  if neck.pos:distance(car.bodyTransform:transformPoint(vec3(eyes.x, eyes.y - 0.13, eyes.z - 0.12))) > 0.4 then return end
  -- Next to the temple, on a short arm. The game draws nothing within 10 cm of the camera. From here no part of a helmet that is in the
  -- picture is that close (they are up to 0.131 m wide on each side), so it can't be cut open.
  return neck.pos + neck.x * (0.31 * inner(car)) + neck.y * 0.19 - neck.z * 0.02, neck.z, neck.y
end

return heads
