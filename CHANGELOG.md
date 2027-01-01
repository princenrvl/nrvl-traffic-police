# Changelog

## 0.5.0

- **Alerts on your phone:** unusual uploads, hotspot use and data cap alerts can also go to the free ntfy app. Turn it on in Settings.
- **Full weekly report on your phone:** total, change from the week before, every day, top apps, unusual activity and average internet speed.
- **History is now kept for 3 months:** older usage, speed tests and alerts are deleted automatically. Export from History first if you want to keep them.

## 0.4.0

- **Speed Test:** a new tab measures your internet speed with Apple's own networkQuality tool, shown on a live meter.
- **Speed history:** every test is saved, with a chart. Click a past test to see its card again.
- **Result card:** share it or save it as an image. It never includes your network's name.
- **Hotspot alerts:** a notification when an app uses a lot of data on your phone's hotspot. Set the amount in Settings.
- **Weekly summary:** a notification at the start of each week with your total, the change from the week before and your top apps.
- A speed test shows in your usage as "Speed test (macOS)" and doesn't set off the unusual upload alert.

## 0.3.2

- About page: new NRVL Apps credit, and a link to the open source license.

## 0.3.1

- **Clearer helper names:** "node" and "python3.12" now show as "Node.js" and "Python". When an app brings its own copy, the row names that app, such as "LM Studio (Node.js)". Past traffic is relabelled too.

## 0.3.0

- **Click to explore:** click a day or a network in Overview to see which apps used it. Click any app for its own chart, networks and location on disk.
- **Hover for numbers:** point at any bar in the usage charts to read it.
- **Find an app** by name in History.
- **Clearer names:** macOS services say what they do, such as "iCloud sync (macOS)", and versions of the same tool are one row.
- **Open at login** now works when macOS answers "Operation not permitted".
- "Offline" is now "No connection", with a note about what it means.
- New app icon.
- CSV export is safe to open in a spreadsheet even if a Wi-Fi name looks like a formula.

## 0.2.0

- **Updates:** a notification tells you when a new version is out. See what changed, then click **Update Now**. You can also check from About or the menu bar.
- **App names:** Safari, Outlook and other apps are credited for their web traffic, which used to show as `com.apple.WebKit.Networking`.
- **Accurate totals:** traffic is counted per connection, so it is no longer counted twice, and totals match what your network actually carried.
- AirDrop and virtual machine traffic no longer counts towards your data cap.
- The version number is in the window title and in About.

## 0.1.0

- First version: usage per app, history, data cap alerts and export.
