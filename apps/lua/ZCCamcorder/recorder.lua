-- Hands finished pictures to ZCCamcorder.exe, which writes the video together with the game's sound.

local SLOTS = 4  -- as in helper/picture.h
local STATE = { idle = 0, recording = 1, saving = 2, saved = 3, failed = 4 }
local LIVE = 1

-- Same fields in the same order as Control in helper/picture.h
local control = ac.writeMemoryMappedFile('ZCCamcorder.Control', [[
  uint32_t gameBeat, helperBeat;
  uint32_t mode;
  uint32_t hold;
  uint32_t microphone;
  uint32_t width, height, fps;
  uint32_t texture[4];
  uint32_t published;
  uint32_t taken;
  uint32_t state;
  uint32_t frames;
  uint32_t late;
  uint32_t error;
  float peak;
  float slowest;
  char step[64];
  char file[520];
]])

local recorder = {}
local canvases
local helperBeat, helperSeen, launched, launchError = 0, -10, -10, nil
local job  -- the recording being made

local function launch()
  launched, launchError = os.preciseClock(), nil
  -- not tied to the game: if the game closes, the helper still has to finish the file
  os.runConsoleProcess({ filename = ac.dirname() .. '/ZCCamcorder.exe', assignJob = false, terminateWithScript = false },
    function(err) if err then launchError = tostring(err) end end)
end

--- Starts the helper and gets ready. With microphone the sound is like that of an old camera.
function recorder.open(size, fps, microphone)
  if not canvases or canvases[1]:size() ~= size then
    for _, c in ipairs(canvases or {}) do c:dispose() end
    canvases = {}
    for i = 1, SLOTS do
      canvases[i] = ui.ExtraCanvas(size, 1, render.AntialiasingMode.None, render.TextureFormat.R8G8B8A8.UNorm, render.TextureFlags.Shared)
    end
  end
  job = { size = size, fps = fps, microphone = microphone, asked = os.preciseClock(), drawn = 0, state = 'starting' }
end

--- 'starting', 'ready' (recording can go on), 'saving', 'saved' or 'failed'
function recorder.state() return job and job.state end
--- What to tell the user after 'saved' or 'failed'.
function recorder.result() return job and job.result end

--- Nothing is recorded while held. Recording starts held.
function recorder.hold() control.hold, job.release, job.pending = 1, nil, false end
--- Goes on with the next picture.
function recorder.go() job.release = true end

--- The canvas to draw the next picture into. Call recorder.drawn() when done.
function recorder.canvas() return canvases[control.published % SLOTS + 1] end
function recorder.drawn() job.pending = true end

function recorder.close()
  if job and job.begun then
    job.state, job.closed = 'saving', os.preciseClock()
    control.mode = 0
  elseif job then
    job = nil
  end
end

local function begin()
  control.width, control.height, control.fps = job.size.x, job.size.y, job.fps
  for i = 1, SLOTS do control.texture[i - 1] = canvases[i]:sharedHandle(true) end
  control.hold, control.microphone = 1, job.microphone and 1 or 0
  control.mode = LIVE
  job.begun = os.preciseClock()
end

local function finish(state, text, details)
  job.state, job.result = state, { text = text, details = details, file = state == 'saved' and ffi.string(control.file) or nil }
  ac.log(string.format('Recording: %s. %s. %s', text, details, ffi.string(control.file)))
  control.mode = 0
end

--- Call once per game frame, before anything is drawn.
function recorder.update()
  local now = os.preciseClock()
  control.gameBeat = control.gameBeat + 1
  if control.helperBeat ~= helperBeat then helperBeat, helperSeen = control.helperBeat, now end
  if not job or job.result then return end

  if not job.begun then
    if now - helperSeen < 2 and control.state == STATE.idle then  -- an earlier video may still be being saved
      begin()
    elseif launchError or now - job.asked > 30 then
      finish('failed', 'The recorder program did not start', launchError or 'No answer from ZCCamcorder.exe')
    elseif now - launched > 8 then
      launch()
    end
    return
  end

  -- The picture from the last frame is announced now, when the graphics card has been given all its work.
  if job.pending then
    control.published = control.published + 1
    job.pending = false
    if job.release then control.hold, job.release = 0, nil end
  end

  if control.state == STATE.recording then job.started = true end
  -- After recorder.close() the helper goes back to idle as soon as the file is done, often before the next game frame
  local done = job.closed and job.started and control.state == STATE.idle
  if control.state == STATE.saved or done and control.error < 0x80000000 then
    finish('saved', string.format('Saved %.0f seconds', control.frames / job.fps), string.format('%d pictures, %d shown twice, slowest %.1f ms, %s',
      control.frames, control.late, control.slowest, control.peak > 0.001 and 'sound recorded' or 'NO SOUND'))
  elseif control.state == STATE.failed or done then
    finish('failed', 'The recording failed', string.format('%s (%08X)', ffi.string(control.step), tonumber(control.error)))
  elseif job.closed and not job.started and control.state == STATE.idle and now - job.closed > 1 then
    finish('failed', 'Nothing was recorded', 'It was stopped before the recorder was ready')
  elseif job.closed then
    if now - job.closed > 60 then finish('failed', 'The recorder stopped answering', 'See ZCCamcorder.log in the Windows temp folder') end
  elseif control.state == STATE.recording then
    job.state = 'ready'
  elseif now - job.begun > 20 then
    finish('failed', 'The recorder did not get ready', ffi.string(control.step))
  end
end

ac.onRelease(function() control.mode = 0 end)

return recorder
