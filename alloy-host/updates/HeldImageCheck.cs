using CX.Alloy;
using CX.Framework;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;
using Held = CX.Services.Nui.HeldImageService;

namespace NWNAnalog.Upgrade;

internal static class HeldImageCheck
{
    internal static void Login(ExtenderLog log, Func<uint, bool> disclosed, Func<NuiItemIcons.ILookInput> looks)
    {
        if (ItemArtwork.Standalone || NuiFlush.StandaloneLive || Held.HoldsCursor)
            throw new InvalidDataException("Held login inherited a visible area.");
        var properties = new List<(string Name, int Value)>();
        HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected held event."));
        try
        {
            using var owner = NuklearContext.FromServer(log, disclosed, looks);
            var context = owner.Live.Context;
            Held.StartStandalone(context, log, static () => throw new InvalidDataException("Hidden pointer."), NuiItemIcons.LoadStandalone);
            try
            {
                owner.InstallDrag(log);
                HotkeyHandshakeService.AcceptStandalone((name, value) => properties.Add((name, value)), (_, _) => { });
                if (properties.Count(p => p == ("cx_cap_drag", 1)) != 1 ||
                    properties.Count(p => p == ("cx_cap_itemicon", 1)) != 1 ||
                    properties.Count(p => p == ("cx_cap_lookicon", 1)) != 1 ||
                    properties.Any(p => p.Name is "cx_cap_heldpick" or "cx_cap_heldimage"))
                    throw new InvalidDataException("Unexpected original held properties.");
                Console.WriteLine("CX held login accepted=1 drag=1 item=1 look=1 hidden=1 pick=absent image=absent");
            }
            finally
            {
                try { HotkeyHandshakeService.StopStandalone(); }
                finally { Held.StopStandalone(context); }
            }
        }
        finally { HotkeyServerLinkService.StopStandalone(); }
    }

    internal static void Run(nint context, ExtenderLog log, Action present)
    {
        var before = UiHost.Windows.ToArray();
        int x = 21, y = 32, reads = 0;
        (int, int) Pointer() { reads++; return (x, y); }
        void Start(nint owner) => Held.StartStandalone(owner, log, Pointer, NuiItemIcons.LoadStandalone);
        Reject(() => Start(0));
        Start(context);
        try
        {
            Reject(() => Start(context));
            Reject(() => Held.ShowStandalone(0));
            Reject(() => Held.StopStandalone(0));
            Reject(() => NuiFlush.UnbindStandalone(context));
            Reject(() => Held.ShowStandalone(context));
            if (!before.SequenceEqual(UiHost.Windows)) throw new InvalidDataException("Premature held window.");
            using var publisher = new PlayerItemIcons([]);
            Held.ShowStandalone(context);
            try
            {
                Held.ShowStandalone(context);
                var window = UiHost.Windows.Except(before).Single();
                if (window.Focusable || window.Layer != UiLayer.AboveNui || !window.AboveScreenFade)
                    throw new InvalidDataException("Wrong CX held window.");
                Console.WriteLine($"CX held window ready={TextRig.Ready} band={window.DrawBand} catalog={ItemArtwork.Standalone} hits={NuiHitTest.Armed}");
                ServerPolicy.Set(Held.Key, "is_light");
                Expect(HeldKind.Resref, "is_light");
                if (!Held.HoldsCursor || Held.HeldCursor != Held.DefaultCursorId || !ServerWindowTextures.HasWindowImages(context))
                    throw new InvalidDataException("Missing held cursor or resref.");
                x += 11;
                y += 13;
                ServerPolicy.Set("held.cursor", "none");
                Expect(HeldKind.Resref, "is_light");
                if (Held.HoldsCursor) throw new InvalidDataException("CX ignored the cursor policy.");
                ServerPolicy.Set(Held.Key, "@item:2a");
                Expect(HeldKind.Item, "@item:2a", 0);
                if (ServerWindowTextures.HasWindowImages(context))
                    throw new InvalidDataException("Previous held resref survived.");
                NuiModelView.BindSharedModels(context);
                try
                {
                    ServerPolicy.Set(Held.Key, "@model:jar");
                    Expect(HeldKind.Model, "@model:jar");
                    if (NuiItemIcons.HasWindowImages(context))
                        throw new InvalidDataException("The previous held item survived a model.");
                }
                finally { NuiModelView.UnbindSharedModels(context); }
                ServerPolicy.Set(Held.Key, "");
                int previous = reads;
                present();
                if (Held.StandaloneRead.Active || Held.StandaloneRead.Vertices != 0 || reads != previous ||
                    Held.HoldsCursor || NuiItemIcons.HasWindowImages(context))
                    throw new InvalidDataException("Release retained a held item.");
                ServerPolicy.Set(Held.Key, "is_light");
                Expect(HeldKind.Resref, "is_light");
                Held.HideStandalone(context);
                if (ServerWindowTextures.HasWindowImages(context) || Held.StandaloneRead.Active ||
                    Held.StandaloneRead.X != x || Held.StandaloneRead.Y != y || Held.StandaloneRead.Vertices != 0 ||
                    !before.SequenceEqual(UiHost.Windows)) throw new InvalidDataException("Hold survived suspension.");
                Held.ShowStandalone(context);
                Expect(HeldKind.Resref, "is_light");
                if (Capabilities.Collect(Product.Version).Any(p => p.Name is "cx_cap_heldimage" or "cx_cap_heldpick"))
                    throw new InvalidDataException("Unregistered held announcements.");
                ServerPolicy.Set(Held.Key, "missing_iv_39");
                Expect(HeldKind.Resref, "missing_iv_39", 0);
                Expect(HeldKind.Resref, "missing_iv_39", 0);
                ServerPolicy.Set(Held.Key, "is_light");
                Expect(HeldKind.Resref, "is_light");
                Console.WriteLine("CX held image plain=6 pointer=live cursor=default,none undisclosed=empty model=6 release=clean resume=live absent=empty,recovered caps=none");
            }
            finally { Held.HideStandalone(context); }
        }
        finally
        {
            ServerPolicy.Set(Held.Key, "");
            ServerPolicy.Set("held.cursor", "");
            Held.StopStandalone(context);
        }
        Reject(() => Held.StopStandalone(context));
        if (Held.OwnsStandalone(context) || !before.SequenceEqual(UiHost.Windows) ||
            ServerWindowTextures.HasWindowImages(context) || NuiItemIcons.HasWindowImages(context))
            throw new InvalidDataException("Held image still owned after stop.");

        void Expect(HeldKind kind, string name, int vertices = 6)
        {
            for (int i = 0; i < 60; i++)
            {
                int old = reads;
                present();
                var state = Held.StandaloneRead;
                if (!state.Active || state.Pending || state.Kind != kind || state.Name != name ||
                    state.X != x || state.Y != y || reads != old + 1)
                    throw new InvalidDataException($"Unexpected held state {state}, reads={reads - old}, policy={ServerPolicy.Str(Held.Key, "")}, text={TextRig.Ready}.");
                if (state.Vertices == vertices) return;
            }
            throw new InvalidDataException($"Held {name} submitted {Held.StandaloneRead.Vertices} vertices.");
        }
    }

    internal static void Artwork(nint context, ExtenderLog log, Action present, string helmet, Action<bool> disclose)
    {
        Held.StartStandalone(context, log, static () => (80, 95), NuiItemIcons.LoadStandalone);
        try
        {
            Held.ShowStandalone(context);
            ServerPolicy.Set(Held.Key, "@item:2a");
            Verify(HeldKind.Item, 6);
            int epoch = ServerPolicy.Epoch;
            disclose(false);
            Verify(HeldKind.Item, 0);
            disclose(true);
            Verify(HeldKind.Item, 6);
            if (ServerPolicy.Epoch != epoch) throw new InvalidDataException("Disclosure changed the server policy.");
            ServerPolicy.Set(Held.Key, helmet);
            Verify(HeldKind.Look, 6);
            Verify(HeldKind.Look, 6);
            Console.WriteLine("CX held artwork item=6 withdrawn=0 readmitted=6 policy=unchanged look=6");
        }
        finally
        {
            disclose(true);
            ServerPolicy.Set(Held.Key, "");
            Held.StopStandalone(context);
        }

        void Verify(HeldKind kind, int count)
        {
            present();
            var state = Held.StandaloneRead;
            if (state.Kind != kind || !state.Active || state.Pending || state.Vertices != count)
                throw new InvalidDataException($"Expected held {kind} with {count} vertices, saw {state}.");
        }
    }

    internal static void Press(NuklearContext owner, ExtenderLog log, int x, int y, Action queue)
    {
        if (ServerPolicy.Send != null) throw new InvalidDataException("Unexpected live server event sink.");
        var context = owner.Live.Context;
        using var publisher = new PlayerItemIcons([]);
        for (int visit = 0; visit < 2; visit++)
        {
            Held.StartStandalone(context, log, () => (x, y), NuiItemIcons.LoadStandalone);
            try
            {
                owner.InstallDrag(log);
                Held.ShowStandalone(context);
                if (!ServerPolicy.Set("held.pick.third", "is_light") || HeldPicks.Count != 1 ||
                    !ServerPolicy.Set(Held.ConfirmKey, "5000"))
                    throw new InvalidDataException("CX rejected the child pick.");
                Held.OnPress();
                Check(true, true);
                ServerPolicy.Set(Held.Key, "is_light");
                Check(true, false);
                ServerPolicy.Set(Held.Key, "");
                Check(false, false);

                ServerPolicy.Set("drag.third", "1");
                Held.OnPress();
                ItemDragService.OnPress(x, y);
                Check(false, false);
                ItemDragService.OnMotion(x + 32, y);
                Check(true, false);
                if (!ItemDragService.Dragging) throw new InvalidDataException("Missing CX drag.");
                ItemDragService.OnCancel();
                Check(false, false);
                ServerPolicy.Set("drag.third", "");

                ServerPolicy.Set(Held.ConfirmKey, "50");
                Held.OnPress();
                Check(true, true);
                Thread.Sleep(60);
                Check(false, false);
            }
            finally
            {
                ItemDragService.OnCancel();
                ServerPolicy.Set("drag.third", "");
                ServerPolicy.Set(Held.Key, "");
                ServerPolicy.Set(Held.ConfirmKey, "");
                Held.StopStandalone(context);
            }
            if (ServerWindowTextures.HasWindowImages(context) || HeldPicks.Count != 0)
                throw new InvalidDataException("Pickup survived release.");
        }
        Console.WriteLine("CX held press child=third visits=2 pending=live confirmed=live expired=clean drag=once cancel=clean");

        void Check(bool active, bool pending)
        {
            for (int i = 0; i < 30; i++)
            {
                queue();
                var state = Held.StandaloneRead;
                if (state.Active != active || state.Pending != pending || (active && state.Name != "is_light"))
                    throw new InvalidDataException($"Child expected active={active} pending={pending}, saw {state}.");
                if (state.Vertices == (active ? 6 : 0)) return;
            }
            throw new InvalidDataException($"Wrong held child draw {Held.StandaloneRead}.");
        }
    }

    private static void Reject(Action attempt)
    {
        try { attempt(); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Accepted stale held-image input.");
    }
}
