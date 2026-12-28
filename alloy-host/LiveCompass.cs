using System.Numerics;
using System.Runtime.InteropServices;
using CX.Services.Quickbar;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int HudCompass(int generation, long owner, int show, int width, byte* font)
    {
        try
        {
            var area = QuickbarOwner(generation, owner);
#if NWNANALOG_STANDALONE
            if (InputBit(show) && QuickbarService.StandaloneCompass())
#else
            if (InputBit(show) && QuickbarService.StandaloneCompass(QuickbarKnobs.Compass.V))
#endif
                area.ShowCompass(width, Text(font));
            else
                area.ReleaseCompass();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _compassScene, _compassCamera, _compassPanel, _compassDial, _compassText;
    private static readonly string[] CompassDirections = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];
    private int _compassDegrees = -1;
    private bool _compassRequested;
    private float _compassPeriod;
    private int _compassViews;
    private int _compassRight;

    internal object? CompassStats
    {
        get
        {
            if (_compassScene.IsNull) return null;
            DbAnim.GetAnimation(_compassDial, "angle", out float time, out float length);
            var doc = TextObjects.Of(_compassText)!;
            return new
            {
                owner = _partyOwner, scene = _compassScene.Value, camera = _compassCamera.Value,
                requests = _compassViews, time, length,
                issued = !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && _compassRequested && _mapScene.IsNull && _noteScene.IsNull && _tipScene.IsNull
                    ? _lastPartyIssued : null,
                heading = _compassRequested ? CompassCaption(doc) : null, vertices = doc.QuadVerts,
                x = SceneDb.CamViewX[_compassCamera.Index], runs = DbAnim.RunCount(_compassDial),
                width = SceneDb.CamViewW[_compassCamera.Index], height = SceneDb.CamViewH[_compassCamera.Index],
                attached = SceneDb.ObjAttachTo[_compassDial.Index] == _compassPanel
            };
        }
    }

    // The panel and dial are separate installed Aurora models. The panel
    // supplies the attachment and the dial's own angle track turns the needle.
    internal void ShowCompass(int right, string font)
    {
        if (right <= 0 || string.IsNullOrWhiteSpace(font) || _partyScene.IsNull || !GuiPass.Capturing)
            throw new InvalidOperationException("A compass requires an active player viewport.");
        if (_compassRight == right && !_compassScene.IsNull && TextSlots.GetFontName(_compassText) == font) return;
        try
        {
            if (_compassScene.IsNull)
            {
                (_compassScene, _compassCamera) = MapScene("Viewport_Compass");
                _compassPanel = PartyControl("pnl_compass", _compassScene);
                _compassDial = PartyControl("ctl_compass", _compassScene, _compassPanel, "compass");
                DbAnim.GetAnimation(_compassDial, "angle", out _, out _compassPeriod);
                if (!float.IsFinite(_compassPeriod) || _compassPeriod <= 0 || DbAnim.PartByName(_compassDial, "cmp_pointer") < 0)
                    throw new InvalidDataException("Missing installed compass pointer or angle track.");
                _compassText = TextObjects.Create(_compassScene, 1);
                if (_compassText.IsNull) throw new InvalidDataException("CX refused the heading label.");
                TextSlots.SetAlignment(_compassText, .5f);
            }
            if (TextSlots.GetFontName(_compassText) != font && TextSlots.SetFont(_compassText, font) < 0)
                throw new InvalidDataException($"Missing compass font {font}.");
            HitFeed.Sync();
            Vector3 low = SceneDb.HitObjBMin[_compassPanel.Index], high = SceneDb.HitObjBMax[_compassPanel.Index];
            int w = (int)MathF.Round((high.X - low.X) / TextObjects.UnitPerPixel);
            int h = (int)MathF.Round((high.Y - low.Y) / TextObjects.UnitPerPixel);
            if (w < 1 || h < 1) throw new InvalidDataException("Empty compass panel bounds.");
            // The client also shows a direction and degree reading. Reserve one
            // line above the authored model using CX's active font metrics.
            float line = TextObjects.Of(_compassText)!.Font!.FontHeight;
            TextSlots.SetPosition(_compassText, new(low.X, high.Y + line, 0));
            TextSlots.SetMaxWidth(_compassText, high.X - low.X);
            TextSlots.SetMaxHeight(_compassText, line);
            _compassDegrees = -1;
            DbCamera.SetViewPort(_compassCamera, right - w, 0, w, h + (int)MathF.Ceiling(line / TextObjects.UnitPerPixel));
            DbCamera.SetPosition(_compassCamera, new(low.X, low.Y, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_compassCamera.Index]);
            _compassRight = right;
        }
        catch { ReleaseCompass(); throw; }
    }

    private static string CompassCaption(TextDoc doc) => doc.LineCount == 0 ? "" :
        PanelTextString(doc.Lines[0].Bytes.AsSpan(0, doc.Lines[0].VisibleLength));

    private void RequestCompassView()
    {
        _compassRequested = false;
        if (_compassScene.IsNull) return;
        if (!SceneDb.Objects.Valid(_compassPanel) || !SceneDb.Objects.Valid(_compassDial) ||
            !SceneDb.Objects.Valid(_compassText) || SceneDb.ObjScene[_compassText.Index] != _compassScene ||
            SceneDb.ObjScene[_compassPanel.Index] != _compassScene ||
            SceneDb.ObjAttachTo[_compassDial.Index] != _compassPanel)
            throw new InvalidOperationException("Compass lost its native attachment.");
        // The game bearing is clockwise. CX camera yaw is positive toward west.
        var forward = DbCamera.Forward(Camera);
        if (new Vector2(forward.X, forward.Y).LengthSquared() <= .000001f) return;
        float bearing = -BehaviorMath.YawOf(forward);
        if (bearing < 0) bearing += 360f;
        SetScrollClip(_compassDial, "angle", _compassPeriod * (bearing / 360f));
        int degrees = BehaviorMath.Round(bearing) % 360;
        if (degrees != _compassDegrees)
        {
            string direction = CompassDirections[BehaviorMath.Round(degrees / 45f) % CompassDirections.Length];
            // On East Asian code pages ° takes two bytes. A CX font covers single bytes only.
            string unit = WindowInputs.HasGameByte('°') ? "°" : "";
            TextSlots.SetText(_compassText, PanelTextBytes($"{direction} {degrees:000}{unit}"));
            _compassDegrees = degrees;
        }
        RequestGuiView(_compassScene, _compassCamera);
        _compassRequested = true;
        ++_compassViews;
    }

    internal void ReleaseCompass()
    {
        if (SceneDb.Objects.Valid(_compassText)) TextObjects.Destroy(_compassText);
        if (SceneDb.Objects.Valid(_compassDial)) DestroyModelObject(_compassDial);
        if (SceneDb.Objects.Valid(_compassPanel)) DestroyModelObject(_compassPanel);
        if (SceneDb.Cameras.Valid(_compassCamera)) DestroySceneCamera(_compassCamera);
        if (SceneDb.Scenes.Valid(_compassScene)) DestroyScene(_compassScene);
        _compassScene = _compassCamera = _compassDial = _compassPanel = _compassText = default;
        _compassDegrees = -1;
        _compassRequested = false;
        _compassPeriod = 0;
        _compassRight = _compassViews = 0;
    }

    private void CheckCompass(VkBackend vk, ExtenderLog log, int width)
    {
        long Draw(Quaternion orientation)
        {
            var before = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), orientation, 40);
            var after = GuiTotals();
            if (after.Submits != before.Submits + 1 || vk.HostFrameHeld || vk.Faults != 0 || AlloyGate.Failed)
                throw new InvalidOperationException("CX compass GUI submission failed.");
            return after.Draws - before.Draws;
        }

        const string font = "ttf fnt_default 14";
#if NWNANALOG_STANDALONE
        QuickbarTrial.CheckCompassSetting();
#else
        bool saved = QuickbarKnobs.Compass.V;
        try
        {
            if (QuickbarService.StandaloneCompass(false) || !QuickbarService.StandaloneCompass(true) ||
                !QuickbarService.StandaloneCompass(true) || QuickbarService.StandaloneCompass(false))
                throw new InvalidDataException("CX did not apply the standalone compass setting.");
        }
        finally { QuickbarService.StandaloneCompass(saved); }
#endif
        bool refused = false;
        try { ShowCompass(0, font); }
        catch (InvalidOperationException) { refused = true; }
        if (!refused || !_compassScene.IsNull) throw new InvalidOperationException("Admitted an invalid compass viewport.");
        refused = false;
        try { ShowCompass(width, "ttf fnt_nohud 14"); }
        catch (InvalidDataException error) when (error.Message.Contains("Missing compass font")) { refused = true; }
        if (!refused || !_compassScene.IsNull || !_compassDial.IsNull || !_compassText.IsNull)
            throw new InvalidOperationException("Invalid font left a partially admitted compass.");
        long baseline = Draw(Quaternion.Identity);
        ShowCompass(width, font);
        var scene = _compassScene;
        var camera = _compassCamera;
        var dial = _compassDial;
        var panel = _compassPanel;
        var needle = DbAnim.PartByName(dial, "cmp_pointer");
        var text = _compassText;
        var doc = TextObjects.Of(text)!;
        try
        {
            if (SceneDb.CamViewW[camera.Index] != 80 || SceneDb.CamViewH[camera.Index] != 75 + (int)MathF.Ceiling(doc.Font!.FontHeight / TextObjects.UnitPerPixel) || _compassPeriod != 12f)
                throw new InvalidDataException($"Unexpected installed compass panel {CompassStats}.");
            if (Draw(Quaternion.Identity) != baseline || _compassRequested)
                throw new InvalidDataException("A vertical camera has no compass bearing.");
            var matrices = new HashSet<Matrix4x4>();
            string[] captions = ["N 000°", "NE 045°", "E 090°", "SE 135°", "S 180°", "SW 225°", "W 270°", "NW 315°"];
            for (int n = 0; n < 16; n++)
            {
                Quaternion yaw = Quaternion.CreateFromAxisAngle(Vector3.UnitZ, -(n % 8) * (MathF.PI / 4));
                Quaternion pitch = Quaternion.CreateFromAxisAngle(Vector3.UnitX, MathF.PI / 4);
                int right = width - 10 * (n % 2);
                ShowCompass(right, font);
                long drawn = Draw(yaw * pitch);
                DbAnim.GetAnimation(dial, "angle", out float time, out _);
                if (drawn <= baseline || _compassCamera != camera || _compassScene != scene ||
                    SceneDb.ObjAttachTo[dial.Index] != panel || DbAnim.RunCount(dial) != 1 ||
                    MathF.Abs(time - 1.5f * (n % 8)) > .001f || SceneDb.CamViewX[camera.Index] != right - 80 ||
                    CompassCaption(doc) != captions[n % 8] || doc.QuadVerts <= 0 || _compassText != text)
                    throw new InvalidOperationException($"Compass sample {n} rejected {drawn}/{baseline} {CompassStats}.");
                matrices.Add(SceneDb.PartWorld[needle]);
            }
            long repeated = Draw(Quaternion.CreateFromAxisAngle(Vector3.UnitX, MathF.PI / 4));
            if (repeated - baseline != DbGui.LastIssued || CompassCaption(doc) != captions[0])
                throw new InvalidDataException($"Compass draws {repeated}/{baseline} disagree with {CompassStats}.");
            foreach (string part in new[] { "Box01", "cmp_pointer" })
            {
                int p = DbAnim.PartByName(dial, part);
                if (p < 0 || SceneDb.PartRecipe[p] < 0 || !TexRegistry.Resident(SceneDb.PartTex(p, 0)) ||
                    TexRegistry.ResrefOf(SceneDb.PartTex(p, 0)) != "gui_compass3")
                    throw new InvalidDataException($"Compass mesh {part} lost its installed texture or recipe.");
            }
            if (DbGui.LastIssued < 4 || TextAtlas.VkImage((int)doc.Font!.Atlas).IsNull)
                throw new InvalidDataException($"Incomplete compass submission {CompassStats}.");
            if (matrices.Count < 8) throw new InvalidDataException("Compass needle did not follow the world camera.");
        }
        finally { ReleaseCompass(); }
        if (SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) || SceneDb.Objects.Valid(dial) ||
            SceneDb.Objects.Valid(panel) || SceneDb.Objects.Valid(text) || Draw(Quaternion.Identity) != baseline)
            throw new InvalidOperationException("Compass survived release.");
        log.Info("Installed CX compass verified: 80x75 model, eight headings twice, text, angle run, resident meshes, native GUI submissions and release.");
    }

    private void CheckCompassRetirement(VkBackend vk, int width)
    {
        ShowCompass(width, "ttf fnt_default_hr 16");
        TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18),
            Quaternion.CreateFromAxisAngle(Vector3.UnitX, MathF.PI / 4), 40);
        var scene = _compassScene;
        var camera = _compassCamera;
        var panel = _compassPanel;
        var dial = _compassDial;
        var text = _compassText;
        if (!_compassRequested || DbGui.LastIssued < 3 || vk.HostFrameHeld || vk.Faults != 0 || AlloyGate.Failed)
            throw new InvalidDataException("Compass did not return before HUD retirement.");
        RetirePartyPanel();
        if (SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) || SceneDb.Objects.Valid(panel) ||
            SceneDb.Objects.Valid(dial) || SceneDb.Objects.Valid(text) || CompassStats != null)
            throw new InvalidDataException("Compass survived the player HUD.");
    }
}
