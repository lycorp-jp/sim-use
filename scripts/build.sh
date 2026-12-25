#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Builds the required IDB Frameworks for the sim-use project.

set -e
set -o pipefail

# Environment and Configuration
IDB_CHECKOUT_DIR="${IDB_CHECKOUT_DIR:-./idb_checkout}"
IDB_GIT_REF="${IDB_GIT_REF:-1f6943f8a2cc1ce449f031241818032adaea2079}"
IDB_PATCHES_DIR="${IDB_PATCHES_DIR:-./patches/idb}"
BUILD_OUTPUT_DIR="${BUILD_OUTPUT_DIR:-./build_products}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-./build_derived_data}"
BUILD_XCFRAMEWORK_DIR="${BUILD_XCFRAMEWORK_DIR:-${BUILD_OUTPUT_DIR}/XCFrameworks}"
FBSIMCONTROL_PROJECT="${IDB_CHECKOUT_DIR}/FBSimulatorControl.xcodeproj"
TEMP_DIR="${TEMP_DIR:-$(mktemp -d)}"

FRAMEWORK_SDK="macosx"
FRAMEWORK_CONFIGURATION="Release"

# Codesigning configuration. Defaults to ad-hoc signing ("-"), which works on
# any machine without a provisioned certificate — correct for local dev builds
# and CI. For a distributable, notarizable build, export your own Developer ID:
#   export SIM_USE_CODESIGN_IDENTITY="Developer ID Application: <Name> (<TeamID>)"
DEFAULT_CODESIGN_IDENTITY="-"
CODESIGN_IDENTITY="${SIM_USE_CODESIGN_IDENTITY:-$DEFAULT_CODESIGN_IDENTITY}"


# --- Helper Functions ---

# Temporarily disable xcpretty to see actual errors in CI
# if hash xcpretty 2>/dev/null; then
#   HAS_XCPRETTY=true
# fi

# Function to print a section header with emoji
function print_section() {
  local emoji="$1"
  local title="$2"
  echo ""
  echo ""
  echo "${emoji} ${title}"
  echo "$(printf '·%.0s' {1..60})"
}

# Function to print a subsection header
function print_subsection() {
  local emoji="$1"
  local title="$2"
  echo ""
  echo "${emoji} ${title}"
}

# Function to print success message
function print_success() {
  local message="$1"
  echo "✅ ${message}"
}

# Function to print info message
function print_info() {
  local message="$1"
  echo "ℹ️  ${message}"
}

# Function to print warning message
function print_warning() {
  local message="$1"
  echo "⚠️  ${message}"
}

function codesign_with_retry() {
  local max_attempts=5
  local delay=10
  local attempt=1
  while [ $attempt -le $max_attempts ]; do
    if codesign "$@" 2>&1; then
      return 0
    fi
    local exit_code=$?
    if [ $attempt -lt $max_attempts ]; then
      print_warning "codesign failed (attempt $attempt/$max_attempts), retrying in ${delay}s..."
      sleep $delay
      delay=$((delay * 2))
    fi
    attempt=$((attempt + 1))
  done
  echo "❌ Error: codesign failed after $max_attempts attempts"
  return 1
}

function verify_macho_has_arch() {
  local binary_path="$1"
  local expected_arch="$2"

  if [[ ! -f "$binary_path" ]]; then
    echo "❌ Error: Binary not found for architecture verification: $binary_path"
    exit 1
  fi

  if ! lipo "$binary_path" -verify_arch "$expected_arch"; then
    echo "❌ Error: Missing architecture '${expected_arch}' in $binary_path"
    exit 1
  fi
}

# Function to invoke xcodebuild, optionally with xcpretty
function invoke_xcodebuild() {
  local arguments=("$@")
  print_info "Executing: xcodebuild ${arguments[*]}"

  local exit_code
  if [[ -n $HAS_XCPRETTY ]]; then
    NSUnbufferedIO=YES xcodebuild "${arguments[@]}" | xcpretty -c
    exit_code=${PIPESTATUS[0]}
  else
    xcodebuild "${arguments[@]}" 2>&1
    exit_code=$?
  fi

  return $exit_code
}

function swift_build_bin_path() {
  local build_config="$1"
  local target_arch="$2"
  swift build --configuration "$build_config" --arch "$target_arch" --show-bin-path
}

function copy_resource_bundle() {
  local output_base_dir="$1"
  local bundle_name="$2"
  local optional_flag="${3:-required}"
  local bundle_dest="${output_base_dir}/${bundle_name}"
  local bundle_source=""
  local candidate_dir=""

  for candidate_dir in \
    "$(swift_build_bin_path "release" "arm64")" \
    "$(swift_build_bin_path "release" "x86_64")"
  do
    if [[ -d "${candidate_dir}/${bundle_name}" ]]; then
      bundle_source="${candidate_dir}/${bundle_name}"
      break
    fi
  done

  if [[ -z "$bundle_source" ]]; then
    if [[ "$optional_flag" == "optional" ]]; then
      echo "⚠️  Optional resource bundle '${bundle_name}' not found in Swift build outputs; skipping" >&2
      return 0
    fi
    echo "❌ Error: resource bundle '${bundle_name}' not found in Swift build outputs"
    exit 1
  fi

  rm -rf "$bundle_dest"
  cp -R "$bundle_source" "$bundle_dest"
  print_success "resource bundle ${bundle_name} installed to ${bundle_dest}"
}

# Stage every SwiftPM-emitted resource bundle the build needs.
# `SimUse_SimUse.bundle` carries the iOS / shared assets and has always
# shipped. `SimUse_AndroidBackend.bundle` carries the bundled device-bridge
# APK so `sim-use android init` can push it to the device — without this
# stage step the built sim-use silently lacks Android support.
function copy_all_resource_bundles() {
  local output_base_dir="$1"
  copy_resource_bundle "$output_base_dir" "SimUse_SimUse.bundle"
  copy_resource_bundle "$output_base_dir" "SimUse_AndroidBackend.bundle"
}

function clone_idb_repo() {
  if [ ! -d $IDB_CHECKOUT_DIR ]; then
    print_info "Creating $IDB_DIRECTORY directory and cloning idb repository..."
    git clone https://github.com/facebook/idb.git $IDB_CHECKOUT_DIR
    (cd $IDB_CHECKOUT_DIR && git checkout "$IDB_GIT_REF")
    print_success "idb repository cloned at $IDB_GIT_REF."
    apply_idb_patches
  else
    print_info "Updating idb repository to $IDB_GIT_REF..."
    (cd $IDB_CHECKOUT_DIR && git fetch --all --tags --prune && git reset --hard "$IDB_GIT_REF")
    print_success "idb repository updated to $IDB_GIT_REF."
    apply_idb_patches
  fi
  generate_idb_project
  # Record inputs at setup. A split build must not relabel an old checkout
  # with the current patch list when it skips this step.
  idb_build_identity > "$FBSIMCONTROL_PROJECT/idb-build.txt"
}

# idb no longer checks in FBSimulatorControl.xcodeproj — it is generated
# from project.yml with XcodeGen.
function generate_idb_project() {
  if ! command -v xcodegen &> /dev/null; then
    echo "❌ Error: XcodeGen not found — the idb checkout generates its Xcode project from project.yml."
    echo "   Install with: brew install xcodegen"
    exit 1
  fi

  print_info "Generating FBSimulatorControl.xcodeproj with XcodeGen..."
  (cd "$IDB_CHECKOUT_DIR" && xcodegen generate)
  if [ ! -f "${FBSIMCONTROL_PROJECT}/project.pbxproj" ]; then
    echo "❌ Error: XcodeGen did not produce ${FBSIMCONTROL_PROJECT}"
    exit 1
  fi
  print_success "FBSimulatorControl.xcodeproj generated."
}

function apply_idb_patches() {
  if [ ! -d "$IDB_PATCHES_DIR" ]; then
    return
  fi

  shopt -s nullglob
  local patches=("$IDB_PATCHES_DIR"/*.patch)
  if [ ${#patches[@]} -eq 0 ]; then
    shopt -u nullglob
    return
  fi

  print_info "Applying local patches to idb repository..."
  # Ensure we start from a clean working tree so patches apply consistently.
  (cd "$IDB_CHECKOUT_DIR" && git checkout -- . >/dev/null 2>&1 && git clean -fd >/dev/null 2>&1) || true

  local patch_file
  for patch_file in "${patches[@]}"; do
    local patch_abs
    patch_abs="$(cd "$(dirname "$patch_file")" && pwd)/$(basename "$patch_file")"
    print_info "  → $(basename "$patch_file")"
    # First verify patch applies cleanly with git apply --check
    if ! (cd "$IDB_CHECKOUT_DIR" && git apply --check "$patch_abs" 2>/dev/null); then
      echo "❌ Error: Patch $(basename "$patch_file") does not apply cleanly."
      echo "   The upstream IDB source may have changed. Please update the patch."
      exit 1
    fi
    # Apply the patch
    if ! (cd "$IDB_CHECKOUT_DIR" && git apply "$patch_abs"); then
      echo "❌ Error: Failed to apply patch $(basename "$patch_file")"
      exit 1
    fi
  done
  shopt -u nullglob
}

# Function to build a single framework
# $1: Scheme name
# $2: Project file path
# $3: Base output directory (for .framework and .xcframework)
function framework_build() {
  local scheme_name="$1"
  local project_file="$2"
  local output_base_dir="$3"

  print_subsection "🔨" "Building framework: ${scheme_name}"
  print_info "Project: ${project_file}"

  # No BUILD_LIBRARY_FOR_DISTRIBUTION: upstream's Swift 6 code rejects the
  # non-frozen-enum exhaustiveness rules that library evolution imposes, and
  # the frameworks are static archives consumed from source in this repo —
  # binary .swiftmodule files are toolchain-locked instead, so re-run
  # `build.sh dev` after switching Xcode versions.
  invoke_xcodebuild \
    -project "${project_file}" \
    -scheme "${scheme_name}" \
    -sdk "${FRAMEWORK_SDK}" \
    -destination "generic/platform=macOS" \
    -configuration "${FRAMEWORK_CONFIGURATION}" \
    -derivedDataPath "${DERIVED_DATA_PATH}" \
    build \
    SKIP_INSTALL=NO \
    ONLY_ACTIVE_ARCH=NO \
    ARCHS="arm64 x86_64" \
    GCC_TREAT_WARNINGS_AS_ERRORS=NO \
    SWIFT_TREAT_WARNINGS_AS_ERRORS=NO
  local build_exit_code=$?

  if [ $build_exit_code -eq 0 ]; then
    print_success "Framework ${scheme_name} built successfully!"
  else
    echo "❌ Error: Framework ${scheme_name} build failed with exit code ${build_exit_code}"
    exit $build_exit_code
  fi
}

# Function to install a single framework to Frameworks/
# $1: Scheme name (used to find the .framework in derived data)
# $2: Base output directory
function install_framework() {
  local scheme_name="$1"
  local output_base_dir="$2"
  local built_framework_path="${DERIVED_DATA_PATH}/Build/Products/${FRAMEWORK_CONFIGURATION}/${scheme_name}.framework"
  local final_framework_install_dir="${output_base_dir}/Frameworks"

  print_info "Installing framework ${scheme_name}.framework to ${final_framework_install_dir}..."
  if [[ ! -d "${built_framework_path}" ]]; then
    echo "❌ Error: Built framework not found at ${built_framework_path} for installation."
    exit 1
  fi

  mkdir -p "${final_framework_install_dir}"
  print_info "Copying ${built_framework_path} to ${final_framework_install_dir}/"
  cp -R "${built_framework_path}" "${final_framework_install_dir}/"
  print_success "Framework ${scheme_name}.framework installed to ${final_framework_install_dir}/"
}

# The FB* frameworks are static archives whose Swift modules import the
# reverse-engineered private-framework Clang modules (CoreSimulator,
# SimulatorKit, ...), and whose CoreSimulator / AccessibilityPlatformTranslation
# class references must be weak-linked at the *final* executable link. Stage
# the idb PrivateHeaders module directories (module maps + headers + .tbd
# stubs) next to the XCFrameworks so Package.swift can reference them.
# Package.swift reads the same rows. Preserve their order: CompanionUtilities
# must generate its Swift header before FBSimulatorControl builds.
IDB_INPUTS="$(dirname "$0")/../patches/idb/inputs.txt"
FRAMEWORKS=()
PRIVATE_HEADER_MODULES=()
WEAK_LIBRARIES=()
while read -r policy name extra || [[ -n "$policy" ]]; do
  if [[ ! "$name" =~ ^[A-Za-z0-9_]+$ || -n "$extra" ]]; then
    echo "Invalid idb input: $policy $name $extra" >&2
    exit 1
  fi
  case "$policy" in
    framework|force-load) FRAMEWORKS+=("$name") ;;
    headers) PRIVATE_HEADER_MODULES+=("$name") ;;
    weak-link) PRIVATE_HEADER_MODULES+=("$name"); WEAK_LIBRARIES+=("$name") ;;
    *) echo "Unknown idb linkage policy: $policy" >&2; exit 1 ;;
  esac
done < "$IDB_INPUTS"

function install_private_headers() {
  local output_base_dir="$1"
  local source_dir="${IDB_CHECKOUT_DIR}/PrivateHeaders"
  local dest_dir="${output_base_dir}/PrivateHeaders"

  print_subsection "📑" "Staging idb PrivateHeaders modules"
  rm -rf "${dest_dir}"
  mkdir -p "${dest_dir}"

  local module
  for module in "${PRIVATE_HEADER_MODULES[@]}"; do
    if [[ ! -f "${source_dir}/${module}/module.modulemap" ]]; then
      echo "❌ Error: PrivateHeaders module '${module}' not found in ${source_dir}"
      exit 1
    fi
    cp -R "${source_dir}/${module}" "${dest_dir}/"
  done
  print_success "PrivateHeaders modules staged to ${dest_dir}"
}

# Function to create a single XCFramework
# $1: Scheme name
# $2: Base output directory (where XCFrameworks/ subdirectory will be created)
function create_xcframework() {
  local scheme_name="$1"
  local output_base_dir="$2"
  local framework_path="${output_base_dir}/Frameworks/${scheme_name}.framework"
  local final_xcframework_output_dir="${output_base_dir}/XCFrameworks"
  local xcframework_path="${final_xcframework_output_dir}/${scheme_name}.xcframework"

  print_subsection "📦" "Creating XCFramework for ${scheme_name}"
  if [[ ! -d "${framework_path}" ]]; then
    echo "❌ Error: Framework not found at ${framework_path} for XCFramework creation."
    exit 1
  fi

  mkdir -p "${final_xcframework_output_dir}"
  rm -rf "${xcframework_path}"

  print_info "Packaging ${framework_path} into ${xcframework_path}"
  # -allow-internal-distribution: the static frameworks are built without
  # library evolution (no .swiftinterface), which is fine for same-repo,
  # same-toolchain consumption via SwiftPM binary targets.
  invoke_xcodebuild \
    -create-xcframework \
    -allow-internal-distribution \
    -framework "${framework_path}" \
    -output "${xcframework_path}"
  local xcframework_exit_code=$?

  if [ $xcframework_exit_code -eq 0 ]; then
    print_success "XCFramework ${scheme_name}.xcframework created at ${xcframework_path}"
  else
    echo "❌ Error: XCFramework creation for ${scheme_name} failed with exit code ${xcframework_exit_code}"
    exit $xcframework_exit_code
  fi
}

function remove_rpaths_matching() {
  local target="$1"
  local pattern="$2"
  if [[ ! -f "$target" ]]; then
    return
  fi

  local rpaths
  rpaths=$(otool -l "$target" 2>/dev/null | awk 'BEGIN{r=0} /LC_RPATH/{r=1} r==1 && /path/{print $2; r=0}' | grep "$pattern" | sort -u || true)
  if [[ -n "$rpaths" ]]; then
    while IFS= read -r path; do
      install_name_tool -delete_rpath "$path" "$target" || true
    done <<< "$rpaths"
  fi
}

function remove_xcode_rpaths() {
  remove_rpaths_matching "$1" "/Applications/Xcode"
}

# Function to build the sim-use executable using Swift Package Manager
# $1: Base output directory
function build_sim_use_executable() {
  local output_base_dir="$1"
  local build_config="release"
  local executable_dest="${output_base_dir}/sim-use"
  local arm64_executable="${output_base_dir}/sim-use-arm64"
  local x64_executable="${output_base_dir}/sim-use-x86_64"
  local arm64_bin_path
  local x64_bin_path

  print_subsection "⚡" "Building sim-use executable"
  print_info "Using Swift Package Manager to build sim-use..."

  # Clean any existing build products to ensure fresh build
  print_info "Cleaning previous build products..."
  swift package clean

  print_info "Building arm64 executable..."
  swift build --configuration "${build_config}" --arch arm64
  arm64_bin_path="$(swift_build_bin_path "$build_config" "arm64")/sim-use"
  if [[ ! -f "${arm64_bin_path}" ]]; then
    echo "❌ Error: arm64 sim-use executable not found at ${arm64_bin_path}"
    exit 1
  fi
  cp "${arm64_bin_path}" "${arm64_executable}"

  print_info "Building x86_64 executable..."
  swift build --configuration "${build_config}" --arch x86_64
  x64_bin_path="$(swift_build_bin_path "$build_config" "x86_64")/sim-use"
  if [[ ! -f "${x64_bin_path}" ]]; then
    echo "❌ Error: x86_64 sim-use executable not found at ${x64_bin_path}"
    exit 1
  fi
  cp "${x64_bin_path}" "${x64_executable}"

  print_info "Creating universal executable with lipo..."
  lipo -create -output "${executable_dest}" "${arm64_executable}" "${x64_executable}"
  rm -f "${arm64_executable}" "${x64_executable}"

  copy_all_resource_bundles "${output_base_dir}"

  verify_macho_has_arch "${executable_dest}" "arm64"
  verify_macho_has_arch "${executable_dest}" "x86_64"
  print_success "sim-use executable installed to ${executable_dest}"

  # The FB* frameworks are linked statically, so the binary carries no
  # @rpath framework loads. The remaining rpath work is Homebrew hygiene:
  # keg_relocate.rb ad-hoc resigns the binary (destroying the Developer ID
  # + notary signature) the moment it finds two rpaths resolving to the
  # same path, and `@loader_path` == `@executable_path` for a main binary.
  # Keep the minimal set SwiftPM needs (`/usr/lib/swift` fallback +
  # `@loader_path`), drop the duplicate, and strip any Xcode toolchain
  # rpaths that would also trigger relocation.
  print_info "Sanitizing executable rpaths..."

  install_name_tool -delete_rpath "@executable_path" "${executable_dest}" 2>/dev/null || true
  remove_xcode_rpaths "${executable_dest}"

  print_info "Verifying rpath configuration..."
  local rpath_output=$(otool -l "${executable_dest}" | grep -A2 LC_RPATH | grep path | awk '{print $2}')
  if [[ -n "$rpath_output" ]]; then
    print_success "Executable rpath configuration verified:"
    echo "$rpath_output" | while read -r path; do
      print_info "  → ${path}"
    done
  else
    print_info "No rpath entries in executable (fine for a static link)"
  fi
}

function require_input() {
  if [[ ! -s "$1" ]]; then
    echo "❌ Missing idb input: $1. Run scripts/build.sh dev with the selected Xcode." >&2
    exit 1
  fi
}

# The linker can warn about a newer deployment target and still produce a
# macOS 14 executable. Inspect every object, including the non-host slice.
function verify_idb_deployment_target() {
  local archive="$1" arch="$2"
  if ! otool -arch "$arch" -l "$archive" | awk '
    $1 == "minos" || ($1 == "version" && legacy) {
      seen = 1
      split($2, v, ".")
      if (v[1] > 14 || (v[1] == 14 && (v[2] > 0 || v[3] > 0))) invalid = 1
    }
    $1 == "cmd" { legacy = ($2 == "LC_VERSION_MIN_MACOSX") }
    END { exit !seen || invalid }
  '; then
    echo "❌ Expected a macOS 14.0 or earlier deployment target in $archive ($arch)" >&2
    exit 1
  fi
}

function verify_xcframework_inputs() {
  local base="$1" name framework arch
  local xc="$base/XCFrameworks"
  print_subsection "🧪" "Validating XCFramework inputs"
  for name in "${FRAMEWORKS[@]}"; do
    framework="$xc/$name.xcframework/macos-arm64_x86_64/$name.framework"
    require_input "$xc/$name.xcframework/Info.plist"
    require_input "$framework/Modules/module.modulemap"
    require_input "$framework/Headers/$name-Swift.h"
    for arch in arm64 x86_64; do
      verify_macho_has_arch "$framework/$name" "$arch"
      verify_idb_deployment_target "$framework/$name" "$arch"
      require_input "$framework/Modules/$name.swiftmodule/$arch-apple-macos.swiftmodule"
    done
  done
  for name in "${PRIVATE_HEADER_MODULES[@]}"; do
    require_input "$base/PrivateHeaders/$name/module.modulemap"
  done
  for name in "${WEAK_LIBRARIES[@]}"; do
    require_input "$base/PrivateHeaders/$name/$name.tbd"
  done
  verify_idb_identity "$xc/idb-build.txt"
  print_success "Verified idb modules and both architecture slices (arm64, x86_64)"
}

function verify_idb_identity() {
  local stamp="$1"
  require_input "$stamp"
  if ! idb_build_identity | cmp -s - "$stamp"; then
    echo "❌ Cached idb inputs do not match the selected Xcode, revision or patches. Run scripts/build.sh dev." >&2
    exit 1
  fi
}

# Include only content, not absolute paths: the cache can move between worktrees.
function idb_build_identity() {
  local patch
  xcodebuild -version || return 1
  echo "$IDB_GIT_REF"
  {
    cat "$IDB_INPUTS" || return 1
    for patch in "$IDB_PATCHES_DIR"/*.patch; do
      [[ -f "$patch" ]] || continue
      cat "$patch" || return 1
    done
  } | shasum -a 256
}

function verify_release_architectures() {
  local base="$1" name arch
  for arch in arm64 x86_64; do
    verify_macho_has_arch "$base/sim-use" "$arch"
    for name in "${FRAMEWORKS[@]}"; do
      verify_macho_has_arch "$base/Frameworks/$name.framework/$name" "$arch"
    done
  done
  print_success "Release artifacts include arm64 and x86_64 slices"
}

# Function to sign the sim-use executable with Developer ID
# $1: Base output directory
function sign_sim_use_executable() {
  local output_base_dir="$1"
  local executable_path="${output_base_dir}/sim-use"

  if [ -f "$executable_path" ]; then
    print_info "Signing sim-use executable: ${executable_path}"

    # Sign with Developer ID and runtime hardening
    codesign_with_retry --force \
      --sign "${CODESIGN_IDENTITY}" \
      --options runtime \
      --entitlements scripts/entitlements.plist \
      --timestamp \
      "$executable_path"

    if [ $? -eq 0 ]; then
      print_success "sim-use executable signed successfully"

      # Verify the signature with strictest verification
      print_info "Performing strict verification for sim-use executable..."
      codesign -vvv "$executable_path"

      if [ $? -eq 0 ]; then
        print_success "sim-use executable signature verification passed"

        # Display signature details
        print_info "sim-use executable signature details:"
        codesign -dv "$executable_path" 2>&1 | grep -E "(Identifier|TeamIdentifier|Authority)" || true
      else
        echo "❌ Error: sim-use executable signature verification failed"
        exit 1
      fi
    else
      echo "❌ Error: Failed to sign sim-use executable"
      exit 1
    fi
  else
    print_warning "sim-use executable not found: $executable_path"
  fi
}

# Function to print usage information
function print_usage() {
cat <<EOF
./build.sh usage:
  ./build.sh [<command>] [<options>]*

Commands:
  help
    Print this usage information.

  setup
    Clone the IDB repository and set up directories.

  clean
    Clean previous build products and derived data.

  frameworks
    Build the frameworks listed in patches/idb/inputs.txt.

  install
    Install built frameworks and the idb PrivateHeaders modules to build_products/.

  xcframeworks
    Create XCFrameworks from the built frameworks.

  executable
    Build the sim-use executable using Swift Package Manager.

  sign-executable
    Code sign the sim-use executable with Developer ID.

  verify-xcframeworks
    Verify the Xcode build, idb inputs, modules and both architecture slices.

  verify-arches
    Verify executable and frameworks include arm64 and x86_64 slices.

  build (default)
    Run all build steps from setup through the signed executable.

Environment Variables:
  IDB_CHECKOUT_DIR       Directory for IDB repository (default: ./idb_checkout)
  BUILD_OUTPUT_DIR       Directory for build outputs (default: ./build_products)
                          SwiftPM always reads ./build_products. For a full build,
                          both paths must refer to the same inputs.
  DERIVED_DATA_PATH      Directory for derived data (default: ./build_derived_data)
  TEMP_DIR               Temporary directory (default: system temp)

Examples:
  ./build.sh                    # Build everything (default)
  ./build.sh help               # Show this help
  ./build.sh frameworks         # Only build frameworks
  ./build.sh dev                # Frameworks + XCFrameworks, no executable
EOF
}

# Individual command functions
function cmd_setup() {
  print_section "📥" "Repository Setup"
  clone_idb_repo
}

function cmd_clean() {
  print_section "🧹" "Cleaning Previous Build Products"
  print_info "Cleaning previous build products and derived data..."
  rm -rf "${BUILD_OUTPUT_DIR}"
  rm -rf "${DERIVED_DATA_PATH}"
  mkdir -p "${BUILD_OUTPUT_DIR}"
  mkdir -p "${BUILD_XCFRAMEWORK_DIR}"
  mkdir -p "${DERIVED_DATA_PATH}"
  print_success "Build directories cleaned and recreated"
}

function cmd_frameworks() {
  print_section "🔧" "Building Frameworks"
  local name
  verify_idb_identity "$FBSIMCONTROL_PROJECT/idb-build.txt"
  mkdir -p "$DERIVED_DATA_PATH"
  rm -f "$DERIVED_DATA_PATH/idb-build.txt"
  for name in "${FRAMEWORKS[@]}"; do
    framework_build "$name" "$FBSIMCONTROL_PROJECT" "$BUILD_OUTPUT_DIR"
  done
  cp "$FBSIMCONTROL_PROJECT/idb-build.txt" "$DERIVED_DATA_PATH/"
}

function cmd_install() {
  print_section "📦" "Installing Frameworks"
  local name
  # The archives come from DerivedData, but the headers come from the checkout.
  verify_idb_identity "$DERIVED_DATA_PATH/idb-build.txt"
  verify_idb_identity "$FBSIMCONTROL_PROJECT/idb-build.txt"
  rm -f "$BUILD_OUTPUT_DIR/Frameworks/idb-build.txt"
  for name in "${FRAMEWORKS[@]}"; do
    install_framework "$name" "$BUILD_OUTPUT_DIR"
  done
  # The old XCFrameworks no longer form a valid pair once we replace their headers.
  rm -f "$BUILD_OUTPUT_DIR/XCFrameworks/idb-build.txt"
  install_private_headers "$BUILD_OUTPUT_DIR"
  cp "$DERIVED_DATA_PATH/idb-build.txt" "$BUILD_OUTPUT_DIR/Frameworks/"
}

function cmd_xcframeworks() {
  print_section "📦" "Creating XCFrameworks"
  local name
  verify_idb_identity "$BUILD_OUTPUT_DIR/Frameworks/idb-build.txt"
  rm -f "$BUILD_OUTPUT_DIR/XCFrameworks/idb-build.txt"
  for name in "${FRAMEWORKS[@]}"; do
    create_xcframework "$name" "$BUILD_OUTPUT_DIR"
  done
  cp "$BUILD_OUTPUT_DIR/Frameworks/idb-build.txt" "$BUILD_OUTPUT_DIR/XCFrameworks/"
  verify_xcframework_inputs "$BUILD_OUTPUT_DIR"
}

function cmd_executable() {
  print_section "⚡" "Building sim-use Executable"
  # Package.swift reads from the package root even if the output goes elsewhere.
  if [[ ! -f Package.swift ]]; then
    echo "Run scripts/build.sh executable from the package root." >&2
    exit 1
  fi
  verify_xcframework_inputs "./build_products"
  build_sim_use_executable "${BUILD_OUTPUT_DIR}"
}

function cmd_sign_executable() {
  print_section "🔒" "Signing sim-use Executable"
  sign_sim_use_executable "${BUILD_OUTPUT_DIR}"
}

function cmd_verify_xcframeworks() {
  print_section "🧪" "Verifying XCFramework Inputs"
  verify_xcframework_inputs "${BUILD_OUTPUT_DIR}"
}

function cmd_verify_arches() {
  print_section "🧪" "Verifying Architecture Slices"
  verify_release_architectures "${BUILD_OUTPUT_DIR}"
}

function cmd_build() {
  print_section "🚀" "IDB Framework Builder for sim-use Project"

  print_info "IDB Checkout Directory: ${IDB_CHECKOUT_DIR}"
  print_info "Build Output Directory: ${BUILD_OUTPUT_DIR}"
  print_info "Derived Data Path: ${DERIVED_DATA_PATH}"
  print_info "XCFramework Output Directory: ${BUILD_XCFRAMEWORK_DIR}"
  print_info "Temporary Directory: ${TEMP_DIR}"
  print_info "IDB Project: ${FBSIMCONTROL_PROJECT}"

  # Run all steps
  cmd_setup
  cmd_clean
  cmd_frameworks
  cmd_install
  cmd_xcframeworks
  cmd_executable
  cmd_sign_executable

  print_section "🎉" "Build Complete!"
  print_success "All framework builds, XCFramework creation, and the sim-use executable completed."
  print_info "📦 XCFrameworks are located in ${BUILD_XCFRAMEWORK_DIR}"
  echo ""
  echo "🏁 Build process finished successfully!"
  echo ""
}

# Parse command line arguments
COMMAND="${1:-build}"

case $COMMAND in
  help)
    print_usage
    exit 0;;
  setup)
    cmd_setup;;
  clean)
    cmd_clean;;
  frameworks)
    cmd_frameworks;;
  install)
    cmd_install;;
  xcframeworks)
    cmd_xcframeworks;;
  dev)
    cmd_setup
    cmd_clean
    cmd_frameworks
    cmd_install
    cmd_xcframeworks;;
  executable)
    cmd_executable;;
  sign-executable)
    cmd_sign_executable;;
  verify-xcframeworks)
    cmd_verify_xcframeworks;;
  verify-arches)
    cmd_verify_arches;;
  build)
    cmd_build;;
  *)
    echo "Unknown command: $COMMAND"
    echo ""
    print_usage
    exit 1;;
esac

exit 0
