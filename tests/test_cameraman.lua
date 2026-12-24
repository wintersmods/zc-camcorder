-- Films by hand in the stand-in game. Usage: luajit test_cameraman.lua <app folder> <this folder>
package.path = arg[1] .. '/?.lua;' .. arg[2] .. '/?.lua'
local game = require('game')
game.app = arg[1]
dofile(arg[1] .. '/ZCCamcorder.lua')
local director, cameraman = require('director'), require('cameraman')
local function steps(seconds) for _ = 1, math.floor(seconds * 90 + 0.5) do game.step() end end
local function press(key) game.keys[key] = true steps(0.05) game.keys[key] = nil steps(0.05) end
local function click(id) game.click = '##' .. id game.step() game.click = nil game.step() end

-- 1. On foot, helped with aiming at the car
game.t = 25
game.keys.LeftButton = true  -- still held from pressing the button in the app
click('film')
local f = director.filming()
assert(f and game.camera, 'filming')
steps(0.1) assert(not f.seconds, 'the first click must not record') game.keys.LeftButton = nil
steps(0.1)
local me = f.me
assert(not me.seat and me.feet:distance(game.car(0).position) < 25, 'starts next to the car')
local start = me.feet:clone()
game.keys.W = true steps(1) game.keys.W = nil steps(0.5)
local walked = me.feet:distance(start)
assert(walked > 2 and walked < 3.6, 'walked ' .. walked)
-- In the game's world, right is at -x when looking along +z
local function toRight(look, v) return v:dot(vec3(-look.z, 0, look.x)) end
local before, ahead = me.feet:clone(), cameraman.direction(me.yaw, 0)
game.keys.D = true steps(0.5) game.keys.D = nil
assert(toRight(ahead, me.feet - before) > 0.5, 'D must go right')
steps(0.5) director.filming().me.lastTarget = nil
local yaw = me.wantYaw
me:update({ right = 0, ahead = 0, mouse = vec2(200, 0), turn = 0, tilt = 0, zoom = 0, wheel = 0 }, 0.01, 0)
assert(toRight(cameraman.direction(yaw, 0), cameraman.direction(me.wantYaw, 0)) > 0.1, 'mouse to the right must look right')
yaw = me.wantYaw
me:update({ right = 0, ahead = 0, mouse = vec2(), turn = 1, tilt = 0, zoom = 0, wheel = 0 }, 0.1, 0)
assert(toRight(cameraman.direction(yaw, 0), cameraman.direction(me.wantYaw, 0)) > 0.1, 'stick to the right must look right')
me.feet, me.floor = before, before.y  -- back to the side of the road
press('Left') press('Left')  -- 10 s back, so that the car comes by again
local v = game.car(0).position - me:eye()
me.wantYaw = math.atan2(v.x, v.z) me.wantPitch = 0
steps(1.2)
press('LeftButton')
local worst = 0
for _ = 1, 90 * 6 do
  game.step()
  local d = game.car(0).position + vec3(0, 0.6, 0) - game.camera.transform.position
  worst = math.max(worst, math.deg(math.acos(math.min(1, d:dot(game.camera.transform.look) / d:length()))))
end
print('aim off by at most', worst) assert(worst < 40, 'lost the car')
game.wheel = 6 steps(2) assert(f.zoom > 0.2, 'zoom ' .. f.zoom)
press('LeftButton') steps(0.1)
assert(#director.takes() == 1 and f.note == 'Take 1 kept', f.note)
local one = director.takes()[1]
assert(math.abs(one.to - one.from - 8.1) < 0.2, one.to - one.from)

-- With the lock off, a passing car must not move the aim
press('F') assert(f.follow == false and game.settings.follow == false, 'lock off')
press('Left') press('Left')
local v2 = game.car(0).position - me:eye()
me.wantYaw = math.atan2(v2.x, v2.z) steps(1.5)
local still = me.wantYaw steps(5) assert(me.wantYaw == still, 'something steers with the lock off')
press('F') assert(f.follow and game.settings.follow, 'lock on again')

-- 2. The same part from the passenger seat, and 3. out of the window
press('E') assert(me.seat and me.seat.inside and game.sim.cameraMode == 0)
press('R') assert(math.abs(game.t - one.from + 1.6) < 0.3, 'back to the take') steps(2)
press('Space') steps(5) press('Space')
press('E') assert(me.seat and not me.seat.inside and game.sim.cameraMode == 6)
press('R') steps(3) press('Space') steps(7) press('Space')
-- on the helmet: the head turns by itself, unless lock-on is off
press('E') assert(me.seat.helmet and me.seat.inside and game.sim.cameraMode == 0 and game.headShown == nil, 'helmet')
steps(2)
local function turned() return math.abs((me.yaw - math.atan2(game.car(me.seat.car).look.x, game.car(me.seat.car).look.z) + math.pi) % (2 * math.pi) - math.pi) end
local most = 0 for _ = 1, 400 do game.step() most = math.max(most, turned()) end
print('head turned', math.deg(most)) assert(most > 0.25 and most < 1.4 and f.locked, 'the head must turn')
press('F') steps(0.5) local kept = turned() steps(3) print('moved by itself', turned() - kept) assert(math.abs(turned() - kept) < 0.02, 'the head must stay')
press('F') press('E') assert(not me.seat) press('E') press('E') assert(me.seat and not me.seat.inside)
-- a jump ends a take, and a very short one is not kept
press('Space') steps(0.3) press('Space') assert(#director.takes() == 3) 
press('Right') press('Right') press('Space') steps(3) press('Left') steps(0.2) assert(#director.takes() == 4, #director.takes()) assert(not f.seconds)
press('Return') steps(0.1)
assert(not director.busy() and not game.camera and game.sim.cameraMode == 1, 'put back')

-- 4. The cut
local moments, cuts = director.cut()
local function checkCut(takes, seed)
  local ms, cs = cameraman.cut(takes, seed)
  local i = 1
  for m, moment in ipairs(ms) do
    local at = moment.from
    while cs[i] and cs[i].moment == m do
      local s = cs[i]
      assert(math.abs(s.from - at) < 1e-6 and s.to > s.from, 'gap')
      assert(s.take.from <= s.from + 0.002 and s.take.to >= s.to - 0.002, 'outside of the take')
      if i > 1 and cs[i - 1].moment == m then assert(cs[i - 1].take ~= s.take, 'cut to the same take') end
      at, i = s.to, i + 1
    end
    assert(math.abs(at - moment.to) < 0.002, 'moment not filled')
  end
  assert(i == #cs + 1)
end
for seed = 1, 300 do
  checkCut(director.takes(), seed)
  local made = {}
  for i = 1, seed % 7 + 1 do local a = math.random() * 30 made[i] = { from = a, to = a + 1 + math.random() * 12, track = {}, seed = i } end
  checkCut(made, seed)
end
for i, s in ipairs(cuts) do print(i, s.from, s.to, s.mount and (s.mount.inside and 'seat' or 'window') or 'foot') end

-- 5. The video: the camera must be where it was in the take
game.step() game.click = '##makeTakes'
local error, n = 0, 0
game.onFrame = function(t)
  local _, _, _, playing = director.busy()
  if playing and game.camera and game.camera.transform.position then n = n + 1 end
end
local limit = 0
repeat game.step() limit = limit + 1 until limit > 5 and not director.busy() or limit > 9000
local message = director.message()
assert(message.file, message.text .. ' ' .. (message.details or '')) print(message.text)
local total = 0 for _, m in ipairs(moments) do total = total + m.to - m.from end
assert(math.abs(#game.video / 60 - total) < 0.4, #game.video / 60 .. ' ' .. total)
assert(game.camera == nil)
-- removing takes, and leaving with the stop
game.step() game.click = '##remove1' game.step() assert(#director.takes() == 3)
click('filmMore') steps(0.5) assert(director.filming()) game.sim.isReplayActive = false game.step() assert(not director.filming() and not game.camera)
print('all passed')
