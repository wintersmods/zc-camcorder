# How ZC Camcorder works

## Make my clip

One press in a replay gives a finished video. The app, not the player, picks the moments, the camera spots and the cuts.

1. **Scan** (`scan.lua`): steps through the whole replay quickly and notes where every car is, then again in detail for the chosen moments.
2. **Moments** (`moments.lua`): scores angle, speed, cornering, tandems, overtakes and near misses, and picks the best windows. Shown in the order they happened.
3. **Shots** (`shots.lua`): splits each moment into shots of 2.5 to 5 seconds and finds a camera spot for each: roadside, guardrail, chase car or passenger. Spots need ground to stand on, a clear view and a safe distance from the cars.
4. **Camera operator** (`operator.lua`): works out the hand-held aim, late zoom and shake ahead of time, so the same shot always comes out the same.
5. **Play and record** (`director.lua`, `recorder.lua`): the replay plays at normal speed, so smoke and sound are right. Recording holds while it jumps to the next moment.
6. **Looks** (`looks.lua`): 90s tape, 2003 digicam, night vision and clean.

"Another angle" gives one shot a new camera and keeps the others; the clip is then made again.
If recording doesn't work on a PC, the clip can still be played on screen and recorded with OBS.

## Asked by another app (`request.lua`)

My Touge app keeps the replay of a big win and lets the player turn it into a clip. It starts the game with that replay and leaves `request.json` next to this app. The clip then makes itself with the player's own look, `result.json` says what came of it, and the game closes. If something fails the game stays open, so the message can be read.

- The request is only taken if it names the replay that is open, and it is deleted right away. Opening the replay again later doesn't start anything.
- It waits until the replay plays at normal speed.
- With `finish`, the last race in the replay is looked up: all cars stand still for more than 1.5 s, and that many seconds after they leave is the finish. One moment ends 2 s after it. The others are picked as usual.
- An overtake counts as a moment of its own: another car within 25 m goes from clearly in front to clearly behind, or the other way round.

## Be the cameraman (`cameraman.lua`)

The player walks around in the replay, or rides along in a car, and films with mouse and keyboard or a gamepad. The app adds the weight of the hands, their shaking, the slow zoom and the search for focus. "Lock on" follows the car nearest to the middle of the picture.

A take is the movement of the camera, not a video. Takes of the same part of the replay are cut together, changing every few seconds, and the result is played and recorded like a clip. So takes can be removed, cut differently or given another look without filming again.

## Heads (`heads.lua`)

Works out where each driver looks. The angle between where the car points and where it goes says how much it is drifting. In a drift the driver looks to where the car will be in about 0.75 seconds, on grip about 1.7 seconds. That place comes from the scan of the replay, else from the racing line of the track, else from how the car is turning. The head follows like a real one, with some lean from the forces. The same movement turns the neck of the driver models, so outside cameras show it. If a driver model can't be turned, only that part is left out.

Left for later: near misses with walls, picture-by-picture rendering (smoke has to be checked first).

## Dash cam

Fixed inside the windscreen, found with rays against the car model from low to high until the mirror or the roof is in the way. Its look is not in the list of looks, because it comes with the camera: `looks.dashcam` bends the picture like a cheap wide lens, sharpens it too much and drops detail in 8 by 8 squares. The clock starts at the time in the replay and runs with it.

The screen that covers the game while recording gives no clicks to `ui` buttons, so its stop button checks the mouse itself. Enter stops it too.

## Helmet cam

The camera hangs on the neck bone of the driver model, 31 cm to the passenger's side and level with the temple. All the driver models I measured share one skeleton, and their helmets are at most 13.1 cm wide on each side. The game draws nothing within 10 cm of the camera (measured), and from that spot no visible part of a helmet is that close, so it doesn't get cut open.

The app sets the whole direction of the neck, because the game turns it a little by itself. The game gives places of nodes in the world from one frame ago (measured: 0.98 frames over 1500 frames, off by less than a millimetre), which put the camera behind the head at speed. So the place of the neck goes into the car as it was a frame ago and out of the car as it is now.

The game also uses a camera one frame after it gets it. So every camera in a car is put where the car will be in the next frame (`goAlong`), or it would sit behind its place, by 12 cm at 70 km/h.

If the model can't turn its head, the camera goes by the driver's eyes. `looks.helmet` comes with it whenever a clip has no cameras outside of the car, and the game's field of view is wider then to make up for the lens.
