-- Filming by hand: the player walks around in the replay with a camcorder, or rides along in a car. A take is kept as the
-- movements of the camera, so takes can be cut together afterwards and recorded in one go.

local operator = require('operator')
local heads = require('heads')

local cameraman = {}

local RATE = 120  -- as in operator.lua
local EYES, LOW = 1.62, 0.45
local WIDE, TELE, HELMET = math.rad(55), math.rad(6), math.rad(68)
local UP = vec3(0, 1, 0)
local K, B, X = ui.KeyIndex, ac.GamepadButton, ac.GamepadAxis

local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end
local function angles(v) return math.atan2(v.x, v.z), math.atan2(v.y, math.sqrt(v.x * v.x + v.z * v.z)) end
local function limit(v, a, b) return math.max(a, math.min(b, v)) end

-- Mouse, keyboard and gamepad ------------------------------------------------------------------------

local held = {}
--- True once when something starts being held.
local function pressed(name, down)
  local was = held[name]
  held[name] = down
  return down and was == false
end

local function stick(axis)
  local v = ac.getGamepadAxisValue(0, axis)
  return math.abs(v) > 0.15 and (v - (v > 0 and 0.15 or -0.15)) / 0.85 or 0
end

--- What the player wants, from all controls together. Gamepad: the first one.
function cameraman.input(wheel)
  local key, pad = ac.isKeyDown, function(b) return ac.isGamepadButtonPressed(0, b) end
  local function both(name, k, b) return pressed(name, key(k) or pad(b)) end
  return {
    right = (key(K.D) and 1 or 0) - (key(K.A) and 1 or 0) + stick(X.LeftThumbX),
    ahead = (key(K.W) and 1 or 0) - (key(K.S) and 1 or 0) + stick(X.LeftThumbY),
    run = key(K.Shift) or pad(B.LeftThumb),
    mouse = ac.accessMouseDelta(false, true, true),
    turn = stick(X.RightThumbX), tilt = stick(X.RightThumbY),
    zoom = ac.getGamepadAxisValue(0, X.RightTrigger) - ac.getGamepadAxisValue(0, X.LeftTrigger), wheel = wheel,
    record = pressed('record', key(K.LeftButton) or key(K.Space) or pad(B.A)),
    low = both('low', K.C, B.B), lock = both('lock', K.F, B.RightShoulder), ride = both('ride', K.E, B.X), again = both('again', K.R, B.Y),
    back = both('back', K.Left, B.DPadLeft), forward = both('forward', K.Right, B.DPadRight), done = both('done', K.Return, B.Start)
  }
end

--- Buttons that are held now don't count until they have been let go.
function cameraman.resetInput() held = {} end

-- The camera -----------------------------------------------------------------------------------------

--- ground(pos) gives the ground below or nil. seed is for the shaking hands.
function cameraman.new(pos, look, ground, seed)
  local yaw, pitch = angles(look)
  local me = setmetatable({ ground = ground, seed = seed, time = 0, yaw = yaw, pitch = pitch, wantYaw = yaw, wantPitch = pitch,
    fov = WIDE, wantFov = WIDE, blur = 0, zoomed = 0, height = EYES, step = 0, seat = nil }, { __index = cameraman })
  me.feet = ground(pos) or pos - UP * EYES
  me.floor = me.feet.y
  return me
end

--- The car being followed or nearest to the middle of the picture, to help with following it.
local function aimedAt(me, eye)
  local best, bestRank, bestOff
  local sim = ac.getSim()
  for i = 0, sim.carsCount - 1 do
    local car = ac.getCar(i)
    if car and car.isActive and not (me.seat and me.seat.car == i) then
      local v = car.position + UP * 0.6 - eye
      if v:length() < 250 then
        local yaw, pitch = angles(v)
        local off = math.sqrt(wrap(yaw - me.yaw) ^ 2 + (pitch - me.pitch) ^ 2)
        -- Stays with the same car unless another is clearly closer to the middle, as cars in a tandem are nearly in line
        local rank = me.lastTarget and me.lastTarget.index == i and off - me.fov * 0.25 or off
        if not bestRank or rank < bestRank then
          best, bestRank, bestOff = { index = i, yaw = yaw, pitch = pitch, distance = v:length() }, rank, off
        end
      end
    end
  end
  return best, bestOff
end

local function nearestCar(pos)
  local best, distance
  for i = 0, ac.getSim().carsCount - 1 do
    local car = ac.getCar(i)
    if car and car.isActive then
      local d = car.position:distance(pos)
      if not distance or d < distance then best, distance = i, d end
    end
  end
  return best
end

local function seatOffset(car, window)
  local eyes = car.driverEyesPosition
  if window then return vec3(eyes.x > 0 and -1.15 or 1.15, eyes.y + 0.08, eyes.z + 0.25) end
  return vec3(-eyes.x, eyes.y + 0.02, eyes.z - 0.12)
end

--- On foot, then the passenger seat, then leaning out of the window, then on the driver's helmet, then out of the car again.
function cameraman:ride()
  local car
  if not self.seat then
    local index = self.target and self.target.index or nearestCar(self.feet)
    if not index then return end
    car = ac.getCar(index)
    self.seat = { car = index, inside = true, offset = seatOffset(car, false) }
    self.wantYaw, self.wantPitch = angles(car.look)
    self.yaw, self.pitch, self.heading = self.wantYaw, self.wantPitch, self.wantYaw
    self.fov, self.wantFov = WIDE, WIDE
  elseif self.seat.inside and not self.seat.helmet then
    car = ac.getCar(self.seat.car)
    self.seat = { car = self.seat.car, inside = false, offset = seatOffset(car, true) }
  elseif not self.seat.helmet then
    self.seat = { car = self.seat.car, inside = true, helmet = true }
    self.wantYaw, self.wantPitch = heads.look(self.seat.car)
    self.yaw, self.pitch, self.fov, self.wantFov = self.wantYaw, self.wantPitch, HELMET, HELMET
    self.heading = nil
  else
    self:getOut()
  end
  self.lastTarget = nil
end

--- Stands next to the road where the car is now.
function cameraman:getOut()
  local car = ac.getCar(self.seat.car)
  local side = vec3(car.look.z, 0, -car.look.x)
  for _, away in ipairs({ 5, -5, 3.5, -3.5, 0 }) do  -- next to the road, if there is something to stand on
    local spot = self.ground(car.position + side * away)
    if spot and math.abs(spot.y - car.position.y) < 2 then self.feet = spot break end
    self.feet = car.position
  end
  self.floor, self.seat = self.feet.y, nil
  self.fov, self.wantFov = WIDE, WIDE
end

--- One picture later. follow: how much help there is with following a car, from 0 to 1.
function cameraman:update(input, dt, follow)
  self.time = self.time + dt
  local eye = self:eye()

  -- In the game's world, turning right makes the yaw smaller
  -- Aiming: the hands follow what the player asks for a moment later
  local target, off = aimedAt(self, eye)
  local help = 0
  if target and off < math.max(0.12, self.fov * 0.9) then help = follow * limit((math.max(0.12, self.fov * 0.9) - off) / 0.1, 0, 1) end
  local moveYaw, movePitch = 0, 0
  local helmet = self.seat and self.seat.helmet
  if helmet and follow > 0 ~= self.led then self.led, self.heading = follow > 0, nil end
  if self.seat then
    local heading, slope = angles(ac.getCar(self.seat.car).look)
    if helmet then
      help = 0  -- the head doesn't follow cars
      if follow > 0 then  -- the driver turns the head, and the player can still look elsewhere for a moment
        heading, slope = heads.look(self.seat.car)
        if input.mouse.x == 0 and input.mouse.y == 0 and input.turn == 0 and input.tilt == 0 then
          local back = 1 - math.exp(-dt * 1.5)
          self.wantYaw, self.wantPitch = self.wantYaw + wrap(heading - self.wantYaw) * back, self.wantPitch + (slope - self.wantPitch) * back
        end
      end
    end
    if self.heading then moveYaw, movePitch = wrap(heading - self.heading), slope - (self.slope or slope) end
    self.heading, self.slope = heading, slope
  else self.heading, self.slope = nil, nil end
  if target and self.lastTarget and self.lastTarget.index == target.index then
    local y, p = wrap(target.yaw - self.lastTarget.yaw), target.pitch - self.lastTarget.pitch
    if math.abs(y) < 0.3 then moveYaw, movePitch = moveYaw + (y - moveYaw) * help, movePitch + (p - movePitch) * help end
  end
  self.target, self.lastTarget = target, target
  self.locked = help > 0.5 or helmet and follow > 0
  local speed = self.fov / WIDE  -- slower when zoomed in
  self.wantYaw = self.wantYaw + moveYaw - input.mouse.x * 0.0022 * speed - input.turn * math.abs(input.turn) * 2.6 * speed * dt
  self.wantPitch = limit(self.wantPitch + movePitch - input.mouse.y * 0.0022 * speed + input.tilt * math.abs(input.tilt) * 1.8 * speed * dt, -1.35, 1.35)
  local k = 1 - math.exp(-dt * 11)
  self.yaw = self.yaw + moveYaw * 0.9 + (self.wantYaw - self.yaw - moveYaw * 0.9) * k
  self.pitch = self.pitch + movePitch * 0.9 + (self.wantPitch - self.pitch - movePitch * 0.9) * k

  -- Zooming: a slow motor, and the lens looks for focus after a longer zoom
  self.wantFov = limit(self.wantFov * math.exp(-input.wheel * 0.16 - input.zoom * 1.1 * dt), TELE, helmet and HELMET or WIDE)
  local left = math.log(self.wantFov / self.fov)
  local step = limit(left * 6, -1.1, 1.1) * dt
  self.fov = self.fov * math.exp(step)
  self.zoomed = self.zoomed + math.abs(step)
  if math.abs(left) < 0.02 then
    if self.zoomed > 0.35 then self.blur = 1 end
    self.zoomed = 0
  end
  self.blur = math.max(0, self.blur - dt / 0.5)

  -- Walking
  self.height = self.height + ((self.low and LOW or EYES) - self.height) * (1 - math.exp(-dt * 5))
  local ahead, right = vec3(math.sin(self.yaw), 0, math.cos(self.yaw)), vec3(-math.cos(self.yaw), 0, math.sin(self.yaw))
  local want = ahead * input.ahead + right * input.right
  local length = want:length()
  if length > 1 then want = want / length end
  if self.seat then want = vec3() end
  want = want * (input.run and 14 or self.low and 1.5 or 3)
  self.walk = (self.walk or vec3()) + (want - (self.walk or vec3())) * (1 - math.exp(-dt * 7))
  local pace = self.walk:length()
  if pace > 0.02 then
    local spot = self.ground(self.feet + self.walk * dt)
    if spot then self.feet = spot else self.walk = vec3() end
    self.step = self.step + math.min(pace, 4) * dt * 2.1
  end
  self.floor = self.floor + (self.feet.y - self.floor) * (1 - math.exp(-dt * 10))
  self.pace = math.min(1, pace / 3)
end

function cameraman:eye()
  if self.seat and self.seat.helmet then return (heads.camera(self.seat.car, self.yaw)) end
  if self.seat then return ac.getCar(self.seat.car).bodyTransform:transformPoint(self.seat.offset) end
  local n, t = operator.noise, self.time
  return vec3(self.feet.x, self.floor + self.height + math.abs(math.sin(self.step * math.pi)) * 0.035 * (self.pace or 0), self.feet.z)
    + vec3(n(self.seed + 5, t * 0.7), n(self.seed + 6, t * 0.8), n(self.seed + 7, t * 0.6)) * 0.03
end

function cameraman:up()
  if self.seat and self.seat.helmet then return select(2, heads.camera(self.seat.car, self.yaw)) end
  return UP
end

--- Where the camera is now, with the shaking of the hands: position, yaw, pitch, field of view (all in radians) and blur.
function cameraman:view()
  local n, t, s = operator.noise, self.time, math.rad(self.seat and self.seat.helmet and 0.6 or self.seat and 1.5 or 1 + (self.pace or 0))
  return self:eye(), self.yaw + s * (n(self.seed + 1, t * 0.9) * 0.45 + n(self.seed + 2, t * 5) * 0.12),
    self.pitch + s * (n(self.seed + 3, t * 0.8) * 0.4 + n(self.seed + 4, t * 5.5) * 0.12), self.fov, math.sin(self.blur * math.pi) * 0.8
end

function cameraman.direction(yaw, pitch)
  return vec3(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch))
end

--- How far it is zoomed in, from 0 to 1.
function cameraman:zoom() return limit(math.log(self.fov / WIDE) / math.log(TELE / WIDE), 0, 1) end

-- Takes ----------------------------------------------------------------------------------------------

--- Adds the view at replay time t to a list of samples. Returns false if the replay has jumped.
function cameraman:note(samples, t)
  local last = samples[#samples]
  if last and t <= last.t + 1e-4 then return t > last.t - 0.1 end
  if last and t > last.t + 1 then return false end
  local eye, yaw, pitch, fov, blur = self:view()
  samples[#samples + 1] = { t = t, eye = eye, yaw = yaw, pitch = pitch, fov = fov, blur = blur }
  return true
end

--- A take that can be played like the shots from shots.lua, or nil if it is too short.
function cameraman:take(samples)
  local first, last = samples[1], samples[#samples]
  if not first or last.t - first.t < 1 then return end
  local track = { from = first.t, eyes = {}, yaw = {}, pitch = {}, fov = {}, blur = {} }
  local at = 1
  for i = 0, math.floor((last.t - first.t) * RATE) do
    local t = first.t + i / RATE
    while at < #samples - 1 and samples[at + 1].t <= t do at = at + 1 end
    local a, b = samples[at], samples[at + 1]
    local k = limit((t - a.t) / (b.t - a.t), 0, 1)
    track.eyes[i + 1] = a.eye + (b.eye - a.eye) * k
    for _, f in ipairs({ 'yaw', 'pitch', 'fov', 'blur' }) do track[f][i + 1] = a[f] + (b[f] - a[f]) * k end
  end
  return { from = first.t, to = last.t, track = track, seed = self.seed, mount = self.seat }
end

local function random(seed) local s = math.sin(seed * 12.9898 + 4.1) * 43758.5453 return s - math.floor(s) end

--- Cuts takes together. Returns moments and shots as in shots.lua. Where takes were filmed at the same time of the replay,
--- it changes between them every few seconds.
function cameraman.cut(takes, seed)
  local sorted = {}
  for i, t in ipairs(takes) do sorted[i] = t end
  table.sort(sorted, function(a, b) return a.from < b.from end)
  local moments, list = {}, {}
  for _, t in ipairs(sorted) do
    local m = moments[#moments]
    if m and t.from <= m.to then m.to = math.max(m.to, t.to) else moments[#moments + 1] = { from = t.from, to = t.to, kind = 'take' } end
  end
  for index, m in ipairs(moments) do
    local now, current = m.from, nil
    while now < m.to - 0.001 do
      local choices, short = {}, nil
      for _, t in ipairs(takes) do
        if t ~= current and t.from <= now + 0.001 and t.to > now + 0.001 then
          if t.to > now + 1.2 then choices[#choices + 1] = t elseif not short or t.to > short.to then short = t end
        end
      end
      local pick = choices[math.floor(random(seed + #list * 7 + 1) * #choices) + 1]
      if not pick and current and current.to > now + 0.001 then pick = current end
      pick = pick or short
      local stop = math.min(pick.to, now + 2.4 + random(seed + #list * 11 + 2) * 2.2)
      if pick.to - stop < 1.2 then stop = pick.to end
      if m.to - stop < 1.2 and pick.to >= m.to then stop = m.to end
      if pick == current then
        list[#list].to = stop
      else
        list[#list + 1] = { moment = index, from = now, to = stop, type = 'take', take = pick, track = pick.track, seed = pick.seed, mount = pick.mount }
      end
      now, current = stop, pick
    end
  end
  return moments, list
end

return cameraman
