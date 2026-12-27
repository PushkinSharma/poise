# Poise

A macOS menu bar app that watches your posture through the camera and nudges you when a bad habit sets in: slouching, head forward, mouth open, uneven or tense shoulders.

Everything runs on this Mac. Frames are analyzed in memory and never sent anywhere. The only pictures saved are the posture photos described below, which you can turn off.

## Install

Requires Apple's command line developer tools and an Apple silicon Mac on macOS 14 or later.

```sh
make install
open ~/Applications/Poise.app
```

Allow the camera and notifications, then click **Calibrate** and sit the way you want to sit for about 8 seconds. Turn on **Open at login** in Settings.

If you also use a second screen, such as a laptop below a monitor, look at it and click **Add Second Screen**. Looking down then isn't mistaken for slouching, and hunching over the laptop is still caught. The app picks the right screen from the direction of your head.

Mouth alerts work straight away. Posture alerts need the calibration, which is stored per camera and picture size. Recalibrate when you change your chair, desk or laptop position.

## What it looks for

| Habit | Signal compared with your calibration | Default delay |
|---|---|---|
| Slouching | Eyes sank by about 4 cm or more | 20 s |
| Head forward | Face moved about 8 cm or more towards the screen, more if the shoulders came along | 20 s |
| Mouth open | Steady gap between the inner lips | 10 s |
| Uneven or tense shoulders | Shoulder line or head tilted, or shoulders closer to the eyes while the head stays put | 30 s |

Distances use the gap between your pupils as a ruler, so they are approximate. Shoulders may be out of frame: slouching, head forward and mouth open still work.

## What it ignores

- Looking away from your calibrated screens, or down at a desk or phone
- Talking, yawning, smiling, and hands near the mouth
- Reclining, or pulling your chair in a little
- Small screen tilts, cancelled out with the MacBook's lid angle sensor. After a tilt of more than 8° it asks you to recalibrate.
- Any time the microphone is in use, which usually means a call (optional)
- Time when the screen is locked or asleep. The camera turns off too.

One episode gives one alert, then a reminder after 3 minutes and another after 10 more. Then it stays silent until you sit well again.

## Teach it your postures

**My Postures** in the menu collects small photos of how you sit, with the app's opinion. Mark each **Good** or **Bad**, and your answer overrules the measurements whenever you sit like that again.

- **Capture Posture** takes a photo after 5 seconds, so you can get into position.
- Postures you return to at least four times, at least a minute apart, are photographed automatically. Turn this off in the same window.

Photos are kept in `~/Library/Application Support/Poise/Postures` until you delete them. Examples are stored relative to your calibration, so they survive recalibrating.

## Mouth trend

**Mouth Trend** in the menu shows how often your mouth rested open, per day for the last 30 days, and how the last 7 days compare with the 7 before. Each camera check counts once. It covers time at your desk, not sleep, and it sees an open mouth, not how you breathe.

## Battery

The camera switches on for about 2 seconds every 30 seconds, so its green light blinks. It stays on longer only while something looks wrong, and stays off during calls. Between checks the app does nothing. Expect a posture alert roughly 20 to 50 seconds after you start slouching, and brief lapses between checks to go unnoticed.

Settings has other intervals, including always on. Live View and calibration keep the camera on while open.

## When an alert is wrong

Click **False Alarm** on the notification. That makes that one habit 20% more tolerant, up to double. Settings shows how far each habit has been loosened and lets you reset it. If a habit is wrong all the time, recalibrate first.

**Live View** in the menu shows the camera picture with everything being tracked: face, eyes, lips, shoulders, hands and any other joints in view. Whatever is flagged turns orange with a label. Dashed lines mark your calibrated eye and shoulder height. Beside it are the scores against their thresholds, why something isn't being counted, and a log of past alerts with times.

## Development

```sh
make test    # simulated scenarios, no camera needed
make run     # build and open without installing
/private/tmp/PoiseBuild/Poise.app/Contents/MacOS/Poise --analyze good.jpg bad.jpg
```

`--analyze` scores photos against the first one.

- `Sources/Core` decides when to alert. It has no camera, clock or UI, so `Tests` can replay hours of posture in moments. Tolerances are constants at the top of `PostureScorer` and `MouthScorer`.
- `Sources/App` holds the camera, Vision, notifications and UI.

Builds go to `/private/tmp/PoiseBuild` because File Provider attaches metadata to app bundles in this folder, which breaks code signing. The signature is pinned to the bundle ID so the camera permission survives rebuilds. The trade-off is that another locally signed app claiming the same ID would inherit that permission.
