-- Steps through the replay and notes where the cars are, much faster than playing it.

local scan = {}

local function carState(index)
  local car = ac.getCar(index)
  if not car or not car.isActive then return nil end
  return { pos = car.position:clone(), look = car.look:clone(), up = car.up:clone() }
end

--- Frames are replay frames and can have a fraction. Cars is a list of car indices.
--- Returns a function to call once per game frame. It returns how far along it is, and the samples when done.
function scan.start(frames, cars, lag)
  local set, read, wait = 0, 0, 0
  local samples = {}
  return function()
    wait = wait + 1
    if wait > lag then  -- what is on screen now was asked for this many game frames ago
      read = read + 1
      local sample = { frame = frames[read], cars = {} }
      for _, i in ipairs(cars) do sample.cars[i] = carState(i) end
      samples[read] = sample
      if read == #frames then return 1, samples end
    end
    set = math.min(set + 1, #frames)
    ac.setReplayPosition(math.floor(frames[set]), frames[set] % 1)
    return read / #frames
  end
end

--- Finds out how many game frames it takes until the cars have moved to a new replay position.
--- Returns a function to call once per game frame, which returns the number when it is known.
function scan.measureLag(car, frameCount)
  local spots = { 0.1, 0.5, 0.9, 0.3, 0.7 }
  local at, count, before = 1, 0, nil
  local function go() ac.setReplayPosition(math.floor(frameCount * spots[at]), 0) end
  go()
  return function()
    count = count + 1
    local pos = ac.getCar(car).position
    if before and before:distance(pos) > 4 then return count end
    if count >= 15 then  -- has settled here: try the next place
      at = at + 1
      if at > #spots then return 2 end  -- the car hardly moves in this replay
      before, count = pos:clone(), 0
      go()
    end
    return nil
  end
end

return scan
