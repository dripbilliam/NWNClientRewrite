using System.Reflection;
using System.Runtime.CompilerServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.MdlCheck;

namespace CX.Alloy;

// The client supplies the five values normally resolved in GobGlow.Attach.
// Upstream still owns texture acquisition, pulse advancement, staging and drawing.
internal static unsafe class HostGlow
{
    private const string GlowState = "CX.Alloy.GobGlow+GobGlowState, NWNAnalog.AlloyHost";
    // .NET 10 forbids UnsafeAccessorType on a byref return for the private nested
    // type. Read the original readonly singleton once, then bind its fields by type.
    private static readonly object State = typeof(GobGlow).GetField("_s", BindingFlags.NonPublic | BindingFlags.Static)
        ?.GetValue(null) ?? throw new MissingFieldException(nameof(GobGlow), "_s");
    private static readonly float[] Values = GC.AllocateArray<float>(5, pinned: true);
    private static DbId _scene;

    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref float* Amp([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref float* Freq([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref float* Size([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref float* Intensity([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref float* DeltaT([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref bool Off([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref float Phase([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref int Quads([UnsafeAccessorType(GlowState)] object state);
    [UnsafeAccessor(UnsafeAccessorKind.Field)]
    private static extern ref ExtenderLog? Log([UnsafeAccessorType(GlowState)] object state);

    private static bool Resident()
    {
        uint image = GobGlow.TexName(out _, out string name);
        return image != 0 && name == SceneFeed.HighlightTexture(_scene) && VkTextures.Resident(image);
    }

    internal static void Begin(DbId scene, KeyBif resources)
    {
        if (!_scene.IsNull || !Off(State) || !SceneDb.Scenes.Valid(scene))
            throw new InvalidOperationException("Alloy glow requires one live scene.");
        SceneDb.SceneHighlightTex[scene.Index] = TexRegistry.LoadGlow(resources);
        SceneFeed.HighlightChanged(scene);
        _scene = scene;
        // LoadArea constants in a process-lifetime pinned array.
        Values[0] = 0.5f;
        Values[1] = 1f;
        Values[2] = 2.5f;
        Values[3] = 0.3f;
        Values[4] = 0f;
        fixed (float* p = Values)
        {
            Amp(State) = p;
            Freq(State) = p + 1;
            Size(State) = p + 2;
            Intensity(State) = p + 3;
            DeltaT(State) = p + 4;
        }
        Log(State) = AlloyRenderer._log;
        Off(State) = false;
        GobGlow.Begin(scene, default);
        if (!Resident()) throw new InvalidOperationException("Alloy glow texture is unavailable.");
    }

    internal static void Advance(float delta)
    {
        if (!float.IsFinite(delta) || delta < 0) throw new ArgumentOutOfRangeException(nameof(delta));
        Values[4] = delta;
        // StageGlowVk skips GobGlow.Begin entirely when there are no roots.
        Quads(State) = 0;
    }

    internal static void End(DbId scene)
    {
        if (_scene.IsNull) return;
        if (scene != _scene) throw new InvalidOperationException("Wrong scene retiring Alloy glow.");
        if (SceneDb.Scenes.Valid(scene)) SceneDb.SceneHighlightTex[scene.Index] = "";
        // The stock name transition drops GobGlow's own TexId. The separate
        // preload reference belongs to TexRegistry.ReleaseInstalled.
        Values[4] = 0f;
        GobGlow.Begin(scene, default);
        Off(State) = true;
        Amp(State) = Freq(State) = Size(State) = Intensity(State) = DeltaT(State) = null;
        Phase(State) = 0f;
        Log(State) = null;
        _scene = default;
    }

    internal static object Stats
    {
        get
        {
            int roots = SceneFeed.HighlightCount(_scene);
            return new { roots, quads = roots == 0 ? 0 : Quads(State), resident = !_scene.IsNull && Resident() };
        }
    }
}
