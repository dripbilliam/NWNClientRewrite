using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using CX.Services.Spellbook;
using CX.Services.Camera;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static SpellbookConnection? _spells;

    private static SpellbookConnection Spellbook(int generation, long view)
    {
        if (_spells is not { } session || _area?.Generation != generation || session.Generation != generation ||
            session.View != view || !_area.InventoryOwner(session.Input.PlayerOid))
            throw new InvalidOperationException("Stale spellbook session.");
        return session;
    }

    private static void ReleaseSpells()
    {
        try { _spells?.Dispose(); }
        finally { _spells = null; }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellBegin(int generation, long view, uint player, byte* character, int* keys, int count,
        delegate* unmanaged<long, uint, int*, int*, float*, byte*, int, int> target,
#if NWNANALOG_STANDALONE
        delegate* unmanaged<long, int, int> down,
#endif
        delegate* unmanaged<long, byte*, int> windowKey,
        delegate* unmanaged<long, int, byte*, int, int> windowName)
    {
        try
        {
            if (_spells != null || _ui == 0 || _area?.Generation != generation || !_area.InventoryOwner(player) ||
#if NWNANALOG_STANDALONE
                down == null ||
#endif
                view == 0 || target == null || windowKey == null || windowName == null ||
                keys == null || count != 25 || string.IsNullOrWhiteSpace(Text(character)))
                throw new InvalidOperationException("Invalid CX spellbook session.");
            _spells = new(generation, view, player, Text(character), new ReadOnlySpan<uint>(keys, count), target,
#if NWNANALOG_STANDALONE
                down,
#endif
                windowKey, windowName);
#if NWNANALOG_STANDALONE
            _spells.Input.HasTargetOwner = static input =>
                _spells is { } session && session.Input == input && _area?.Generation == session.Generation &&
                _interact?.Active is { TabStarted: true } active && active.Generation == session.Generation &&
                active.Player == input.PlayerOid;
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellEnd(int generation, long view)
    {
        try
        {
            if (_spells == null) return 0;
            if (_spells.View != view || _spells.Generation != generation)
                throw new InvalidOperationException("Stale spellbook release.");
            ReleaseSpells();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellTable(int generation, long view, byte** text, int labels,
        int* fields, int count, int* costs, int costCount, int* domains, int domainCount
#if NWNANALOG_STANDALONE
        , int classRows
#endif
        )
    {
        try
        {
            var session = Spellbook(generation, view);
#if NWNANALOG_STANDALONE
            if (classRows is < 1 or > 256 || text == null || labels <= 0 || fields == null || count < 16 || count % 16 != 0 ||
                labels != count / 16 * 5 || costs == null || costCount != 6 || domainCount < 0 ||
                domainCount % 10 != 0 || domainCount > 2560 || domainCount > 0 && domains == null)
                throw new InvalidDataException("Incomplete CX spell catalog.");
            var names = new string[labels];
            for (int i = 0; i < labels; i++) names[i] = Text(text[i]);
            var meta = new byte[7];
            for (int i = 0; i < costCount; ++i) meta[i + 1] = checked((byte)costs[i]);
            var rows = new Dictionary<byte, uint[]>();
            for (int i = 0; i < domainCount; i += 10)
                rows.Add((byte)(i / 10), new ReadOnlySpan<uint>(domains + i, 10).ToArray());
            StandaloneSpellCatalog.PublishSession(session.Input, names, new ReadOnlySpan<int>(fields, count));
            session.Input.NumClasses = classRows;
            session.Input.MetaCosts = meta;
            session.Input.Domains = rows;
#else
            if (text == null || fields == null || count < 15 || count % 15 != 0 || labels != count / 3 ||
                costs == null || costCount != 6 || domainCount < 0 || domainCount % 10 != 0 ||
                domainCount > 2560 || domainCount > 0 && domains == null)
                throw new InvalidDataException("Incomplete CX spell rules.");
            var rows = new SpellbookSpellInput[count / 15];
            for (int i = 0; i < rows.Length; i++)
            {
                var t = text + i * 5;
                var f = fields + i * 15;
                rows[i] = new()
                {
                    Name = Text(t[0]), Desc = Text(t[1]), Icon = Text(t[2]), Range = Text(t[3]), Vs = Text(t[4]),
                    School = checked((byte)f[0]), TargetType = checked((ushort)f[1]),
                    InnateLevel = checked((byte)f[2]), MetaMagic = checked((byte)f[3]),
                    HostileSetting = f[4] != 0, SpontaneouslyCast = f[5] != 0,
                    MasterSpell = unchecked((uint)f[6]), SubSpells = new ReadOnlySpan<uint>(f + 7, 8).ToArray()
                };
            }
            var data = session.Input;
            data.Spells = rows;
            data.MetaCosts = new byte[7];
            for (int i = 0; i < costCount; ++i) data.MetaCosts[i + 1] = checked((byte)costs[i]);
            data.Domains.Clear();
            for (int i = 0; i < domainCount; i += 10)
                data.Domains.Add((byte)(i / 10), new ReadOnlySpan<uint>(domains + i, 10).ToArray());
#endif
            session.ClassesReceived = -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellPlayer(int generation, long view, int* feats, int count, int* bonus, int extra, int classes)
    {
        try
        {
            var session = Spellbook(generation, view);
            if (session.Input.Spells.Length == 0 || classes is < 0 or > 255)
                throw new InvalidDataException("Invalid spellbook player or rules.");
            session.Input.Feats = Feats(feats, count);
            session.Input.BonusFeats = Feats(bonus, extra);
            session.Input.Classes = new SpellbookClassInput[classes];
            session.ClassesReceived = 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }

        static ushort[] Feats(int* source, int count)
        {
            if (count < 0 || count > 0 && source == null) throw new InvalidDataException("Incomplete player feats.");
            var result = new ushort[count];
            for (int i = 0; i < count; i++) result[i] = checked((ushort)source[i]);
            return result;
        }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellClass(int generation, long view, int index, byte* name, int* fields, int fieldCount,
        int* spells, int spellCount, int* levels, int levelCount, int* known, int knownCount, int* slots, int slotCount)
    {
        try
        {
            var session = Spellbook(generation, view);
            var data = session.Input;
            if (index != session.ClassesReceived || (uint)index >= data.Classes.Length ||
                fields == null || levels == null || spellCount > 0 && spells == null ||
                knownCount > 0 && known == null || slotCount > 0 && slots == null)
                throw new InvalidDataException("Incomplete spell class {index}.");
            data.Classes[index] = SpellbookClassSource.Read(data.Spells.Length, Text(name),
                new(fields, fieldCount), new(spells, spellCount), new(levels, levelCount),
                new(known, knownCount), new(slots, slotCount));
            session.ClassesReceived++;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellState(int generation, long view, uint hovered, float* position, int* state, int count)
    {
        try
        {
            var session = Spellbook(generation, view);
#if NWNANALOG_STANDALONE
            const int stateSize = 12;
#else
            const int stateSize = 11;
#endif
            if (count != stateSize || state == null || position == null || !float.IsFinite(position[0] + position[1] + position[2]) ||
                session.ClassesReceived != session.Input.Classes.Length)
                throw new InvalidDataException("Incomplete CX spellbook state.");
            session.Input.PlayerPos = new(position[0], position[1], position[2]);
#if !NWNANALOG_STANDALONE
            session.Input.Lock = _interact?.Active is { TabStarted: true } player && player.Generation == generation &&
                player.Player == session.Input.PlayerOid ? TabTargetService.Lock : 0;
#endif
            session.Input.HoveredOid = hovered;
            var input = session.Window;
            input.Focused = state[0] != 0;
            input.Modal = state[1] != 0;
            input.NuiCovered = state[2] != 0;
            input.GuiCovered = state[3] != 0;
            input.Shift = state[4] != 0;
            input.Ctrl = state[5] != 0;
            input.Alt = state[6] != 0;
            input.MouseX = state[7];
            input.MouseY = state[8];
            input.Clicks = state[9];
            session.StockSlot = state[10];
#if NWNANALOG_STANDALONE
            input.KeyboardMode = InputBit(state[11]);
            input.NuiEditing = _nui?.Editing == true;
#endif
            session.Activate(_log!);
#if !NWNANALOG_STANDALONE
            SpellbookService.SyncStandaloneInput();
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellWindow(int generation, long view, int command, int x, int y, int* value)
    {
        try
        {
            var session = Spellbook(generation, view);
            if (!session.Installed || value == null) throw new InvalidOperationException("Inactive spellbook window.");
            *value = 0;
            switch (command)
            {
                case 0: break;
                // A disabled CX spellbook has no stock replacement in this client.
                // Let the player reach its own switch without opening an invisible book.
                case 1 when !SpellbookKnobs.Enabled.V: KnobPanelService.Open(SpellbookKnobs.G); break;
                case 2 or 3 when !SpellbookKnobs.Enabled.V: break;
                case 1: SpellbookService.ToggleSpellbook(); break;
                case 2: SpellbookService.ToggleQuickcast(); break;
                case 3: SpellbookService.OpenRadialAt(x, y); break;
                case 4:
                    var hit = UiHost.HitTest(x, y);
                    if (hit != null && (hit == KnobPanelService.StandaloneWindow || SpellbookService.OwnsStandaloneWindow(hit)))
                        *value = 1;
                    break;
#if !NWNANALOG_STANDALONE
                case 5: case 6: case 7: case 8: case 9:
                    if (SpellbookService.StandaloneMouseChord(command - 4, x, y)) *value = 1;
                    break;
#endif
                default: throw new ArgumentOutOfRangeException(nameof(command));
            }
            *value |= session.Flags;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

#if NWNANALOG_STANDALONE
    // A stock modal or editing control took this press before UiHost.
    // CX still needs its lifetime, including the ordinary physical key-up.
    [UnmanagedCallersOnly]
    public static int CxSpellKeyHeld(int generation, long view, int key)
    {
        try
        {
            if (!Spellbook(generation, view).Installed || key <= 0)
                throw new InvalidOperationException("Inactive or invalid spell key.");
            SpellbookService.WindowKeyDown((uint)key);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
#endif

    [UnmanagedCallersOnly]
    public static int CxSpellKey(int generation, long view, int key, byte* text, byte* paste, int* result)
    {
        try
        {
            var session = Spellbook(generation, view);
            if (!session.Installed || result == null) throw new InvalidOperationException("Inactive spellbook input.");
            session.Paste = Text(paste);
            try
            {
                bool used;
#if NWNANALOG_STANDALONE
                if (key > 0 && session.Window.Focused && !session.Window.Modal && GameGate.InGame &&
                    KnobPanelService.PeekEats((uint)key)) used = true;
                else
#endif
                if (KnobPanelService.StandaloneWindow?.WantsKeyboard == true)
                {
                    var input = session.Window;
                    used = input.Focused && !input.Modal && GameGate.InGame &&
                        SettingsKeySource.Dispatch(key, text, input.Modifiers);
                }
                else
                {
                    used = SpellbookService.StandaloneKey(checked((uint)key));
                    if (SpellbookService.StandaloneTyping && Text(text) is { Length: > 0 } typed)
                        used |= SpellbookService.StandaloneText(typed);
                }
                *result = session.Flags | (used ? 1 : 0);
            }
            finally { session.Paste = ""; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxSpellEvent(int generation, long view, nint context,
        delegate* unmanaged<nint, byte*, uint, uint, int, int, int, int, int, float*, byte*, void> emit)
    {
        try
        {
            var session = Spellbook(generation, view);
            if (emit == null) throw new ArgumentNullException(nameof(emit));
            if (!session.Events.TryDequeue(out var action)) return 0;
            Vector3 at = action.Position;
            fixed (byte* kind = Encoding.UTF8.GetBytes(action.Kind + "\0"))
            fixed (byte* message = Encoding.UTF8.GetBytes(action.Text + "\0"))
                emit(context, kind, action.Spell, action.Target, action.Class, action.Domain, action.Meta,
                     action.Spontaneous ? 1 : 0, action.Slot, &at.X, message);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed unsafe class SpellbookConnection : IDisposable
{
    internal readonly record struct Request(string Kind, uint Spell = 0, uint Target = TargetSnapshot.Invalid,
        int Class = 0, int Domain = 0, int Meta = 0, bool Spontaneous = false, int Slot = -1,
        Vector3 Position = default, string Text = "");

    internal readonly int Generation;
    internal readonly long View;
    internal readonly SpellbookInput Input;
    internal readonly SpellbookWindowInput Window;
    internal readonly Queue<Request> Events = new();
    internal int ClassesReceived = -1, StockSlot = -1;
    internal string Paste = "";
#if NWNANALOG_STANDALONE
    private readonly SpellbookWindows _windows;
    internal bool Installed => _windows.Installed;
#else
    internal bool Installed { get; private set; }
    private readonly KnobPanel.WindowKeys _settingsKeys;
#endif
    private readonly delegate* unmanaged<long, uint, int*, int*, float*, byte*, int, int> _lookup;

    internal SpellbookConnection(int generation, long view, uint player, string character, ReadOnlySpan<uint> key,
        delegate* unmanaged<long, uint, int*, int*, float*, byte*, int, int> lookup,
#if NWNANALOG_STANDALONE
        delegate* unmanaged<long, int, int> down,
#endif
        delegate* unmanaged<long, byte*, int> windowKey,
        delegate* unmanaged<long, int, byte*, int, int> windowName)
    {
        Generation = generation;
        View = view;
        _lookup = lookup;
        var source = new SettingsKeySource(view, windowKey, windowName);
        Input = new()
        {
            PlayerOid = player, CharacterKey = character, Lookup = LookUp,
            DirectCast = (spell, target, pos, cls, domain, meta, spontaneous) =>
                Events.Enqueue(new("cast", spell, target, cls, domain, meta, spontaneous, Position: pos)),
            Cursor = (packed, sla) => Packed("cursor", packed, sla),
            Memorize = (cls, spell, slot, domain, meta) =>
            {
                Events.Enqueue(new("memorize", spell, Class: cls, Domain: domain, Meta: meta, Slot: slot));
                return true;
            },
            Unmemorize = (cls, level, slot) =>
            {
                Events.Enqueue(new("unmemorize", Class: cls, Domain: level, Slot: slot));
                return true;
            },
            Examine = spell => Events.Enqueue(new("examine", spell)),
#if !NWNANALOG_STANDALONE
            Sound = name => Events.Enqueue(new("sound", Text: name))
#endif
        };
        Window = new()
        {
            Escape = key[0], Return = key[1], KpEnter = key[2], Backspace = key[3], Delete = key[4],
            Tab = key[5], Left = key[6], Right = key[7], Up = key[8], Down = key[9], Home = key[10],
            End = key[11], F2 = key[12], A = key[13], C = key[14], E = key[15], Q = key[16], V = key[17], X = key[18],
            WindowKey = source.Code,
            StockQuickSlot = StockQuickSlot,
            AssignSpell = (slot, packed, sla) => { Packed("bind", packed, sla, slot); return true; },
            CopyText = text => { Events.Enqueue(new("copy", Text: text)); return true; },
            PasteText = () => Paste
        };
#if NWNANALOG_STANDALONE
        var controls = key[19..].ToArray();
        _windows = new(Input, Window, () => source.Bind(Window, Window.Escape, Window.Return, Window.KpEnter,
            down, () => Window.Focused, controls, () => Window.Modifiers));
#else
        _settingsKeys = source.Bind(Window, Window.Escape, Window.Return, Window.KpEnter,
            key[19..], () => Window.Modifiers);
#endif
    }

    private int StockQuickSlot(int x, int y)
        => x == Window.MouseX && y == Window.MouseY ? StockSlot : -1;

    private void Packed(string kind, long packed, bool sla, int slot = -1)
    {
        RustHost.SpellUnpackId(packed, out ushort spell, out byte cls, out byte domain, out byte meta, out bool spontaneous);
        Events.Enqueue(new(kind, spell, Class: cls, Domain: domain, Meta: meta, Spontaneous: spontaneous, Slot: slot,
            Text: sla ? "sla" : ""));
    }

    private SpellbookTargetInput? LookUp(uint id)
    {
        Span<byte> name = stackalloc byte[256];
        int type, attitude;
        Vector3 at = default;
        int length;
        fixed (byte* p = name) length = _lookup(View, id, &type, &attitude, &at.X, p, name.Length);
        if (length == 0) return null;
        if (length < 0) throw new InvalidDataException("Lost the current spell target source.");
        if (length > name.Length)
        {
            name = new byte[length];
            fixed (byte* p = name)
                if (_lookup(View, id, &type, &attitude, &at.X, p, length) != length)
                    throw new InvalidOperationException("Target changed during spell lookup.");
        }
        return new()
        {
            Type = checked((byte)type), Attitude = checked((byte)attitude), Position = at,
            OverrideName = Encoding.UTF8.GetString(name[..(length - 1)])
        };
    }

    internal void Activate(ExtenderLog log)
    {
#if NWNANALOG_STANDALONE
        _windows.Activate(log, CX.Alloy.AlloyRenderer.PoseHooks);
#else
        if (Installed) return;
        KnobPanelService.StandaloneKeys(_settingsKeys);
        try
        {
            SpellbookService.InstallStandalone(log, Input, Window);
            Installed = true;
        }
        catch
        {
            KnobPanelService.StandaloneKeys(null);
            throw;
        }
#endif
    }

    internal int Flags =>
        (SpellbookService.StandaloneKeyboard || KnobPanelService.StandaloneWindow?.WantsKeyboard == true ? 2 : 0) |
        (SpellbookService.StandaloneTyping || KnobPanelService.StandalonePanel?.Editing == true ? 4 : 0) |
        (SpellbookService.StandaloneBook.Open ? 8 : 0) | (SpellbookService.StandaloneQuickcast.Open ? 16 : 0) |
        (SpellbookService.StandaloneRadial.Open ? 32 : 0) | (SpellbookService.StandaloneContext.Open ? 64 : 0);

    internal object? Stats()
    {
        if (!Installed) return null;
        var draws = SpellbookService.StandaloneDraws;
        var snap = SpellbookService.StandaloneSnapshot;
        return new
        {
            generation = Generation, player = Input.PlayerOid, view = View.ToString(System.Globalization.CultureInfo.InvariantCulture), flags = Flags,
            draws = new[] { draws.Book, draws.Quickcast, draws.Radial, draws.Context },
            spells = Input.Spells.Length, classes = snap.Classes.Count, ready = snap.ReadySpells.Count,
            icons = SpellbookService.StandaloneIconCount, target = snap.Target.Oid, events = Events.Count,
            check = SpellbookCheck.Capture(Input, snap)
        };
    }

    public void Dispose()
    {
        try
        {
#if NWNANALOG_STANDALONE
            _windows.Dispose();
#else
            if (Installed)
            {
                try { KnobPanelService.StandaloneKeys(null); }
                finally { SpellbookService.ReleaseStandalone(); }
            }
#endif
        }
        finally
        {
#if !NWNANALOG_STANDALONE
            Installed = false;
#endif
            Events.Clear();
#if NWNANALOG_STANDALONE
            if (StandaloneSpellCatalog.Owner == Input) StandaloneSpellCatalog.Release(Input);
#endif
        }
    }
}
