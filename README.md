# Traffic Police

A macOS menu bar app that shows which apps use the internet, how much, and how close you are to your data cap.

**An NRVL Apps Product.** Created by NRVL in NRVL Labs. Free and open source under the [MIT License](LICENSE).

## Install

1. Download the DMG from the [latest release](https://github.com/princenrvl/nrvl-traffic-police/releases/latest).
2. Open it and drag **Traffic Police** onto **Applications**.
3. Open the app once. It isn't notarized, so macOS blocks it the first time: choose **System Settings › Privacy & Security › Open Anyway**.

Needs macOS 14 or later, on Apple silicon or Intel. The app lives in the menu bar and has no Dock icon.

## Features

- Live download and upload speed in the menu bar
- Usage per app, by hour, day and network
- Click a day, network or app to see what's behind the number
- A data cap with alerts
- Alerts for unusual uploads
- CSV and JSON export
- Updates itself: it tells you when a new version is out and shows what changed before you install it

## Privacy

Usage data stays on your Mac, in `~/Library/Application Support/TrafficPolice`. The app contacts GitHub only to check for and download updates. Location access is optional and used only to read your Wi-Fi network name.

## How it counts

It reads macOS's own `nettop` every 2 seconds and compares it with the Wi-Fi and Ethernet counters. Traffic it can't match to an app is shown as "Other".

## Build

```bash
./build.sh      # build/Traffic Police.app
./make-dmg.sh   # dist/Traffic-Police-<version>.dmg
swift test
```

To release: raise the version in `Resources/Info.plist`, add a section to `CHANGELOG.md`, commit, then run `./release.sh`.

## License

Open source under the [MIT License](LICENSE): use it, change it and share it, as long as you keep the copyright notice.
