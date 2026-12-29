using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckSceneSky(int generation, int row, int enabled, byte* dawn, byte* day, byte* dusk, byte* night)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the offscreen sky input check.");
            area.CheckSceneSky(_log!, row, Flag(enabled), [Text(dawn), Text(day), Text(dusk), Text(night)]);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Match the completed offscreen draw records to the owners returned by
    // CX. The dedicated sky range starts above the ordinary object slots.
    internal void CheckSubmittedSky(ExtenderLog log)
    {
        var fade = SceneDb.SceneSkyFade[Scene.Index];
        if (fade.IsNull)
        {
            if (!SceneDb.SceneSky(Scene, 0).IsNull) throw new InvalidDataException("Missing CX horizon.");
            return;
        }
        for (int k = 0; k <= SceneDb.SkyBoxSlots; ++k)
        {
            var obj = k == SceneDb.SkyBoxSlots ? fade : SceneDb.SceneSky(Scene, k);
            if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Missing CX sky owner.");
            int first = SceneDb.ObjPartFirst[obj.Index];
            for (int p = first; p < first + SceneDb.ObjPartCount[obj.Index]; ++p)
            {
                int slot = SceneDb.PartSlot[p];
                if (slot >= 0 && Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN) >= 0)
                    throw new InvalidDataException($"Sky owner {obj.Value} also submitted ordinary slot {slot}.");
            }
        }
        Span<DbSky.Role> roles = stackalloc DbSky.Role[DbSky.MaxRoles];
        int count = DbSky.Roles(Scene, roles);
        if (SceneDb.SceneSkyOff[Scene.Index] ? count != 0 : count == 0 || roles[count - 1].Obj != fade)
            throw new InvalidDataException("Wrong CX horizon role on submitted view.");
        // DbSky reports both physical domes throughout a crossing. The engine
        // program draws one opaque dome. Both policies must submit the horizon last.
#if NWNANALOG_STANDALONE
        bool engine = SkyEngine.On;
#else
        bool engine = false;
#endif
        int records = 0;
        for (int i = 0; i < count; ++i)
        {
            var role = roles[i];
            if (engine && i == 1 && count == 3) continue;
            int obj = role.Obj.Index, first = SceneDb.ObjPartFirst[obj], before = records;
            for (int p = first; p < first + SceneDb.ObjPartCount[obj]; ++p)
            {
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0 || !SceneDb.PartEnabled[p]) continue;
                int slot = AlloyRenderer._recOwnCap + records++;
                int draw = Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN);
                if (draw < 0 || !MeshArena.Draw(DrawRecipe.Range(recipe), 0, out int vertex, out nint offset, out int indices, out _) ||
                    AlloyRenderer._dCount[draw] != indices || AlloyRenderer._dBase[draw] != vertex ||
                    AlloyRenderer._dOff[draw] != offset || AlloyRenderer._dData[slot].Alpha != (engine || role.Obj == fade ? 1f : role.Alpha))
                    throw new InvalidDataException($"Wrong CX sky record {slot} for role {i}, part {p}.");
            }
            if (before == records) throw new InvalidDataException($"No CX geometry submitted for sky role {i}.");
        }
        if (Array.IndexOf(AlloyRenderer._dSlot, AlloyRenderer._recOwnCap + records, 0, AlloyRenderer._drawN) >= 0)
            throw new InvalidDataException("Extra CX sky record.");
        log.Info($"Submitted CX sky {Generation} roles={count} records={records} ordinary=0 off={SceneDb.SceneSkyOff[Scene.Index]} engine={engine}");
    }

    private object[] InspectSkyRoles()
    {
        Span<DbSky.Role> roles = stackalloc DbSky.Role[DbSky.MaxRoles];
        int count = DbSky.Roles(Scene, roles);
        var actual = new object[count];
        for (int i = 0; i < count; ++i)
        {
            var role = roles[i];
            int mode = role.Obj == SceneDb.SceneSkyFade[Scene.Index] ? -1 : -2;
            for (int k = 0; k < SceneDb.SkyBoxSlots; ++k)
                if (SceneDb.SceneSky(Scene, k) == role.Obj) mode = k;
            actual[i] = new { mode, alpha = role.Alpha, src = role.Src, dst = role.Dst };
        }
        return actual;
    }

    private (string Name, DbId Id)[]? _checkedSkies;
    private DbId _checkedHorizon;
    private int? _objectsOutsideSky;

    internal void CheckSceneSky(ExtenderLog log, int row, bool enabled, string[] expected)
    {
        nint scene = SceneDb.SceneFacade[Scene.Index];
        if (scene == 0 || Facade.SceneId(scene) != Scene || expected.Length != SceneDb.SkyBoxSlots)
            throw new InvalidDataException($"Missing CX scene or invalid sky slots for area {Generation}.");
        DbAnim.Settle();
        DbFeed.FoldFrame();
        MeshArena.Pump();
        _checkedSkies ??= new (string, DbId)[SceneDb.SkyBoxSlots];
        var found = new HashSet<DbId>();
        bool changed = false;
        int draws = 0;
        for (int i = 0; i < expected.Length; ++i)
        {
            DbId obj = SceneDb.SceneSky(Scene, i);
            var old = _checkedSkies[i];
            changed |= old.Id != obj;
            if (!old.Id.IsNull && (old.Name == expected[i] ? old.Id != obj : SceneDb.Objects.Valid(old.Id)))
                throw new InvalidDataException($"Invalid sky slot {i} lifetime {old.Id.Value} -> {obj.Value}.");
            _checkedSkies[i] = (expected[i], obj);
            if (row == 0)
            {
                if (!obj.IsNull) throw new InvalidDataException($"Unexpected sky in slot {i}.");
                continue;
            }
            int o = obj.Index;
            if (!SceneDb.Objects.Valid(obj) || !found.Add(obj) || !SceneDb.ObjScene[o].IsNull ||
                DbScene.Members(Scene).IndexOf(obj) >= 0 || (SceneDb.ObjSceneKinds[o] & SeamShell.InWorld) == 0 || SceneDb.ObjModel[o] is not { } model ||
                model.Name != expected[i] || ModelCache.RefsOf(model) != expected.Count(name => name == model.Name) ||
                (SceneDb.ObjFlags[o] & ObjFlag.Sky) == 0 || !SceneDb.ObjVisible[o])
                throw new InvalidDataException($"Expected {expected[i]} in sky slot {i}, got {obj.Value}.");
            nint shell = Facade.ObjectShell(obj);
            if (shell == 0 || Facade.ObjectId(shell) != obj || new CX.Engine.Gob(shell).Scene != 0)
                throw new InvalidDataException($"Missing or multiply bound CX sky shell for {expected[i]} in slot {i}.");
            int before = draws;
            int first = SceneDb.ObjPartFirst[o], end = first + SceneDb.ObjPartCount[o];
            for (int p = first; p < end; ++p)
            {
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0 || !SceneDb.PartEnabled[p]) continue;
                if (SceneDb.PartObj[p] != obj ||
                    !MeshArena.Draw(DrawRecipe.Range(recipe), 0, out _, out _, out int indices, out _) || indices < 1)
                    throw new InvalidDataException($"Missing CX sky geometry {expected[i]}, part {p}.");
                ++draws;
            }
            if (draws == before) throw new InvalidDataException($"Missing sky records for {expected[i]}.");
        }
        // No other object enters this installed area during the test. Count
        // even unjoined objects so a rejected fourth model cannot leak three.
        DbId fade = SceneDb.SceneSkyFade[Scene.Index];
        int outside = 0;
        for (int i = 0; i < SceneDb.Objects.High; ++i)
        {
            if (!SceneDb.Objects.LiveAt(i)) continue;
            var id = SceneDb.Objects.IdAt(i);
            if (found.Contains(id) || id == fade) continue;
            if ((SceneDb.ObjFlags[i] & ObjFlag.Sky) != 0)
                throw new InvalidDataException($"Leaked sky object at index {i}.");
            ++outside;
        }
        _objectsOutsideSky ??= outside;
        if (_objectsOutsideSky != outside)
            throw new InvalidDataException($"Unexpected object count outside the sky: {_objectsOutsideSky} -> {outside}.");
        Span<DbSky.Role> roles = stackalloc DbSky.Role[DbSky.MaxRoles];
        int active = DbSky.Roles(Scene, roles);
        bool on = enabled && row != 0;
        if (on == SceneDb.SceneSkyOff[Scene.Index] || on != (active > 0))
            throw new InvalidDataException("CX sky box visibility disagrees with the area request.");
        if ((changed || row == 0) && SceneDb.SceneSkyT[Scene.Index] != 0f)
            throw new InvalidDataException("CX did not reset the sky blend on replacement or clear.");
        if (on && (roles[0].Obj != SceneDb.SceneSky(Scene, SceneDb.SceneSkyCur[Scene.Index]) ||
            !found.Contains(roles[0].Obj) || (SceneDb.SceneSkyT[Scene.Index] == 0 && active != 2)))
            throw new InvalidDataException("Missing CX current sky role.");
        var horizon = ModelCache.FindModel("skyfade1");
        if (row == 0)
        {
            if (!fade.IsNull || SceneDb.Objects.Valid(_checkedHorizon) || (horizon != null && ModelCache.RefsOf(horizon) != 0))
                throw new InvalidDataException("Retained CX horizon after clear.");
        }
        else
        {
            if (!SceneDb.Objects.Valid(fade) || found.Contains(fade) || !SceneDb.ObjScene[fade.Index].IsNull ||
                DbScene.Members(Scene).IndexOf(fade) >= 0 || !SceneDb.ObjVisible[fade.Index] ||
                SceneDb.ObjSceneKinds[fade.Index] != SeamShell.InWorld ||
                horizon == null || ModelCache.RefsOf(horizon) != 1 || SceneDb.ObjModel[fade.Index] != horizon ||
                Facade.ObjectShell(fade) == 0 || Facade.ObjectId(Facade.ObjectShell(fade)) != fade ||
                (SceneDb.ObjFlags[fade.Index] & ObjFlag.FogTint) == 0 || (!_checkedHorizon.IsNull && _checkedHorizon != fade))
                throw new InvalidDataException("Invalid CX horizon identity, tint or lifetime.");
            if (enabled != (active > 0 && roles[active - 1].Obj == fade))
                throw new InvalidDataException("CX horizon role does not follow sky visibility.");
        }
        _checkedHorizon = fade;
        log.Info($"Horizon {Generation} row={row} owner={fade.Value} refs={((horizon == null) ? -1 : ModelCache.RefsOf(horizon))}");
        log.Info($"SetSkyBox {Generation} scene={Scene.Value} row={row} slots={string.Join(",", _checkedSkies.Select(s => $"{s.Name}/{s.Id.Value}"))}");
        log.Info($"Sky inputs {Generation} row={row} enabled={enabled} sky={found.Count} draws={draws} " +
                 $"roles={active} off={SceneDb.SceneSkyOff[Scene.Index]} SceneSize={SeamLayout.SceneSize} GobSize={SeamLayout.GobSize}");
    }
}
