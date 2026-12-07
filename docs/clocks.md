# Clocks and lifecycle

Clock domains are part of behavior. Engine delta, monotonic process time, received world/game time, per-object clocks, animation playback, and GUI timers are not interchangeable.

Reviewed against current ownership on **December 4, 2026**. Production includes compiled clock-related services; the older optional clock-harness experiments remain distinct from ordinary-launch acceptance.

## Domains and consumers

| Domain | Typical purpose | Required distinction |
| --- | --- | --- |
| Process/monotonic time | Host deadlines, elapsed intervals, diagnostics | Passing real time does not imply game simulation advanced |
| Received game/world time | Area environment, server-directed state | Do not invent a missing server timestamp |
| Object/model playback | Animation/effect progression and cues | Belongs to that model/actor lifetime |
| GUI/presentation timer | Speech, fades, interface transitions | Pause/focus behavior is consumer-specific |
| Worker scheduling time | Queue/prepare/publication measurements | Preparation duration is not animation age |

[visual_clock.gd](../godot-client/systems/visual_clock.gd), [native_client_clock_runtime.gd](../godot-client/systems/native_client_clock_runtime.gd), and native clock headers contain different providers/consumers. A native method existing in the DLL does not prove every launch selects it.

## Publication and lifetime

Capture ordered received events and lifecycle witnesses before coalescing world/UI publication. A delayed frame must not erase an event needed to establish a birth/reset boundary. Connection, generation, actor/disclosure lifetime, and physical owner identity are separate.

A reused object ID or retained physical owner does not automatically acquire a new birth time. Missing construction state or delivery gaps must remain unavailable/diagnosed. Late work must not publish into a new connection, area, catalog, or model.

Clocks can retain immutable configuration while playback state remains private. Model replacement, reconnect, and retirement must stop the old consumer and release its provider/worker references. See [architecture](architecture.md) and [rendering](rendering.md).

## Pause and speech

Determine which domain a consumer follows before changing pause behavior. UI, network transport, worker preparation, world simulation, and animation may have different pause requirements. Stopping one timer cannot substitute for proving all relevant consumers stop/resume correctly.

Literal ScriptFloating, parsed STRREF delivery, and ordinary speech have distinct receipt/context contracts. Readability and localization fixes do not require promoting an unrelated experimental clock route. Conversely, a timer-only fixture does not establish live speech/animation pause equivalence.

## Retained research and harness inputs

| Reference | Scope |
| --- | --- |
| [Remote lifecycle](../godot-client/NATIVE-REMOTE-CLIENT-CLOCK-LIFECYCLE.md) | Construction and lifetime boundaries |
| [Clock services](../godot-client/NATIVE-CLIENT-CLOCK-SERVICES.md) | Process timers, cleanup, services |
| [Object clocks](../godot-client/NATIVE-CLIENT-OBJECT-CLOCKS.md) | Per-object ownership |
| [Runtime test](../godot-client/NATIVE-CLIENT-CLOCK-RUNTIME-TEST.md) | Isolated pipeline gate |
| [Remote component](../godot-client/NATIVE-REMOTE-CLIENT-CLOCK-COMPONENT.md) | Received/private boundary |
| [Private integration](../godot-client/NATIVE-PRIVATE-CLOCK-TIMER-INTEGRATION.md) | Optional provider route |
| [Original pause evidence](../evidence/client-pause-clocks.md) | Original timing observations |

These retain historical pins and scope. They are not a statement that every opt-in route is active, nor that all clock work is absent from production. Broader ingress/parser/GUI contracts remain searchable through [the archive](archive.md).
