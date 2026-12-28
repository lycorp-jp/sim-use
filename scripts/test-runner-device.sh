#!/bin/bash
# SPDX-License-Identifier: Apache-2.0

# sim-use E2E Test Runner for a physical iPhone or iPad
# Builds sim-use and the Playground, installs the Playground on the device,
# runs the device suite, then removes the Playground and restores the
# orientation, also after a failure.
#
# Usage:
#   scripts/test-runner-device.sh             # all automatic tests
#   scripts/test-runner-device.sh --manual    # also the tests that need a person
#                                             # (lock, turn by hand, unplug)
#   scripts/test-runner-device.sh --restart   # only the test that RESTARTS the
#                                             # iPad. It asks before the restart,
#                                             # and refuses an iPhone
#   scripts/test-runner-device.sh --filter NAME   # only the tests that match
#   scripts/test-runner-device.sh --taps 500  # only the long run of one helper
#                                             # (about 15 minutes)
#
# Environment:
#   DEVICE_UDID        The device. Needed only when more than one is connected.
#   DEVELOPMENT_TEAM   The team that signs the Playground. Default: the team of
#                      the only "Apple Development" certificate in the keychain.
#
# Without a connected device it does nothing and ends with success.

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'
print_info()    { echo -e "${BLUE}ℹ️  $1${NC}"; }
print_success() { echo -e "${GREEN}✅ $1${NC}"; }
print_warning() { echo -e "${YELLOW}⚠️  $1${NC}"; }
print_error()   { echo -e "${RED}❌ $1${NC}" >&2; }

# Not the identifier of the usual Playground: this script removes the app.
BUNDLE_ID="com.cameroncooke.SimUsePlayground.device-e2e"
SUITES="IOSDeviceInputE2ETests|IOSDeviceReadE2ETests|IOSDeviceTapE2ETests|IOSDeviceActionE2ETests|IOSDeviceScrollE2ETests|IOSDeviceTextE2ETests"
MANUAL=0
RESTART=0
FILTER=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help) sed -n '4,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        --manual) MANUAL=1; SUITES="$SUITES|IOSDeviceManualE2ETests"; shift ;;
        --restart) RESTART=1; MANUAL=1; FILTER="IOSDeviceManualE2ETests/restartedDevice"; shift ;;
        --taps)
            [[ "${2:-}" =~ ^[0-9]+$ && "$2" -ge 2 ]] || { print_error "--taps needs a number of at least 2."; exit 2; }
            export SIM_USE_E2E_DEVICE_TAPS="$2"; FILTER="IOSDeviceInputE2ETests/manyInputs"; shift 2 ;;
        --filter) FILTER="${2:?--filter needs a name}"; shift 2 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done

# Says no early. confirm_restart asks right before the test.
if [[ "$RESTART" == 1 ]] && ! { : < /dev/tty; } 2>/dev/null; then
    print_error "--restart needs a terminal, because a person must confirm the restart."
    exit 2
fi

if [[ ! -f Package.swift ]]; then
    print_error "Run this script from the sim-use project root."
    exit 2
fi

WORK="$(mktemp -d)"
INSTALLED=0
ORIENTATION=""
PROMPTER=""

cleanup() {
    local status=$?
    trap - EXIT
    if [[ -n "$PROMPTER" ]]; then kill "$PROMPTER" 2>/dev/null || true; fi
    if [[ "$INSTALLED" == 1 ]]; then
        if [[ -n "$ORIENTATION" ]]; then
            xcrun devicectl device orientation set "$ORIENTATION" --device "$DEVICE_UDID" --timeout 30 --quiet >/dev/null 2>&1 \
                || print_warning "Could not restore the orientation '$ORIENTATION'."
        fi
        if xcrun devicectl device uninstall app "$BUNDLE_ID" --device "$DEVICE_UDID" --timeout 60 --quiet >/dev/null 2>&1; then
            print_info "Removed the Playground from the device."
        else
            print_warning "Could not remove $BUNDLE_ID from the device. Remove it by hand."
        fi
    fi
    # The input helper stays for 10 minutes.
    if [[ -n "${SIM_USE_TEST_BINARY:-}" && -n "${DEVICE_UDID:-}" ]]; then
        "$SIM_USE_TEST_BINARY" daemon stop --device "$DEVICE_UDID" >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Reads one value from the JSON that devicectl wrote: query FILE EXPRESSION
query() { python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1]))["result"]; print(eval(sys.argv[2]))' "$1" "$2"; }

find_device() {
    xcrun devicectl list devices --timeout 20 --quiet --json-output "$WORK/devices.json" >/dev/null
    local connected
    # One line for each device: UDID and type.
    connected="$(python3 -I - "$WORK/devices.json" <<'PY'
import json, sys
for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware, connection = device["hardwareProperties"], device["connectionProperties"]
    if (hardware.get("reality") == "physical" and hardware.get("deviceType") in ("iPhone", "iPad")
            and connection.get("transportType") == "wired"):
        print(hardware["udid"], hardware["deviceType"])
PY
)"
    if [[ -n "${DEVICE_UDID:-}" ]]; then
        connected="$(grep "^$DEVICE_UDID " <<< "$connected" || true)"
        if [[ -z "$connected" ]]; then
            print_error "DEVICE_UDID $DEVICE_UDID is not connected by cable."
            exit 1
        fi
    elif [[ -z "$connected" ]]; then
        print_warning "Skipped: no iPhone or iPad is connected by cable."
        exit 0
    elif [[ "$(wc -l <<< "$connected")" -gt 1 ]]; then
        print_error "More than one device is connected. Set DEVICE_UDID to one of:"
        echo "$connected" >&2
        exit 1
    fi
    read -r DEVICE_UDID DEVICE_TYPE <<< "$connected"
    export DEVICE_UDID
    if [[ "$RESTART" == 1 && "$DEVICE_TYPE" != iPad ]]; then
        print_error "--restart is only for an iPad, not for this $DEVICE_TYPE."
        exit 1
    fi

    xcrun devicectl device info lockState --device "$DEVICE_UDID" --timeout 20 --quiet --json-output "$WORK/lock.json" >/dev/null
    if [[ "$(query "$WORK/lock.json" 'r["passcodeRequired"]')" == True ]]; then
        print_error "The device is locked. Unlock it, and run this script again."
        exit 1
    fi
    if [[ "$DEVICE_TYPE" == iPad ]]; then
        xcrun devicectl device info displays --device "$DEVICE_UDID" --timeout 20 --quiet --json-output "$WORK/displays.json" >/dev/null
        ORIENTATION="$(query "$WORK/displays.json" 'r["orientation"]["currentDeviceNonFlatOrientation"]')"
    fi
    print_success "Device: $DEVICE_TYPE $DEVICE_UDID"
}

find_team() {
    if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then return; fi
    local teams
    teams="$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
        | awk '/BEGIN CERT/{n++} {print > (dir "/cert" n ".pem")}' dir="$WORK"
        for file in "$WORK"/cert*.pem; do
            if [[ -f "$file" ]] && openssl x509 -in "$file" -noout -checkend 0 >/dev/null 2>&1; then
                openssl x509 -in "$file" -noout -subject -nameopt multiline \
                    | sed -n 's/^ *organizationalUnitName *= *//p'
            fi
        done | sort -u)"
    if [[ -z "$teams" || "$(wc -l <<< "$teams")" -gt 1 ]]; then
        print_error "Set DEVELOPMENT_TEAM to the identifier of the team that signs the Playground."
        print_info "A free account is sufficient. Open Xcode > Settings > Accounts to see your teams."
        exit 1
    fi
    DEVELOPMENT_TEAM="$teams"
}

build() {
    print_info "Building sim-use and the tests..."
    swift build --build-tests
    SIM_USE_TEST_BINARY="$(swift build --show-bin-path)/sim-use"
    export SIM_USE_TEST_BINARY

    print_info "Building the Playground..."
    (cd Playgrounds/iOS && xcodegen generate --quiet)
    local derived="$PWD/.build/playground-device"
    if ! xcodebuild build -quiet \
        -project Playgrounds/iOS/SimUsePlayground.xcodeproj -scheme SimUsePlayground \
        -destination "generic/platform=iOS" -derivedDataPath "$derived" \
        PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
        CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" CODE_SIGNING_ALLOWED=YES
    then
        print_error "Could not build or sign the Playground."
        print_info "If a provisioning profile is missing, open the project in Xcode once, select your team, and run it on the device."
        exit 1
    fi
    APP="$derived/Build/Products/Debug-iphoneos/SimUsePlayground.app"
}

# Its input service gets slower with each helper process, and loses taps after
# some hundreds of them. It starts again with the next input.
restart_input_service() {
    xcrun devicectl device info processes --device "$DEVICE_UDID" --timeout 20 --quiet --json-output "$WORK/processes.json" >/dev/null
    local pid
    for pid in $(query "$WORK/processes.json" '" ".join(str(p["processIdentifier"]) for p in r["runningProcesses"] if p.get("executable", "").endswith("/dtuhidd"))'); do
        xcrun devicectl device process signal --signal SIGKILL --pid "$pid" --device "$DEVICE_UDID" --timeout 20 --quiet >/dev/null 2>&1 \
            || print_warning "Could not restart the input service of the device."
    done
}

# Not in the test: SwiftPM runs it in the background, where it cannot read the
# terminal. No answer, end of input and another word are all a no.
confirm_restart() {
    local answer=""
    print_warning "The next test RESTARTS the iPad $DEVICE_UDID."
    read -r -p "Type restart to continue: " answer < /dev/tty || true
    if [[ "$answer" != restart ]]; then
        print_error "Not confirmed. The iPad was not restarted."
        exit 1
    fi
    export SIM_USE_E2E_DEVICE_RESTART="$DEVICE_UDID"
}

# Counts test functions, not their arguments. The last line of `swift test`
# counts a skipped test like one that passed.
summarize() {
    python3 -I - "$WORK/events.jsonl" <<'PY'
import json, sys
names, results, reasons = {}, {}, {}
for line in open(sys.argv[1]):
    record = json.loads(line)
    payload = record["payload"]
    if record["kind"] == "test" and payload["kind"] == "function":
        names[payload["id"]] = payload.get("displayName") or payload["name"]
    elif record["kind"] == "event" and payload["kind"] in ("testEnded", "testSkipped") and payload["testID"] in names:
        test, message = payload["testID"], payload["messages"][0]
        results[test] = {"pass": "passed", "skip": "skipped"}.get(message["symbol"], "failed")
        reasons[test] = message["text"]
lists = {result: [test for test in names if results.get(test, "failed") == result] for result in ("passed", "skipped", "failed")}
print("\nResult: " + ", ".join(f"{len(tests)} {result}" for result, tests in lists.items()) + f" (of {len(names)} tests)")
for result in ("skipped", "failed"):
    for test in lists[result]:
        print(f"  {result}: " + reasons.get(test, f'Test "{names[test]}" did not end.'))
PY
}

for tool in swift xcodebuild xcodegen python3; do
    command -v "$tool" >/dev/null || { print_error "$tool not found."; exit 1; }
done
find_device
find_team
build

restart_input_service

print_info "Installing the Playground..."
INSTALLED=1
xcrun devicectl device install app "$APP" --device "$DEVICE_UDID" --timeout 120 --quiet >/dev/null

unset SIM_USE_E2E_DEVICE_RESTART
if [[ "$RESTART" == 1 ]]; then confirm_restart; fi
export SIM_USE_E2E_DEVICE=1 SIM_USE_E2E_DEVICE_MANUAL="$MANUAL"
export SIM_USE_E2E_DEVICE_TYPE="$DEVICE_TYPE" SIM_USE_E2E_DEVICE_BUNDLE="$BUNDLE_ID"
# `swift test` holds back the output of the tests until its end when it does not
# write to a terminal. The prompts must appear at once, so they take another way.
export SIM_USE_E2E_DEVICE_PROMPTS="$WORK/prompts"
: > "$SIM_USE_E2E_DEVICE_PROMPTS"
tail -f "$SIM_USE_E2E_DEVICE_PROMPTS" >&2 &
PROMPTER=$!
STATUS=0
swift test --skip-build --no-parallel --filter "${FILTER:-$SUITES}" --event-stream-output-path "$WORK/events.jsonl" --event-stream-version 0 || STATUS=$?
summarize || print_warning "Could not count the results."
if [[ "$STATUS" == 0 ]]; then
    print_success "The device tests passed."
else
    print_error "The device tests failed."
    exit 1
fi
