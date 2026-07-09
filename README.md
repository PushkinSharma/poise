# Habit Monitor

A personal macOS menu bar app that watches the camera locally and nudges you when habits slip — mouth open, forward head / slouching, tensed or uneven shoulders, and rounded shoulders.

Everything runs on-device. Frames are not saved, uploaded, or sent anywhere.

## Build

Requires Apple's command line developer tools (`swift --version` should work).

```sh
make build
```

The app bundle is created at:

```text
/private/tmp/FaceMonitorBuild/FaceMonitor.app
```

The build output lives outside this workspace because macOS File Provider can attach metadata to `.app` bundles here, which breaks strict code-signature verification.

## Run

```sh
make run
```

macOS will ask for camera permission the first time. Notifications may also ask for permission.

## Install for daily use

```sh
make install
open ~/Applications/FaceMonitor.app
```

To start it automatically, open **System Settings > General > Login Items** and add `~/Applications/FaceMonitor.app`.

## First-time posture setup

1. Open **Detection Preview…** from the menu bar.
2. Sit far enough back that **both shoulders** are visible (mint skeleton overlay).
3. Sit tall with relaxed shoulders, then click **Calibrate Posture**.
4. After ~2 seconds you’ll get a “Posture calibrated” notification.

Without calibration, posture scores still show in the preview, but alerts stay off.

Recalibrate whenever you change chair height, laptop angle, or camera position.

## Menu bar

- **Start / Stop Monitoring** — shared camera for mouth + posture
- **Mouth: On/Off** / **Posture: On/Off** — independent toggles
- **Calibrate Posture…**
- **Settings…** — sensitivity and alert delays per habit
- **Detection Preview…** — live overlays and scores
- **Test Notification**

Status text examples: `Habits: Mouth+Posture`, `Habits: Posture?` (running but not calibrated), `Habits: Off`.

## What gets detected

| Habit | Signal | Notes |
|-------|--------|--------|
| Mouth open | Inner/outer lip aspect ratio | Same conservative guards as before |
| Forward head / slouch | Nose vs shoulder midline + optional face pitch | Best “slouch” proxy from a laptop cam |
| Raised / tensed shoulders | Shoulder height vs neck, vs baseline | Drop shoulders away from ears |
| Uneven shoulders | Left/right shoulder height difference | |
| Rounded shoulders | Shoulder span narrower than baseline | Weaker from a front camera |

Alerts fire only after the issue stays above threshold for the configured delay (defaults: mouth 3s, posture 8s), with cooldowns so you aren’t spammed.

## Tune

- **Mouth sensitivity** — lower catches smaller openings
- **Posture sensitivity** — higher = stricter vs your calibrated baseline
- **Alert delays** — how long a bad habit must persist before notifying

Use the preview window while tuning: orange = ignored (won’t alert), red = counting toward an alert.

## Tips for better posture detection

- Sit so shoulders are fully in frame (not cropped at the bottom).
- Avoid strong backlight and hoodies that hide shoulder shape.
- Brief reaches for the mouse/keyboard are filtered by the delay — sustained slouch is what alerts.
- Side-view “spine curve” isn’t available from a front laptop camera; forward head + shoulders are the reliable proxies.

## Notes

Detection is intentionally conservative. Brief speech, yawns, and quick posture shifts should rarely notify.
