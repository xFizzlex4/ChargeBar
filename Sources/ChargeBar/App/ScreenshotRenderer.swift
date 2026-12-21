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
                CGSize(width: 760, height: 420)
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
            sailingEnabled: true,
            sailingDriftPercent: 5,
            autoDischargeEnabled: true,
            topUpTo100Active: false,
            magSafeLEDEnabled: true
        )
        c.chargeLimit.careState = .heldAtLimit

        c.devices = [
            DeviceBattery(
                id: "demo-mouse",
                name: "Magic Mouse",
                category: .mouse,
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

        c.energyApps = [
            EnergyAppSample(
                pid: 101,
                bundleId: "com.apple.dt.Xcode",
                name: "Xcode",
                energyScore: 68.4,
                estimatedWatts: 4.82,
                cpuPercent: 34.2,
                wakeupsPerSec: 410,
                isAnomaly: true,
                baselineScore: 28.0,
                history24h: [12, 18, 22, 19, 31, 45, 58, 68, 64, 52, 61, 68],
                history7d: [24, 30, 28, 35, 42, 39, 68],
                history30d: [20, 22, 26, 25, 31, 29, 34, 38, 41, 68]
            ),
            EnergyAppSample(
                pid: 102,
                bundleId: "com.apple.Safari",
                name: "Safari",
                energyScore: 31.5,
                estimatedWatts: 2.34,
                cpuPercent: 14.8,
                wakeupsPerSec: 215,
                isAnomaly: false,
                baselineScore: 26.0,
                history24h: [18, 24, 29, 27, 25, 30, 33, 28, 31, 29, 32, 31],
                history7d: [25, 27, 26, 29, 28, 30, 31],
                history30d: [24, 26, 25, 28, 27, 29, 30, 28, 31, 31]
            ),
            EnergyAppSample(
                pid: 103,
                bundleId: "com.tinyspeck.slackmacgap",
                name: "Slack",
                energyScore: 19.2,
                estimatedWatts: 1.41,
                cpuPercent: 7.6,
                wakeupsPerSec: 162,
                isAnomaly: false,
                baselineScore: 17.5,
                history24h: [14, 16, 15, 19, 18, 21, 17, 20, 18, 19, 18, 19],
                history7d: [16, 18, 17, 19, 18, 17, 19],
                history30d: [15, 16, 17, 18, 17, 18, 19, 18, 19, 19]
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
                history30d: [9, 10, 10, 11, 10, 11, 10, 11, 11, 11]
            ),
            EnergyAppSample(
                pid: 105,
                bundleId: "com.apple.Terminal",
                name: "Terminal",
                energyScore: 6.2,
                estimatedWatts: 0.42,
                cpuPercent: 2.3,
                wakeupsPerSec: 44,
                isAnomaly: false,
                baselineScore: 5.8,
                history24h: [4, 5, 6, 5, 7, 6, 5, 6, 5, 6, 7, 6],
                history7d: [5, 6, 5, 6, 6, 5, 6],
                history30d: [5, 5, 6, 6, 5, 6, 6, 6, 6, 6]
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

private struct DynamicIslandPreviewCanvas: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.09, blue: 0.14),
                    Color(red: 0.04, green: 0.05, blue: 0.08),
                    Color(red: 0.09, green: 0.05, blue: 0.08),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            ScreenGlowView(color: Color(hex: "#FF453A"), intensity: 0.85, staticActive: true)
                .padding(8)

            VStack(spacing: 28) {
                // Top simulated menu bar
                HStack {
                    Text("ChargeBar")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    HStack(spacing: 8) {
                        Text("15%")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.32), in: RoundedRectangle(cornerRadius: 5))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(Color.red.opacity(0.9), lineWidth: 1)
                            )
                            .foregroundStyle(.red)
                        Text("Sun 6:25 PM")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(.horizontal, 18)
                .frame(height: 28)
                .background(Color.black.opacity(0.45))

                VStack(spacing: 20) {
                    DynamicIslandPillView(
                        payload: ActiveAlertPayload(
                            title: "Low Battery",
                            subtitle: "Plug in soon, ~38 min left at 14.2 W",
                            badgeText: "15%",
                            sfSymbol: "battery.25percent",
                            colorHex: "#FF453A",
                            position: .topCenter,
                            glowEnabled: true,
                            glowIntensity: 0.85,
                            persistent: true
                        ),
                        initiallyAppeared: true,
                        onDismiss: {}
                    )

                    DynamicIslandPillView(
                        payload: ActiveAlertPayload(
                            title: "Charge Limit Reached",
                            subtitle: "Held at 80% in Sailing Mode",
                            badgeText: "80%",
                            sfSymbol: "leaf.fill",
                            colorHex: "#30D158",
                            position: .topCenter,
                            glowEnabled: false,
                            glowIntensity: 0,
                            persistent: false
                        ),
                        initiallyAppeared: true,
                        onDismiss: {}
                    )

                    DynamicIslandPillView(
                        payload: ActiveAlertPayload(
                            title: "AirPods Pro Low",
                            subtitle: "Case at 18% (Left 84%, Right 82%)",
                            badgeText: "18%",
                            sfSymbol: "airpodspro",
                            colorHex: "#FF9F0A",
                            position: .topCenter,
                            glowEnabled: false,
                            glowIntensity: 0,
                            persistent: false
                        ),
                        initiallyAppeared: true,
                        onDismiss: {}
                    )
                }

                Spacer()
            }
        }
    }
}
