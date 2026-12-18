# Character ground support in NWN:EE

[Issue #528](https://github.com/dripbilliam/NWNClientRewrite/issues/528) · Windows x64 `nwmain.exe` 89.8193.37-17 · SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`

**The traced movement ray supplies character height and shadow orientation.** I found no per-leg solve in these native paths. This is a static inspection of the installed executable using Ghidra, PE virtual tables and x64 instructions. The assembly covers branches Ghidra cut short at allocator calls. It establishes neither runtime frequency nor a frame-time saving.

## Where the result goes

* Ghidra identified six direct calls to `1407ff030`. `1406f23a3`, `1406f2520` and `1406f2616` project offset points with no normal output. `1407837e0` and `1408006e2` handle received positions or paths. `14081231a` projects a movement candidate using the previous Z. Its caller can recompute the step for a height change, then stores XYZ at creature +2C0 and sends the normal through virtual +208 (`140811a29–af2`).
* On `CNWCCreature`, +208 resolves to `140765e30`. It stores the normal at +F8 and, when the animation owner at +78 exists, sends `RotationArc(+Z, normal)` (`14022e1c0`) through that owner's +128. Both `CNWCAnimBase` and the Parts animation interface dispatch to `1409680f0`.
* The target at animation owner +D0 is a separate **shadowblob**. `140960f90` calls `NewCAurObject` with this name, stores the result at +D0 (`140960fd1`), and attaches it in mode 3 to the body at +C8 by its `root` Part. `1409680f0` reads the **blob's** own `root` position (`Gob::GetPartPosition`, `14008f4d0`) and sets that Part to the same position and the new rotation (`Gob::SetPartPosition`, `1400950b0`). A null +D0 skips the operation. `140966410` clears the blob.
* At `140810a90–b86` and `14080a00e–0f2`, creature shadow detail 0 requests a blob for all creatures, 1 only for creatures other than the controlled character, and 2 for none. Creation requires a render owner and successful resource load. `1407fd3d0` chooses `Fx_Shadow_S` for SIZECATEGORY 1–2, L for 4–5 and M otherwise. Reveal and attachment have separate gates (`140765c80`).
* The only direct references found for `lfoot_g` and `rfoot_g` lead to special attack attachments (`140803c50`). This does not exclude other indirect or index-based animation code. NWNAnalog's [two-joint leg adjustment](../../systems/native_render/foot_placement.gd) is a cosmetic feature. Its extra queries, cache interval and solve should be accounted for separately.

## Ray and traversal constraints

1. `1407ff030` sets mode 1 and mask `FFFFFFFFBFFFFFFF`. `1407db200` picks the first inclusive 10-unit Y and X intervals. The initial vertical ray goes from previous Z + 1 to Z − 1, then 90 to −9 on a miss. Preserve single-precision seam offsets (−0.001, −0.0001), restoration, (+0.0001, +0.001) and restoration.
2. `Scene::HitCheck` (`1400c9c90`) calls `BSPHitCheck` (`140229710`). The node callback runs before descent and may shorten the endpoint. Float32 `((ny*y + nx*x) + nz*z) + d > 0` selects +18, ties select +10 (`COMISS/SETA`, `140229833–83f`). Straddling segments split at `140230a00`, testing the near side first and continuing on the far side only on a miss.
3. `1400dd464–474` fits each AABB by position at radius zero (`140229690`), overwriting one leaf slot at node +70 → +90. A direct leaf lookup is equivalent for finite vertical rays inside the stock axis-aligned shell with only this lane active. Preserve exact splits, padding at zero, live slot replacement and the generic crossing path. `1400d9f20` also supports trigger, optional TriMesh and conditional zero-ground paths.
4. `Part::HitCheck` (`14008fd80`) subtracts translation before inverse rotation, using scalar float32 arithmetic. Accumulated scale affects translation and geometry bounds. Hits rotate back to world and add translation. Normals rotate without translation. `14009040c–434` visits AABB +20 then +18 with the shortened endpoint. A flat face scan changes tie behavior. Godot's affine inverse and normalized inverse-transpose are not proven bit-equivalent for arbitrary transformed hierarchies.

## Rewrite coverage

[Network motion](../../systems/network_motion.gd) retains the accepted support normal. The [shadow owner](../../systems/native_render/native_placeable_shadow_blobs.gd) uses [support orientation](../../systems/native_render/native_creature_shadow_blob.gd) to rotate the attached blob. Session activation requires the [supported renderer](../../systems/native_render/stock_shadow_session_view.gd) and acknowledged shadow scope. The [floor fixture](rig_support_fixture.gd) exercises a synthetic tile through the production support path. It cannot establish native per-leg work or live area cost.
