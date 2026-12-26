// SPDX-License-Identifier: Apache-2.0

/// What sim-use and sim-use-device-input share.
public enum DeviceInputProtocol {
    /// Each program gives this version to the other. Both link this module, so
    /// one build always has one value. `VERSION` of their own targets can
    /// differ after an incremental build.
    public static let version = VERSION
}
