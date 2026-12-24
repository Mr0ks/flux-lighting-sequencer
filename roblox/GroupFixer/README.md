# Flux groupfixer

Isolated Flux Kit 4.08 panel fix. Selecting a group and pressing an effect sends
the fixture, preset name and group together. Every client plays a private copy of
the preset through Flux's native effect engine. The saved preset stays unchanged.

The installed `Workspace.flux groupfixer` folder contains:

- `Adapter` ModuleScript: tracks the native group picker, supplies scoped effect
  buttons, and starts/stops native effects using group-specific aliases.
- `Server` Script, with Server RunContext: validates the native whitelist and
  broadcasts group-scoped toggles. Supports users, public, group ranks, gamepasses
  and asset ownership. Newly initialized clients receive active effects.
- `Request` and `Apply` RemoteEvents.
- `Kit` ObjectValue pointing at the Flux kit.
- `OriginalFunctions` StringValue: original licensed functions module source,
  retained inside Studio only for restoration. It is not included in this repo.

One small bridge in the kit's existing functions module loads `Adapter` around
the original exports. All new behavior is inside the folder. No DataStore data
is changed, and existing sequencer show dispatch is left intact.

To uninstall in Studio, restore the native functions ModuleScript's `Source`
from `OriginalFunctions.Value`, then remove the folder. Restore the source first
because the bridge depends on this folder.

Validation in EMILY BEATS: Rand Shutter affected only Profiles 1–6 for `sides`,
and only 7–18 for `top`; effect-off stopped changes. A GUI input test of the
group-picker/effect-button handler confirmed `sides` was delivered through the
server and that the disabled original all-fixture button did not fire.
