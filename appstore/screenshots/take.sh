#!/usr/bin/env bash
# Takes the App Store screenshots in the simulator: iPhone 6.9" and iPad 13", English and German.
# The app is built with the SCREENSHOTS condition (AnimalGuide/Data/ScreenshotMode.swift): a sample
# Kenya life list in memory, and the start screen chosen by launch arguments.
#
# appstore/screenshots/take.sh [iphone|ipad|ipad11]…   (default: iphone ipad)
# STEPS="build boot shots" are the parts to run, for a workflow that wants to see each.
# ONLY="2-4" takes only the pictures with these numbers.
# KEEP=folder also copies each picture there as soon as it is taken.
# LANGS="de" takes only German ones. ipad11 is for checking layouts, not for the App Store.
set -euo pipefail
cd "$(dirname "$0")"
REPO=$(cd ../.. && pwd)
DD=${DERIVED_DATA:-$TMPDIR/animalguide-screenshots}

udid() { xcrun simctl list devices available -j | python3 -c "import json, sys
name = sys.argv[1]
print(next(d['udid'] for ds in json.load(sys.stdin)['devices'].values() for d in ds if d['name'] == name))" "$1"; }

# Runs a command for at most so many seconds (macOS has no timeout): simctl sometimes hangs.
limit() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }

shot() { # shot <udid> <lang> <file> <wait> [launch arguments]
    local udid=$1 lang=$2 file=$3 wait=$4; shift 4
    [[ $(basename "$file") =~ ^[${ONLY:-1-9}]- ]] || return 0
    rm -f "$file"
    local locale=en_US; [ "$lang" = de ] && locale=de_DE
    limit 120 xcrun simctl launch --terminate-running-process "$udid" com.mowolf.AnimalGuide \
        -AppleLanguages "($lang)" -AppleLocale $locale -didShowOnboarding YES -selectedRegionIDs country:KE "$@" >/dev/null \
        || { echo "$(date +%T) $file: the app did not start" >&2; failed=1; return 0; }
    sleep "$wait"
    limit 60 xcrun simctl io "$udid" screenshot "$file" >/dev/null 2>&1 \
        || { echo "$(date +%T) $file: no screenshot" >&2; failed=1; return 0; }
    echo "$(date +%T) $file"
    [ -z "${KEEP:-}" ] || { mkdir -p "$KEEP/$(dirname "$file")"; cp "$file" "$KEEP/$file"; }
}

STEPS=${STEPS:-build boot shots}
does() { [[ " $STEPS " == *" $1 "* ]]; }

# Waits, for at most 12 minutes, until the machine has done the work of the simulator's first start.
settle() {
    local load i
    for i in $(seq 1 48); do
        load=$(sysctl -n vm.loadavg | awk '{ print int($2) }')
        [ $((i % 4)) != 1 ] || echo "$(date +%T) load $load"
        [ "$load" -ge 12 ] || return 0
        sleep 15
    done
}

failed=0
[ $# -gt 0 ] || set -- iphone ipad
for device in "$@"; do
    case $device in
        iphone) udid=$(udid "iPhone 18 Pro Max");;
        ipad) udid=$(udid "iPad Pro 13-inch (M5)");;
        ipad11) udid=$(udid "iPad Pro 11-inch (M5)");;
        *) echo "unknown device: $device" >&2; exit 1;;
    esac
    if does build; then
    echo "$(date +%T) $device: build"
    xcodebuild build -project "$REPO/AnimalGuide.xcodeproj" -scheme AnimalGuide -configuration Debug \
        -destination "id=$udid" -derivedDataPath "$DD" -quiet \
        SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) DEBUG SCREENSHOTS' CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
    fi
    if does boot; then
    echo "$(date +%T) $device: start the simulator"
    # Without widgets, indexing and the like, which can overload a small machine after the first start.
    limit 120 xcrun simctl boot "$udid" --disabledJob=com.apple.chronod --disabledJob=com.apple.searchd \
        --disabledJob=com.apple.spotlightknowledged --disabledJob=com.apple.suggestd \
        --disabledJob=com.apple.photoanalysisd --disabledJob=com.apple.mediaanalysisd \
        --disabledJob=com.apple.assistantd || limit 120 xcrun simctl boot "$udid" 2>/dev/null || true
    limit 600 xcrun simctl bootstatus "$udid"
    settle
    limit 180 xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 \
        || echo "$(date +%T) $device: the status bar stays as it is" >&2
    echo "$(date +%T) $device: install"
    limit 600 xcrun simctl install "$udid" "$DD/Build/Products/Debug-iphonesimulator/AnimalGuide.app"
    fi
    does shots || continue
    for lang in ${LANGS:-en de}; do
        out=$lang/$device; mkdir -p "$out"
        shot "$udid" $lang "$out/1-explore.png" 20 -screenshotTab explore
        shot "$udid" $lang "$out/2-animal.png" 20 -screenshotTab explore -screenshotAnimal 43694
        shot "$udid" $lang "$out/3-animal-facts.png" 20 -screenshotTab explore -screenshotAnimal 43694 -screenshotScroll facts
        shot "$udid" $lang "$out/4-animal-range.png" 20 -screenshotTab explore -screenshotAnimal 43694 -screenshotScroll range
        shot "$udid" $lang "$out/5-filters.png" 15 -screenshotTab explore -screenshotFilters YES
        shot "$udid" $lang "$out/6-identify.png" 15 -screenshotTab identify -screenshotFinder features
        shot "$udid" $lang "$out/7-identify-results.png" 15 -screenshotTab identify -screenshotFinder results
        shot "$udid" $lang "$out/8-life-list.png" 12 -screenshotTab lifeList
        shot "$udid" $lang "$out/9-life-list-filters.png" 15 -screenshotTab lifeList -screenshotFilters YES
    done
done
does shots && xcrun simctl terminate "$udid" com.mowolf.AnimalGuide 2>/dev/null
exit $failed
