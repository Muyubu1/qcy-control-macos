import Foundation
import CoreBluetooth
import IOBluetooth

struct Battery: Equatable {
    var level: Int
    var charging: Bool
}

// MARK: - Bluetooth Device Controller

final class QCYDevice: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let registry: ModelRegistry

    @Published var profile: ModelProfile
    @Published var status = L10n.tr("status.starting", "Starting…")
    @Published var deviceName = "QCY"
    @Published var connected = false
    @Published var left = Battery(level: -1, charging: false)
    @Published var right = Battery(level: -1, charging: false)
    @Published var box = Battery(level: -1, charging: false)
    @Published var ancMode: ANCMode = .off
    @Published var ancScene: UInt8 = 1
    @Published var ancLevel: Int = 2
    @Published var transLevel: Int = 4
    @Published var gameMode = false
    @Published var ldac = false
    @Published var runtimeLDACDetected = false
    @Published var balance: Double = 50
    @Published var eq: [Int]
    @Published var eqIndex: UInt8 = 1
    @Published var keyMap: [UInt8: UInt8] = [:]

    /// Whether macOS currently has a Classic Bluetooth audio connection with the earbuds.
    @Published var audioConnected = false

    var supportsLDAC: Bool {
        profile.features.ldac.enabled || (profile.isFallback && runtimeLDACDetected)
    }

    var availableANCScenes: [ANCScene] {
        profile.anc?.scenes ?? []
    }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var chars: [CBUUID: CBCharacteristic] = [:]
    private var keyRaw: [UInt8] = []
    private var isExplicitModelMatch = false
    private var isVendorIdMatch = false
    private var scanPollTimer: Timer?
    private var refreshToken = 0

    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [IOBluetoothUserNotification] = []

    init(registry: ModelRegistry = .shared) {
        self.registry = registry
        let initial = registry.genericFallback
        self.profile = initial
        self.balance = Double(initial.features.balance.center)
        self.eq = Array(repeating: 0, count: initial.eq.bandCount)
        super.init()

        central = CBCentralManager(delegate: self, queue: .main)
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(btConnected(_:device:)))
        for d in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] where isKnownAudio(d) && d.isConnected() {
            watch(d)
        }
    }

    private func isKnownAudio(_ d: IOBluetoothDevice) -> Bool {
        registry.isKnownAudioDevice(name: d.name ?? "")
    }

    private func applyProfile(_ newProfile: ModelProfile, explicit: Bool, fromVendorId: Bool = false) {
        if fromVendorId {
            isVendorIdMatch = true
        } else if isVendorIdMatch && explicit {
            // Hardware vendorId match takes precedence over name/frame heuristics.
            return
        }
        if explicit { isExplicitModelMatch = true }
        guard profile != newProfile else { return }

        profile = newProfile
        if eq.count != newProfile.eq.bandCount {
            eq = Array(repeating: 0, count: newProfile.eq.bandCount)
        }
        clampANCStateToProfile()
    }

    private func clampANCStateToProfile() {
        guard let anc = profile.anc else {
            ancMode = .off
            return
        }
        if !anc.modes.contains(ancMode), let first = anc.modes.first {
            ancMode = first
        }
        if !anc.scenes.isEmpty {
            let scene = anc.scenes.first { $0.id == ancScene } ?? anc.scenes[0]
            ancScene = scene.id
            ancLevel = max(1, min(scene.levelCount, ancLevel))
        }
        transLevel = max(1, min(anc.transparencyLevelCount, transLevel))
    }

    private func resetModelMatch() {
        isExplicitModelMatch = false
        isVendorIdMatch = false
        runtimeLDACDetected = false
        profile = registry.genericFallback
        eq = Array(repeating: 0, count: profile.eq.bandCount)
        balance = Double(profile.features.balance.center)
    }

    // MARK: - Classic Bluetooth Presence

    @objc private func btConnected(_ n: IOBluetoothUserNotification, device d: IOBluetoothDevice) {
        guard isKnownAudio(d) else { return }
        watch(d)
    }

    private func watch(_ d: IOBluetoothDevice) {
        if let n = d.register(forDisconnectNotification: self, selector: #selector(btDisconnected(_:device:))) {
            disconnectNotes.append(n)
        }
        if let name = d.name, !name.isEmpty {
            deviceName = name
            if let matched = registry.match(deviceName: name) {
                applyProfile(matched, explicit: true)
            }
        }
        audioConnected = true
        start()
    }

    @objc private func btDisconnected(_ n: IOBluetoothUserNotification, device d: IOBluetoothDevice) {
        n.unregister()
        disconnectNotes.removeAll { $0 === n }
        let stillConnected = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [])
            .first(where: { isKnownAudio($0) && $0.isConnected() })
        if let other = stillConnected {
            if let name = other.name, !name.isEmpty {
                deviceName = name
                resetModelMatch()
                if let matched = registry.match(deviceName: name) {
                    applyProfile(matched, explicit: true)
                }
            }
            return
        }
        audioConnected = false
        stopScan()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        connected = false
        peripheral = nil
        chars = [:]
        keyRaw = []
        resetModelMatch()
        status = L10n.tr("status.disconnected", "Earbuds not connected")
    }

    // MARK: - BLE Scanning & Connection

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: start()
        case .unauthorized: status = L10n.tr("status.bt_unauthorized", "No Bluetooth permission (System Settings › Privacy › Bluetooth)")
        case .poweredOff: status = L10n.tr("status.bt_off", "Bluetooth is off")
        default: status = L10n.tr("status.bt_not_ready", "Bluetooth not ready")
        }
    }

    private func stopScan() {
        scanPollTimer?.invalidate()
        scanPollTimer = nil
        if central.state == .poweredOn {
            central.stopScan()
        }
    }

    func start() {
        guard central.state == .poweredOn, peripheral == nil else { return }
        guard audioConnected else {
            status = L10n.tr("status.disconnected", "Earbuds not connected")
            return
        }
        if let p = central.retrieveConnectedPeripherals(withServices: registry.allServiceUUIDs).first {
            stopScan()
            attach(p)
            return
        }
        status = L10n.tr("status.scanning", "Searching for earbuds… (open case)")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanPollTimer?.invalidate()
        scanPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self, self.peripheral == nil, self.audioConnected, self.central.state == .poweredOn else {
                self?.scanPollTimer?.invalidate()
                self?.scanPollTimer = nil
                return
            }
            if let p = self.central.retrieveConnectedPeripherals(withServices: self.registry.allServiceUUIDs).first {
                self.stopScan()
                self.attach(p)
            }
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        let md = ad[CBAdvertisementDataManufacturerDataKey] as? Data
        let isQCYManuf = md != nil && md!.count >= 10 && registry.allCompanyIDsLE.contains(Array(md!.prefix(2)))
        let advServices = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let hasKnownService = advServices.contains { registry.allServiceUUIDs.contains($0) }
        let upperName = (p.name ?? "").uppercased()
        let isKnownBLEName = registry.allBLENamePrefixes.contains { upperName.hasPrefix($0) }
        guard isQCYManuf || hasKnownService || isKnownBLEName else { return }

        if isQCYManuf, let md {
            let b = Array(md.dropFirst(2))
            let vendorId = (UInt16(b[0]) << 8) | UInt16(b[1])
            if let matched = registry.match(vendorId: vendorId) {
                applyProfile(matched, explicit: true, fromVendorId: true)
            }
            left = Self.bat(b[5])
            right = Self.bat(b[6])
            box = Self.bat(b[7])
        }
        stopScan()
        attach(p)
    }

    private func attach(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        status = L10n.tr("status.connecting", "Connecting…")
        central.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        status = L10n.tr("status.discovering", "Reading services…")
        let targetServices = isExplicitModelMatch ? [profile.gatt.service] : registry.allServiceUUIDs
        p.discoverServices(targetServices)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        reset(L10n.tr("status.connect_failed", "Connection failed"))
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        reset(L10n.tr("status.connection_lost", "Connection lost"))
    }

    private func reset(_ msg: String) {
        stopScan()
        connected = false
        peripheral = nil
        chars = [:]
        status = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.start() }
    }

    func reconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) } else { start() }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == profile.gatt.service || registry.allServiceUUIDs.contains($0.uuid) }) else {
            status = L10n.tr("status.no_service", "QCY service not found")
            return
        }
        let g = profile.gatt
        p.discoverCharacteristics([g.command, g.notify, g.battery, g.eq, g.keys], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] { chars[ch.uuid] = ch }
        let g = profile.gatt
        guard chars[g.command] != nil, let n = chars[g.notify] else {
            status = L10n.tr("status.no_control_channel", "Control channel not found")
            return
        }
        p.setNotifyValue(true, for: n)
        if n.properties.contains(.read) { p.readValue(for: n) }
        if let b = chars[g.battery] {
            p.setNotifyValue(true, for: b)
            p.readValue(for: b)
        }
        if profile.eq.enabled, let e = chars[g.eq] { p.readValue(for: e) }
        if profile.touch.enabled, let k = chars[g.keys] { p.readValue(for: k) }
        connected = true
        status = L10n.tr("status.connected", "Connected")
        refresh()
    }

    func refresh() {
        refreshToken += 1
        let token = refreshToken
        let g = profile.gatt
        if let n = chars[g.notify], n.properties.contains(.read) { peripheral?.readValue(for: n) }
        if let b = chars[g.battery] { peripheral?.readValue(for: b) }
        if profile.eq.enabled, let e = chars[g.eq] { peripheral?.readValue(for: e) }
        if profile.touch.enabled, let k = chars[g.keys] { peripheral?.readValue(for: k) }

        let ids = isExplicitModelMatch ? profile.pollCommands : registry.fallbackPollCommands
        for (idx, id) in ids.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.08) { [weak self] in
                guard let self, self.connected, self.refreshToken == token else { return }
                self.send(0xFE, [id])
            }
        }
    }

    // MARK: - Incoming Data

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value.map(Array.init) else { return }
        let g = profile.gatt
        switch ch.uuid {
        case g.battery where d.count >= 3:
            left = Self.bat(d[0])
            right = Self.bat(d[1])
            box = Self.bat(d[2])
        case g.eq where d.count >= 1 + profile.eq.bandCount:
            let count = profile.eq.bandCount
            eqIndex = d[0]
            eq = d[1...count].map { Int(Int8(bitPattern: $0)) }
        case g.keys:
            keyRaw = d
            var m: [UInt8: UInt8] = [:]
            var i = 0
            while i + 1 < d.count {
                if d[i] != 0 { m[d[i]] = d[i + 1] }
                i += 2
            }
            keyMap = m
        case g.notify:
            parseFrame(d)
        default:
            break
        }
    }

    private func parseFrame(_ d: [UInt8]) {
        guard d.count >= 2, d[0] == 0xFF else { return }
        var i = 2
        while i + 1 < d.count {
            let cmd = d[i], len = Int(d[i + 1])
            guard i + 2 + len <= d.count else { break }
            let payload = Array(d[(i + 2)..<(i + 2 + len)])
            handle(cmd, payload)
            i += 2 + len
        }
    }

    private func handle(_ cmd: UInt8, _ p: [UInt8]) {
        if !isExplicitModelMatch, let detected = registry.matchByIncomingFrame(cmd: cmd, payload: p) {
            applyProfile(detected, explicit: true)
        }

        if let anc = profile.anc, cmd == anc.command {
            handleANC(anc, payload: p)
            return
        }

        let f = profile.features
        if cmd == f.gameMode.command, let first = p.first {
            gameMode = first == f.gameMode.onValue
        } else if cmd == f.ldac.command, let first = p.first {
            if profile.isFallback { runtimeLDACDetected = true }
            ldac = first == f.ldac.onValue
        } else if cmd == f.balance.command, let first = p.first {
            balance = Double(first)
        } else if let batCmd = f.batteryCommand, cmd == batCmd, p.count >= 3 {
            left = Self.bat(p[0])
            right = Self.bat(p[1])
            box = Self.bat(p[2])
        } else if profile.isFallback, cmd == 0x2F, p.count >= 3 {
            left = Self.bat(p[0])
            right = Self.bat(p[1])
            box = Self.bat(p[2])
        }
    }

    private func handleANC(_ anc: ANCConfig, payload p: [UInt8]) {
        switch anc.ancProtocol {
        case .scene17:
            guard p.count >= 3 else { return }
            switch p[0] {
            case 1:
                ancMode = .anc
                ancScene = p[1]
                ancLevel = Int(p[2]) + 1
            case 3:
                ancMode = .transparency
                transLevel = Int(p[2]) + 1
            default:
                ancMode = .off
            }
        case .compact0C:
            guard let v = p.first else { return }
            if anc.offCodes.contains(v) {
                ancMode = .off
            } else if let match = anc.matchCompactScene(code: v) {
                ancMode = .anc
                ancScene = match.scene.id
                ancLevel = match.level
            } else if let idx = anc.transparency?.codes.firstIndex(of: v) {
                ancMode = .transparency
                transLevel = idx + 1
            } else {
                // Fallback for simple status notifications (0x00=off, 0x01=anc, 0x03=transparency).
                switch v {
                case 0x00: ancMode = .off
                case 0x01: ancMode = .anc
                case 0x03: ancMode = .transparency
                default: break
                }
            }
        }
        clampANCStateToProfile()
    }

    static func bat(_ x: UInt8) -> Battery {
        Battery(level: Int(x & 0x7F), charging: x & 0x80 != 0)
    }

    // MARK: - Outgoing Commands

    private func write(_ data: Data, to c: CBCharacteristic) {
        guard let p = peripheral else { return }
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(data, for: c, type: type)
    }

    private func send(_ cmd: UInt8, _ params: [UInt8]) {
        guard let c = chars[profile.gatt.command] else { return }
        let body = [cmd, UInt8(params.count)] + params
        write(Data([0xFF, UInt8(body.count)] + body), to: c)
    }

    func setANC(_ mode: ANCMode) {
        guard let anc = profile.anc, anc.modes.contains(mode) else { return }
        ancMode = mode
        switch mode {
        case .off:
            switch anc.ancProtocol {
            case .compact0C:
                send(anc.command, [anc.offCodes.first ?? 0x02])
            case .scene17:
                send(anc.command, anc.offPayload)
            }
        case .anc:
            applyScene()
        case .transparency:
            applyTransparency()
        }
    }

    func applyScene() {
        guard let anc = profile.anc else { return }
        guard !anc.scenes.isEmpty else {
            if anc.ancProtocol == .compact0C { send(anc.command, [0x01]) }
            return
        }
        let scene = anc.scenes.first { $0.id == ancScene } ?? anc.scenes[0]
        if ancScene != scene.id { ancScene = scene.id }
        let clampedLevel = max(1, min(scene.levelCount, ancLevel))
        if ancLevel != clampedLevel { ancLevel = clampedLevel }

        switch anc.ancProtocol {
        case .compact0C:
            guard !scene.codes.isEmpty else { return }
            let code = scene.codes[min(clampedLevel - 1, scene.codes.count - 1)]
            send(anc.command, [code])
        case .scene17:
            send(anc.command, [0x01, scene.id, UInt8(clampedLevel - 1)])
        }
    }

    func applyTransparency() {
        guard let anc = profile.anc else { return }
        let maxLevel = anc.transparencyLevelCount
        let clamped = max(1, min(maxLevel, transLevel))
        if transLevel != clamped { transLevel = clamped }

        switch anc.ancProtocol {
        case .compact0C:
            if let codes = anc.transparency?.codes, !codes.isEmpty {
                send(anc.command, [codes[min(clamped - 1, codes.count - 1)]])
            } else {
                send(anc.command, [0x03])
            }
        case .scene17:
            let v = UInt8(clamped - 1)
            if v == 0, let zeroSub = anc.transparency?.zeroLevelSubMode {
                send(anc.command, [0x03, zeroSub, 0x00])
            } else {
                send(anc.command, [0x03, 0x01, v])
            }
        }
    }

    func setGame(_ on: Bool) {
        let feat = profile.features.gameMode
        gameMode = on
        send(feat.command, [on ? feat.onValue : feat.offValue])
    }

    func setLDAC(_ on: Bool) {
        let feat = profile.features.ldac
        ldac = on
        send(feat.command, [on ? feat.onValue : feat.offValue])
    }

    func setBalance(_ v: Double) {
        let feat = profile.features.balance
        let clamped = max(feat.min, min(feat.max, Int(v.rounded())))
        send(feat.command, [UInt8(clamped)])
    }

    func writeEQ() {
        guard profile.eq.enabled, let c = chars[profile.gatt.eq] else { return }
        let minG = profile.eq.minGain
        let maxG = profile.eq.maxGain
        let bands = eq.prefix(profile.eq.bandCount).map {
            UInt8(bitPattern: Int8(max(minG, min(maxG, $0))))
        }
        write(Data([eqIndex] + bands), to: c)
    }

    func setKey(_ slot: UInt8, _ fn: UInt8) {
        keyMap[slot] = fn
        guard profile.touch.enabled, let c = chars[profile.gatt.keys] else { return }
        var d = keyRaw.isEmpty ? profile.touch.slots.flatMap { [$0.id, keyMap[$0.id] ?? 0] } : keyRaw
        var i = 0
        var found = false
        while i + 1 < d.count {
            if d[i] == slot {
                d[i + 1] = fn
                found = true
            }
            i += 2
        }
        if !found { d += [slot, fn] }
        keyRaw = d
        write(Data(d), to: c)
    }
}
