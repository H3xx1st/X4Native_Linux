# Definitive readiness across UI reloads

The 28 November source fix addresses a lost-event join blocker. It does not
establish a live connected client; runtime acceptance still needs an authorized
Windows/Linux game run and a working transport route.

## Failure and safety boundary

MD can finish universe generation before Lua registers its listener, or the UI
can be destroyed after the event while native extension discovery recreates its
consumers. A Lua-local boolean and the original one-shot notification cannot
reconstruct that proof. A loaded snapshot, player ID, menu intent or elapsed time
also cannot prove the second load pass finished.

The native client previously retained an inherited 180-second render fallback.
The private Windows trial explicitly disabled it. This change removes that
fallback and its `X4MP_UNIVERSE_TIMEOUT` setting entirely, guards the final native
ready transition with definitive proof and clears proof/cleanup intent on a new
first pass. An old environment setting cannot reopen the gate.

## Replay protocol

1. `extension/md/x4native_readiness.xml` owns a generation latch. Root load/new-game
   listeners clear it before issuing `x4native.readiness_reset`. Only
   `event_universe_generated` sets it true. Root listeners matter because the
   X4 9.00 schema warns that a newly added non-root load listener can miss its
   first load. Proof restored from a save must be cleared on that load.
2. Shared `ui/x4n_lifecycle.lua` registers listeners before the platform loader
   discovers/reinitializes extensions. Notifications only capture readiness work;
   native first-pass/ready callbacks run on the subsequent UI update path.
3. Lua queries MD through `AddUITriggeredEvent("X4Native", "readiness_query", token)`.
   MD returns `token|pending` or `token|ready` through `x4native.readiness_reply`.
   A query never creates proof. The raw generation notification merely prompts
   a query, so losing that notification no longer makes it indispensable.
4. A fresh UI creates a fresh token; load/reset rotates it. Stale, malformed and
   duplicate replies cannot admit another UI/load. Missing replies are retried
   every 60 UI updates; retry time is never readiness evidence.
5. After discovery, a current confirmed reply replays `on_game_loaded` before
   `on_universe_ready`, once per UI/load. Fresh native consumers can then complete
   their existing ready/stream gate. No worker/network callback mutates the world.

This is a lifecycle delivery contract, not an authentication or admin protocol.
Install the matching helper, platform loader, ui.xml, new MD file and rebuilt
native client together. Old native binaries still contain the old fallback.
Do not rename the original saved MD cues to install this separate script.

## Packaging and checks

The source contains Windows `extension/ui/x4native.lua` and Linux
`extension/ui/x4native_linux.lua` loaders using the same helper. The companion
release installs matching files in all three package trees. Docker overlays this
checkout's helper/MD/ui.xml/Linux loader over its pinned public payload; the
payload itself is tested so an old pinned bootstrap cannot silently undo replay.

From this repository root:

```sh
luajit tests/lifecycle_replay.lua
python3 tests/test_readiness_contract.py
cmake -S examples/x4mp -B build-host -DCMAKE_BUILD_TYPE=Release
cmake --build build-host --parallel 2
ctest --test-dir build-host --output-on-failure --timeout 20
```

CTest adds the Lua replay fixture when `luajit` is installed. The Docker build
includes it and also runs it against `/payload/x4native`. The companion release
runs the fixture with the `release` argument to exercise all packaged loaders.
The Lua test stubs only game/MD/native boundaries and runs the real loader/helper;
the Python test checks the actual MD producer/invalidation/query contract and UI
registration order. Neither runs the proprietary MD engine. The native callback
test prevents timeout/caller bypass and requires new proof after invalidation.

The new MD XML was also validated locally against the installed 9.00 schema;
proprietary schemas are not redistributed. Source/fixture checks cannot qualify
engine event ordering, save-restore behavior or complete multiplayer. Keep both
PRs draft pending those runtime checks and the remaining transport/admission work.

Primary interface reference: [Egosoft UI/MD event exchange](https://wiki.egosoft.com/X4%20Foundations%20Wiki/Modding%20Support/UI%20Modding%20support/Talking%20with%20MD%20and%20AI%20scripts/).
