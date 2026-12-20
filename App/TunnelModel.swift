import Foundation
import NetworkExtension
import SwiftUI

/// Owns the VPN configuration and talks to the extension. In test mode (simulator) it runs the core
/// in the app instead, without a tunnel, so the UI and the control-server login can be exercised
/// where no packet tunnel can run.
@MainActor
final class TunnelModel: ObservableObject {
    enum Mode: String { case tunnel, inApp }

    @Published var settings = TetherSettings.load()
    @Published private(set) var status = CoreStatus.notRunning
    @Published private(set) var vpnStatus: NEVPNStatus = .invalid
    @Published private(set) var lastError: String?
    @Published private(set) var authURL: URL?
    /// Set by signIn(): open the login page as soon as the engine has a URL for it.
    @Published var signInPending = false
    @Published var mode: Mode = UserDefaults.standard.string(forKey: "mode").flatMap(Mode.init) ?? TunnelModel.defaultMode

    private var manager: NETunnelProviderManager?
    private var poll: Timer?
    private var inAppRunning = false
    private var observer: NSObjectProtocol?

    static var defaultMode: Mode {
        #if targetEnvironment(simulator)
        return .inApp
        #else
        return .tunnel
        #endif
    }

    init() {
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] note in
            guard let conn = note.object as? NEVPNConnection else { return }
            Task { @MainActor in self?.statusChanged(conn) }
        }
        Task { await load() }
        poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    var isOn: Bool {
        switch mode {
        case .tunnel: return [.connected, .connecting, .reasserting].contains(vpnStatus)
        case .inApp: return inAppRunning
        }
    }

    var stateText: String {
        if mode == .tunnel {
            switch vpnStatus {
            case .invalid: return "Not set up"
            case .disconnected: return "Off"
            case .connecting: return "Connecting"
            case .reasserting: return "Reconnecting"
            case .disconnecting: return "Turning off"
            case .connected: return status.state == "Running" ? "Connected" : Self.describe(status.state)
            @unknown default: return "Unknown"
            }
        }
        return inAppRunning ? Self.describe(status.state) : "Off"
    }

    static func describe(_ state: String) -> String {
        switch state {
        case "NeedsLogin": return "Needs sign-in"
        case "NeedsMachineAuth": return "Waiting for approval"
        case "Starting": return "Starting"
        case "Running": return "Connected"
        case "Stopped": return "Stopped"
        case "NotRunning": return "Off"
        default: return state
        }
    }

    /// A tunnel that ends by itself says why: the extension's own start error, else what iOS
    /// recorded for the connection.
    private func statusChanged(_ conn: NEVPNConnection) {
        let was = vpnStatus
        vpnStatus = conn.status
        if conn.status == .connected { lastError = nil }
        guard conn.status == .disconnected, was != .disconnected, was != .invalid else { return }
        signInPending = false
        let d = UserDefaults(suiteName: Tether.appGroup)
        if let msg = d?.string(forKey: Tether.startErrorKey),
           let at = d?.object(forKey: Tether.startErrorKey + "At") as? Date, at.timeIntervalSinceNow > -60 {
            lastError = msg
            return
        }
        conn.fetchLastDisconnectError { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.lastError = "Tunnel stopped: \(error.localizedDescription)" }
        }
    }

    var needsControlURL: Bool { settings.controlURL.isEmpty }
    /// Whether to offer Sign in: the engine says it needs a login, or it is off and this device
    /// has never been connected (a node key that worked once comes back without a login).
    var offerSignIn: Bool {
        if status.state == "NeedsLogin" { return true }
        return !isOn && !UserDefaults.standard.bool(forKey: "hasConnected")
    }

    /// One step from "off and never signed in" to the login page: starts the engine if needed,
    /// asks it for a login, and the view opens the URL when it arrives.
    func signIn() async {
        lastError = nil
        signInPending = true
        if !isOn {
            await turnOn()
            if lastError != nil { signInPending = false; return }
        }
        // The extension asks for a URL by itself on NeedsLogin; this covers a running engine.
        for _ in 0..<15 {
            await refresh()
            if authURL != nil || !signInPending { return }
            if ["Running", "NeedsMachineAuth"].contains(status.state) { signInPending = false; return }
            if status.state == "NeedsLogin" { await login(); if authURL != nil { return } }
            try? await Task.sleep(for: .seconds(1))
        }
        if signInPending && authURL == nil && lastError == nil {
            lastError = "No sign-in link from the control server yet. Check the log."
        }
        signInPending = false
    }

    /// The view opened the login page.
    func consumeAuthURL() { signInPending = false }

    // MARK: - VPN configuration

    func load() async {
        guard mode == .tunnel else { return }
        do {
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = all.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == Tether.tunnelBundleID }
            vpnStatus = manager?.connection.status ?? .invalid
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Writes the configuration iOS keeps for us: our extension, the settings it needs, and the
    /// on-demand rule that brings the tunnel back by itself whenever it is down.
    private func saveConfiguration() async throws -> NETunnelProviderManager {
        let m = manager ?? NETunnelProviderManager()
        let proto = (m.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Tether.tunnelBundleID
        proto.serverAddress = URL(string: settings.controlURL)?.host ?? "tailnet"
        proto.providerConfiguration = settings.providerConfiguration
        proto.disconnectOnSleep = false
        m.protocolConfiguration = proto
        m.localizedDescription = "Tether"
        let connect = NEOnDemandRuleConnect()
        connect.interfaceTypeMatch = .any
        m.onDemandRules = [connect]
        m.isOnDemandEnabled = settings.alwaysOn
        m.isEnabled = true
        try await m.saveToPreferences()
        try await m.loadFromPreferences()
        manager = m
        return m
    }

    // MARK: - Settings app

    /// Takes what the Settings app wrote (Settings.bundle, the app's standard defaults) and applies
    /// it when it changed. The exit node isn't there: it is picked on the home screen.
    func syncFromSettingsApp() async {
        let d = UserDefaults.standard
        guard d.object(forKey: "alwaysOn") != nil else {
            // First run with the Settings page: show the current settings there.
            d.set(settings.controlURL, forKey: "controlURL")
            d.set(settings.hostname, forKey: "hostname")
            d.set(settings.alwaysOn, forKey: "alwaysOn")
            d.set(settings.acceptRoutes, forKey: "acceptRoutes")
            d.set(settings.acceptDNS, forKey: "acceptDNS")
            d.set(mode.rawValue, forKey: "mode")
            return
        }
        var s = settings
        let url = (d.string(forKey: "controlURL") ?? "").trimmingCharacters(in: .whitespaces)
        if url.isEmpty || url.hasPrefix("https://") {
            s.controlURL = url
        } else {
            lastError = "The control server needs an https:// address."
        }
        if s.controlURL.isEmpty,
           let managed = d.dictionary(forKey: "com.apple.configuration.managed")?["ControlURL"] as? String {
            s.controlURL = managed
        }
        s.hostname = (d.string(forKey: "hostname") ?? "").trimmingCharacters(in: .whitespaces)
        s.alwaysOn = d.bool(forKey: "alwaysOn")
        s.acceptRoutes = d.bool(forKey: "acceptRoutes")
        s.acceptDNS = d.bool(forKey: "acceptDNS")

        let m = d.string(forKey: "mode").flatMap(Mode.init) ?? Self.defaultMode
        if m != mode { await setMode(m) }
        if s != settings {
            settings = s
            await applySettings()
        }
    }

    /// Picks the exit node (its Tailscale IP; "" for none) and reconnects with it.
    func setExitNode(_ ip: String) async {
        guard ip != settings.exitNode else { return }
        settings.exitNode = ip
        await applySettings()
    }

    func applySettings() async {
        settings.save()
        guard mode == .tunnel else { return }
        if manager == nil { await load() }
        guard manager != nil else { return }
        do {
            let wasUp = isOn
            let m = try await saveConfiguration()
            // A running extension keeps the settings it started with: restart it so a change
            // (an exit node above all) applies now rather than at some later reconnect.
            if wasUp {
                m.connection.stopVPNTunnel()
                for _ in 0..<50 where m.connection.status != .disconnected {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                // With Always on, on-demand may already be bringing it back.
                if m.connection.status == .disconnected { try? m.connection.startVPNTunnel() }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - On/off

    func turnOn() async {
        lastError = nil
        guard !settings.controlURL.isEmpty else {
            lastError = "Set the control server in Settings first."
            return
        }
        settings.save()
        switch mode {
        case .tunnel:
            do {
                let m = try await saveConfiguration()
                try m.connection.startVPNTunnel()
            } catch {
                lastError = error.localizedDescription
            }
        case .inApp:
            startInApp()
        }
    }

    func turnOff() async {
        switch mode {
        case .tunnel:
            guard let m = manager else { return }
            // Without this, the on-demand rule would start it again at once.
            m.isOnDemandEnabled = false
            try? await m.saveToPreferences()
            m.connection.stopVPNTunnel()
        case .inApp:
            Core.shared.stop()
            inAppRunning = false
            status = .notRunning
        }
    }

    func setMode(_ m: Mode) async {
        if isOn { await turnOff() }
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: "mode")
        await load()
        await refresh()
    }

    private func startInApp() {
        let dir = Tether.containerURL.appendingPathComponent("inapp-state", isDirectory: true)
        let core = Core.shared
        core.onEvent = { [weak self] ev in
            guard ev.kind == "browseToURL", let s = ev.url, let url = URL(string: s) else { return }
            Task { @MainActor in self?.authURL = url }
        }
        do {
            try core.start(settings.coreConfig(stateDir: dir, tunFD: -1))
            inAppRunning = true
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Talking to the engine

    func refresh() async {
        switch mode {
        case .inApp:
            status = inAppRunning ? Core.shared.status() : .notRunning
        case .tunnel:
            guard let m = manager, m.connection.status == .connected || m.connection.status == .reasserting else {
                status = .notRunning
                return
            }
            if let r = await send(.init(command: .status)), let s = r.status { status = s }
            // Login URLs from an earlier run are stale: only take one the extension got lately.
            let d = UserDefaults(suiteName: Tether.appGroup)
            if let s = d?.string(forKey: "authURL"),
               let at = d?.object(forKey: "authURLAt") as? Date, at.timeIntervalSinceNow > -600 {
                authURL = URL(string: s)
            }
        }
        if let s = status.authURL, !s.isEmpty { authURL = URL(string: s) }
        if status.state == "Running" {
            authURL = nil
            UserDefaults.standard.set(true, forKey: "hasConnected")
        }
    }

    func login() async {
        switch mode {
        case .inApp:
            do { try Core.shared.login() } catch { lastError = error.localizedDescription }
        case .tunnel:
            if let r = await send(.init(command: .login)), let e = r.error { lastError = e }
        }
        await refresh()
    }

    func logout() async {
        UserDefaults.standard.set(false, forKey: "hasConnected")
        switch mode {
        case .inApp:
            do { try Core.shared.logout() } catch { lastError = error.localizedDescription }
        case .tunnel:
            if let r = await send(.init(command: .logout)), let e = r.error { lastError = e }
        }
        await refresh()
    }

    func logs() async -> [String] {
        switch mode {
        case .inApp: return Core.shared.logs(2000)
        case .tunnel:
            if let l = await send(.init(command: .logs, lines: 2000))?.logs, !l.isEmpty { return l }
            // Tunnel down: the engine's log file in the app group survives it.
            var lines = (try? String(contentsOf: Tether.tunnelLogURL, encoding: .utf8))?
                .split(separator: "\n").suffix(2000).map(String.init) ?? []
            if let e = UserDefaults(suiteName: Tether.appGroup)?.string(forKey: Tether.startErrorKey) {
                lines.append("last start failed: \(e)")
            }
            return lines
        }
    }

    private func send(_ req: ProviderRequest) async -> ProviderReply? {
        guard let session = manager?.connection as? NETunnelProviderSession,
              let data = try? JSONEncoder().encode(req) else { return nil }
        return await withCheckedContinuation { cont in
            do {
                try session.sendProviderMessage(data) { reply in
                    cont.resume(returning: reply.flatMap { try? JSONDecoder().decode(ProviderReply.self, from: $0) })
                }
            } catch {
                cont.resume(returning: nil)
            }
        }
    }
}
