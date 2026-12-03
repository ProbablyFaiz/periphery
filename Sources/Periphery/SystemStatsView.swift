import PeripheryCore
import SwiftUI

/// Battery dial + network throughput, shown opposite the clock.
struct SystemStatsView: View {
    let stats: SystemStatsStore

    var body: some View {
        HStack(alignment: .center, spacing: 30) {
            if let battery = stats.battery {
                BatteryDial(battery: battery)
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
