using CX.Services.Chat.Core;
using CX.Services.CombatText;
using CX.Services.Nameplate;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Exercise the real CX ring and live slots without a scene, actors or a window.
    private static void CheckCombatTextLifetime()
    {
        var table = new FloatyTable();
        var first = new PlateIdentity(0xffffffff, NameplateNative.TypeCreature, 0x80000001, 11, 21);
        var disclosed = first with { KnownLifetime = 22 };
        var replacement = first with { NativeLifetime = 12, KnownLifetime = 23 };
        var other = first with { Id = 0x80000005 };
        var damage = ColorRunParser.Parse("3");
        var banner = ColorRunParser.Parse("*hit*");
        void Note(PlateIdentity who, FloatyKind kind = FloatyKind.Damage)
        {
            if (!table.Note(who.Id, kind, kind == FloatyKind.Damage ? damage : banner, 1f, 1f, 1f, who))
                throw new InvalidOperationException("CX rejected a combat text lifetime probe entry.");
        }
        int Withdraw(PlateIdentity who) => table.WithdrawStandalone(who.Id, who.NativeLifetime, who.KnownLifetime);
        int Advance(long now) => table.Advance(now, 6, 1000f, 1500f);

        // Leave the 128-entry ring two slots from the end. The withdrawals
        // below must compact across the wrap without reordering survivors.
        for (int i = 0; i < 126; ++i)
        {
            Note(other);
            if (Advance(i) != 1 || Withdraw(other) != 1)
                throw new InvalidOperationException("CX retained a withdrawn combat text slot.");
        }
        Note(first);
        Note(disclosed);
        Note(first, FloatyKind.Banner);
        Note(other, FloatyKind.Banner);
        if (table.PendingCount != 4 || table.StandaloneIds().Length != 2 ||
            Withdraw(first) != 2 || Withdraw(first) != 0 || table.PendingCount != 2 ||
            Advance(126) != 2 || table.Live[0].Identity != disclosed || table.Live[1].Identity != other ||
            table.Live[0].Kind != FloatyKind.Damage || table.Live[1].Kind != FloatyKind.Banner)
            throw new InvalidOperationException("CX lost or reordered pending combat text at disclosure replacement.");

        // The same object number can identify a new actor before the old
        // withdrawal arrives. The replacement has its own stack and clock.
        Note(replacement);
        if (Advance(127) != 3 || table.Live[2].Identity != replacement || table.Live[2].Stack != 0)
            throw new InvalidOperationException("CX combat text crossed native lifetimes.");
        long sequence = table.Live[2].Seq;
        Note(disclosed, FloatyKind.Banner);
        Note(replacement);
        if (Withdraw(disclosed with { NativeLifetime = replacement.NativeLifetime }) != 0 ||
            Withdraw(disclosed) != 2 || Withdraw(disclosed) != 0 || table.LiveCount != 2 ||
            table.PendingCount != 1 || table.Live[0].Identity != other || table.Live[1].Seq != sequence ||
            Advance(128) != 3 || table.Live[2].Identity != replacement || table.Live[2].Stack != 1 ||
            table.PendingCount != 0 || table.Expired != 0 || table.Overflow != 0)
            throw new InvalidOperationException("CX withdrew the wrong live or pending combat text.");
        if (Advance(1127) != 2 || table.Expired != 1 || Advance(1128) != 1 || table.Expired != 2 ||
            table.Live[0].Identity != other || table.StandaloneIds() is not [0x80000005])
            throw new InvalidOperationException("CX confused combat text expiry with withdrawal.");

        Note(replacement);
        table.Clear();
        if (table.PendingCount != 0 || table.LiveCount != 0 || table.StandaloneIds().Length != 0 ||
            Advance(1129) != 0 || table.Expired != 2)
            throw new InvalidOperationException("CX retained combat text after area release.");
    }
}
