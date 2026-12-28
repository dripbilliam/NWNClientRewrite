using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Services.Nameplate;
using CX.Services.CombatText;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // This is the live game input for the current area. The active ID
    // list, speech queue, drawing and hit state all belong to CX.
    private static PlateInput? _plates;
    private static bool _observePlates, _observeCombat;

    private static PlateInput Plates(int generation)
    {
        RequireOwner();
        if (_area?.Generation != generation || _plates == null || !NameplateService.StandaloneActive)
            throw new InvalidOperationException("Nameplate input for an inactive area.");
        return _plates;
    }

    private static void ReleasePlates()
    {
        if (_plates == null) return;
        try { NameplateService.ReleaseStandalone(); }
        finally
        {
            try { CombatTextService.ReleaseStandalone(); }
            finally { _plates = null; _observePlates = _observeCombat = false; }
        }
    }

    [UnmanagedCallersOnly]
    public static int CxPlatesFrame(int generation, uint areaId, long revision, int feedbackWord,
        int cutscene, int optionsOpen, void* output, delegate* unmanaged<void*, uint, void> append, Vector3* eye)
    {
        try
        {
            var area = CurrentArea(generation, areaId);
            if (_ui == 0 || _chat == null || output == null || append == null || eye == null)
                throw new InvalidOperationException("Missing CX nameplate UI or session.");
            Chat(generation, _chat.View);
            if (_plates == null)
            {
                _plates = new PlateInput { Camera = area.Camera, Area = areaId };
                _observePlates = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") == "1";
                _observeCombat = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_COMBAT_TEXT_CHECK") == "1";
                try
                {
                    CombatTextService.InstallStandalone(_log!);
                    NameplateService.InstallStandalone(_log!, _plates);
#if NWNANALOG_STANDALONE
                    if (_observePlates) NameplateService.ObserveStandalone();
                    if (_observeCombat) CombatTextService.ObserveStandalone();
#endif
                }
                catch { ReleasePlates(); throw; }
            }
            var input = Plates(generation);
            if (input.Area != areaId || input.Camera != area.Camera)
                throw new InvalidOperationException("CX nameplate area or camera changed without retirement.");
            input.FeedbackWord = feedbackWord;
            input.Cutscene = InputBit(cutscene);
            input.OptionsOpen = InputBit(optionsOpen);
#if NWNANALOG_STANDALONE
            (input.Bands ??= new BandSources()).Begin(revision);
#else
            if (input.TextRevision != revision || input.DamageWords == null)
            {
                input.DamageWords = new string?[256];
                input.TextRevision = revision;
            }
#endif
            // Republish only the current disclosures requested by CX and
            // incoming events. Absence must be observable on the next walk.
            input.Objects.Clear();
            *eye = DbCamera.PosOf(area.Camera);
            foreach (uint id in NameplateService.StandaloneIds()) append(output, id);
            foreach (uint id in CombatTextService.StandaloneIds()) append(output, id);
            uint target = CX.Services.Camera.TabTargetService.Lock;
            if (target != 0) append(output, target);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

#if NWNANALOG_STANDALONE
    private static BandSources DamageTable(int generation) => Plates(generation).Bands
        ?? throw new InvalidOperationException("Missing active CX damage table source.");

    [UnmanagedCallersOnly]
    public static int CxPlateBands(int generation, byte** cells, int count, int width)
    {
        try
        {
            DamageTable(generation).Table(cells, count, width);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxPlateLanguage(int generation, int custom, byte* bytes, int size)
    {
        try
        {
            if (size < 0 || size != 0 && bytes == null) throw new InvalidDataException("Invalid TLK input.");
            DamageTable(generation).Language(InputBit(custom), new ReadOnlySpan<byte>(bytes, size));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxPlateOverride(int generation, uint strref, byte* bytes, int size)
    {
        try
        {
            if (size < 0 || size != 0 && bytes == null) throw new InvalidDataException("Invalid TLK override.");
            DamageTable(generation).SetOverride(strref, new ReadOnlySpan<byte>(bytes, size));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
#else
    [UnmanagedCallersOnly]
    public static int CxPlateWord(int generation, int row, byte* word)
    {
        try
        {
            var words = Plates(generation).DamageWords;
            if (words == null || (uint)row >= words.Length) throw new ArgumentOutOfRangeException(nameof(row));
            words[row] = ChatConnection.ByteText(Text(word));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

#endif

    [UnmanagedCallersOnly]
    public static int CxPlateObject(int generation, uint id, long nativeLifetime, long knownLifetime, int type,
        Vector3* position, int visible, int hasAnchor, Vector3* anchor, int plated, int attitude, int damage,
        int mode, byte* name, byte* first, byte* last, byte* overrideName, byte* overrideText, byte* portrait, int metadataReady)
    {
        try
        {
            var input = Plates(generation);
            if (nativeLifetime <= 0 || knownLifetime <= 0 || position == null || anchor == null ||
                !float.IsFinite(position->LengthSquared()) || !float.IsFinite(anchor->LengthSquared()) ||
                type is < 1 or > 255 || attitude is < 0 or > 255 || damage is < -1 or > 255)
                throw new InvalidDataException("Invalid nameplate disclosure.");
            var obj = new PlateObject
            {
                Id = id, Area = input.Area, NativeLifetime = nativeLifetime, KnownLifetime = knownLifetime,
                Type = (byte)type, Position = *position, Visible = InputBit(visible), Retired = false,
                Anchor = InputBit(hasAnchor) ? *anchor : null, Plated = InputBit(plated),
                Attitude = (byte)attitude, Damage = damage, OverrideMode = mode,
                Name = ChatConnection.ByteText(Text(name)), First = ChatConnection.ByteText(Text(first)),
                Last = ChatConnection.ByteText(Text(last)), OverrideName = ChatConnection.ByteText(Text(overrideName)),
                OverrideText = ChatConnection.ByteText(Text(overrideText)), Portrait = Text(portrait)
            };
            input.Objects.Add(id, obj);
            if (_interact?.Active is { TabStarted: true } current && current.Generation == generation && current.Hilite == id)
                current.FrameMetadata = InputBit(metadataReady) && obj.Identity.Matches(id, current.NativeLifetime, current.KnownLifetime)
                    ? obj.Identity : null;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // A game feedback event is distinct from polling the current
    // object's fields. A camera refresh alone never re-enqueues it.
    [UnmanagedCallersOnly]
    public static int CxPlateNote(int generation, uint id, long nativeLifetime, long knownLifetime)
    {
        try
        {
            var input = Plates(generation);
            if (!input.Objects.TryGetValue(id, out var obj) || !obj.Plated ||
                obj.NativeLifetime != nativeLifetime || obj.KnownLifetime != knownLifetime)
                throw new InvalidOperationException("Feedback for an undisclosed or retired object.");
            NameplateService.NoteStandalone(id);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

#if NWNANALOG_STANDALONE
    [UnmanagedCallersOnly]
    public static int CxPlateHilite(int generation, int on)
    {
        try
        {
            Plates(generation);
            NameplateService.AreaHighlight(InputBit(on));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
#endif

    [UnmanagedCallersOnly]
    public static int CxPlateLine(int generation, uint id, long nativeLifetime, long knownLifetime, int channel,
        byte* line, int length, double perChar, double forced, long ageMs)
    {
        try
        {
            var input = Plates(generation);
            if (!input.Objects.TryGetValue(id, out var obj) ||
                obj.NativeLifetime != nativeLifetime || obj.KnownLifetime != knownLifetime)
                throw new InvalidOperationException("Speech for an undisclosed or retired speaker.");
            if (length < 0 || length > 0 && line == null || channel is < -1 or > 255 || ageMs < 0 ||
                !float.IsFinite((float)perChar) || !float.IsFinite((float)forced))
                throw new InvalidDataException("Invalid CX speech input.");
#if NWNANALOG_STANDALONE
            NameplateService.BubbleStandalone(id, new ReadOnlySpan<byte>(line, length),
#else
            NameplateService.BubbleStandalone(id, System.Text.Encoding.Latin1.GetString(new ReadOnlySpan<byte>(line, length)),
#endif
                channel, (float)perChar, (float)forced, ageMs);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxCombatText(int generation, uint id, long nativeLifetime, long knownLifetime,
        byte* line, int length, byte* font, Vector3* colour)
    {
        try
        {
            var input = Plates(generation);
            if (!input.Objects.TryGetValue(id, out var source) ||
                source.NativeLifetime != nativeLifetime || source.KnownLifetime != knownLifetime)
                throw new InvalidOperationException("Combat text for an undisclosed or retired target.");
            if (line == null || length <= 0 || font == null || colour == null || !float.IsFinite(colour->LengthSquared()))
                throw new InvalidDataException("Invalid CX combat text input.");
#if NWNANALOG_STANDALONE
            CombatTextService.CaptureStandalone(source, new ReadOnlySpan<byte>(line, length),
                MemoryMarshal.CreateReadOnlySpanFromNullTerminated(font),
                new CX.Engine.Vec3 { X = colour->X, Y = colour->Y, Z = colour->Z });
#else
            string body = System.Text.Encoding.Latin1.GetString(new ReadOnlySpan<byte>(line, length));
            CombatTextService.ShowStandalone(source, body, Text(font), colour->X, colour->Y, colour->Z);
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxPlateWithdraw(int generation, uint id, long nativeLifetime, long knownLifetime)
    {
        try
        {
            var input = Plates(generation);
            if (nativeLifetime <= 0 || knownLifetime <= 0) throw new InvalidDataException("Invalid speech withdrawal.");
            CombatTextService.WithdrawStandalone(id, nativeLifetime, knownLifetime);
            NameplateService.WithdrawStandalone(id, nativeLifetime, knownLifetime);
            if (input.Objects.TryGetValue(id, out var obj) &&
                obj.NativeLifetime == nativeLifetime && obj.KnownLifetime == knownLifetime)
                input.Objects.Remove(id);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxPlateSpeakers(int generation, void* output, delegate* unmanaged<void*, uint, void> append)
    {
        try
        {
            Plates(generation);
            if (output == null || append == null) throw new ArgumentNullException(nameof(output));
            foreach (uint id in NameplateService.StandaloneSpeakers()) append(output, id);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // A pending model and a model without the optional hook are different
    // inputs. Neither can inherit a point from an earlier tenant of the ID.
    [UnmanagedCallersOnly]
    public static int NameplateHook(int generation, long id, int kind, Vector3* point)
    {
        try
        {
            if (point == null) throw new ArgumentNullException(nameof(point));
            var area = CurrentArea(generation, id);
            if (!area.TryNameplateHook((uint)id, kind, out var rest)) return 2;
            if (!rest.HasValue) return 3;
            *point = rest.Value;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The engine reads a fixed height in the main model's rest pose. Ask CX
    // for that node in its original model, even after flattening or animation.
    internal bool TryNameplateHook(uint id, int kind, out Vector3? rest)
    {
        rest = null;
        DbId root;
        if (kind == NameplateNative.TypeCreature)
        {
            if (!_actors.TryGetValue(id, out var actor) || actor.IsItem || actor.AdmissionOpen || !actor.Posed)
                return false;
            root = actor.Root;
        }
        else if (kind == NameplateNative.TypePlaceable)
        {
            if (!_props.TryGetValue(id, out root) || !IsPlaceable(root) || _unposed.Contains(root))
                return false;
        }
        else throw new ArgumentOutOfRangeException(nameof(kind));

        if (!SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != Scene ||
            SceneDb.ObjModel[root.Index] is not { } model)
            throw new InvalidDataException($"Stale CX nameplate model for {id}.");
        string hook = kind == NameplateNative.TypeCreature ? "HeadConjure" :
            (model.Name.Length > 4 ? model.Name[4..] : "") + "_head_hit";
        int node = model.Find(hook);
        if (node < 0) return true;
        Vector3 point = DbAnim.ModelRestPosition(model, node);
        if (!float.IsFinite(point.LengthSquared()))
            throw new InvalidDataException($"Invalid {hook} rest position on {model.Name}.");
        rest = point;
        return true;
    }
}
