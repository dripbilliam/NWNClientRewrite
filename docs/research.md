# Research baseline and evidence

Research starts from an observed behavior and traces its callers, inputs, state changes, consumers, and cleanup. Decompiled types and names are analyst interpretations unless supported by symbols or independent observations.

Source review: **December 4, 2026**. Addresses in the research notes refer to the executable below.

## Original target

| Field | Baseline |
| --- | --- |
| Executable | `../FullDecomp/NwnRootInstall/bin/win32/nwmain.exe` |
| Build | NWN:EE `89.8193.37-17`, x64 PE |
| SHA-256 | `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a` |
| Existing project | `../FullDecomp/ghidra-projects/NWN-EE-8193.37-17.gpr` |
| Setup reference | `../FullDecomp/GHIDRA_MCP_SETUP.md` |

The parity audit hashed and opened this binary read-only. Keep original executables and analysis databases read-only during further work. Store credentials, captures, extracted content, and generated logs in the local evidence directories.

## Evidence discipline

Each research entry should record:

- Executable/build identity and source revision.
- Trigger or input that reaches the behavior.
- Caller and relevant procedure/call-site addresses.
- Initialization, state writes, downstream consumers, and cleanup.
- Test method, observed output, and unresolved questions.

Label direct observations, interpretations, and open questions where they occur. When assigning a semantic name to a decompiled field or type, include the observations supporting it.

Use the existing dossiers and retained analysis sessions before repeating a whole-binary analysis. Local REA launch/session scripts have their own execution policy; inspect it before invocation.

For runtime results, record whether the test exercised a parser, authored fixture, graphical client, original-server session, or original/replacement pair. Include the runtime, settings, resource population, and workload needed to reproduce it.

## Finding old research

The [archive manifest](archive/manifest.json) indexes the 990 consolidated Markdown files by original path, title, size, SHA-256, and topic guide. The [archive reader](archive.md) verifies and displays a selected note.

Generated reports, instruction corpora, source manifests, captures, and failed receipts are local evidence. Search `backups/repo-evidence/` and its manifests using the original run identity. The November audit was recorded at `evidence/playable-parity-audit-2026-11-09.json`; obtain that local collection when reproducing it.

Retain the original hashes when resolving archived paths. Record a run against later code with a new name and new source pins.

## Follow a behavior through the implementation

Start with a concrete trigger: resource lookup, model load, animation interval, window action, or received message. Trace the caller, initialization inputs, state writes, downstream consumers, and retirement path. Include the launch configuration that selects the implementation.

The [rendering guide](rendering.md) follows preparation through scene publication and image processing. [Resources and storage](resources.md) follows winning lookup, cache identity, reuse, and invalidation. The [rig dossier](rig-pipeline/README.md) compares original and replacement loading, playback, and pose consumers, with timings tied to the recorded runs.

To extend a result, reproduce its trigger on the recorded inputs, identify the remaining callers or lifecycle cases, and add a focused test. Preserve earlier failures alongside the new result so another developer can follow the investigation.
