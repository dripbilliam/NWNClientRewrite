using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SkyAlpha(int generation, double value, int mode)
    {
        try
        {
            CurrentArea(generation, 0).RequestSkyAlpha(value, mode);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int AreaSky(int generation, int row, int enabled, byte* dawn, byte* day, byte* dusk, byte* night)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            bool show = Flag(enabled);
            area.SetSkyModels(row, show, [Text(dawn), Text(day), Text(dusk), Text(night)]);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private long _skyAlphaRequests, _skyAlphaApplied;
    private int _skyInputMode = -1;
    private float _skyInputAlpha;
    internal object SkyAlphaStats(bool inspectRoles) => new
    {
#if NWNANALOG_STANDALONE
        engine = inspectRoles && CX.Alloy.SkyEngine.On,
#endif
        requests = _skyAlphaRequests, applied = _skyAlphaApplied,
        inputMode = _skyInputMode, inputAlpha = _skyInputAlpha,
        current = SceneDb.SceneSkyCur[Scene.Index], desired = SceneDb.SceneSkyDesired[Scene.Index],
        blend = SceneDb.SceneSkyT[Scene.Index], roles = inspectRoles ? InspectSkyRoles() : null
    };

    internal unsafe void RequestSkyAlpha(double value, int mode)
    {
        nint scene = RequireSceneFacade();
        float alpha = (float)value;
        if ((uint)mode >= SceneDb.SkyBoxSlots || !float.IsFinite(alpha))
            throw new ArgumentException("Invalid sky alpha or mode.");
        if (!SceneDb.Objects.Valid(SceneDb.SceneSky(Scene, mode)))
            throw new InvalidOperationException("Missing sky owner for the requested mode.");
        ++_skyAlphaRequests;
        _skyInputMode = mode;
        _skyInputAlpha = alpha;
        ((delegate* unmanaged<nint, float, int, void>)SceneSlots.Table[44])(scene, alpha, mode);
        ++_skyAlphaApplied;
    }

    internal unsafe void SetSkyModels(int row, bool enabled, string[] names)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)row > byte.MaxValue || names.Length != SceneDb.SkyBoxSlots ||
            names.Any(name => row == 0 ? name.Length != 0 : name.Length is 0 or > 16 ||
                name.Any(c => c != '_' && !char.IsAsciiLetterOrDigit(c))))
            throw new InvalidDataException($"Invalid skyboxes.2da row {row}.");
        if (row == 0) { ClearSkyModels(); return; }

        // Stock NewCAurObject owns lookup, construction and failure cleanup.
        // Keep the prior row intact until all four real shells can be committed.
        nint scene = RequireSceneFacade();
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
                if (shells[i] == 0) throw new InvalidDataException($"CX refused {names[i]}.mdl.");
                DbId id = next[i] = Facade.ObjectId(shells[i]);
                if (!SceneDb.Objects.Valid(id)) throw new InvalidDataException($"Invalid CX sky object {names[i]}.");
                // Admit each new object to this world while assembling the row.
                // CX must also own the lifetime of an incomplete row.
                ObjectSlots.JoinScene(id, shells[i], Scene, scene);
                if (SceneDb.ObjScene[id.Index] != Scene || SceneDb.ObjModel[id.Index] == null || SceneDb.ObjPartCount[id.Index] == 0)
                    throw new InvalidDataException($"Incomplete CX sky object {names[i]}.");
            }

            bool changed = !prior.SequenceEqual(next);
            // Until the distinct horizon is admitted, the four proposed
            // boxes remain unpublished and can be retired together.
            RequestSkyFade(scene);
            if (changed)
            {
                // Transfer the completed row from ordinary membership to
                // the scene's sky slots. Never draw it in both passes.
                for (int i = 0; i < next.Length; ++i)
                    if (next[i] != prior[i]) ObjectSlots.JoinScene(next[i], shells[i], default, 0);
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
    }

    // The horizon belongs to the area, independent of which of its four
    // sky models is currently active. CX owns all tinting and visibility.
    private unsafe void RequestSkyFade(nint scene)
    {
        if (!SceneDb.SceneSkyFade[Scene.Index].IsNull) return;
        nint shell;
        fixed (byte* model = "skyfade1"u8)
            shell = LiveClient.NewAurObject((nint)model, 0, 0);
        if (shell == 0) throw new InvalidDataException("CX refused skyfade1.mdl.");
        DbId obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Invalid CX horizon object.");
        try
        {
            ObjectSlots.JoinScene(obj, shell, Scene, scene);
            if (SceneDb.ObjScene[obj.Index] != Scene || SceneDb.ObjModel[obj.Index] == null || SceneDb.ObjPartCount[obj.Index] == 0)
                throw new InvalidDataException("Missing CX skyfade1 geometry.");
            // As with the boxes, transfer world ownership to the dedicated
            // scene slot before the first frame sees the completed sky.
            ObjectSlots.JoinScene(obj, shell, default, 0);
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
        Span<DbId> prior = stackalloc DbId[SceneDb.SkyBoxSlots];
        for (int i = 0; i < prior.Length; i++) prior[i] = SceneDb.SceneSky(Scene, i);
        DbId fade = SceneDb.SceneSkyFade[Scene.Index];
        // ClearSkyBox only disables drawing. Release the actual slots too.
        if (scene != 0 && Facade.SceneId(scene) == Scene)
        {
            if (!prior[0].IsNull)
                ((delegate* unmanaged<nint, nint, nint, nint, nint, void>)SceneSlots.Table[43])(scene, 0, 0, 0, 0);
            ((delegate* unmanaged<nint, void>)SceneSlots.Table[48])(scene);
            if (!fade.IsNull)
                ((delegate* unmanaged<nint, nint, void>)SceneSlots.Table[45])(scene, 0);
        }
        if (SceneDb.Objects.Valid(fade)) DestroyModelObject(fade);
        foreach (DbId sky in prior)
            if (!sky.IsNull) DestroyModelObject(sky);
    }
}
