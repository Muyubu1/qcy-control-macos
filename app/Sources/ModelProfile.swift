import Foundation
import CoreBluetooth

// MARK: - Localization

enum L10n {
    static func tr(_ key: String?, _ fallback: String) -> String {
        guard let key, !key.isEmpty else { return fallback }
        return NSLocalizedString(key, tableName: nil, bundle: .main, value: fallback, comment: "")
    }
}

// MARK: - Hex / Integer Codable Helpers

struct HexByte: Codable, Hashable {
    let value: UInt8

    init(_ value: UInt8) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) {
            guard (0...255).contains(n) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Byte out of range: \(n)")
            }
            self.value = UInt8(n)
            return
        }
        let s = try c.decode(String.self).trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("0x"), let n = UInt8(s.dropFirst(2), radix: 16) {
            self.value = n
            return
        }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid byte value: \(s)")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Int(value))
    }
}

struct HexUInt16: Codable, Hashable {
    let value: UInt16

    init(_ value: UInt16) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) {
            guard (0...65535).contains(n) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "UInt16 out of range: \(n)")
            }
            self.value = UInt16(n)
            return
        }
        let s = try c.decode(String.self).trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("0x"), let n = UInt16(s.dropFirst(2), radix: 16) {
            self.value = n
            return
        }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid UInt16 value: \(s)")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Int(value))
    }
}

// MARK: - Resolved Runtime Model Types

enum ANCMode: String, Codable, CaseIterable, Hashable {
    case off
    case anc
    case transparency
}

enum ANCProtocol: String, Codable, Hashable {
    case scene17
    case compact0C
}

struct GattConfig: Equatable {
    let service: CBUUID
    let command: CBUUID
    let notify: CBUUID
    let battery: CBUUID
    let eq: CBUUID
    let keys: CBUUID
    let companyId: UInt16
    let bleNamePrefix: String
    let classicNameContains: String

    var companyLE: [UInt8] {
        [UInt8(companyId & 0xFF), UInt8(companyId >> 8)]
    }
}

struct ANCScene: Identifiable, Hashable {
    let id: UInt8
    let labelKey: String?
    let fallbackName: String
    let levels: Int
    let codes: [UInt8]

    var name: String { L10n.tr(labelKey, fallbackName) }
    var levelCount: Int { codes.isEmpty ? max(1, levels) : codes.count }
}

struct TransparencyConfig: Equatable {
    let levels: Int
    let zeroLevelSubMode: UInt8?
    let codes: [UInt8]

    var levelCount: Int { codes.isEmpty ? max(1, levels) : codes.count }
}

struct ANCConfig: Equatable {
    let ancProtocol: ANCProtocol
    let command: UInt8
    let modes: [ANCMode]
    let offPayload: [UInt8]
    let offCodes: [UInt8]
    let scenes: [ANCScene]
    let transparency: TransparencyConfig?

    var transparencyLevelCount: Int {
        transparency?.levelCount ?? 1
    }

    func matchCompactScene(code: UInt8) -> (scene: ANCScene, level: Int)? {
        for scene in scenes {
            if let idx = scene.codes.firstIndex(of: code) {
                return (scene, idx + 1)
            }
        }
        return nil
    }

    func matchesCompactCode(_ code: UInt8) -> Bool {
        if offCodes.contains(code) { return true }
        if matchCompactScene(code: code) != nil { return true }
        if transparency?.codes.contains(code) == true { return true }
        return false
    }
}

struct ToggleFeature: Equatable {
    let enabled: Bool
    let command: UInt8
    let onValue: UInt8
    let offValue: UInt8
}

struct BalanceFeature: Equatable {
    let enabled: Bool
    let command: UInt8
    let min: Int
    let max: Int
    let center: Int
}

struct FeaturesConfig: Equatable {
    let gameMode: ToggleFeature
    let ldac: ToggleFeature
    let balance: BalanceFeature
    let batteryCommand: UInt8?
}

struct EQPreset: Identifiable, Equatable {
    let id: String
    let labelKey: String?
    let fallbackName: String
    let bands: [Int]

    var name: String { L10n.tr(labelKey, fallbackName) }
}

struct EQConfig: Equatable {
    let enabled: Bool
    let minGain: Int
    let maxGain: Int
    let frequencies: [String]
    let presets: [EQPreset]

    var bandCount: Int { frequencies.count }
}

struct KeyOption: Identifiable, Equatable {
    let id: UInt8
    let labelKey: String?
    let fallbackName: String

    var name: String { L10n.tr(labelKey, fallbackName) }
}

struct TouchConfig: Equatable {
    let enabled: Bool
    let slots: [KeyOption]
    let functions: [KeyOption]
}

struct MatchRules: Equatable {
    let vendorIds: [UInt16]
    let namePatterns: [String]
}

struct ModelProfile: Identifiable, Equatable {
    let id: String
    let name: String
    let isFallback: Bool
    let match: MatchRules
    let gatt: GattConfig
    let anc: ANCConfig?
    let features: FeaturesConfig
    let eq: EQConfig
    let touch: TouchConfig
    let pollCommands: [UInt8]

    var hasSoundControls: Bool {
        anc != nil || features.gameMode.enabled || features.ldac.enabled || features.balance.enabled
    }
}

// MARK: - Raw JSON DTOs

private struct GattDTO: Decodable {
    let service: String?
    let command: String?
    let notify: String?
    let battery: String?
    let eq: String?
    let keys: String?
    let companyId: HexUInt16?
    let bleNamePrefix: String?
    let classicNameContains: String?
}

private struct ToggleFeatureDTO: Decodable {
    let enabled: Bool?
    let command: HexByte?
    let on: HexByte?
    let off: HexByte?
}

private struct BalanceFeatureDTO: Decodable {
    let enabled: Bool?
    let command: HexByte?
    let min: Int?
    let max: Int?
    let center: Int?
}

private struct FeaturesDTO: Decodable {
    let gameMode: ToggleFeatureDTO?
    let ldac: ToggleFeatureDTO?
    let balance: BalanceFeatureDTO?
    let batteryCommand: HexByte?
}

private struct EQPresetDTO: Decodable {
    let id: String
    let labelKey: String?
    let name: String
    let bands: [Int]
}

private struct EQDTO: Decodable {
    let enabled: Bool?
    let minGain: Int?
    let maxGain: Int?
    let frequencies: [String]?
    let presets: [EQPresetDTO]?
}

private struct KeyOptionDTO: Decodable {
    let id: HexByte
    let labelKey: String?
    let name: String
}

private struct TouchDTO: Decodable {
    let enabled: Bool?
    let slots: [KeyOptionDTO]?
    let functions: [KeyOptionDTO]?
}

private struct ANCSceneDTO: Decodable {
    let id: HexByte
    let labelKey: String?
    let name: String
    let levels: Int?
    let codes: [HexByte]?
}

private struct TransparencyDTO: Decodable {
    let levels: Int?
    let zeroLevelSubMode: HexByte?
    let codes: [HexByte]?
}

private struct ANCDTO: Decodable {
    let enabled: Bool?
    let `protocol`: ANCProtocol
    let command: HexByte?
    let modes: [ANCMode]?
    let offPayload: [HexByte]?
    let offCodes: [HexByte]?
    let scenes: [ANCSceneDTO]?
    let transparency: TransparencyDTO?
}

private struct MatchDTO: Decodable {
    let vendorIds: [HexUInt16]?
    let namePatterns: [String]?
}

private struct DefaultsDTO: Decodable {
    let gatt: GattDTO?
    let features: FeaturesDTO?
    let eq: EQDTO?
    let touch: TouchDTO?
}

private struct ModelFileDTO: Decodable {
    let id: String
    let name: String
    let match: MatchDTO
    let gatt: GattDTO?
    let anc: ANCDTO?
    let features: FeaturesDTO?
    let eq: EQDTO?
    let touch: TouchDTO?
    let pollCommands: [HexByte]?
}

// MARK: - Defaults & Resolution

struct ModelDefaults {
    let gatt: GattConfig
    let features: FeaturesConfig
    let eq: EQConfig
    let touch: TouchConfig

    static let builtIn = ModelDefaults(
        gatt: GattConfig(
            service: CBUUID(string: "A001"),
            command: CBUUID(string: "1001"),
            notify: CBUUID(string: "1002"),
            battery: CBUUID(string: "0008"),
            eq: CBUUID(string: "000B"),
            keys: CBUUID(string: "000D"),
            companyId: 0x521C,
            bleNamePrefix: "QCY-APP",
            classicNameContains: "QCY"
        ),
        features: FeaturesConfig(
            gameMode: ToggleFeature(enabled: true, command: 0x09, onValue: 0x01, offValue: 0x02),
            ldac: ToggleFeature(enabled: false, command: 0x23, onValue: 0x01, offValue: 0x02),
            balance: BalanceFeature(enabled: true, command: 0x16, min: 0, max: 100, center: 50),
            batteryCommand: nil
        ),
        eq: EQConfig(
            enabled: true,
            minGain: -8,
            maxGain: 8,
            frequencies: ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"],
            presets: [
                EQPreset(id: "flat", labelKey: "eq.preset.flat", fallbackName: "Flat", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
                EQPreset(id: "bass_boost", labelKey: "eq.preset.bass_boost", fallbackName: "Bass boost", bands: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
                EQPreset(id: "pop", labelKey: "eq.preset.pop", fallbackName: "Pop", bands: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
                EQPreset(id: "rock", labelKey: "eq.preset.rock", fallbackName: "Rock", bands: [4, 3, 1, -1, -2, -1, 1, 3, 4, 4]),
                EQPreset(id: "soft", labelKey: "eq.preset.soft", fallbackName: "Soft", bands: [1, 1, 0, 0, 0, 0, -1, -2, -3, -3]),
                EQPreset(id: "classic", labelKey: "eq.preset.classic", fallbackName: "Classic", bands: [3, 2, 1, 0, 0, 0, 0, 1, 2, 3]),
                EQPreset(id: "vocal", labelKey: "eq.preset.vocal", fallbackName: "Vocal", bands: [-3, -2, 0, 2, 3, 3, 2, 1, 0, -1]),
            ]
        ),
        touch: TouchConfig(
            enabled: true,
            slots: [
                KeyOption(id: 1, labelKey: "key.slot.left_single", fallbackName: "Left single"),
                KeyOption(id: 2, labelKey: "key.slot.right_single", fallbackName: "Right single"),
                KeyOption(id: 3, labelKey: "key.slot.left_double", fallbackName: "Left double"),
                KeyOption(id: 4, labelKey: "key.slot.right_double", fallbackName: "Right double"),
                KeyOption(id: 5, labelKey: "key.slot.left_triple", fallbackName: "Left triple"),
                KeyOption(id: 6, labelKey: "key.slot.right_triple", fallbackName: "Right triple"),
            ],
            functions: [
                KeyOption(id: 0, labelKey: "key.func.none", fallbackName: "None"),
                KeyOption(id: 1, labelKey: "key.func.play_pause", fallbackName: "Play/Pause"),
                KeyOption(id: 2, labelKey: "key.func.previous", fallbackName: "Previous track"),
                KeyOption(id: 3, labelKey: "key.func.next", fallbackName: "Next track"),
                KeyOption(id: 4, labelKey: "key.func.voice_assistant", fallbackName: "Voice assistant"),
                KeyOption(id: 5, labelKey: "key.func.volume_up", fallbackName: "Volume +"),
                KeyOption(id: 6, labelKey: "key.func.volume_down", fallbackName: "Volume −"),
                KeyOption(id: 7, labelKey: "key.func.game_mode", fallbackName: "Gaming mode"),
                KeyOption(id: 8, labelKey: "key.func.anc_mode", fallbackName: "ANC mode"),
            ]
        )
    )

    fileprivate func merging(_ dto: DefaultsDTO) -> ModelDefaults {
        ModelDefaults(
            gatt: Self.mergeGatt(base: gatt, override: dto.gatt),
            features: Self.mergeFeatures(base: features, override: dto.features),
            eq: Self.mergeEQ(base: eq, override: dto.eq),
            touch: Self.mergeTouch(base: touch, override: dto.touch)
        )
    }

    fileprivate func resolve(_ dto: ModelFileDTO) -> ModelProfile {
        let gatt = Self.mergeGatt(base: self.gatt, override: dto.gatt)
        let features = Self.mergeFeatures(base: self.features, override: dto.features)
        let eq = Self.mergeEQ(base: self.eq, override: dto.eq)
        let touch = Self.mergeTouch(base: self.touch, override: dto.touch)
        let anc = Self.resolveANC(dto.anc)

        let poll: [UInt8]
        if let explicit = dto.pollCommands {
            poll = explicit.map(\.value)
        } else {
            var derived: [UInt8] = []
            if let anc { derived.append(anc.command) }
            if features.gameMode.enabled { derived.append(features.gameMode.command) }
            if features.balance.enabled { derived.append(features.balance.command) }
            if features.ldac.enabled { derived.append(features.ldac.command) }
            if let batCmd = features.batteryCommand { derived.append(batCmd) }
            poll = derived
        }

        let rules = MatchRules(
            vendorIds: (dto.match.vendorIds ?? []).map(\.value),
            namePatterns: (dto.match.namePatterns ?? []).map { $0.uppercased() }
        )

        return ModelProfile(
            id: dto.id,
            name: dto.name,
            isFallback: false,
            match: rules,
            gatt: gatt,
            anc: anc,
            features: features,
            eq: eq,
            touch: touch,
            pollCommands: poll
        )
    }

    private static func mergeGatt(base: GattConfig, override o: GattDTO?) -> GattConfig {
        guard let o else { return base }
        return GattConfig(
            service: o.service.map(CBUUID.init(string:)) ?? base.service,
            command: o.command.map(CBUUID.init(string:)) ?? base.command,
            notify: o.notify.map(CBUUID.init(string:)) ?? base.notify,
            battery: o.battery.map(CBUUID.init(string:)) ?? base.battery,
            eq: o.eq.map(CBUUID.init(string:)) ?? base.eq,
            keys: o.keys.map(CBUUID.init(string:)) ?? base.keys,
            companyId: o.companyId?.value ?? base.companyId,
            bleNamePrefix: o.bleNamePrefix ?? base.bleNamePrefix,
            classicNameContains: o.classicNameContains ?? base.classicNameContains
        )
    }

    private static func mergeToggle(base: ToggleFeature, override o: ToggleFeatureDTO?) -> ToggleFeature {
        guard let o else { return base }
        return ToggleFeature(
            enabled: o.enabled ?? base.enabled,
            command: o.command?.value ?? base.command,
            onValue: o.on?.value ?? base.onValue,
            offValue: o.off?.value ?? base.offValue
        )
    }

    private static func mergeFeatures(base: FeaturesConfig, override o: FeaturesDTO?) -> FeaturesConfig {
        guard let o else { return base }
        let bal = BalanceFeature(
            enabled: o.balance?.enabled ?? base.balance.enabled,
            command: o.balance?.command?.value ?? base.balance.command,
            min: o.balance?.min ?? base.balance.min,
            max: o.balance?.max ?? base.balance.max,
            center: o.balance?.center ?? base.balance.center
        )
        return FeaturesConfig(
            gameMode: mergeToggle(base: base.gameMode, override: o.gameMode),
            ldac: mergeToggle(base: base.ldac, override: o.ldac),
            balance: bal,
            batteryCommand: o.batteryCommand?.value ?? base.batteryCommand
        )
    }

    private static func mergeEQ(base: EQConfig, override o: EQDTO?) -> EQConfig {
        guard let o else { return base }
        let presets = o.presets?.map {
            EQPreset(id: $0.id, labelKey: $0.labelKey, fallbackName: $0.name, bands: $0.bands)
        } ?? base.presets
        return EQConfig(
            enabled: o.enabled ?? base.enabled,
            minGain: o.minGain ?? base.minGain,
            maxGain: o.maxGain ?? base.maxGain,
            frequencies: o.frequencies ?? base.frequencies,
            presets: presets
        )
    }

    private static func mergeTouch(base: TouchConfig, override o: TouchDTO?) -> TouchConfig {
        guard let o else { return base }
        let slots = o.slots?.map {
            KeyOption(id: $0.id.value, labelKey: $0.labelKey, fallbackName: $0.name)
        } ?? base.slots
        let functions = o.functions?.map {
            KeyOption(id: $0.id.value, labelKey: $0.labelKey, fallbackName: $0.name)
        } ?? base.functions
        return TouchConfig(
            enabled: o.enabled ?? base.enabled,
            slots: slots,
            functions: functions
        )
    }

    private static func resolveANC(_ dto: ANCDTO?) -> ANCConfig? {
        guard let dto, dto.enabled ?? true else { return nil }
        let proto = dto.protocol
        let defaultCmd: UInt8 = proto == .scene17 ? 0x17 : 0x0C
        let scenes = (dto.scenes ?? []).map {
            ANCScene(
                id: $0.id.value,
                labelKey: $0.labelKey,
                fallbackName: $0.name,
                levels: $0.levels ?? ($0.codes?.count ?? 1),
                codes: ($0.codes ?? []).map(\.value)
            )
        }
        let transparency: TransparencyConfig? = dto.transparency.map {
            TransparencyConfig(
                levels: $0.levels ?? ($0.codes?.count ?? 1),
                zeroLevelSubMode: $0.zeroLevelSubMode?.value,
                codes: ($0.codes ?? []).map(\.value)
            )
        }
        var modes = dto.modes ?? [.off]
        if dto.modes == nil {
            if !scenes.isEmpty { modes.append(.anc) }
            if transparency != nil { modes.append(.transparency) }
        }
        return ANCConfig(
            ancProtocol: proto,
            command: dto.command?.value ?? defaultCmd,
            modes: modes,
            offPayload: (dto.offPayload?.map(\.value)) ?? [0x02, 0x00, 0x00],
            offCodes: (dto.offCodes?.map(\.value)) ?? [0x02, 0x00],
            scenes: scenes,
            transparency: transparency
        )
    }
}

// MARK: - Model Registry

final class ModelRegistry {
    static let shared = ModelRegistry()

    let defaults: ModelDefaults
    let profiles: [ModelProfile]
    let genericFallback: ModelProfile

    let allServiceUUIDs: [CBUUID]
    let allCompanyIDsLE: [[UInt8]]
    let allBLENamePrefixes: [String]
    let fallbackPollCommands: [UInt8]

    init(directories: [URL]? = nil) {
        let searchDirs = directories ?? Self.defaultDirectories()
        let decoder = JSONDecoder()

        var loadedDefaults = ModelDefaults.builtIn
        for dir in searchDirs {
            let defaultsURL = dir.appendingPathComponent("_defaults.json")
            if let data = try? Data(contentsOf: defaultsURL),
               let dto = try? decoder.decode(DefaultsDTO.self, from: data) {
                loadedDefaults = loadedDefaults.merging(dto)
            }
        }
        self.defaults = loadedDefaults

        var byId: [String: ModelProfile] = [:]
        var orderedIds: [String] = []
        let fm = FileManager.default
        for dir in searchDirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = file.lastPathComponent
                guard file.pathExtension.lowercased() == "json",
                      name != "schema.json",
                      !name.hasPrefix("_") else { continue }
                do {
                    let data = try Data(contentsOf: file)
                    let dto = try decoder.decode(ModelFileDTO.self, from: data)
                    let profile = loadedDefaults.resolve(dto)
                    if byId[profile.id] == nil { orderedIds.append(profile.id) }
                    byId[profile.id] = profile
                } catch {
                    fputs("QCYKontrol: failed to load model \(file.path): \(error)\n", stderr)
                }
            }
        }
        let loaded = orderedIds.compactMap { byId[$0] }
        self.profiles = loaded

        // Generic fallback for unknown QCY earbuds: supports basic 0x0C ANC until a specific protocol frame arrives.
        let genericANC = ANCConfig(
            ancProtocol: .compact0C,
            command: 0x0C,
            modes: [.off, .anc, .transparency],
            offPayload: [0x02, 0x00, 0x00],
            offCodes: [0x00, 0x02],
            scenes: [ANCScene(id: 1, labelKey: "sound.mode.anc", fallbackName: "ANC", levels: 1, codes: [0x01])],
            transparency: TransparencyConfig(levels: 1, zeroLevelSubMode: nil, codes: [0x03])
        )
        self.genericFallback = ModelProfile(
            id: "generic-qcy",
            name: "QCY",
            isFallback: true,
            match: MatchRules(vendorIds: [], namePatterns: []),
            gatt: loadedDefaults.gatt,
            anc: genericANC,
            features: loadedDefaults.features,
            eq: loadedDefaults.eq,
            touch: loadedDefaults.touch,
            pollCommands: [0x0C, 0x17, 0x09, 0x16, 0x23, 0x2F]
        )

        var services: [CBUUID] = [loadedDefaults.gatt.service]
        var companies: [[UInt8]] = [loadedDefaults.gatt.companyLE]
        var prefixes: [String] = [loadedDefaults.gatt.bleNamePrefix.uppercased()]
        var polls: [UInt8] = [0x0C, 0x17, 0x09, 0x16, 0x23, 0x2F]

        for p in loaded {
            if !services.contains(p.gatt.service) { services.append(p.gatt.service) }
            if !companies.contains(p.gatt.companyLE) { companies.append(p.gatt.companyLE) }
            let pref = p.gatt.bleNamePrefix.uppercased()
            if !prefixes.contains(pref) { prefixes.append(pref) }
            for cmd in p.pollCommands where !polls.contains(cmd) { polls.append(cmd) }
        }

        self.allServiceUUIDs = services
        self.allCompanyIDsLE = companies
        self.allBLENamePrefixes = prefixes
        self.fallbackPollCommands = polls
    }

    private static func defaultDirectories() -> [URL] {
        var dirs: [URL] = []
        if let bundled = Bundle.main.url(forResource: "Models", withExtension: nil) {
            dirs.append(bundled)
        }
        // Optional user/contributor override directory: ~/Library/Application Support/QCY Kontrol/models/
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            dirs.append(appSupport.appendingPathComponent("QCY Kontrol/models", isDirectory: true))
        }
        return dirs
    }

    func isKnownAudioDevice(name rawName: String) -> Bool {
        let upper = rawName.uppercased()
        guard !upper.isEmpty else { return false }
        if allBLENamePrefixes.contains(where: { upper.hasPrefix($0) }) { return false }
        if upper.contains(defaults.gatt.classicNameContains.uppercased()) { return true }
        return profiles.contains { profile in
            upper.contains(profile.gatt.classicNameContains.uppercased()) ||
            profile.match.namePatterns.contains { upper.contains($0) }
        }
    }

    func match(vendorId: UInt16) -> ModelProfile? {
        profiles.first { $0.match.vendorIds.contains(vendorId) }
    }

    func match(deviceName rawName: String) -> ModelProfile? {
        let upper = rawName.uppercased()
        var best: (profile: ModelProfile, patternLength: Int)?
        for profile in profiles {
            for pattern in profile.match.namePatterns where upper.contains(pattern) {
                if best == nil || pattern.count > best!.patternLength {
                    best = (profile, pattern.count)
                }
            }
        }
        return best?.profile
    }

    /// Best-effort protocol detection when an unrecognized QCY model responds to a polled ANC command.
    func matchByIncomingFrame(cmd: UInt8, payload: [UInt8]) -> ModelProfile? {
        guard !payload.isEmpty else { return nil }
        for profile in profiles {
            guard let anc = profile.anc, anc.command == cmd else { continue }
            switch anc.ancProtocol {
            case .scene17 where payload.count >= 3:
                return profile
            case .compact0C:
                let v = payload[0]
                // Ignore ambiguous bare values (0x00, 0x01, 0x03) when guessing from fallback.
                if v != 0x00 && v != 0x01 && v != 0x03 && anc.matchesCompactCode(v) {
                    return profile
                }
            default:
                break
            }
        }
        return nil
    }
}
