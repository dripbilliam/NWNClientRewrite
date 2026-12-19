using CX.Alloy.Mdl;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SkyAlpha(int generation, double value, int mode)
    {
        try { return CurrentArea(generation, 0).RequestSkyAlpha(_log!, value, mode) ? 0 : 3; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int AreaSky(int generation, int row, int enabled, byte* dawn, byte* day, byte* dusk, byte* night)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            bool show = Flag(enabled);
            bool bound = area.SetSkyModels(row, show, [Text(dawn), Text(day), Text(dusk), Text(night)]);
            if (row != 0) area.RequestSkyFade(_log!);
            if (bound) return 0;
            _log?.Always($"CX refused sky row {row} for area {generation}. SceneSize={SeamLayout.SceneSize} GobSize={SeamLayout.GobSize}.");
            return 3;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private long _skyAlphaRequests, _skyAlphaApplied;
    private int _skyInputMode = -1;
    private float _skyInputAlpha;
    private bool _skyAlphaWarned;

    internal object SkyAlphaStats => new
    {
        requests = _skyAlphaRequests, applied = _skyAlphaApplied,
        inputMode = _skyInputMode, inputAlpha = _skyInputAlpha,
        current = SceneDb.SceneSkyCur[Scene.Index], desired = SceneDb.SceneSkyDesired[Scene.Index],
        blend = SceneDb.SceneSkyT[Scene.Index]
    };

    internal unsafe bool RequestSkyAlpha(ExtenderLog log, double value, int mode)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!SceneDb.Scenes.Valid(Scene)) throw new InvalidOperationException("Inactive CX sky scene.");
        float alpha = (float)value;
        if ((uint)mode >= SceneDb.SkyBoxSlots || !double.IsFinite(value) || !float.IsFinite(alpha))
            throw new ArgumentException("Invalid sky alpha or mode.");
        ++_skyAlphaRequests;
        _skyInputMode = mode;
        _skyInputAlpha = alpha;
        // Only the existing CX scene can accept the game's transition.
        nint scene = SceneDb.SceneFacade[Scene.Index];
        if (SeamLayout.SceneSize == 0 || scene == 0 || Facade.SceneId(scene) != Scene)
        {
            if (!_skyAlphaWarned)
            {
                log.Always($"Warning: CX SetSkyAlpha unavailable for area {Generation}, SceneSize={SeamLayout.SceneSize}, alpha={alpha:R}, mode={mode}.");
                _skyAlphaWarned = true;
            }
            return false;
        }
        ((delegate* unmanaged<nint, float, int, void>)SceneSlots.Table[44])(scene, alpha, mode);
        ++_skyAlphaApplied;
        return true;
    }

    internal unsafe bool SetSkyModels(int row, bool enabled, string[] names)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)row > byte.MaxValue || names.Length != SceneDb.SkyBoxSlots ||
            names.Any(name => row == 0 ? name.Length != 0 : name.Length is 0 or > 16 ||
                name.Any(c => c != '_' && !char.IsAsciiLetterOrDigit(c))))
            throw new InvalidDataException($"Invalid skyboxes.2da row {row}.");
        if (row == 0) { ClearSkyModels(); return true; }

        // Stock NewCAurObject owns lookup, construction and failure cleanup.
        // Keep the prior row intact until all four real shells can be committed.
        Span<DbId> prior = stackalloc DbId[SceneDb.SkyBoxSlots];
        Span<DbId> next = stackalloc DbId[SceneDb.SkyBoxSlots];
        Span<nint> shells = stackalloc nint[SceneDb.SkyBoxSlots];
        next.Clear();
        for (int i = 0; i < prior.Length; ++i) prior[i] = SceneDb.SceneSky(Scene, i);
        bool committed = false;
        try
        {
            for (int i = 0; i < next.Length; ++i)
            {
                DbId old = prior[i];
                if (SceneDb.Objects.Valid(old) &&
                    string.Equals(SceneDb.ObjSeamModelName[old.Index], names[i], StringComparison.OrdinalIgnoreCase))
                {
                    next[i] = old;
                    shells[i] = Facade.ObjectShell(old);
                    if (shells[i] == 0 || Facade.ObjectId(shells[i]) != old)
                        throw new InvalidDataException($"Invalid CX sky owner {names[i]}.");
                    continue;
                }
                byte[] key = System.Text.Encoding.ASCII.GetBytes(names[i] + "\0");
                fixed (byte* model = key) shells[i] = LiveClient.NewAurObject((nint)model, 0, 0);
                if (shells[i] == 0)
                {
                    if (SeamLayout.GobSize == 0 && ModelCache.FindModel(names[i]) is { Refusals: 0 }) continue;
                    throw new InvalidDataException($"CX refused {names[i]}.mdl.");
                }
                DbId id = next[i] = Facade.ObjectId(shells[i]);
                if (!SceneDb.Objects.Valid(id) || SceneDb.ObjModel[id.Index] == null || SceneDb.ObjPartCount[id.Index] == 0)
                    throw new InvalidDataException($"Incomplete CX sky object {names[i]}.");
            }

            nint scene = SceneDb.SceneFacade[Scene.Index];
            if (scene == 0 || shells.Contains((nint)0)) return false;
            if (Facade.SceneId(scene) != Scene) throw new InvalidDataException("Stale CX sky scene.");
            if (!prior.SequenceEqual(next))
            {
                for (int i = 0; i < next.Length; ++i)
                {
                    if (next[i] == prior[i]) continue;
                    ObjectSlots.JoinScene(next[i], shells[i], Scene, scene);
                    if (SceneDb.ObjScene[next[i].Index] != Scene)
                        throw new InvalidDataException($"CX refused sky scene for {names[i]}.");
                }
                ((delegate* unmanaged<nint, nint, nint, nint, nint, void>)SceneSlots.Table[43])(
                    scene, shells[0], shells[1], shells[2], shells[3]);
            }
            committed = true;
            if (SceneDb.SceneSkyOff[Scene.Index] == enabled)
                ((delegate* unmanaged<nint, void>)SceneSlots.Table[enabled ? 47 : 46])(scene);
        }
        finally
        {
            for (int i = 0; i < next.Length; ++i)
            {
                if (next[i] == prior[i]) continue;
                DbId retired = committed ? prior[i] : next[i];
                if (SceneDb.Objects.Valid(retired)) DestroyModelObject(retired);
            }
        }
        return true;
    }

    // The horizon belongs to the area, independent of which of its four
    // sky models is currently active. CX owns all tinting and visibility.
    private bool _fadeRefused;

    internal unsafe void RequestSkyFade(ExtenderLog log)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!SceneDb.SceneSkyFade[Scene.Index].IsNull || _fadeRefused) return;
        nint shell;
        fixed (byte* model = "skyfade1"u8)
            shell = LiveClient.NewAurObject((nint)model, 0, 0);
        if (shell == 0)
        {
            if (SeamLayout.GobSize != 0)
                throw new InvalidDataException("CX refused skyfade1.mdl.");
            _fadeRefused = true;
            log.Always($"Warning: CX SetSkyFade unavailable for area {Generation}, skyfade1 object refused, GobSize=0.");
            return;
        }
        DbId obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Invalid CX horizon object.");
        try
        {
            if (SceneDb.ObjModel[obj.Index] == null || SceneDb.ObjPartCount[obj.Index] == 0)
                throw new InvalidDataException("Missing CX skyfade1 geometry.");
            nint scene = SceneDb.SceneFacade[Scene.Index];
            if (scene == 0 || Facade.SceneId(scene) != Scene)
                throw new InvalidOperationException("CX horizon requires the active scene facade.");
            ObjectSlots.JoinScene(obj, shell, Scene, scene);
            if (SceneDb.ObjScene[obj.Index] != Scene) throw new InvalidOperationException("CX refused horizon scene.");
            ((delegate* unmanaged<nint, nint, void>)SceneSlots.Table[45])(scene, shell);
            if (SceneDb.SceneSkyFade[Scene.Index] != obj) throw new InvalidOperationException("CX refused SetSkyFade.");
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private unsafe void ClearSkyModels()
    {
        nint scene = SceneDb.SceneFacade[Scene.Index];
        if (scene != 0 && Facade.SceneId(scene) == Scene)
            ((delegate* unmanaged<nint, void>)SceneSlots.Table[48])(scene);
        _fadeRefused = false;
        DbId fade = SceneDb.SceneSkyFade[Scene.Index];
        if (!fade.IsNull) DestroyModelObject(fade);
        // ObjectSlots.DestroyRecord -> DbScene.Leave clears the matching slot.
        for (int i = 0; i < SceneDb.SkyBoxSlots; ++i)
        {
            DbId sky = SceneDb.SceneSky(Scene, i);
            if (!sky.IsNull) DestroyModelObject(sky);
        }
    }
}
