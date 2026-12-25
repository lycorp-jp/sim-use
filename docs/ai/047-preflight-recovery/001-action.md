# 047 — Device-scoped preflight recovery

[Preflight](../../../skills/sim-use/scripts/preflight.py) now uses the
device selected by the caller or by the single-device check for
`daemon stop`. A failed UI check without an ID asks the caller to select
a device. It leaves running daemons alone.

The script reads the JSON error and recovery hint even on a nonzero
exit. It falls back to stderr when there is no error field. If the
retry fails for another reason, both diagnostics remain visible.
A successful read with a content warning still skips recovery.

[PreflightScriptTests](../../../Tests/PreflightScriptTests.swift)
exercises the script with a fake CLI. The recorded argument lists
verify the stop target, one retry, and no stop without an ID.
The tests also cover a JSON failure followed by a stderr failure and
check that the UI outline stays out of the report.
