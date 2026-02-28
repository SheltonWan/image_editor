#!/usr/bin/env python3
# -*- coding: utf-8 -*-

from __future__ import annotations

import re
import sys
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Result:
    changed: bool
    message: str


BUNDLE_ID_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$")
XCODE_TEST_SUFFIXES = (".RunnerTests", ".RunnerUITests")


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def try_read_text(path: Path) -> str | None:
    try:
        return path.read_text(encoding="utf-8")
    except Exception:
        return None


def write_text_if_changed(path: Path, new_text: str) -> bool:
    old_text = path.read_text(encoding="utf-8") if path.exists() else ""
    if old_text == new_text:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(new_text, encoding="utf-8")
    return True


def validate_bundle_id(value: str, label: str) -> None:
    if not BUNDLE_ID_RE.match(value):
        raise SystemExit(
            f"[error] invalid {label}: {value}\n"
            "Expected reverse-domain identifier like: com.example.my_app (letters/digits/underscore, dot-separated)."
        )


def should_exclude_path(path: Path) -> bool:
    parts = set(path.parts)
    if ".git" in parts:
        return True

    # Generated / vendor directories (avoid huge trees and false positives).
    exclude_dirs = {
        "build",
        ".dart_tool",
        ".idea",
        "Pods",
        ".symlinks",
        ".gradle",
        ".cxx",
        "DerivedData",
        "xcuserdata",
        "Carthage",
        "node_modules",
    }
    if parts & exclude_dirs:
        return True

    # Avoid scanning binary assets.
    if path.suffix.lower() in {
        ".png",
        ".jpg",
        ".jpeg",
        ".gif",
        ".webp",
        ".ico",
        ".icns",
        ".ttf",
        ".otf",
        ".woff",
        ".woff2",
        ".pdf",
        ".zip",
        ".jar",
        ".keystore",
        ".jks",
        ".class",
        ".a",
        ".so",
        ".dylib",
        ".framework",
    }:
        return True

    return False


def find_occurrences(
    search_roots: list[Path],
    needles: set[str],
    max_files_per_needle: int = 25,
) -> dict[str, list[tuple[Path, list[int]]]]:
    findings: dict[str, list[tuple[Path, list[int]]]] = {n: [] for n in needles}
    if not needles:
        return findings

    for base in search_roots:
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file():
                continue
            if should_exclude_path(path):
                continue

            # Skip very large files.
            try:
                if path.stat().st_size > 2 * 1024 * 1024:
                    continue
            except OSError:
                continue

            text = try_read_text(path)
            if text is None:
                continue
            if "\x00" in text:
                continue

            for needle in needles:
                if len(findings[needle]) >= max_files_per_needle:
                    continue
                if needle not in text:
                    continue
                line_nums: list[int] = []
                for idx, line in enumerate(text.splitlines(), start=1):
                    if needle in line:
                        line_nums.append(idx)
                        if len(line_nums) >= 3:
                            break
                findings[needle].append((path, line_nums))

    return {k: v for k, v in findings.items() if v}


def update_android_gradle_kts(path: Path, new_id: str) -> tuple[Result, str | None, str | None]:
    if not path.exists():
        return Result(False, f"[skip] missing {path}"), None, None

    text = read_text(path)

    ns_re = re.compile(r'(^\s*namespace\s*=\s*\")(.*?)(\"\s*$)', re.MULTILINE)
    appid_re = re.compile(r'(^\s*applicationId\s*=\s*\")(.*?)(\"\s*$)', re.MULTILINE)

    old_ns = None
    old_appid = None
    m = ns_re.search(text)
    if m:
        old_ns = m.group(2)
    m = appid_re.search(text)
    if m:
        old_appid = m.group(2)

    new_text = text
    changed = False

    if ns_re.search(new_text):
        new_text2 = ns_re.sub(lambda mm: mm.group(1) + new_id + mm.group(3), new_text, count=1)
        if new_text2 != new_text:
            new_text = new_text2
            changed = True

    if appid_re.search(new_text):
        new_text2 = appid_re.sub(lambda mm: mm.group(1) + new_id + mm.group(3), new_text, count=1)
        if new_text2 != new_text:
            new_text = new_text2
            changed = True

    if not changed:
        return Result(False, f"[ok] {path} already up-to-date"), old_ns, old_appid

    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (namespace/applicationId)"), old_ns, old_appid


def update_android_kotlin_packages(kotlin_root: Path, old_id: str, new_id: str) -> Result:
    if not kotlin_root.exists():
        return Result(False, f"[skip] missing {kotlin_root}")

    old_dir = kotlin_root / Path(*old_id.split("."))
    new_dir = kotlin_root / Path(*new_id.split("."))

    changed = False

    # Update package declarations in-place for any .kt under kotlin_root.
    for kt in kotlin_root.rglob("*.kt"):
        text = read_text(kt)
        new_text = re.sub(
            rf'^(\s*package\s+){re.escape(old_id)}(\s*)$',
            lambda m: m.group(1) + new_id + m.group(2),
            text,
            flags=re.MULTILINE,
        )
        if new_text != text:
            write_text_if_changed(kt, new_text)
            changed = True

    # Move source files from old package directory to new package directory.
    if old_dir.exists() and old_dir.is_dir():
        for file in old_dir.rglob("*"):
            if not file.is_file():
                continue
            rel = file.relative_to(old_dir)
            dest = new_dir / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            file.replace(dest)
            changed = True

        # Best-effort cleanup of now-empty directories.
        for p in sorted(old_dir.rglob("*"), reverse=True):
            if p.is_dir():
                try:
                    p.rmdir()
                except OSError:
                    pass
        try:
            old_dir.rmdir()
        except OSError:
            pass

    if not changed:
        return Result(False, f"[ok] {kotlin_root} already up-to-date")

    return Result(True, f"[update] {kotlin_root} (package + move)")


def collect_xcode_bundle_ids_from_pbxproj(text: str) -> set[str]:
    ids: set[str] = set()
    pbx_re = re.compile(r"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;\n]+);", re.MULTILINE)
    for m in pbx_re.finditer(text):
        value = m.group(1).strip().strip('"')
        if "$" in value or "$(" in value:
            continue
        if BUNDLE_ID_RE.match(value):
            ids.add(value)
    return ids


def update_xcode_pbxproj_bundle_ids(path: Path, new_id: str) -> tuple[Result, set[str]]:
    if not path.exists():
        return Result(False, f"[skip] missing {path}"), set()

    text = read_text(path)
    old_ids = collect_xcode_bundle_ids_from_pbxproj(text)

    # Replace PRODUCT_BUNDLE_IDENTIFIER values:
    # - Main app target -> new_id
    # - Test targets -> keep suffix (.RunnerTests / .RunnerUITests)
    pbx_re = re.compile(r"(PRODUCT_BUNDLE_IDENTIFIER\s*=\s*)([^;\n]+)(;)", re.MULTILINE)

    def repl(m: re.Match[str]) -> str:
        raw = m.group(2).strip()
        value = raw.strip('"')
        if "$" in value or "$(" in value:
            return m.group(0)
        if not BUNDLE_ID_RE.match(value):
            return m.group(0)

        for suffix in XCODE_TEST_SUFFIXES:
            if value.endswith(suffix):
                replacement = f"{new_id}{suffix}"
                if replacement == value:
                    return m.group(0)
                return m.group(1) + (f'"{replacement}"' if raw.startswith('"') else replacement) + m.group(3)

        if value == new_id:
            return m.group(0)
        return m.group(1) + (f'"{new_id}"' if raw.startswith('"') else new_id) + m.group(3)

    new_text = pbx_re.sub(repl, text)
    if new_text == text:
        return Result(False, f"[ok] {path} already up-to-date"), old_ids

    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (PRODUCT_BUNDLE_IDENTIFIER)"), old_ids


def update_xcconfig_bundle_id(path: Path, new_id: str) -> tuple[Result, str | None]:
    if not path.exists():
        return Result(False, f"[skip] missing {path}"), None

    text = read_text(path)
    line_re = re.compile(r"^(\s*PRODUCT_BUNDLE_IDENTIFIER\s*=\s*)([^\r\n#]+)(\s*)$", re.MULTILINE)
    m = line_re.search(text)
    old_id = m.group(2).strip() if m else None

    def repl(mm: re.Match[str]) -> str:
        return mm.group(1) + new_id + mm.group(3)

    new_text = line_re.sub(repl, text, count=1)
    if new_text == text:
        return Result(False, f"[ok] {path} already up-to-date"), old_id

    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (PRODUCT_BUNDLE_IDENTIFIER)"), old_id


def update_xcconfig_product_copyright(path: Path, new_company: str) -> tuple[Result, str | None]:
    if not path.exists():
        return Result(False, f"[skip] missing {path}"), None

    text = read_text(path)
    line_re = re.compile(r"^(\s*PRODUCT_COPYRIGHT\s*=\s*)([^\r\n#]*)(\s*)$", re.MULTILINE)
    m = line_re.search(text)
    if not m:
        return Result(False, f"[skip] {path} missing PRODUCT_COPYRIGHT"), None

    current_value = m.group(2)
    # Find a company token like com.example (optionally with more segments).
    token_re = re.compile(r"\bcom\.[A-Za-z0-9_.-]+\b")
    token_m = token_re.search(current_value)
    old_token = token_m.group(0) if token_m else None

    if old_token is None:
        return Result(False, f"[skip] {path} PRODUCT_COPYRIGHT has no com.* token"), None
    if old_token == new_company:
        return Result(False, f"[ok] {path} already up-to-date"), old_token

    def repl(mm: re.Match[str]) -> str:
        value = mm.group(2)
        value = token_re.sub(new_company, value, count=1)
        return mm.group(1) + value + mm.group(3)

    new_text = line_re.sub(repl, text, count=1)
    if new_text == text:
        return Result(False, f"[ok] {path} already up-to-date"), old_token

    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (PRODUCT_COPYRIGHT)"), old_token


def update_linux_application_id(path: Path, new_id: str) -> tuple[Result, str | None]:
    if not path.exists():
        return Result(False, f"[skip] missing {path}"), None

    text = read_text(path)
    # set(APPLICATION_ID "com.example.foo")
    re_line = re.compile(r'^(\s*set\(APPLICATION_ID\s+\")(.*?)(\"\)\s*)$', re.MULTILINE)
    m = re_line.search(text)
    old_id = m.group(2) if m else None

    new_text = re_line.sub(lambda mm: mm.group(1) + new_id + mm.group(3), text, count=1)
    if new_text == text:
        return Result(False, f"[ok] {path} already up-to-date"), old_id

    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (APPLICATION_ID)"), old_id


def update_windows_runner_rc_company(path: Path, new_id: str) -> tuple[Result, str | None]:
    if not path.exists():
        return Result(False, f"[skip] missing {path}"), None

    text = read_text(path)

    # VALUE "CompanyName", "com.example" "\0"
    company_re = re.compile(r'^(\s*VALUE\s+"CompanyName",\s+")(.*?)("\s+"\\0"\s*)$', re.MULTILINE)
    m = company_re.search(text)
    old_company = m.group(2) if m else None

    new_text = company_re.sub(lambda mm: mm.group(1) + new_id + mm.group(3), text, count=1)

    # VALUE "LegalCopyright", "Copyright (C) 2026 com.xxx. All rights reserved." "\0"
    # If we can detect a company string, replace it; otherwise do a conservative replace of any `com.*` token.
    if old_company and old_company != new_id:
        new_text2 = new_text.replace(old_company, new_id)
    else:
        new_text2 = re.sub(r'(Copyright\s*\(C\)\s*\d{4}\s+)(com\.[A-Za-z0-9_.-]+)(\.)', r'\1' + new_id + r'\3', new_text)
    new_text = new_text2

    if new_text == text:
        return Result(False, f"[ok] {path} already up-to-date"), old_company

    write_text_if_changed(path, new_text)
    return Result(True, f"[update] {path} (CompanyName/LegalCopyright)"), old_company


def main(argv: list[str]) -> int:
    import argparse

    parser = argparse.ArgumentParser(description="Update application identifiers (namespace / bundle id) across platforms.")
    parser.add_argument("--root", default=None, help="Project root (defaults to script's parent/..) ")

    parser.add_argument(
        "--id",
        default=None,
        help="Identifier to apply to Android (namespace/applicationId), iOS bundle id, macOS bundle id (e.g. com.example.sanguo).",
    )
    parser.add_argument("--android-id", default=None, help="Android namespace/applicationId override")
    parser.add_argument("--ios-bundle-id", default=None, help="iOS bundle identifier override")
    parser.add_argument("--macos-bundle-id", default=None, help="macOS bundle identifier override")
    parser.add_argument("--dry-run", action="store_true", help="Print what would change without writing files")
    parser.add_argument(
        "--no-validate",
        action="store_true",
        help="Do not scan workspace for old identifiers after applying changes",
    )
    parser.add_argument(
        "--max-validate-files",
        type=int,
        default=25,
        help="Max files to report per identifier when validation finds leftovers",
    )

    args = parser.parse_args(argv)

    root = Path(args.root).resolve() if args.root else Path(__file__).resolve().parent.parent

    android_id = args.android_id or args.id
    ios_id = args.ios_bundle_id or args.id
    macos_id = args.macos_bundle_id or args.id

    if not android_id and not ios_id and not macos_id:
        raise SystemExit("[error] provide --id or one of --android-id/--ios-bundle-id/--macos-bundle-id")

    if android_id:
        validate_bundle_id(android_id, "android id")
    if ios_id:
        validate_bundle_id(ios_id, "ios bundle id")
    if macos_id:
        validate_bundle_id(macos_id, "macos bundle id")

    results: list[Result] = []
    old_needles: set[str] = set()

    # Android
    if android_id:
        gradle_path = root / "android/app/build.gradle.kts"
        res, old_ns, old_appid = update_android_gradle_kts(gradle_path, android_id)
        results.append(res)

        for old in (old_ns, old_appid):
            if old and old != android_id and BUNDLE_ID_RE.match(old):
                old_needles.add(old)

        # Update Kotlin package + move files based on previous namespace (if detected).
        kotlin_root = root / "android/app/src/main/kotlin"
        if old_ns and BUNDLE_ID_RE.match(old_ns) and old_ns != android_id:
            if args.dry_run:
                results.append(Result(False, f"[dry-run] would update {kotlin_root} package {old_ns} -> {android_id}"))
            else:
                results.append(update_android_kotlin_packages(kotlin_root, old_ns, android_id))
        else:
            results.append(Result(False, f"[skip] kotlin package move (old namespace not detected or unchanged)"))

    # iOS
    if ios_id:
        pbx = root / "ios/Runner.xcodeproj/project.pbxproj"
        if args.dry_run:
            results.append(Result(False, f"[dry-run] would update {pbx} PRODUCT_BUNDLE_IDENTIFIER -> {ios_id}"))
        else:
            res, old_ids = update_xcode_pbxproj_bundle_ids(pbx, ios_id)
            results.append(res)
            for old in old_ids:
                if old == ios_id:
                    continue
                if any(old == f"{ios_id}{suffix}" for suffix in XCODE_TEST_SUFFIXES):
                    continue
                if not old.startswith("org.cocoapods"):
                    old_needles.add(old)

    # macOS
    if macos_id:
        xc = root / "macos/Runner/Configs/AppInfo.xcconfig"
        if args.dry_run:
            results.append(Result(False, f"[dry-run] would update {xc} PRODUCT_BUNDLE_IDENTIFIER -> {macos_id}"))
            results.append(Result(False, f"[dry-run] would update {xc} PRODUCT_COPYRIGHT -> {macos_id}"))
        else:
            res, old_xc = update_xcconfig_bundle_id(xc, macos_id)
            results.append(res)
            if old_xc and old_xc != macos_id and BUNDLE_ID_RE.match(old_xc):
                old_needles.add(old_xc)

            res, old_token = update_xcconfig_product_copyright(xc, macos_id)
            results.append(res)
            if old_token and old_token != macos_id and BUNDLE_ID_RE.match(old_token):
                old_needles.add(old_token)

        pbx = root / "macos/Runner.xcodeproj/project.pbxproj"
        if args.dry_run:
            results.append(Result(False, f"[dry-run] would update {pbx} PRODUCT_BUNDLE_IDENTIFIER -> {macos_id}"))
        else:
            res, old_ids = update_xcode_pbxproj_bundle_ids(pbx, macos_id)
            results.append(res)
            for old in old_ids:
                if old == macos_id:
                    continue
                if any(old == f"{macos_id}{suffix}" for suffix in XCODE_TEST_SUFFIXES):
                    continue
                if not old.startswith("org.cocoapods"):
                    old_needles.add(old)

    # Linux (GTK application id)
    if android_id:
        linux_cmake = root / "linux/CMakeLists.txt"
        if args.dry_run:
            results.append(Result(False, f"[dry-run] would update {linux_cmake} APPLICATION_ID -> {android_id}"))
        else:
            res, old_linux = update_linux_application_id(linux_cmake, android_id)
            results.append(res)
            if old_linux and old_linux != android_id and BUNDLE_ID_RE.match(old_linux):
                old_needles.add(old_linux)

    # Windows (no bundle id file by default; use CompanyName as the canonical com.* identity)
    if android_id:
        win_rc = root / "windows/runner/Runner.rc"
        if args.dry_run:
            results.append(Result(False, f"[dry-run] would update {win_rc} CompanyName -> {android_id}"))
        else:
            res, old_company = update_windows_runner_rc_company(win_rc, android_id)
            results.append(res)
            if old_company and old_company != android_id and BUNDLE_ID_RE.match(old_company):
                old_needles.add(old_company)

    any_changed = any(r.changed for r in results)
    for r in results:
        debugPrint(r.message)

    if not args.dry_run and not args.no_validate and old_needles:
        platform_roots = [
            root / "android",
            root / "ios",
            root / "macos",
            root / "windows",
            root / "linux",
            root / "web",
        ]
        findings = find_occurrences(platform_roots, old_needles, max_files_per_needle=args.max_validate_files)
        if findings:
            debugPrint("[error] identifier migration incomplete: old identifiers still found")
            for needle, items in findings.items():
                debugPrint(f"  - {needle}")
                for p, lines in items:
                    if lines:
                        lines_str = ",".join(str(n) for n in lines)
                        debugPrint(f"    - {p} (lines {lines_str})")
                    else:
                        debugPrint(f"    - {p}")
            debugPrint("[hint] Re-run with --no-validate to bypass (not recommended).")
            return 2

    if any_changed:
        debugPrint("[done] App identifiers updated.")
    else:
        debugPrint("[done] No changes needed.")

    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
