using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int PartyMember(int generation, long owner, int entry, long id, byte* portrait, byte* label,
                                   byte* font, byte* clip, double sample, byte* state, int available, float* geometry)
    {
        try
        {
            var area = PartyPanelOwner(generation, owner);
            if (geometry == null) throw new ArgumentNullException(nameof(geometry));
            var row = area.SetPartyMember(entry, checked((uint)id), Text(portrait), Text(label), Text(font),
                Text(clip), (float)sample, Text(state), available != 0);
            row.Bounds.CopyTo(new Span<float>(geometry, 4));
            geometry[4] = row.Duration;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyLocator(int generation, long owner, int entry, long id, byte* clip, double sample)
    {
        try
        {
            PartyPanelOwner(generation, owner).SetPartyLocator(entry, checked((uint)id), Text(clip), (float)sample);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyScrollSpan(int generation, long owner, double sizeTime, float* span)
    {
        try
        {
            if (span == null) throw new ArgumentNullException(nameof(span));
            *span = PartyPanelOwner(generation, owner).BeginPartyScroll((float)sizeTime);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyScroll(int generation, long owner, double thumbTime, double offset, byte* up, byte* down)
    {
        try
        {
            var area = PartyPanelOwner(generation, owner);
            string a = Text(up), b = Text(down);
            if (a.Length == 0 && b.Length == 0) area.ReleasePartyScroll();
            else area.UpdatePartyScroll((float)thumbTime, (float)offset, a, b);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyRoster(int generation, long owner, int count, int leader, int offset)
    {
        try
        {
            PartyPanelOwner(generation, owner).FinishPartyRoster(count, leader, offset);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private sealed class MemberRow
    {
        internal DbId Root, Portrait, NameTag, Name, Health, State, Locator;
        internal uint Id;
        internal string Image = "", Label = "", Font = "";
        internal Vector4 Bounds;
        internal float Duration;
    }

    private readonly List<MemberRow> _members = [];
    private DbId _memberScene, _memberCamera, _firstMember, _leaderIcon;
    private int _leaderEntry = -1;

    private static Vector3 PanelHook(DbId model, string name)
    {
        int part = DbAnim.PartByName(model, name);
        if (part < 0) throw new InvalidDataException($"Missing native party hook {name}.");
        return SceneDb.PartWorld[part].Translation;
    }

    private DbId MemberRoot()
    {
        if (!_firstMember.IsNull) return _firstMember;
        try
        {
            nint scene = CreateScene("sceneGUI_pb_pnl_member");
            _memberScene = Facade.SceneId(scene);
            _memberCamera = CreateSceneCamera(scene, "pb_pnl_member", false);
            DbCamera.SetViewAngle(_memberCamera, 0);
            DbCamera.SetOrientation(_memberCamera, Quaternion.Identity);
            _firstMember = PartyControl("pb_pnl_member", _memberScene);
            return _firstMember;
        }
        catch { ReleaseMembers(); throw; }
    }

    private static void MemberPose(DbId obj, string clip, float sample)
    {
        if (!float.IsFinite(sample) || sample < 0) throw new InvalidDataException("Invalid member sample.");
        bool show = clip.Length > 0;
        if (SceneDb.ObjVisible[obj.Index] != show)
        {
            SceneDb.ObjVisible[obj.Index] = show;
            SceneDb.Touch(obj, Dirty.Visible);
        }
        if (!show) return;
        DbAnim.GetAnimation(obj, clip, out float time, out float duration);
        if (duration < 0) throw new InvalidDataException($"Missing party member animation {clip}.");
        if (DbAnim.CurrentAnimation(obj) == clip && time == sample) return;
        if (DbAnim.PlayAnimation(obj, clip, 0, RunFlags.NoFadeIn | RunFlags.NoReuse, sample) == 0)
            throw new InvalidDataException($"CX rejected party member animation {clip}.");
        DbAnim.AnimateObject(obj, 0);
    }

    private MemberRow CreateMember(uint id, int entry)
    {
        var row = new MemberRow { Id = id };
        row.Root = entry == 1 ? MemberRoot() :
            PartyControl("pb_pnl_member", _memberScene, _members[^1].Root, "nextlink");
        _members.Add(row);
        _partyLayoutPresented = false;
        row.Portrait = PartyControl("pb_mbr_pic", _memberScene, row.Root, "partymember");
        row.Health = PartyControl("ctl_party_health", _memberScene, row.Root, "health");
        row.NameTag = PartyControl("pb_nametag", _memberScene, row.Root, "text");
        row.State = PartyControl("pb_mbr_state", _memberScene, row.Root, "properties");
        row.Locator = PartyControl("pb_mbr_pos", _memberScene, row.Root, "pos");
        DbAnim.GetAnimation(row.Locator, "angle", out _, out row.Duration);
        if (!(row.Duration > 0)) throw new InvalidDataException("Missing party locator angle.");
        row.Name = TextObjects.Create(_memberScene, 1);
        if (row.Name.IsNull) throw new InvalidDataException("CX refused the party member label.");
        TextSlots.SetAlignment(row.Name, .5f);
        TextSlots.SetAlignmentVertical(row.Name, 1);
        TextSlots.SetMaxWidth(row.Name, 62 * TextObjects.UnitPerPixel);
        TextSlots.SetTextWrapping(row.Name, false);
        HitFeed.Sync();
        Vector3 origin = SceneDb.ObjWorld[row.Root.Index].Translation;
        Vector3 lo = SceneDb.HitObjBMin[row.Portrait.Index] - origin;
        Vector3 hi = SceneDb.HitObjBMax[row.Portrait.Index] - origin;
        row.Bounds = new Vector4(lo.X, -hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        if (!float.IsFinite(row.Bounds.LengthSquared()) || row.Bounds.Z <= 0 || row.Bounds.W <= 0)
            throw new InvalidDataException("Missing CX member portrait bounds.");
        return row;
    }

    internal (Vector4 Bounds, float Duration) SetPartyMember(int entry, uint id, string portrait, string label,
        string font, string clip, float sample, string state, bool available)
    {
        if (_partyScene.IsNull || entry < 1 || entry > _members.Count + 1 ||
            font.Length == 0 || id == _partyOwner || _members.Take(entry - 1).Any(r => r.Id == id))
            throw new InvalidDataException($"Invalid party member {entry} / {id}, count={_members.Count}, owner={_partyOwner}, font={font}.");
        try
        {
            // The nextlink chain is ordered. Retire a changed suffix from the end.
            if (entry <= _members.Count && _members[entry - 1].Id != id) TrimMembers(entry - 1);
            var row = entry > _members.Count ? CreateMember(id, entry) : _members[entry - 1];
            // Membership can arrive before the associate's appearance. Never
            // expose a prior portrait or the model's replaceable texture.
            if (SceneDb.ObjVisible[row.Portrait.Index] != (portrait.Length != 0))
            {
                _partyLayoutPresented = false;
                SceneDb.ObjVisible[row.Portrait.Index] = portrait.Length != 0;
                SceneDb.Touch(row.Portrait, Dirty.Visible);
            }
            if (portrait.Length == 0) row.Image = "";
            else if (row.Image != portrait)
            {
                if (ObjectTex.Replace(row.Portrait, "gui_replace01", portrait, kind: TexKind.Plain) <= 0)
                    throw new InvalidDataException($"Missing CX member portrait binding {portrait}.");
                row.Image = portrait;
            }
            float opacity = available ? 1 : .5f;
            bool changed = SceneDb.ObjTint[row.Root.Index].W != opacity;
            if (changed)
                ObjectSlots.Shift(row.Root, Facade.ObjectShell(row.Root), 0, Vector3.One, opacity, false, false, 0);
            if (row.Label != label || row.Font != font || changed)
            {
                if (row.Font != font && TextSlots.SetFont(row.Name, font) < 0)
                    throw new InvalidDataException($"Missing member font {font}.");
                var doc = TextObjects.Of(row.Name)!;
                float h = doc.FontHeight * TextObjects.UnitPerPixel;
                TextSlots.SetMaxHeight(row.Name, h);
                TextSlots.SetPosition(row.Name, PanelHook(row.NameTag, "text") + new Vector3(0, h, 0));
                TextSlots.SetColorDefault(row.Name, .8f, .8f, .8f, opacity);
                TextSlots.SetText(row.Name, PanelTextBytes(label));
                row.Label = label;
                row.Font = font;
            }
            MemberPose(row.Health, clip, sample);
            MemberPose(row.State, state, 0);
            return (row.Bounds, row.Duration);
        }
        catch { ReleaseMembers(); throw; }
    }

    internal void SetPartyLocator(int entry, uint id, string clip, float time)
    {
        if (entry < 1 || entry > _members.Count || _members[entry - 1].Id != id)
            throw new InvalidOperationException("Stale member locator.");
        MemberPose(_members[entry - 1].Locator, clip, time);
    }

    private void SetLeader(int entry)
    {
        if (entry == _leaderEntry) return;
        _partyLayoutPresented = false;
        if (!_leaderIcon.IsNull) DestroyModelObject(_leaderIcon);
        _leaderIcon = default;
        _leaderEntry = -1;
        if (entry < 0) return;
        _leaderIcon = entry == 0 ? PartyControl("ctl_party_leader", _partyScene, _partyBacking, "portrait")
            : PartyControl("ctl_party_leader", _memberScene, _members[entry - 1].Root, "partymember");
        _leaderEntry = entry;
    }

    internal void FinishPartyRoster(int count, int leader, int offset)
    {
        if (count < 0 || count > _members.Count || leader < -1 || leader > count || offset < 0)
            throw new InvalidDataException("Invalid member list, leader or scroll position.");
        TrimMembers(count);
        if (count == 0 && !_memberScene.IsNull) ReleaseMembers();
        SetLeader(leader);
        if (count == 0) return;
        int c = _partyCamera.Index;
        Vector3 anchor = PanelHook(_partyBacking, "partymembers");
        int left = (int)MathF.Round(anchor.X / TextObjects.UnitPerPixel);
        int top = (int)MathF.Round(-anchor.Y / TextObjects.UnitPerPixel);
        float h = Math.Max(1, SceneDb.CamViewH[c] - top - 2);
        float width = SceneDb.CamViewW[c] - left;
        DbCamera.SetViewPort(_memberCamera, SceneDb.CamViewX[c] + left, SceneDb.CamViewY[c] + 2, width, h);
        Vector3 eye = new(0, -(h + offset) * TextObjects.UnitPerPixel, 10);
        if (DbCamera.PosOf(_memberCamera) != eye) _partyLayoutPresented = false;
        DbCamera.SetPosition(_memberCamera, eye);
        DbAnim.ComposeFor(SceneDb.CamObj[_memberCamera.Index]);
    }

    private string? MemberPick(int px, int py)
    {
        if (_members.Count == 0) return null;
        DbId obj = CastPanel(_memberScene, _memberCamera, px, py, out _);
        if (obj.IsNull) return null;
        for (int i = 0; i < _members.Count; i++)
            if (obj == _members[i].Portrait || obj == _leaderIcon && i + 1 == _leaderEntry)
                return "pb_mbr_pic:" + (i + 1);
        return SceneDb.ObjModel[obj.Index]?.Name;
    }

    private void TrimMembers(int count)
    {
        if (_leaderEntry > count) SetLeader(-1);
        while (_members.Count > count)
        {
            var row = _members[^1];
            _partyLayoutPresented = false;
            _members.RemoveAt(_members.Count - 1);
            if (SceneDb.Objects.Valid(row.Name)) TextObjects.Destroy(row.Name);
            foreach (DbId child in new[] { row.Locator, row.State, row.NameTag, row.Health, row.Portrait, row.Root })
                if (SceneDb.Objects.Valid(child)) DestroyModelObject(child);
            if (_members.Count == 0) _firstMember = default;
        }
    }

    private void ReleaseMembers()
    {
        SetLeader(-1);
        TrimMembers(0);
        if (SceneDb.Objects.Valid(_firstMember)) DestroyModelObject(_firstMember);
        if (SceneDb.Cameras.Valid(_memberCamera)) DestroySceneCamera(_memberCamera);
        if (SceneDb.Scenes.Valid(_memberScene)) DestroyScene(_memberScene);
        _firstMember = _memberScene = _memberCamera = default;
    }

    private object MemberStats() => _members.Select((m, i) => new
    {
        entry = i + 1, id = m.Id, portrait = m.Image, model = m.Root.Value,
        health = SceneDb.ObjVisible[m.Health.Index] ? DbAnim.CurrentAnimation(m.Health) : "",
        state = SceneDb.ObjVisible[m.State.Index] ? DbAnim.CurrentAnimation(m.State) : "",
        locator = SceneDb.ObjVisible[m.Locator.Index] ? DbAnim.CurrentAnimation(m.Locator) : "",
        label = TextObjects.Of(m.Name)?.QuadVerts, leader = _leaderEntry == i + 1
    }).ToArray();

    private void CheckPartyMembers(VkBackend vk, ExtenderLog log)
    {
        const string font = "ttf fnt_default_hr 16";
        int baseline = DbGui.LastIssued;
        var one = SetPartyMember(1, 15, "po_direliz_s", "Dire Lizard", font, "percentage", 1, "default", true);
        SetPartyLocator(1, 15, "angle", one.Duration * .25f);
        var two = SetPartyMember(2, 16, "po_lizard_s", "Lizard", font, "poison", 2, "combat", true);
        SetPartyLocator(2, 16, "angleunknown", 0);
        FinishPartyRoster(2, 1, 0);
        DbId panel = _memberScene, camera = _memberCamera;
        var old = _members[1];
        Draw();
        Draw();
        int c = _memberCamera.Index;
        float step = -PanelHook(_firstMember, "nextlink").Y / TextObjects.UnitPerPixel;
        int height = (int)SceneDb.CamViewH[c];
        int count = 0;
        foreach (var member in _members)
        {
            CheckPartyPortrait(member.Image, true, member.Portrait);
            var doc = TextObjects.Of(member.Name)!;
            if (doc.QuadVerts <= 0 || doc.Font == null || TextAtlas.VkImage((int)doc.Font.Atlas).IsNull)
                throw new InvalidDataException("CX did not submit native member text.");
            Vector4 rect = member.Bounds;
            float dx = rect.X + rect.Z / 2;
            float dy = rect.Y + rect.W / 2 + count * step;
            int x = (int)(SceneDb.CamViewX[c] + dx), y = (int)(SceneDb.CamViewY[c] + height - dy);
            string actual = PickPartyModel(x, y);
            log.Info($"Party list row {count + 1} {rect} step={step} hit {actual} at {x},{y} label={doc.QuadVerts}.");
            if (dy < height && actual != "pb_mbr_pic:" + (count + 1))
                throw new InvalidDataException($"Incorrect native member pick {actual}.");
            ++count;
        }
        if (SceneDb.ObjAttachTo[_leaderIcon.Index] != _members[0].Root || _members[1].Root.IsNull ||
            DbAnim.CurrentAnimation(old.Locator) != "angleunknown" || DbAnim.CurrentAnimation(old.State) != "combat")
            throw new InvalidDataException("Missing CX member layers.");
        SetPartyMember(1, 15, "po_lizard_s", "Updated", font, "", 0, "resting", true);
        SetPartyMember(2, 17, "po_direliz_s", "New member", font, "disease", .5f, "", false);
        SetPartyLocator(2, 17, "", 0);
        FinishPartyRoster(2, 0, 5);
        Draw();
        if (SceneDb.ObjVisible[_members[0].Health.Index] || SceneDb.Objects.Valid(old.Name) ||
            SceneDb.Objects.Valid(old.Portrait) || SceneDb.Objects.Valid(old.Root) ||
            SceneDb.ObjAttachTo[_leaderIcon.Index] != _partyBacking)
            throw new InvalidDataException("Stale party disclosure, crest or member.");
        bool refused = false;
        try { SetPartyLocator(2, 16, "angle", 0); }
        catch (InvalidOperationException) { refused = true; }
        FinishPartyRoster(0, -1, 0);
        Draw();
        if (!refused || SceneDb.Scenes.Valid(panel) || SceneDb.Cameras.Valid(camera) ||
            _members.Count > 0 || DbGui.LastIssued != baseline)
            throw new InvalidDataException("CX retained a retired party list.");
        log.Info("Party list verified. Native membership, label change, portraits, HP redaction, locator, leader transfer, retirement.");

        void Draw()
        {
            var start = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var end = GuiTotals();
            if (end.Submits <= start.Submits || end.Draws - start.Draws < DbGui.LastIssued ||
                DbGui.LastIssued <= 0 || vk.HostFrameHeld || vk.Faults != 0 || AlloyGate.Failed)
                throw new InvalidOperationException($"Member panel submission failed {GuiPassVk.Stats()}.");
        }
    }

    private static unsafe void RequestGuiView(DbId scene, DbId camera, bool perspective = false)
    {
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene)
            throw new InvalidOperationException("Missing native GUI scene or camera.");
        nint shell = SceneDb.CamFacade[camera.Index];
        if (shell == 0 || Facade.CameraId(shell) != camera) throw new InvalidOperationException("Unbound CX GUI camera.");
        var frame = RenderSnapshot.Building;
        int view = frame.ViewCount;
        ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(shell);
        if (frame.ViewCount != view + 1 || DbFeed.ViewCount != frame.ViewCount ||
            frame.Views[view].World || frame.Views[view].Perspective != perspective ||
            frame.Views[view].Scene != scene || frame.Views[view].Camera != camera)
            throw new InvalidOperationException("CX rejected a native GUI view.");
    }
}
