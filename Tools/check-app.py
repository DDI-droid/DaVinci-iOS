#!/usr/bin/env python3
"""Checks that a built app is for the iPad alone and has what App Store Connect turns an upload away without: its icon, and in
its privacy file a reason for each API on Apple's list that it uses. Says which it uses, for which reason, and who calls them.

check-app.py DaVinci.app DaVinci.app.dSYM"""
import json
import pathlib
import plistlib
import re
import subprocess
import sys

# https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype
# What the app links to starts with an underscore; the rest are Objective-C messages it sends.
LISTED = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": """
        _stat _fstat _fstatat _lstat _getattrlist _getattrlistbulk _fgetattrlist _getattrlistat
        _NSFileCreationDate _NSFileModificationDate _NSURLCreationDateKey _NSURLContentModificationDateKey fileModificationDate""",
    "NSPrivacyAccessedAPICategorySystemBootTime": "_mach_absolute_time systemUptime",
    "NSPrivacyAccessedAPICategoryDiskSpace": """
        _statfs _statvfs _fstatfs _fstatvfs _getattrlist _fgetattrlist _getattrlistat _NSFileSystemFreeSize _NSFileSystemSize
        _NSURLVolumeTotalCapacityKey _NSURLVolumeAvailableCapacityKey _NSURLVolumeAvailableCapacityForImportantUsageKey
        _NSURLVolumeAvailableCapacityForOpportunisticUsageKey""",
    "NSPrivacyAccessedAPICategoryActiveKeyboards": "activeInputModes",
    "NSPrivacyAccessedAPICategoryUserDefaults": "_OBJC_CLASS_$_NSUserDefaults",
}
ICON_PIXELS = 1024
IPAD = 2

app, dsym = map(pathlib.Path, sys.argv[1:])
info = plistlib.loads((app / "Info.plist").read_bytes())
binary = app / info["CFBundleExecutable"]


def lines(*command):
    return subprocess.run([str(c) for c in command], check=True, capture_output=True, text=True).stdout.splitlines()


def last_words(*command):
    return {line.split()[-1] for line in lines(*command) if line.strip()}


def callers(symbol, code):
    calls = [line.split()[0] for line in code if line.endswith("symbol stub for: " + symbol)]
    dwarf = dsym / "Contents/Resources/DWARF" / binary.name
    return sorted({caller.split(" (in ")[0] for caller in lines("atos", "-o", dwarf, "-arch", "arm64", *calls)}) if calls else []


def has_icon():
    name = info.get("CFBundleIcons~ipad", {}).get("CFBundlePrimaryIcon", {}).get("CFBundleIconName")
    catalog = app / "Assets.car"
    images = json.loads("\n".join(lines("xcrun", "assetutil", "--info", catalog))) if name and catalog.exists() else []
    return any(image.get("Name") == name and image.get("PixelWidth") == ICON_PIXELS for image in images)


privacy = app / "PrivacyInfo.xcprivacy"
declared = plistlib.loads(privacy.read_bytes()).get("NSPrivacyAccessedAPITypes", []) if privacy.exists() else []
reasons = {entry["NSPrivacyAccessedAPIType"]: entry["NSPrivacyAccessedAPITypeReasons"] for entry in declared}
linked = last_words("nm", "-u", binary)
messages = last_words("otool", "-v", "-s", "__TEXT", "__objc_methname", binary)
code = lines("otool", "-tV", binary)

problems = []
if info["UIDeviceFamily"] != [IPAD]:
    problems.append("the app is not for the iPad alone")
if not has_icon():
    problems.append(f"no icon of {ICON_PIXELS} pixels in the app")
if not privacy.exists():
    problems.append("no PrivacyInfo.xcprivacy in the app")
if not linked or not messages or not code:
    problems.append("what the app uses could not be read")
for category, names in LISTED.items():
    used = sorted((linked | messages) & set(names.split()))
    for name in used:
        print(f"{name}: {category}, {' '.join(reasons.get(category, [])) or 'no reason'}; called by {', '.join(callers(name, code)) or 'unknown'}")
    if used and not reasons.get(category):
        problems.append(f"no reason in the privacy file for {category}, used by {' '.join(used)}")
    if category in reasons and not used:
        problems.append(f"the privacy file names {category}, which the app doesn't use")
sys.exit("\n".join(problems) or None)
