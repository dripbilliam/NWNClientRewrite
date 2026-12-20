using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private DbId _scrollBar, _scrollUp, _scrollDown;

    private int ScrollPart(string name) => ScrollPart(_scrollBar, name);

    private static int ScrollPart(DbId scroll, string name)
    {
        int p = DbAnim.PartByName(scroll, name);
        if (p < 0 || SceneDb.PartObj[p] != scroll)
            throw new InvalidDataException($"Missing scrollbar_simple part {name}.");
        return p;
    }

    private Vector3 ScrollHook(string name) => PanelHook(_scrollBar, name);

    // The range owner needs the animated track length before it can supply thumbsize.
    internal float BeginPartyScroll(float sizeTime)
    {
        if (!float.IsFinite(sizeTime) || sizeTime < 0 || !SceneDb.Scenes.Valid(_partyScene) ||
            !SceneDb.Objects.Valid(_partyBacking) || _partyImage.Length == 0)
            throw new InvalidDataException("Invalid party scrollbar size or missing panel.");
        try
        {
            bool admitting = _scrollUp.IsNull || _scrollDown.IsNull;
            if (_scrollBar.IsNull)
                _scrollBar = PartyControl("scrollbar_simple", _partyScene, _partyBacking, "scrollmin");
            SetScrollClip(_scrollBar, "size", sizeTime);
            if (_scrollUp.IsNull) _scrollUp = PartyControl("pb_scrl_up", _partyScene, _scrollBar, "up");
            if (_scrollDown.IsNull) _scrollDown = PartyControl("pb_scrl_down", _partyScene, _scrollBar, "down");
            DbAnim.ComposeFor(_scrollUp);
            DbAnim.ComposeFor(_scrollDown);
            // As in BeginNoteScroll, a new rail can reuse already dirty slots.
            // Fold their current marks before the first same-frame bounds query.
            if (admitting) HitFeed.Fold();
            return PartyScrollBounds("track").W;
        }
        catch { ReleasePartyScroll(); throw; }
    }

    private static void SetScrollClip(DbId obj, string clip, float? sample = null)
    {
        bool playing = DbAnim.GetAnimation(obj, clip, out float current, out float length) != 0;
        float time = sample ?? length;
        if (!float.IsFinite(time) || !float.IsFinite(length) || time < 0 || time > length)
            throw new InvalidDataException($"Invalid party scrollbar clip or sample {clip}/{time}.");
        if (playing && time == current) return;
        int flags = RunFlags.NoReuse | RunFlags.NoFadeIn;
        if (clip == "thumbsize")
        {
            // Only the thumb layers over the rail. Retire its old sample before
            // replacing it, or each page change would keep another add-in run.
            if (playing && DbAnim.PlayAnimation(obj, clip, 0, RunFlags.EndOnly, 0) == 0)
                throw new InvalidOperationException("CX did not release the previous thumb pose.");
            flags |= RunFlags.AddIn;
        }
        if (DbAnim.PlayAnimation(obj, clip, 0, flags, time) == 0)
            throw new InvalidDataException($"CX refused scrollbar animation {clip}.");
        DbAnim.AnimateObject(obj, 0);
    }

    internal unsafe void UpdatePartyScroll(float thumbTime, float offsetPixels, string upClip, string downClip)
    {
        if (!SceneDb.Objects.Valid(_scrollBar) || !SceneDb.Objects.Valid(_scrollUp) ||
            !SceneDb.Objects.Valid(_scrollDown) || SceneDb.ObjScene[_scrollBar.Index] != _partyScene ||
            !float.IsFinite(thumbTime) || thumbTime < 0 || !float.IsFinite(offsetPixels) ||
            offsetPixels < 0 || offsetPixels > PartyScrollBounds("track").W ||
            upClip is not ("up" or "down") || downClip is not ("up" or "down"))
            throw new InvalidDataException("Invalid party scrollbar state.");
        SetScrollClip(_scrollBar, "thumbsize", thumbTime);
        SetScrollClip(_scrollUp, upClip);
        SetScrollClip(_scrollDown, downClip);
        SetScrollOffset(_scrollBar, offsetPixels);
    }

    private static unsafe void SetScrollOffset(DbId scroll, float offsetPixels)
    {
        Vector3 at = PanelHook(scroll, "min") - Vector3.UnitY * (offsetPixels * TextObjects.UnitPerPixel);
        if (Vector3.DistanceSquared(PanelHook(scroll, "thumb"), at) < 1e-12f) return;
        nint shell = Facade.ObjectShell(scroll);
        var position = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 39);
        fixed (byte* thumb = "thumb\0"u8)
            if (position(shell, (nint)thumb, EVec.From(at), EQuat.Identity) == 0)
                throw new InvalidOperationException("CX refused the scrollbar thumb position.");
        DbAnim.ComposeFor(scroll);
    }

    private static (Vector3 Lo, Vector3 Hi) ThumbBounds(DbId scroll)
    {
        // Animmesh broad-phase boxes cover the entire clip. The two rigid
        // end caps delimit the current thumb, even before a GPU upload.
        int top = ScrollPart(scroll, "thumbTop"), bottom = ScrollPart(scroll, "thumbBot");
        TileBuild.Bounds(SceneDb.HitPartBMin[top], SceneDb.HitPartBMax[top],
            SceneDb.PartWorld[top], out var a, out var b);
        TileBuild.Bounds(SceneDb.HitPartBMin[bottom], SceneDb.HitPartBMax[bottom],
            SceneDb.PartWorld[bottom], out var c, out var d);
        return (Vector3.Min(a, c), Vector3.Max(b, d));
    }

    internal Vector4 PartyScrollBounds(string model)
    {
        if (!SceneDb.Objects.Valid(_scrollBar) || !SceneDb.Cameras.Valid(_partyCamera) ||
            SceneDb.ObjScene[_scrollBar.Index] != _partyScene)
            throw new InvalidOperationException("Missing CX party scrollbar.");
        if (model == "track") return PanelBounds(ScrollHook("max"), ScrollHook("min"), model);
        HitFeed.Sync();
        if (model == "thumb")
        {
            var (lo, hi) = ThumbBounds(_scrollBar);
            return PanelBounds(lo, hi, model);
        }
        if (!SceneDb.Objects.Valid(_scrollUp) || !SceneDb.Objects.Valid(_scrollDown) ||
            model is not ("scrollbar_simple" or "pb_scrl_up" or "pb_scrl_down"))
            throw new InvalidDataException($"Invalid party scrollbar control {model}.");
        int upper = _scrollUp.Index, lower = _scrollDown.Index;
        if (model == "pb_scrl_up") lower = upper;
        if (model == "pb_scrl_down") upper = lower;
        return PanelBounds(Vector3.Min(SceneDb.HitObjBMin[upper], SceneDb.HitObjBMin[lower]),
            Vector3.Max(SceneDb.HitObjBMax[upper], SceneDb.HitObjBMax[lower]), model);
    }

    internal string? PickPartyScroll(DbId obj, int part)
    {
        if (obj.IsNull || _scrollBar.IsNull) return null;
        if (obj == _scrollUp) return "pb_scrl_up";
        if (obj == _scrollDown) return "pb_scrl_down";
        if (obj != _scrollBar) return null;
        if ((uint)part >= SceneDb.MaxParts || SceneDb.PartObj[part] != obj)
            throw new InvalidOperationException("Missing CX scrollbar hit part.");
        return SceneDb.PartParent[part] == ScrollPart("thumb") ? "scrollbar_simple:thumb" : "scrollbar_simple";
    }

    internal object? PartyScrollStats
    {
        get
        {
            if (_scrollBar.IsNull) return null;
            DbAnim.GetAnimation(_scrollBar, "size", out float sizeTime, out _);
            DbAnim.GetAnimation(_scrollBar, "thumbsize", out float thumbTime, out _);
            var rect = PartyScrollBounds("thumb");
            return new { up = DbAnim.CurrentAnimation(_scrollUp), down = DbAnim.CurrentAnimation(_scrollDown),
                span = PartyScrollBounds("track").W, sizeTime, thumbTime,
                offsetPixels = (ScrollHook("min").Y - ScrollHook("thumb").Y) / TextObjects.UnitPerPixel,
                thumb = new[] { rect.X, rect.Y, rect.Z, rect.W } };
        }
    }

    internal void ReleasePartyScroll()
    {
        if (SceneDb.Objects.Valid(_scrollDown)) DestroyModelObject(_scrollDown);
        if (SceneDb.Objects.Valid(_scrollUp)) DestroyModelObject(_scrollUp);
        if (SceneDb.Objects.Valid(_scrollBar)) DestroyModelObject(_scrollBar);
        _scrollBar = _scrollUp = _scrollDown = default;
    }

    internal void CheckPartyScroll(VkBackend vk, ExtenderLog log)
    {
        int baseline = DbGui.LastIssued;
        if (!_scrollBar.IsNull || baseline <= 0)
            throw new InvalidOperationException("Expected a clean player panel before the scrollbar.");
        // Two installed pb_pnl_member rows are 132px. The party bar requests
        // a 106px rail and a 50px thumb for two pages of that track.
        const float sizeTime = 103f / 30, thumbTime = 47f / 30;
        float span = BeginPartyScroll(sizeTime);
        DbId scroll = _scrollBar, up = _scrollUp, down = _scrollDown;
        try
        {
            UpdatePartyScroll(thumbTime, 0, "up", "down");
            Draw();
            int drawn = Draw();
            Vector4 track = PartyScrollBounds("track"), thumb = PartyScrollBounds("thumb");
            log.Info($"Party scroll {span} at {track}, thumb={thumb}, draws={baseline}/{drawn}.");
            if (Math.Abs(span - 100) > .01f || Math.Abs(thumb.W - 50) > .01f ||
                Math.Abs(thumb.Y - track.Y) > .01f || drawn <= baseline ||
                SceneDb.ObjAttachTo[scroll.Index] != _partyBacking || SceneDb.ObjAttachTo[up.Index] != scroll ||
                SceneDb.ObjAttachTo[down.Index] != scroll || DbAnim.RunCount(scroll) != 2 ||
                DbAnim.DynRange(ScrollPart("planeBkg")) < 0 || DbAnim.DynRange(ScrollPart("thumbMain")) < 0)
                throw new InvalidDataException("Missing CX party scrollbar attachments or posed geometry.");
            Hit(PartyScrollBounds("pb_scrl_up"), "pb_scrl_up");
            Hit(PartyScrollBounds("pb_scrl_down"), "pb_scrl_down");
            Hit(thumb, "scrollbar_simple:thumb");
            Hit(thumb with { Y = thumb.Y + 50 }, "scrollbar_simple");
            UpdatePartyScroll(37f / 30, 50, "down", "up");
            if (BeginPartyScroll(sizeTime) != span || Draw() != drawn || _scrollBar != scroll ||
                DbAnim.CurrentAnimation(up) != "down" || DbAnim.CurrentAnimation(down) != "up" ||
                DbAnim.RunCount(scroll) != 2)
                throw new InvalidOperationException("CX lost a scrollbar pose during an in-place update.");
            Vector4 moved = PartyScrollBounds("thumb");
            if (Math.Abs(moved.Y - thumb.Y - 50) > .01f || Math.Abs(moved.W - 40) > .01f)
                throw new InvalidDataException($"Invalid moved CX thumb {moved}.");
            Hit(thumb, "scrollbar_simple");
            Hit(moved, "scrollbar_simple:thumb");
            bool refused = false;
            try { UpdatePartyScroll(thumbTime, float.NaN, "up", "down"); }
            catch (InvalidDataException) { refused = true; }
            if (!refused || PartyScrollBounds("thumb") != moved)
                throw new InvalidOperationException("Invalid scrollbar offset changed a live thumb.");
        }
        finally { ReleasePartyScroll(); }
        if (SceneDb.Objects.Valid(scroll) || SceneDb.Objects.Valid(up) || SceneDb.Objects.Valid(down) ||
            PartyScrollStats != null || Draw() != baseline)
            throw new InvalidOperationException("The native panel retained its removed scrollbar.");
        log.Info("Party scrollbar poses, picks and release verified.");

        int Draw()
        {
            var before = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var after = GuiTotals();
            if (after.Submits != before.Submits + 1 || after.Draws - before.Draws != DbGui.LastIssued ||
                vk.HostFrameHeld || vk.Presents != 0 || vk.Faults != 0 || AlloyGate.Failed)
                throw new InvalidOperationException("CX did not submit the party scrollbar view.");
            return DbGui.LastIssued;
        }

        void Hit(Vector4 rect, string expected)
        {
            int c = _partyCamera.Index;
            int x = (int)(SceneDb.CamViewX[c] + rect.X + rect.Z / 2);
            int y = (int)(SceneDb.CamViewY[c] + SceneDb.CamViewH[c] - rect.Y - rect.W / 2);
            string hit = PickPartyModel(x, y);
            if (hit != expected)
                throw new InvalidOperationException($"Party scrollbar pick {x},{y} returned {hit}, expected {expected}.");
        }
    }
}
