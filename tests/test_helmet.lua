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
  local length = director.endless()
  game.click = '##stopHud' game.step() finish()
  local m = director.message()
  assert(m.file, m.text) print(m.text, length)
  assert(math.abs(#game.video / 60 - length) < 0.3, #game.video / 60)
  for i = 2, #game.video do local d = game.video[i] - game.video[i - 1] assert(d >= 0 and d < 0.1, 'a cut') end
  assert(not game.camera and game.headShown == nil and game.neckFX and game.sim.cameraMode == 1)
end
-- the end of the replay ends and saves it
game.t = 80 game.step() game.click = '##helmet' game.step() steps(12) finish()
assert(director.message().file and #game.video / 60 > 7, #game.video / 60)
print('all passed')
