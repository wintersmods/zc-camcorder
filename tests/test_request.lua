-- A clip that another program asks for, and the moments of a race. Usage: luajit test_request.lua <app folder> <this folder>
package.path = arg[1] .. '/?.lua;' .. arg[2] .. '/?.lua'
local game = require('game')
game.app = arg[1]
local moments = require('moments')

-- Two legs of a battle on a straight road. The start of the second one is close to where the first one ended.
-- The other car is passed 30 s after the go of the second leg, which takes 60 s.
do
  local samples, dt = {}, 0.2
  local function place(t, index)
    local back = index == 0 and 12 or 0
    if t < 10 then return -back
    elseif t < 70 then return (t - 10) * 25 - back
    elseif t < 80 then return 1500 + 20 - back  -- the grid of the second leg
    elseif t < 145 then return 1520 - back + (t - 80) * 25 + (index == 0 and (t > 107 and math.min(24, (t - 107) * 4) or 0) or 0) end
    return 1520 + 65 * 25 + (index == 0 and 12 or 0)
  end
  for i = 0, 800 do
    local t = i * dt
    local s = { frame = t * 30, cars = {} }
    for index = 0, 1 do s.cars[index] = { pos = vec3(0, 0, place(t, index)), look = vec3(0, 0, 1), up = vec3(0, 1, 0) } end
    samples[#samples + 1] = s
  end
  local finish = moments.finish(samples, 1 / 30, 60)
  print('finish', finish) assert(math.abs(finish - 140) < 0.5, 'the finish is in the wrong place')
  assert(moments.finish(samples, 1 / 30, 200) == nil, 'a race that does not fit')
  local scores, kinds = moments.score(samples, 0, 1 / 30)
  local chosen = moments.pick(samples, scores, kinds, 1 / 30, 30, finish)
  local seen = {}
  for _, m in ipairs(chosen) do
    print(string.format('  %.1f-%.1f %s', m.from, m.to, m.kind)) seen[m.kind] = m
    assert(not (m.from < 80 and m.to > 70), 'across the way to the grid')
  end
  assert(seen.finish and seen.finish.to > 141 and seen.finish.to < 143, 'the finish is missing')
  assert(seen.overtake and seen.overtake.from < 110 and seen.overtake.to > 110, 'the pass is missing')
end

-- The whole way, from the request to the end of the game
local sim = game.sim
sim.isReplayOnlyMode, game.grid = true, 12
local ask, answer = arg[1] .. '/request.json', arg[1] .. '/result.json'
game.files[ask] = '{ "replay": "touge_win_1.acreplay", "seconds": 15, "finish": 40, "quit": true }'
sim.replayPlaybackRate = 0
dofile(arg[1] .. '/ZCCamcorder.lua')
local director, request = require('director'), require('request')
for _ = 1, 50 do game.step() end
assert(game.files[ask] and not director.busy(), 'the replay is not known yet')
game.replay = 'C:\\Users\\me\\Documents\\Assetto Corsa\\replay\\Touge_win_1.acreplay'
for _ = 1, 50 do game.step() end
assert(not game.files[ask] and request.waiting() and not director.busy(), 'waits for the replay to play')
sim.replayPlaybackRate = 1
game.settings.save, game.settings.cameras, sim.focusedCar = false, 'dashcam', 1
local n = 0
repeat game.step() n = n + 1 until game.closed or n > 400 * 90
assert(game.closed, 'the game stays open')
local r = game.files[answer]
assert(r.state == 'saved' and r.file == 'C:\\clip.mp4' and r.replay == 'touge_win_1.acreplay', r.state)
local clip, ends = director.clip(), false
for _, m in ipairs(clip.moments) do print(m.from, m.to, m.kind) ends = ends or m.from < 52 and m.to > 53 and m.to < 55 end
assert(ends, 'the finish is not in the clip')
assert(clip.world.main == 0 and #game.video / 60 > 14.6 and #game.video / 60 < 15.4)
assert(game.settings.save == false and game.settings.cameras == 'dashcam', 'the settings of the player changed')

-- Stopped, failed, and not for this replay
local function again(text, replay)
  package.loaded.request, game.closed, game.opened = nil, nil, nil
  game.files[ask], game.files[answer], game.replay = text, nil, replay
  local q = require('request')
  local function settings() return { seconds = 30, vertical = false, look = 'tape', microphone = true, save = true, follow = true, cameras = 'mixed', heads = true, run = 0 } end
  return function() game.step() q.update(director, settings) end
end
local step = again('{ "replay": "a.acreplay" }', '/x/a.acreplay')
for _ = 1, 300 do step() end assert(director.busy()) director.stop() step()
assert(game.files[answer].state == 'stopped' and not game.opened) for _ = 1, 300 do step() end assert(not game.closed, 'stopped by hand: the game stays')
step = again('{ "replay": "a.acreplay", "quit": true }', '/x/a.acreplay')
game.helperWorks = false for _ = 1, 400 * 90 do step() if game.files[answer] then break end end
assert(game.files[answer].state == 'failed' and game.opened) for _ = 1, 300 do step() end assert(not game.closed, 'the message has to be readable')
for _, text in ipairs({ '{ "replay": "b.acreplay" }', 'not json', '{}' }) do
  step = again(text, '/x/a.acreplay') for _ = 1, 50 do step() end assert(not director.busy() and game.files[ask] == text)
end
sim.isReplayOnlyMode = false step = again('{ "replay": "a.acreplay" }', '/x/a.acreplay') for _ = 1, 50 do step() end assert(not director.busy())
print('all passed')
