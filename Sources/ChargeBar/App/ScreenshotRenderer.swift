#if DEBUG
import AppKit
import SwiftUI

@MainActor
enum ScreenshotRenderer {
    static func renderAll(to outputDir: String) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            fputs("Failed to create output directory: \(error)\n", stderr)
            exit(1)
        }

        let coordinator = makeDemoCoordinator()

        let shots: [(String, AnyView, CGSize)] = [
            (
                "battery-overview.png",
                AnyView(PopoverBackdrop(title: "Menu Bar Overview", coordinator: coordinator, tab: .battery)),
                CGSize(width: 520, height: 676)
            ),
            (
                "charge-care.png",
                AnyView(PopoverBackdrop(title: "Charge Limiting & Care", coordinator: coordinator, tab: .care)),
                CGSize(width: 520, height: 676)
            ),
            (
                "devices.png",
                AnyView(PopoverBackdrop(title: "Connected Devices", coordinator: coordinator, tab: .devices)),
                CGSize(width: 520, height: 676)
            ),
            (
                "energy-insights.png",
                AnyView(PopoverBackdrop(title: "Energy Insights", coordinator: coordinator, tab: .energy)),
                CGSize(width: 520, height: 676)
            ),
            (
                "dynamic-island-alert.png",
                AnyView(DynamicIslandPreviewCanvas()),
                CGSize(width: 1160, height: 260)
            ),
        ]

        for (filename, view, size) in shots {
            let fileURL = dirURL.appendingPathComponent(filename)
            let ok = filename == "dynamic-island-alert.png"
                ? renderSwiftUIOnly(view, size: size, scale: 2.0, to: fileURL)
                : renderView(view, size: size, scale: 2.0, to: fileURL)
            if !ok {
                fputs("Failed to render \(filename)\n", stderr)
                exit(1)
            }
            print("Rendered \(fileURL.path)")
        }

        exit(0)
    }

    private static func makeDemoCoordinator() -> AppCoordinator {
        let c = AppCoordinator()
        c.battery = BatterySnapshot(
            percentage: 82,
            isCharging: false,
            isPluggedIn: true,
            fullyCharged: false,
            cycleCount: 24,
            designCycleCount: 1000,
            designCapacityMAh: 6249,
            nominalCapacityMAh: 6068,
            rawMaxCapacityMAh: 5980,
            rawCurrentCapacityMAh: 4904,
            temperatureC: 29.2,
            voltageMV: 12480,
            amperageMA: 0,
            systemLoadWatts: 11.4,
            batteryPowerWatts: 0.0,
            adapterWatts: 100,
            adapterInputWatts: 12.1,
            timeRemainingMinutes: 512,
            serviceRecommended: false,
            conditionLabel: "Normal",
            adapterName: "100W USB-C Power Adapter",
            serialNumber: nil,
            updatedAt: Date()
        )

        c.chargeLimit.config = ChargeLimitConfig(
            enabled: true,
            limitPercent: 80,
            autoDischargeEnabled: true,
            topUpTo100Active: false,
            magSafeLEDEnabled: true
        )
        c.chargeLimit.careState = .heldAtLimit

        c.devices = [
            DeviceBattery(
                id: "demo-mouse",
                name: "MX Master 4",
                category: .logitechMXMaster4,
                percentage: 41,
                isCharging: false,
                isConnected: true,
                lowAlertThreshold: 20,
                notifyWhenFull: false
            ),
            DeviceBattery(
                id: "demo-airpods",
                name: "AirPods Pro",
                category: .airPods,
                percentage: 84,
                isCharging: false,
                isConnected: true,
                subLevels: DeviceSubLevels(left: 84, right: 82, chargingCase: 68),
                lowAlertThreshold: 20,
                notifyWhenFull: true
            ),
            DeviceBattery(
                id: "demo-iphone",
                name: "iPhone 16 Pro",
                category: .iPhone,
                percentage: 76,
                isCharging: true,
                isConnected: true,
                wiredHealth: WiredDeviceHealth(
                    cycleCount: 112,
                    healthPercent: 96.4,
                    temperatureC: 31.0,
                    designCapacityMAh: 3582,
                    nominalMaxCapacityMAh: 3453
                ),
                lowAlertThreshold: 20,
                notifyWhenFull: true
            ),
            DeviceBattery(
                id: "demo-mac",
                name: "MacBook Pro",
                category: .mac,
                percentage: 82,
                isCharging: false,
                isConnected: true
            ),
        ]
        c.wirediOSStatus = "USB iOS health active (1 device)"

        c.energyPreviewExpandedBundle = "com.brave.Browser"
        c.energyApps = [
            EnergyAppSample(
                pid: 101,
                bundleId: "com.brave.Browser",
                name: "Brave Browser",
                energyScore: 68.4,
                estimatedWatts: 4.82,
                cpuPercent: 41.6,
                wakeupsPerSec: 410,
                isAnomaly: true,
                baselineScore: 28.0,
                history24h: [12, 18, 22, 19, 31, 45, 58, 68, 64, 52, 61, 68],
                history7d: [24, 30, 28, 35, 42, 39, 68],
                history30d: [20, 22, 26, 25, 31, 29, 34, 38, 41, 68],
                percentPerHour: 2.4,
                processes: [
                    EnergyProcessSample(pid: 101, name: "Brave Browser", percentPerHour: 0.9, cpuPercent: 15.2, energyShare: 0.37),
                    EnergyProcessSample(pid: 141, name: "Helper (Renderer)", percentPerHour: 0.7, cpuPercent: 12.4, energyShare: 0.29),
                    EnergyProcessSample(pid: 142, name: "Helper (Renderer)", percentPerHour: 0.4, cpuPercent: 7.1, energyShare: 0.17),
                    EnergyProcessSample(pid: 143, name: "Helper (GPU)", percentPerHour: 0.3, cpuPercent: 4.6, energyShare: 0.11),
                    EnergyProcessSample(pid: 144, name: "Helper", percentPerHour: 0.1, cpuPercent: 2.3, energyShare: 0.06),
                ],
                processIDs: [101, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152, 153],
                canControl: true
            ),
            EnergyAppSample(
                pid: 102,
                bundleId: "com.apple.dt.Xcode",
                name: "Xcode",
                energyScore: 31.5,
                estimatedWatts: 2.34,
                cpuPercent: 14.8,
                wakeupsPerSec: 215,
                isAnomaly: false,
                baselineScore: 26.0,
                history24h: [18, 24, 29, 27, 25, 30, 33, 28, 31, 29, 32, 31],
                history7d: [25, 27, 26, 29, 28, 30, 31],
                history30d: [24, 26, 25, 28, 27, 29, 30, 28, 31, 31],
                percentPerHour: 1.1,
                processes: [
                    EnergyProcessSample(pid: 102, name: "Xcode", percentPerHour: 0.8, cpuPercent: 10.1, energyShare: 0.7),
                    EnergyProcessSample(pid: 160, name: "SourceKitService", percentPerHour: 0.3, cpuPercent: 4.7, energyShare: 0.3),
                ],
                processIDs: [102, 160],
                canControl: true
            ),
            EnergyAppSample(
                pid: 103,
                bundleId: "com.hnc.Discord",
                name: "Discord",
                energyScore: 19.2,
                estimatedWatts: 1.41,
                cpuPercent: 7.6,
                wakeupsPerSec: 162,
                isAnomaly: false,
                baselineScore: 17.5,
                history24h: [14, 16, 15, 19, 18, 21, 17, 20, 18, 19, 18, 19],
                history7d: [16, 18, 17, 19, 18, 17, 19],
                history30d: [15, 16, 17, 18, 17, 18, 19, 18, 19, 19],
                percentPerHour: 0.6,
                processes: [
                    EnergyProcessSample(pid: 103, name: "Discord", percentPerHour: 0.3, cpuPercent: 3.4, energyShare: 0.5),
                    EnergyProcessSample(pid: 171, name: "Helper (Renderer)", percentPerHour: 0.3, cpuPercent: 4.2, energyShare: 0.5),
                ],
                processIDs: [103, 171, 172, 173],
                canControl: true
            ),
            EnergyAppSample(
                pid: 104,
                bundleId: "com.apple.Music",
                name: "Music",
                energyScore: 11.4,
                estimatedWatts: 0.78,
                cpuPercent: 4.1,
                wakeupsPerSec: 88,
                isAnomaly: false,
                baselineScore: 10.2,
                history24h: [8, 9, 10, 11, 12, 10, 11, 9, 10, 12, 11, 11],
                history7d: [9, 10, 11, 10, 11, 10, 11],
                history30d: [9, 10, 10, 11, 10, 11, 10, 11, 11, 11],
                percentPerHour: 0.3,
                canControl: true
            ),
            EnergyAppSample(
                pid: 105,
                bundleId: "com.apple.Terminal",
                name: "Terminal",
                energyScore: 6.2,
                estimatedWatts: 0.42,
                cpuPercent: 0.4,
                wakeupsPerSec: 12,
                isAnomaly: false,
                baselineScore: 5.8,
                history24h: [4, 5, 6, 5, 7, 6, 5, 6, 5, 6, 7, 6],
                history7d: [5, 6, 5, 6, 6, 5, 6],
                history30d: [5, 5, 6, 6, 5, 6, 6, 6, 6, 6],
                percentPerHour: 0.04,
                canControl: true
            ),
        ]

        return c
    }

    private static func renderSwiftUIOnly<V: View>(_ view: V, size: CGSize, scale: CGFloat, to url: URL) -> Bool {
        let wrapped = view
            .frame(width: size.width, height: size.height)
            .preferredColorScheme(.dark)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: wrapped)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        guard let cgImage = renderer.cgImage else { return false }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = size
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try pngData.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func renderView<V: View>(_ view: V, size: CGSize, scale: CGFloat, to url: URL) -> Bool {
        let wrapped = view
            .frame(width: size.width, height: size.height)
            .preferredColorScheme(.dark)
            .environment(\.colorScheme, .dark)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = true
        window.backgroundColor = NSColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1.0)
        window.contentView = hosting
        window.orderBack(nil)

        // Pump run loop briefly so SwiftUI ScrollView and AppKit controls finish layout
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()

        let pixelW = Int(size.width * scale)
        let pixelH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.orderOut(nil)
            return false
        }
        rep.size = size

        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return false
        }

        do {
            try pngData.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

private struct PopoverBackdrop: View {
    let title: String
    let coordinator: AppCoordinator
    let tab: PopoverTab

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.10, blue: 0.16),
                    Color(red: 0.05, green: 0.06, blue: 0.10),
                    Color(red: 0.03, green: 0.04, blue: 0.07),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle simulated macOS menu bar strip at top
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Text("ChargeBar")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "wifi")
                            .font(.system(size: 11, weight: .medium))
                        Text("82%")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.28), in: RoundedRectangle(cornerRadius: 5))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(Color.green.opacity(0.85), lineWidth: 1)
                            )
                            .foregroundStyle(.green)
                        Text("Sun 6:25 PM")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(Color.black.opacity(0.45))

                DropdownPopoverView(coordinator: coordinator, initialTab: tab)
                    .background(Color(red: 0.12, green: 0.13, blue: 0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 28, x: 0, y: 14)
            }
            .padding(.bottom, 24)
        }
    }
}

private struct NotchAlertPreviewBackdrop: View {
    let payload: ActiveAlertPayload
    let geometry: NotchGeometry

    var body: some View {
        let geometry = geometry.sized(for: payload, screenWidth: 1512)
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.26, blue: 0.38), Color(red: 0.10, green: 0.12, blue: 0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
            // Simulated menu bar
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.black.opacity(0.28))
                    .frame(height: max(24, geometry.notchHeight))
                if geometry.hasNotch {
                    // Hairline marking the bottom of the notch / menu bar, proving nothing hangs below.
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 1)
                }
                Spacer(minLength: 0)
            }
            NotchWingAlertView(
                payload: payload,
                geometry: geometry,
                animState: NotchAlertAnimationState(expanded: true),
                onDismiss: {}
            )
            if geometry.hasNotch {
                // Physical camera notch drawn on top, exactly as the hardware covers it.
                Rectangle()
                    .fill(Color.black)
                    .frame(width: geometry.notchWidth, height: geometry.notchHeight)
            }
        }
    }
}

private struct DynamicIslandPreviewCanvas: View {
    private func payload(_ title: String, _ subtitle: String, _ badge: String, _ symbol: String, _ hex: String) -> ActiveAlertPayload {
        ActiveAlertPayload(
            title: title, subtitle: subtitle, badgeText: badge, sfSymbol: symbol, colorHex: hex,
            position: .topCenter, glowEnabled: false, glowIntensity: 0, persistent: false
        )
    }

    var body: some View {
        let notched = NotchGeometry(hasNotch: true, notchWidth: 185, notchHeight: 32)
        let plain = NotchGeometry(hasNotch: false, notchWidth: 0, notchHeight: 0)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                NotchAlertPreviewBackdrop(payload: payload("Charge Limit Reached", "Holding at 80% on adapter power", "80%", "leaf.fill", "#30D158"), geometry: notched)
                NotchAlertPreviewBackdrop(payload: payload("Low Battery", "Plug in soon", "15%", "battery.25percent", "#FF453A"), geometry: notched)
            }
            HStack(spacing: 0) {
                NotchAlertPreviewBackdrop(payload: payload("AirPods Pro Low", "Case at 18%", "18%", "airpodspro", "#FF9F0A"), geometry: plain)
                NotchAlertPreviewBackdrop(payload: payload("Charger Connected", "AC", "AC", "bolt.fill", "#30D158"), geometry: plain)
            }
        }
    }
}

#endif
