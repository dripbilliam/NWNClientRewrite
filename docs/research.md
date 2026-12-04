# Research baseline and evidence

The replacement reconstructs observable behavior. Decompiled pseudocode does not recover all original types, names, comments or source distinctions.

Reviewed for documentation on **December 4, 2026**. Binary addresses below belong to the pinned research build; they are not portable addresses for every NWN:EE executable.

## Original target

| Field | Baseline |
| --- | --- |
| Executable | `../FullDecomp/NwnRootInstall/bin/win32/nwmain.exe` |
| Build | NWN:EE `89.8193.37-17`, x64 PE |
| SHA-256 | `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a` |
| Existing project | `../FullDecomp/ghidra-projects/NWN-EE-8193.37-17.gpr` |
| Setup reference | `../FullDecomp/GHIDRA_MCP_SETUP.md` |

The parity audit independently hashed and opened this binary read-only. It did not perform fresh execution of every native function or complete campaign/server validation.

Keep the original executable and analysis inputs read-only. Do not patch or inject into the running game. No proprietary assets, credentials, captures or runtime logs belong in source control.

## Evidence discipline

Distinguish Observed, Inferred and Open. Retain target identity, procedure/call-site addresses, complete caller/initialization/cleanup coverage where needed, and validation source. An inferred semantic name is not an observed original type.

Use existing bounded dossiers before requesting another expensive whole-binary analysis. The pinned REA launcher is `scripts/rea-mcp.mjs`; `scripts/rea-session.mjs` supports a retained local session when appropriate. Inspect their current policy before invocation.

A parser test is not a player action. A sent request is not a server acknowledgment. An offline fixture is not a current original-server result. A screenshot is not sustained performance. Two replacement clients are not a native/replacement pair.

## Finding old research

The [archive manifest](archive/manifest.json) indexes all 990 original Markdown files by original path, title, size, SHA and canonical guide. The [archive reader](archive.md) displays an original note without restoring the file sprawl.

Generated JSON reports, instruction corpora, source manifests, captures, and failed receipts are local evidence; many were archived under `backups/repo-evidence/` or removed from version control. The November audit was recorded at `evidence/playable-parity-audit-2026-11-09.json`; it is historical input and is not distributed in every checkout. Resolve its old Markdown paths through the archive and preserve their original hashes.

## Follow a behavior through the implementation

Start with a concrete trigger: resource lookup, model load, animation interval, window action, or received message. Identify its caller, initialization inputs, state writes, downstream consumers, and retirement path. A leaf function can explain arithmetic without proving when the normal client calls it.

The [rendering guide](rendering.md) follows native resource preparation through live publication and draw consumers. [Resources and storage](resources.md) follows winning lookup, content identity, cache reuse, and invalidation. The [rig dossier](rig-pipeline/README.md) provides a deeper original/replacement stage comparison. Its measured priorities retain their original source/runtime/workload scope.

For each conclusion, say whether it is observed original behavior, an inference connecting observations, implemented replacement behavior, or an open comparison. Keep original and replacement evidence separate until an actual matched test joins them. A familiar semantic name, matching screenshot, or successful parser does not establish all callers, lifecycle, or multiplayer authority.
