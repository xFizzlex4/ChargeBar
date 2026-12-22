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

## What's New in 0.6.0

* **Game controller batteries.** DualSense, DualSense Edge, DualShock 4, Xbox Wireless, Xbox Elite Series 2, Switch Pro, and other controllers that report a battery level now show up with their own icons in the Devices tab, in device alerts, in menu bar pinning, and in the widgets.
* **Battery health history.** A long term health chart records how your battery capacity changes over time, and you can export the history as CSV or JSON.
* **Live power flow.** The power flow view shows where power is coming from and going, including USB-PD adapter details, and lists the hardware BMS percentage next to the percentage macOS reports.
* **Shortcuts and Focus.** Shortcuts actions return your Mac battery status and your connected device batteries, and a ChargeBar Focus Filter can silence alerts or hide the screen glow while a Focus is on.
* **Menu bar device pinning.** Pin a connected device, or the device with the lowest charge, so its battery shows in the menu bar. On a desktop Mac, the menu bar shows the pinned or lowest device instead of an empty battery.
* **Mac App Store target.** A sandboxed `ChargeBarMAS` target is included for Mac App Store builds.
* **Widgets that keep up.** The app and widget now share an App Group by default, widgets fall back to a fast read only live battery read, and timelines reload when something changes. Auto slots, Mac Battery Large, and All Batteries show connected devices first, then nearby devices that report a real battery level, so AirPods that are nearby but idle still appear. Accessory names that `pmset` writes in Mac Roman, such as names with a curly apostrophe, are now decoded instead of dropped.
* **Cleaner menu bar and alerts.** Menu bar icons no longer draw lightning bolts, and wider spacing keeps percentages from clipping. Adding an alert now opens an editor inline in the Alerts tab.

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

**Appearance**
* Choose System, Light, or Dark for the ChargeBar popover, either in the popover settings or from the Appearance submenu of the right-click menu.
* The menu bar icon always follows your actual macOS menu bar appearance, so it stays readable whatever you pick.

**Launch at Login**
* Optional toggle that registers ChargeBar as a login item with `SMAppService.mainApp`.

**Menu Bar Icon**
* Twelve styles: iPhone Pill, Minimal, Classic, Ring, 9V, Arc Gauge, Segments, Compact, Vertical Cell, Braun Linear Track, Dot Matrix, and Chamfered Ingot.
* The style picker in the Alerts tab shows a live preview of each icon drawn at your current battery level.
* Compact iPhone-style battery outline with percentage inside is the default.
* Color coding that shifts from green to yellow to red as charge drops.
* Clicking the icon opens a single dropdown popover with all five tabs.

**Custom Alerts and Screen Glow**
* Set alerts at any percentage (such as 3%, 5%, 15%, 20%, or 80%) with custom colors, sounds, positions, and optional persistent display until dismissed.
* Dynamic Island style floating pills with an optional pulsing screen edge glow.
* Fixed a clipped drop shadow on the alert pills. The pill window now keeps enough transparent padding around the pill for the full shadow, and clicks on that padding pass through to whatever is underneath.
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
* Tracks connected Mac, AirPods (with Left, Right, and Case breakdown), Magic Mouse, Magic Keyboard, Magic Trackpad, Beats, iPhone/iPad, and game controller batteries, sorted by lowest charge first.
* Per-device low battery and full charge alert thresholds.
* When an iPhone or iPad is connected over USB and `libimobiledevice` is installed, ChargeBar also shows its real battery health, cycle count, temperature, and mAh capacity.

**Energy Insights**
* Samples per-process energy draw using `proc_pid_rusage` alongside live system wattage.
* Displays 24-hour, 7-day, and 30-day sparklines and highlights apps that spike above their normal baseline.

**Widgets**
* Two WidgetKit widgets (`ChargeBarWidgets`) for the macOS Desktop and Notification Center, each in Small, Medium, and Large.
* **Mac Battery** focuses on your Mac. Small shows the charge ring with charging status, Medium adds a Health, Power, Temp, and Cycles grid, and Large adds the charge limit, live power flow, and your connected devices with AirPods Left, Right, and Case levels.
* Mac Battery Medium can also show two small device rings under the Mac status. Right-click the widget and choose Edit to set Slot 1 and Slot 2 to Auto, None, or a specific device. Auto fills them with your connected devices that have the lowest charge.
* **All Batteries** shows your Mac and connected Apple devices together. Small and Medium use rings, Medium can switch between Rings and Bars (with inline AirPods Left, Right, and Case levels), and Large lists devices lowest first with nested AirPods sub-cards.
* Each widget has a Match System, Light, or Dark appearance option, and both widgets adapt to the macOS Clear and Tinted widget styles.
* Auto slots and the device lists show connected devices first, then nearby devices that still report a battery level, such as AirPods sitting idle in range.

## Resource Use and Comparison with WattSec and Juicy

![ChargeBar vs WattSec vs Juicy power benchmark](docs/benchmarks/chargebar-power-benchmark.png)

ChargeBar, WattSec, and Battery Alerts & Health: Juicy (version 1.6.4) were compared on a MacBook Pro with Apple M5 Pro running macOS 27.3, using 60 second steady-state windows with every popover and panel closed. ChargeBar was re-measured on the updated build on the same Mac, and those results are set against the earlier WattSec and Juicy baselines. The CPU and energy numbers come from `proc_pid_rusage`.

### Test 1: Live 1s wattage in the menu bar

ChargeBar showed live menu bar wattage every 1 second, and WattSec ran with its live wattage readout at a 1 second refresh.

| Metric (60s steady state) | ChargeBar (1s wattage) | WattSec (1s wattage) | Difference |
|---|---|---|---|
| Process CPU (`proc_pid_rusage`) | 0.061% | 1.250% | 20.5x lower |
| Measured energy (`proc_pid_rusage`, 60s) | 1.90 mJ | 8.09 mJ | 4.3x lower |
| Interrupt wakeups (60s delta) | +61 | +707 | 11.6x fewer |
| Resident memory (RSS) | 14.8 MB | 63.6 MB | 77% less |

With live wattage updating every second in both apps, ChargeBar used 20.5 times less CPU and 4.3 times less energy than WattSec, woke up 11.6 times less often, and used 77% less resident memory.

### Test 2: Standard menu bar mode, wattage off

Juicy does not show wattage in the menu bar. It uses adaptive polling, which the app describes as 30 seconds at normal battery levels and 5 seconds below 15%, and it only switches to a 1 second live wattage refresh while its panel is open and the pointer hovers over the power card. For a like for like comparison, ChargeBar's menu bar wattage was turned off, so it ran as a standard menu bar battery app driven by macOS power source notifications and a 60 second housekeeping timer.

| Metric (60s steady state) | ChargeBar (wattage off) | Juicy 1.6.4 | Difference |
|---|---|---|---|
| Process CPU (`proc_pid_rusage`) | 0.015% | 0.067% | 4.5x lower |
| Interrupt wakeups (60s delta) | +9 | +39 | 4.3x fewer |
| Physical memory footprint | 12.1 MB | 42.3 MB | 3.5x less |
| Resident memory (RSS) | 21.8 MB | 105.7 MB | 4.8x less |

With wattage off, ChargeBar used 4.5 times less CPU than Juicy and had 4.3 times fewer interrupt wakeups, while using about a third of Juicy's physical memory and about a fifth of its resident memory.

Juicy ran on its free tier without the paid Pro upgrade, and its widget extension was not running.

### Memory after opening the popover

When the popover closes, ChargeBar releases the SwiftUI view hierarchy and replaces the `NSPopover` itself, because AppKit otherwise keeps the hidden popover window and its view graph alive. In testing, ChargeBar used 16 MB of physical footprint right after launch, about 50 MB while the popover was open, and settled at 37 to 39 MB after closing it, down from about 61 MB before this change. The remaining difference from a fresh launch is mostly memory that macOS keeps for the SwiftUI and Metal frameworks once they have been loaded, plus allocator overhead.

Your numbers will vary with refresh speed, hardware, and what else is running.

To keep idle draw low, ChargeBar splits menu bar rendering into a cached Core Animation icon layer and a `CATextLayer` for the live wattage text, and skips redrawing the status item when nothing visible changed. Ordinary 1 second ticks run a single zero-allocation 80-byte SMC `PSTR` read on a single coalesced `RunLoop.main` timer with timer tolerance, while battery percentage, charging, and charger plug-in changes are driven by macOS `IOPSNotificationCreateRunLoopSource` events instead of polling. While the popover is closed, per-app energy sampling only records history without building the display breakdown, and the stored energy history is released from memory until the popover opens again. Background device checks run every 5 minutes while the popover is closed, detailed Bluetooth scans only run when you open the popover, and widgets reload only when something a widget displays changes, so 1 second wattage ticks never trigger widget reloads. The widgets themselves are pure SwiftUI drawing with no bitmaps, timers, or animations.

## Download

Grab the latest universal macOS build (`ChargeBar-v0.6.0-macOS-universal.zip`) from the [Releases](https://github.com/xFizzlex4/ChargeBar/releases) page, unzip it, and move `ChargeBar.app` into `/Applications`.

Note: The prebuilt v0.6.0 zip is ad-hoc signed so it runs locally without requiring notarization. On first launch, right-click `ChargeBar.app` and choose **Open** (or allow it in **System Settings > Privacy & Security**). To register the optional `SMAppService` SMC helper daemon for hardware charge limiting, build from source with your own Apple Developer Team ID (see below).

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
3. The App Group entitlement is included by default in `Resources/ChargeBar.entitlements` and `Resources/ChargeBarWidgets.entitlements` as `$(TeamIdentifierPrefix)group.app.chargebar.mac`, so it resolves to your own Team ID when you build with one. `Resources/ChargeBar-AppGroup.entitlements.example` shows the same key for reference.
4. Build `ChargeBar.app`, copy it to `/Applications`, open the **Care** tab, and click **Install & Enable Helper**, then approve it in **System Settings > General > Login Items & Extensions**.

### Mac App Store Target

The `ChargeBarMAS` scheme builds a sandboxed app and widget pair using `Resources/ChargeBarMAS.entitlements` and `Resources/ChargeBarWidgetsMAS.entitlements`. It needs your own Apple Developer signing, set through `Config/LocalSigning.xcconfig`.

```bash
xcodebuild -project ChargeBar.xcodeproj -scheme ChargeBarMAS -configuration Release build
```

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
