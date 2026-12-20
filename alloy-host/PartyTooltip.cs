using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea PartyTipOwner(int generation, long owner)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation ||
            !area.HasPlayerPanel(owner))
            throw new InvalidOperationException("Stale party tooltip owner.");
        return area;
    }

    [UnmanagedCallersOnly]
    public static int MeasurePartyTip(int generation, long owner, byte* model, byte* label, byte* font,
                                      int width, float* result)
    {
        try
        {
            var area = PartyTipOwner(generation, owner);
            if (result == null) throw new ArgumentNullException(nameof(result));
            var (height, lines, overflow) = area.MeasurePartyTip(Text(model), Text(label), Text(font), width);
            result[0] = height;
            result[1] = lines;
            result[2] = overflow ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyTip(int generation, long owner, byte* bubble, int x, int y,
                               int width, int height, int screenW, int screenH)
    {
        try
        {
            var area = PartyTipOwner(generation, owner);
            string name = Text(bubble);
            if (name.Length == 0) area.ReleasePartyTip();
            else area.PlacePartyTip(name, x, y, width, height, screenW, screenH);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _tipText, _tipScene, _tipCamera, _tipArt;
    private string _tipModel = "", _tipFont = "";
    private string _tipContent = "";
    private byte[] _tipLabel = [];

    internal (float Height, int Lines, bool Overflow) MeasurePartyTip(string model, string label, string font, int width)
    {
        if (_partyScene.IsNull || width <= 0 || label.Length == 0 || font.Length == 0 ||
            model != "pb_portrait" && !_partyButtons.ContainsKey(model))
            throw new InvalidDataException("Missing tooltip control or text.");
        if (!_tipScene.IsNull) ReleasePartyTip();
        try
        {
            // CX's StringGob consumes the same single-byte character indices
            // as its native font bake. Never silently replace unknown glyphs.
            int invalid = label.AsSpan().IndexOfAnyExceptInRange((char)1, (char)255);
            if (invalid >= 0) throw new InvalidDataException("Party tooltip needs the active game code page.");
            if (_tipText.IsNull)
            {
                _tipText = TextObjects.Create(_partyScene, 32);
                if (_tipText.IsNull) throw new InvalidOperationException("CX refused a tooltip label.");
                TextSlots.SetTextWrapping(_tipText, true);
                TextSlots.SetAlignment(_tipText, .5f);
                TextSlots.SetAlignmentVertical(_tipText, .5f);
                if (TextSlots.SetFont(_tipText, font) < 0)
                    throw new InvalidDataException($"Missing tooltip font {font}.");
                _tipModel = model;
                _tipFont = font;
                _tipContent = label;
                _tipLabel = Encoding.Latin1.GetBytes(label);
            }
            else if (_tipModel != model || _tipFont != font || label != _tipContent)
                throw new InvalidOperationException("Tooltip changed during native layout.");
            TextSlots.SetMaxWidth(_tipText, width * TextObjects.UnitPerPixel);
            bool overflow = TextSlots.SetText(_tipText, _tipLabel);
            var doc = TextObjects.Of(_tipText)!;
            if (doc.LineCount == 0 || !(doc.FontHeight > 0))
                throw new InvalidOperationException("CX did not lay out the party tooltip.");
            return (doc.FontHeight, doc.LineCount, overflow);
        }
        catch { ReleasePartyTip(); throw; }
    }

    internal void PlacePartyTip(string bubble, int x, int y, int width, int height, int screenW, int screenH)
    {
        try
        {
            if (_tipText.IsNull || !_tipScene.IsNull || width < 1 || height < 1 || screenW < 1 || screenH < 1 ||
                !bubble.StartsWith("pnl_bubble", StringComparison.Ordinal))
                throw new InvalidDataException("Invalid party tooltip or viewport.");
            nint scene = CreateScene("sceneGUI_" + bubble.ToUpperInvariant());
            _tipScene = Facade.SceneId(scene);
            _tipCamera = CreateSceneCamera(scene, bubble, false);
            DbCamera.SetViewAngle(_tipCamera, 0);
            DbCamera.SetOrientation(_tipCamera, Quaternion.Identity);
            DbCamera.SetViewPort(_tipCamera, 0, 0, screenW, screenH);
            DbCamera.SetPosition(_tipCamera, new Vector3(-x * TextObjects.UnitPerPixel,
                (y - screenH) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_tipCamera.Index]);
            _tipArt = PartyControl(bubble, _tipScene);
            if (!DbScene.Leave(_partyScene, _tipText)) throw new InvalidOperationException("Missing party tooltip text.");
            DbScene.Join(_tipScene, _tipText);
            TextSlots.SetMaxWidth(_tipText, width * TextObjects.UnitPerPixel);
            TextSlots.SetMaxHeight(_tipText, height * TextObjects.UnitPerPixel);
            TextSlots.SetText(_tipText, _tipLabel);
            if (SceneDb.ObjScene[_tipText.Index] != _tipScene || DbScene.Members(_partyScene).IndexOf(_tipText) >= 0)
                throw new InvalidOperationException("CX did not place the tooltip label in its own scene.");
        }
        catch { ReleasePartyTip(); throw; }
    }

    private object? PartyTipStats()
    {
        if (_tipScene.IsNull) return null;
        var doc = TextObjects.Of(_tipText)!;
        uint atlas = doc.Font?.Atlas ?? 0;
        return new { model = _tipModel, bubble = SceneDb.ObjModel[_tipArt.Index]!.Name,
            scene = _tipScene.Value, vertices = doc.QuadVerts,
            atlas = atlas != 0 && !TextAtlas.VkImage((int)atlas).IsNull, issued = DbGui.LastIssued };
    }

    private unsafe void RequestPartyTipView()
    {
        if (_tipText.IsNull) return;
        if (!SceneDb.Scenes.Valid(_tipScene) || !SceneDb.Cameras.Valid(_tipCamera) ||
            !SceneDb.Objects.Valid(_tipArt) || !SceneDb.Objects.Valid(_tipText) ||
            SceneDb.ObjScene[_tipText.Index] != _tipScene || SceneDb.ObjScene[_tipArt.Index] != _tipScene)
            throw new InvalidOperationException("Party tooltip is missing its CX scene or controls.");
        nint view = SceneDb.CamFacade[_tipCamera.Index];
        if (view == 0 || Facade.CameraId(view) != _tipCamera)
            throw new InvalidOperationException("Missing CX tooltip camera.");
        ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(view);
        var frame = RenderSnapshot.Building;
        if (frame.ViewCount != 3 || DbFeed.ViewCount != 3 || frame.Views[2].World || frame.Views[2].Perspective ||
            frame.Views[2].Scene != _tipScene || frame.Views[2].Camera != _tipCamera)
            throw new InvalidOperationException("CX refused the tooltip view.");
    }

    internal void ReleasePartyTip()
    {
        if (SceneDb.Objects.Valid(_tipText)) TextObjects.Destroy(_tipText);
        if (SceneDb.Objects.Valid(_tipArt)) DestroyModelObject(_tipArt);
        if (SceneDb.Cameras.Valid(_tipCamera)) DestroySceneCamera(_tipCamera);
        if (SceneDb.Scenes.Valid(_tipScene)) DestroyScene(_tipScene);
        _tipText = _tipArt = _tipCamera = _tipScene = default;
        _tipModel = _tipFont = _tipContent = "";
        _tipLabel = [];
    }
}
