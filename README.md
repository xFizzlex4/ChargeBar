# ChargeBar

Native macOS menu bar battery monitor, custom alert pills, hardware charge limiting, Energy Mode switching, connected device batteries, energy insights, and desktop widgets. Built in Swift with AppKit and SwiftUI for macOS 15 Sequoia and later (Apple Silicon and Intel).

Everything runs locally with no cloud services, no accounts, and no telemetry.

Besides plans to support a wide range of mice, controllers, and keyboards, ChargeBar is finished, bug free, tested, and ready to rock.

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

## What's New in 0.9.7

* **Per-app battery drain in %/hr.** The Energy tab now shows how much battery each app uses per hour. The number is a 60 second time weighted average, so a short spike does not make it jump, and the SPIKE badge still marks sudden bursts. Helper processes are grouped under their parent app. Click an app with more than one process to see its helpers with their own CPU and %/hr.
* **Pause and Quit from the Energy tab.** Each app row has a Pause button that freezes the app and its helpers for 60 seconds, with a countdown you can click to resume early. Paused apps also resume if ChargeBar quits. A Quit button asks the app to quit normally. ChargeBar itself and core macOS processes cannot be paused or quit. These controls are only in the direct download build.
* **iPhone and iPad battery over Wi-Fi.** With `libimobiledevice` installed, ChargeBar now finds an iPhone or iPad over Wi-Fi as well as USB, and shows its battery percentage, charging state, cycle count, and battery health. Connect the device once, tap Trust, and turn on "Show this iPhone when on Wi-Fi" in Finder. If the same device is on USB and Wi-Fi, the USB connection is used. Background checks reuse a 5 minute cache, and the last good reading is kept for a short time if the device is asleep.

## What's New in 0.9.6

* **Side-wing notch alerts.** Notch alerts now show their information on the sides of the notch instead of below it. On notched MacBooks the pill matches the notch height, with the icon and title on the left wing and the badge on the right wing, and springs outward from the notch. The notch width and height are measured from each display, so the pill lines up with the hardware notch across MacBook sizes and scaled resolutions. On displays without a notch, a compact single-row pill appears at the top center.
* **Fixed widgets getting stuck after an update.** When ChargeBar was replaced in place by a newer build, macOS could keep the previous widget extension process running, which made every widget reload fail with "Bundle version did not match" and delayed retries by up to an hour. On launch, ChargeBar now retires any widget extension still running an older copy of its executable, so macOS relaunches the current build right away.
* **Quicker widget reloads.** Battery percentage, charging and plug-in state, charge limit, and connected device changes now reload widgets within about 1.5 seconds. Wattage changes of 3 W or more refresh the widget, spaced at least 60 seconds apart to stay within WidgetKit's daily reload budget. Background accessory scans now run every 60 seconds instead of every 5 minutes, and opening the popover rescans accessories and reloads widgets right away.

## What's New in 0.9.5

* **23 new custom peripheral icons (24 total).** Added crisp monochrome vector icons for popular Bluetooth keyboards, mice, gaming controllers, and Apple Mac keyboards and mice across the Devices tab, menu bar pinning, alerts, and desktop widgets:
  * **Keyboards:** Logitech MX Keys S, Logitech MX Mechanical Mini, Keychron K2 (Max / HE), NuPhy Air75 V3, and Logitech MX Keys Mini.
  * **Mice:** Logitech MX Master 4, Logitech MX Anywhere 3S, Logitech Pebble Mouse 2 M350s, Logitech Lift, and Keychron M3 Mini (alongside the Razer Basilisk V3 X HyperSpeed and native Magic Mouse icon).
  * **Controllers:** 8BitDo Pro 3, 8BitDo Pro 2, 8BitDo SN30 Pro, GameSir Nova Lite, and SteelSeries Nimbus+ (alongside DualSense, DualSense Edge, DualShock 4, Xbox Wireless, Xbox Elite Series 2, Switch Pro, and Joy-Con).
  * **Apple and Mac Keyboards & Mice:** Apple Wireless Keyboard (A1016 and A1255/A1314), Magic Keyboard (Lightning A1644, Numeric Keypad A1843, Lock Key A2450/A3203, Touch ID A2449/A3118, Touch ID & Numeric Keypad A2520/A3119), and Apple Wireless Mighty Mouse (A1197).
* **VID/PID + Bluetooth name detection.** Peripherals match by USB/Bluetooth vendor and product IDs as well as advertised name, so renamed devices still keep their exact model icon, while generic third-party controller names never misclassify Sony or Nintendo controllers.
* **Updated screenshots.** Refreshed all app screenshots to reflect the current Charge Care, Power Flow, Energy Mode, Notch-blended alert, and Connected Devices views.

## What's New in 0.9.0

* **Native macOS charge control and multi-generation Mac support.** On newer Apple Silicon Macs running macOS 27 and later, ChargeBar talks directly to Apple's built-in Manual Charge Limit (`PowerUISmartChargeClient`) for 80% to 95% holds and one-click Top Up to 100%, with no helper required. On older Apple Silicon and Intel Macs, the optional privileged helper probes and picks the right SMC backend automatically (`CHTE`, `CH0B`/`CH0C`, or Intel `BCLM`, plus `CHIE`/`CH0I` for adapter cutoff and `ACLC` for MagSafe LED), retries failed commands, and restores safe charging defaults on quit so a Mac is never left stranded at a hold.
* **Energy Mode picker.** Switch between Low Power, Automatic, and High Power right from the Battery tab or the right-click menu, matching your current power source (Battery or AC). High Power only appears on Macs that support it, and older or Intel Macs fall back to `pmset lowpowermode` cleanly.
* **Smarter Top Up and Auto-Discharge.** Finishing a Top Up to 100% keeps Auto-Discharge paused until you unplug and replug, avoiding pointless battery cycles. Auto-Discharge is off by default.
* **Compact notch-blended alerts and device polish.** Tighter Dynamic Island style alert pills that sit cleanly around the MacBook notch, plus a dedicated icon for the Razer Basilisk V3 X HyperSpeed mouse.
* **Durable settings and leaner runtime.** Settings persist atomically to `~/Library/Application Support/ChargeBar/settings.json` with backup recovery. Energy history flushes every 30 minutes and on quit, caps stored samples at 200 per app, skips transient PID-only entries, and prunes apps older than 30 days.
* **Hardened XPC helper and Intel fixes.** The privileged helper verifies incoming XPC callers dynamically against its own code signing identity and Team ID, unused SMC read endpoints were removed, and Intel centi-Kelvin battery temperatures now parse accurately in both the app and widgets.

## Features

**Live Wattage in the Menu Bar**
* Shows the Mac's current power draw in watts right next to the battery icon, read from the SMC `PSTR` sensor that updates continuously.
* Decimal places: whole watts (`12W`), one decimal (`12.4W`), or two decimals (`12.42W`).
* Update speed: every 0.5, 1, 3, or 5 seconds. This sets how often ChargeBar reads live wattage and battery percentage.
* Width: Dynamic grows and shrinks with the number, Fixed keeps a steady width with tabular digits so neighboring menu bar icons do not shift.
* Turn the readout off entirely if you only want the battery icon.
* A wattage pill in the popover header opens these settings in one click, and they are also in the Alerts tab.

**Energy Mode Switcher**
* Native 3-way Energy Mode picker (Low Power, Automatic, High Power) in the Battery tab and the right-click menu.
* Tracks and updates the active mode for Battery or AC power separately, just like macOS System Settings.

**Right-Click Menu**
* Right-click or Control-click the menu bar icon for a compact native menu with a live battery, wattage, temperature, health, and cycle count summary.
* The same menu switches Energy Mode, toggles live wattage, decimal places, update speed, width, menu bar style, Top Up to 100%, and Launch at Login, and has Open ChargeBar and Quit ChargeBar.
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
* Compact side-wing alert pills that sit beside the MacBook notch at exactly the notch height, with the icon and title on the left and the badge on the right, plus an optional pulsing screen edge glow.
* Lifecycle alerts for charger plug-in, unplug, high charge threshold, and high temperature.
* Multiple alert profiles for different setups, plus an option to auto-dismiss default macOS low-battery popups.

**Real-Time Battery Health**
* Reads directly from IOKit (`AppleSmartBattery` and `PowerTelemetryData`) and AppleSMC temperature sensors, supporting Apple Silicon and Intel temperature formats.
* Shows nominal and raw max health percentages, cycle count against Apple's 1,000-cycle rating, temperature, voltage, amperage, live system load and adapter wattage, raw mAh capacities, estimated time remaining, and a Service Recommended flag when Apple's criteria match.
* Records a long-term battery health history chart with CSV and JSON export.

**Charge Limiting and Battery Care**
* Hard charge limit from 50% to 100% (default 80%) via native macOS Manual Charge Limit where available, or via the optional privileged `SMAppService` SMC helper (`app.chargebar.mac.helper`) on older Apple Silicon and Intel Macs.
* One-tap Top Up to 100% override that cleanly restores your limit afterward without triggering unnecessary discharge cycles.
* Optional Auto-Discharge and MagSafe LED feedback when held at the limit.
* Nothing is installed to the system until you explicitly enable the helper from the Care tab and approve it in System Settings.

**Connected Devices**
* Tracks connected Mac, AirPods (with Left, Right, and Case breakdown), Beats, iPhone/iPad, Apple keyboards, mice, and trackpads (every Magic Keyboard model, Apple Wireless Keyboard, Mighty Mouse, Magic Mouse, Magic Trackpad), popular Bluetooth keyboards and mice (Logitech MX Keys S, MX Mechanical Mini, MX Keys Mini, Keychron K2, NuPhy Air75 V3, Logitech MX Master 4, MX Anywhere 3S, Pebble Mouse 2 M350s, Lift, Keychron M3 Mini, Razer Basilisk V3 X HyperSpeed), and gaming controllers (DualSense, DualSense Edge, DualShock 4, Xbox Wireless, Xbox Elite Series 2, Switch Pro, Joy-Con, 8BitDo Pro 3, 8BitDo Pro 2, 8BitDo SN30 Pro, GameSir Nova Lite, SteelSeries Nimbus+), sorted by lowest charge first.
* Per-device low battery and full charge alert thresholds, plus menu bar pinning for any connected device or the lowest-charge device.
* When an iPhone or iPad is connected over USB or Wi-Fi and `libimobiledevice` is installed, ChargeBar also shows its real battery health, cycle count, temperature, and mAh capacity.

**Energy Insights**
* Samples per-process energy draw using `proc_pid_rusage` alongside live system wattage.
* Shows each app's estimated battery drain in %/hr, smoothed with a 60 second time weighted average, and groups helper processes under their parent app. Expand an app to see its helpers.
* Pause an app and its helpers for 60 seconds, or quit it, right from its row (direct download build only).
* Displays 24-hour, 7-day, and 30-day sparklines and highlights apps that spike above their normal baseline.

**Widgets, Shortcuts, and Focus**
* Two WidgetKit widgets (`ChargeBarWidgets`) for the macOS Desktop and Notification Center, each in Small, Medium, and Large, with Match System, Light, and Dark appearances plus Clear and Tinted widget support.
* **Mac Battery** shows your Mac charge ring, Health, Power, Temp, Cycles, charge limit, live power flow, and optional Auto or pinned device slots.
* **All Batteries** shows your Mac and connected devices together with Rings or Bars layouts and inline AirPods Left, Right, and Case levels.
* Shortcuts actions return your Mac and connected device batteries, and a ChargeBar Focus Filter can silence alerts or hide screen glow while a Focus is active.

## Resource Use and Comparison with WattSec and Juicy

![ChargeBar vs WattSec vs Juicy power benchmark](docs/benchmarks/chargebar-power-benchmark.png)

ChargeBar v0.9.0, WattSec, and Battery Alerts & Health: Juicy (version 1.6.4) were compared on a MacBook Pro with Apple M5 Pro running macOS 27.3, using 60 second steady-state windows with every popover and panel closed. ChargeBar v0.9.0 and WattSec ran simultaneously on the same Mac, and the Juicy comparison uses the earlier M5 Pro steady-state baseline. All numbers come directly from `proc_pid_rusage` (`RUSAGE_INFO_V4`).

### Test 1: Live 1s wattage in the menu bar

ChargeBar v0.9.0 showed live menu bar wattage every 1 second while running side by side with WattSec at its 1 second refresh.

| Metric (60s steady state) | ChargeBar v0.9.0 (1s wattage) | WattSec (1s wattage) | Difference |
|---|---|---|---|
| Process CPU (`proc_pid_rusage`) | 0.099% | 1.213% | 12.3x lower |
| Interrupt wakeups (60s delta) | +62 | +587 | 9.5x fewer |
| Physical memory footprint | 17.6 MB | 19.2 MB | 8% less |
| Resident memory (RSS) | 47.8 MB | 79.9 MB | 40% less |

With live wattage updating every second in both apps at the same time, ChargeBar used 12.3 times less CPU than WattSec, woke up 9.5 times less often, and used 40% less resident memory.

### Test 2: Standard menu bar mode, wattage off

Juicy does not show wattage in the menu bar. It uses adaptive polling (30 seconds at normal battery levels and 5 seconds below 15%) and only switches to a 1 second live wattage refresh while its panel is open and hovered. For a like for like comparison, ChargeBar's menu bar wattage was turned off so it ran as a standard menu bar battery app driven by macOS power source notifications and a 60 second housekeeping timer.

| Metric (60s steady state) | ChargeBar v0.9.0 (wattage off) | Juicy 1.6.4 | Difference |
|---|---|---|---|
| Process CPU (`proc_pid_rusage`) | 0.010% | 0.067% | 6.8x lower |
| Interrupt wakeups (60s delta) | +4 | +39 | 9.8x fewer |
| Physical memory footprint | 16.9 MB | 42.3 MB | 2.5x less |
| Resident memory (RSS) | 47.0 MB | 105.7 MB | 2.2x less |

With wattage off, ChargeBar v0.9.0 used 6.8 times less CPU than Juicy, triggered 9.8 times fewer interrupt wakeups (+4 over 60 seconds, with 0 package idle wakeups), and used less than half the physical and resident memory.

Your numbers will vary with refresh speed, hardware, and what else is running.

To keep idle draw low, ChargeBar splits menu bar rendering into a cached Core Animation icon layer and a `CATextLayer` for the live wattage text, and skips redrawing the status item when nothing visible changed. Ordinary 1 second ticks run a single zero-allocation 80-byte SMC `PSTR` read on one coalesced `RunLoop.main` timer with timer tolerance, while battery percentage, charging, and charger plug-in changes are driven by macOS `IOPSNotificationCreateRunLoopSource` events instead of polling. While the popover is closed, per-app energy history flushes only once every 30 minutes (and on quit) and releases its in-memory copy when idle. Background device checks run every 60 seconds while closed, detailed Bluetooth scans run only when you open the popover, and widgets reload only when displayed values change.

## Download

Grab the latest universal macOS build (`ChargeBar-v0.9.7-macOS-universal.zip`) from the [Releases](https://github.com/xFizzlex4/ChargeBar/releases) page, unzip it, and move `ChargeBar.app` into `/Applications`.

Note: The prebuilt v0.9.0 zip is ad-hoc signed so it runs locally without requiring notarization. On first launch, right-click `ChargeBar.app` and choose **Open** (or allow it in **System Settings > Privacy & Security**). To register the optional `SMAppService` SMC helper daemon for hardware charge limiting on older Macs or share App Groups with WidgetKit extensions, build from source with your own Apple Developer Team ID (see below).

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

### Optional: iPhone and iPad Battery Health over USB or Wi-Fi

To read battery health, cycle count, and temperature from an iPhone or iPad over USB or Wi-Fi, install `libimobiledevice` via Homebrew:

```bash
brew install libimobiledevice
```

Plug in your iOS device and tap **Trust** on the device. For Wi-Fi, also turn on **Show this iPhone when on Wi-Fi** in Finder, then you can unplug it. ChargeBar detects `ideviceinfo` and `idevicediagnostics` automatically.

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
