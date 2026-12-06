# Posture

A small macOS menu bar app that watches how you sit through the built-in camera and tells you when you've been sitting badly for a while.

<p align="center"><img src="shots/notice.gif" alt="The five checks are listed under Check, and the two setups, Laptop and With a monitor, under Setup. The animation shows two combinations, lighting one of each. 1. Leaning in, on the laptop: seen from the side, a sketch of a person at a laptop leans in toward the screen. 2. Leaning to one side, with a monitor: seen from behind, the person faces a monitor with the laptop and its camera in front of it, and leans to one side. Each time, the notice naming the problem appears at the top of the screen they are looking at; when they sit up it turns green, says That's better, and goes away. The screens are mock-ups showing the app's real notice" width="80%"></p>

## What it checks

- Leaning in toward the screen
- Slouching
- Head pushed forward, when the camera sees you from the side
- Head tilted down
- Leaning to one side, when the camera faces you

It works in two setups:

- A MacBook on its own, where the camera faces you
- A MacBook with an external monitor, the MacBook in front of the monitor (the camera faces you) or beside it (the camera sees you from the side)

The animation above shows two of the combinations.

A problem counts once it has lasted 10 seconds. A notice appears after 20 seconds of poor posture
within a minute, at most once every three minutes. When you sit up it turns green and says "That's
better" for 2 seconds, then goes away. Checks stop while
you're away, the screen is locked or asleep, or the lid is closed. **Pause** in the menu stops them
until you resume.

Click the menu bar icon to see the camera picture next to how each check reads (only shown, never saved).
Right-click or Control-click it for the menu: Pause, Calibrate, Settings, Open at Login and Quit.

## How it works

<p align="center"><img src="shots/how-it-works.svg" alt="The built-in camera feeds Apple Vision: face, body pose and your outline. Posture compares them with your calibration, confirms the problem lasts, and shows a notice. Everything runs on your Mac" width="60%"></p>

Close to the camera, Vision's body pose often finds no body. So with the camera in front of you,
your shoulders come from your outline (Vision's person segmentation); from the side, from body pose
on the picture shrunk to half size, where it finds you far more often.

While checking, Posture uses about 8–9% of one CPU core (measured on an M3 MacBook Air). We also
tried Vision's 3D body pose (`VNDetectHumanBodyPose3DRequest`): it used 19–29% of a core and its
memory kept growing, so Posture stays with 2D.

## Install

Needs macOS 14 or later and a Mac with a built-in camera.

```bash
scripts/build-app.sh --install
open ~/Applications/Posture.app
```

## Calibrate

On first launch Posture asks for the camera and opens the calibration window. Sit upright at
your usual distance, about an arm's length away, look at the screen you use most, and press
**Calibrate**. Each setup is calibrated once and picked up automatically. With the MacBook beside
a monitor, press **Add Another Screen** while looking at the other screen.

On MacBooks that report their lid angle, Posture corrects for it, so after calibrating once you can
open the screen to any angle. This assumes the MacBook sits level; a new chair height or a laptop
stand needs a new calibration.

## License

MIT. See [LICENSE](LICENSE).
