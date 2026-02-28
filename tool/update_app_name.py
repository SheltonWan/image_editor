#!/usr/bin/env python3
# -*- coding: utf-8 -*-

from __future__ import annotations

import json
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Result:
    changed: bool
    message: str


def eprint(*args: object) -> None:
    debugPrint(*args, file=sys.stderr)


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def write_text_if_changed(path: Path, new_text: str) -> bool:
    old_text = path.read_text(encoding="utf-8") if path.exists() else ""
    if old_text == new_text:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(new_text, encoding="utf-8")
    return True


def update_json_field(path: Path, updates: dict) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    data = json.loads(read_text(path))
    changed = False
    for k, v in updates.items():
        if data.get(k) != v:
            data[k] = v
            changed = True

    if not changed:
        return Result(False, f"[ok] {path} already up-to-date")

    # keep pretty but minimal (matches typical web/manifest.json formatting)
    new_text = json.dumps(data, ensure_ascii=False, indent=4) + "\n"
    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path}")


def update_plist(path: Path, updates: dict[str, str]) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    with path.open("rb") as f:
        plist = plistlib.load(f)

    changed = False
    for k, v in updates.items():
        if plist.get(k) != v:
            plist[k] = v
            changed = True

    if not changed:
        return Result(False, f"[ok] {path} already up-to-date")

    with path.open("wb") as f:
        plistlib.dump(plist, f, sort_keys=False)

    return Result(True, f"[update] {path}")


def update_android_strings_xml(path: Path, app_name: str) -> Result:
    # Ensure minimal resources structure.
    if path.exists():
        tree = ET.parse(path)
        root = tree.getroot()
    else:
        root = ET.Element("resources")
        tree = ET.ElementTree(root)

    if root.tag != "resources":
        return Result(False, f"[skip] unexpected root tag in {path}: {root.tag}")

    target = None
    for child in root.findall("string"):
        if child.attrib.get("name") == "app_name":
            target = child
            break

    changed = False
    if target is None:
        target = ET.SubElement(root, "string", {"name": "app_name"})
        target.text = app_name
        changed = True
    else:
        if (target.text or "") != app_name:
            target.text = app_name
            changed = True

    if not changed:
        return Result(False, f"[ok] {path} already up-to-date")

    path.parent.mkdir(parents=True, exist_ok=True)
    tree.write(path, encoding="utf-8", xml_declaration=True)
    return Result(True, f"[update] {path}")


def update_android_manifest_label(path: Path) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    text = read_text(path)

    # Only update within <application ...> opening tag.
    m = re.search(r"<application\b[^>]*>", text)
    if not m:
        return Result(False, f"[skip] <application> not found in {path}")

    tag = m.group(0)
    new_tag = tag
    if re.search(r"\bandroid:label\s*=", tag):
        new_tag = re.sub(
            r"\bandroid:label\s*=\s*\"[^\"]*\"",
            'android:label="@string/app_name"',
            tag,
        )
    else:
        # insert label after <application
        new_tag = tag.replace("<application", '<application android:label="@string/app_name"', 1)

    if new_tag == tag:
        return Result(False, f"[ok] {path} already up-to-date")

    new_text = text[: m.start()] + new_tag + text[m.end() :]
    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (android:label)")


def update_windows_window_title(path: Path, title: str) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    text = read_text(path)

    # Preferred: Replace first argument to window.Create(L"...")
    pattern = re.compile(r"(window\.Create\(L\")(.*?)(\"\s*,)", re.DOTALL)
    m = pattern.search(text)
    if m:
        if m.group(2) == title:
            return Result(False, f"[ok] {path} already up-to-date")

        new_text = pattern.sub(lambda mm: mm.group(1) + title + mm.group(3), text, count=1)
        write_text_if_changed(path, new_text)
        return Result(True, f"[update] {path} (window title)")

    # Repair: older buggy runs could have replaced the call with literal "\1...\3".
    repair = re.compile(r"if\s*\(\s*!\\1.*?\\3\s*(?P<args>[^\n]*?)\)\s*\)", re.DOTALL)
    rm = repair.search(text)
    if not rm:
        return Result(False, f"[skip] window.Create(L\"...\") not found in {path}")

    args = rm.group("args")
    # args is expected to contain something like: origin, size
    fixed = f'if (!window.Create(L"{title}", {args}))'
    new_text = repair.sub(fixed, text, count=1)
    write_text_if_changed(path, new_text)
    return Result(True, f"[repair] {path} (window title)")


def update_windows_rc_display_names(path: Path, title: str) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    text = read_text(path)
    # Repair artifacts from older buggy runs (literal "\1...\3" lines or inline fragments).
    text = re.sub(r"^\s*\\1.*?\\3\s*$\n?", "", text, flags=re.MULTILINE)
    text = re.sub(r"\\1.*?\\3", "", text)
    changed = False

    def ensure_value_line(key: str, value: str) -> None:
        nonlocal text, changed
        # If key doesn't exist at all, insert after CompanyName if possible.
        if re.search(rf'^\s*VALUE\s+\"{re.escape(key)}\"\s*,', text, flags=re.MULTILINE):
            return
        insert_after = re.search(r'^(\s*VALUE\s+\"CompanyName\"\s*,\s*\".*?\"\s+\"\\0\"\s*)$', text, flags=re.MULTILINE)
        line = f'            VALUE "{key}", "{value}" "\\0"\n'
        if insert_after:
            text = text[: insert_after.end()] + "\n" + line + text[insert_after.end() :]
        else:
            # Fallback: insert near the start of StringFileInfo block.
            block = re.search(r'BLOCK\s+\"040904e4\"\s*\n\s*BEGIN\s*\n', text)
            if block:
                text = text[: block.end()] + line + text[block.end() :]
            else:
                return
        changed = True

    def repl_value(key: str, new_value: str) -> None:
        nonlocal text, changed
        # Example: VALUE "ProductName", "xxx" "\0"
        pattern = re.compile(rf'(VALUE\s+\"{re.escape(key)}\"\s*,\s*\")(.*?)(\"\s+\"\\0\")')
        m = pattern.search(text)
        if not m:
            return
        if m.group(2) == new_value:
            return
        text = pattern.sub(lambda m: m.group(1) + new_value + m.group(3), text, count=1)
        changed = True

    repl_value("FileDescription", title)
    repl_value("ProductName", title)

    ensure_value_line("FileDescription", title)
    ensure_value_line("ProductName", title)

    if not changed:
        return Result(False, f"[ok] {path} already up-to-date")

    write_text_if_changed(path, text)
    return Result(True, f"[update] {path} (ProductName/FileDescription)")


def update_windows_rc_company(path: Path, company: str) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    text = read_text(path)
    # Clean buggy artifacts if any.
    text = re.sub(r"^\s*\\1.*?\\3\s*$\n?", "", text, flags=re.MULTILINE)
    text = re.sub(r"\\1.*?\\3", "", text)

    changed = False

    def repl_value(key: str, new_value: str) -> None:
        nonlocal text, changed
        pattern = re.compile(rf'(VALUE\s+\"{re.escape(key)}\"\s*,\s*\")(.*?)(\"\s+\"\\0\")')
        m = pattern.search(text)
        if not m:
            return
        if m.group(2) == new_value:
            return
        text = pattern.sub(lambda mm: mm.group(1) + new_value + mm.group(3), text, count=1)
        changed = True

    repl_value("CompanyName", company)

    # Best-effort: update any com.xxx token inside the copyright string.
    copyright_pattern = re.compile(r'(VALUE\s+\"LegalCopyright\"\s*,\s*\"Copyright\s*\(C\)\s*\d{4}\s+)([^\"\n]+?)(\.\s+All\s+rights\s+reserved\.\"\s+\"\\0\")')
    m = copyright_pattern.search(text)
    if m:
        # Replace the org part only (commonly com.example)
        if m.group(2) != company:
            text = copyright_pattern.sub(lambda mm: mm.group(1) + company + mm.group(3), text, count=1)
            changed = True

    if not changed:
        return Result(False, f"[ok] {path} already up-to-date")

    write_text_if_changed(path, text)
    return Result(True, f"[update] {path} (CompanyName/LegalCopyright)")


def update_web_index_html(path: Path, title: str) -> Result:
    if not path.exists():
        return Result(False, f"[skip] missing {path}")

    text = read_text(path)
    original = text

    # Repair artifacts from older buggy runs.
    text = re.sub(r"\\1.*?\\3", "", text)

    # Ensure <meta name="apple-mobile-web-app-title" ...>
    apple_title_pattern = re.compile(
        r'(<meta\s+name=\"apple-mobile-web-app-title\"\s+content=\")(.*?)(\"\s*>)',
        flags=re.IGNORECASE,
    )
    if apple_title_pattern.search(text):
        text = apple_title_pattern.sub(lambda m: m.group(1) + title + m.group(3), text, count=1)
    else:
        # Insert after status-bar-style if possible, else near other iOS meta tags.
        status_bar = re.compile(
            r'(<meta\s+name=\"apple-mobile-web-app-status-bar-style\"\s+content=\"[^\"]*\"\s*>)',
            flags=re.IGNORECASE,
        )
        insert = f'\n  <meta name="apple-mobile-web-app-title" content="{title}">'
        if status_bar.search(text):
            text = status_bar.sub(lambda m: m.group(1) + insert, text, count=1)
        else:
            # Fallback: insert before apple-touch-icon.
            apple_icon = re.compile(r'(\n\s*<link\s+rel=\"apple-touch-icon\")', flags=re.IGNORECASE)
            if apple_icon.search(text):
                text = apple_icon.sub(f'\n  <meta name="apple-mobile-web-app-title" content="{title}">\\1', text, count=1)

    # Ensure <title>...</title>
    title_pattern = re.compile(r"(<title>)(.*?)(</title>)", flags=re.DOTALL | re.IGNORECASE)
    if title_pattern.search(text):
        text = title_pattern.sub(lambda m: m.group(1) + title + m.group(3), text, count=1)
    else:
        # Insert before manifest link if present.
        manifest = re.compile(r'(\n\s*<link\s+rel=\"manifest\"\s+href=\"manifest\.json\"\s*>)', flags=re.IGNORECASE)
        if manifest.search(text):
            text = manifest.sub(f'\n  <title>{title}</title>\\1', text, count=1)

    if text == original:
        return Result(False, f"[ok] {path} already up-to-date")

    write_text_if_changed(path, text)
    return Result(True, f"[update] {path}")


def update_flutter_app_info(path: Path, title: str) -> Result:
    # Keep Flutter in-app title consistent with platform display names.
    escaped = title.replace("\\", "\\\\").replace("'", "\\'")
    content = (
        "/// App-level constants used inside Flutter UI.\n"
        "///\n"
        "/// This file is intended to be updated by scripts (see tool/update_app_name.sh)\n"
        "/// so the in-app title stays consistent with platform display names.\n"
        f"const String kAppDisplayName = '{escaped}';\n"
    )

    if not path.exists():
        write_text_if_changed(path, content)
        return Result(True, f"[create] {path}")

    text = read_text(path)
    pattern = re.compile(r"^const\s+String\s+kAppDisplayName\s*=\s*'[^']*';\s*$", re.MULTILINE)
    if pattern.search(text):
        new_text = pattern.sub(f"const String kAppDisplayName = '{escaped}';", text, count=1)
        if new_text == text:
            return Result(False, f"[ok] {path} already up-to-date")
        write_text_if_changed(path, new_text)
        return Result(True, f"[update] {path}")

    # If file exists but doesn't match expected pattern, overwrite with canonical content.
    write_text_if_changed(path, content)
    return Result(True, f"[update] {path} (reset)")


def main(argv: list[str]) -> int:
    import argparse

    parser = argparse.ArgumentParser(description="Update app display name across Flutter platforms.")
    parser.add_argument("--root", default=None, help="Project root (defaults to script's parent/..) ")
    parser.add_argument("--name", required=True, help="New app display name (e.g. 三国卧龙传)")
    parser.add_argument(
        "--company",
        default=None,
        help="Windows only: CompanyName / LegalCopyright org string (e.g. com.yourcompany)",
    )

    args = parser.parse_args(argv)

    root = Path(args.root).resolve() if args.root else Path(__file__).resolve().parent.parent
    name = args.name
    company = args.company

    targets = []

    # Android
    targets.append(update_android_strings_xml(root / "android/app/src/main/res/values/strings.xml", name))
    targets.append(update_android_manifest_label(root / "android/app/src/main/AndroidManifest.xml"))

    # iOS / macOS
    targets.append(update_plist(root / "ios/Runner/Info.plist", {"CFBundleDisplayName": name, "CFBundleName": name}))
    targets.append(update_plist(root / "macos/Runner/Info.plist", {"CFBundleDisplayName": name, "CFBundleName": name}))

    # Windows
    targets.append(update_windows_window_title(root / "windows/runner/main.cpp", name))
    targets.append(update_windows_rc_display_names(root / "windows/runner/Runner.rc", name))
    if company:
        targets.append(update_windows_rc_company(root / "windows/runner/Runner.rc", company))

    # Web
    targets.append(update_json_field(root / "web/manifest.json", {"name": name, "short_name": name}))
    targets.append(update_web_index_html(root / "web/index.html", name))

    # Flutter (in-app title)
    targets.append(update_flutter_app_info(root / "lib/app/app_info.dart", name))

    any_changed = any(r.changed for r in targets)
    for r in targets:
        debugPrint(r.message)

    if any_changed:
        debugPrint("[done] App display name updated.")
    else:
        debugPrint("[done] No changes needed.")

    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
