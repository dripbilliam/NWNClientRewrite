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
    private (string Name, DbId Id)[]? _checkedSkies;
    private DbId _checkedHorizon;

    internal void CheckSceneSky(ExtenderLog log, int row, bool enabled, string[] expected)
    {
        DbAnim.Settle();
        DbFeed.FoldFrame();
        MeshArena.Pump();
        _checkedSkies ??= new (string, DbId)[SceneDb.SkyBoxSlots];
        var found = new HashSet<DbId>();
        int draws = 0;
        for (int i = 0; i < expected.Length; ++i)
        {
            DbId obj = SceneDb.SceneSky(Scene, i);
            if (row != 0 && SeamLayout.GobSize == 0)
            {
                var model = ModelCache.FindModel(expected[i]);
                if (model == null || model.Refusals != 0 || ModelCache.RefsOf(model) != 0 || !obj.IsNull)
                    throw new InvalidDataException($"Unparsed or retained sky model {expected[i]} after CX refused its shell.");
                continue;
            }
            var old = _checkedSkies[i];
            if (!old.Id.IsNull && (old.Name == expected[i] ? old.Id != obj : SceneDb.Objects.Valid(old.Id)))
                throw new InvalidDataException($"Invalid sky slot {i} lifetime {old.Id.Value} -> {obj.Value}.");
            _checkedSkies[i] = (expected[i], obj);
            if (row == 0)
            {
                if (!obj.IsNull) throw new InvalidDataException($"Unexpected sky in slot {i}.");
                continue;
            }
            int o = obj.Index;
            if (!SceneDb.Objects.Valid(obj) || !found.Add(obj) || SceneDb.ObjScene[o] != Scene ||
                SceneDb.ObjModel[o]?.Name != expected[i] || (SceneDb.ObjFlags[o] & ObjFlag.Sky) == 0 ||
                !SceneDb.ObjVisible[o])
                throw new InvalidDataException($"Expected {expected[i]} in sky slot {i}, got {obj.Value}.");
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
        for (int i = 0; i < SceneDb.Objects.High; ++i)
            if (SceneDb.Objects.LiveAt(i) && SceneDb.ObjScene[i] == Scene && (SceneDb.ObjFlags[i] & ObjFlag.Sky) != 0 &&
                !found.Any(o => o.Index == i))
                throw new InvalidDataException($"Leaked sky object at index {i}.");
        Span<DbSky.Role> roles = stackalloc DbSky.Role[DbSky.MaxRoles];
        int active = DbSky.Roles(Scene, roles);
        if (row != 0 && SeamLayout.SceneSize == 0 && SeamLayout.GobSize == 0)
        {
            // The stock factory has already attempted the four object allocations.
            if (Facade.Mint(FacadeKind.Scene, Scene) != 0 || SceneDb.SceneFacade[Scene.Index] != 0)
                throw new InvalidDataException("CX admitted a scene without its required layout.");
            if (found.Count != 0 || draws != 0 || active != 0 || !SceneDb.SceneSkyOff[Scene.Index])
                throw new InvalidDataException("Sky became active without CX SetSkyBox.");
            log.Info($"SetSkyBox {Generation} scene {Scene.Value}, {expected.Length} models refused and released.");
        }
        else if (row != 0 && (enabled == SceneDb.SceneSkyOff[Scene.Index] || enabled != (active > 0)))
            throw new InvalidDataException("CX sky box visibility disagrees with the area request.");
        DbId fade = SceneDb.SceneSkyFade[Scene.Index];
        var horizon = ModelCache.FindModel("skyfade1");
        if (row == 0 || _fadeRefused)
        {
            if (!fade.IsNull || SceneDb.Objects.Valid(_checkedHorizon) || (horizon != null && ModelCache.RefsOf(horizon) != 0))
                throw new InvalidDataException("Retained CX horizon after clear or factory refusal.");
            if (_fadeRefused && (SeamLayout.GobSize != 0 || horizon == null || horizon.Refusals != 0))
                throw new InvalidDataException("Expected the installed CX horizon model before facade refusal.");
        }
        else
        {
            if (!SceneDb.Objects.Valid(fade) || found.Contains(fade) || SceneDb.ObjScene[fade.Index] != Scene ||
                horizon == null || SceneDb.ObjModel[fade.Index] != horizon || Facade.ObjectShell(fade) == 0 ||
                (SceneDb.ObjFlags[fade.Index] & ObjFlag.FogTint) == 0 || (!_checkedHorizon.IsNull && _checkedHorizon != fade))
                throw new InvalidDataException("Invalid CX horizon identity, tint or lifetime.");
            if (enabled != (active > 0 && roles[active - 1].Obj == fade))
                throw new InvalidDataException("CX horizon role does not follow sky visibility.");
        }
        _checkedHorizon = fade;
        log.Info($"Horizon {Generation} row={row} owner={fade.Value} refused={_fadeRefused} refs={((horizon == null) ? -1 : ModelCache.RefsOf(horizon))}");
        log.Info($"Sky inputs {Generation} row={row} enabled={enabled} sky={found.Count} draws={draws} " +
                 $"roles={active} off={SceneDb.SceneSkyOff[Scene.Index]} SceneSize={SeamLayout.SceneSize} GobSize={SeamLayout.GobSize}");
    }
}
