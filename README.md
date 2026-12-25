# ZC Camcorder

Turns an Assetto Corsa replay into a finished video that looks like a mate filmed it.

**Early version (0.7.0).** It records and saves videos with sound on my PC, but I'm still trying things out, so expect some rough edges.

## What it does

**Make my clip** is one button. It watches the replay, finds the best moments (big angles, close tandems, overtakes, near misses, fast corners), films them and cuts them together. The cameras are by the roadside, low by the guardrail, in the chase car, on the driver's helmet and in the passenger seat. If you don't like a shot, press **Another angle** next to it and film the clip again.

**Be the cameraman** puts the camera in your hands. Walk around in the replay or ride along in a car, and film with the mouse and keyboard or a gamepad. Film the same run a few times from different spots and it cuts your takes together.

**Record helmet cam** is one long shot from the driver's helmet, with no cuts, for a full run. It records from where the replay is until you press **Stop and save** or Enter, or for 1, 3 or 10 minutes if you pick a length. If you pause the replay, the recording waits too. The camera is stuck to the side of the helmet, so you might see a bit of its edge, and the picture looks like it came from one of those tiny helmet cams: wide lens, dark and soft corners, colour fringes, noise and shake.

**Record dash cam** does the same from a camera stuck to the windscreen, and the video looks like it came off a real dash cam: wide lens, 30 fps, squeezed picture, and the date, time, speed and GPS position along the bottom. Pick **Dash cam** for Make my clip to get only the best moments that way.

The drivers turn their heads by themselves. In a drift they look where the car is going, and on grip they look further along the line. You see it in the helmet cam, and on the driver from the other cameras. Switch **Heads turn** off if you don't want it.

- 15, 30 or 60 seconds for Make my clip
- Pick the cameras for Make my clip: all of them, only the helmet cam, the helmet cam swapping with cameras fixed inside the car, or only the dash cam
- Wide (1920x1080) or vertical (1080x1920), 60 fps
- Four looks: 90s tape, 2003 digicam, night vision and clean
- Date stamp, old camera sound and a small ZC Camcorder tag, all optional
- Records the video and the game's sound by itself, so you don't need OBS. Switch **Save video** off if you'd rather record it yourself

## What you need

- Assetto Corsa on PC with [Custom Shaders Patch](https://acstuff.club/patch/). I'm building it on 0.3.1
- Windows 11, or a recent version of Windows 10
- A monitor. It isn't made for VR

## Install

Copy the `apps` folder into your `assettocorsa` folder. Open a replay, let it play at normal speed, and open **ZC Camcorder** from the app bar on the right. Videos go to `Videos\ZC Camcorder`.

To update, close the game and copy the new `apps` folder over the old one.

## Filming by hand

| | Keyboard and mouse | Gamepad |
|---|---|---|
| Start and stop a take | Click or Space | A |
| Aim | Mouse | Right stick |
| Zoom | Wheel | Triggers |
| Walk, run | WASD, Shift | Left stick, press it |
| Lock on to cars, on or off | F | RB |
| Get down low | C | B |
| Passenger seat, out of the window, helmet cam, on foot | E | X |
| Back to the last take | R | Y |
| 5 seconds back or forward | Left, Right | D-pad |
| Done | Enter | Start |

**Lock on** makes the camera follow the car you're pointing at. Switch it off, before or while filming, and nothing steers the shot but you. On the helmet cam it turns the driver's head for you.

## For other apps

Another program can ask for a clip: it starts the game with a replay and leaves a small `request.json` in the app's folder. ZC Camcorder films that replay by itself, writes `result.json` and can close the game afterwards. The fields are explained at the top of `request.lua`.

## If something is wrong

The recorder writes a log to `%TEMP%\ZCCamcorder.log`. Please include it if you report a problem, with the message the app shows.

## How it works

The app is written in Lua. Lua can't write video files, so a small helper, `ZCCamcorder.exe`, does that. It takes the finished pictures from the graphics card, records only the game's sound, and closes itself with the game. It doesn't use the internet. The full source is in `helper`, and [DESIGN.md](DESIGN.md) explains the parts.

## Building the helper

On Linux with `g++-mingw-w64-x86-64-posix` installed:

    sh helper/build.sh

## Tests

    luajit tests/test_clip.lua apps/lua/ZCCamcorder tests
    luajit tests/test_cameraman.lua apps/lua/ZCCamcorder tests
    luajit tests/test_helmet.lua apps/lua/ZCCamcorder tests
    luajit tests/test_request.lua apps/lua/ZCCamcorder tests

They run the app in a small stand-in for the game.
