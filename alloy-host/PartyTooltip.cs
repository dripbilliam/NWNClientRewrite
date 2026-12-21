using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea PartyPanelOwner(int generation, long owner)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation ||
            !area.HasPlayerPanel(owner))
            throw new InvalidOperationException("Stale party panel owner.");
        return area;
    }

    private static LiveArea TooltipOwner(int generation, long owner, int column, string? model, bool clear = false)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale tooltip owner.");
        // Placement and clear use the owner of the existing measurement.
        model ??= area.TooltipModel;
        if (clear && model.Length == 0 && !area.HasPlayerPanel(owner))
            model = area.KeysScene.IsNull ? "options" : "bindings";
        if (model is not ("options" or "bindings")) return PartyPanelOwner(generation, owner);
        DbId scene = area.TooltipSource(model);
        long expected = model == "bindings" ? area.KeysOwner : area.OptionsOwner;
        if (column != 0 || owner < 0 || expected != owner || scene.IsNull || !SceneDb.Scenes.Valid(scene))
            throw new InvalidOperationException("Stale Options tooltip owner.");
        return area;
    }

    [UnmanagedCallersOnly]
    public static int MeasureTooltip(int generation, long owner, int column, byte* model, byte* label, int length,
                                     byte* font, int width, float* result)
    {
        try
        {
            string name = Text(model);
            var area = TooltipOwner(generation, owner, column, name);
            if (result == null || label == null || length < 1) throw new ArgumentException("Missing native tooltip input.");
            var (height, lines, overflow) = area.MeasureTooltip(column, name, new(label, length), Text(font), width);
            result[0] = height;
            result[1] = lines;
            result[2] = overflow ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PlaceTooltip(int generation, long owner, int column, byte* bubble, int x, int y,
                                   int width, int height, int screenW, int screenH)
    {
        try
        {
            string name = Text(bubble);
            bool clear = name.Length == 0 && column == 0;
            var area = TooltipOwner(generation, owner, column, null, clear);
            if (clear) area.ReleasePartyTip();
            else area.PlaceTooltip(column, name, x, y, width, height, screenW, screenH);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // One viewport lease, up to two independently measured native panels.
    private sealed class TipColumn
    {
        internal DbId Text, Scene, Camera, Art;
        internal Vector3 Origin;
        internal string Model = "", Font = "";
        internal byte[] Label = [];
    }
    private readonly TipColumn[] _tips = [new(), new()];
    private DbId _tipScene => _tips[0].Scene;
    internal string TooltipModel => _tips[0].Model;
    internal object? OptionsTooltipStats => TooltipModel is "options" or "bindings" ? PartyTipStats() : null;

    internal DbId TooltipSource(string model) => model switch
    {
        "bindings" => KeysScene,
        "options" => OptionsScene,
        _ => _partyScene
    };

    private void ReleaseOptionsTooltip(string model)
    {
        if (TooltipModel == model) ReleasePartyTip();
    }

    internal void RequestOptionsTooltipView()
    {
        // The login modal occupies the top settings layer. The covered
        // settings surface cannot publish its tooltip over that modal.
        if (LiveClient.RequestLoginView(this)) return;
        if ((_partyScene.IsNull || _partyImage.Length == 0) && TooltipModel is ("options" or "bindings") &&
            !TooltipSource(TooltipModel).IsNull && !_tipScene.IsNull)
            RequestPartyTipView();
    }

    internal (float Height, int Lines, bool Overflow) MeasureTooltip(int column, string model, ReadOnlySpan<byte> label,
                                                                    string font, int width)
    {
        DbId source = TooltipSource(model);
        if (source.IsNull || width <= 0 || label.IsEmpty || font.Length == 0 || (uint)column > 1 ||
            column == 1 && (model != "comparison" || _tips[0].Model != model || _tips[0].Text.IsNull) ||
            model is not ("plain" or "item" or "comparison" or "label" or "pb_portrait" or "options" or "bindings") &&
            !_partyButtons.ContainsKey(model) &&
            !(model.StartsWith("pb_mbr_pic:", StringComparison.Ordinal) && int.TryParse(model.AsSpan(11), out int entry) &&
              entry >= 1 && entry <= _members.Count))
            throw new InvalidDataException("Missing tooltip control or text.");
        if (column == 0 && !_tipScene.IsNull) ReleasePartyTip();
        TipColumn tip = _tips[column];
        try
        {
            // Preserve the authoritative bytes, including native color markup.
            if (tip.Text.IsNull)
            {
                tip.Text = TextObjects.Create(source, 32);
                if (tip.Text.IsNull) throw new InvalidOperationException("CX refused a tooltip label.");
                TextSlots.SetTextWrapping(tip.Text, true);
                TextSlots.SetAlignment(tip.Text, .5f);
                TextSlots.SetAlignmentVertical(tip.Text, .5f);
                if (TextSlots.SetFont(tip.Text, font) < 0)
                    throw new InvalidDataException($"Missing tooltip font {font}.");
                tip.Model = model;
                tip.Font = font;
                tip.Label = label.ToArray();
            }
            else if (tip.Model != model || tip.Font != font || !label.SequenceEqual(tip.Label) ||
                     SceneDb.ObjScene[tip.Text.Index] != source)
                throw new InvalidOperationException("Tooltip changed during native layout.");
            TextSlots.SetMaxWidth(tip.Text, width * TextObjects.UnitPerPixel);
            bool overflow = TextSlots.SetText(tip.Text, tip.Label);
            var doc = TextObjects.Of(tip.Text)!;
            if (doc.LineCount == 0 || !(doc.FontHeight > 0))
                throw new InvalidOperationException("CX did not lay out the tooltip.");
            return (doc.FontHeight, doc.LineCount, overflow);
        }
        catch { ReleasePartyTip(); throw; }
    }

    internal void PlaceTooltip(int column, string bubble, int x, int y, int width, int height, int screenW, int screenH)
    {
        try
        {
            if ((uint)column > 1) throw new ArgumentOutOfRangeException(nameof(column));
            TipColumn tip = _tips[column];
            DbId source = TooltipSource(tip.Model);
            if (tip.Text.IsNull || !tip.Scene.IsNull || width < 1 || height < 1 || screenW < 1 || screenH < 1 ||
                !bubble.StartsWith("pnl_bubble", StringComparison.Ordinal) || source.IsNull ||
                SceneDb.ObjScene[tip.Text.Index] != source)
                throw new InvalidDataException("Invalid tooltip or viewport.");
            // DbGui distinguishes one real tooltip scene from world bubbles.
            // A comparison has two columns in that same tooltip.
            tip.Origin = new Vector3(x * TextObjects.UnitPerPixel, (screenH - y) * TextObjects.UnitPerPixel, 0);
            if (column == 0)
            {
                nint scene = CreateScene("sceneGUI_" + bubble.ToUpperInvariant());
                tip.Scene = Facade.SceneId(scene);
                tip.Camera = CreateSceneCamera(scene, bubble, false);
                DbCamera.SetViewAngle(tip.Camera, 0);
                DbCamera.SetOrientation(tip.Camera, Quaternion.Identity);
                DbCamera.SetViewPort(tip.Camera, 0, 0, screenW, screenH);
                DbCamera.SetPosition(tip.Camera, new Vector3(0, 0, 10) - tip.Origin);
                DbAnim.ComposeFor(SceneDb.CamObj[tip.Camera.Index]);
            }
            else
            {
                if (!SceneDb.Scenes.Valid(_tipScene) || _tips[0].Model != "comparison")
                    throw new InvalidOperationException("Comparison has no live tooltip.");
                tip.Scene = _tipScene;
                tip.Camera = _tips[0].Camera;
            }
            tip.Art = PartyControl(bubble, tip.Scene);
            if (!DbScene.Leave(source, tip.Text)) throw new InvalidOperationException("Missing tooltip text.");
            DbScene.Join(tip.Scene, tip.Text);
            if (column != 0)
            {
                Vector3 offset = tip.Origin - _tips[0].Origin;
                Facade.SetXform(tip.Art, Facade.ObjectShell(tip.Art), offset, SceneDb.ObjRot[tip.Art.Index]);
                DbAnim.ComposeFor(tip.Art);
                TextSlots.SetPosition(tip.Text, offset);
            }
            TextSlots.SetMaxWidth(tip.Text, width * TextObjects.UnitPerPixel);
            TextSlots.SetMaxHeight(tip.Text, height * TextObjects.UnitPerPixel);
            TextSlots.SetText(tip.Text, tip.Label);
            if (SceneDb.ObjScene[tip.Text.Index] != tip.Scene || DbScene.Members(source).IndexOf(tip.Text) >= 0)
                throw new InvalidOperationException("CX did not place the tooltip label in its own scene.");
            if (column == 0) TooltipProbe.Scene = SceneDb.ObjScene[tip.Art.Index].Value;
        }
        catch { ReleasePartyTip(); throw; }
    }

    private object? PartyTipStats()
    {
        if (_tipScene.IsNull) return null;
        var tip = _tips[0];
        var doc = TextObjects.Of(tip.Text)!;
        var second = _tips[1];
        uint atlas = doc.Font?.Atlas ?? 0;
        return new { model = tip.Model, bubble = SceneDb.ObjModel[tip.Art.Index]!.Name,
            scene = tip.Scene.Value, tooltipScene = TooltipProbe.Scene, text = tip.Text.Value, art = tip.Art.Value,
            vertices = doc.QuadVerts, bytes = tip.Label.Length,
            comparison = second.Scene.IsNull ? null : new { scene = second.Scene.Value,
                text = second.Text.Value, art = second.Art.Value, offsetX = SceneDb.ObjPos[second.Text.Index].X,
                vertices = TextObjects.Of(second.Text)!.QuadVerts, bytes = second.Label.Length },
            atlas = atlas != 0 && !TextAtlas.VkImage((int)atlas).IsNull, issued = _lastPartyIssued };
    }

    private void RequestPartyTipView()
    {
        foreach (var tip in _tips)
        {
            if (tip.Text.IsNull) continue;
            if (!SceneDb.Scenes.Valid(tip.Scene) || !SceneDb.Cameras.Valid(tip.Camera) ||
                !SceneDb.Objects.Valid(tip.Art) || !SceneDb.Objects.Valid(tip.Text) ||
                SceneDb.ObjScene[tip.Text.Index] != tip.Scene || SceneDb.ObjScene[tip.Art.Index] != tip.Scene)
                throw new InvalidOperationException("Tooltip is missing its CX scene or controls.");
            if (tip.Scene != _tipScene || tip.Camera != _tips[0].Camera || TooltipProbe.Scene != tip.Scene.Value)
                throw new InvalidOperationException("Tooltip column lost its CX scene.");
        }
        if (!_tipScene.IsNull) RequestGuiView(_tipScene, _tips[0].Camera);
    }

    internal void ReleasePartyTip()
    {
        DbId scene = _tipScene, camera = _tips[0].Camera;
        if (!scene.IsNull && TooltipProbe.Scene == scene.Value) TooltipProbe.Scene = 0;
        foreach (var tip in _tips)
        {
            if (SceneDb.Objects.Valid(tip.Text)) TextObjects.Destroy(tip.Text);
            if (SceneDb.Objects.Valid(tip.Art)) DestroyModelObject(tip.Art);
            tip.Text = tip.Art = tip.Camera = tip.Scene = default;
            tip.Origin = default;
            tip.Model = tip.Font = "";
            tip.Label = [];
        }
        if (SceneDb.Cameras.Valid(camera)) DestroySceneCamera(camera);
        if (SceneDb.Scenes.Valid(scene)) DestroyScene(scene);
    }
}
