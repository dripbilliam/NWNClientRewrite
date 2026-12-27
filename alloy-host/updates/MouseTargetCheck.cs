using System.Text.Json;
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Spellbook;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class MouseTargetCheck
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Facts
    {
        internal byte TakesObject, Ground, Spell, Kit, ValidHover, Decision;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_mouse_target_read(ref MouseLookService.WindowAction action, out Facts facts);

    private static Facts Read(ref MouseLookService.WindowAction action)
    {
        if (cxrs_mouse_target_read(ref action, out var facts) != 1)
            throw new InvalidDataException($"CX refused the installed prompt {action.Serial}, in game {GameGate.InGame}.");
        return facts;
    }

    private static int _unexpected;
    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte RejectUnexpected(int serial, uint id)
    {
        ++_unexpected;
        return 0;
    }

    private static void CheckPointer(int generation, long view, uint player, uint door)
    {
        if (player == door || MouseLookService.ActionHeld || RustHost.PointerCaptureStats().Active != 0 ||
            !MouseLookService.WalkAllowed(generation, view, player) ||
            MouseLookService.HideStandalone(generation, view, player, player) ||
            MouseLookService.HideStandalone(generation, view, player, door) ||
            MouseLookService.HideStandalone(generation, view, player, 0) ||
            MouseLookService.HideStandalone(generation, view, player, TargetSnapshot.Invalid))
            throw new InvalidDataException("Idle CX MouseLook suppressed a walk or a player pick.");
    }

    private static void Refused(int generation, long view, uint player)
    {
        if (RustHost.cxrs_mouse_pointer_walk(generation, view, player) != -1 ||
            RustHost.cxrs_mouse_hide_pick(generation, view, player, player) != -1)
            throw new InvalidDataException("CX returned a pointer decision for the wrong window.");
    }

    private static void CheckOwner(ref MouseLookService.WindowAction action, uint door)
    {
        long view = long.Parse(Environment.GetEnvironmentVariable("NWNANALOG_TARGET_VIEW")!);
        const int generation = 1;
        uint player = action.Player;
        var before = RustHost.MouseLookReport();
        var capture = RustHost.PointerCaptureStats();
        if (capture.Active != 0 || capture.OwnTrack != 0)
            throw new InvalidDataException("Expected the idle Windows capture service.");
        Refused(generation, view, player);
        for (int i = 0; i < 2; ++i)
        {
            MouseLookService.BindWindowTarget(generation, view, action.Player, &RejectUnexpected);
            try
            {
                CheckPointer(generation, view, player, door);
                Refused(generation + 1, view, player);
                Refused(generation, view + 1, player);
                Refused(generation, view, door);
                Task.Run(() => Refused(generation, view, player)).GetAwaiter().GetResult();
                try
                {
                    WindowInputs.PublishSession(true, hudHidden: true);
                    if (GameGate.InGame || !GameGate.InWorld)
                        throw new InvalidDataException("Missing hidden HUD world.");
                    CheckPointer(generation, view, player, door);
                }
                finally { WindowInputs.PublishSession(true); }
                if (RustHost.cxrs_mouse_target_bind(generation, view, action.Player, &RejectUnexpected) != 0 ||
                    RustHost.cxrs_mouse_target_bind(generation + 1, view, action.Player, null) != 0 ||
                    MouseLookService.ActivateStandalone(generation, view, ref action) || _unexpected != 0)
                    throw new InvalidDataException("A duplicate, stale or unready mouse target owner was admitted.");
            }
            finally { MouseLookService.ReleaseWindowTarget(generation, view, action.Player); }
            var released = RustHost.PointerCaptureStats();
            if (released.Active != 0 || released.Held != capture.Held || released.Warps != capture.Warps ||
                released.RawActive != capture.RawActive)
                throw new InvalidDataException("Idle Windows capture leaked across a player change.");
            Refused(generation, view, player);
            try
            {
                MouseLookService.WalkAllowed(generation, view, player);
                throw new InvalidDataException("Retired walk produced a verdict.");
            }
            catch (InvalidOperationException e) when (e.Message == "Stale CX pointer owner.") { }
            try
            {
                MouseLookService.HideStandalone(generation, view, player, player);
                throw new InvalidDataException("Retired pick produced a verdict.");
            }
            catch (InvalidOperationException e) when (e.Message == "Stale CX pointer owner.") { }
            if (RustHost.cxrs_mouse_target_bind(generation, view, action.Player, null) != 0 ||
                MouseLookService.ActivateStandalone(generation, view, ref action) || _unexpected != 0)
                throw new InvalidDataException("A detached mouse owner remained callable.");
        }
        var after = RustHost.MouseLookReport();
        if (after.SelfHidden != before.SelfHidden || after.WalksRefused != before.WalksRefused)
            throw new InvalidDataException("CX counted a refusal while idle.");
        Console.WriteLine("CX mouse pointer walk=allowed self=visible door=visible hidden=live owner=checked stale=refused released=2");
        Console.WriteLine("CX mouse capture windows=2 idle=clean retired=clean");
    }

    internal static void Run(SpellbookInput player, uint door, int[] fields)
    {
        if (sizeof(MouseLookService.WindowAction) != 40 || player.Lookup?.Invoke(door) is not { } hover)
            throw new InvalidDataException("Missing installed mouse target or action layout.");
        using var file = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
        int serial = 0, dual = 0, hostile = 0, ground = 0;
        int cursor = 0, self = 0, manual = 0, rejectedSelf = 0;
        var before = RustHost.MouseLookReport();
        if (sizeof(Facts) != 6 || !GameGate.InGame || RustHost.TargetFireReady || RustHost.AimAssistReady)
            throw new InvalidDataException("Recheck native mouse service availability.");
        foreach (var prompt in file.RootElement.GetProperty("mouseActions").EnumerateArray())
        {
            int spell = prompt[0].GetInt32();
            int[] values = prompt[1].Deserialize<int[]>()!;
            fixed (int* pairs = values)
            {
                var action = MouseLookService.WindowAction.Borrow(++serial, player.PlayerOid, door,
                    hover.Type, spell, pairs, values.Length, player);
                if (action.Player != player.PlayerOid || action.Hovered != door || action.HoveredKind != hover.Type ||
                    action.Serial != serial || action.SpellId != spell || action.Pairs != pairs ||
                    action.PairCount * 2 != values.Length || action.TargetType != fields[spell * 16 + 1] ||
                    (action.Hostile != 0) != (fields[spell * 16 + 4] != 0))
                    throw new InvalidDataException("Changed CX action or spell fields.");
                if (action.Hostile != 0) ++hostile;
                if ((action.TargetType & 3) == 3)
                {
                    if (values.Length < 4 || values[0] != 5 || values[2] != 5)
                        throw new InvalidDataException("Lost repeated self and creature entries.");
                    ++dual;
                }
                int j = 0;
                int[] kinds = [5, 5, 2, 6, 10, 9, 7];
                for (int i = 0; i < kinds.Length; ++i)
                    if ((action.TargetType & (1 << i)) != 0)
                    {
                        if (values[j++] != kinds[i] || values[j++] != 29)
                            throw new InvalidDataException("Incorrect spell cursor pair.");
                        if (kinds[i] == 2) ++ground;
                    }
                if (j != values.Length) throw new InvalidDataException("Extra spell cursor pair.");
                var atDoor = Read(ref action);
                if (atDoor.Spell != 1 || atDoor.Kit != 0 || (atDoor.Ground != 0) != ((action.TargetType & 4) != 0) ||
                    (atDoor.ValidHover != 0) != ((action.TargetType & 16) != 0))
                    throw new InvalidDataException("Native CX lost door, ground or spell inputs.");
                if (atDoor.ValidHover != 0)
                {
                    if (atDoor.Decision != 1) throw new InvalidDataException("CX ignored the hovered door.");
                    ++cursor;
                }

                var empty = MouseLookService.WindowAction.Borrow(serial, player.PlayerOid, TargetSnapshot.Invalid,
                    0, spell, pairs, values.Length, player);
                var noHover = Read(ref empty);
                if (noHover.ValidHover != 0 || noHover.Decision is not (0 or 2))
                    throw new InvalidDataException("An absent hover became a cursor click.");
                if (noHover.Decision == 2)
                {
                    if (noHover.Ground != 0 || action.Hostile != 0 || (action.TargetType & 1) == 0)
                        throw new InvalidDataException("Invalid native self-cast decision.");
                    ++self;
                }
                else ++manual;
                if ((action.TargetType & 3) == 1)
                {
                    var creature = MouseLookService.WindowAction.Borrow(serial, player.PlayerOid, player.PlayerOid,
                        5, spell, pairs, values.Length, player);
                    if (Read(ref creature).ValidHover != 0) throw new InvalidDataException("CX missed the creature mask.");
                    ++rejectedSelf;
                }
            }
        }
        if (dual == 0 || hostile == 0 || ground == 0) throw new InvalidDataException("Incomplete spell target coverage.");

        int* kit = stackalloc int[] { 2,55,5,55,10,55,9,55 };
        var item = MouseLookService.WindowAction.Borrow(1, player.PlayerOid, TargetSnapshot.Invalid, 0, -1, kit, 8, null);
        if (item.PairCount != 4 || item.Pairs != kit || item.TargetType != 0 || item.Hostile != 0 || item.SpellId != -1)
            throw new InvalidDataException("Nonspell prompt inherited stale spell flags.");
        var kitFacts = Read(ref item);
        var single = MouseLookService.WindowAction.Borrow(2, player.PlayerOid, TargetSnapshot.Invalid, 0,
            -1, kit + 2, 2, null);
        var dm = Read(ref single);
        var emptyPairs = MouseLookService.WindowAction.Borrow(3, player.PlayerOid, door, hover.Type,
            -1, null, 0, null);
        var none = Read(ref emptyPairs);
        if (kitFacts.Kit != 1 || kitFacts.Decision != 2 || dm.Kit != 0 || dm.Decision != 0 ||
            none.TakesObject != 0 || none.Decision != 0 || cursor == 0 || self == 0 || manual == 0 || rejectedSelf == 0)
            throw new InvalidDataException("Incomplete native action or kit checks.");
        emptyPairs.PairCount = 1;
        if (cxrs_mouse_target_read(ref emptyPairs, out _) != 0)
            throw new InvalidDataException("Native CX accepted a withdrawn pair list.");

        CheckOwner(ref item, door);
        if (RustHost.MouseLookReport().Fires != before.Fires || RustHost.TargetFireReady ||
            RustHost.AimAssistReady || TabTargetService.Lock != 0)
            throw new InvalidDataException("Reading CX target rules mutated live target state.");
        Console.WriteLine($"CX mouse rules door={cursor} self={self} manual={manual} mask={rejectedSelf} kit=distinct unready=refused fires=0");

        int rejected = 0;
        void Refuse(int kind, int spell, int[] values, SpellbookInput? source)
        {
            fixed (int* pairs = values)
            {
                try { MouseLookService.WindowAction.Borrow(1, player.PlayerOid, door, kind, spell, pairs, values.Length, source); }
                catch (InvalidDataException) { ++rejected; return; }
            }
            throw new InvalidDataException("Admitted invalid target facts.");
        }
        Refuse(0, -1, [5,17], null);
        Refuse(hover.Type, -1, [5], null);
        Refuse(hover.Type, -1, [-1,17], null);
        Refuse(hover.Type, -1, [5,-1], null);
        Refuse(hover.Type, fields.Length / 16, [5,29], player);
        Refuse(hover.Type, 0, [5,29], null);
        Refuse(hover.Type, 0, [5,29], new SpellbookInput { PlayerOid = player.PlayerOid });
        Console.WriteLine($"CX mouse actions rows={serial} duplicate={dual} hostile={hostile} ground={ground} rejected={rejected}");
    }
}