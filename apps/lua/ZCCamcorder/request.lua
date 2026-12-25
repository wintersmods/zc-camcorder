-- Lets another program ask for a clip. It starts the game with a replay and leaves request.json in the folder of this app:
--   { "replay": "name.acreplay", "seconds": 30, "finish": 212.4, "quit": true }
-- finish (optional): the last race in the replay took this many seconds from its start, and its end has to be in the clip.
-- quit (optional): close the game when the video is saved.
-- What came of it is in result.json: { "replay": ..., "state": "saved", "failed" or "stopped", "text": ..., "file": ... }

local request = {}

local function name(file) return (file:match('[^/\\]+$') or ''):lower() end

local asked    -- the request, once it is known to be for this replay
local looked   -- the request file is only read once
local filming, quitAt = false, nil

local function look(sim)
  if not sim.isReplayOnlyMode then looked = true return end  -- not started to show a replay
  local open = ac.getReplayFilename()
  if not open then return end
  looked = true
  local file = ac.dirname() .. '/request.json'
  local text = io.exists(file) and io.load(file)
  if not text then return end
  local ok, r = pcall(JSON.parse, text)
  if not ok or type(r) ~= 'table' or type(r.replay) ~= 'string' or name(r.replay) ~= name(open) then return end
  io.deleteFile(file)  -- so that it is not filmed again the next time somebody opens this replay
  asked = { replay = r.replay, seconds = math.max(10, math.min(120, tonumber(r.seconds) or 30)), finish = tonumber(r.finish), quit = r.quit == true }
end

--- True from the start of the game until the clip is done.
function request.waiting() return asked ~= nil and not filming end

--- Call once per game frame, after director.update(). settings() returns the settings from the window.
function request.update(director, settings)
  local sim = ac.getSim()
  if not looked then look(sim) end
  if quitAt and os.preciseClock() > quitAt then quitAt = nil ac.shutdownAssettoCorsa() end
  if not asked then return end
  if not filming then
    -- a replay that is still loading or paused starts later
    if not sim.isReplayActive or math.abs(sim.replayPlaybackRate - 1) > 0.05 or sim.replayFrames < 2 or director.busy() then return end
    local s = settings()
    s.seconds, s.finish, s.main, s.cameras, s.save = asked.seconds, asked.finish, 0, 'mixed', true
    director.makeClip(s)
    filming = true
  elseif not director.busy() then
    local m = director.message() or {}
    local state = m.file and 'saved' or m.stopped and 'stopped' or 'failed'
    io.save(ac.dirname() .. '/result.json', JSON.stringify({ replay = asked.replay, state = state, text = m.text, details = m.details, file = m.file }))
    if state == 'saved' and asked.quit then quitAt = os.preciseClock() + 1
    elseif state == 'failed' then ac.setWindowOpen('main', true) end  -- says there what went wrong
    asked = nil
  end
end

return request
