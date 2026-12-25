# Static idb inputs for the next upgrade

2026-12-25

The current idb revision builds five static frameworks. A newer revision
(`fae388fec`) builds separate archives and modules instead. Move the inventory
and its checks first. Do not change the revision or the release payload here.

## Boundaries

- Keep the ordered build inputs, Objective-C force loads, private Clang modules
  and weak links together under `patches/idb/`. This directory and `build.sh`
  participate in the CI cache key. The Android-only Linux package does not
  need to read this inventory.
- Keep `CompanionUtilities` first and do not force-load it. A Swift archive
  is not necessarily safe to force-load even when its neighbours need that
  flag for Objective-C categories. See the rationale in `Package.swift`.
- Check the staged inputs that SwiftPM consumes, not just the products in
  DerivedData. A path can contain both architecture names even if the file
  has only one slice. Check the archive itself and check each Swift module,
  Clang module map and weak-link stub before the release build.
- Only the universal executable and its resource bundles ship. No build-time
  module, private header or simulator helper belongs in either archive.

## Upgrade checklist

1. Pin an exact upstream revision. Compare the product graph, supported
   deployment targets and service APIs. Check each local patch separately;
   remove it only after testing equivalent behaviour without it.
2. Rebuild in a fresh directory with each supported toolchain. Check both
   slices and the module search paths after moving the build products. Do
   not reuse compiler-specific Swift modules across Xcode builds.
3. Check the CLI, tests and both local archive layouts. Compare deployment
   targets, linked libraries, run paths and sizes against the previous build.
4. Before changing the pin, verify the device transports, orientation, screen
   selection, capture and the existing physical-device commands. Compare UI
   output and per-scene request counts and run the host matrix. Keep the
   previous revision and its matching patches as one rollback point.
