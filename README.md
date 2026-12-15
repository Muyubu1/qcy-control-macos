# QCY Control for macOS

A tiny native **macOS menu bar app** to control **QCY MeloBuds Pro** earbuds from your Mac — no phone needed.
Switch **ANC / transparency**, change the **EQ**, toggle **gaming mode**, adjust **L/R balance** and remap **touch controls**.

> Unofficial. Not affiliated with QCY. Tested on QCY MeloBuds Pro (vendorId 19786, firmware 2.0.4) on macOS (Apple Silicon).

[Türkçe açıklama aşağıda](#türkçe)

<p>
  <img src="docs/sound.png" alt="Sound tab: battery, ANC/transparency, gaming mode, balance" width="360">
  <img src="docs/touch.png" alt="Touch tab: remap single/double/triple tap per earbud" width="360">
</p>

## Features
- Battery for left, right and case (with charging state)
- Noise control: **Off / ANC / Transparency**
  - ANC scenes: Adaptive, Indoor, Commuting, Noisy, Anti-wind (with levels)
  - Transparency levels 1–7
- 10-band EQ (±8 dB) with presets
- Gaming mode (low latency), LDAC switch
- Left/right sound balance
- Touch control remapping (single / double / triple tap, per side)
- Live sync: changing modes on the earbuds updates the app
- Menu bar icon appears **only while the earbuds are connected**; starts at login

Deliberately **not** included: factory reset, clear pairing, test mode, firmware update.

## Install
Requirements: macOS 13+, Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Muyubu1/qcy-control-macos
cd qcy-control-macos/app
./build.sh
cp -R "QCY Kontrol.app" /Applications/
open "/Applications/QCY Kontrol.app"
```
Allow Bluetooth access when macOS asks. The build is ad-hoc signed for local use.

## How it works
QCY earbuds stream audio over Classic Bluetooth and expose settings over **BLE GATT**:

| UUID | Role |
|---|---|
| `0000a001` | QCY service |
| `00001001` | command write (framed) |
| `00001002` | notifications (framed) |
| `00000008` | battery L/R/case |
| `0000000b` | EQ: `[presetIndex, 10 × int8 gain]` |
| `0000000d` | key map: `[keyId, funcId] × n` |

Frame: `FF <len> <cmd> <paramLen> <params…>`. Examples on MeloBuds Pro:

| Action | Bytes |
|---|---|
| ANC on (indoor, level 3) | `FF 05 17 03 01 01 02` |
| Normal (ANC off) | `FF 05 17 03 02 00 00` |
| Transparency level 5 | `FF 05 17 03 03 01 04` |
| Gaming mode on / off | `FF 03 09 01 01` / `…02` |
| Ask current value of cmd X | `FF 03 FE 01 X` |

`tools/` has two read-only Python scripts (`bleak`) for discovering a QCY device and dumping its current settings — useful to check whether another QCY model is compatible.

### Supported & other QCY models
Device profiles are separated from the Swift code and defined declaratively as one JSON file per model in [`models/`](models/):

- `models/ht08-melobuds-pro.json` — QCY MeloBuds Pro (HT08)
- `models/ht05-melobuds-anc.json` — QCY MeloBuds ANC (HT05)

Other QCY models exposing the same `a001` service fall back to a generic profile automatically. To add full support for a new model (ANC scenes, touch mappings, LDAC, custom GATT UUIDs, etc.), just add a JSON file in `models/` — no Swift changes needed. See [`models/README.md`](models/README.md) for the step-by-step guide and `python3 tools/validate_models.py`.

### Translations
The app follows your macOS system language automatically (English, Brazilian Portuguese, and Turkish are included). To add a new language:

1. Copy `app/Localizations/en.lproj` to `app/Localizations/<lang>.lproj` (for example, `es.lproj`, `de.lproj`, `fr.lproj`).
2. Translate `Localizable.strings` and `InfoPlist.strings`.
3. Run `./build.sh` inside `app/` — all `*.lproj` folders are bundled automatically.

## Credits
Protocol knowledge from **[hui1601/Quicky](https://github.com/hui1601/quicky)** (Linux/Go), which documents the QCY BLE protocol. This app is an independent Swift implementation for macOS.

## License
MIT

---

## Türkçe
QCY MeloBuds Pro kulaklığı Mac'ten yönetmek için menü çubuğu uygulaması: gürültü engelleme, şeffaflık, ekolayzır, oyun modu, ses dengesi ve dokunma ayarları. Simge yalnız kulaklık bağlıyken görünür, Mac açılışında kendiliğinden başlar. Kurulum için yukarıdaki "Install" adımlarını izleyin.
