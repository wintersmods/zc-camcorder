-- ZC Camcorder: turns a replay into a finished video.

local look = require('look')
local looks = require('looks')
local shots = require('shots')
local director = require('director')

local settings = ac.storage({ seconds = 30, vertical = false, look = 'tape', date = true, tag = true, microphone = true, save = true, follow = true, cameras = 'mixed', heads = true })

local function current()  -- a copy, so that nothing changes while a clip is being made
  return { seconds = settings.seconds, vertical = settings.vertical, look = settings.look, date = settings.date, tag = settings.tag,
    microphone = settings.microphone, save = settings.save, follow = settings.follow, cameras = settings.cameras, heads = settings.heads }
end

function script.update()
  director.update()
end

local function button(id, text, x, y, w, h, on, size)
  local clicked = look.box(id, x, y, w, h, on)
  look.label(text, size or math.min(h * 0.42, w / math.max(8, #text) * 1.7), x, y, w, h, ui.Alignment.Center, look.text, on)
  return clicked
end

--- A row of buttons to pick one of. Returns what was clicked.
local function choice(id, options, value, x, y, w, h, gap)
  local each = (w - gap * (#options - 1)) / #options
  local picked
  for i, o in ipairs(options) do
    if button(id .. i, o[2], x + (i - 1) * (each + gap), y, each, h, o[1] == value) then picked = o[1] end
  end
  return picked
end

-- While a clip is being made ---------------------------------------------------------------------------

--- Drawn over the picture on screen only, never in the video.
local function viewfinder(f, x, y, w, h)
  ui.captureMouse(true)
  ui.captureKeyboard(true)
  f.wheel = f.wheel + ui.mouseWheel()
  settings.follow = f.follow  -- can be switched while filming
  local unit = math.min(w, h)
  local text, edge = unit * 0.045, unit * 0.05
  local red = rgbm(1, 0.15, 0.1, 1)
  if f.seconds then
    if math.floor(f.seconds * 2) % 2 == 0 then ui.drawCircleFilled(vec2(x + edge + text * 0.5, y + edge + text * 0.6), text * 0.35, red, 24) end
    look.label(string.format('REC  %d:%02d', math.floor(f.seconds / 60), math.floor(f.seconds % 60)), text, x + edge + text * 1.2, y + edge, w * 0.5, text * 1.2, ui.Alignment.Start, look.text, true)
  else
    look.label(f.takes == 0 and 'STBY' or string.format('STBY  %d take%s', f.takes, f.takes == 1 and '' or 's'), text, x + edge, y + edge, w * 0.5, text * 1.2, ui.Alignment.Start, look.text, true)
  end
  if f.note then look.label(f.note, text, x, y + h * 0.8, w, text * 1.4, ui.Alignment.Center, look.text, true) end
  look.label(not f.follow and 'LOCK OFF' or f.locked and 'LOCKED ON' or 'LOCK ON', text * 0.7, x + w * 0.5, y + edge + text * 1.1, w * 0.5 - edge, text,
    ui.Alignment.End, f.locked and look.on or look.text, true)
  local length = unit * 0.3  -- zoom
  local left, top = x + w - edge - length, y + edge + text * 0.4
  ui.drawRectFilled(vec2(left, top), vec2(left + length, top + text * 0.3), rgbm(1, 1, 1, 0.35))
  ui.drawRectFilled(vec2(left + length * 0.95 * f.zoom, top - text * 0.2), vec2(left + length * (0.05 + 0.95 * f.zoom), top + text * 0.5), look.text)
end

ui.onExclusiveHUD(function(mode)
  local busy, stage, progress, playing = director.busy()
  local filming = director.filming()
  if not busy or mode ~= 'replay' then return end
  local size = ui.windowSize()
  ui.drawRectFilled(vec2(0, 0), size, rgbm(0.02, 0.02, 0.025, 1))  -- the replay jumps around, which is not nice to look at
  local bar = math.max(48, size.y * 0.06)
  if (playing or filming) and director.picture then
    local s = director.picture:size()
    local scale = math.min(size.x / s.x, (size.y - bar) / s.y)
    local w, h = s.x * scale, s.y * scale
    ui.drawImage(director.picture, vec2((size.x - w) / 2, (size.y - bar - h) / 2), vec2((size.x + w) / 2, (size.y - bar + h) / 2))
    if filming then viewfinder(filming, (size.x - w) / 2, (size.y - bar - h) / 2, w, h) end
  else
    look.label('ZC Camcorder', bar * 0.8, 0, size.y * 0.36, size.x, bar, ui.Alignment.Center, look.text, true)
  end
  local gap = bar * 0.15
  if filming then
    local help = 'Click: record    Mouse: aim    Wheel: zoom    WASD: walk    Shift: run    C: down low    F: lock on/off    E: car    Left/Right: 5 s    R: back to the last take    Enter: done'
    look.label(help, math.min(bar * 0.34, size.x / 105), 0, size.y - bar, size.x, bar, ui.Alignment.Center, look.text)
    return true
  end
  local x, y, w, h = gap, size.y - bar + gap, size.x - bar * 3 - gap * 3, bar - gap * 2
  ui.drawRectFilled(vec2(x, y), vec2(x + w, y + h), look.button, h * 0.12)
  ui.drawRectFilled(vec2(x, y), vec2(x + w * math.min(1, progress), y + h), look.hover, h * 0.12)
  local endless = director.endless()
  local text = endless and string.format('%s  %d:%02d', stage, math.floor(endless / 60), math.floor(endless % 60)) or string.format('%s  %.0f%%', stage, progress * 100)
  look.label(text, h * 0.55, x, y, w, h, ui.Alignment.Center, look.text)
  if button('stopHud', endless and 'Stop and save' or 'Stop', x + w + gap, y, bar * 3, h, true) then
    if endless then director.finish() else director.stop() end
  end
  return true
end)

-- The window -------------------------------------------------------------------------------------------

local function homePage(x, y, w, h, gap)
  local row = (h - gap * 10) / 12
  local size = math.min(row * 0.42, w * 0.04)
  if button('make', 'Make my clip', x, y, w, row * 1.5, true, math.min(row * 0.7, w * 0.08)) then director.makeClip(current()) end
  y = y + row * 1.5 + gap
  local part = (w - gap) * 0.62
  if button('film', 'Be the cameraman', x, y, part, row, true) then director.film(current()) end
  if button('follow', settings.follow and 'Lock on: on' or 'Lock on: off', x + part + gap, y, w - part - gap, row, settings.follow) then settings.follow = not settings.follow end
  y = y + row + gap
  if button('helmet', 'Record the helmet cam', x, y, part, row, true) then director.helmet(current()) end
  if button('heads', 'Drivers turn heads', x + part + gap, y, w - part - gap, row, settings.heads) then settings.heads = not settings.heads end
  y = y + row + gap

  local message = director.message()
  look.label(message and message.text or 'Open a replay, let it play, and press the button.', size, x, y, w, row * 0.55, ui.Alignment.Start, look.text, message ~= nil)
  look.label(message and message.details or 'It finds the best moments and films them for you.', size * 0.8, x, y + row * 0.5, w, row * 0.5, ui.Alignment.Start, look.dim)
  y = y + row + gap

  settings.seconds = choice('seconds', { { 15, '15 seconds' }, { 30, '30 seconds' }, { 60, '60 seconds' } }, settings.seconds, x, y, w, row, gap) or settings.seconds
  y = y + row + gap
  settings.cameras = choice('cameras', { { 'mixed', 'All cameras' }, { 'helmet', 'Helmet cam' }, { 'incar', 'Helmet and car cams' } }, settings.cameras, x, y, w, row, gap) or settings.cameras
  y = y + row + gap
  local shape = choice('shape', { { false, 'Wide' }, { true, 'Vertical, for phones' } }, settings.vertical, x, y, w, row, gap)
  if shape ~= nil then settings.vertical = shape end
  y = y + row + gap
  local list = {}
  for i, l in ipairs(looks.list) do list[i] = { l.id, l.name } end
  settings.look = choice('look', list, settings.look, x, y, w, row, gap) or settings.look
  y = y + row + gap
  local half = (w - gap) / 2
  if button('date', 'Date stamp', x, y, half, row, settings.date) then settings.date = not settings.date end
  if button('tag', 'ZC Camcorder tag', x + half + gap, y, half, row, settings.tag) then settings.tag = not settings.tag end
  y = y + row + gap
  if button('microphone', 'Old camera sound', x, y, half, row, settings.microphone) then settings.microphone = not settings.microphone end
  if button('save', settings.save and 'Save video' or 'Only play it', x + half + gap, y, half, row, settings.save) then settings.save = not settings.save end
  y = y + row + gap
  local count = #director.takes()
  if director.clip() and button('back', 'Back to the last clip', x, y, count > 0 and half or w, row) then return 'clip' end
  if count > 0 and button('takes', 'Your takes', director.clip() and x + half + gap or x, y, director.clip() and half or w, row) then return 'takes' end
end

local function clipPage(clip, x, y, w, h, gap)
  local message = director.message()
  local rows = #clip.shots
  local row = math.min(44, (h - gap * 4) / (rows * 0.8 + 3))
  local size = math.min(row * 0.42, w * 0.04)
  look.label(message and message.text or 'Your clip', size * 1.1, x, y, w, row * 0.6, ui.Alignment.Start, look.text, true)
  look.label(message and message.details or '', size * 0.75, x, y + row * 0.5, w, row * 0.5, ui.Alignment.Start, look.dim)
  y = y + row + gap
  local each = math.min(row, (h - row * 3 - gap * 4) / rows)
  for i, s in ipairs(clip.shots) do
    local m = clip.moments[s.moment]
    look.label(string.format('%d. %s', i, shots.names[s.type]), size, x, y, w * 0.45, each, ui.Alignment.Start, look.text)
    look.label(string.format('%s, %.1f s', m.kind, s.to - s.from), size * 0.8, x + w * 0.42, y, w * 0.26, each, ui.Alignment.Start, look.dim)
    if button('angle' .. i, 'Another angle', x + w * 0.7, y + 1, w * 0.3, each - 2, false, size * 0.85) then
      director.anotherAngle(i)
      clip.changed = true
    end
    y = y + each
  end
  y = y + gap
  local half = (w - gap) / 2
  if button('again', clip.changed and 'Film it again with the changes' or 'Film it again', x, y, w, row, clip.changed == true, size) then
    clip.changed = false
    director.again(current())
  end
  y = y + row + gap
  if message and message.file and button('show', 'Show the video', x, y, half, row, false, size) then os.showInExplorer(message.file) end
  if button('home', 'New clip or settings', x + half + gap, y, half, row, false, size) then return 'home' end
end

--- What was filmed by hand.
local function takesPage(x, y, w, h, gap)
  local takes, message = director.takes(), director.message()
  if #takes == 0 then return 'home' end
  local row = math.min(44, (h - gap * 5) / (#takes * 0.8 + 4))
  local size = math.min(row * 0.42, w * 0.04)
  local moments, cuts = director.cut()
  local total = 0
  for _, m in ipairs(moments) do total = total + m.to - m.from end
  look.label(message and message.text or string.format('Your takes make a video of %.0f seconds', total), size * 1.1, x, y, w, row * 0.6, ui.Alignment.Start, look.text, true)
  look.label(message and message.details or string.format('%d shot%s. Film the same part again from another spot, and it cuts between them.', #cuts, #cuts == 1 and '' or 's'),
    size * 0.75, x, y + row * 0.5, w, row * 0.5, ui.Alignment.Start, look.dim)
  y = y + row + gap
  local each = math.min(row, (h - row * 4 - gap * 5) / #takes)
  for i, t in ipairs(takes) do
    local place = not t.mount and 'on foot' or t.mount.helmet and 'helmet cam' or t.mount.inside and 'passenger seat' or 'out of the window'
    look.label(string.format('Take %d, %s', i, place), size, x, y, w * 0.5, each, ui.Alignment.Start, look.text)
    look.label(string.format('%.1f s', t.to - t.from), size * 0.8, x + w * 0.52, y, w * 0.18, each, ui.Alignment.Start, look.dim)
    if button('remove' .. i, 'Remove', x + w * 0.7, y + 1, w * 0.3, each - 2, false, size * 0.85) then director.removeTake(i) return end
    y = y + each
  end
  y = y + gap
  local half = (w - gap) / 2
  if button('makeTakes', 'Make the video', x, y, w, row, true, size) then director.makeFromTakes(current()) end
  y = y + row + gap
  if button('filmMore', 'Film another take', x, y, half, row, false, size) then director.film(current()) end
  if button('recut', 'Cut it differently', x + half + gap, y, half, row, false, size) then director.cutDifferently() end
  y = y + row + gap
  if message and message.file and button('showTakes', 'Show the video', x, y, half, row, false, size) then os.showInExplorer(message.file) end
  if button('homeTakes', 'New clip or settings', x + half + gap, y, half, row, false, size) then return 'home' end
end

local page, lastClip, lastTakes = 'home', nil, 0

function script.windowMain()
  local size = ui.windowSize()
  local top = ui.getCursorY()  -- height of the title bar
  ui.drawRectFilled(vec2(0, top), size, look.back)
  if director.busy() then return end
  local gap = math.max(5, math.min(size.x, size.y) * 0.015)
  local x, y, w, h = gap * 2, top + gap * 2, size.x - gap * 4, size.y - top - gap * 4
  local clip = director.clip()
  if clip ~= lastClip then page, lastClip = clip and 'clip' or 'home', clip end
  local count = #director.takes()
  if count ~= lastTakes then page, lastTakes = count > 0 and 'takes' or 'home', count end
  if page == 'takes' then
    page = takesPage(x, y, w, h, gap) or page
  elseif page == 'clip' and clip then
    page = clipPage(clip, x, y, w, h, gap) or page
  else
    page = homePage(x, y, w, h, gap) or page
  end
end
