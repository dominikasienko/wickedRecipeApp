#!/usr/bin/env python3
"""Validate Wicked Recipe String Catalogs and optionally verify Xcode extraction."""

from __future__ import annotations

import argparse
import collections
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Iterable


ROOT = Path(__file__).resolve().parents[1]
SUPPORTED = ("en", "fr", "de", "it", "pl", "es")
TARGETS = SUPPORTED[1:]
REQUIRED_PLURALS = {
    "%@ (%lld days)",
    "%lld calendar days covered",
    "%lld calendar days have no entries; they are not counted as zero intake",
    "%lld days",
    "Average daily beverage volume across %lld days with entries",
    "This recipe makes %lld servings. Choose the number planned for this meal.",
}
PLURAL_CATEGORIES = {
    "en": {"one", "other"},
    "fr": {"one", "other"},
    "de": {"one", "other"},
    "it": {"one", "other"},
    "pl": {"one", "few", "many", "other"},
    "es": {"one", "other"},
}
PLURAL_SAMPLE_COUNTS = (0, 1, 2, 3, 5, 11, 12, 14, 21, 22, 25, 101)

# Reviewed terms whose spelling is naturally shared with English in that locale.
IDENTICAL_COPY_ALLOWLIST = {
    "(%lld)": set(TARGETS),
    "**%lld g**": set(TARGETS),
    "**%lld–%lld g**": set(TARGETS),
    "%@ / %@–%@ g": set(TARGETS),
    "%@ kcal": set(TARGETS),
    "%lld": set(TARGETS),
    "%lld / %lld (%@)": set(TARGETS),
    "%lld fruits": {"fr"},
    "%lld kcal": set(TARGETS),
    "%lld min": set(TARGETS),
    "%lld ml": set(TARGETS),
    "%lld.": set(TARGETS),
    "%lld%%": set(TARGETS),
    "AJCN Beverage Hydration Index (2016)": {"fr", "de", "it", "es"},
    "Account": {"it"},
    "Calories": {"fr"},
    "Date": {"fr"},
    "Details": {"de"},
    "Error": {"es"},
    "Email": {"it"},
    "Espresso": {"de", "it", "pl", "es"},
    "Fruits": {"fr"},
    "G": set(TARGETS),
    "Instructions": {"fr"},
    "Lunch": {"pl"},
    "ml": set(TARGETS),
    "Name": {"de"},
    "Notifications": {"fr"},
    "Nutrition": {"fr"},
    "OK": set(TARGETS),
    "Open Food Facts (ODbL)": set(TARGETS),
    "Password": {"it"},
    "Sections": {"fr"},
    "Snack": {"de"},
    "System": {"de", "pl"},
    "USDA FoodData Central": set(TARGETS),
    "Vegan": {"de"},
    "Volume": {"fr", "it", "es"},
    "Volume (ml)": {"fr", "it"},
}

PHOTO_PERMISSION_REFERENCE = {
    "en": "This app needs photo library access so you can add recipe and profile photos.",
    "fr": "Cette app a besoin d’accéder à votre photothèque pour vous permettre d’ajouter des photos à vos recettes et à votre profil.",
    "de": "Diese App benötigt Zugriff auf deine Fotomediathek, damit du Fotos zu Rezepten und deinem Profil hinzufügen kannst.",
    "it": "Questa app ha bisogno di accedere alla libreria foto per permetterti di aggiungere foto alle ricette e al profilo.",
    "pl": "Ta aplikacja potrzebuje dostępu do biblioteki zdjęć, aby umożliwić dodawanie zdjęć do przepisów i profilu.",
    "es": "Esta app necesita acceder a tu fototeca para que puedas añadir fotos a tus recetas y a tu perfil.",
}

PRINTF_TOKEN = re.compile(
    r"%%|%(?:(\d+)\$)?[-+#0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?"
    r"(hh|h|ll|l|z|t|j)?([@diuoxXfFeEgGaAcCsSp])"
)
PLURAL_ID = "|==|plural."


class DuplicateJSONKey(ValueError):
    pass


def unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise DuplicateJSONKey(f"duplicate JSON key: {key!r}")
        result[key] = value
    return result


def read_catalog(path: Path, errors: list[str]) -> dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_object)
    except (OSError, json.JSONDecodeError, DuplicateJSONKey) as exc:
        errors.append(f"{path.relative_to(ROOT)}: {exc}")
        return {}


def string_units(node: Any) -> Iterable[dict[str, Any]]:
    if isinstance(node, dict):
        unit = node.get("stringUnit")
        if isinstance(unit, dict):
            yield unit
        for name, child in node.items():
            if name != "stringUnit":
                yield from string_units(child)
    elif isinstance(node, list):
        for child in node:
            yield from string_units(child)


def format_tokens(value: str) -> list[tuple[int | None, tuple[str, str]]]:
    tokens: list[tuple[int | None, tuple[str, str]]] = []
    for match in PRINTF_TOKEN.finditer(value):
        if match.group(0) == "%%":
            continue
        position = int(match.group(1)) if match.group(1) else None
        tokens.append((position, (match.group(2) or "", match.group(3))))
    return tokens


def placeholders_match(source: str, localized: str) -> bool:
    expected = format_tokens(source)
    actual = format_tokens(localized)
    if len(expected) != len(actual):
        return False
    if not expected:
        return True
    if all(position is None for position, _ in actual):
        return [kind for _, kind in expected] == [kind for _, kind in actual]
    if any(position is None for position, _ in actual):
        return False
    expected_types = [kind for _, kind in expected]
    seen: list[int] = []
    for position, kind in actual:
        assert position is not None
        if not 1 <= position <= len(expected_types) or expected_types[position - 1] != kind:
            return False
        seen.append(position)
    return sorted(seen) == list(range(1, len(expected_types) + 1))


def cardinal_category(locale: str, count: int) -> str:
    if locale == "pl":
        if count == 1:
            return "one"
        if count % 10 in (2, 3, 4) and count % 100 not in (12, 13, 14):
            return "few"
        if count != 1 and (
            count % 10 in (0, 1) or count % 10 >= 5 or count % 100 in (12, 13, 14)
        ):
            return "many"
        return "other"
    if locale == "fr":
        return "one" if count in (0, 1) else "other"
    return "one" if count == 1 else "other"


def locale_values(entry: dict[str, Any], locale: str) -> tuple[list[dict[str, Any]], set[str]]:
    localized = entry.get("localizations", {}).get(locale, {})
    units = list(string_units(localized))
    plural = localized.get("variations", {}).get("plural", {})
    categories = set(plural) if isinstance(plural, dict) else set()
    return units, categories


def validate_catalog(
    path: Path,
    errors: list[str],
    *,
    required_locales: tuple[str, ...],
    check_identical: bool,
    required_plurals: set[str] | None = None,
) -> tuple[dict[str, Any], dict[str, int], int]:
    catalog = read_catalog(path, errors)
    source_language = catalog.get("sourceLanguage")
    if source_language != "en":
        errors.append(f"{path.name}: expected sourceLanguage 'en', got {source_language!r}")
    if catalog.get("version") not in (None, "1.1"):
        errors.append(f"{path.name}: unexpected String Catalog version {catalog.get('version')!r}")
    entries = catalog.get("strings")
    if not isinstance(entries, dict):
        errors.append(f"{path.name}: missing strings object")
        return catalog, {}, 0

    total = 0
    complete = collections.Counter()
    plural_count = 0
    for key, entry in entries.items():
        if not key:
            errors.append(f"{path.name}: empty source key is not a valid localization entry")
            continue
        total += 1
        if not isinstance(entry, dict):
            errors.append(f"{path.name}: entry {key!r} must be an object")
            continue
        if not isinstance(entry.get("localizations", {}), dict):
            errors.append(f"{path.name}: localizations for {key!r} must be an object")
            continue

        localizations = entry.get("localizations", {})
        unknown = set(localizations) - set(required_locales)
        if unknown:
            errors.append(f"{path.name}: {key!r} has unsupported locales {sorted(unknown)}")

        has_plural = any(
            isinstance(localizations.get(locale, {}).get("variations", {}).get("plural"), dict)
            for locale in required_locales
        )
        if has_plural:
            plural_count += 1
            for locale in required_locales:
                _, categories = locale_values(entry, locale)
                if categories != PLURAL_CATEGORIES[locale]:
                    errors.append(
                        f"{path.name}: {key!r} plural categories for {locale} are "
                        f"{sorted(categories)}, expected {sorted(PLURAL_CATEGORIES[locale])}"
                    )
        if required_plurals is not None and key in required_plurals and not has_plural:
            errors.append(f"{path.name}: count-dependent key {key!r} needs plural variations")
        if required_plurals is not None and key in required_plurals:
            for locale in required_locales:
                _, categories = locale_values(entry, locale)
                for count in PLURAL_SAMPLE_COUNTS:
                    category = cardinal_category(locale, count)
                    if category not in categories:
                        errors.append(
                            f"{path.name}: {key!r} has no {category!r} form for {locale} count {count}"
                        )

        for locale in required_locales:
            localized = localizations.get(locale)
            if not isinstance(localized, dict):
                if locale != "en":
                    errors.append(f"{path.name}: {key!r} is missing locale {locale}")
                continue
            has_unit = isinstance(localized.get("stringUnit"), dict)
            has_variations = isinstance(localized.get("variations"), dict)
            if has_unit and has_variations:
                errors.append(f"{path.name}: {key!r} has both stringUnit and variations for {locale}")
            if has_variations and not isinstance(localized.get("variations", {}).get("plural"), dict):
                errors.append(f"{path.name}: {key!r} has unsupported variation type for {locale}")

            units, _ = locale_values(entry, locale)
            if locale != "en" and not units:
                errors.append(f"{path.name}: {key!r} has no localized value for {locale}")
                continue
            if locale != "en" and units:
                complete[locale] += 1

            for unit in units:
                value = unit.get("value")
                if not isinstance(value, str) or not value.strip():
                    errors.append(f"{path.name}: {key!r} has an empty value for {locale}")
                    continue
                if locale != "en" and unit.get("state") != "translated":
                    errors.append(
                        f"{path.name}: {key!r} value for {locale} is not marked translated "
                        f"(state={unit.get('state')!r})"
                    )
                if not placeholders_match(key, value):
                    errors.append(
                        f"{path.name}: placeholder mismatch in {locale} for {key!r}: {value!r}"
                    )
                if check_identical and locale != "en" and value == key:
                    allowed = IDENTICAL_COPY_ALLOWLIST.get(key, set())
                    if locale not in allowed:
                        errors.append(
                            f"{path.name}: unreviewed source-identical value in {locale}: {key!r}"
                        )
    return catalog, dict(complete), total


def validate_app_language_configuration(errors: list[str]) -> None:
    app_localization_path = ROOT / "RecipePlannerIOS/Model/AppLocalization.swift"
    try:
        source = app_localization_path.read_text(encoding="utf-8")
        match = re.search(r"supportedLanguageIdentifiers\s*=\s*\[([^\]]*)\]", source)
        code_locales = re.findall(r'"([a-z]{2})"', match.group(1)) if match else []
        if set(code_locales) != set(SUPPORTED) or len(code_locales) != len(SUPPORTED):
            errors.append(f"AppLocalization.swift languages are {code_locales}, expected {list(SUPPORTED)}")
    except OSError as exc:
        errors.append(f"Could not read supported-language configuration: {exc}")

    try:
        info = plistlib.loads((ROOT / "RecipePlannerIOS/Info.plist").read_bytes())
        bundle_locales = info.get("CFBundleLocalizations", [])
        if set(bundle_locales) != set(SUPPORTED) or len(bundle_locales) != len(SUPPORTED):
            errors.append(f"Info.plist CFBundleLocalizations are {bundle_locales}, expected {list(SUPPORTED)}")
    except (OSError, plistlib.InvalidFileException) as exc:
        errors.append(f"Could not read Info.plist language configuration: {exc}")

    try:
        project = (ROOT / "RecipePlannerIOS.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        match = re.search(r"knownRegions\s*=\s*\((.*?)\);", project, re.S)
        if not match:
            errors.append("Xcode project has no knownRegions list")
        else:
            regions = set(re.findall(r"(?m)^\s*([A-Za-z][A-Za-z0-9_-]*)\s*,?\s*$", match.group(1)))
            if not set(SUPPORTED).issubset(regions):
                errors.append(f"Xcode project knownRegions are missing {sorted(set(SUPPORTED) - regions)}")
    except OSError as exc:
        errors.append(f"Could not read Xcode project localization configuration: {exc}")


def validate_info_plist_catalog(errors: list[str]) -> tuple[dict[str, Any], int]:
    path = ROOT / "RecipePlannerIOS/InfoPlist.xcstrings"
    catalog, _, total = validate_catalog(
        path, errors, required_locales=SUPPORTED, check_identical=False
    )
    entries = catalog.get("strings", {})
    permission_keys = [key for key in entries if re.fullmatch(r"NS[A-Za-z0-9]+UsageDescription", key)]
    if not permission_keys:
        errors.append("InfoPlist.xcstrings has no localized iOS permission usage descriptions")
    for key in permission_keys:
        for locale in SUPPORTED:
            unit = entries.get(key, {}).get("localizations", {}).get(locale, {}).get("stringUnit", {})
            if not isinstance(unit.get("value"), str) or not unit["value"].strip():
                errors.append(f"InfoPlist.xcstrings: {key!r} is missing {locale}")

    photo = entries.get("NSPhotoLibraryUsageDescription", {}).get("localizations", {})
    for locale, expected in PHOTO_PERMISSION_REFERENCE.items():
        actual = photo.get(locale, {}).get("stringUnit", {}).get("value")
        if actual != expected:
            errors.append(
                f"Photo-library permission wording for {locale} differs from the reviewed reference"
            )
    return catalog, total


def xliff_text(node: ET.Element | None) -> str:
    if node is None:
        return ""
    pieces = [node.text or ""]
    for child in list(node):
        if child.tag.rsplit("}", 1)[-1] == "ph":
            pieces.append(child.attrib.get("equiv-text", child.attrib.get("id", "")))
        else:
            pieces.append(xliff_text(child))
        pieces.append(child.tail or "")
    return "".join(pieces)


def verify_xcode_extraction(project_path: Path, catalog_keys: set[str], errors: list[str]) -> None:
    xcodebuild = shutil.which("xcodebuild")
    if not xcodebuild:
        errors.append("xcodebuild is unavailable; code-reference extraction was not verified")
        return
    with tempfile.TemporaryDirectory(prefix="wicked-recipe-localization-") as temp:
        export_path = Path(temp)
        command = [
            xcodebuild,
            "-exportLocalizations",
            "-project",
            str(project_path),
            "-localizationPath",
            str(export_path),
            "-defaultLanguage",
            "en",
        ]
        for locale in SUPPORTED:
            command.extend(("-exportLanguage", locale))
        print("Xcode extraction command:", " ".join(command))
        completed = subprocess.run(command, capture_output=True, text=True, check=False)
        if completed.returncode:
            tail = "\n".join((completed.stdout + completed.stderr).splitlines()[-35:])
            errors.append(f"xcodebuild -exportLocalizations failed ({completed.returncode}):\n{tail}")
            return

        ns = {"x": "urn:oasis:names:tc:xliff:document:1.2"}
        for locale in SUPPORTED:
            xliff_path = export_path / f"{locale}.xcloc/Localized Contents/{locale}.xliff"
            if not xliff_path.exists():
                errors.append(f"Xcode did not export {locale} localization XLIFF")
                continue
            try:
                root = ET.parse(xliff_path).getroot()
            except ET.ParseError as exc:
                errors.append(f"Invalid {locale} XLIFF: {exc}")
                continue
            localized_units = 0
            extracted: set[str] = set()
            missing_targets: list[str] = []
            for file_node in root.findall(".//x:file", ns):
                original = file_node.get("original", "")
                if not original.endswith("Localizable.xcstrings"):
                    continue
                for unit in file_node.findall(".//x:trans-unit", ns):
                    identifier = unit.get("id", "")
                    if not identifier:
                        continue
                    key = identifier.split(PLURAL_ID, 1)[0]
                    extracted.add(key)
                    target = unit.find("x:target", ns)
                    if locale == "en":
                        continue
                    if target is None or not xliff_text(target).strip():
                        missing_targets.append(identifier)
                    else:
                        localized_units += 1
            unreferenced = extracted - catalog_keys
            if unreferenced:
                errors.append(
                    f"Xcode extraction found {len(unreferenced)} source key(s) missing from Localizable.xcstrings: "
                    f"{sorted(unreferenced)[:8]}"
                )
            if missing_targets:
                errors.append(
                    f"Xcode export has {len(missing_targets)} untranslated {locale} source variant(s): "
                    f"{missing_targets[:8]}"
                )
            if locale == "en":
                print(f"Xcode extraction en: {len(extracted)} localized source keys")
            else:
                print(f"Xcode export {locale}: {localized_units} translated variants; {len(missing_targets)} missing")

            # The InfoPlist XLIFF must also contain every configured permission string.
            info_units = []
            for file_node in root.findall(".//x:file", ns):
                if not file_node.get("original", "").endswith("InfoPlist.xcstrings"):
                    continue
                info_units = file_node.findall(".//x:trans-unit", ns)
                break
            for unit in info_units:
                if unit.get("id", "").endswith("UsageDescription") and locale != "en":
                    target = unit.find("x:target", ns)
                    if target is None or not xliff_text(target).strip():
                        errors.append(f"Xcode export has no {locale} target for {unit.get('id')}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check-extraction",
        action="store_true",
        help="Run xcodebuild -exportLocalizations and compare extracted source keys and target variants.",
    )
    parser.add_argument(
        "--project",
        type=Path,
        default=ROOT / "RecipePlannerIOS.xcodeproj",
        help="Xcode project used by --check-extraction.",
    )
    args = parser.parse_args()

    errors: list[str] = []
    catalog_path = ROOT / "RecipePlannerIOS/Localizable.xcstrings"
    catalog, coverage, total = validate_catalog(
        catalog_path,
        errors,
        required_locales=SUPPORTED,
        check_identical=True,
        required_plurals=REQUIRED_PLURALS,
    )
    info_catalog, info_total = validate_info_plist_catalog(errors)
    validate_app_language_configuration(errors)

    entries = catalog.get("strings", {})
    print(f"Source catalog: {total} nonempty keys; {sum(1 for k in entries if not k)} empty keys")
    for locale in TARGETS:
        count = coverage.get(locale, 0)
        percent = (100.0 * count / total) if total else 100.0
        print(f"{locale}: {count}/{total} localized keys ({percent:.1f}%)")
    plural_total = sum(
        1
        for entry in entries.values()
        if any("plural" in loc.get("variations", {}) for loc in entry.get("localizations", {}).values())
    )
    print(f"Plural entries: {plural_total}; reviewed source-identical exceptions: {len(IDENTICAL_COPY_ALLOWLIST)} keys")
    print(f"Plural category samples checked at counts: {', '.join(map(str, PLURAL_SAMPLE_COUNTS))}")
    print(f"InfoPlist catalog: {info_total} keys; photo permission translations checked in {len(SUPPORTED)} locales")

    if args.check_extraction:
        verify_xcode_extraction(args.project, set(entries), errors)

    if errors:
        print(f"\nLocalization validation failed with {len(errors)} issue(s):", file=sys.stderr)
        for issue in errors:
            print(f"- {issue}", file=sys.stderr)
        return 1
    print("\nLocalization validation passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
