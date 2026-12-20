using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpRow(int generation, int view, int index, long playerId, int ownLikes, int incomingLikes,
        int member, int reaction, byte* name, byte* attitude, byte* reactionLabel)
    {
        try
        {
            PvpArea(generation, view).AddPvpRow(index, playerId, InputBit(ownLikes), InputBit(incomingLikes),
                InputBit(member), checked((byte)reaction), Text(name), Text(attitude), Text(reactionLabel));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpRows(int generation, int view, int count, int top, int selected, int pressed,
        int hover, int locked, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            PvpArea(generation, view).ShowPvpRows(count, top, selected, pressed, hover, InputBit(locked))
                .CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpSpan(int generation, int view, double time, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = PvpArea(generation, view).BeginPvpScroll((float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpScroll(int generation, int view, double time, double offset, byte* up, byte* down)
    {
        try
        {
            PvpArea(generation, view).SetPvpScroll((float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private sealed class PvpRowOwner(uint playerId, bool ownLikes, bool incomingLikes, bool member, byte reaction)
    {
        internal readonly uint PlayerId = playerId;
        internal readonly bool OwnLikes = ownLikes, IncomingLikes = incomingLikes, Member = member;
        internal readonly byte Reaction = reaction;
        internal DbId Button, Attitude, Name, AttitudeText, ReactionText;

        internal void Release()
        {
            if (SceneDb.Objects.Valid(ReactionText)) TextObjects.Destroy(ReactionText);
            if (SceneDb.Objects.Valid(AttitudeText)) TextObjects.Destroy(AttitudeText);
            if (SceneDb.Objects.Valid(Name)) TextObjects.Destroy(Name);
            if (SceneDb.Objects.Valid(Attitude)) DestroyModelObject(Attitude);
            if (SceneDb.Objects.Valid(Button)) DestroyModelObject(Button);
        }
    }

    private const string PvpRowModel = "ctl_ig_btn_pvp";
    private readonly List<PvpRowOwner> _pvpRows = [];
    private readonly SheetRail _pvpRail = new();
    private DbId _pvpRowScene, _pvpRowCamera;
    private int _pvpRowHeight, _pvpRowTop, _pvpRowStep;
    private bool _pvpRowsReady;

    private void EnsurePvpRows()
    {
        if (!SceneDb.Objects.Valid(_pvpList) || SceneDb.ObjScene[_pvpList.Index] != _pvpScene)
            throw new InvalidOperationException("Missing CX player list.");
        if (_pvpRowScene.IsNull)
            (_pvpRowScene, _pvpRowCamera) = MapScene(PvpRowModel);
        if (!SceneDb.Scenes.Valid(_pvpRowScene) || !SceneDb.Cameras.Valid(_pvpRowCamera) ||
            SceneDb.CamScene[_pvpRowCamera.Index] != _pvpRowScene)
            throw new InvalidOperationException("Stale CX player list camera.");
    }

    private DbId PvpRowLabel(DbId parent, string hook, string caption, Vector3 color)
    {
        DbId label = TextObjects.Create(_pvpRowScene, 1);
        if (label.IsNull) throw new InvalidOperationException("CX refused a player list caption.");
        try
        {
            if (TextSlots.SetFont(label, "fnt_galahad14") < 0)
                throw new InvalidDataException("Missing CX player list font.");
            if (hook == "text0")
            {
                if (TextSlots.AttachCornersToObjects(label, parent, hook, "text1") == 0 ||
                    TextObjects.Of(label) is not { MaxWidth: > 0, MaxHeight: > 0 })
                    throw new InvalidDataException("Invalid CX player name hooks.");
            }
            else
            {
                // These two captions have one anchor each. The reaction is
                // right aligned at its hook, the attitude starts at its hook.
                bool right = hook == "reaction";
                const float unit = TextObjects.UnitPerPixel;
                float width = (right ? 80 : 55) * unit, height = (right ? 29 : 25) * unit;
                TextSlots.AttachToPart(label, parent, SheetPart(parent, hook), 1);
                if (TextSlots.SetPositionOffset(label, new(right ? -width : 0, height * .5f, 0)) == 0)
                    throw new InvalidDataException($"CX refused the player list {hook} attachment.");
                TextSlots.SetMaxWidth(label, width);
                TextSlots.SetMaxHeight(label, height);
            }
            TextSlots.SetAlignment(label, hook == "reaction" ? 1 : 0);
            TextSlots.SetAlignmentVertical(label, .5f);
            TextSlots.SetTextWrapping(label, false);
            TextSlots.SetColorDefault(label, color.X, color.Y, color.Z, 1);
            byte[] bytes = PanelTextBytes(caption);
            TextSlots.SetText(label, bytes);
            TextSlots.RefreshDisplay(label);
            if (!EditSelect.Joined(TextObjects.Of(label)!).SequenceEqual(bytes))
                throw new InvalidDataException($"Incomplete CX player list {hook} caption.");
            DbAnim.ComposeFor(label);
            return label;
        }
        catch { TextObjects.Destroy(label); throw; }
    }

    internal void AddPvpRow(int index, long playerId, bool ownLikes, bool incomingLikes, bool member,
        byte reaction, string name, string attitude, string reactionLabel)
    {
        if (_pvpPlaced || index != _pvpRows.Count || playerId is < 0 or >= 0xfffffffe ||
            _pvpRows.Any(r => r.PlayerId == playerId) || string.IsNullOrWhiteSpace(attitude) ||
            string.IsNullOrWhiteSpace(reactionLabel))
            throw new InvalidDataException($"Invalid or repeated player list row {index}/{playerId}.");
        EnsurePvpRows();
        var row = new PvpRowOwner((uint)playerId, ownLikes, incomingLikes, member, reaction);
        try
        {
            if (index == 0)
            {
                row.Button = PartyControl(PvpRowModel, _pvpScene, _pvpList, "listitem");
                ObjectSlots.JoinScene(row.Button, Facade.ObjectShell(row.Button), _pvpRowScene,
                    SceneDb.SceneFacade[_pvpRowScene.Index]);
            }
            else if (index % SheetRowChain == 0)
            {
                DbAnim.PartGetWorld(SheetPart(_pvpRows[^1].Button, "next"), out var position, out var rotation);
                row.Button = PartyControl(PvpRowModel, _pvpRowScene);
                MapPose(row.Button, position, rotation);
            }
            else row.Button = PartyControl(PvpRowModel, _pvpRowScene, _pvpRows[^1].Button, "next");
            SetScrollClip(row.Button, "uncheckedup");
            string icon = incomingLikes ? "gui_ig_happyface" : "gui_ig_madface";
            if (ObjectTex.Replace(row.Button, "gui_replace01", icon, kind: TexKind.Plain) != 1 ||
                !SheetImage(SheetPart(row.Button, "plane38")).Equals(icon, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Missing CX attitude icon {icon}.");
            row.Attitude = PartyControl("ctl_ig_btn_attit", _pvpRowScene, row.Button, "attitudebutton");
            SetScrollClip(row.Attitude, member ? "disabled" : ownLikes ? "uncheckedup" : "checkedup");
            row.Name = PvpRowLabel(row.Button, "text0", name, Vector3.One);
            row.AttitudeText = PvpRowLabel(row.Attitude, "text", attitude, Vector3.One);
            Vector3 color = reaction switch
            {
                0 => new(.26f, .29f, .8f), 1 => new(.16f, .59f, .06f), 2 => new(.83f, .14f, .09f), _ => new(.5f)
            };
            row.ReactionText = PvpRowLabel(row.Button, "reaction", reactionLabel, color);
            _pvpRows.Add(row);
        }
        catch { row.Release(); throw; }
    }

    private int PvpRowStep()
    {
        float delta;
        if (_pvpRows.Count != 0)
        {
            DbId button = _pvpRows[0].Button;
            delta = SceneDb.ObjWorld[button.Index].Translation.Y - PanelHook(button, "next").Y;
        }
        else
        {
            // An empty server roster still has the original scroll increment.
            // Read the installed hook without creating an undisclosed player.
            var model = ModelCache.Acquire(PvpRowModel) ?? throw new InvalidDataException("Missing CX player row model.");
            try
            {
                int next = model.Find("next");
                if (next < 0) throw new InvalidDataException("Missing player list next hook.");
                delta = -DbAnim.RestWorld(model, next).Translation.Y;
            }
            finally { ModelCache.Release(model); }
        }
        int pixels = checked((int)MathF.Round(delta / TextObjects.UnitPerPixel));
        if (pixels <= 0) throw new InvalidDataException("Invalid CX player list row step.");
        return pixels;
    }

    private void PlacePvpRows(int x, int y)
    {
        EnsurePvpRows();
        _pvpRowsReady = false;
        Vector4 rect = PvpRowBounds(16);
        int left = checked(x + (int)MathF.Round(rect.X));
        int lower = checked(y + (int)_pvpExtent.W - (int)MathF.Round(rect.Y + rect.W));
        _pvpRowHeight = (int)MathF.Round(rect.W);
        if (_pvpRowStep == 0) _pvpRowStep = PvpRowStep();
        DbCamera.SetViewPort(_pvpRowCamera, left, lower, (int)MathF.Round(rect.Z), _pvpRowHeight);
        if (!_pvpPlaced) HitFeed.Fold();
    }

    private int PvpRowExtent()
    {
        if (_pvpRows.Count == 0) return 0;
        HitFeed.Sync();
        int last = _pvpRows[^1].Button.Index;
        float height = PanelHook(_pvpList, "top").Y - SceneDb.HitObjBMin[last].Y;
        int pixels = checked((int)MathF.Round(height / TextObjects.UnitPerPixel));
        if (pixels <= 0) throw new InvalidDataException("Invalid CX player list height.");
        return pixels;
    }

    internal Vector4 ShowPvpRows(int count, int top, int selected, int pressed, int hover, bool locked)
    {
        bool Slot(int slot) => slot == -1 || slot >= 32 && (slot - 32) / 2 < count;
        if (!_pvpPlaced || count != _pvpRows.Count || _pvpRowHeight <= 0 || top < 0 ||
            selected < -1 || selected >= count || !Slot(pressed) || !Slot(hover))
            throw new InvalidDataException("Invalid player list count, selection or pointer state.");
        for (int i = 0; i < count; ++i)
        {
            var row = _pvpRows[i];
            int slot = 32 + 2 * i;
            // ctl_ig_btn_pvp has no hover clips. Its attitude button does.
            string clip = selected == i ? (pressed == slot ? "checkeddown" : "checkedup")
                                        : (pressed == slot ? "uncheckeddown" : "uncheckedup");
            string attitude = locked || row.Member ? "disabled" :
                pressed == slot + 1 ? (row.OwnLikes ? "uncheckeddown" : "checkeddown") :
                hover == slot + 1 ? (row.OwnLikes ? "hilite" : "checkedhilite") :
                row.OwnLikes ? "uncheckedup" : "checkedup";
            if (DbAnim.CurrentAnimation(row.Button) != clip) SetScrollClip(row.Button, clip);
            if (DbAnim.CurrentAnimation(row.Attitude) != attitude) SetScrollClip(row.Attitude, attitude);
        }
        int total = PvpRowExtent();
        int accepted = Math.Clamp(top, 0, Math.Max(0, total - _pvpRowHeight));
        if (!_pvpRowsReady || accepted != _pvpRowTop)
        {
            Vector3 bottom = PanelHook(_pvpList, "bottom");
            DbCamera.SetPosition(_pvpRowCamera, new(bottom.X, bottom.Y - accepted * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_pvpRowCamera.Index]);
        }
        _pvpRowTop = accepted;
        _pvpRowsReady = true;
        return new(total, accepted, _pvpRowStep, _pvpRowHeight);
    }

    private void RequirePvpRows()
    {
        if (!_pvpPlaced || !_pvpRowsReady || !SceneDb.Scenes.Valid(_pvpRowScene) ||
            !SceneDb.Cameras.Valid(_pvpRowCamera) || SceneDb.CamScene[_pvpRowCamera.Index] != _pvpRowScene)
            throw new InvalidOperationException("Player list is not published.");
    }

    internal float BeginPvpScroll(float time)
    {
        RequirePvpRows();
        return _pvpRail.Begin(_pvpScene, _pvpList, time);
    }

    internal void SetPvpScroll(float time, float offset, string up, string down)
    {
        RequirePvpRows();
        _pvpRail.Set(time, offset, up, down);
    }

    private Vector4 PvpRowBounds(int slot)
    {
        Vector4 box;
        if (slot == 16) box = SheetBox(PanelHook(_pvpList, "bottom"), PanelHook(_pvpList, "top"));
        else
        {
            RequirePvpRows();
            if (slot is >= 17 and <= 22) box = _pvpRail.Bounds(_pvpList, slot - 17);
            else
            {
                if (slot < 32 || (slot - 32) / 2 >= _pvpRows.Count)
                    throw new ArgumentOutOfRangeException(nameof(slot));
                var row = _pvpRows[(slot - 32) / 2];
                int o = ((slot & 1) == 0 ? row.Button : row.Attitude).Index;
                HitFeed.Sync();
                box = SheetBox(SceneDb.HitObjBMin[o], SceneDb.HitObjBMax[o]);
                box.Y -= _pvpRowTop;
            }
        }
        box.X -= _pvpExtent.X;
        box.Y -= _pvpExtent.Y;
        return box;
    }

    private int PickPvpRow(int x, int y, DbId hit, int part)
    {
        if (!_pvpPlaced || !_pvpRowsReady || _pvpPresents == 0) return -1;
        int rail = _pvpRail.Pick(hit, part);
        if (rail >= 0) return 18 + rail;
        DbId obj = CastPanel(_pvpRowScene, _pvpRowCamera, x, y, out _);
        if (obj.IsNull)
        {
            SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
            GuiUpscale.Ask(_pvpRowCamera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
            return DbCamera.PickSegment(_pvpRowCamera, x, y, vx, vy, vw, vh, in up, out _, out _) ? 16 : -1;
        }
        for (int i = 0; i < _pvpRows.Count; ++i)
        {
            var row = _pvpRows[i];
            if (obj == row.Attitude || obj == row.AttitudeText) return 33 + 2 * i;
            if (obj == row.Button || obj == row.Name || obj == row.ReactionText) return 32 + 2 * i;
        }
        throw new InvalidOperationException($"Unowned CX player list hit {obj}.");
    }

    private void RequestPvpRows()
    {
        RequirePvpRows();
        for (int i = 0; i < _pvpRows.Count; ++i)
        {
            var row = _pvpRows[i];
            DbId parent = i == 0 ? _pvpList : i % SheetRowChain == 0 ? default : _pvpRows[i - 1].Button;
            if (!Attached(row.Button, parent) || !Attached(row.Name, row.Button) || !Attached(row.Attitude, row.Button) ||
                !Attached(row.AttitudeText, row.Attitude) || !Attached(row.ReactionText, row.Button))
                throw new InvalidOperationException($"Detached player list row {i}.");
        }
        if (_pvpRows.Count != 0) RequestGuiView(_pvpRowScene, _pvpRowCamera);

        bool Attached(DbId id, DbId parent) => SceneDb.Objects.Valid(id) &&
            SceneDb.ObjScene[id.Index] == _pvpRowScene && SceneDb.ObjAttachTo[id.Index] == parent;
    }

    private object? PvpRowsStats => _pvpRowScene.IsNull ? null : new
    {
        scene = _pvpRowScene.Value, camera = _pvpRowCamera.Value, total = PvpRowExtent(),
        top = _pvpRowTop, step = _pvpRowStep, viewport = _pvpRowHeight, rail = _pvpRail.Stats,
        items = _pvpRows.Select((row, index) =>
        {
            var name = TextObjects.Of(row.Name)!;
            var attitude = TextObjects.Of(row.AttitudeText)!;
            var reaction = TextObjects.Of(row.ReactionText)!;
            return new
            {
                index, playerId = row.PlayerId, button = row.Button.Value, parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
                model = SceneDb.ObjModel[row.Button.Index]?.Name, recipe = PvpRecipe(row.Button, "plane38"),
                clip = DbAnim.CurrentAnimation(row.Button), icon = SheetImage(SheetPart(row.Button, "plane38")),
                name = PanelTextString(EditSelect.Joined(name)), nameText = row.Name.Value, nameVertices = name.QuadVerts,
                attitude = row.Attitude.Value, attitudeClip = DbAnim.CurrentAnimation(row.Attitude),
                attitudeRecipe = PvpRecipe(row.Attitude), attitudeLabel = PanelTextString(EditSelect.Joined(attitude)),
                attitudeText = row.AttitudeText.Value, attitudeVertices = attitude.QuadVerts, reaction = row.Reaction,
                reactionLabel = PanelTextString(EditSelect.Joined(reaction)), reactionText = row.ReactionText.Value,
                reactionVertices = reaction.QuadVerts, ownLikes = row.OwnLikes, incomingLikes = row.IncomingLikes, member = row.Member
            };
        }).ToArray()
    };

    private void ReleasePvpRows()
    {
        _pvpRowsReady = false;
        _pvpRail.Release();
        for (int i = _pvpRows.Count - 1; i >= 0; --i) _pvpRows[i].Release();
        _pvpRows.Clear();
        if (SceneDb.Cameras.Valid(_pvpRowCamera)) DestroySceneCamera(_pvpRowCamera);
        if (SceneDb.Scenes.Valid(_pvpRowScene)) DestroyScene(_pvpRowScene);
        _pvpRowScene = _pvpRowCamera = default;
        _pvpRowHeight = _pvpRowTop = _pvpRowStep = 0;
    }
}
