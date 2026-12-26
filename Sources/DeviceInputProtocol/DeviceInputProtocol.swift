// SPDX-License-Identifier: Apache-2.0

/// What sim-use and sim-use-device-input share.
public enum DeviceInputProtocol {
    /// The version that the caller must give to sim-use-device-input. Do not
    /// use `VERSION` of another target: after an incremental build the two can
    /// differ.
    public static let version = VERSION
}
