using System.Diagnostics.CodeAnalysis;
using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using CX.Services.Dialog;
using CX.Services.NuiItems;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// One synchronous world item read. Slot zero has no wearer. The spans borrow this value and expose
// only the words and colors actually supplied for the current item.
[StructLayout(LayoutKind.Sequential)]
public struct NuiWorldItemInput
{
    [InlineArray(19)]
    internal struct ModelBuffer { private ushort _first; }
    [InlineArray(6)]
    internal struct ColorBuffer { private byte _first; }

    internal long OwnerNative, OwnerKnown, ItemNative, ItemKnown;
    internal uint Owner, Slot;
    internal int BaseItem, Gender, ModelCount, ColorCount;
    internal ModelBuffer Models;
    internal ColorBuffer Colors;

    [UnscopedRef]
    internal readonly ReadOnlySpan<ushort> ModelWords => Models[..ModelCount];
    [UnscopedRef]
    internal readonly ReadOnlySpan<byte> ColorBytes => Colors[..ColorCount];
}

public static unsafe partial class LiveClient
{
    private static ChatConnection? _chat;

    private static ChatConnection Chat(int generation, long view)
    {
        RequireOwner();
        if (_area?.Generation != generation || _chat is not { } chat || chat.View != view ||
            !ChatService.StandaloneActive || !ChatService.StandaloneAreaActive)
            throw new InvalidOperationException("Chat input from a retired session or area.");
        return chat;
    }

    private static void ReleaseChatArea()
    {
        try { _chat?.ReleaseVoice(); }
        finally { ChatService.ReleaseStandaloneArea(); }
    }

    internal static void ReleaseChat()
    {
        try
        {
            try { ReleasePlates(); }
            finally { ReleaseDialog(); }
        }
        finally
        {
            try { _chat?.ReleaseVoice(); }
            finally
            {
                try { ChatService.ReleaseStandalone(); }
                finally { _chat = null; }
            }
        }
    }

    [UnmanagedCallersOnly]
    public static int CxChatBegin(int generation, long view, int* keys, int count,
        delegate* unmanaged<long, uint, byte*, int, int> nuiLabel,
        delegate* unmanaged<long, uint*, float*, nint, delegate* unmanaged<nint, uint, int, byte*, float*, int>, int> area,
        delegate* unmanaged<long, uint, byte*, int, int> label,
        delegate* unmanaged<long, int, byte*, int, int*, int*, int*, byte*, uint*, int> lookRow,
        delegate* unmanaged<long, int, int, int, ushort*, byte*, byte*, int*, int*, int*, byte*, int, int*, int, int*, uint, int*, int> lookIcon,
        delegate* unmanaged<long, int, ushort*, byte*, int, byte*, int, int*, int, int*, int> lookWorld,
        delegate* unmanaged<long, int, byte*, byte*, int, int> appearance,
        delegate* unmanaged<long, int, int, byte*, int, int> appearanceResource,
        delegate* unmanaged<long, uint, int> creatureCount,
        delegate* unmanaged<long, uint, byte*, int, int> creatureIdle,
        delegate* unmanaged<long, uint*, nint, int, byte*, byte*, float*, int*, byte*, int*, byte*,
            int*, int*, byte*, int, int*, int*, int*, int*, int*, int*, int> creaturePiece,
        delegate* unmanaged<long, uint*, int, uint, int, byte*, int, float*, int*, int> hand,
        delegate* unmanaged<long, uint, NuiWorldItemInput*, byte*, int, int*, int*, int> worldItem,
        delegate* unmanaged<long, uint*, int, ushort*, byte*, byte*, int, ushort*, nint*, int> armor,
        delegate* unmanaged<nint, void> releaseArmor,
        delegate* unmanaged<long, uint, int, byte*, int, int> materialParams,
        delegate* unmanaged<long, int> effectRows,
        delegate* unmanaged<long, int, ushort, byte, int, byte*, byte*, byte*, byte*, int, int*, float*, int*, float*, int*, nint*, NuiProgramInput*, int> effect,
        delegate* unmanaged<long, uint, nint, delegate* unmanaged<nint, NuiEffectSourceInput*, int>, int> effectSources,
        delegate* unmanaged<long, int, nint> effectCurves,
        delegate* unmanaged<nint, int, float*, int> curveSample,
        delegate* unmanaged<nint, int> curveRelease,
        delegate* unmanaged<long, ushort, float, float, float, nint*, int> effectAudio,
        delegate* unmanaged<nint, float, float, float, int> audioMove,
        delegate* unmanaged<nint, int> audioRelease,
        delegate* unmanaged<nint, float, float*, int, int> pulseAdvance,
        delegate* unmanaged<nint, int> pulsePublished,
        delegate* unmanaged<long, int, float, nint*, int> modelPhase,
        delegate* unmanaged<nint, float, int> modelStep)
    {
        try
        {
            RequireOwner();
            if (_area?.Generation != generation || _ui == 0 || view == 0 || keys == null || count != 19 || nuiLabel == null || area == null || label == null ||
                lookRow == null || lookIcon == null || lookWorld == null || appearance == null || appearanceResource == null ||
                creatureCount == null || creatureIdle == null || creaturePiece == null || hand == null || worldItem == null ||
                armor == null || releaseArmor == null || materialParams == null || effectRows == null || effect == null || effectSources == null ||
                effectCurves == null || curveSample == null || curveRelease == null ||
                effectAudio == null || audioMove == null || audioRelease == null ||
                pulseAdvance == null || pulsePublished == null || modelPhase == null || modelStep == null ||
                sizeof(NuiWorldItemInput) != 104 || sizeof(NuiEffectSourceInput) != 88 || sizeof(NuiProgramInput) != 72)
                throw new InvalidOperationException("Invalid chat session or keyboard.");
            if (_chat != null && _chat.View != view) ReleaseChat();
            if (_chat == null)
            {
                _chat = new ChatConnection(view, nuiLabel, area, label, lookRow, lookIcon, lookWorld, appearance,
                    appearanceResource, creatureCount, creatureIdle, creaturePiece, hand, worldItem, armor, releaseArmor, materialParams, effectRows, effect, effectSources,
                    effectCurves, curveSample, curveRelease, effectAudio, audioMove, audioRelease,
                    pulseAdvance, pulsePublished, modelPhase, modelStep);
                try
                {
                    ChatService.InstallStandalone(_log!, _chat);
                    ChatService.SetStandaloneKeys(new ReadOnlySpan<int>(keys, count));
                }
                catch { ReleaseChat(); throw; }
            }
            if (!ChatService.StandaloneAreaActive) ChatService.BeginStandaloneArea();
            if (_chat.VoiceWindow == null) _chat.InstallVoice();
            StartDialog(_chat, (uint)keys[2], (uint)keys[6]);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatClose(long view)
    {
        try
        {
            if (_chat == null) return 0;
            RequireOwner();
            if (view != _chat.View) throw new InvalidOperationException("Stale chat disconnect.");
            ReleaseChat();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatState(int generation, long view, int focused, int hour, int minutesPerHour, int foreground, int modal)
    {
        try
        {
            var chat = Chat(generation, view);
            bool front = InputBit(foreground);
            bool lostWindow = chat.Foreground == true && !front;
            if (chat.Foreground != front)
            {
                ChatService.SetStandaloneForeground(front);
                chat.Foreground = front;
            }
            if (InputBit(modal) || !front)
            {
                if (DialogService.StandaloneStock) _area!.CancelConversationPointer();
                if (CX.Services.Camera.TabTargetFrame.Dragging)
                {
                    // A modal may consume the release of this left-button grab.
                    CX.Services.Camera.TabTargetFrame.CancelStandaloneDrag();
                }
            }
            bool prior = chat.Focused;
            chat.Focused = InputBit(focused);
            // A revealed inventory can have a grab while the rest of the HUD is suspended.
            if (lostWindow) UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
#if !NWNANALOG_STANDALONE
            if (lostWindow || (prior && !chat.Focused))
                CX.Services.Inventory.InventoryService.StandalonePointerLost();
#endif
            if (prior && !chat.Focused)
            {
                CX.Services.Camera.TabTargetFrame.CancelStandaloneDrag();
                ChatService.StandaloneFocusLost();
                VoiceMenu.Panel.CancelGrab();
            }
            ChatService.SetStandaloneClock(hour, minutesPerHour);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxVoicePage(int generation, long view, long revision, int count, int* keys, byte** labels)
    {
        try
        {
            var chat = Chat(generation, view);
            if (count < 0 || count > ushort.MaxValue || count != 0 && (keys == null || labels == null))
                throw new InvalidDataException("Invalid Quick Chat category.");
            var rows = new (byte Hotkey, string Text)[count];
            for (int i = 0; i < count; ++i)
                rows[i] = (checked((byte)keys[i]), Text(labels[i]));
            chat.SetVoicePage(revision, count == 0 ? null : rows);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatRoster(int generation, long view, uint local, uint* players, byte** characters, byte** accounts, int count)
    {
        try
        {
            var chat = Chat(generation, view);
            if (count < 0 || count > 0 && (players == null || characters == null || accounts == null))
                throw new InvalidDataException("Invalid chat roster.");
            var entries = new Dictionary<uint,(string Character,string Account)>();
            for (int i = 0; i < count; i++)
                entries.Add(players[i], (ChatConnection.ByteText(Text(characters[i])), ChatConnection.ByteText(Text(accounts[i]))));
            chat.SetRoster(local, entries);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatLine(int generation, long view, uint mask, int minor, uint player, byte* portrait, byte* line, int length)
    {
        try
        {
            var chat = Chat(generation, view);
            if (length < 0 || (length != 0 && line == null)) throw new InvalidDataException("Invalid chat line.");
            ChatService.AppendStandalone(Encoding.Latin1.GetString(new ReadOnlySpan<byte>(line, length)), mask, minor, player, Text(portrait));
            ++chat.Delivered;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatWindowKey(int generation, long view, int key, int shift, int ctrl, int alt,
        int modal, int cutscene, int typing, int targeting, byte* entered, byte* paste, int* result)
    {
        try
        {
            var chat = Chat(generation, view);
            chat.Paste = Text(paste);
            try
            {
                // A conversation opened with the HUD hidden has the real
                // foreground window, while the chat keyboard stays suspended.
#if NWNANALOG_STANDALONE
                bool handled = false;
                if (key > 0 && (DialogService.StandaloneVisible || DialogService.StandaloneStock))
                {
                    var session = Nui(_deviceConnection);
                    var under = new UiInputService.EscUnder(InputBit(modal), InputBit(cutscene),
                        session.EscapeContext, session.Editing, InputBit(typing), InputBit(targeting));
                    handled = DialogKey((uint)key, InputBit(shift), InputBit(ctrl), InputBit(alt),
                        chat.Foreground == true, ChatService.WantsKey, under);
                }
#else
                bool dialog = DialogService.StandaloneStock ? chat.Foreground == true :
                    chat.Focused && DialogService.StandaloneVisible;
                bool handled = key > 0 && dialog && !ChatService.WantsKey &&
                    DialogService.StandaloneKey((uint)key, InputBit(shift), InputBit(ctrl), InputBit(alt));
#endif
                if (!handled && key > 0)
                    handled = ChatService.StandaloneKey((uint)key, InputBit(shift), InputBit(ctrl), InputBit(alt));
                if (!handled && *entered != 0) handled = ChatService.StandaloneText(Text(entered));
                *result = (handled ? 1 : 0) | (ChatService.WantsKey ? 2 : 0);
            }
            finally { chat.Paste = ""; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatPointer(int generation, long view, int button, int down, int x, int y, int wheel, int shift, int stockGui, int* result)
    {
        try
        {
            var chat = Chat(generation, view);
            bool press = InputBit(down);
            CX.Services.Camera.TabTargetFrame.StandalonePointer(x, y);
            bool hasPanel = DialogService.StandaloneStock && chat.Foreground == true;
            if (hasPanel && _area!.ConversationCaptured && wheel == 0 && (button == 0 || button == 1 && !press))
            {
                // Keep the drag until its actual release, even over a different window.
                _area.ConversationPointer(x, y, button, press);
                *result = 1 | (ChatService.WantsKey ? 2 : 0);
                return 0;
            }
            // Click-away can close on button-down. The matching release
            // still belongs to CX's grab, including during a focus change.
            if (ItemMenuService.IsOpen || (!press && wheel == 0 && button > 0 && UiHost.HasPointerGrab))
            {
                if (ItemMenuService.IsOpen) ItemMenuService.OnPointer(x, y);
                // CX's popup pass precedes focus changes and covered controls.
#if NWNANALOG_STANDALONE
                bool taken = RouteHudPointer(_area?.Inventory?.Input, button, press, x, y, wheel,
                    chat.NuiCovers(x, y), InputBit(stockGui));
                *result = (taken ? 1 : 0) | (ChatService.WantsKey ? 2 : 0);
#else
                var under = new UiInputService.PointerUnder(chat.NuiCovers(x, y), InputBit(stockGui),
                    UiInputService.MenuWindowAt(x, y));
                var outcome = wheel != 0 ? UiInputService.RouteWheel(wheel, x, y, under)
                    : button == 0 ? UiInputService.RouteMotion(x, y, under)
                    : press ? UiInputService.RoutePress(checked((byte)button), x, y, under)
                    : UiInputService.RouteRelease(checked((byte)button), x, y, under);
                *result = (outcome == UiInputService.PointerOutcome.Taken ? 1 : 0) | (ChatService.WantsKey ? 2 : 0);
#endif
                return 0;
            }
            int row = hasPanel ? _area!.ConversationHit(x, y) : -2;
            bool stock = InputBit(stockGui) || row != -2 && press;
#if NWNANALOG_STANDALONE
            bool handled = RouteHudPointer(_area?.Inventory?.Input, button, press, x, y, wheel, chat.NuiCovers(x, y), stock);
#else
            bool handled = ChatService.StandalonePointer(button, press, x, y, wheel, InputBit(shift), stock);
#endif
            if (stock)
            {
                if (wheel != 0) ++chat.StockWheels;
                else ++chat.StockPresses;
                if (handled) ++chat.StockConsumed;
            }
            // The normal UiHost route gets first refusal, including grabs
            // and chat windows in front of a stock control.
            if (!handled && hasPanel && (!chat.Focused || !chat.NuiCovers(x, y)))
            {
                handled = _area!.ConversationPointer(x, y, button, press);
                if (!handled && row != -2)
                {
                    if (wheel != 0) _area.ScrollConversation(x, y, wheel);
                    else if (button == 1 && press && row >= 0) PickStockReply(row);
                    handled = true;
                }
            }
            *result = (handled ? 1 : 0) | (ChatService.WantsKey ? 2 : 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatBounds(int generation, long view, float* result)
    {
        try
        {
            Chat(generation, view);
            var main = ChatService.MainWindow ?? throw new InvalidOperationException("No CX main chat window.");
            new System.Numerics.Vector4(main.X, main.Y, main.W, main.H).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatHit(int generation, long view, int x, int y, int* result)
    {
        try
        {
            var chat = Chat(generation, view);
            var hit = CX.Framework.GameGate.InGame ? UiHost.HitTest(x, y) : null;
            // Identify CX's own voice hit for the active game menu lease.
            // A server menu also captures a click outside its own rectangle.
            *result = CX.Framework.GameGate.InGame && ItemMenuService.IsOpen ? 3 :
                hit != null && hit == chat.VoiceWindow ? 2 :
                ChatService.OwnsStandaloneWindow(hit) || hit != null && (hit == DialogService.StandaloneWindow ||
                    hit == CX.Services.Camera.TabTargetFrame.StandaloneWindow) ||
                DialogService.StandaloneStock && (_area!.ConversationCaptured || _area.ConversationHit(x, y) != -2) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatTell(int generation, long view, byte* name, int account)
    {
        try
        {
            var chat = Chat(generation, view);
            var target = ChatConnection.ByteText(Text(name));
            if (InputBit(account))
            {
                uint? player = chat.AccountId(target);
                if (player is not uint id || chat.NameOf(id) is not { Length: > 0 } character || chat.Resolve(character) != id)
                {
                    chat.Events.Enqueue(("notice", 0, -1, "", "Could not confirm the current character for this account."));
                    return 0;
                }
                target = character;
            }
            ChatService.StartTell(target);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxChatEvent(int generation, long view, nint context,
        delegate* unmanaged<nint, byte*, int, long, byte*, byte*, void> emit)
    {
        try
        {
            var chat = Chat(generation, view);
            if (context == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            if (!chat.Events.TryDequeue(out var action)) return 0;
            fixed (byte* kind = Encoding.UTF8.GetBytes(action.Kind + "\0"))
            fixed (byte* name = Encoding.UTF8.GetBytes(action.Name + "\0"))
            fixed (byte* body = Encoding.UTF8.GetBytes(action.Body + "\0"))
                emit(context, kind, action.Code, action.Id, name, body);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

// The roster and connection are gameplay data. Chat windows, the message
// history, filtering, the edit buffer and recipient choice stay in CX.
internal sealed unsafe partial class ChatConnection : ChatService.IStandaloneInput, ChatService.IStandaloneFacts
{
    private readonly delegate* unmanaged<long, uint*, float*, nint, delegate* unmanaged<nint, uint, int, byte*, float*, int>, int> _area;
    private readonly delegate* unmanaged<long, uint, byte*, int, int> _label;
    internal readonly long View;
    private int _areaReads, _areaCount, _namedVisible, _labels;
    private readonly delegate* unmanaged<long, uint, byte*, int, int> _nuiLabel;
    private readonly delegate* unmanaged<long, uint, NuiWorldItemInput*, byte*, int, int*, int*, int> _worldItem;
    private Dictionary<uint,(string Character,string Account)> _players = new();
    private string[] _online = [];
    private uint? _local;
    internal int Delivered, Sent, FocusEvents;
    internal int StockPresses, StockWheels, StockConsumed;
    public bool Focused { get; internal set; }
    internal bool? Foreground { get; set; }

    internal ChatConnection(long view, delegate* unmanaged<long, uint, byte*, int, int> nuiLabel,
        delegate* unmanaged<long, uint*, float*, nint, delegate* unmanaged<nint, uint, int, byte*, float*, int>, int> area,
        delegate* unmanaged<long, uint, byte*, int, int> label,
        delegate* unmanaged<long, int, byte*, int, int*, int*, int*, byte*, uint*, int> lookRow,
        delegate* unmanaged<long, int, int, int, ushort*, byte*, byte*, int*, int*, int*, byte*, int, int*, int, int*, uint, int*, int> lookIcon,
        delegate* unmanaged<long, int, ushort*, byte*, int, byte*, int, int*, int, int*, int> lookWorld,
        delegate* unmanaged<long, int, byte*, byte*, int, int> appearance,
        delegate* unmanaged<long, int, int, byte*, int, int> appearanceResource,
        delegate* unmanaged<long, uint, int> creatureCount,
        delegate* unmanaged<long, uint, byte*, int, int> creatureIdle,
        delegate* unmanaged<long, uint*, nint, int, byte*, byte*, float*, int*, byte*, int*, byte*,
            int*, int*, byte*, int, int*, int*, int*, int*, int*, int*, int> creaturePiece,
        delegate* unmanaged<long, uint*, int, uint, int, byte*, int, float*, int*, int> hand,
        delegate* unmanaged<long, uint, NuiWorldItemInput*, byte*, int, int*, int*, int> worldItem,
        delegate* unmanaged<long, uint*, int, ushort*, byte*, byte*, int, ushort*, nint*, int> armor,
        delegate* unmanaged<nint, void> releaseArmor,
        delegate* unmanaged<long, uint, int, byte*, int, int> materialParams,
        delegate* unmanaged<long, int> effectRows,
        delegate* unmanaged<long, int, ushort, byte, int, byte*, byte*, byte*, byte*, int, int*, float*, int*, float*, int*, nint*, NuiProgramInput*, int> effect,
        delegate* unmanaged<long, uint, nint, delegate* unmanaged<nint, NuiEffectSourceInput*, int>, int> effectSources,
        delegate* unmanaged<long, int, nint> effectCurves,
        delegate* unmanaged<nint, int, float*, int> curveSample,
        delegate* unmanaged<nint, int> curveRelease,
        delegate* unmanaged<long, ushort, float, float, float, nint*, int> effectAudio,
        delegate* unmanaged<nint, float, float, float, int> audioMove,
        delegate* unmanaged<nint, int> audioRelease,
        delegate* unmanaged<nint, float, float*, int, int> pulseAdvance,
        delegate* unmanaged<nint, int> pulsePublished,
        delegate* unmanaged<long, int, float, nint*, int> modelPhase,
        delegate* unmanaged<nint, float, int> modelStep)
    {
        View = view;
        _nuiLabel = nuiLabel;
        _lookRow = lookRow;
        _lookIcon = lookIcon;
        _lookWorld = lookWorld;
        _appearance = appearance;
        _appearanceResource = appearanceResource;
        _creatureCount = creatureCount;
        _creatureIdle = creatureIdle;
        _creaturePiece = creaturePiece;
        _hand = hand;
        _worldItem = worldItem;
        _armor = armor;
        _releaseArmor = releaseArmor;
        _materialParams = materialParams;
        _effectRows = effectRows;
        _effect = effect;
        _effectSources = effectSources;
        _effectCurves = effectCurves;
        _curveSample = curveSample;
        _curveRelease = curveRelease;
        _effectAudio = effectAudio;
        _audioMove = audioMove;
        _audioRelease = audioRelease;
        _pulseAdvance = pulseAdvance;
        _pulsePublished = pulsePublished;
        _modelPhase = modelPhase;
        _modelStep = modelStep;
        _area = area;
        _label = label;
    }

    internal bool TryNuiWorldItem(uint item, out NuiWorldItemInput input) =>
        TryNuiWorldItem(item, out input, null, 0, null, null);

    internal bool TryNuiWorldItem(uint item, out NuiWorldItemInput input,
        byte* name, int capacity, int* length, int* stack)
    {
        NuiWorldItemInput row = default;
        int result = _worldItem(View, item, &row, name, capacity, length, stack);
        if (result is not (0 or 1))
            throw new InvalidOperationException("Invalid NUI world item input.");
        input = row;
        return result == 1;
    }

    public string ChannelLabel(uint strref)
    {
        if (strref is < 66751 or > 66756) throw new ArgumentOutOfRangeException(nameof(strref));
        _labels |= 1 << (int)(strref - 66751);
        return ReadLabel(_label, strref);
    }

    internal string NuiLabel(uint strref) => ReadLabel(_nuiLabel, strref);

    private string ReadLabel(delegate* unmanaged<long, uint, byte*, int, int> read, uint strref)
    {
        byte* local = stackalloc byte[128];
        int length = read(View, strref, local, 128);
        if (length < 0) throw new InvalidOperationException("Lost the active language table.");
        if (length <= 128) return Encoding.UTF8.GetString(local, length);
        byte[] data = new byte[length];
        fixed (byte* p = data)
            if (read(View, strref, p, length) != length) throw new InvalidOperationException("Language table changed during read.");
        return Encoding.UTF8.GetString(data);
    }

    [UnmanagedCallersOnly]
    private static int ReadCreature(nint context, uint id, int visible, byte* name, float* position)
    {
        try
        {
            var rows = (List<ChatService.AreaCreature>)GCHandle.FromIntPtr(context).Target!;
            rows.Add(new(id, visible != 0, ByteText(Marshal.PtrToStringUTF8((nint)name)!),
                new Vector3(position[0], position[1], position[2])));
            return 0;
        }
        catch { return 1; }
    }

    public (uint ControlledId, Vector3 ControlledPosition, IReadOnlyList<ChatService.AreaCreature> AreaCreatures) CompletionArea()
    {
        var rows = new List<ChatService.AreaCreature>();
        var handle = GCHandle.Alloc(rows);
        try
        {
            uint self;
            float* origin = stackalloc float[3];
            if (_area(View, &self, origin, GCHandle.ToIntPtr(handle), &ReadCreature) != rows.Count)
                throw new InvalidOperationException("Lost the active chat completion area.");
            ++_areaReads;
            _areaCount = rows.Count;
            uint actor = self;
            _namedVisible = rows.Count(row => row.Visible && row.Id != actor && row.Name.Length != 0);
            return (self, new Vector3(origin[0], origin[1], origin[2]), rows);
        }
        finally { handle.Free(); }
    }

    public bool NuiCovers(float x, float y) => LiveClient.NuiCovers(x, y);

    public byte[] EngineBytes(string text) => WindowInputs.EncodeChat(text);
    internal static string ByteText(string text) => Encoding.Latin1.GetString(WindowInputs.EncodeChat(text));

    internal void SetRoster(uint local, Dictionary<uint,(string Character,string Account)> entries)
    {
        _players = entries;
        _local = entries.ContainsKey(local) ? local : null;
        _online = entries.Values.Select(row => row.Character).Where(s => s.Length > 0).ToArray();
    }

    public uint? LocalIngestId() => _local;
    public IReadOnlyList<string> OnlineNames() => _online;
    public string? NameOf(uint id) => _players.TryGetValue(id, out var row) && row.Character.Length > 0 ? row.Character : null;
    internal uint? AccountId(string account)
    {
        if (account.Length == 0) return null;
        foreach (var p in _players) if (p.Value.Account == account) return p.Key;
        return null;
    }

    public uint? Resolve(string name)
    {
        if (name.Length == 0) return null;
        foreach (var p in _players) if (string.Equals(p.Value.Character, name, StringComparison.OrdinalIgnoreCase)) return p.Key;
        foreach (var p in _players) if (string.Equals(p.Value.Account, name, StringComparison.OrdinalIgnoreCase)) return p.Key;
        return null;
    }

    public void Send(Channel channel, uint? playerId, string? tellName, string text)
    {
        int wire = channel switch
        {
            Channel.Talk => 1, Channel.Shout => 2, Channel.Whisper => 3,
            Channel.Tell => 4, Channel.Party => 6, Channel.DM => 14,
            _ => throw new InvalidOperationException("Unsupported chat channel.")
        };
        ++Sent;
        Events.Enqueue(("send", wire, playerId is uint id ? id : -1L, tellName ?? "", text));
    }

    public void Typing(int eventType, int mode)
    {
        ++FocusEvents;
        Events.Enqueue(("typing", eventType, mode, "", ""));
    }

    internal Window? VoiceWindow { get; private set; }
    private long _voiceRevision;
    private readonly bool _checkVoice = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_VOICE_MENU_CHECK") == "1";

    internal void InstallVoice()
    {
        if (VoiceWindow != null) throw new InvalidOperationException("Quick Chat is already registered.");
        VoiceWindow = VoiceMenu.NewWindow();
        VoiceMenu.Panel.Select = index => Events.Enqueue(("voice", index, _voiceRevision, "", ""));
    }

    // Category changes invalidate uncollected clicks, but not the other chat events.
    private void DropVoiceEvents()
    {
        for (int n = Events.Count; n > 0; --n)
        {
            var action = Events.Dequeue();
            if (action.Kind != "voice") Events.Enqueue(action);
        }
    }

    internal void SetVoicePage(long revision, (byte Hotkey, string Text)[]? rows)
    {
        if (VoiceWindow == null || revision <= _voiceRevision)
            throw new InvalidOperationException("Stale Quick Chat category.");
        VoiceMenu.StandaloneCategory = rows;
        _voiceRevision = revision;
        DropVoiceEvents();
    }

    internal void ReleaseVoice()
    {
        if (VoiceWindow is not { } window) return;
        try
        {
            VoiceMenu.ReleaseStandaloneCategory();
            _voiceRevision = 0;
            DropVoiceEvents();
        }
        finally
        {
            VoiceMenu.Panel.Select = null;
            UiHost.Unregister(window);
            VoiceWindow = null;
        }
    }

    private object? VoiceStats()
    {
        if (!_checkVoice) return null;
        var panel = VoiceMenu.Panel;
        // Probe CX's actual clipped hit bands in physical window pixels.
        var first = new int[panel.Entries.Length];
        var last = new int[panel.Entries.Length];
        Array.Fill(first, -1);
        for (int y = (int)MathF.Ceiling(panel.Y); y < panel.Y + panel.H; ++y)
        {
            int row = panel.RowAt(y);
            if (row < 0) continue;
            if (first[row] < 0) first[row] = y;
            last[row] = y;
        }
        return new
        {
            window = VoiceWindow is { } registered && UiHost.Windows.Contains(registered),
            open = panel.Open, floating = panel.Floating, hidden = panel.Hidden, alpha = panel.Alpha,
            x = panel.X, y = panel.Y, w = panel.W, h = panel.H, revision = _voiceRevision,
            vertices = VoiceMenu.StandaloneVertices, hover = panel.Hover,
            rows = panel.Entries.Select((entry, i) => new
            {
                index = entry.Index, key = (int)entry.Key, text = entry.Text,
                y = first[i] < 0 ? -1 : (first[i] + last[i]) / 2
            }).ToArray()
        };
    }

    internal object Stats()
    {
        var main = ChatService.MainWindow;
        float[]? panel = null;
        foreach (var window in UiHost.Windows)
            if (ChatService.OwnsStandaloneWindow(window) && window.EscArea?.Invoke() is { } box)
                panel = [box.X, box.Y, box.W, box.H];
        int textCommands = 0, skinCommands = 0, portraits = 0;
        if (main != null && ChatService.StandaloneAreaActive)
        {
            foreach (var layer in UiHost.Layers)
            {
                var list = UiHostService.Windows(layer);
                for (int i = 0; i < list.CmdN; i++)
                {
                    var cmd = list.Cmds[i];
                    if (cmd.Kind is not (UiDrawKind.Text or UiDrawKind.Skin or UiDrawKind.Portrait)) continue;
                    for (int j = cmd.First; j < cmd.First + cmd.Count; j++)
                    {
                        int offset = j * VertexBatch.Floats;
                        float x = list.Verts[offset] + cmd.OffX, y = list.Verts[offset + 1] + cmd.OffY;
                        if (x < main.X || y < main.Y || x >= main.X + main.W || y >= main.Y + main.H) continue;
                        if (cmd.Kind == UiDrawKind.Text) ++textCommands;
                        else if (cmd.Kind == UiDrawKind.Skin) ++skinCommands;
                        else ++portraits;
                        break;
                    }
                }
            }
        }
        return new
        {
            view = View, delivered = Delivered, lines = ChatService.LineCount, roster = _players.Count,
            areaReads = _areaReads, creatures = _areaCount, namedVisible = _namedVisible, channelLabels = _labels,
            sent = Sent, focusEvents = FocusEvents, textCommands, skinCommands, portraits,
            stockPresses = StockPresses, stockWheels = StockWheels, stockConsumed = StockConsumed,
            active = ChatService.StandaloneAreaActive, keyboard = ChatService.WantsKey,
            editing = ChatService.IsTyping, length = ChatService.Edit.Length,
            panel, gear = ChatWindow.GearW, foreground = !CX.Framework.DesktopNotify.Background,
            voice = VoiceStats(),
            pending = Events.Count, x = main?.X, y = main?.Y, w = main?.W, h = main?.H
        };
    }
}
