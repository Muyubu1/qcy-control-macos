import SwiftUI
import ServiceManagement

// MARK: - Views

struct BatteryView: View {
    let title: String
    let b: Battery

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: b.charging ? "battery.100.bolt" : icon)
                .foregroundStyle((0..<20).contains(b.level) ? Color.red : (b.level < 0 ? Color.secondary : Color.primary))
            Text(b.level < 0 ? "–" : "\(b.level)%")
                .font(.system(.body, design: .rounded).monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    var icon: String {
        switch b.level {
        case ..<0: "battery.0"
        case ..<25: "battery.25"
        case ..<50: "battery.50"
        case ..<75: "battery.75"
        default: "battery.100"
        }
    }
}

private enum AppTab: Int, Hashable {
    case sound = 0
    case eq = 1
    case touch = 2
}

struct ContentView: View {
    @ObservedObject var dev: QCYDevice
    @State private var tab: AppTab = .sound

    private var availableTabs: [AppTab] {
        var tabs: [AppTab] = []
        if dev.profile.hasSoundControls { tabs.append(.sound) }
        if dev.profile.eq.enabled { tabs.append(.eq) }
        if dev.profile.touch.enabled { tabs.append(.touch) }
        return tabs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "earbuds").font(.title2)
                VStack(alignment: .leading) {
                    Text(dev.deviceName).font(.headline).lineLimit(1)
                    Text(dev.status).font(.caption).foregroundStyle(dev.connected ? .green : .secondary)
                }
                Spacer()
                Button { dev.connected ? dev.refresh() : dev.reconnect() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help(L10n.tr("action.refresh", "Refresh"))
            }

            HStack {
                BatteryView(title: L10n.tr("battery.left", "Left"), b: dev.left)
                BatteryView(title: L10n.tr("battery.right", "Right"), b: dev.right)
                BatteryView(
                    title: L10n.tr("battery.case", "Case"),
                    b: dev.box.level == 0 && !dev.box.charging ? Battery(level: -1, charging: false) : dev.box
                )
            }

            if !availableTabs.isEmpty {
                Divider()
                if availableTabs.count > 1 {
                    Picker("", selection: $tab) {
                        if availableTabs.contains(.sound) {
                            Text(L10n.tr("tab.sound", "Sound")).tag(AppTab.sound)
                        }
                        if availableTabs.contains(.eq) {
                            Text(L10n.tr("tab.eq", "Equalizer")).tag(AppTab.eq)
                        }
                        if availableTabs.contains(.touch) {
                            Text(L10n.tr("tab.touch", "Touch")).tag(AppTab.touch)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Group {
                    switch tab {
                    case .sound: soundTab
                    case .eq: eqTab
                    case .touch: keysTab
                    }
                }
                .disabled(!dev.connected)
            }

            Divider()

            HStack {
                Toggle(L10n.tr("footer.launch_at_login", "Launch at login"), isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                Spacer()
                Button(L10n.tr("footer.quit", "Quit")) { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 340)
        .onChange(of: dev.profile.id) { _ in
            if !availableTabs.contains(tab), let first = availableTabs.first {
                tab = first
            }
        }
    }

    var soundTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let anc = dev.profile.anc, !anc.modes.isEmpty {
                Picker(L10n.tr("sound.mode", "Mode"), selection: Binding(get: { dev.ancMode }, set: { dev.setANC($0) })) {
                    ForEach(anc.modes, id: \.self) { mode in
                        switch mode {
                        case .off: Text(L10n.tr("sound.mode.off", "Off")).tag(ANCMode.off)
                        case .anc: Text(L10n.tr("sound.mode.anc", "ANC")).tag(ANCMode.anc)
                        case .transparency: Text(L10n.tr("sound.mode.transparency", "Transparency")).tag(ANCMode.transparency)
                        }
                    }
                }
                .pickerStyle(.segmented)

                if dev.ancMode == .anc {
                    if anc.scenes.count > 1 {
                        Picker(L10n.tr("sound.anc.scene", "Scene"), selection: Binding(get: { dev.ancScene }, set: { dev.ancScene = $0; dev.applyScene() })) {
                            ForEach(anc.scenes) { Text($0.name).tag($0.id) }
                        }
                    }
                    if let sc = anc.scenes.first(where: { $0.id == dev.ancScene }), sc.levelCount > 1 {
                        Picker(L10n.tr("sound.level", "Level"), selection: Binding(get: { dev.ancLevel }, set: { dev.ancLevel = $0; dev.applyScene() })) {
                            ForEach(1...sc.levelCount, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                if dev.ancMode == .transparency, anc.transparencyLevelCount > 1 {
                    HStack {
                        Text(L10n.tr("sound.level", "Level"))
                        Slider(
                            value: Binding(get: { Double(dev.transLevel) }, set: { dev.transLevel = Int($0) }),
                            in: 1...Double(anc.transparencyLevelCount),
                            step: 1
                        ) { editing in
                            if !editing { dev.applyTransparency() }
                        }
                        Text("\(dev.transLevel)").monospacedDigit().frame(width: 16)
                    }
                }
            }

            if dev.profile.features.gameMode.enabled {
                Toggle(L10n.tr("sound.game_mode", "Gaming mode (low latency)"), isOn: Binding(get: { dev.gameMode }, set: { dev.setGame($0) }))
            }

            if dev.supportsLDAC {
                Toggle(L10n.tr("sound.ldac", "LDAC (inactive on Mac, for Android)"), isOn: Binding(get: { dev.ldac }, set: { dev.setLDAC($0) }))
            }

            if dev.profile.features.balance.enabled {
                let bal = dev.profile.features.balance
                HStack {
                    Text(L10n.tr("sound.balance", "Balance"))
                    Text(L10n.tr("sound.balance.left_short", "L")).font(.caption)
                    Slider(value: $dev.balance, in: Double(bal.min)...Double(bal.max), step: 1) { editing in
                        if !editing { dev.setBalance(dev.balance) }
                    }
                    Text(L10n.tr("sound.balance.right_short", "R")).font(.caption)
                    Button(L10n.tr("sound.balance.center", "Center")) {
                        dev.balance = Double(bal.center)
                        dev.setBalance(Double(bal.center))
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
        }
    }

    var eqTab: some View {
        let eqCfg = dev.profile.eq
        let rangeLabel = eqCfg.minGain == -eqCfg.maxGain
            ? "±\(eqCfg.maxGain) dB"
            : "\(eqCfg.minGain)…+\(eqCfg.maxGain) dB"

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                if !eqCfg.presets.isEmpty {
                    Menu(L10n.tr("eq.preset", "Preset")) {
                        ForEach(eqCfg.presets) { preset in
                            Button(preset.name) {
                                dev.eq = preset.bands
                                dev.writeEQ()
                            }
                        }
                    }
                    .fixedSize()
                }
                Spacer()
                Text(rangeLabel).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<eqCfg.bandCount, id: \.self) { i in
                    let val = i < dev.eq.count ? dev.eq[i] : 0
                    VStack(spacing: 4) {
                        Text("\(val > 0 ? "+" : "")\(val)").font(.caption2).monospacedDigit()
                        Slider(
                            value: Binding(
                                get: { Double(i < dev.eq.count ? dev.eq[i] : 0) },
                                set: { newVal in
                                    if i < dev.eq.count { dev.eq[i] = Int(newVal) }
                                }
                            ),
                            in: Double(eqCfg.minGain)...Double(eqCfg.maxGain),
                            step: 1
                        ) { editing in
                            if !editing { dev.writeEQ() }
                        }
                        .rotationEffect(.degrees(-90))
                        .frame(width: 110, height: 24)
                        .frame(width: 26, height: 110)
                        Text(eqCfg.frequencies[i]).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func touchFunctions(for slotId: UInt8) -> [KeyOption] {
        let base = dev.profile.touch.functions
        let current = dev.keyMap[slotId] ?? 0
        if base.contains(where: { $0.id == current }) {
            return base
        }
        return base + [KeyOption(id: current, labelKey: nil, fallbackName: "ID \(current)")]
    }

    var keysTab: some View {
        Grid(alignment: .leading, verticalSpacing: 6) {
            ForEach(dev.profile.touch.slots) { slot in
                GridRow {
                    Text(slot.name)
                    Picker("", selection: Binding(get: { dev.keyMap[slot.id] ?? 0 }, set: { dev.setKey(slot.id, $0) })) {
                        ForEach(touchFunctions(for: slot.id)) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                }
            }
        }
    }
}

// MARK: - App Entry Point

@main
struct QCYKontrolApp: App {
    @StateObject private var dev = QCYDevice()

    init() {
        let key = "loginItemRegistered"
        if !UserDefaults.standard.bool(forKey: key) {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    var body: some Scene {
        MenuBarExtra(isInserted: Binding(get: { dev.audioConnected }, set: { _ in })) {
            ContentView(dev: dev)
        } label: {
            Image(systemName: dev.ancMode == .anc ? "earbuds.case.fill" : "earbuds")
        }
        .menuBarExtraStyle(.window)
    }
}
