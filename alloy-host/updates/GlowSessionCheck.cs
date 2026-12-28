using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal sealed class GlowSessionCheck
{
    private static DbId _retired;
    private DbId _scene, _jar;
    private float _axis;

    internal void Start(ExtenderLog log, DbId scene, nint world, DbId placed)
    {
        WindowInputs.AttachGlow(log, scene, world);
        _scene = scene;
        _jar = placed;
        try { WindowInputs.BindGlow(log, scene); throw new InvalidDataException("Accepted duplicate glow."); }
        catch (InvalidOperationException) { }
        try { GobGlow.ReleaseStandalone(_retired); throw new InvalidDataException("Accepted stale glow release."); }
        catch (InvalidOperationException) { }
        if (GobGlow.StandaloneScene != scene || SceneFeed.HighlightTexture(scene) != "fxpa_dot02")
            throw new InvalidDataException("Lost the live glow scene.");

        using var data = JsonDocument.Parse(File.ReadAllText(
            Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".target-colours"));
        var palette = data.RootElement.GetProperty("colours");
        var colours = palette.EnumerateArray().Select(c =>
            new Vector3(c[0].GetSingle(), c[1].GetSingle(), c[2].GetSingle())).ToArray();
        void Check(int[] active, int[] glow, Vector3? expected, bool claimed)
        {
            bool member = LiveArea.PublishHighlight(scene, placed, colours, active, glow);
            if (member != expected.HasValue || Highlight.OwnedHighlightDb(placed) != claimed ||
                Highlight.ClaimCount != (claimed ? 1 : 0) || SceneFeed.HighlightCount(scene) != (member ? 1 : 0) ||
                member && (!SceneFeed.HighlightAt(scene, 0, out var root, out var rgb) || root != placed || rgb != expected))
                throw new InvalidDataException($"Unexpected scene highlight on {placed.Value}, expected {expected}, claim {claimed}.");
        }
        // Read back the original scene list and the claim separately. The first
        // no-glow write has nothing to retain, the second overlaps a real claim.
        Check([1,0,0,0,0], [0,0,0,0,0], null, false);
        Check([0,0,0,0,1], [0,0,0,0,1], colours[4], true);
        Check([0,0,1,0,1], [0,0,1,0,1], colours[2], true);
        Check([0,1,1,0,1], [0,1,1,0,1], colours[1], true);
        var retained = colours[1];
        colours[1] = colours[0];
        Check([1,1,1,0,1], [0,1,1,0,1], retained, true);
        Check([0,1,1,0,1], [0,1,1,0,1], colours[1], true);
        Check([0,0,0,0,0], [0,0,0,0,0], null, false);
        Check([0,0,0,1,1], [0,0,0,1,1], colours[3], false);
        Check([0,0,0,0,1], [0,0,0,0,1], colours[4], true);
        Check([0,0,0,1,0], [0,0,0,1,0], colours[3], false);
        Console.WriteLine("CX glow inputs lock=claimed held=claimed pointer=claimed suppressed=retained empty=removed effect=unclaimed");
    }

    internal void Presented(int frame)
    {
        if (frame > 2) return;
        var stage = GobGlow.Staged();
        uint image = GobGlow.TexName(out _, out string name);
        float axis = stage.IsEmpty ? 0 : stage[0].AxisU.Length();
        Console.WriteLine($"CX glow frame={frame} quads={stage.Length} axis={axis} tex={name} image={image}");
        if (stage.IsEmpty || name != "fxpa_dot02" || !float.IsFinite(axis))
            throw new InvalidDataException("Missing CX glow staging.");
        if (frame == 0) _axis = axis;
        if (frame == 2)
        {
            if (axis == _axis || image == 0 || !VkTextures.Resident(image))
                throw new InvalidDataException("Missing CX pulse or resident highlight texture.");
            if (LiveArea.PublishHighlight(_scene, _jar, [], [], []) || SceneFeed.HighlightCount(_scene) != 0)
                throw new InvalidDataException("Glow survived withdrawal.");
            Console.WriteLine("CX glow submitted pulse=advanced texture=resident withdrawn=clean");
        }
    }

    internal void End()
    {
        if (_scene.IsNull) return;
        if (LiveArea.PublishHighlight(_scene, _jar, [], [], []))
            throw new InvalidDataException("Glow survived scene release.");
        WindowInputs.ReleaseGlow(_scene);
        if (!GobGlow.StandaloneScene.IsNull || !GobGlow.Staged().IsEmpty || Highlight.ClaimCount != 0)
            throw new InvalidDataException("Retained CX glow binding.");
        _retired = _scene;
        Console.WriteLine("CX glow retired binding=clear claims=0 texture=clear");
    }
}
