#!/usr/bin/env python3
"""Prepare Calendar Pro releases and update Sparkle feeds from verified artifacts."""

from __future__ import annotations

import argparse
import base64
import hashlib
import html
import plistlib
import re
import xml.etree.ElementTree as ET
from email.utils import formatdate
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RELEASES = "https://github.com/yelog/calendar-pro/releases"
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
LANG = "{http://www.w3.org/XML/1998/namespace}lang"
CHANNELS = ("appcast.xml", "appcast-beta.xml")
ET.register_namespace("sparkle", SPARKLE[1:-1])


def version_key(version: str) -> tuple[int, ...]:
    # Match release tags, comparing numeric components separately, including beta.9 → beta.10.
    number = r"(0|[1-9][0-9]*)"
    match = re.fullmatch(rf"{number}\.{number}\.{number}(?:-(alpha|beta|rc)\.{number})?", version)
    if not match:
        raise ValueError(f"Invalid release version: {version}")
    major, minor, patch, phase, serial = match.groups()
    rank = ("alpha", "beta", "rc", None).index(phase)
    return int(major), int(minor), int(patch), rank, int(serial or 0)


def build_number(
    version: str, feeds: Path, *, local: bool = False, published_tags: list[str] | None = None
) -> str:
    if local and version == "0.0.0-dev":
        return "1"
    candidate = version_key(version)
    history = {}
    for name in CHANNELS:
        items = ET.parse(feeds / name).findall("channel/item")
        if not items:
            raise ValueError(f"Missing release history in {name}")
        for item in items:
            published = item.findtext(SPARKLE + "shortVersionString", "")
            build = item.findtext(SPARKLE + "version", "")
            if not build.isdecimal() or int(build) <= 0 or history.setdefault(published, build) != build:
                raise ValueError(f"Missing or inconsistent build for {published} in {name}")
    if local and version in history:
        return history[version]  # Preserve historical builds, including their leading zero.
    latest = max(history, key=version_key)
    if candidate <= version_key(latest):
        raise ValueError(f"{version} must be newer than {latest}")
    # An interrupted run may have published a signed DMG before pushing its feed.
    for tag in published_tags or []:
        if tag.startswith("v") and tag != f"v{version}" and version_key(tag[1:]) > version_key(latest):
            raise ValueError(f"{tag} is public but missing from the appcasts. Retry {tag} first.")
    # Keep CFBundleVersion and sparkle:version independent of the marketing version.
    return str(max(map(int, history.values())) + 1)


def release_notes(version: str, changelog: str) -> tuple[str, dict[str, str]]:
    match = re.search(
        rf"^## \[{re.escape(version)}\][^\n]*\n(.*?)(?=^## |\Z)", changelog, re.M | re.S
    )
    if not match:
        raise ValueError(f"No CHANGELOG.md entry for {version}")
    section = match[1].strip()
    descriptions = {}
    counts = []
    # Sparkle picks by xml:lang, falling back to the first element if lookup fails.
    for locale, restart, link in (
        ("en", "Save your changes before restarting Calendar Pro to use this update.", "Full release notes"),
        ("zh-Hans", "新版本将在 Calendar Pro 重新启动后生效，请先保存正在编辑的内容。", "查看完整更新日志"),
    ):
        heading = f"### Highlights ({locale})"
        parts = re.findall(rf"^{re.escape(heading)}\n(.*?)(?=^### |\Z)", section, re.M | re.S)
        if len(parts) != 1:
            raise ValueError(f"Expected one {heading} in CHANGELOG.md for {version}")
        lines = [line.strip() for line in parts[0].splitlines() if line.strip()]
        if not 1 <= len(lines) <= 3 or not all(line.startswith("- ") for line in lines):
            raise ValueError(f"Expected 1–3 single-line bullets under {heading}")
        counts.append(len(lines))
        bullets = "".join(f"<li>{html.escape(line[2:])}</li>" for line in lines)
        descriptions[locale] = (
            f"<ul>{bullets}</ul><p>{restart}</p>"
            f'<p><a href="{RELEASES}/tag/v{version}">{link}</a></p>'
        )
    if counts[0] != counts[1]:
        raise ValueError("English and Chinese highlights must have the same number of bullets")
    return section, descriptions


def update_feeds(version: str, feeds: Path, dmg: Path, plist: Path, descriptions: dict[str, str]) -> None:
    # Recheck against the current main branch after the public download has been verified.
    build = build_number(version, feeds)
    info = plistlib.loads(plist.read_bytes())
    if info.get("CFBundleShortVersionString") != version or info.get("CFBundleVersion") != build:
        raise ValueError(f"Downloaded application must be {version} (build {build})")
    if dmg.name != f"CalendarPro-{version}-universal.dmg" or not dmg.stat().st_size:
        raise ValueError("Unexpected or empty DMG")
    checksum = hashlib.sha256(dmg.read_bytes()).hexdigest()
    if Path(f"{dmg}.sha256").read_text().strip() != f"{checksum}  {dmg.name}":
        raise ValueError("Downloaded DMG does not match the published SHA-256")
    signature = Path(f"{dmg}.sparkle-signature").read_text().strip()
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("Invalid Sparkle signature length")

    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {version}"
    ET.SubElement(item, "pubDate").text = formatdate(usegmt=True)
    ET.SubElement(item, SPARKLE + "version").text = build
    ET.SubElement(item, SPARKLE + "shortVersionString").text = version
    ET.SubElement(item, SPARKLE + "minimumSystemVersion").text = "14.0"
    for locale, summary in descriptions.items():
        ET.SubElement(item, "description", {LANG: locale}).text = summary
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/download/v{version}/{dmg.name}",
        "length": str(dmg.stat().st_size),
        "type": "application/octet-stream",
        SPARKLE + "edSignature": signature,
    })
    ET.indent(item, space="    ", level=2)
    item.tail = "\n        "
    for name in CHANNELS[1:] if "-" in version else CHANNELS:
        path = feeds / name
        tree = ET.parse(path)
        channel = tree.find("channel")
        channel.insert(list(channel).index(channel.find("item")), item)
        tree.write(path, encoding="UTF-8", xml_declaration=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "check", "update"))
    parser.add_argument("version")
    parser.add_argument("--feeds", type=Path, default=ROOT / "docs")
    parser.add_argument("--published-tags", type=Path, help="Public release tags, one per line")
    parser.add_argument("--notes", type=Path, help="Output path for GitHub release notes")
    parser.add_argument("--dmg", type=Path, help="Public DMG verified with sign_update --verify")
    parser.add_argument("--plist", type=Path, help="Info.plist from the mounted public DMG")
    args = parser.parse_args()
    version = args.version.removeprefix("v")
    try:
        if args.action == "build":
            print(build_number(version, args.feeds, local=True))
            return
        notes, summaries = release_notes(version, (ROOT / "CHANGELOG.md").read_text(encoding="utf-8"))
        if args.action == "check":
            tags = args.published_tags.read_text().splitlines() if args.published_tags else []
            print(build_number(version, args.feeds, published_tags=tags))
            if args.notes:
                args.notes.write_text(notes + "\n", encoding="utf-8")
        else:
            if not args.dmg or not args.plist:
                parser.error("update requires --dmg and --plist")
            update_feeds(version, args.feeds, args.dmg, args.plist, summaries)
    except (ET.ParseError, OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
