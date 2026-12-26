# SaneClip 2.3.29 upgrade fixtures

Generated on the Mini from tag v2.3.29 (b0fcedae97e4a60e1976be67f8f19bd65697fae1).
From the repository root, use the Mini wrapper with a new budgeted scratch directory as the final argument.

    ./scripts/SaneMaster.rb heavy_run --name clip-2329-writer --timeout 240 --mac-reason "AppKit fixture from tagged SaneClip persistence" -- python3 scripts/fixtures/upgrade2329/generate.py "$NEW_SCRATCH"

Keep only plain and sealed. UUIDs, snippet creation times and encryption nonces vary.
The generator compiles the tagged history, image and snippet writers, models, encryption
and two preference properties. The harness supplies synthetic inputs, a scratch folder,
private defaults, an in-memory test key (bytes 0 through 31) and no-op widget and
in-memory image demotion callbacks. It exports the private preferences as JSON.
No installed SaneClip process, personal clipboard, user history or Keychain is used.

DataSafetyTests.upgradeFrom2329 copies each fixture, tests missing-key protection,
loads every item with expired trial state, saves and reopens, and separately exercises
the synthetic paid cache and unavailable Keychain regression. It never starts monitoring.
