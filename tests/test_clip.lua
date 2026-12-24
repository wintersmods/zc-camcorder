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
  if t < shot.from or t > shot.to then return end  -- on the way to the next moment
  local c, pos = game.camera, game.car(0).position + vec3(0, 0.6, 0)
  local s = stats[shot] or { n = 0, seen = 0, size = 0, low = 1e9, jump = 0 }
  stats[shot] = s
  s.n = s.n + 1
  local seen = s.n > 1 and game.seen or nil  -- the first one is still from the shot before
  local v = pos - c.transform.position
  local look = c.transform.look
  assert(math.abs(look:length() - 1) < 1e-3 and c.fov > 3 and c.fov < 100, 'camera')
  if shot.type == 'helmet' then
    assert(game.headShown == 0, 'the helmet has to be in the picture')
    -- looks to the place where the car will be, well within what a head can do
    local now = game.car(0)
    s.turned = math.max(s.turned or 0, math.deg(math.acos(math.min(1, look:dot(now.look)))))
    local later = game.carAt(0, t + 1.2) - now.position
    s.off = math.max(s.off or 0, math.deg(math.acos(math.min(1, look:dot(later) / later:length()))))
    assert(not seen or seen:distance(now.position + vec3(0, 1.05, 0)) < 0.75, 'not at the head')
  elseif shot.type == 'dashcam' then s.fixed = 'windscreen'
  elseif shot.type == 'carcam' and seen then
    local now = game.car(0)
    local at = seen - now.position
    local side = vec3(now.look.z, 0, -now.look.x)
    local v = vec3(at:dot(side), at.y, at:dot(now.look))
    assert(math.abs(v.x) < 0.75 and v.y > 0.8 and v.y < 1.3 and math.abs(v.z) < 0.8, 'outside of the car ' .. tostring(v))
    assert(game.headShown == 0, 'the driver has no head')
    s.spot = s.spot or v
    assert(s.spot:distance(v) < 0.01, 'must not move in the car')
    s.fixed = tostring(v)
  elseif shot.type == 'passenger' then assert(game.headShown == 0, 'the driver has no head')
  end
  if shot.type == 'roadside' or shot.type == 'guardrail' or shot.type == 'chase' then
    -- the driver's head turns too
    local neck = game.necks[0].world()
    s.neck = math.max(s.neck or 0, math.deg(math.acos(math.min(1, neck:dot(game.car(0).look)))))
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
  assert(game.headShown == nil and game.neckFX, 'head not put back')
  for _, n in pairs(game.necks) do assert(n.look:distance(n.posed or vec3(0, 1, 0)) < 1e-3, 'neck not put back') end
  assert(game.camera == nil, 'camera not given back') assert(game.sim.cameraMode == 1, 'camera mode not put back')
  return n / 90
end
local function check(expected)
  local clip, message = director.clip(), director.message()
  assert(message.file, message.text .. ' ' .. (message.details or ''))
  print(string.format('%s | %s', message.text, message.details))
  assert(math.abs(#game.video / game.control.fps - expected) < 0.35, 'length ' .. #game.video / game.control.fps)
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
    if s.type == 'helmet' then print('     head turned up to', r.turned, 'off by at most', r.off) assert(r.turned < 85 and r.off < 25, 'looks the wrong way')
    elseif s.type == 'carcam' then print('     fixed at', r.fixed)
    elseif s.type ~= 'passenger' then print('     driver turned up to', r.neck) assert(r.seen / r.n > 0.8, 'the car is out of the picture') end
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
game.settings.cameras = 'helmet' run('##make', 200) check(15)
for _, s in ipairs(director.clip().shots) do assert(s.type == 'helmet') end
assert(#director.clip().shots == #director.clip().moments)
game.settings.cameras = 'incar' game.step() game.click = '##home' game.step() game.click = nil
for _, blocked in ipairs({ false, function(r) return r.d:dot(game.car(0).look) < -0.5 and 0.2 or -1 end }) do
  game.blocked, game.settings.seconds = blocked or nil, 30
  run('##make', 200) check(30)
  local spots = {}
  for i, s in ipairs(director.clip().shots) do
    assert(s.type == (i % 2 == 1 and 'helmet' or 'carcam'))
    if s.type == 'carcam' then spots[tostring(s.mount.offset)] = true assert(not blocked or s.mount.offset.z > -0.1, 'behind something') end
  end
  local n = 0 for _ in pairs(spots) do n = n + 1 end
  assert(n >= (blocked and 2 or 3), 'always the same camera')
  game.step() game.click = '##home' game.step() game.click = nil
end
game.settings.seconds, game.settings.cameras = 15, 'dashcam'
run('##make', 200) assert(#game.video == 450 or math.abs(#game.video - 450) < 8, #game.video)
for _, s in ipairs(director.clip().shots) do assert(s.type == 'dashcam') end
game.settings.cameras = 'mixed'
run('##again', 200) assert(director.clip().shots[1].type == 'dashcam' and game.control.fps == 30)
game.step() game.click = '##home' game.step() game.click = nil
game.settings.cameras = 'mixed' game.step() game.click = '##home' game.step() game.click = nil
-- stopping, paused replay, no helper, playing only
game.click = '##make' for _ = 1, 1200 do game.step() end
assert(director.busy(), 'should be busy') game.press(5, 5) assert(director.busy(), 'clicked next to it') game.press(2400, 1400) assert(not director.busy(), 'should have stopped') assert(not game.camera, 'camera')
game.step() game.click = '##home' game.step() game.click = nil
game.settings.save = false run('##make', 200) assert(director.message().text:find('That was')) game.step() game.click = '##home' game.step()
game.settings.save = true run('##make', 200) check(15) game.step() game.click = '##home' game.step()
game.sim.replayPlaybackRate = 0 game.click = '##make' game.step() assert(director.message().text:find('Press play'))
game.sim.replayPlaybackRate = 1 game.helperWorks = false for _ = 1, 300 do game.step() end
run('##make', 300) assert(director.message().text:find('did not'), director.message().text)
print('all passed')
