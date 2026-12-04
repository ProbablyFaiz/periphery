import CoreWLAN
import Darwin
import Foundation
import IOKit
import IOKit.ps
import Network
import Observation
import PeripheryCore

struct BatteryStatus: Equatable {
    var percent: Int
    var isPluggedIn: Bool
    var isCharging: Bool
    var isFullyCharged: Bool
    /// Power currently drawn from the charger (W), when plugged in.
    var inputWatts: Double?
    /// The charger's rating (W), when known.
    var adapterWatts: Double?

    // Details (shown when the dial is clicked)
    var cycleCount: Int?
    var designCapacity: Int?          // mAh
    var fullChargeCapacity: Int?      // mAh, what the battery holds today
    var condition: String?            // macOS's health assessment
    var minutesToEmpty: Int?
    var minutesToFull: Int?
    var systemWatts: Double?          // what the Mac is consuming right now
    var batteryWatts: Double?         // + charging, − discharging
    var voltage: Double?              // V
    var adapterVolts: Double?
    var adapterAmps: Double?
    var notChargingReason: Int?

    /// Full-charge capacity as a share of design capacity (capped at 100, as macOS shows it).
    var healthPercent: Int? {
        guard let full = fullChargeCapacity, let design = designCapacity, design > 0 else { return nil }
        return min(100, Int((Double(full) / Double(design) * 100).rounded()))
    }
}

struct NetworkStatus: Equatable {
    enum Medium { case wifi, ethernet, other, none }
    var uploadBytesPerSecond: Double = 0
    var downloadBytesPerSecond: Double = 0
    var medium: Medium = .none
    var interfaceName: String?
    var wifiNetwork: String?
}

/// Polls battery (IOKit) and network throughput (kernel interface counters) for the widget.
@MainActor
@Observable
final class SystemStatsStore {
    private(set) var battery: BatteryStatus?
    private(set) var network = NetworkStatus()

    /// Whether the battery detail card is open.
    var showingBatteryDetails = ProcessInfo.processInfo.environment["PERIPHERY_SHOW_BATTERY"] != nil

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var lastCounters: (date: Date, rx: UInt64, tx: UInt64)?
    @ObservationIgnored private var smoothedDown: Double = 0
    @ObservationIgnored private var smoothedUp: Double = 0
    @ObservationIgnored private var lastPublished = Date.distantPast

    func start() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            // Skip VPN tunnels (type .other) to find the physical link actually carrying traffic.
            let primary = path.availableInterfaces.first { $0.type == .wifi || $0.type == .wiredEthernet }
            let medium: NetworkStatus.Medium = switch primary?.type {
            case .wifi: .wifi
            case .wiredEthernet: .ethernet
            case .none: path.status == .satisfied ? .other : .none
            default: .other
            }
            let name = primary?.name
            Task { @MainActor in self?.updatePath(medium: medium, interface: name) }
        }
        pathMonitor.start(queue: .global(qos: .utility))

        loop = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                self?.sampleNetwork()
                if tick % 5 == 0 { self?.battery = Self.readBattery() }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func updatePath(medium: NetworkStatus.Medium, interface: String?) {
        network.medium = medium
        network.interfaceName = interface
        // SSID access is gated on Location Services, which the weather feature already requests.
        network.wifiNetwork = medium == .wifi ? CWWiFiClient.shared().interface()?.ssid() : nil
    }

    private func sampleNetwork() {
        let now = Date()
        let (rx, tx) = Self.physicalInterfaceTotals()
        defer { lastCounters = (now, rx, tx) }
        guard let last = lastCounters else { return }
        let dt = now.timeIntervalSince(last.date)
        let down = Units.rate(previous: last.rx, current: rx, seconds: dt)
        let up = Units.rate(previous: last.tx, current: tx, seconds: dt)
        // Smooth over ~10 s of 2 s samples, then only change what's on screen at most every
        // 6 s, and only when the change is meaningful, so the readout stays still.
        smoothedDown = 0.3 * down + 0.7 * smoothedDown
        smoothedUp = 0.3 * up + 0.7 * smoothedUp
        if now.timeIntervalSince(lastPublished) >= 6 {
            var changed = false
            if Units.isMeaningfulChange(from: network.downloadBytesPerSecond, to: smoothedDown) {
                network.downloadBytesPerSecond = smoothedDown
                changed = true
            }
            if Units.isMeaningfulChange(from: network.uploadBytesPerSecond, to: smoothedUp) {
                network.uploadBytesPerSecond = smoothedUp
                changed = true
            }
            if changed { lastPublished = now }
        }
        if network.medium == .wifi, network.wifiNetwork == nil {
            network.wifiNetwork = CWWiFiClient.shared().interface()?.ssid()
        }
    }

    /// Sums 64-bit byte counters across physical interfaces (`en*`). Tunnels, bridges and
    /// AWDL are excluded so VPN traffic isn't double counted.
    private static func physicalInterfaceTotals() -> (rx: UInt64, tx: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return (0, 0) }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return (0, 0) }

        var rx: UInt64 = 0, tx: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= length {
                    let msg = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(msg.ifm_index), &nameBuffer) != nil {
                        let name = String(decoding: nameBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if name.hasPrefix("en") {
                            rx &+= msg.ifm_data.ifi_ibytes
                            tx &+= msg.ifm_data.ifi_obytes
                        }
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (rx, tx)
    }

    private static func readBattery() -> BatteryStatus? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any]
        else { return nil }

        let current = dict["CurrentCapacity"] as? Int ?? 0
        let max = dict["MaxCapacity"] as? Int ?? 100
        let plugged = dict["ExternalConnected"] as? Bool ?? false
        let telemetry = dict["PowerTelemetryData"] as? [String: Any]
        let adapter = dict["AdapterDetails"] as? [String: Any]
        let inputMilliwatts = telemetry?["SystemPowerIn"] as? Int
        let batteryData = dict["BatteryData"] as? [String: Any]
        let minutes = { (key: String) -> Int? in
            guard let m = dict[key] as? Int, m > 0, m < 65535 else { return nil }  // 65535 = still estimating
            return m
        }
        let mW = { (v: Any?) in (v as? Int).map { Double($0) / 1000 } }

        return BatteryStatus(
            percent: max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current,
            isPluggedIn: plugged,
            isCharging: dict["IsCharging"] as? Bool ?? false,
            isFullyCharged: dict["FullyCharged"] as? Bool ?? false,
            inputWatts: plugged ? inputMilliwatts.map { Double($0) / 1000 } : nil,
            adapterWatts: plugged ? (adapter?["Watts"] as? Int).map(Double.init) : nil,
            cycleCount: dict["CycleCount"] as? Int,
            designCapacity: (batteryData?["DesignCapacity"] as? Int) ?? (dict["DesignCapacity"] as? Int),
            // On Apple silicon these live in the nested BatteryData dictionary.
            fullChargeCapacity: (batteryData?["AppleRawMaxCapacity"] as? Int) ?? (dict["AppleRawMaxCapacity"] as? Int),
            condition: batteryCondition(),
            minutesToEmpty: plugged ? nil : (minutes("AvgTimeToEmpty") ?? minutes("TimeRemaining")),
            minutesToFull: plugged ? minutes("AvgTimeToFull") : nil,
            systemWatts: mW(telemetry?["SystemLoad"]),
            batteryWatts: mW(telemetry?["BatteryPower"]).map { plugged ? $0 : -abs($0) },
            voltage: (dict["Voltage"] as? Int).map { Double($0) / 1000 },
            adapterVolts: plugged ? (adapter?["AdapterVoltage"] as? Int).map { Double($0) / 1000 } : nil,
            adapterAmps: plugged ? (adapter?["Current"] as? Int).map { Double($0) / 1000 } : nil,
            notChargingReason: (dict["ChargerData"] as? [String: Any])?["NotChargingReason"] as? Int
        )
    }

    /// macOS's battery health assessment ("Good" is what System Settings shows as "Normal").
    private static func batteryCondition() -> String? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }
            switch desc[kIOPSBatteryHealthKey] as? String {
            case "Good": return "Normal"
            case "Fair", "Poor": return "Service recommended"
            case let other?: return other
            case nil: return nil
            }
        }
        return nil
    }
}
