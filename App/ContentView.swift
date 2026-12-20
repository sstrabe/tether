import SwiftUI

/// Home: the connection as one glowing node (tap to connect), what it rode out, and the devices
/// on the other end of the tether.
struct ContentView: View {
    @EnvironmentObject var model: TunnelModel
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmLogout = false

    var body: some View {
        NavigationStack {
            ZStack {
                Tide.night.ignoresSafeArea()
                ScrollView {
                    // the header scrolls with the content, so the orb's glow can reach up behind it
                    header
                    VStack(spacing: 22) {
                        hero
                        actions
                        if model.status.me != nil { exitNodeCard }
                        if !model.status.peers.isEmpty { devices }
                        tools
                    }
                    .padding(.horizontal)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .scrollBounceBehavior(.basedOnSize)
                .refreshable { await model.refresh() }
            }
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("Sign this device out of the tailnet?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { Task { await model.logout() } }
            }
            // Sign in opens the login page by itself once the engine has its URL.
            .onChange(of: model.authURL) { _, url in
                if let url, model.signInPending { model.consumeAuthURL(); openURL(url) }
            }
            // Settings live in the Settings app: pick up changes made there.
            .task { await model.syncFromSettingsApp() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.syncFromSettingsApp() } }
            }
        }
    }

    // MARK: header

    private var header: some View {
        HStack {
            Text("Tether").font(.system(.title2, design: .rounded).weight(.heavy)).foregroundStyle(Tide.gradient)
            Spacer()
            Menu {
                Button("Settings", systemImage: "gear") { openSettingsApp() }
                if model.status.me != nil {
                    Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmLogout = true }
                }
            } label: {
                Image(systemName: "slider.horizontal.3").font(.title3).foregroundStyle(Tide.quiet)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal)
    }

    // MARK: hero

    private var phase: LinkOrb.Phase {
        if model.isOn, ["NeedsLogin", "NeedsMachineAuth"].contains(model.status.state) { return .attention }
        if model.stateText == "Connected" { return .on }
        if model.isOn || model.vpnStatus == .disconnecting { return .working }
        return .off
    }

    private var hero: some View {
        VStack(spacing: 14) {
            Button {
                Task { model.isOn ? await model.turnOff() : await model.turnOn() }
            } label: {
                LinkOrb(phase: phase).frame(width: 220, height: 220)
            }
            .buttonStyle(.plain)
            .disabled(model.needsControlURL)
            .accessibilityLabel("Connected")
            .accessibilityValue(model.isOn ? "On" : "Off")
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier("power")
            .sensoryFeedback(.impact(weight: .medium), trigger: model.isOn)
            .sensoryFeedback(.success, trigger: phase == .on) { _, on in on }
            .padding(.vertical, 8)

            Text(model.stateText)
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                .foregroundStyle(phase == .on ? AnyShapeStyle(Tide.gradient) : AnyShapeStyle(Color.white))
                .contentTransition(.opacity)
                .animation(.smooth, value: model.stateText)

            if let me = model.status.me, let ip = me.ips.first {
                Text("\(me.shortName) · \(ip)")
                    .font(.system(.subheadline, design: .monospaced)).foregroundStyle(Tide.quiet)
                    .accessibilityIdentifier("self")
                    .contextMenu { Button("Copy IP") { UIPasteboard.general.string = ip } }
            } else if let tn = model.status.tailnetName {
                Text(tn).font(.subheadline).foregroundStyle(Tide.quiet)
            } else if !model.isOn && !model.needsControlURL {
                Text("Tap to connect").font(.subheadline).foregroundStyle(Tide.quiet)
            }

            if model.isOn, let c = model.status.counters, c.pathUpdates > 0 {
                steadiness(c)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// What Tether is for, in one line: network changes iOS reported that never reached the engine.
    private func steadiness(_ c: CoreStatus.Counters) -> some View {
        let absorbed = max(0, c.pathUpdates - c.pathChanges)
        return HStack(spacing: 6) {
            Image(systemName: "water.waves").foregroundStyle(Tide.mint)
            Text("\(absorbed)").fontWeight(.bold).monospacedDigit().foregroundStyle(.white)
            Text(absorbed == 1 ? "blip smoothed over" : "blips smoothed over").foregroundStyle(Tide.quiet)
        }
        .font(.footnote)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Tide.raised, in: .capsule)
    }

    // MARK: actions and messages

    @ViewBuilder private var actions: some View {
        VStack(spacing: 12) {
            if model.mode == .inApp {
                Label("Test mode: engine in the app, no tunnel", systemImage: "testtube.2")
                    .font(.footnote).foregroundStyle(Tide.sand)
            }
            if let err = model.lastError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Tide.coral).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(Tide.coral.opacity(0.1), in: .rect(cornerRadius: 16))
            }
            if model.needsControlURL {
                Button("Set up the control server") { openSettingsApp() }.buttonStyle(TideButton())
            } else if let url = model.authURL, model.status.state == "NeedsLogin" {
                Button("Sign in") { model.consumeAuthURL(); openURL(url) }
                    .buttonStyle(TideButton())
                    .accessibilityIdentifier("signin")
            } else if model.signInPending {
                HStack(spacing: 10) {
                    ProgressView().tint(Tide.mint)
                    Text("Getting the sign-in page…").foregroundStyle(Tide.quiet)
                }
                .frame(minHeight: 56)
            } else if model.offerSignIn {
                Button("Sign in") { Task { await model.signIn() } }
                    .buttonStyle(TideButton())
                    .accessibilityIdentifier("signin")
            } else if model.status.state == "NeedsMachineAuth" {
                Text("An admin has to approve this device in the tailnet.")
                    .font(.footnote).foregroundStyle(Tide.sand).multilineTextAlignment(.center)
            }
        }
    }

    private func openSettingsApp() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    // MARK: exit node

    private var exitNodes: [CoreStatus.Node] {
        model.status.peers.filter { $0.exitNodeOption == true }
            .sorted { $0.shortName.localizedCaseInsensitiveCompare($1.shortName) == .orderedAscending }
    }

    private var exitNodeCard: some View {
        let ip = model.settings.exitNode
        let using = !ip.isEmpty
        let current = model.status.peers.first { $0.ips.contains(ip) }
        return Menu {
            Picker("Exit node", selection: Binding(get: { ip }, set: { new in Task { await model.setExitNode(new) } })) {
                Text("None").tag("")
                ForEach(exitNodes) { n in
                    Text(n.online ? n.shortName : "\(n.shortName) (offline)").tag(n.ips.first ?? "")
                }
                if using && !exitNodes.contains(where: { $0.ips.contains(ip) }) {
                    Text(current?.shortName ?? ip).tag(ip)
                }
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: using ? "globe.europe.africa.fill" : "globe")
                    .font(.title2).foregroundStyle(using ? Tide.mint : Tide.quiet).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Exit node").font(.system(.headline, design: .rounded).weight(.bold)).foregroundStyle(.white)
                    Text(using ? (current?.shortName ?? ip) : "None")
                        .font(.subheadline).foregroundStyle(using ? Tide.mint : Tide.quiet)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Tide.quiet)
            }
            .padding(16)
            .tideCard(radius: 18)
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Tide.mint.opacity(using ? 0.5 : 0)))
        }
        .disabled(exitNodes.isEmpty && !using)
        .accessibilityIdentifier("exitNode")
    }

    // MARK: devices

    private var sortedPeers: [CoreStatus.Node] {
        model.status.peers.sorted {
            if $0.online != $1.online { return $0.online }
            if $0.isDirect != $1.isDirect { return $0.isDirect }
            return $0.shortName.localizedCaseInsensitiveCompare($1.shortName) == .orderedAscending
        }
    }

    private var devices: some View {
        let peers = model.status.peers
        let online = peers.filter(\.online).count
        let direct = peers.filter { $0.online && $0.isDirect }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Devices").font(.system(.headline, design: .rounded).weight(.bold))
                Spacer()
                Text("\(online) online · \(direct) direct").font(.caption).monospacedDigit().foregroundStyle(Tide.quiet)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            ForEach(Array(sortedPeers.enumerated()), id: \.element.id) { i, peer in
                if i > 0 { Rectangle().fill(Tide.hairline).frame(height: 1).padding(.leading, 40) }
                PeerRow(peer: peer)
            }
        }
        .padding(.bottom, 6)
        .tideCard()
    }

    // MARK: tools

    private var tools: some View {
        HStack(spacing: 12) {
            NavigationLink { DiagnosticsView() } label: { toolTile("Diagnostics", "waveform.path.ecg") }
            NavigationLink { LogView() } label: { toolTile("Log", "text.alignleft") }
        }
    }

    private func toolTile(_ title: String, _ symbol: String) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(Tide.mint)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Tide.quiet)
        }
        .padding(16)
        .tideCard(radius: 18)
    }
}

/// The connection as a node: dim when off, the cable drawing itself while connecting, a slow
/// glow when connected, sand when it waits on someone.
struct LinkOrb: View {
    enum Phase { case off, working, attention, on }
    var phase: Phase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase == .off || phase == .attention)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let breath = 0.5 + 0.5 * sin(t * 2 * .pi / 3.2)
            ZStack {
                // the glow
                Circle()
                    .fill(phase == .attention ? Tide.sand : Tide.mint)
                    .blur(radius: 36)
                    .opacity(phase == .on ? 0.35 + 0.2 * breath : (phase == .off ? 0 : 0.18))
                    .scaleEffect(phase == .on ? 0.92 + 0.06 * breath : 0.9)
                // track
                Circle().strokeBorder(Tide.raised, lineWidth: 6)
                if phase == .working {
                    Circle()
                        .trim(from: 0, to: 0.28)
                        .stroke(Tide.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .padding(3)
                        .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 1.4) / 1.4 * 360))
                }
                // the node
                Circle()
                    .fill(phase == .on ? AnyShapeStyle(Tide.gradient) : AnyShapeStyle(Tide.surface))
                    .overlay(Circle().strokeBorder(Tide.hairline))
                    .padding(16)
                TetherMark(progress: markProgress(t), lit: phase != .off, color: markColor)
                    .padding(phase == .on ? 34 : 40)
            }
        }
        .animation(.smooth(duration: 0.5), value: phase)
    }

    private var markColor: Color {
        switch phase {
        case .on: return .white
        case .working: return Tide.mint
        case .attention: return Tide.sand
        case .off: return Tide.quiet
        }
    }

    private func markProgress(_ t: TimeInterval) -> CGFloat {
        switch phase {
        case .on: return 1
        case .off: return 0.12
        case .attention: return 0.5
        case .working: return CGFloat(0.12 + 0.88 * (t.truncatingRemainder(dividingBy: 1.8) / 1.8))
        }
    }
}

struct PeerRow: View {
    var peer: CoreStatus.Node

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(Tide.path(peer)).frame(width: 10, height: 10)
                .shadow(color: peer.online ? Tide.path(peer).opacity(0.7) : .clear, radius: 5)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(peer.shortName).font(.body.weight(.medium))
                        .foregroundStyle(peer.online ? Color.white : Tide.quiet)
                    if peer.exitNode == true {
                        Text("exit").font(.caption2.weight(.bold)).foregroundStyle(Tide.night)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Tide.mint, in: .capsule)
                    }
                }
                Text(peer.ips.first ?? "").font(.system(.caption, design: .monospaced)).foregroundStyle(Tide.quiet)
            }
            Spacer()
            if peer.online {
                Text(peer.isDirect ? "direct" : "relay \(peer.relay ?? "")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Tide.path(peer))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Tide.path(peer).opacity(0.12), in: .capsule)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(.rect)
        .contextMenu {
            if let ip = peer.ips.first { Button("Copy IP") { UIPasteboard.general.string = ip } }
            if let dns = peer.dnsName { Button("Copy name") { UIPasteboard.general.string = dns } }
        }
    }
}
