<p align="center">
  <img src="Resources/icon.png" width="128" alt="Traffic Police icon">
</p>

<h1 align="center">Traffic Police</h1>

<p align="center">
  <b>See which apps use your internet, how much, and how close you are to your data cap.</b><br>
  A small, open-source app for the Mac menu bar.
</p>

<p align="center">
  <a href="https://github.com/princenrvl/nrvl-traffic-police/releases/latest"><img alt="Download the latest version" src="https://img.shields.io/github/v/release/princenrvl/nrvl-traffic-police?label=download&color=d98a1f"></a>
  <a href="https://github.com/princenrvl/nrvl-traffic-police/releases"><img alt="Total downloads" src="https://img.shields.io/github/downloads/princenrvl/nrvl-traffic-police/total?label=downloads&color=d98a1f"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-111111">
  <img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-111111">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-d98a1f"></a>
</p>

<p align="center">
  <b>An NRVL Apps Product.</b> Created by NRVL in NRVL Labs.
</p>

<p align="center">
  <img src="Resources/speed-test.png" width="640" alt="The Speed Test tab: a dial showing a download running at 284 Mbps">
</p>

---

## Install

1. Download the DMG from the [latest release](https://github.com/princenrvl/nrvl-traffic-police/releases/latest).
2. Open it and drag **Traffic Police** onto **Applications**.
3. Open the app once. It isn't notarized, so macOS blocks it the first time: choose **System Settings › Privacy & Security › Open Anyway**.

Needs macOS 14 or later, on Apple silicon or Intel. The app lives in the menu bar and has no Dock icon.

## Features

- Live download and upload speed in the menu bar
- Usage per app, by hour, day and network
- Click a day, network or app to see what's behind the number
- Speed test with a live meter, a history chart, and a result card to share or save
- Hotspot alerts when an app uses a lot of your phone's data
- A weekly summary notification
- Alerts and a full weekly report on your phone, through the ntfy app (optional)
- A data cap with alerts
- Alerts for unusual uploads
- CSV and JSON export
- Updates itself: it tells you when a new version is out and shows what changed before you install it

## Privacy

Usage data stays on your Mac, in `~/Library/Application Support/TrafficPolice`, and is deleted after 3 months. The app contacts GitHub to check for and download updates. If you turn on phone alerts, app names and data amounts are sent through [ntfy.sh](https://ntfy.sh) to a topic only you should know; this is off by default. Location access is optional and used only to read your Wi-Fi network name.

## How it counts

It reads macOS's own `nettop` every 2 seconds and compares it with the Wi-Fi and Ethernet counters. Traffic it can't match to an app is shown as "Other".

## Build

```bash
./build.sh      # .build/app/Traffic Police.app
./make-dmg.sh   # dist/Traffic-Police-<version>.dmg
swift test
```

To release: raise the version in `Resources/Info.plist`, add a section to `CHANGELOG.md`, commit, then run `./release.sh`.

## License

Open source under the [MIT License](LICENSE): use it, change it and share it, as long as you keep the copyright notice.
