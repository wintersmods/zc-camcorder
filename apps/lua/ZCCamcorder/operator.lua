-- The person holding the camera: aims a bit late, zooms in steps with a slow motor, and never holds quite still.
-- Everything is worked out before the shot plays, so that a shot always looks the same.

local operator = {}

local RATE = 120  -- steps per second

local function noise(seed, x)  -- smooth, between -1 and 1
  local function at(i) local s = math.sin(i * 127.1 + seed * 311.7) * 43758.5453 return (s - math.floor(s)) * 2 - 1 end
  local i = math.floor(x)
  local f = x - i
  f = f * f * (3 - 2 * f)
  return at(i) * (1 - f) + at(i + 1) * f
end
operator.noise = noise

local function angles(v)
  return math.atan2(v.x, v.z), math.atan2(v.y, math.sqrt(v.x * v.x + v.z * v.z))
end

--- shot: from, to, seed, fovMin, fovMax, fill (part of the picture's width for the car), shake, quick (how fast the hands are)
--- eye(t) and target(t) give positions. aspect is the shape of the video.
function operator.film(shot, eye, target, aspect)
  local from, to = shot.from - 1, shot.to + 0.3
  local track = { from = from, eyes = {}, yaw = {}, pitch = {}, fov = {}, blur = {} }
  local yaw, pitch, yawRate, pitchRate, lastYaw, lastPitch
  local fov, zooming, blur = nil, false, 0
  local dt = 1 / RATE
  for i = 0, math.ceil((to - from) * RATE) do
    local t = from + i * dt
    local e = eye(t)
    local v = target(t) - e
    local distance = math.max(1, v:length())
    local ty, tp = angles(v)
    if not yaw then
      yaw = ty + noise(shot.seed, 0.5) * 0.06
      pitch, yawRate, pitchRate, lastYaw, lastPitch = tp, 0, 0, ty, tp
    end
    ty = lastYaw + (ty - lastYaw + math.pi) % (2 * math.pi) - math.pi
    local wantYaw, wantPitch = (ty - lastYaw) / dt, (tp - lastPitch) / dt
    lastYaw, lastPitch = ty, tp
    local w = shot.quick
    yawRate = yawRate + (w * w * (ty - yaw) + 1.5 * w * (wantYaw * 0.88 - yawRate)) * dt
    pitchRate = pitchRate + (w * w * (tp - pitch) + 1.5 * w * (wantPitch * 0.88 - pitchRate)) * dt
    yaw, pitch = yaw + yawRate * dt, pitch + pitchRate * dt

    local want = 2 * math.atan(4.4 / (2 * shot.fill * distance) / aspect)
    want = math.max(math.rad(shot.fovMin), math.min(math.rad(shot.fovMax), want))
    fov = fov or want * 1.1
    local off = math.log(want / fov)
    if math.abs(off) > 0.2 then zooming = true elseif math.abs(off) < 0.03 then
      if zooming then blur = 1 end  -- the lens looks for focus after a zoom
      zooming = false
    end
    if zooming then fov = fov * math.exp(math.max(-0.7, math.min(0.7, off * 4)) * dt) end
    if t >= shot.from and t - dt < shot.from then blur = 1 end
    blur = math.max(0, blur - dt / 0.45)

    local s = shot.shake
    local n = i + 1
    track.eyes[n] = e
    track.yaw[n] = yaw + math.rad(s * (noise(shot.seed + 1, t * 0.9) * 0.45 + noise(shot.seed + 2, t * 5) * 0.12))
    track.pitch[n] = pitch + math.rad(s * (noise(shot.seed + 3, t * 0.8) * 0.4 + noise(shot.seed + 4, t * 5.5) * 0.12))
    track.fov[n] = fov
    track.blur[n] = math.sin(blur * math.pi) * 0.8
  end
  return track
end

local function mix(list, n, k) return list[n] + (list[n + 1] - list[n]) * k end

--- Returns position, direction, vertical field of view in degrees and how far out of focus it is.
function operator.at(track, t)
  local x = math.max(0, math.min(#track.yaw - 1.001, (t - track.from) * RATE))
  local n = math.floor(x) + 1
  local k = x - n + 1
  local yaw, pitch = mix(track.yaw, n, k), mix(track.pitch, n, k)
  local look = vec3(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch))
  return mix(track.eyes, n, k), look, math.deg(mix(track.fov, n, k)), mix(track.blur, n, k)
end

return operator
