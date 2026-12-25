-- Makes the clip: watches the replay, picks the moments, places the cameras, then plays and records it.

local scan = require('scan')
local path = require('path')
local moments = require('moments')
local shots = require('shots')
local looks = require('looks')
local recorder = require('recorder')
local cameraman = require('cameraman')
local heads = require('heads')

local director = {}

local FPS = 60
local LEAD = 1.6   -- seconds played before each moment, so that smoke and sound are there
local STEP = 0.2   -- seconds between samples in the first look through the replay
local SLICE = 0.004  -- seconds per game frame for finding camera spots

local clip      -- the clip as planned: settings, moments, shots, world
local found     -- the last clip with moments and cameras found by the app
local takes, cutSeed = {}, 1  -- filmed by hand
local endless  -- while one long shot is recorded: finish is set to stop and save
local takesOf = 0  -- frames in the replay that the takes are from
local filming   -- what the viewfinder shows while filming by hand
local work      -- coroutine that is making it
local stage, progress = nil, 0
local saving = false
local message   -- result or error: text, details, file
local grabbed, before, canvas
local ride  -- the car that the camera is in, and where it was
local playing = false

local function fail(text, details) error({ text = text, details = details }, 0) end

local function aspect(settings) return settings.vertical and 9 / 16 or 16 / 9 end

local function runScan(frames, cars, lag, from, to)
  local step = scan.start(frames, cars, lag)
  while true do
    local part, samples = step()
    progress = from + (to - from) * part
    if samples then return samples end
    coroutine.yield()
  end
end

local function plan(settings)
  local sim = ac.getSim()
  local frameTime = sim.replayFrameMs / 1000
  local main = settings.main or math.max(0, sim.focusedCar)
  local seed = os.time() % 100000
  stage, progress = 'Watching the replay', 0

  local measure, lag = scan.measureLag(main, sim.replayFrames), nil
  while not lag do lag = measure() coroutine.yield() end

  local step = math.max(STEP / frameTime, sim.replayFrames / 4000)
  local frames, cars = {}, {}
  for f = 0, sim.replayFrames - 2, step do frames[#frames + 1] = f end
  if #frames < 25 then fail('This replay is too short', 'It needs to be at least 10 seconds long.') end
  for i = 0, sim.carsCount - 1 do cars[#cars + 1] = i end
  local samples = runScan(frames, cars, lag, 0, 0.6)
  local scores, kinds = moments.score(samples, main, frameTime)
  local finish = settings.finish and moments.finish(samples, frameTime, settings.finish)
  local chosen = moments.pick(samples, scores, kinds, frameTime, settings.seconds, finish)
  if #chosen == 0 then fail('No driving found in this replay', 'Pick your car in the replay first, then try again.') end

  -- A closer look at the chosen moments, for the cars that are near
  stage = 'Looking at the best moments'
  frames = {}
  local last = -1
  for _, m in ipairs(chosen) do
    for f = math.floor((m.from - 6) / frameTime), math.ceil((m.to + 2.2) / frameTime) do
      if f > last and f >= 0 and f <= sim.replayFrames - 2 then frames[#frames + 1], last = f, f end
    end
  end
  local near = { main }
  for i = 0, sim.carsCount - 1 do
    if i ~= main then
      for _, s in ipairs(samples) do
        local t = s.frame * frameTime
        local a, b = s.cars[main], s.cars[i]
        if a and b and a.pos:distance(b.pos) < 40 then
          local inside = false
          for _, m in ipairs(chosen) do inside = inside or t > m.from - 1 and t < m.to + 1 end
          if inside then near[#near + 1] = i break end
        end
      end
    end
  end
  local fine = runScan(frames, near, lag, 0.6, 0.85)
  local world = { paths = {}, main = main, aspect = aspect(settings), lens = settings.cameras ~= 'mixed', track = ac.findNodes('trackRoot:yes') }
  for _, i in ipairs(near) do
    local p = path.new(fine, i, frameTime)
    if #p.list > 2 then world.paths[i] = p end
  end
  clip = { settings = settings, moments = chosen, world = world, shots = shots.split(chosen, seed, settings.cameras), frameTime = frameTime,
    frames = sim.replayFrames }
  found = clip
end

local function prepareShots()
  stage = 'Finding camera spots'
  local started = os.preciseClock()
  local function pause()
    if os.preciseClock() - started > SLICE then
      coroutine.yield()
      started = os.preciseClock()
    end
  end
  for i, shot in ipairs(clip.shots) do
    progress = 0.85 + 0.15 * (i - 1) / #clip.shots
    shots.prepare(clip.world, shot, pause)
    pause()
  end
end

-- Playing --------------------------------------------------------------------------------------------

local function takeCamera()
  if grabbed then return end
  local sim = ac.getSim()
  before = { mode = sim.cameraMode, car = sim.focusedCar }
  local problem
  grabbed, problem = ac.grabCamera('ZC Camcorder')
  if not grabbed then fail('Another app is holding the camera', tostring(problem)) end
end

local headShown  -- car whose driver keeps the head in cockpit view

--- From inside the car the driver's head is only wanted if the camera is not on it.
local function showHead(car, shown)
  if headShown and (headShown ~= car or not shown) then ac.forceVisibleHeadNodes(headShown, false) headShown = nil end
  if shown then ac.forceVisibleHeadNodes(car, true) headShown = car end
end

local function giveBackCamera()
  if grabbed then heads.release() end
  ride = nil
  showHead(nil, false)
  if grabbed then grabbed:dispose() grabbed = nil end
  if before then
    if before.car >= 0 then ac.focusCar(before.car) end
    ac.setCurrentCamera(before.mode)
    before = nil
  end
end

--- The game uses the camera one frame after it gets it, when the car has moved on. This puts a camera in a car where it will be by then.
local function goAlong(index, pos)
  local car = ac.getCar(index)
  local dt = math.max(ac.getSim().dt, 0.001)
  local now, step, usual = car.position:clone(), car.velocity * dt, dt
  if ride and ride.index == index then
    usual = ride.dt + (dt - ride.dt) * 0.1  -- one slow frame says nothing about the next one
    local moved = now - ride.pos
    if moved:length() < step:length() * 2 + 0.1 then step = moved end  -- else the replay has jumped
  end
  ride = { index = index, pos = now, dt = usual }
  return pos + step * (usual / dt)
end

local function pointCamera(shot, t)
  if shot ~= clip.current then
    clip.current = shot
    local inside = shot.mount and shot.mount.inside
    ac.focusCar(inside and shot.mount.car or clip.world.main)
    ac.setCurrentCamera(inside and ac.CameraMode.Cockpit or ac.CameraMode.Free)
  end
  showHead(shot.mount and shot.mount.car, shot.mount ~= nil and shot.mount.inside
    and (not shot.mount.helmet or shot.type == 'helmet' and heads.mounted(shot.mount.car) ~= nil))
  ac.forceDetailedCarLOD(clip.world.main)
  local pos, look, up, fov, blur = shots.camera(shot, t)
  if shot.mount then pos = goAlong(shot.mount.car, pos) else ride = nil end
  grabbed.transform.position, grabbed.transform.look, grabbed.transform.up = pos, look, up
  grabbed.fov, grabbed.ownShare = fov, 1
  return blur
end

local function shotAt(first, last, t)
  for i = first, last do if t < clip.shots[i].to then return clip.shots[i] end end
  return clip.shots[last]
end

--- Replay time without the steps between replay frames.
local function follow(clock)
  local sim = ac.getSim()
  clock.t = clock.t + sim.dt
  local shown = sim.replayCurrentFrame * clip.frameTime
  if math.abs(clock.t - shown) > clip.frameTime * 5 then clock.t = shown + clip.frameTime / 2 end
  clock.t = math.max(shown, math.min(shown + clip.frameTime, clock.t))
end

local function prepareCanvas(size)
  if canvas and canvas:size() == size then return end
  if canvas then canvas:dispose() end
  canvas = ui.ExtraCanvas(size)
end

local function lookAndSize(settings)
  local look
  for _, l in ipairs(looks.list) do if l.id == settings.look then look = l end end
  if settings.cameras ~= 'mixed' then look = settings.cameras == 'dashcam' and looks.dashcam or looks.helmet end
  return look, settings.vertical and vec2(1080, 1920) or vec2(1920, 1080)
end

--- What a dash cam writes in the picture. time: seconds since 1970 in the time zone of the track.
local function carInfo(index, time)
  local car = ac.getCar(index)
  return { speed = car.velocity:length() * 3.6, place = ac.getTrackCoordinatesDeg(car.position), time = time }
end

local function openVideo(settings)
  local look, size = lookAndSize(settings)
  stage, progress = 'Getting ready to record', 0
  if settings.save then
    recorder.open(size, look.fps or FPS, look.microphone and settings.microphone)
    while recorder.state() == 'starting' do coroutine.yield() end
    if recorder.state() == 'failed' then local r = recorder.result() fail(r.text, r.details) end
  else prepareCanvas(size) end
  return look
end

local function closeVideo(settings)
  playing = false
  giveBackCamera()
  if settings.save then
    stage, progress = 'Saving the video', 1
    recorder.close()
    saving = true
    while recorder.state() == 'saving' do coroutine.yield() end
    saving = false
    local r = recorder.result()
    if recorder.state() == 'failed' then fail(r.text, r.details) end
    message = r
  else
    message = { text = 'That was your clip', details = 'It was not saved, as "Save video" is off.' }
  end
end

local function play(settings)
  local look = openVideo(settings)
  takeCamera()
  clip.current = nil
  local base = ac.getSim().timestamp - ac.getSim().replayCurrentFrame * clip.frameTime
  local total, done = 0, 0
  local function moveHeads(t)
    heads.update(ac.getSim().dt, grabbed.transform.position, clip.world.main, clip.world.paths, t, settings.heads)
  end
  for _, m in ipairs(clip.moments) do total = total + m.to - m.from end
  local first = 1
  for index, m in ipairs(clip.moments) do
    local lastShot = first
    while clip.shots[lastShot + 1] and clip.shots[lastShot + 1].moment == index do lastShot = lastShot + 1 end
    if settings.save then recorder.hold() end
    local clock = { t = math.max(0, m.from - LEAD) }
    ac.setReplayPosition(math.floor(clock.t / clip.frameTime), 0)
    moveHeads(clock.t)
    pointCamera(clip.shots[first], clock.t)
    for _ = 1, 6 do coroutine.yield() end  -- until the new position is on screen
    clock.t = ac.getSim().replayCurrentFrame * clip.frameTime
    local recording, moved, lastT = false, os.preciseClock(), clock.t
    while true do
      follow(clock)
      local t = clock.t
      if t > m.to then break end
      if math.abs(t - lastT) > 0.001 then moved, lastT = os.preciseClock(), t end
      if os.preciseClock() - moved > 4 then fail('The replay stopped playing', 'Press play on the replay, at normal speed, and try again.') end
      if settings.save and recorder.state() ~= 'ready' then
        local r = recorder.result()
        fail(r and r.text or 'The recording stopped', r and r.details)
      end
      if t >= m.from then
        playing, stage = true, settings.save and 'Recording' or 'Playing'
        local position = done + t - m.from
        progress = position / total
        local target = settings.save and recorder.canvas() or canvas
        looks.draw(target, look, { time = position + 20, date = settings.date, blur = look.tape and clip.blur or 0,
          cut = index > 1 and math.max(0, 1 - (t - m.from) / 0.35) or 0,
          car = carInfo(clip.world.main, base + t),
          tag = settings.tag and math.max(0, math.min(1, (position - total + 2.2) / 0.4)) or 0 })
        director.picture = target
        if settings.save then
          recorder.drawn()
          if not recording then recorder.go() recording = true end
        end
      end
      moveHeads(t)
      clip.blur = pointCamera(shotAt(first, lastShot, t), t)
      coroutine.yield()
    end
    done = done + m.to - m.from
    first = lastShot + 1
  end
  closeVideo(settings)
end

-- For the window ---------------------------------------------------------------------------------------

local function start(job)
  if work then return end
  message = nil
  local sim = ac.getSim()
  if not sim.isReplayActive then
    message = { text = 'Open a replay first' }
  elseif math.abs(sim.replayPlaybackRate - 1) > 0.05 then
    message = { text = 'Press play on the replay first', details = 'It has to run at normal speed while the clip is made.' }
  else
    saving = false
    work = coroutine.create(job)
  end
end

--- settings: seconds, vertical, look (id), date, tag, microphone, save. Optional: main (the car the clip is about) and finish (see request.lua)
function director.makeClip(settings)
  start(function() found = nil plan(settings) prepareShots() play(settings) end)
end

--- Films the same clip again, with the shots as they are now and the look from the settings.
function director.again(settings)
  if not found then return end
  if found.frames ~= ac.getSim().replayFrames then
    found = nil
    message = { text = 'This is another replay', details = 'Make a new clip from it.' }
    return
  end
  start(function()
    clip = found
    settings.cameras = clip.settings.cameras  -- the clip was planned for these
    clip.settings = settings
    if clip.world.aspect ~= aspect(settings) then
      clip.world.aspect = aspect(settings)
      for _, s in ipairs(clip.shots) do s.track, s.fov, s.type, s.asked = nil, nil, s.asked or s.type, nil end
    end
    prepareShots()
    play(settings)
  end)
end

function director.anotherAngle(index) shots.another(found.shots, index) end
function director.clip() return found end

-- Filming by hand -------------------------------------------------------------------------------------

local function film(settings)
  settings.cameras = 'mixed'
  local sim = ac.getSim()
  local look, size = lookAndSize(settings)
  prepareCanvas(size)
  if takesOf ~= sim.replayFrames then takes, takesOf = {}, sim.replayFrames end
  stage, progress = 'Filming', 0
  local frameTime = sim.replayFrameMs / 1000
  local pos, ahead = ac.getCameraPosition():clone(), ac.getCameraForward():clone()
  takeCamera()
  local main = math.max(0, sim.focusedCar)
  local track = ac.findNodes('trackRoot:yes')
  local function ground(p) return shots.ground(track, p) end
  local me = cameraman.new(pos, ahead, ground, os.time() % 100000)
  if pos:distance(ac.getCar(main).position) > 120 or not ground(pos) then  -- starts next to the car
    me.seat = { car = main, inside = false }
    me:getOut()
    me.wantYaw = math.atan2(ac.getCar(main).look.x, ac.getCar(main).look.z)
    me.yaw = me.wantYaw
  end
  clip = { frameTime = frameTime }
  local clock = { t = sim.replayCurrentFrame * frameTime }
  local samples, take, inside
  local last, wheel = os.preciseClock(), 0
  local note, noteTime = nil, -10
  local function tell(text) note, noteTime = text, os.preciseClock() end
  local function jump(t)
    clock.t = math.max(0, math.min((sim.replayFrames - 2) * frameTime, t))
    ac.setReplayPosition(math.floor(clock.t / frameTime), 0)
  end
  local function endTake()
    take = me:take(samples)
    samples = nil
    if take then takes[#takes + 1] = take tell('Take ' .. #takes .. ' kept') else tell('Too short, not kept') end
  end
  cameraman.resetInput()
  filming = { me = me, wheel = 0, follow = settings.follow }
  director.picture = canvas
  while true do
    local now = os.preciseClock()
    local dt = math.min(0.1, now - last)
    last, wheel, filming.wheel = now, filming.wheel, 0
    follow(clock)
    local input = cameraman.input(wheel)
    me.low = input.low and not me.low or not input.low and me.low
    if input.ride and not samples then me:ride() end
    if input.lock then
      filming.follow = not filming.follow
      tell(filming.follow and 'Locks on to cars' or 'Lock-on is off, you aim')
    end
    heads.update(dt, me:eye(), me.seat and me.seat.car, nil, clock.t, settings.heads)
    me:update(input, dt, filming.follow and 0.85 or 0)
    if samples and not me:note(samples, clock.t) then endTake() end
    if input.record then
      if samples then endTake() else samples = {} me:note(samples, clock.t) end
    end
    if input.again or input.back or input.forward then
      if samples then endTake() end
      if input.again then
        if #takes > 0 then jump(takes[#takes].from - LEAD) end
      else jump(clock.t + (input.back and -5 or 5)) end
    end
    if input.done then
      if samples then endTake() end
      break
    end

    -- The picture on screen is from before this frame's movement, just as it was recorded
    local eye, yaw, pitch, fov, blur = me:view()
    looks.draw(canvas, look, { time = now % 1000, blur = look.tape and blur or 0, cut = 0, date = settings.date, tag = 0 })
    local cockpit = me.seat ~= nil and me.seat.inside
    if inside ~= cockpit then
      inside = cockpit
      ac.setCurrentCamera(cockpit and ac.CameraMode.Cockpit or ac.CameraMode.Free)
    end
    if cockpit then
      ac.focusCar(me.seat.car)
    end
    showHead(me.seat and me.seat.car, cockpit and not me.seat.helmet)
    if me.target then ac.forceDetailedCarLOD(me.target.index) end
    grabbed.transform.position, grabbed.transform.look, grabbed.transform.up = me.seat and goAlong(me.seat.car, eye) or eye, cameraman.direction(yaw, pitch), me:up()
    grabbed.fov, grabbed.ownShare = math.deg(fov), 1
    filming.seconds = samples and #samples > 0 and clock.t - samples[1].t or nil
    filming.locked = filming.follow and me.locked
    filming.note = now - noteTime < 2.5 and note or nil
    filming.zoom, filming.takes = me:zoom(), #takes
    coroutine.yield()
  end
  filming = nil
  giveBackCamera()
end

--- One long shot from here, until the player stops it, the replay ends or the time is up.
--- kind: 'helmet' or 'dashcam'
local function run(kind, settings)
  local sim = ac.getSim()
  settings.cameras = kind
  local look = openVideo(settings)
  takeCamera()
  local frameTime = sim.replayFrameMs / 1000
  local world = { main = math.max(0, sim.focusedCar), aspect = aspect(settings), lens = true, paths = {} }
  local shot = shots.long(kind, world, os.time() % 100000)
  clip = { frameTime = frameTime, world = world }
  local clock = { t = sim.replayCurrentFrame * frameTime }
  local last, moved, recording, seconds = clock.t, os.preciseClock(), false, 0
  local base = sim.timestamp - clock.t
  local limit = settings.run > 0 and settings.run or nil
  endless = { limit = limit }
  if settings.save then recorder.hold() end
  local settle = 0.7  -- seconds for the camera and the head to get in place
  while not endless.finish and not (limit and seconds >= limit) do
    follow(clock)
    local now = os.preciseClock()
    if clock.t < last - 1 or sim.replayCurrentFrame >= sim.replayFrames - 2 then break end  -- the replay ended or started again
    if settings.save and recorder.state() ~= 'ready' then
      local r = recorder.result()
      fail(r and r.text or 'The recording stopped', r and r.details)
    end
    if math.abs(clock.t - last) > 0.0005 then moved = now end
    last, settle = clock.t, settle - sim.dt
    heads.update(sim.dt, grabbed.transform.position, world.main, nil, clock.t, settings.heads)
    if settle <= 0 then
      playing, stage, progress = true, settings.save and 'Recording' or 'Playing', 0
      if now - moved > 0.25 then  -- nothing is recorded while the replay is paused
        if recording then recorder.hold() recording = false end
        stage = 'Paused'
      else
        seconds = seconds + sim.dt
        local target = settings.save and recorder.canvas() or canvas
        looks.draw(target, look, { time = seconds + 20, date = settings.date, blur = 0, cut = 0, tag = 0,
          car = carInfo(world.main, base + clock.t) })
        director.picture = target
        if settings.save then
          recorder.drawn()
          if not recording then recorder.go() recording = true end
        end
      end
    end
    endless.seconds = seconds
    pointCamera(shot, clock.t)
    coroutine.yield()
  end
  endless = nil
  closeVideo(settings)
end

--- Records from the driver's helmet or a dash cam until director.finish() is called, or for settings.run seconds.
function director.run(kind, settings) start(function() run(kind, settings) end) end
--- Seconds recorded so far and the limit, if this is one long shot, or nil.
function director.endless()
  if endless then return endless.seconds or 0, endless.limit end
end
--- Stops it and saves the video.
function director.finish() if endless then endless.finish = true end end

--- Lets the player film. Takes are added to the ones there are.
function director.film(settings) start(function() film(settings) end) end
--- What to show in the viewfinder, or nil. Mouse wheel movement goes into its field wheel.
function director.filming() return filming end
function director.takes() return takesOf == ac.getSim().replayFrames and takes or {} end
function director.removeTake(index) table.remove(takes, index) end
function director.cutDifferently() cutSeed = cutSeed + 100 end

--- The takes cut together, for showing or making.
function director.cut()
  return cameraman.cut(director.takes(), cutSeed)
end

--- Makes the video from the takes.
function director.makeFromTakes(settings)
  if #director.takes() == 0 then return end
  settings.cameras = 'mixed'
  start(function()
    local sim = ac.getSim()
    local list, cuts = director.cut()
    clip = { settings = settings, moments = list, shots = cuts, frameTime = sim.replayFrameMs / 1000, frames = sim.replayFrames,
      world = { main = math.max(0, sim.focusedCar) } }
    play(settings)
  end)
end

function director.message() return message end
function director.busy() return work ~= nil, stage, progress, playing end
--- The last bit, when there is nothing left to stop.
function director.saving() return work ~= nil and saving end

function director.stop()
  if not work then return end
  work, playing, filming, endless, saving = nil, false, nil, nil, false
  recorder.close()
  giveBackCamera()
  message = message or { text = 'Stopped', stopped = true }
end

function director.update()
  recorder.update()
  if not work then return end
  if not ac.getSim().isReplayActive then
    message = { text = 'The replay was closed' }
    return director.stop()
  end
  local ok, problem = coroutine.resume(work)
  if not ok then
    message = type(problem) == 'table' and problem or { text = 'Something went wrong', details = tostring(problem) }
    ac.log('ZC Camcorder: ' .. message.text .. '. ' .. (message.details or '') .. (type(problem) == 'table' and '' or debug.traceback(work)))
    director.stop()
  elseif work and coroutine.status(work) == 'dead' then
    work = nil
  end
end

ac.onRelease(function() giveBackCamera() end)

return director
