# MacTickers

[简体中文](README.md) · [Download for macOS](https://github.com/westbrookS0/MacTickers/releases/latest) · [MIT license](LICENSE)

Two independent menu bar apps for macOS 13 and later. Both have a Chinese interface and ship as universal binaries for Apple silicon and Intel. Hardware sampling was tested on Apple silicon. Availability of power, temperature, fan and GPU metrics depends on your Mac and OS version.

**NetTicker (网速行情)** shows upload and download rates, daily totals, and bandwidth by app and process. Click an app to see its processes. Common proxy relays appear separately.

![Network rates with sample data](docs/images/net.png)

**SystemTicker (系统行情)** plots system power, adapter input and battery charge or discharge on the same timeline. Switch to CPU, GPU, memory, swap, fan speed or temperature. Positive battery power means charging.

![System power with sample data](docs/images/system.png)

## Installation

Open the DMG and drag either or both apps to Applications. Separate ZIPs are also available. Click the menu bar item to reopen a window, press ⌘P to pause or resume, and ⌘Q to quit. Closing a window keeps sampling active.

The first release is ad hoc signed and has not been notarized by Apple. macOS may block each downloaded app separately. Verify the source and SHA-256 checksum first. See [Apple’s instructions](https://support.apple.com/en-us/102445) if you trust the download. You can also build locally.

## Privacy

Normal monitoring requires no administrator privileges, Accessibility permission, screen recording or Full Disk Access. No background service, analytics or automatic uploads. History stays under `~/Library/Application Support/MacTickers/`. Up to seven calendar days are visible. Older samples are pruned during operation after eight days.

- NetTicker reads interface counters and system `nettop` statistics. Per-app rankings stay in memory. Opening a curl detail inspects that process. Looking up a local Codex task and issuing a HEAD request for a supported public URL require separate, explicit clicks.
- SystemTicker reads system metrics and available process counters. Saving process rankings and identifying Python scripts and projects are off by default. Project names are inferred without opening project files.
- CSV exports contain device metrics only. To uninstall, quit and remove the app. Remove its own history folder separately if desired.

## Build

With Apple Command Line Tools or Xcode installed, run `./NetTicker/build.sh` or `./SystemTicker/build.sh`. Each app appears in its own `build/` directory. Run `./scripts/release.sh` to build universal bundles and package both apps locally. No third-party dependencies are required.

Contributions are welcome. Please redact private data from screenshots and issue reports. See [third-party notices](THIRD_PARTY_NOTICES.txt) for the Stats sensor reference.
