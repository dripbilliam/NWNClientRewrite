#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Ui;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_window_plate_feedback();

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_window_plate_override_mode(int mode);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_window_plate_override_length(int len);
    }
}

namespace CX.Services.Nameplate
{
    public sealed unsafe partial class NameplateService
    {
        private static PlateObject DisclosedObject(uint id)
        {
            if (StandaloneInput is not { } input || !input.Objects.TryGetValue(id, out var obj) ||
                obj.Id != id || obj.Area != input.Area || obj.Retired || obj.NativeLifetime <= 0 || obj.KnownLifetime <= 0)
                throw new InvalidOperationException("Nameplate event outside the current disclosure.");
            return obj;
        }

        internal static void NoteStandalone(uint id)
        {
            var obj = DisclosedObject(id);
            if (RustHost.cxrs_window_plate_feedback() != 0) _table.Note(obj);
        }

        internal static void WithdrawStandalone(uint id, long native, long known)
        {
            if (!StandaloneActive) throw new InvalidOperationException("No nameplate area.");
            _table.Withdraw(id, native, known);
        }

        internal static uint[] StandaloneIds() => StandaloneActive ? _table.ActiveIds() : [];

        internal static uint[] StandaloneSpeakers()
        {
            if (StandaloneInput is not { } input) return [];
            List<uint> ids = new();
            foreach (var e in _table.Entries)
                if (e.Used && e.Alive && e.TopLine >= 0 && e.Identity?.Resolve(input) != null)
                    ids.Add(e.Id);
            return ids.ToArray();
        }

        internal static PlateTable.Entry? ObservedPlate(uint id) =>
            _table.Entries.FirstOrDefault(e => e.Used && e.Id == id);
    }

    public sealed partial class PlateTable
    {
        public sealed partial class Entry { internal PlateIdentity? Identity; }
        private partial struct Pending { internal PlateIdentity? Identity; }

        private static Pending Capture(PlateObject obj)
        {
            string raw = RawName(obj, obj.Type, obj.Id, _ => obj.Name, RustHost.NameplatePlaceableName,
                static (actor, type) => type == NameplateNative.TypeCreature ? RustHost.NameplateCreatureName(actor) : "");
            var note = Capture(obj.Id, obj.Type, obj.Attitude, raw, obj.Portrait);
            note.Identity = obj.Identity;
            return note;
        }

        internal void Note(PlateObject obj) => Note(Capture(obj));

        // The ID can be reused before the next drain. Check even a blank line
        // before Apply can dismiss the present tenant's speech.
        private bool AcceptDisclosure(in Pending note)
        {
            if (note.Identity is not { } identity) return true;
            if (NameplateService.StandaloneInput is not { } input || identity.Area != input.Area ||
                identity.Resolve(input) is not { Retired: false }) return false;
            if (Find(note.Id) is { } entry && entry.Identity != identity) entry.Release();
            return true;
        }

        internal void Withdraw(uint id, long native, long known)
        {
            lock (_pendLock)
            {
                // A withdrawal retires the actual ring slots immediately.
                // Preserve the order of all other disclosures across a wrap.
                int write = _pendTail;
                for (int read = _pendTail; read != _pendHead; read = (read + 1) % PendingRing)
                {
                    if (_pending[read].Identity?.Matches(id, native, known) == true) continue;
                    if (write != read) _pending[write] = _pending[read];
                    write = (write + 1) % PendingRing;
                }
                for (int i = write; i != _pendHead; i = (i + 1) % PendingRing) _pending[i] = default;
                _pendHead = write;
            }
            if (Find(id) is { } entry && entry.Identity?.Matches(id, native, known) == true)
                entry.Release();
        }

        // CxPlatesFrame asks before republishing the new frame. Include a
        // just-queued object even if no draw has drained the ring yet.
        internal uint[] ActiveIds()
        {
            HashSet<uint> ids = new();
            foreach (var e in Entries)
                if (e.Used) ids.Add(e.Id);
            lock (_pendLock)
            {
                for (int i = _pendTail; i != _pendHead; i = (i + 1) % PendingRing)
                    if (!_pending[i].Cancelled) ids.Add(_pending[i].Id);
            }
            return ids.ToArray();
        }
    }

    // Inputs borrowed by the original PlateTable.Refresh for one frame.
    internal static partial class WindowPlateInputs
    {
        private static PlateInput Area => NameplateService.StandaloneInput ??
            throw new InvalidOperationException("No nameplate area.");

        internal static bool UiCutsceneMode() => Area.Cutscene;
        internal static int FeedbackWord() => Area.FeedbackWord;

        // The probe requests these raw fields separately from the effective
        // projection rectangle. Zero extents are valid camera inputs.
        internal static bool CameraViewportRect(out float x, out float y, out float w, out float h)
        {
            var camera = Area.Camera;
            if (!SceneDb.Cameras.Valid(camera)) { x = y = w = h = 0; return false; }
            int i = camera.Index;
            (x, y, w, h) = (SceneDb.CamViewX[i], SceneDb.CamViewY[i], SceneDb.CamViewW[i], SceneDb.CamViewH[i]);
            return true;
        }

        internal static bool Ready => NameplateService.StandaloneInput is { } input &&
            SceneDb.Cameras.Valid(input.Camera) && SceneDb.Scenes.Valid(SceneDb.CamScene[input.Camera.Index]) &&
            DbCamera.ViewAngleOf(input.Camera) > 0;

        internal static PlateObject? GameObject(PlateTable.Entry entry) => entry.Identity?.Resolve(Area);
        internal static uint PlayerAreaId() => Area.Area;
        internal static uint CreatureAreaId(PlateObject obj, byte type) => obj.Area;
        internal static bool Retired(PlateObject obj) => obj.Retired;
        internal static bool Plated(PlateObject obj, byte type) => obj.Plated;
        internal static int DamageLevel(PlateObject obj, byte type) => obj.Damage;

        internal static int OverrideMode(PlateObject obj)
        {
            int mode = RustHost.cxrs_window_plate_override_mode(obj.OverrideMode);
            return mode >= 0 ? mode : throw new InvalidOperationException("CX declined nameplate override input.");
        }

        internal static string OverrideText(PlateObject obj) =>
            RustHost.cxrs_window_plate_override_length(obj.OverrideText.Length) != 0 ? obj.OverrideText : "";
        internal static bool OverrideTextIs(PlateObject obj, string cached) => OverrideText(obj) == cached;

        internal static void Position(PlateObject obj, out float x, out float y, out float z) =>
            (x, y, z) = (obj.Position.X, obj.Position.Y, obj.Position.Z);

        internal static bool CameraPosition(out float x, out float y, out float z)
        {
            var pos = DbCamera.PosOf(Area.Camera);
            (x, y, z) = (pos.X, pos.Y, pos.Z);
            return true;
        }

        internal static bool CameraForward(out float x, out float y, out float z)
        {
            var fwd = DbCamera.Forward(Area.Camera);
            (x, y, z) = (fwd.X, fwd.Y, fwd.Z);
            return true;
        }

        internal static bool ViewportRect(out float x, out float y, out float w, out float h)
        {
            // ToDrawSpace consumes the physical rectangle. MapToScreen takes
            // the actual game UI scale itself when projecting the anchor.
            SeamFrame.Viewport(out var vx, out var vy, out var vw, out var vh);
            DbCamera.Rect(Area.Camera, vx, vy, vw, vh, 1f, out x, out y, out w, out h);
            return w > 0 && h > 0;
        }

        internal static bool AnchorRaw(PlateObject obj, out float x, out float y)
        {
            x = y = 0;
            if (!obj.Visible || obj.Anchor is not { } anchor ||
                !ViewportRect(out var vx, out var vy, out var vw, out var vh)) return false;
            var point = DbCamera.MapToScreen(Area.Camera, anchor, false, vx, vy, vw, vh, Metrics.GameUiScale);
            (x, y) = (point.X, point.Y);
            return point.Z != 0 && float.IsFinite(point.LengthSquared());
        }
    }
}
#endif
