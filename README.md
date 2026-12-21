# ChargeBar

Native macOS menu bar battery monitor, custom alert pills, hardware charge limiting, connected device batteries, energy insights, and desktop widgets. Built in Swift with AppKit and SwiftUI for macOS 15 Sequoia and later (Apple Silicon and Intel).

Everything runs locally with no cloud services, no accounts, and no telemetry.

<p align="center">
  <img src="docs/AppIcon.png" alt="ChargeBar app icon" width="160" />
</p>

![ChargeBar Dynamic Island Alerts](docs/screenshots/dynamic-island-alert.png)

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/battery-overview.png" alt="Battery Overview" width="380" /></td>
    <td><img src="docs/screenshots/charge-care.png" alt="Charge Limiting and Care" width="380" /></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/devices.png" alt="Connected Devices" width="380" /></td>
    <td><img src="docs/screenshots/energy-insights.png" alt="Energy Insights" width="380" /></td>
  </tr>
</table>

## Features

**Live Wattage in the Menu Bar**
* Shows the Mac's current power draw in watts right next to the battery icon, read from the SMC `PSTR` sensor that updates continuously.
* Decimal places: whole watts (`12W`), one decimal (`12.4W`), or two decimals (`12.42W`).
* Update speed: every 0.5, 1, 3, or 5 seconds. This sets how often ChargeBar reads live wattage and battery percentage.
* Width: Dynamic grows and shrinks with the number, Fixed keeps a steady width with tabular digits so neighboring menu bar icons do not shift.
* Turn the readout off entirely if you only want the battery icon.
* A wattage pill in the popover header opens these settings in one click, and they are also in the Alerts tab.

**Right-Click Menu**
* Right-click or Control-click the menu bar icon for a compact native menu with a live battery, wattage, temperature, health, and cycle count summary.
* The same menu toggles live wattage, decimal places, update speed, width, menu bar style, Top Up to 100%, and Launch at Login, and has Open ChargeBar and Quit ChargeBar.
* Left-click still opens the full popover.

**Launch at Login**
* Optional toggle that registers ChargeBar as a login item with `SMAppService.mainApp`.

**Menu Bar Icon**
* Eight styles: iPhone Pill, Minimal, Classic, Ring, 9V, Arc Gauge, Segments, and Compact.
* Compact iPhone-style battery outline with percentage inside is the default.
* Color coding that shifts from green to yellow to red as charge drops.
* Clicking the icon opens a single dropdown popover with all five tabs.

**Custom Alerts and Screen Glow**
* Set alerts at any percentage (such as 3%, 5%, 15%, 20%, or 80%) with custom colors, sounds, positions, and optional persistent display until dismissed.
* Dynamic Island style floating pills with an optional pulsing screen edge glow.
* Lifecycle alerts for charger plug-in, unplug, high charge threshold, and high temperature.
* Multiple alert profiles for different setups, plus an option to auto-dismiss default macOS low-battery popups.

**Real-Time Battery Health**
* Reads directly from IOKit (`AppleSmartBattery` and `PowerTelemetryData`) and AppleSMC temperature sensors.
* Shows nominal and raw max health percentages, cycle count against Apple's 1,000-cycle rating, temperature, voltage, amperage, live system load and adapter wattage, raw mAh capacities, estimated time remaining, and a Service Recommended flag when Apple's criteria match.

**Charge Limiting and Battery Care**
* Hard charge limit from 50% to 100% (default 80%) via an optional privileged `SMAppService` SMC helper (`app.chargebar.mac.helper`).
* Sailing Mode lets charge drift slightly below the target before topping back up.
* Automatic discharge down to the target limit while plugged in, one-tap override to top up to 100%, and MagSafe LED feedback when held at the limit.
* Nothing is installed to the system until you explicitly enable the helper from the Care tab and approve it in System Settings.

**Connected Apple Devices**
* Tracks connected Mac, AirPods (with Left, Right, and Case breakdown), Magic Mouse, Magic Keyboard, Magic Trackpad, Beats, and iPhone/iPad batteries, sorted by lowest charge first.
* Per-device low battery and full charge alert thresholds.
* When an iPhone or iPad is connected over USB and `libimobiledevice` is installed, ChargeBar also shows its real battery health, cycle count, temperature, and mAh capacity.

**Energy Insights**
* Samples per-process energy draw using `proc_pid_rusage` alongside live system wattage.
* Displays 24-hour, 7-day, and 30-day sparklines and highlights apps that spike above their normal baseline.

**Widgets**
* WidgetKit extension (`ChargeBarWidgets`) for macOS Desktop and Notification Center in Small, Medium, Large, and Extra Large sizes with ring, list, and bar layouts.

## Resource Use and Comparison with WattSec and Juicy

![ChargeBar vs WattSec vs Juicy power benchmark](docs/benchmarks/chargebar-power-benchmark.png)

ChargeBar, WattSec, and Battery Alerts & Health: Juicy (version 1.6.4) were measured together on a MacBook Pro with Apple M5 Pro running macOS 27.3. Two 60.0 second steady-state windows were recorded with every popover and panel closed, and the Mac on battery at about 74% charge. The numbers come from `proc_pid_rusage` deltas and `top -l 3 -s 30`.

### Test 1: Live 1s wattage in the menu bar

ChargeBar showed live menu bar wattage every 1 second with one decimal place and fixed width, and WattSec ran with its live wattage readout at a 1 second refresh. Juicy ran on its free tier.

| Metric (60.0s, all three running at once) | ChargeBar (1s wattage) | WattSec (1s wattage) | Juicy (free tier) |
|---|---|---|---|
| Process CPU (`proc_pid_rusage`) | 0.091% (54.5 ms) | 1.250% (750.1 ms) | 0.027% (16.1 ms) |
| `top` CPU% (30s intervals) | 0.1% / 0.0% | 1.3% / 1.1% | 0.0% / 0.0% |
| Measured energy (`proc_pid_rusage`) | 1.28 mJ | 8.09 mJ | 0.55 mJ |
| `top` Power score (30s intervals) | 0.1 / 0.0 | 1.3 / 1.1 | 0.0 / 0.0 |
| Idle wakeups (60s delta) | +1 | +2 | +0 |
| Interrupt wakeups (60s delta) | +74 | +707 | +26 |
| Memory footprint / RSS | 15.9 MB / 33.7 MB | 20.8 MB / 63.6 MB | 42.4 MB / 105.8 MB |

With live wattage updating every second in both apps, ChargeBar used about 13.7 times less CPU and 6.3 times less energy than WattSec, with far fewer interrupt wakeups (+74 vs +707) and a smaller memory footprint (15.9 MB vs 20.8 MB).

### Test 2: Standard menu bar mode, wattage off

Juicy does not show wattage in the menu bar. It uses adaptive polling, which the app describes as 30 seconds at normal battery levels and 5 seconds below 15%, and it only switches to a 1 second live wattage refresh while its panel is open and the pointer hovers over the power card. For a like for like comparison, ChargeBar's menu bar wattage was turned off, so it ran as a standard menu bar battery app driven by macOS power source notifications and a 60 second housekeeping timer.

| Metric (60.0s, all three running at once) | ChargeBar (wattage off) | Juicy (free tier) | WattSec (1s wattage) |
|---|---|---|---|
| Process CPU (`proc_pid_rusage`) | 0.061% (36.8 ms) | 0.067% (40.0 ms) | 1.194% (716.3 ms) |
| `top` CPU% (30s intervals) | 0.0% / 0.0% | 0.0% / 0.0% | 1.2% / 1.1% |
| Measured energy (`proc_pid_rusage`) | 7.54 mJ | 6.80 mJ | 30.44 mJ |
| `top` Power score (30s intervals) | 0.0 / 0.0 | 0.0 / 0.0 | 1.2 / 1.1 |
| Idle wakeups (60s delta) | +1 | +1 | +9 |
| Interrupt wakeups (60s delta) | +35 | +39 | +754 |
| Memory footprint / RSS | 15.4 MB / 35.2 MB | 42.3 MB / 105.7 MB | 20.6 MB / 64.1 MB |

With wattage off, ChargeBar used slightly less CPU than Juicy (0.061% vs 0.067%) and had fewer interrupt wakeups (+35 vs +39), with the same idle wakeup count (+1). Juicy measured slightly lower billed energy in this window (6.80 mJ vs 7.54 mJ). ChargeBar used about a third of Juicy's memory footprint (15.4 MB vs 42.3 MB). Billed energy for all three apps was higher in Test 2 than in Test 1, so compare energy within the same test window.

Juicy ran on its free tier without the paid Pro upgrade, and its widget extension was not running.

### Memory after opening the popover

When the popover closes, ChargeBar now releases the SwiftUI view hierarchy and replaces the `NSPopover` itself, because AppKit otherwise keeps the hidden popover window and its view graph alive. In testing, ChargeBar used 16 MB of physical footprint right after launch, about 50 MB while the popover was open, and settled at 37 to 39 MB after closing it, down from about 61 MB before this change. The remaining difference from a fresh launch is mostly memory that macOS keeps for the SwiftUI and Metal frameworks once they have been loaded, plus allocator overhead.

Your numbers will vary with refresh speed, hardware, and what else is running.

To keep idle draw low, ChargeBar splits menu bar rendering into a cached Core Animation icon layer and a `CATextLayer` for the live wattage text, avoiding full AppKit button redraws and status item replicant snapshots on every tick. Ordinary 1 second ticks run a single zero-allocation 80-byte SMC `PSTR` read on a single coalesced `RunLoop.main` timer with timer tolerance, while battery percentage, charging, and charger plug-in changes are driven by macOS `IOPSNotificationCreateRunLoopSource` events instead of polling. Background device checks and per-app energy history run every 5 minutes while the popover is closed, detailed Bluetooth scans only run when you open the popover, and widgets reload only when the battery percentage changes or every 5 minutes.

## Download

Grab the latest universal macOS build (`ChargeBar-v0.5-macOS-universal.zip`) from the [Releases](https://github.com/xFizzlex4/ChargeBar/releases) page, unzip it, and move `ChargeBar.app` into `/Applications`.

Note: The prebuilt v0.5 zip is ad-hoc signed so it runs locally without requiring notarization. On first launch, right-click `ChargeBar.app` and choose **Open** (or allow it in **System Settings > Privacy & Security**). To register the optional `SMAppService` SMC helper daemon for hardware charge limiting, build from source with your own Apple Developer Team ID (see below).

## Build from Source

Requirements:
* macOS 15.0 or later
* Xcode 16+ (or current Xcode with macOS 15+ SDK)
* Python 3 (for regenerating `ChargeBar.xcodeproj` if you add or remove files)

Clone and build with default ad-hoc signing (no Apple Developer account required):

```bash
git clone https://github.com/xFizzlex4/ChargeBar.git
cd ChargeBar
python3 scripts/generate_xcodeproj.py
xcodebuild -project ChargeBar.xcodeproj -scheme ChargeBar -configuration Release build
```

Or open `ChargeBar.xcodeproj` in Xcode and press **Run**.

### Optional: Sign with Your Apple Developer Team ID (for SMC Helper and App Groups)

macOS requires a real signing identity to register `SMAppService` launch daemons and share App Group containers with WidgetKit extensions.

1. Copy the example signing config:
   ```bash
   cp Config/LocalSigning.xcconfig.example Config/LocalSigning.xcconfig
   ```
2. Edit `Config/LocalSigning.xcconfig` and set your `DEVELOPMENT_TEAM`. This file is gitignored.
3. If you also want App Group sharing between `ChargeBar` and `ChargeBarWidgets`, add the `com.apple.security.application-groups` key from `Resources/ChargeBar-AppGroup.entitlements.example` into `Resources/ChargeBar.entitlements` and `Resources/ChargeBarWidgets.entitlements`.
4. Build `ChargeBar.app`, copy it to `/Applications`, open the **Care** tab, and click **Install & Enable Helper**, then approve it in **System Settings > General > Login Items & Extensions**.

### Optional: Wired iPhone and iPad Battery Health

To read battery health, cycle count, and temperature from a USB-connected iPhone or iPad, install `libimobiledevice` via Homebrew:

```bash
brew install libimobiledevice
```

Plug in your iOS device and tap **Trust** on the device. ChargeBar detects `idevicediagnostics` automatically.

## CLI Diagnostics

You can print a live JSON snapshot of battery, SMC, device, and energy readings from the terminal:

```bash
/Applications/ChargeBar.app/Contents/MacOS/ChargeBar --diagnostics
```

## Privacy

ChargeBar makes zero network requests. All battery readings, energy history, and alert settings stay on your Mac under `~/Library/Application Support/ChargeBar` and standard `UserDefaults`.

## Uninstall

1. If you enabled the SMC helper, click **Disable Helper** in the **Care** tab (or toggle it off in **System Settings > General > Login Items & Extensions**).
2. Quit ChargeBar and delete `/Applications/ChargeBar.app`.
3. Optionally remove local history and preferences:
   ```bash
   rm -rf ~/Library/Application\ Support/ChargeBar
   defaults delete app.chargebar.mac
   ```

## License

MIT. See [LICENSE](LICENSE).
