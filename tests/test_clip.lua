-- Makes clips in the stand-in game. Usage: luajit test_clip.lua <app folder> <this folder>
package.path = arg[1] .. '/?.lua;' .. arg[2] .. '/?.lua'
local game = require('game')
game.app = arg[1]
dofile(arg[1] .. '/ZCCamcorder.lua')
local director, shots = require('director'), require('shots')
local stats
local current
game.onFrame = function(t)  -- is the car in the picture?
  local _, _, _, playing = director.busy()
  if not playing or not game.camera or not game.camera.fov then return end
  local clip = director.clip()
  local shot = clip.current
  local c, pos = game.camera, game.car(0).position + vec3(0, 0.6, 0)
  local s = stats[shot] or { n = 0, seen = 0, size = 0, low = 1e9, jump = 0 }
  stats[shot] = s
  s.n = s.n + 1
  local v = pos - c.transform.position
  local look = c.transform.look
  assert(math.abs(look:length() - 1) < 1e-3 and c.fov > 3 and c.fov < 90, 'camera')
  if shot.type ~= 'passenger' then
    local d = v:dot(look)
    local right = vec3(look.z, 0, -look.x):normalize()
    local tan = math.tan(math.rad(c.fov / 2))
    local x, y = v:dot(right) / d / tan / clip.world.aspect, (v.y / v:length() - look.y) / tan
    if d > 0 and math.abs(x) < 0.85 and math.abs(y) < 0.8 then s.seen = s.seen + 1 end
    s.size = s.size + 4.4 / (2 * d * tan * clip.world.aspect)
  end
  local seconds = 1 / 90
  if s.look then s.jump = math.max(s.jump, math.deg(math.acos(math.min(1, look:dot(s.look)))) / seconds) end
  s.look = look
end
local function run(click, limit)
  stats = {}
  game.click = click
  local n = 0
  repeat game.step() n = n + 1 until n > 5 and not director.busy() or n > limit * 90
  assert(n <= limit * 90, 'took too long')
  assert(game.camera == nil, 'camera not given back') assert(game.sim.cameraMode == 1, 'camera mode not put back')
  return n / 90
end
local function check(expected)
  local clip, message = director.clip(), director.message()
  assert(message.file, message.text .. ' ' .. (message.details or ''))
  print(string.format('%s | %s', message.text, message.details))
  assert(math.abs(#game.video / 60 - expected) < 0.35, 'length ' .. #game.video / 60)
  local jumps = 0
  for i = 2, #game.video do
    local d = game.video[i] - game.video[i - 1]
    if d < 0 or d > 0.1 then jumps = jumps + 1 end
  end
  assert(jumps == #clip.moments - 1, 'jumps ' .. jumps)
  for i, s in ipairs(clip.shots) do
    local m, r = clip.moments[s.moment], stats[s]
    print(string.format('  %d %-9s%s %.1f-%.1f %-9s frames %3d in view %3.0f%% width %.2f turn %4.0f deg/s%s', i, s.type, s.asked and '(' .. s.asked .. ')' or '', s.from, s.to, m.kind,
      r.n, r.seen / r.n * 100, r.size / r.n, r.jump, s.mount and ' mounted' or ''))
    if s.type ~= 'passenger' then assert(r.seen / r.n > 0.8, 'the car is out of the picture') end
  end
end
for _, seconds in ipairs({ 15, 30, 60 }) do
  game.settings.seconds = seconds
  game.step() game.click = '##home' game.step() game.click = nil
  print(seconds, 'took', run('##make', 400)) check(math.min(seconds, 86))
  for _, m in ipairs(director.clip().moments) do print('   moment', m.from, m.to, m.kind, m.score) end
  if seconds < 60 then for _, m in ipairs(director.clip().moments) do assert(m.from > 18 and m.to < 72, 'a dull moment') end end
end
-- another angle: the other shots stay the same
local clip = director.clip()
local old = {} for i, s in ipairs(clip.shots) do old[i] = s.type .. s.seed end
game.step() game.click = '##angle2' game.step()
assert(clip.shots[2].type .. clip.shots[2].seed ~= old[2])
print('again took', run('##again', 200)) check(60)
for i, s in ipairs(clip.shots) do if i ~= 2 then assert(s.type .. s.seed == old[i]) end end
-- vertical, all looks
game.step() game.click = '##home' game.step()
game.settings.vertical, game.settings.seconds = true, 15
for _, l in ipairs({ 'digicam', 'night', 'clean' }) do
  game.settings.look = l run('##make', 200) check(15) game.step() game.click = '##home' game.step()
end
-- stopping, paused replay, no helper, playing only
game.click = '##make' for _ = 1, 1200 do game.step() end
assert(director.busy(), 'should be busy') game.click = '##stopHud' game.step() game.step() assert(not director.busy(), 'should have stopped') assert(not game.camera, 'camera')
game.step() game.click = '##home' game.step() game.click = nil
game.settings.save = false run('##make', 200) assert(director.message().text:find('That was')) game.step() game.click = '##home' game.step()
game.settings.save = true run('##make', 200) check(15) game.step() game.click = '##home' game.step()
game.sim.replayPlaybackRate = 0 game.click = '##make' game.step() assert(director.message().text:find('Press play'))
game.sim.replayPlaybackRate = 1 game.helperWorks = false for _ = 1, 300 do game.step() end
run('##make', 300) assert(director.message().text:find('did not'), director.message().text)
print('all passed')
