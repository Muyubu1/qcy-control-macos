# Earbud Model Profiles

Each supported QCY model is defined as a standalone JSON file in this folder — no Swift changes needed.

## Included models

| File | Model | ANC protocol | Vendor IDs |
|---|---|---|---|
| `ht08-melobuds-pro.json` | QCY MeloBuds Pro (HT08) | `scene17` (`0x17`) | `19785`, `19786`, `19790` |
| `ht05-melobuds-anc.json` | QCY MeloBuds ANC (HT05) | `compact0C` (`0x0C`) | `19777`, `19778` |

Shared defaults (GATT UUIDs, 10-band EQ presets, standard touch slots/functions, common commands) live in `_defaults.json`. Model files only need to specify what differs from the defaults.

## Adding a new model (PR guide)

1. **Discover your earbuds' Bluetooth details** using the read-only scripts in `tools/`:
   ```bash
   python3 tools/discover.py        # finds vendorId and GATT UUIDs
   python3 tools/read_settings.py   # dumps current ANC, EQ, touch, and feature bytes
   ```
2. **Create a new JSON file** in `models/<model-slug>.json` (e.g. `models/t13-anc.json`).
   Include `"$schema": "./schema.json"` at the top for editor autocomplete and inline documentation.
3. **Minimal example (simple ANC model using `compact0C`)**:
   ```json
   {
     "$schema": "./schema.json",
     "id": "t13-anc",
     "name": "QCY T13 ANC",
     "match": {
       "vendorIds": [19779],
       "namePatterns": ["T13 ANC"]
     },
     "anc": {
       "protocol": "compact0C",
       "command": "0x0C",
       "modes": ["off", "anc", "transparency"],
       "offCodes": ["0x02", "0x00"],
       "scenes": [
         { "id": 1, "name": "ANC", "codes": ["0x01"] }
       ],
       "transparency": {
         "codes": ["0x03"]
       }
     },
     "features": {
       "ldac": { "enabled": false }
     }
   }
   ```
   - For models **without ANC**, omit `"anc"` (or set `"anc": null`).
   - For models **without EQ or Touch**, set `"eq": { "enabled": false }` or `"touch": { "enabled": false }`.
   - Any byte field accepts either decimal (`65`) or hex string (`"0x41"`).
4. **Validate your JSON**:
   ```bash
   python3 tools/validate_models.py
   ```
5. **Test locally**:
   - Either run `cd app && ./build.sh` (automatically validates and bundles all `models/*.json`),
   - Or drop your JSON into `~/Library/Application Support/QCY Kontrol/models/` and relaunch the app to test without rebuilding.
6. **Open a Pull Request** with your new file and mention which firmware version you tested it on!
