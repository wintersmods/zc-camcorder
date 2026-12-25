-- A stand-in for the game: a winding road with walls, two cars drifting along it, and a helper that takes the pictures.
ffi = require('ffi')
ffi.cdef 'typedef struct { double x, y, z; } v3; typedef struct { double x, y; } v2;'
local M = {}
vec3 = ffi.metatype('v3', {
  __add = function(a, b) return vec3(a.x + b.x, a.y + b.y, a.z + b.z) end, __sub = function(a, b) return vec3(a.x - b.x, a.y - b.y, a.z - b.z) end,
  __mul = function(a, k) return vec3(a.x * k, a.y * k, a.z * k) end, __div = function(a, k) return vec3(a.x / k, a.y / k, a.z / k) end,
  __tostring = function(a) return string.format('(%.2f %.2f %.2f)', a.x, a.y, a.z) end,
  __index = { length = function(a) return math.sqrt(a.x ^ 2 + a.y ^ 2 + a.z ^ 2) end, dot = function(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end,
    distance = function(a, b) return (a - b):length() end, clone = function(a) return vec3(a.x, a.y, a.z) end,
    normalize = function(a) local l = a:length() a.x, a.y, a.z = a.x / l, a.y / l, a.z / l return a end } })
vec2 = ffi.metatype('v2', { __eq = function(a, b) return a.x == b.x and a.y == b.y end, __sub = function(a, b) return vec2(a.x - b.x, a.y - b.y) end,
  __add = function(a, b) return vec2(a.x + b.x, a.y + b.y) end, __div = function(a, k) return vec2(a.x / k, a.y / k) end })
function rgbm(...) return { ... } end
rgb = rgbm

M.now, M.launches, M.click, M.texts, M.draws = 100, 0, nil, {}, 0
local W, H = 2560, 1440
os.preciseClock = function() return M.now end
os.runConsoleProcess = function() M.launches = M.launches + 1 end
os.showInExplorer = function() end
render = { AntialiasingMode = { None = 0 }, TextureFormat = { R8G8B8A8 = { UNorm = 28 } }, TextureFlags = { Shared = 1 },
  createRay = function(p, d, l) return { p = p, d = d, l = l } end }

-- The road: x swings from side to side as z grows. Walls at 14 m from the middle, cliffs beyond 9 m on one side.
local function road(s) return vec3(40 * math.sin(s / 45), 2 * math.sin(s / 200), s * 0.8) end
local function carAt(index, t)
  if M.grid then t = math.max(0, t - M.grid) end  -- they stand still until then
  local s = (index == 0 and 20 or index == 1 and 11 or 400) + (index < 2 and (t < 20 and 3 * t or t < 70 and 60 + 19 * (t - 20) or 1010 + 6 * (t - 70)) or 0)
  local p, q = road(s), road(s + 0.5)
  local way = (q - p):normalize()
  local angle = index < 2 and t > 20 and t < 70 and 0.55 * math.sin(s / 45) or 0
  local c, n = math.cos(angle), math.sin(angle)
  return p, vec3(way.x * c + way.z * n, 0, way.z * c - way.x * n):normalize(), way * (index < 2 and (t < 20 and 3 or t < 70 and 19 or 6) or 0)
end
M.carAt = carAt

local sim = { isReplayActive = true, windowSize = vec2(W, H), cameraMode = 1, focusedCar = 0, carsCount = 3, replayFrameMs = 1000 / 30, replayFrames = 2700,
  replayCurrentFrame = 300, replayPlaybackRate = 1, trackLengthM = 5000, dt = 1 / 90, timestamp = 1790000000 }
M.sim, M.t = sim, 10
local shown = 10  -- what is on screen is one game frame behind
local older = 10  -- the frame before that: places of nodes in the world are still from then
local function car(i, t)
  local p, look, v = carAt(i, t or shown)
  local side = vec3(look.z, 0, -look.x)
  local function dir(a) return side * a.x + vec3(0, a.y, 0) + look * a.z end
  return { isActive = true, position = p, look = look, up = vec3(0, 1, 0), velocity = v, driverEyesPosition = vec3(-0.35, 1.05, 0),
    bodyTransform = { transformPoint = function(_, a) return p + dir(a) end, transformVector = function(_, a) return dir(a) end } }
end
M.car = function(i) return car(i) end
local control, handles, byHandle = nil, 0, {}
-- The driver's neck, in a parent that has the axes of the car in another order
M.necks, M.neckFX = {}, true
function M.driver(index)
  local neck = M.necks[index] or { look = vec3(0, 1, 0), up = vec3(0, 0, 1), side = vec3(1, 0, 0), position = vec3() }
  M.necks[index] = neck
  local function axes() local c = car(index) return vec3(c.look.z, 0, -c.look.x), c.look, c.up end
  local node = { size = function() return 1 end, getTransformationRaw = function() return neck end }
  function node:findNodes(name) assert(name == 'DRIVER:RIG_Nek') return self end
  function node:raycast(r, a, b, c, d, culling)
    if culling == -1 then return M.screen and M.screen(r) or -1 end  -- looking for the windscreen
    return M.blocked and M.blocked(r) or -1 end
  local function world(_, v) local x, y, z = axes() return x * v.x + y * v.y + z * v.z end
  local function late() local c = car(index, older) return vec3(c.look.z, 0, -c.look.x), c.look, c.up end
  local function lateWorld(_, v) local x, y, z = late() return x * v.x + y * v.y + z * v.z end
  function node:getParent() return { getWorldTransformationRaw = function() return { transformVector = lateWorld,
    transformPoint = function(_, v) local c = car(index, older) local e = c.driverEyesPosition return c.bodyTransform:transformPoint(vec3(e.x, e.y - 0.13, e.z - 0.12)) + lateWorld(nil, v) end,
    inverse = function()
    return { transformVector = function(_, v) local x, y, z = late() return vec3(v:dot(x), v:dot(y), v:dot(z)) end } end } end } end
  function neck.space(v) return world(nil, v) end
  function neck.world() return world(nil, neck.look * 0.96913 + neck.up * 0.24624 + neck.side * 0.01243) end  -- where the face points
  return node
end
M.keys, M.mouse, M.wheel = {}, vec2(), 0
ac = setmetatable({ getSim = function() return sim end, getCar = function(i) return car(i) end, dirname = function() return M.app end, log = function(s) M.log = s end,
  getReplayFilename = function() return M.replay end, setWindowOpen = function(id) assert(id == 'main') M.opened = true end, shutdownAssettoCorsa = function() M.closed = true end,
  onRelease = function() end, FolderID = { ExtRoot = 1 }, getFolder = function() return 'C:/ac/extension' end,
  getCameraPosition = function() return M.start or vec3(500, 0, 500) end, getCameraForward = function() return vec3(0, 0, 1) end,
  GamepadButton = setmetatable({}, { __index = function(_, k) return k end }), GamepadAxis = setmetatable({}, { __index = function(_, k) return k end }),
  isKeyDown = function(k) return M.keys[k] == true end, isGamepadButtonPressed = function() return false end, getGamepadAxisValue = function() return 0 end,
  accessMouseDelta = function(_, _, force) assert(force) local d = M.mouse M.mouse = vec2() return d end,
  CameraMode = { Cockpit = 0, Free = 6 }, setCurrentCamera = function(m) sim.cameraMode = m end, focusCar = function() end,
  forceVisibleHeadNodes = function(i, v) M.headShown = v and i or nil end, forceDetailedCarLOD = function() end,
  storage = function(t) M.settings = t return t end,
  writeMemoryMappedFile = function(_, layout) control = ffi.new('struct {' .. layout .. '}') M.control = control return control end,
  setReplayPosition = function(f, k) assert(k >= 0 and k < 1 and f == math.floor(f)) M.t = (f + k) * sim.replayFrameMs / 1000 end,
  grabCamera = function() M.camera = { transform = {}, dispose = function() M.camera = nil end } return M.camera end,
  hasTrackSpline = function() return M.spline == true end,
  worldCoordinateToTrackProgress = function(p) return p.z / 0.8 / 5000 end, trackProgressToWorldCoordinate = function(v) return road(v * 5000) end,
  getTrackCoordinatesDeg = function(p) assert(p) return vec2(35.4 + p.z / 111320, 138.8 + p.x / 90000) end,
  updateDriverModel = function(i)  -- the game poses the neck, which moves with the forces
    local neck = M.necks[i] or M.driver(i) and M.necks[i]
    local a, b = math.sin(M.now * 5) * 0.07, math.sin(M.now * 3.1) * 0.06
    neck.look = vec3(math.sin(a), math.cos(a) * math.cos(b), math.cos(a) * math.sin(b)):normalize()
    neck.side = vec3(math.cos(a), -math.sin(a) * math.cos(b), -math.sin(a) * math.sin(b)):normalize()
    neck.up = vec3(0, -math.sin(b), math.cos(b))
    neck.position = vec3(math.sin(M.now * 4) * 0.03, 0, 0)
    neck.posed = neck.look:clone()
  end, disableNeckFXDriverModelMovement = function(v) M.neckFX = not v end,
  findNodes = function(what) if what ~= 'trackRoot:yes' then return M.driver(tonumber(what:match('carRoot:(%d+)'))) end return { raycast = function(_, r)  -- the walls, checked in steps
    for i = 1, math.floor(r.l * 2) do
      local p = r.p + r.d * (i / 2)
      local s = p.z / 0.8
      if math.abs(p.x - road(s).x) > 18 and p.y < 4 then return i / 2 end
    end
    return -1 end } end }, { __index = function(_, k) error('unknown ac.' .. k) end })
physics = { raycastTrack = function(p, _, l)
  local s = p.z / 0.8
  local g = road(s).y + (p.x - road(s).x > 14 and -30 or 0)
  return p.y - g < l and p.y - g or -1 end }
ui = setmetatable({ KeyIndex = setmetatable({}, { __index = function(_, k) return k end }), captureMouse = function() end, captureKeyboard = function() end,
  mouseWheel = function() assert(M.hud) local w = M.wheel M.wheel = 0 return w end, drawCircleFilled = function() end, Alignment = { Start = -1, Center = 0, End = 1 }, windowSize = function() return M.hud and vec2(W, H) or vec2(520, 560) end, getCursorY = function() return 22 end,
  setCursor = function() end, mousePos = function() return M.mouse end, windowPos = function() return vec2(0, 0) end,
  invisibleButton = function(id) assert(not M.hud, 'buttons get no clicks here') if M.click == id then M.click = nil return true end return false end,
  itemHovered = function() return false end, itemActive = function() return false end, drawRectFilled = function() end, drawImage = function() end,
  pushDWriteFont = function() end, popDWriteFont = function() end, dwriteDrawTextClipped = function(t) M.texts[#M.texts + 1] = t end,
  onExclusiveHUD = function(f) M.exclusive = f end }, { __index = function(_, k) error('unknown ui.' .. k) end })
ui.ExtraCanvas = function(size)
  handles = handles + 1
  local c = { h = handles }
  byHandle[handles] = c
  function c:size() return size end
  function c:dispose() end
  function c:update(f) f() end
  function c:sharedHandle(x) assert(x) return self.h end
  function c:updateWithShader(p)
    for _, t in pairs(p.textures) do assert(t) end
    self.t, self.values = shown, p.values
  end
  return c
end
script = {}
M.files = {}
io.exists = function(f) return M.files[f] ~= nil end
io.load = function(f) return M.files[f] end
io.save = function(f, d) M.files[f] = d return true end
io.deleteFile = function(f) M.files[f] = nil end
JSON = { parse = function(s) return assert(loadstring('return ' .. s:gsub('"([%w_]+)"%s*:', '["%1"]=')))() end, stringify = function(t) return t end }

M.video = {}  -- what the helper has written: replay time of each picture
local clock, last, have, saving = 0, 0, nil, 0
M.mouse = vec2(0, 0)
--- Clicks on the screen, at a spot in pixels.
function M.press(x, y)
  M.mouse = vec2(x, y) M.step() M.keys.LeftButton = true M.step() M.keys.LeftButton = nil M.step()
end
M.helperWorks = true
local function helper()
  if M.launches == 0 or not M.helperWorks then return end
  control.helperBeat = control.helperBeat + 1
  if control.mode == 1 and control.state == 0 then control.state, last, have, clock, M.video = 1, control.published, nil, 0, {} end
  if control.state == 1 then
    if control.mode == 0 then control.state, saving = 2, 5
    elseif control.hold == 0 then
      if control.published ~= last then have, last = byHandle[control.texture[(control.published - 1) % 4]].t, control.published end
      if have then
        clock = clock + 1 / 90
        while #M.video < clock * control.fps do M.video[#M.video + 1] = have end
        control.frames = #M.video
      end
    end
  elseif control.state == 2 then
    saving = saving - 1
    if saving == 0 then control.state = 0 ffi.copy(control.file, 'C:\\clip.mp4') end  -- 'saved' is over before the game draws again
  elseif control.state >= 3 and control.mode == 0 then control.state = 0 end
end

--- One frame of the game.
function M.step()
  M.now = M.now + 1 / 90
  older, shown = shown, M.t
  M.seen = M.camera and M.camera.transform and M.camera.transform.position  -- the game uses the camera one frame later
  sim.replayCurrentFrame = math.floor(shown * 1000 / sim.replayFrameMs + 1e-6)
  script.update(1 / 90)
  if M.onFrame then M.onFrame(shown) end
  helper()
  M.texts = {}
  M.hud = true
  local covered = M.exclusive('replay')
  M.hud = false
  if not covered then script.windowMain() end
  M.t = math.min(M.t + sim.replayPlaybackRate / 90, (sim.replayFrames - 1) * sim.replayFrameMs / 1000)
  M.draws = M.draws + 1
end
return M
