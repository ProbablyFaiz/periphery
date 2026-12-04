import PeripheryCore
import SwiftUI

/// Battery dial + network throughput, shown opposite the clock.
struct SystemStatsView: View {
    let stats: SystemStatsStore

    var body: some View {
        HStack(alignment: .center, spacing: 30) {
            if let battery = stats.battery {
                Button {
                    stats.showingBatteryDetails.toggle()
                } label: {
                    BatteryDial(battery: battery)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                // The detail card is drawn by WidgetView at the root, anchored here, so a click
                // anywhere else in the widget can dismiss it.
                .anchorPreference(key: BatteryDialAnchor.self, value: .bounds) { $0 }
            }
            NetworkReadout(network: stats.network)
        }
    }
}

/// Outer ring: charge level. Inner ring (when plugged in): power drawn from the charger,
/// as a fraction of the adapter's rating.
struct BatteryDial: View {
    let battery: BatteryStatus
    private let size: CGFloat = 96

    private var isLow: Bool { !battery.isPluggedIn && battery.percent <= 20 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 5)
            Circle()
                .trim(from: 0, to: CGFloat(battery.percent) / 100)
                .stroke(isLow ? Theme.warning : Color.white.opacity(0.8),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))

            if let watts = battery.inputWatts {
                let fraction = battery.adapterWatts.map { min(watts / max($0, 1), 1) } ?? 0
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: 2.5)
                    .padding(10)
                Circle()
                    .trim(from: 0, to: CGFloat(fraction))
                    .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(10)
            }

            VStack(spacing: 1) {
                Text("\(battery.percent)%")
                    .font(.system(size: 21, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(isLow ? Theme.warning : Theme.primary)
                if let watts = battery.inputWatts {
                    HStack(spacing: 2) {
                        Image(systemName: "bolt.fill").font(.system(size: 9))
                        Text("\(Int(watts.rounded())) W").monospacedDigit()
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                } else {
                    Image(systemName: "battery.75percent")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

struct NetworkReadout: View {
    let network: NetworkStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            rateRow(symbol: "arrow.up", bytesPerSecond: network.uploadBytesPerSecond)
            rateRow(symbol: "arrow.down", bytesPerSecond: network.downloadBytesPerSecond)
            HStack(spacing: 7) {
                Image(systemName: mediumSymbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(mediumLabel)
                    .lineLimit(1)
            }
            .font(.system(size: 14))
            .foregroundStyle(Theme.tertiary)
            .padding(.top, 2)
        }
        .frame(width: 190, alignment: .leading)
    }

    private func rateRow(symbol: String, bytesPerSecond: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
                .frame(width: 16)
            Text(Units.byteRate(bytesPerSecond: bytesPerSecond))
                .font(.system(size: 16, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .contentTransition(.identity)
        }
    }

    private var mediumSymbol: String {
        switch network.medium {
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .other: "network"
        case .none: "wifi.slash"
        }
    }

    private var mediumLabel: String {
        switch network.medium {
        case .wifi: network.wifiNetwork.map { "Wi-Fi · \($0)" } ?? "Wi-Fi"
        case .ethernet: "Ethernet" + (network.interfaceName.map { " · \($0)" } ?? "")
        case .other: "Connected"
        case .none: "Offline"
        }
    }
}

struct BatteryDialAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Opened by clicking the dial: power flow, time estimates, and battery health.
struct BatteryDetailCard: View {
    let battery: BatteryStatus
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(statusLine)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.primary)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.tertiary)
            }

            section("Power") {
                if let adapter = battery.adapterWatts {
                    row("Adapter", adapterLine(adapter))
                }
                if let input = battery.inputWatts { row("Drawing from charger", watts(input)) }
                if let system = battery.systemWatts { row("Mac is using", watts(system)) }
                if let b = battery.batteryWatts, abs(b) >= 0.5 {
                    row(b > 0 ? "Charging battery at" : "Battery supplying", watts(abs(b)))
                }
            }

            section("Battery") {
                row("Charge", "\(battery.percent)%")
                if let health = battery.healthPercent { row("Maximum capacity", "\(health)%") }
                if let condition = battery.condition { row("Condition", condition) }
                if let cycles = battery.cycleCount { row("Cycle count", "\(cycles)") }
                if let full = battery.fullChargeCapacity, let design = battery.designCapacity {
                    row("Capacity", "\(full.formatted()) / \(design.formatted()) mAh")
                }
                if let v = battery.voltage { row("Voltage", String(format: "%.2f V", v)) }
            }
        }
        .padding(18)
        .frame(width: 320)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.88)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.05)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 24, y: 10)
    }

    private var statusLine: String {
        if battery.isPluggedIn {
            if let m = battery.minutesToFull, battery.isCharging { return "Charging · full in \(duration(m))" }
            if battery.isCharging { return "Charging" }
            if battery.isFullyCharged || battery.percent >= 100 { return "Fully charged" }
            return "Plugged in · not charging"   // e.g. Optimized Battery Charging holding at 80%
        }
        if let m = battery.minutesToEmpty { return "On battery · \(duration(m)) left" }
        return "On battery"
    }

    private func adapterLine(_ w: Double) -> String {
        var s = "\(Int(w)) W"
        if let v = battery.adapterVolts, let a = battery.adapterAmps {
            s += String(format: " · %.0f V / %.1f A", v, a)
        }
        return s
    }

    private func watts(_ w: Double) -> String { String(format: w < 10 ? "%.1f W" : "%.0f W", w) }

    private func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.tertiary)
            content()
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Theme.tertiary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().foregroundStyle(Theme.secondary)
        }
        .font(.system(size: 14))
    }
}
