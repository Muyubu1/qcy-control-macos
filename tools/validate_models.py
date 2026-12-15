#!/usr/bin/env python3
"""Validate all earbud model JSON profiles in models/ (stdlib only)."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

SLUG_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
HEX_BYTE_RE = re.compile(r"^0[xX][0-9a-fA-F]{1,2}$")
HEX_U16_RE = re.compile(r"^0[xX][0-9a-fA-F]{1,4}$")
VALID_ANC_MODES = {"off", "anc", "transparency"}
VALID_ANC_PROTOCOLS = {"scene17", "compact0C"}


def parse_byte(value: object, ctx: str, errors: list[str]) -> int | None:
    if isinstance(value, bool):
        errors.append(f"{ctx}: expected byte (0..255 or 0x00..0xFF), got bool")
        return None
    if isinstance(value, int):
        if 0 <= value <= 255:
            return value
        errors.append(f"{ctx}: byte out of range (0..255): {value}")
        return None
    if isinstance(value, str) and HEX_BYTE_RE.match(value):
        return int(value, 16)
    errors.append(f"{ctx}: invalid byte value {value!r}")
    return None


def parse_u16(value: object, ctx: str, errors: list[str]) -> int | None:
    if isinstance(value, bool):
        errors.append(f"{ctx}: expected uint16 (0..65535 or 0x0000..0xFFFF), got bool")
        return None
    if isinstance(value, int):
        if 0 <= value <= 65535:
            return value
        errors.append(f"{ctx}: uint16 out of range (0..65535): {value}")
        return None
    if isinstance(value, str) and HEX_U16_RE.match(value):
        return int(value, 16)
    errors.append(f"{ctx}: invalid uint16 value {value!r}")
    return None


def validate_key_options(items: object, ctx: str, errors: list[str]) -> None:
    if not isinstance(items, list):
        errors.append(f"{ctx}: must be a list")
        return
    seen_ids: set[int] = set()
    for idx, item in enumerate(items):
        p = f"{ctx}[{idx}]"
        if not isinstance(item, dict):
            errors.append(f"{p}: must be an object")
            continue
        oid = parse_byte(item.get("id"), f"{p}.id", errors)
        if oid is not None:
            if oid in seen_ids:
                errors.append(f"{p}.id: duplicate id {oid}")
            seen_ids.add(oid)
        name = item.get("name")
        if not isinstance(name, str) or not name.strip():
            errors.append(f"{p}.name: must be a non-empty string")


def validate_eq(eq: dict, defaults_eq: dict, ctx: str, errors: list[str]) -> None:
    freqs = eq.get("frequencies", defaults_eq.get("frequencies", []))
    min_gain = eq.get("minGain", defaults_eq.get("minGain", -8))
    max_gain = eq.get("maxGain", defaults_eq.get("maxGain", 8))

    if not isinstance(freqs, list) or not freqs or not all(isinstance(f, str) and f for f in freqs):
        errors.append(f"{ctx}.frequencies: must be a non-empty list of strings")
        return
    if not isinstance(min_gain, int) or not isinstance(max_gain, int) or min_gain >= max_gain:
        errors.append(f"{ctx}: minGain ({min_gain}) must be less than maxGain ({max_gain})")
        return

    presets = eq.get("presets")
    if presets is not None:
        if not isinstance(presets, list):
            errors.append(f"{ctx}.presets: must be a list")
            return
        seen_ids: set[str] = set()
        for idx, preset in enumerate(presets):
            p = f"{ctx}.presets[{idx}]"
            if not isinstance(preset, dict):
                errors.append(f"{p}: must be an object")
                continue
            pid = preset.get("id")
            if not isinstance(pid, str) or not pid.strip():
                errors.append(f"{p}.id: must be a non-empty string")
            elif pid in seen_ids:
                errors.append(f"{p}.id: duplicate preset id {pid!r}")
            else:
                seen_ids.add(pid)
            bands = preset.get("bands")
            if not isinstance(bands, list) or len(bands) != len(freqs):
                errors.append(f"{p}.bands: expected {len(freqs)} bands to match frequencies")
            else:
                for b_idx, val in enumerate(bands):
                    if isinstance(val, bool) or not isinstance(val, int) or not (min_gain <= val <= max_gain):
                        errors.append(f"{p}.bands[{b_idx}]: {val!r} outside [{min_gain}, {max_gain}]")


def validate_anc(anc: dict, ctx: str, errors: list[str]) -> None:
    proto = anc.get("protocol")
    if proto not in VALID_ANC_PROTOCOLS:
        errors.append(f"{ctx}.protocol: must be one of {sorted(VALID_ANC_PROTOCOLS)}, got {proto!r}")
        return

    if "command" in anc:
        parse_byte(anc["command"], f"{ctx}.command", errors)

    modes = anc.get("modes")
    if modes is not None:
        if not isinstance(modes, list) or not modes:
            errors.append(f"{ctx}.modes: must be a non-empty list")
        else:
            for m in modes:
                if m not in VALID_ANC_MODES:
                    errors.append(f"{ctx}.modes: unknown mode {m!r}")

    used_compact_codes: set[int] = set()
    if "offCodes" in anc:
        off_codes = anc["offCodes"]
        if not isinstance(off_codes, list) or not off_codes:
            errors.append(f"{ctx}.offCodes: must be a non-empty list")
        else:
            for idx, c in enumerate(off_codes):
                b = parse_byte(c, f"{ctx}.offCodes[{idx}]", errors)
                if b is not None:
                    used_compact_codes.add(b)

    if "offPayload" in anc:
        off_payload = anc["offPayload"]
        if not isinstance(off_payload, list) or not off_payload:
            errors.append(f"{ctx}.offPayload: must be a non-empty list")
        else:
            for idx, c in enumerate(off_payload):
                parse_byte(c, f"{ctx}.offPayload[{idx}]", errors)

    scenes = anc.get("scenes", [])
    if not isinstance(scenes, list):
        errors.append(f"{ctx}.scenes: must be a list")
    else:
        seen_scene_ids: set[int] = set()
        for idx, sc in enumerate(scenes):
            p = f"{ctx}.scenes[{idx}]"
            if not isinstance(sc, dict):
                errors.append(f"{p}: must be an object")
                continue
            sid = parse_byte(sc.get("id"), f"{p}.id", errors)
            if sid is not None:
                if sid in seen_scene_ids:
                    errors.append(f"{p}.id: duplicate scene id {sid}")
                seen_scene_ids.add(sid)
            if not isinstance(sc.get("name"), str) or not sc["name"].strip():
                errors.append(f"{p}.name: must be a non-empty string")
            if proto == "compact0C":
                codes = sc.get("codes")
                if not isinstance(codes, list) or not codes:
                    errors.append(f"{p}.codes: required non-empty list for compact0C protocol")
                else:
                    for c_idx, c in enumerate(codes):
                        b = parse_byte(c, f"{p}.codes[{c_idx}]", errors)
                        if b is not None:
                            if b in used_compact_codes:
                                errors.append(f"{p}.codes[{c_idx}]: duplicate compact0C code 0x{b:02X}")
                            used_compact_codes.add(b)
            else:
                levels = sc.get("levels", 1)
                if isinstance(levels, bool) or not isinstance(levels, int) or not (1 <= levels <= 16):
                    errors.append(f"{p}.levels: must be an integer 1..16")

    trans = anc.get("transparency")
    if trans is not None:
        if not isinstance(trans, dict):
            errors.append(f"{ctx}.transparency: must be an object or null")
        else:
            if proto == "compact0C" and "codes" in trans:
                codes = trans["codes"]
                if not isinstance(codes, list) or not codes:
                    errors.append(f"{ctx}.transparency.codes: must be a non-empty list")
                else:
                    for c_idx, c in enumerate(codes):
                        b = parse_byte(c, f"{ctx}.transparency.codes[{c_idx}]", errors)
                        if b is not None:
                            if b in used_compact_codes:
                                errors.append(f"{ctx}.transparency.codes[{c_idx}]: duplicate compact0C code 0x{b:02X}")
                            used_compact_codes.add(b)
            if "levels" in trans:
                lv = trans["levels"]
                if isinstance(lv, bool) or not isinstance(lv, int) or not (1 <= lv <= 16):
                    errors.append(f"{ctx}.transparency.levels: must be an integer 1..16")
            if "zeroLevelSubMode" in trans:
                parse_byte(trans["zeroLevelSubMode"], f"{ctx}.transparency.zeroLevelSubMode", errors)


def validate_models(models_dir: Path) -> int:
    errors: list[str] = []
    defaults_path = models_dir / "_defaults.json"
    if not defaults_path.is_file():
        print(f"ERROR: missing {defaults_path}", file=sys.stderr)
        return 1

    try:
        defaults = json.loads(defaults_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        print(f"ERROR: invalid JSON in {defaults_path}: {exc}", file=sys.stderr)
        return 1

    validate_eq(defaults.get("eq", {}), defaults.get("eq", {}), "_defaults.json:eq", errors)
    validate_key_options(defaults.get("touch", {}).get("slots"), "_defaults.json:touch.slots", errors)
    validate_key_options(defaults.get("touch", {}).get("functions"), "_defaults.json:touch.functions", errors)

    model_files = sorted(
        p for p in models_dir.glob("*.json")
        if p.name != "schema.json" and not p.name.startswith("_")
    )
    if not model_files:
        errors.append(f"No model JSON files found in {models_dir}")

    seen_ids: dict[str, str] = {}
    seen_vendor_ids: dict[int, str] = {}

    for path in model_files:
        rel = path.name
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            errors.append(f"{rel}: invalid JSON: {exc}")
            continue

        if not isinstance(data, dict):
            errors.append(f"{rel}: root must be a JSON object")
            continue

        mid = data.get("id")
        if not isinstance(mid, str) or not SLUG_RE.match(mid):
            errors.append(f"{rel}: 'id' must be a lowercase slug (e.g. 'ht08-melobuds-pro')")
        elif mid in seen_ids:
            errors.append(f"{rel}: duplicate model id {mid!r} (already in {seen_ids[mid]})")
        else:
            seen_ids[mid] = rel

        name = data.get("name")
        if not isinstance(name, str) or not name.strip():
            errors.append(f"{rel}: 'name' must be a non-empty string")

        match = data.get("match")
        if not isinstance(match, dict):
            errors.append(f"{rel}: 'match' object is required")
        else:
            vids = match.get("vendorIds", [])
            patterns = match.get("namePatterns", [])
            if not isinstance(vids, list) or not isinstance(patterns, list):
                errors.append(f"{rel}: 'match.vendorIds' and 'match.namePatterns' must be lists")
            elif not vids and not patterns:
                errors.append(f"{rel}: 'match' must specify at least one vendorId or namePattern")
            else:
                for idx, v in enumerate(vids):
                    vid = parse_u16(v, f"{rel}:match.vendorIds[{idx}]", errors)
                    if vid is not None:
                        if vid in seen_vendor_ids:
                            errors.append(
                                f"{rel}: duplicate vendorId {vid} (already used in {seen_vendor_ids[vid]})"
                            )
                        else:
                            seen_vendor_ids[vid] = rel
                for idx, pat in enumerate(patterns):
                    if not isinstance(pat, str) or not pat.strip():
                        errors.append(f"{rel}:match.namePatterns[{idx}]: must be a non-empty string")

        if "gatt" in data and data["gatt"] is not None:
            gatt = data["gatt"]
            if not isinstance(gatt, dict):
                errors.append(f"{rel}:gatt: must be an object")
            elif "companyId" in gatt:
                parse_u16(gatt["companyId"], f"{rel}:gatt.companyId", errors)

        if "anc" in data and data["anc"] is not None:
            if not isinstance(data["anc"], dict):
                errors.append(f"{rel}:anc: must be an object or null")
            else:
                validate_anc(data["anc"], f"{rel}:anc", errors)

        if "features" in data and data["features"] is not None:
            feats = data["features"]
            if not isinstance(feats, dict):
                errors.append(f"{rel}:features: must be an object")
            else:
                for toggle_key in ("gameMode", "ldac"):
                    tf = feats.get(toggle_key)
                    if tf is not None:
                        if not isinstance(tf, dict):
                            errors.append(f"{rel}:features.{toggle_key}: must be an object")
                        else:
                            for byte_key in ("command", "on", "off"):
                                if byte_key in tf:
                                    parse_byte(tf[byte_key], f"{rel}:features.{toggle_key}.{byte_key}", errors)
                bal = feats.get("balance")
                if bal is not None:
                    if not isinstance(bal, dict):
                        errors.append(f"{rel}:features.balance: must be an object")
                    elif "command" in bal:
                        parse_byte(bal["command"], f"{rel}:features.balance.command", errors)
                if "batteryCommand" in feats and feats["batteryCommand"] is not None:
                    parse_byte(feats["batteryCommand"], f"{rel}:features.batteryCommand", errors)

        if "eq" in data and data["eq"] is not None:
            if not isinstance(data["eq"], dict):
                errors.append(f"{rel}:eq: must be an object")
            else:
                validate_eq(data["eq"], defaults.get("eq", {}), f"{rel}:eq", errors)

        if "touch" in data and data["touch"] is not None:
            touch = data["touch"]
            if not isinstance(touch, dict):
                errors.append(f"{rel}:touch: must be an object")
            else:
                if "slots" in touch:
                    validate_key_options(touch["slots"], f"{rel}:touch.slots", errors)
                if "functions" in touch:
                    validate_key_options(touch["functions"], f"{rel}:touch.functions", errors)

        if "pollCommands" in data and data["pollCommands"] is not None:
            pc = data["pollCommands"]
            if not isinstance(pc, list):
                errors.append(f"{rel}:pollCommands: must be a list")
            else:
                for idx, cmd in enumerate(pc):
                    parse_byte(cmd, f"{rel}:pollCommands[{idx}]", errors)

    if errors:
        print("Model validation FAILED:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(f"Validated {len(model_files)} model profile(s): {', '.join(seen_ids.keys())}")
    return 0


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    models_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else repo_root / "models"
    return validate_models(models_dir)


if __name__ == "__main__":
    raise SystemExit(main())
