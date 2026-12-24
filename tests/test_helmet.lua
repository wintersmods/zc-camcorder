-- One long recording from the helmet. Usage: luajit test_helmet.lua <app folder> <this folder>
package.path = arg[1] .. '/?.lua;' .. arg[2] .. '/?.lua'
local game = require('game')
game.app = arg[1]
dofile(arg[1] .. '/ZCCamcorder.lua')
local director = require('director')
local function steps(seconds) for _ = 1, math.floor(seconds * 90 + 0.5) do game.step() end end
local function finish() for _ = 1, 900 do if not director.busy() then return end game.step() end error('did not finish') end
local function angle(a, b) return math.deg(math.acos(math.max(-1, math.min(1, a:dot(b) / a:length() / b:length())))) end

for _, spline in ipairs({ false, true }) do
  game.spline, game.t = spline, 25
  game.step() game.click = '##helmet' game.step() game.click = nil
  steps(3)
  local drift, turned = 0, 0
  for _ = 1, 90 * 30 do
    game.step()
    local car, look = game.car(0), game.camera.transform.look
    drift, turned = math.max(drift, angle(look, game.carAt(0, game.t + 1) - car.position)), math.max(turned, angle(look, car.look))
  end
  print(spline and 'with a racing line' or 'without', 'off by at most', drift, 'head turned up to', turned)
  assert(drift < 28 and turned > 15 and turned < 80)
  assert(director.endless() > 31, director.endless())
  -- pausing the replay pauses the recording
  local before = director.endless()
  game.sim.replayPlaybackRate = 0 steps(5) assert(director.endless() - before < 0.4) game.sim.replayPlaybackRate = 1 steps(2)
  -- next to the temple, on the passenger's side, and pointing where the helmet points
  local car = game.car(0)
  local e, at = car.driverEyesPosition, game.camera.transform.position - car.position
  local neck, look = game.necks[0].world(), game.camera.transform.look
  local bone = game.necks[0]
  local function base() local c = game.car(0) return c.bodyTransform:transformPoint(vec3(e.x, e.y - 0.13, e.z - 0.12)) + bone.space(bone.position) end
  local off = (game.camera.transform.position - base()):dot(bone.space(bone.side)) * (e.x > 0 and -1 or 1)
  -- the camera makes every movement of the head, as if it was one piece
  local first, moved, swayed = nil, 0, 0
  for _ = 1, 90 * 8 do
    game.step()
    local v, look = game.camera.transform.position - base(), game.camera.transform.look
    local now = {}
    for i, axis in ipairs({ bone.side, bone.up, bone.look }) do now[i], now[i + 3] = v:dot(bone.space(axis)), look:dot(bone.space(axis)) end
    first = first or now
    for i = 1, 6 do moved = math.max(moved, math.abs(now[i] - first[i])) end
    swayed = math.max(swayed, angle(bone.world(), game.car(0).look))
  end
  print('moves against the helmet', moved, 'while the head turned', swayed)
  assert(moved < 0.03)
  print('beside the head', off, 'away from the helmet', angle(neck, look))
  assert(math.abs(off - 0.19) < 0.01 and angle(neck, look) < 9 and game.headShown == 0 and game.near == 0.03)
  game.stuckNear, game.sim.cameraClipNear = true, 0.1 steps(0.1) assert(game.headShown == nil, 'would be cut open')
  game.stuckNear, game.sim.cameraClipNear = nil, 0.03 steps(0.1) assert(game.headShown == 0)
  local length = director.endless()
  if stops then game.keys.Return = true game.step() game.keys.Return = nil else game.press(2400, 1400) end stops = not stops finish()
  assert(game.near == nil, 'near plane not put back')
  local m = director.message()
  assert(m.file, m.text) print(m.text, length)
  assert(math.abs(#game.video / game.control.fps - length) < 0.3, #game.video / game.control.fps)
  for i = 2, #game.video do local d = game.video[i] - game.video[i - 1] assert(d >= 0 and d < 0.1, 'a cut') end
  assert(not game.camera and game.headShown == nil and game.neckFX and game.sim.cameraMode == 1)
end
-- the end of the replay ends and saves it
game.t = 80 game.step() game.click = '##helmet' game.step() steps(12) finish()
assert(director.message().file and #game.video / game.control.fps > 7, #game.video / game.control.fps)
-- the dash cam: fixed behind the windscreen, not behind the mirror, for a set time
game.t = 25
game.screen = function(r)  -- a sloping windscreen, with a mirror in front of it above 1.1 m
  local y = r.p.y - game.car(0).position.y
  return y > 1.12 and 0.35 or 1.1 - (y - 0.95) * 1.5
end
game.settings.run = 60 game.texts = {}
game.step() game.click = '##dashcam' game.step() steps(5)
local car = game.car(0)
local at = game.camera.transform.position - car.position
print('dash cam at', at:dot(vec3(car.look.z, 0, -car.look.x)), at.y, at:dot(car.look))
assert(at.y < 1.12 and at.y > 1 and at:dot(car.look) > 0.8 and at:dot(car.look) < 1 and angle(game.camera.transform.look, car.look) < 6)
local seen, draw = {}, ui.dwriteDrawTextClipped
ui.dwriteDrawTextClipped = function(t) seen[#seen + 1] = t end
game.step() ui.dwriteDrawTextClipped = draw
local texts = table.concat(seen, '|') print(texts)
assert(texts:find('KM/H') and texts:find('N35%.') and texts:find('E138%.') and texts:find('ZC DASHCAM'))
assert(game.control.fps == 30)
for _ = 1, 90 * 62 do game.step() end finish()
assert(math.abs(#game.video / 30 - 60) < 0.4, #game.video / 30)
print('all passed')
