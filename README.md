# Face Monitor

A tiny personal macOS menu bar app that watches the camera locally and notifies you when your mouth appears open for a sustained period.

## Build

This version does not require creating an Xcode project. It does require Apple's command line developer tools, which are already enough if `swift --version` works.

```sh
make build
```

The app bundle is created at:

```text
/private/tmp/FaceMonitorBuild/FaceMonitor.app
```

The build output lives outside this Documents workspace because macOS File Provider can attach metadata to `.app` bundles here, which breaks strict code-signature verification.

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

## Tune

Use the menu bar item:

- Start / Stop Monitoring
- Sensitivity
- Alert delay
- Test Notification

The app processes frames locally. It does not save video, upload images, or use network services.

## Notes

Detection is intentionally conservative: it only alerts after the mouth-open score stays above the threshold for the configured delay. This avoids most false positives from brief speech, yawns, and quick expressions.
