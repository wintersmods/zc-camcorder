-- The picture styles. A picture is made in two steps: a small one with the focus and colours of the camera, with the
-- date on it, and then the tape or the screen that shows it.

local looks = {}

-- lines: picture height in pixels. blur: how soft it is, in pixels. colour: how far colours run, in pixels.
looks.list = {
  { id = 'tape', name = '90s tape', microphone = true, lines = 480, colour = 9, saturation = 1.15, contrast = 1.12, lift = 0.035,
    tint = rgb(1.03, 1, 0.94), noise = 0.075, tape = 1, smear = 0.55, sharpen = 0.8, stamp = rgbm(1, 1, 1, 0.95) },
  { id = 'digicam', name = '2003 digicam', microphone = true, lines = 600, colour = 3, saturation = 1.25, contrast = 1.2, lift = 0.01,
    tint = rgb(0.97, 1, 1.05), noise = 0.05, tape = 0, smear = 0.35, sharpen = 1.6, stamp = rgbm(1, 0.55, 0.1, 0.95) },
  { id = 'night', name = 'Night vision', microphone = true, lines = 480, colour = 0, saturation = 0, contrast = 1.05, lift = 0.05,
    tint = rgb(0.45, 1.15, 0.5), noise = 0.16, tape = 0.45, smear = 0.6, sharpen = 0.5, gain = 2.6, stamp = rgbm(1, 1, 1, 0.95) },
  { id = 'clean', name = 'Clean', microphone = false, stamp = rgbm(1, 1, 1, 0.85) }
}

-- Not in the list: they come with the dash cam and the helmet cam.
looks.dashcam = { id = 'dashcam', name = 'Dash cam', microphone = true, fps = 30, lines = 900, saturation = 0.88, contrast = 1.22, lift = 0.025,
  tint = rgb(0.97, 1.01, 1), gain = 1.1, bend = 0.3, fringe = 0.006, sharpen = 1.5, squares = 1, glass = 0.05, noise = 0.035, dark = 0.55, soft = 0,
  wobble = 0 }
looks.helmet = { id = 'helmet', name = 'Helmet cam', microphone = true, fps = 30, lines = 600, saturation = 0.85, contrast = 1.12, lift = 0.05,
  tint = rgb(1.03, 1, 0.95), gain = 1.35, bend = 0.44, fringe = 0.006, sharpen = 1.2, squares = 0.75, glass = 0, noise = 0.075, dark = 0.5, soft = 0.7,
  wobble = 0.0012 }

local FONT = 'VCR OSD Mono:' .. ac.getFolder(ac.FolderID.ExtRoot) .. '/lua/pp-filters/vhs/vcr_osd_mono.ttf'

local small, lights

local camera = {
  textures = { txInput = 'dynamic::screen' },
  values = { gFrom = vec2(), gSize = vec2(1, 1), gTexel = vec2(), gBlur = 0, gGain = 1, gContrast = 1, gLift = 0, gSaturation = 1, gTint = rgb(1, 1, 1) },
  shader = [[
    float4 main(PS_IN pin) {
      float2 uv = gFrom + pin.Tex * gSize;
      float3 c = 0;
      float sum = 0;
      for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float w = exp(-(x * x + y * y) * 0.35);
        c += txInput.SampleLevel(samLinearSimple, uv + float2(x, y) * gTexel * (0.3 + gBlur * 2.5), 0).rgb * w;
        sum += w;
      }
      c = saturate(c / sum);
      c = 1 - pow(1 - c, gGain);
      float l = dot(c, float3(0.299, 0.587, 0.114));
      c = lerp(l, c, gSaturation) * gTint;
      c = (c - 0.5) * gContrast + 0.5;
      return float4(saturate(c * (1 - gLift) + gLift), 1);
    }]]
}

-- Bright lights in each column, for the streaks that old camera chips drew above and below headlights.
local columns = {
  textures = { txInput = false },
  values = {},
  shader = [[
    float4 main(PS_IN pin) {
      float3 c = 0;
      for (int i = 0; i < 60; i++) {
        float3 s = txInput.SampleLevel(samLinearSimple, float2(pin.Tex.x, (i + 0.5) / 60), 0).rgb;
        c += s * saturate((min(s.r, min(s.g, s.b)) - 0.95) * 20);
      }
      float bright = max(c.r, max(c.g, c.b));
      return float4(saturate(c / 7) * saturate((16 - bright) / 8), 1);  // a white sky is not a lamp
    }]]
}

local playback = {
  textures = { txInput = false, txLights = false },
  values = { gTexel = vec2(), gLines = 480, gTime = 0, gColour = 1, gNoise = 0, gTape = 0, gSmear = 0, gSharpen = 0, gCut = 0 },
  shader = [[
    float rand(float2 p) { p = frac(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return frac(p.x * p.y); }
    float3 toYiq(float3 c) { return float3(dot(c, float3(0.299, 0.587, 0.114)), dot(c, float3(0.596, -0.274, -0.322)), dot(c, float3(0.211, -0.523, 0.312))); }
    float3 toRgb(float3 c) { return float3(dot(c, float3(1, 0.956, 0.621)), dot(c, float3(1, -0.272, -0.647)), dot(c, float3(1, -1.106, 1.703))); }
    float3 get(float2 uv) { return toYiq(txInput.SampleLevel(samLinearSimple, uv, 0).rgb); }
    float4 main(PS_IN pin) {
      float2 uv = pin.Tex;
      float field = floor(gTime * 59.94);
      float row = floor(uv.y * gLines);

      // The tape: lines that don't quite line up, a noisy strip at the bottom, and a band of damage now and then
      float wobble = (rand(float2(row * 0.137, frac(field * 0.0137))) - 0.5) * 0.7 + sin(uv.y * 9 + gTime * 2.3) * 0.5;
      float bottom = saturate((uv.y - 0.978) / 0.022);
      wobble += bottom * (22 + 18 * rand(float2(row * 0.31, frac(field * 0.071))));
      float event = rand(float2(floor(gTime * 0.7) * 0.173, 0.37));
      float bandY = frac(gTime * 0.7) * 1.4 - 0.2;
      float band = event > 0.72 ? smoothstep(0.05, 0, abs(uv.y - bandY)) : 0;
      band = max(band, gCut * smoothstep(0.35, 0, abs(uv.y - 0.5 - 0.4 * sin(gTime * 31))));
      wobble += band * (rand(float2(row * 0.71, frac(field * 0.053))) - 0.3) * 26;
      uv.x += wobble * gTape * gTexel.x;

      float3 c = get(uv);
      float2 d = float2(gTexel.x, 0);
      float around = (get(uv - d * 1.6).x + get(uv + d * 1.6).x) * 0.5;
      c.x += (c.x - around) * gSharpen;

      // Colours have less detail than brightness, and sit a little to the right
      if (gColour > 0) {
        float2 q = 0;
        for (int i = -4; i <= 4; i++) q += get(uv + d * (i * 0.25 - 0.3) * gColour).yz;
        c.yz = q / 9;
      }

      float2 grain = float2(floor(pin.Tex.x / gTexel.x * 0.6), row);
      float n = rand(grain * 0.0131 + frac(field * 0.0719)) - 0.5;
      float n2 = rand(floor(grain * float2(0.12, 0.5)) * 0.0173 + frac(field * 0.0371)) - 0.5;
      c.x += n * gNoise * (1.25 - c.x);
      c.yz += float2(n2, -n) * gNoise * 0.35 * min(1, gColour);

      // Dropouts: short white dashes
      float dash = rand(float2(floor(pin.Tex.x * 14 + rand(float2(row * 0.219, 0.71))) * 0.091 + row * 0.0173, frac(field * 0.0291)));
      c.x += gTape * (dash > 0.9995 - band * 0.12 - bottom * 0.2 ? 0.5 : 0);

      float3 o = toRgb(c);
      o += txLights.SampleLevel(samLinearSimple, float2(uv.x, 0.5), 0).rgb * gSmear;
      float2 v = pin.Tex - 0.5;
      o *= 1 - dot(v, v) * 0.35;
      return float4(saturate(o), 1);
    }]]
}

-- A small wide plastic lens, too much sharpening, and a file that is squeezed hard. For the dash cam and the helmet cam.
local dash = {
  textures = { txInput = false },
  values = { gTexel = vec2(), gTime = 0, gAspect = 1, gBend = 0, gFringe = 0, gSharpen = 0, gSquares = 0, gGlass = 0, gNoise = 0, gDark = 0,
    gSoft = 0, gWobble = 0 },
  shader = [[
    float rand(float2 p) { p = frac(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return frac(p.x * p.y); }
    float2 lens(float2 uv, float more) {
      float2 d = uv - 0.5;
      float2 a = d * float2(gAspect, 1);
      float r = dot(a, a) / (0.25 * (gAspect * gAspect + 1));
      return 0.5 + d * (1 - gBend + (gBend + more) * r - more);
    }
    float3 get(float2 uv) {
      return float3(txInput.SampleLevel(samLinearSimple, lens(uv, gFringe), 0).r, txInput.SampleLevel(samLinearSimple, lens(uv, 0), 0).g,
        txInput.SampleLevel(samLinearSimple, lens(uv, -gFringe), 0).b);
    }
    float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }
    float4 main(PS_IN pin) {
      float2 uv = pin.Tex;
      uv.x += (sin(uv.y * 7 + gTime * 83) + sin(uv.y * 13 - gTime * 131) * 0.6) * gWobble;  // the picture is read line by line while the camera shakes
      float2 mid = (uv - 0.5) * float2(gAspect, 1);
      float corner = dot(mid, mid) / (0.25 * (gAspect * gAspect + 1));  // 1 in the corners
      float2 px = gTexel * (1.4 + gSoft * corner * 3.2);
      float3 c = get(uv);
      float3 around = (get(uv + float2(px.x, 0)) + get(uv - float2(px.x, 0)) + get(uv + float2(0, px.y)) + get(uv - float2(0, px.y))) / 4;
      float edge = abs(luma(c) - luma(around));
      c = lerp(c, around, gSoft * saturate(corner * 1.1));
      c += (luma(c) - luma(around)) * gSharpen;

      // Squares of 8 by 8 lose what is hard to see
      float2 block = (floor(uv / gTexel / 8) + 0.5) * 8 * gTexel;
      float2 q = gTexel * 2;
      float3 flat = (get(block + q) + get(block - q) + get(block + float2(q.x, -q.y)) + get(block + float2(-q.x, q.y))) / 4;
      float detail = saturate(max(edge, abs(luma(c) - luma(flat)) * 0.6) * 16);
      float3 rough = lerp(c, flat, 0.62 * gSquares * (1 - detail));
      rough += (flat - luma(flat)) * 0.45 + luma(rough) - rough + (rough - luma(rough)) * 0.55;  // colours only have the detail of the squares

      // The dashboard shows a little in the glass
      float glass = smoothstep(0.35, 0.55, uv.y) * smoothstep(0.92, 0.7, uv.y);
      rough += get(float2(uv.x, 1 - (uv.y - 0.35) * 0.3)) * gGlass * glass;
      rough += (rand(floor(uv / gTexel) * 0.0131 + frac(floor(gTime * 30) * 0.0719)) - 0.5) * gNoise * (1 - saturate(luma(rough)) * 0.75);
      float2 d = (uv - 0.5) * float2(gAspect, 1) / gAspect;
      rough *= 1 - saturate(smoothstep(0.12, 0.42, dot(d, d)) * gDark);
      return float4(saturate(rough * 1.08), 1);
    }]]
}

local function dashText(target, look, options)
  local size, car = target:size(), options.car
  local small = math.min(size.x, size.y) * 0.032
  local margin, y = small * 0.8, size.y - small * 1.9
  local function text(value, align, y)
    local from, to = vec2(margin, y), vec2(size.x - margin, y + small * 1.5)
    for _, o in ipairs({ vec2(-1, -1), vec2(1, -1), vec2(-1, 1), vec2(1, 1) }) do
      o = vec2(o.x * small * 0.06, o.y * small * 0.06)
      ui.dwriteDrawTextClipped(value, small, from + o, to + o, align, ui.Alignment.Start, false, rgbm(0, 0, 0, 0.9))
    end
    ui.dwriteDrawTextClipped(value, small, from, to, align, ui.Alignment.Start, false, rgbm(1, 1, 1, 1))
  end
  target:update(function()
    ui.pushDWriteFont('Arial;Weight=Bold')
    if options.date then
      local place = string.format('%s%.5f  %s%.5f', car.place.x < 0 and 'S' or 'N', math.abs(car.place.x), car.place.y < 0 and 'W' or 'E', math.abs(car.place.y))
      local time = os.date('!%Y/%m/%d  %H:%M:%S', math.floor(car.time))
      local speed = string.format('%d KM/H', math.floor(car.speed + 0.5))
      if size.x > size.y then
        text(time .. '     ' .. speed .. '     ' .. place, ui.Alignment.Start, y)
      else
        text(time .. '     ' .. speed, ui.Alignment.Start, y - small * 1.4)
        text(place, ui.Alignment.Start, y)
      end
    end
    if options.tag > 0 or options.date then text('ZC DASHCAM', ui.Alignment.End, y) end
    ui.popDWriteFont()
  end)
end

--- Date and time as an old camera would show them. The year is put back to when the camera was new.
local function dateText(look)
  local date = os.date('*t', ac.getSim().timestamp)
  local hour = (date.hour + 11) % 12 + 1
  local half = date.hour < 12 and 'AM' or 'PM'
  if look.id == 'digicam' then return string.format('2003/%02d/%02d %02d:%02d', date.month, date.day, date.hour, date.min) end
  if look.id == 'clean' then return string.format('%04d.%02d.%02d %02d:%02d', date.year, date.month, date.day, date.hour, date.min) end
  local months = { 'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC' }
  return string.format('%s %2d:%02d\n%s.%2d 1997', half, hour, date.min, months[date.month], date.day)
end

local function drawText(canvas, look, options)
  local size = canvas:size()
  local unit = math.min(size.x, size.y)
  local font = unit * 0.052
  local margin = unit * 0.075
  local function text(value, x, y, w, align, colour)
    local offset = vec2(font * 0.07, font * 0.07)
    ui.dwriteDrawTextClipped(value, font, vec2(x, y) + offset, vec2(x + w, y + font * 2.8) + offset, align, ui.Alignment.Start, false, rgbm(0, 0, 0, 0.6))
    ui.dwriteDrawTextClipped(value, font, vec2(x, y), vec2(x + w, y + font * 2.8), align, ui.Alignment.Start, false, colour)
  end
  canvas:update(function()
    ui.pushDWriteFont(FONT)
    if options.date then
      local date = dateText(look)
      local lines = date:find('\n') and 2 or 1
      local right = look.id == 'digicam'
      text(date, margin, size.y - margin - font * 1.2 * lines, size.x - margin * 2, right and ui.Alignment.End or ui.Alignment.Start, look.stamp)
    end
    if options.tag > 0 then
      text('ZC CAMCORDER', margin, margin, size.x - margin * 2, ui.Alignment.End, rgbm(1, 1, 1, 0.95 * options.tag))
    end
    ui.popDWriteFont()
  end)
end

--- Draws the scene into the target. options: time in seconds, blur and cut from 0 to 1, date (true to show it), tag from 0 to 1,
--- car for the dash cam: speed in km/h, place (latitude and longitude) and time in seconds since 1970
function looks.draw(target, look, options)
  local size = target:size()
  local window = ac.getSim().windowSize
  local wide = window.x / window.y / (size.x / size.y)  -- the middle is used if the window has another shape
  local v = camera.values
  v.gSize = vec2(math.min(1, 1 / wide), math.min(1, wide))
  v.gFrom = (vec2(1, 1) - v.gSize) / 2
  local words = options.date or options.tag > 0
  if look.id == 'clean' then
    v.gTexel, v.gBlur, v.gGain, v.gContrast, v.gLift, v.gSaturation, v.gTint = vec2(), 0, 1, 1, 0, 1, rgb(1, 1, 1)
    target:updateWithShader(camera)
    if words then drawText(target, look, options) end
    return
  end

  local lines = size.x > size.y and look.lines or math.floor(look.lines * 16 / 9 + 0.5)
  local s = vec2(math.floor(lines * size.x / size.y + 0.5), lines)
  if not small or small:size() ~= s then
    if small then small:dispose() lights:dispose() end
    small = ui.ExtraCanvas(s)
    lights = ui.ExtraCanvas(vec2(math.floor(s.x / 2), 4))
  end
  v.gTexel = vec2(v.gSize.x / s.x, v.gSize.y / s.y)
  v.gBlur, v.gGain, v.gContrast, v.gLift, v.gSaturation, v.gTint = options.blur, look.gain or 1, look.contrast, look.lift, look.saturation, look.tint
  small:updateWithShader(camera)
  if look.bend then
    dash.textures.txInput = small
    dash.values.gTexel, dash.values.gTime, dash.values.gAspect = vec2(1 / s.x, 1 / s.y), options.time % 1000, s.x / s.y
    local d = dash.values
    d.gBend, d.gFringe, d.gSharpen, d.gSquares, d.gGlass, d.gNoise = look.bend, look.fringe, look.sharpen, look.squares, look.glass, look.noise
    d.gDark, d.gSoft, d.gWobble = look.dark, look.soft, look.wobble * math.min(1, options.car.speed / 120)
    target:updateWithShader(dash)
    if look == looks.dashcam then
      if words then dashText(target, look, options) end
    elseif options.tag > 0 then
      drawText(target, look, { date = false, tag = options.tag, time = options.time })
    end
    return
  end
  columns.textures.txInput = small
  lights:updateWithShader(columns)
  if words then drawText(small, look, options) end

  playback.textures.txInput, playback.textures.txLights = small, lights
  local p = playback.values
  p.gTexel, p.gLines, p.gTime = vec2(1 / s.x, 1 / s.y), lines, options.time % 1000
  p.gColour, p.gNoise, p.gTape, p.gSmear, p.gSharpen, p.gCut = look.colour, look.noise, look.tape, look.smear, look.sharpen, options.cut
  target:updateWithShader(playback)
end

return looks
