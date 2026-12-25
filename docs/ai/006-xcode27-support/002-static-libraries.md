# Use the static libraries from idb

2026-12-25

The new idb revision (`fae388fec`) splits the frameworks into archives. It
also sets macOS 15 as the default. Keep the CLI on macOS 14. Set the target
when building the libraries and check the object files in both slices. The
executable alone cannot detect an object built for a newer system: the linker
can issue a warning and still write a binary that says macOS 14.

Keep the reader in [030](../030-accessibility-tree-reader/000-plan.md). Do
not bring in a second reader or a simulator-side helper. Keep the identity
of the simulator that owns a HID connection, the display selected at the
start of capture and the service connection used for physical devices.
Change the pin and remove the temporary aliases together, so a checkout has
one complete set of libraries, patches and callers.
