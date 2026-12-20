import SwiftUI

/// The numbers the drops are debugged with.
struct DiagnosticsView: View {
    @EnvironmentObject var model: TunnelModel

    var body: some View {
        let s = model.status
        List {
          Group {
            summary(s)
            Section("Engine") {
                row("State", s.state)
                if let up = s.uptimeSeconds { row("Up for", Self.duration(up)) }
                if let m = s.memory {
                    row("Memory", String(format: "%.1f MB heap, %.1f MB total (limit %d)", m.heapMB, m.sysMB, m.limitMB))
                }
            }
            if let c = s.counters {
                Section {
                    row("Path updates from iOS", "\(c.pathUpdates)")
                    row("Passed on to the engine", "\(c.pathChanges)")
                    row("Network settings applied", "\(c.settingsApplied)")
                    row("Identical, not re-applied", "\(c.settingsSkipped)")
                } header: {
                    Text("Network changes")
                } footer: {
                    Text("Every change passed on makes the engine re-check its connections; updates that change nothing are dropped.")
                }
            }
            if let p = s.lastPath {
                Section("Current network") {
                    row("Interface", p.satisfied ? p.interface : "none")
                    row("IPv4 / IPv6", "\(p.ipv4 ? "yes" : "no") / \(p.ipv6 ? "yes" : "no")")
                    row("Expensive", p.expensive ? "yes" : "no")
                }
            }
            if !s.health.isEmpty {
                Section("Warnings") {
                    ForEach(s.health, id: \.self) { Text($0).font(.footnote).foregroundStyle(Tide.sand) }
                }
            }
          }
          .listRowBackground(Tide.surface)
        }
        .tideList()
        .navigationTitle("Diagnostics")
    }

    /// The headline numbers: how long it has held, and how much of the churn it kept away.
    @ViewBuilder private func summary(_ s: CoreStatus) -> some View {
        if s.uptimeSeconds != nil || s.counters != nil {
            Section {
                HStack(spacing: 0) {
                    stat(s.uptimeSeconds.map(Self.duration) ?? "–", "up")
                    if let c = s.counters {
                        stat("\(max(0, c.pathUpdates - c.pathChanges))", "blips rode out")
                        stat("\(c.settingsSkipped)", "re-applies saved")
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded).weight(.heavy)).monospacedDigit()
                .foregroundStyle(Tide.gradient).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(Tide.quiet)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundStyle(Tide.quiet).multilineTextAlignment(.trailing) }
    }

    static func duration(_ s: Double) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.day, .hour, .minute, .second]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return f.string(from: s) ?? "\(Int(s)) s"
    }
}
