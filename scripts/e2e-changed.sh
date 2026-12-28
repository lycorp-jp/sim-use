#!/bin/bash
# SPDX-License-Identifier: Apache-2.0

# Runs only the E2E suites that cover the files a branch changed.
#
# The full iOS run takes about half an hour, so a change to one verb should
# not pay for all of it. This script lists the files that differ from the
# base branch, maps each one to suites with the table in `plan_for_file`, and
# hands the result to scripts/test-runner.sh and scripts/test-runner-android.sh.
#
# The table errs towards running more: a source file it does not know selects
# the full run of both platforms. Keep it in step with new verbs and suites.
#
# Usage:
#   scripts/e2e-changed.sh              # plan and run
#   scripts/e2e-changed.sh --print      # only print the plan
#   scripts/e2e-changed.sh --base REF   # compare with REF (default: the first
#                                       # of upstream/main, origin/main, main)
#   scripts/e2e-changed.sh --print --files "A B"   # plan for the given paths

set -euo pipefail

BASE=""
PRINT_ONLY=false
FILES=""
FILES_GIVEN=false
while [[ $# -gt 0 ]]; do
    case $1 in
        --base) BASE="${2:?--base needs a ref}"; shift 2 ;;
        --print) PRINT_ONLY=true; shift ;;
        --files) FILES="${2:?--files needs a list of paths}"; FILES_GIVEN=true; shift 2 ;;
        -h|--help) sed -n '4,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

if [[ ! -f Package.swift ]]; then
    echo "Run this script from the sim-use project root." >&2
    exit 2
fi

if [[ "$FILES_GIVEN" == true ]]; then
    CHANGED="$(tr ' ' '\n' <<< "$FILES")"
    SOURCE="the given paths"
else
    if [[ -z "$BASE" ]]; then
        for candidate in upstream/main origin/main main; do
            if git rev-parse --verify --quiet "$candidate" >/dev/null; then
                BASE="$candidate"
                break
            fi
        done
    fi
    if [[ -z "$BASE" ]]; then
        echo "No base branch found; pass one with --base." >&2
        exit 2
    fi
    MERGE_BASE="$(git merge-base "$BASE" HEAD)"
    # Committed, staged, unstaged and untracked changes all count.
    CHANGED="$( { git diff --name-only "$MERGE_BASE"; git ls-files --others --exclude-standard; } | sort -u )"
    SOURCE="changed files compared with $BASE"
fi

# The smoke tier of scripts/test-runner.sh, and its Android counterpart.
IOS_SMOKE="DescribeUITests TapTests TypeTests GestureTests/scroll"
ANDROID_SMOKE="AndroidDescribeUITests AndroidTapTests AndroidTypeTests AndroidSwipeScrollTests"
# StreamVideoDebugTest launches record-video and checks cancellation.
IOS_VIDEO="RecordVideoTests RoutedVideoTests StreamVideoDebugTest StreamVideoTests"
ANDROID_VIDEO="AndroidRecordVideoTests AndroidStreamVideoTests"

IOS_SUITES=""
ANDROID_SUITES=""
IOS_FULL=false
ANDROID_FULL=false
BRIDGE_CHANGED=false
REASONS=""

add_ios() { IOS_SUITES="$IOS_SUITES $*"; }
add_android() { ANDROID_SUITES="$ANDROID_SUITES $*"; }
note() { REASONS="$REASONS  $1 -> $2"$'\n'; }

# True when Tests/<name>.swift is an E2E suite of the given kind.
is_suite() {
    [[ -f "Tests/$1.swift" ]] && grep -q "enabled(if: $2)" "Tests/$1.swift"
}

# Suites for one iOS simulator verb, named as in IOSSim<Verb>Command.swift.
ios_verb() {
    local verb="$1" extra=""
    case "$verb" in
        DescribeUI) extra="DeepReadTests SideBarOutlineTests" ;;
        MultiTouch) extra="TouchTests UICoordinateDefaultTests" ;;
        Rotate) extra="OrientationTests UICoordinateDefaultTests" ;;
        Scroll) add_ios GestureTests/scroll; return 0 ;;
        Tap|Swipe|Touch|Gesture) extra="UICoordinateDefaultTests" ;;
        LongPress) extra="TouchTests" ;;
        RecordVideo|StreamVideo) extra="$IOS_VIDEO" ;;
    esac
    if is_suite "${verb}Tests" isE2EEnabled; then
        # Batch steps run the same verb code.
        add_ios "${verb}Tests" BatchTests $extra
    elif [[ -n "$extra" ]]; then
        add_ios BatchTests $extra
    else
        return 1
    fi
}

# Suites for one Android verb, named as in Android<Verb>Command.swift.
android_verb() {
    local verb="$1"
    case "$verb" in
        Swipe|Scroll|ScrollUntil) add_android AndroidSwipeScrollTests ;;
        # The pinch presets are covered by the multi-touch suite.
        Gesture) add_android AndroidSwipeScrollTests AndroidMultiTouchTests ;;
        # The Android paste command is exercised by the type suite.
        Paste) add_android AndroidTypeTests ;;
        LongPress|Touch) add_android AndroidTapTests ;;
        *)
            if is_suite "Android${verb}Tests" isAndroidE2EEnabled; then
                add_android "Android${verb}Tests"
            else
                return 1
            fi
            ;;
    esac
}

plan_for_file() {
    local file="$1" name verb
    name="$(basename "$file" .swift)"
    case "$file" in
        # No device behavior: documentation, agent material, CI, the viewer, and
        # the Makefile, which only wraps the scripts.
        *.md|docs/*|skills/*|.agents/*|.claude/*|.github/*|.githooks/*|Tools/*|Plugins/*|e2e/*|LICENSE|NOTICE|THIRD_PARTY_LICENSES|.gitignore|Makefile|scripts/e2e-changed.sh)
            note "$file" "no E2E" ;;

        # These need a physical device, which this script does not look for.
        Sources/iOSDeviceBackend/*|Sources/DeviceInput/*|Sources/DeviceInputProtocol/*|patches/idb/device-hid.patch|scripts/test-runner-device.sh|Tests/IOSDeviceTestSupport.swift|Tests/IOSDeviceInputE2ETests.swift|Tests/IOSDeviceTextE2ETests.swift|Sources/SimUse/Commands/DeviceText*.swift|Playgrounds/iOS/SimUsePlayground/Views/DeviceTextView.swift)
            note "$file" "run \`make e2e-device\` with an iPhone or iPad" ;;

        # The Linux build and the viewer have no E2E suites here.
        Sources/SimUseLinux/*|Sources/SimUse/Viewer/*)
            note "$file" "no E2E suite covers it" ;;

        Sources/SimUse/Commands/Key.swift|Sources/SimUseCore/Options/HIDKeyOptions.swift)
            add_android AndroidKeyTests; add_ios KeyTests KeyComboTests KeySequenceTests BatchTests; note "$file" "keyboard suites" ;;
        Sources/iOSSimBackend/HID/SimulatorKeyboard.swift)
            add_ios KeyTests KeyComboTests KeySequenceTests BatchTests; note "$file" "iOS: keyboard" ;;
        Sources/AndroidBackend/Adb/AndroidKeyboard.swift)
            add_android AndroidKeyTests; note "$file" "Android: keyboard" ;;
        Sources/iOSSimBackend/Verbs/IOSSim*Command.swift)
            verb="${name#IOSSim}"; verb="${verb%Command}"
            if [[ -n "$verb" ]] && ios_verb "$verb"; then
                note "$file" "iOS: $verb"
            else
                IOS_FULL=true; note "$file" "iOS: full"
            fi ;;
        Sources/iOSSimBackend/Batch/*)
            add_ios BatchTests; note "$file" "iOS: batch" ;;
        # Shared with the physical device backend, not used by Android.
        Sources/SimUseCore/IOSOutline/AccessibilityElement.swift)
            IOS_FULL=true; note "$file" "iOS: full" ;;
        Sources/SimUseCore/IOSOutline/*)
            add_ios SideBarOutlineTests $IOS_SMOKE; note "$file" "iOS: outline + smoke" ;;
        Sources/iOSSimBackend/A11y/PasteEditMenu.swift|Sources/iOSSimBackend/Sim/Paste*|Sources/iOSSimBackend/Sim/SimulatorPasteboard.swift)
            add_ios PasteTests BatchTests; note "$file" "iOS: paste" ;;
        # The rest of the simulator backend (HID, accessibility, simulator
        # control) sits under every verb.
        Sources/iOSSimBackend/*)
            IOS_FULL=true; note "$file" "iOS: full" ;;

        Sources/AndroidBackend/Verbs/Android*Command.swift)
            verb="${name#Android}"; verb="${verb%Command}"
            if [[ -n "$verb" ]] && android_verb "$verb"; then
                note "$file" "Android: $verb"
            else
                ANDROID_FULL=true; note "$file" "Android: full"
            fi ;;
        # The Android runner builds the CLI and the playground but not the
        # bridge APK that the CLI bundles, so these need the APK rebuilt.
        bridge/*|scripts/build-bridge.sh)
            ANDROID_FULL=true; BRIDGE_CHANGED=true; note "$file" "Android: full, after a bridge rebuild" ;;
        Sources/AndroidBackend/*|Playgrounds/Android/*|scripts/build-playground-android.sh|scripts/test-runner-android.sh|scripts/check-protocol-parity.sh|Tests/AndroidTestSupport.swift)
            ANDROID_FULL=true; note "$file" "Android: full" ;;

        Sources/SimUseVideo/*)
            add_ios $IOS_VIDEO; add_android $ANDROID_VIDEO; note "$file" "video suites" ;;

        # Top-level commands route to both platforms.
        Sources/SimUse/Commands/*.swift)
            local matched=false
            if ios_verb "$name"; then matched=true; fi
            if android_verb "$name"; then matched=true; fi
            if [[ "$matched" == true ]]; then
                note "$file" "command: $name"
            else
                add_ios $IOS_SMOKE; add_android $ANDROID_SMOKE; note "$file" "smoke"
            fi ;;
        Sources/SimUseCore/ScrollEngine.swift|Sources/SimUseCore/ScrollRegion.swift|Sources/SimUseCore/Options/ScrollOptions.swift)
            add_ios GestureTests/scroll; add_android AndroidSwipeScrollTests; note "$file" "scroll suites" ;;
        # The wait loop and its flags are shared by both platforms.
        Sources/SimUseCore/WaitEngine.swift|Sources/SimUseCore/Options/WaitOptions.swift)
            add_ios WaitTests; add_android AndroidWaitTests; note "$file" "wait suites" ;;
        Sources/SimUseCore/DeepRead.swift|Sources/SimUseCore/Options/DeepReadOptions.swift)
            add_ios DeepReadTests; note "$file" "iOS: deep read" ;;
        # Shared options, output and daemon code.
        Sources/SimUseCore/*|Sources/SimUse/*)
            add_ios $IOS_SMOKE; add_android $ANDROID_SMOKE; note "$file" "smoke" ;;

        # Screens that only the runner in e2e/baseline opens.
        Playgrounds/iOS/SimUsePlayground/Baseline/*)
            note "$file" "no E2E; run e2e/baseline" ;;
        Playgrounds/iOS/*|scripts/test-runner.sh|scripts/e2e-duo.sh|scripts/e2e-matrix.sh)
            IOS_FULL=true; note "$file" "iOS: full" ;;
        # The Android support code resolves the binary through this helper.
        Tests/TestUtilities.swift)
            IOS_FULL=true; add_android $ANDROID_SMOKE; note "$file" "iOS: full, Android: smoke" ;;

        Tests/*.swift)
            if is_suite "$name" isE2EEnabled; then
                add_ios "$name"; note "$file" "iOS: its own suite"
            elif is_suite "$name" isAndroidE2EEnabled; then
                add_android "$name"; note "$file" "Android: its own suite"
            else
                note "$file" "unit test, covered by make test"
            fi ;;
        Tests/*)
            note "$file" "test fixture, covered by make test" ;;

        # Build inputs and anything this table does not know.
        *)
            IOS_FULL=true; ANDROID_FULL=true; note "$file" "not in the table: full" ;;
    esac
}

while IFS= read -r file; do
    [[ -n "$file" ]] && plan_for_file "$file"
done <<< "$CHANGED"

unique() { tr ' ' '\n' <<< "$1" | { grep -v '^$' || true; } | sort -u | tr '\n' ' ' | sed 's/ $//'; }
IOS_SUITES="$(unique "$IOS_SUITES")"
ANDROID_SUITES="$(unique "$ANDROID_SUITES")"

echo "Plan for $SOURCE:"
if [[ -n "$REASONS" ]]; then printf '%s' "$REASONS"; else echo "  (none)"; fi
echo ""
if [[ "$IOS_FULL" == true ]]; then
    echo "iOS:     full run"
elif [[ -n "$IOS_SUITES" ]]; then
    echo "iOS:     $IOS_SUITES"
else
    echo "iOS:     nothing to run"
fi
if [[ "$ANDROID_FULL" == true ]]; then
    echo "Android: full run"
elif [[ -n "$ANDROID_SUITES" ]]; then
    echo "Android: $ANDROID_SUITES"
else
    echo "Android: nothing to run"
fi

if [[ "$BRIDGE_CHANGED" == true ]]; then
    echo "         (after scripts/build-bridge.sh, because the bridge changed)"
fi

if [[ "$PRINT_ONLY" == true ]]; then
    exit 0
fi

failed=0
if [[ "$IOS_FULL" == true ]]; then
    ./scripts/test-runner.sh || failed=1
elif [[ -n "$IOS_SUITES" ]]; then
    # shellcheck disable=SC2086
    ./scripts/test-runner.sh $IOS_SUITES || failed=1
fi

if [[ "$BRIDGE_CHANGED" == true ]]; then
    ./scripts/build-bridge.sh
fi

if [[ "$ANDROID_FULL" == true ]]; then
    ./scripts/test-runner-android.sh || failed=1
elif [[ -n "$ANDROID_SUITES" ]]; then
    # The Android runner takes one suite at a time: build and install once,
    # then run each selected suite.
    if ./scripts/test-runner-android.sh --build-only; then
        for suite in $ANDROID_SUITES; do
            ./scripts/test-runner-android.sh --tests-only "$suite" || failed=1
        done
    else
        failed=1
    fi
fi

exit $failed
