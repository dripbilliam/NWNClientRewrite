# Archived project history

The November 9 consolidation replaces hundreds of overlapping milestone notes with the [topic guides](README.md). The originals are preserved byte-for-byte in one [ZIP archive](archive/project-notes-2026-11-09.zip). The [manifest](archive/manifest.json) records original paths, titles, sizes, SHA-256 values and topic destinations.

All 990 original files were read back and hash-verified before removal. The archive includes the pre-cleanup versions of retained guides as well. This preserves existing staged/unstaged Markdown content without treating contradictory historical statuses as current.

## Read a note

From the repository root:

```powershell
.\scripts\read-archived-note.ps1 -Path godot-client/NATIVE-SPECIAL-ATTACKS.md
.\scripts\read-archived-note.ps1 -List '*level-up*'
```

The reader verifies the archive and selected file hash. It prints text and does not restore files.

For a historical checkpoint requiring files on disk, extract into a new scratch directory:

```powershell
Expand-Archive -LiteralPath docs/archive/project-notes-2026-11-09.zip -DestinationPath .cache/historical-notes-2026-11-09
```

That directory is historical input, not the current project. Do not overwrite active source/docs, change old receipt pins, or interpret a recovered “pass” as acceptance of later code.

## What remains live

Current topic guides, launch/portable instructions, the Entity API, generated flags, native build instructions, and tool-pinned notes remain live. The retained FPS goal and performance queue also preserve historical experiments; their session-specific instructions and numerical checkpoints are not current build identity.

Three short compatibility pointers preserve links from a hash-pinned camera/lifecycle reference. They intentionally point to canonical guides rather than reproducing the removed logs.

The November documentation consolidation left runtime code and other evidence alone at that time. Later cleanups removed local test trees from version control and moved generated evidence out of the tracked source tree. Some old checkpoint/sealing scripts intentionally require archived paths and their original historical inputs.

## Historical test workbenches

The November 12 cleanup preserved 264 historical test/workbench files in `docs/archive/test-workbenches-2026-11-12.zip`, indexed by `docs/archive/test-workbenches-manifest.json`. Those files are now ignored local artifacts and are not included in a fresh clone. Use the following commands only when that local collection is present. Its entries were read back and hash-verified during consolidation; that historical verification does not assert a later workspace still has the archive.

Read or find a source file without restoring it:

```powershell
.\scripts\read-archived-note.ps1 -Collection tests -List '*nwn61*'
.\scripts\read-archived-note.ps1 -Collection tests -Path godot-client/tests/nwn61_entity_entry_test.gd
```

For historical reproduction, extract into a new scratch directory:

```powershell
Expand-Archive -LiteralPath docs/archive/test-workbenches-2026-11-12.zip -DestinationPath .cache/historical-tests-2026-11-12
```

The archive contains selected historical sources, not a self-contained runnable project. Supply their pinned source versions, local fixtures and runtime separately. Do not overwrite active files or change historical receipt hashes.

## Documentation policy

Update the relevant topic guide for durable behavior and the tracker for changing task state. Record run-specific detail in JSON/log receipts. Prefer existing guides over per-turn goals, handoffs, acceptance summaries, or duplicate “latest status” files. A tracked assistant goal is separate from creating another repository goal document.

## Later generated-evidence cleanup

By the December 4 documentation review, generated reports, captures, fixtures, and local test trees were excluded from version control. Existing local evidence may be under `backups/repo-evidence/`, with repository-relative paths and SHA-256 manifests. These machine-local archives are not downloadable repository artifacts.

A missing historical report link is not evidence that its recorded test failed, nor a reason to recreate its receipt against current code. First identify the original run/source identity, then locate the archive or reproduce the case with new names and current pins. The retained November note ZIP and manifest above remain the entry point for pre-consolidation Markdown.
