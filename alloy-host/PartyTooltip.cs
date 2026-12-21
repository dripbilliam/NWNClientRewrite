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

    [UnmanagedCallersOnly]
    public static int MeasureTooltip(int generation, long owner, int column, byte* model, byte* label, int length,
                                     byte* font, int width, float* result)
    {
        try
        {
            var area = PartyPanelOwner(generation, owner);
            if (result == null || label == null || length < 1) throw new ArgumentException("Missing native tooltip input.");
            var (height, lines, overflow) = area.MeasureTooltip(column, Text(model), new(label, length), Text(font), width);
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
            var area = PartyPanelOwner(generation, owner);
            string name = Text(bubble);
            if (name.Length == 0 && column == 0) area.ReleasePartyTip();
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
        internal string Model = "", Font = "";
        internal byte[] Label = [];
    }
    private readonly TipColumn[] _tips = [new(), new()];
    private DbId _tipScene => _tips[0].Scene;

    internal (float Height, int Lines, bool Overflow) MeasureTooltip(int column, string model, ReadOnlySpan<byte> label,
                                                                    string font, int width)
    {
        if (_partyScene.IsNull || width <= 0 || label.IsEmpty || font.Length == 0 || (uint)column > 1 ||
            column == 1 && (model != "comparison" || _tips[0].Model != model || _tips[0].Text.IsNull) ||
            model is not ("plain" or "item" or "comparison" or "label" or "pb_portrait") &&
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
                tip.Text = TextObjects.Create(_partyScene, 32);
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
            else if (tip.Model != model || tip.Font != font || !label.SequenceEqual(tip.Label))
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
            if (tip.Text.IsNull || !tip.Scene.IsNull || width < 1 || height < 1 || screenW < 1 || screenH < 1 ||
                !bubble.StartsWith("pnl_bubble", StringComparison.Ordinal))
                throw new InvalidDataException("Invalid tooltip or viewport.");
            nint scene = CreateScene("sceneGUI_" + bubble.ToUpperInvariant());
            tip.Scene = Facade.SceneId(scene);
            tip.Camera = CreateSceneCamera(scene, bubble, false);
            DbCamera.SetViewAngle(tip.Camera, 0);
            DbCamera.SetOrientation(tip.Camera, Quaternion.Identity);
            DbCamera.SetViewPort(tip.Camera, 0, 0, screenW, screenH);
            DbCamera.SetPosition(tip.Camera, new Vector3(-x * TextObjects.UnitPerPixel,
                (y - screenH) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[tip.Camera.Index]);
            tip.Art = PartyControl(bubble, tip.Scene);
            if (!DbScene.Leave(_partyScene, tip.Text)) throw new InvalidOperationException("Missing tooltip text.");
            DbScene.Join(tip.Scene, tip.Text);
            TextSlots.SetMaxWidth(tip.Text, width * TextObjects.UnitPerPixel);
            TextSlots.SetMaxHeight(tip.Text, height * TextObjects.UnitPerPixel);
            TextSlots.SetText(tip.Text, tip.Label);
            if (SceneDb.ObjScene[tip.Text.Index] != tip.Scene || DbScene.Members(_partyScene).IndexOf(tip.Text) >= 0)
                throw new InvalidOperationException("CX did not place the tooltip label in its own scene.");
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
            scene = tip.Scene.Value, vertices = doc.QuadVerts, bytes = tip.Label.Length,
            comparison = second.Scene.IsNull ? null : new { scene = second.Scene.Value,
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
            RequestGuiView(tip.Scene, tip.Camera);
        }
    }

    internal void ReleasePartyTip()
    {
        foreach (var tip in _tips)
        {
            if (SceneDb.Objects.Valid(tip.Text)) TextObjects.Destroy(tip.Text);
            if (SceneDb.Objects.Valid(tip.Art)) DestroyModelObject(tip.Art);
            if (SceneDb.Cameras.Valid(tip.Camera)) DestroySceneCamera(tip.Camera);
            if (SceneDb.Scenes.Valid(tip.Scene)) DestroyScene(tip.Scene);
            tip.Text = tip.Art = tip.Camera = tip.Scene = default;
            tip.Model = tip.Font = "";
            tip.Label = [];
        }
    }
}
