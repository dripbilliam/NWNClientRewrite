# Clocks and lifecycle

Each clock domain has a provider, pause policy, and lifetime. Consumers select engine delta, monotonic process time, received world/game time, object playback, or GUI time according to their behavior.

Reviewed against current ownership on **December 4, 2026**. Production includes compiled clock services. The linked harness notes document the provider selected for each historical test.

## Domains and consumers

| Domain | Purpose | Ownership and update rule |
| --- | --- | --- |
| Process/monotonic time | Host deadlines, elapsed intervals, diagnostics | Advances with the process clock, including game pause |
| Received game/world time | Area environment, server-directed state | Updates from received state; missing samples remain unavailable |
| Object/model playback | Animation/effect progression and cues | Belongs to that model/actor lifetime |
| GUI/presentation timer | Speech, fades, interface transitions | Pause/focus behavior is consumer-specific |
| Worker scheduling time | Queue/prepare/publication measurements | Measures elapsed work for a particular request |

[visual_clock.gd](../godot-client/systems/visual_clock.gd), [native_client_clock_runtime.gd](../godot-client/systems/native_client_clock_runtime.gd), and native clock headers contain different providers/consumers. Runtime selection determines which provider is bound to each consumer.

## Publication and lifetime

Capture ordered received events and lifecycle witnesses before coalescing world/UI publication. Retain birth/reset events through delayed or coalesced publication. Connection, generation, actor/disclosure lifetime, and physical owner identity are separate.

Birth time belongs to the construction lifetime. Reused IDs and retained physical owners keep explicit lifetime tokens. Missing construction data returns an unavailable result; completions check the current connection, area, catalog, and model before publication.

Clocks can retain immutable configuration while playback state remains private. Model replacement, reconnect, and retirement must stop the old consumer and release its provider/worker references. See [architecture](architecture.md) and [rendering](rendering.md).

## Pause and speech

Determine which domain a consumer follows before changing pause behavior. UI, network transport, worker preparation, world simulation, and animation may have different pause requirements. Test stop/resume behavior for each affected consumer.

Literal ScriptFloating, parsed STRREF delivery, and ordinary speech retain their own receipt/context rules. For speech changes, test parsing and layout with the normal provider; for pause changes, exercise live speech and animation with the selected clock route.

## Retained research and harness inputs

| Reference | Scope |
| --- | --- |
| [Remote lifecycle](../godot-client/NATIVE-REMOTE-CLIENT-CLOCK-LIFECYCLE.md) | Construction and lifetime boundaries |
| [Clock services](../godot-client/NATIVE-CLIENT-CLOCK-SERVICES.md) | Process timers, cleanup, services |
| [Object clocks](../godot-client/NATIVE-CLIENT-OBJECT-CLOCKS.md) | Per-object ownership |
| [Runtime test](../godot-client/NATIVE-CLIENT-CLOCK-RUNTIME-TEST.md) | Isolated pipeline gate |
| [Remote component](../godot-client/NATIVE-REMOTE-CLIENT-CLOCK-COMPONENT.md) | Received/private boundary |
| [Private integration](../godot-client/NATIVE-PRIVATE-CLOCK-TIMER-INTEGRATION.md) | Optional provider route |
| Original pause evidence (`evidence/client-pause-clocks.md`) | Original timing observations |

Each reference records the provider, source pins, and test configuration used for that run. Broader ingress/parser/GUI contracts remain searchable through [the archive](archive.md).
