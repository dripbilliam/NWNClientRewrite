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
        var listener = NuiKnobs.HeldImage.Changed;
        var history = new List<(string Name, int Value)>();
        for (int visit = 0; visit < 2; visit++)
        {
            var properties = new List<(string Name, int Value)>();
            HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected held event."));
            try
            {
                using var owner = NuklearContext.FromServer(log, disclosed, looks);
                var context = owner.Live.Context;
                CheckInstalled(false);
                Held.StartStandalone(context, log, static () => throw new InvalidDataException("Hidden pointer."), NuiItemIcons.LoadStandalone);
                try
                {
                    ItemMenuService.StartStandalone(context, log);
                    owner.InstallDrag(log);
                    CheckInstalled(true, menu: true);
                    if (visit == 0)
                    {
                        int reached = 0;
                        Reject(() => HotkeyHandshakeService.AcceptStandalone((name, _) =>
                        {
                            if (name != "cx_cap_heldimage") return;
                            reached++;
                            throw new IOException("Refused held announcement.");
                        }, (_, _) => { }));
                        Capabilities.Refresh();
                        if (reached != 1)
                            throw new InvalidDataException("Failed held login retained the sender.");
                    }
                    HotkeyHandshakeService.AcceptStandalone((name, value) => properties.Add((name, value)), (_, _) => { });
                    if (properties.Count(p => p == ("cx_cap_itemicon", 1)) != 1 ||
                        properties.Count(p => p == ("cx_cap_lookicon", 1)) != 1)
                        throw new InvalidDataException("Admission lost the item providers.");
                    Check(2, 3, 1);
                    Send("P6Gnui.heldimage=0"u8, 0, 0, 1);
                    Send("P6Gnui.heldimage="u8, 2, 3, 1);
                    Send("P6Gnui.enabled=0"u8, 0, 0, 0);
                    Send("P6Gnui.enabled="u8, 2, 3, 1);
                    Send("P6Gnui.heldimage=0"u8, 0, 0, 1);
                    HotkeyHandshakeService.StopStandalone();
                    if (!HotkeyServerLinkService.ReceiveStandalone("P6Gnui.heldimage="u8) ||
                        !NuiKnobs.HeldImage.V || properties.Count != 0 || history.Count != 0)
                        throw new InvalidDataException("Retired login still received held properties.");
                    history = properties;
                }
                finally
                {
                    try { HotkeyHandshakeService.StopStandalone(); }
                    finally
                    {
                        try
                        {
                            if (ItemMenuService.OwnsStandalone(context)) ItemMenuService.StopStandalone(context);
                        }
                        finally { Held.StopStandalone(context); }
                    }
                }
                CheckInstalled(false);
                // No other popup, model or image owns the recorder now.
                ItemMenuService.StartStandalone(context, log);
                try
                {
                    try
                    {
                        NuiFlush.UnbindStandalone(context);
                        throw new InvalidDataException("Detached a live item menu.");
                    }
                    catch (InvalidOperationException e) when (e.Message == "A live item menu still owns this context.") { }
                }
                finally { ItemMenuService.StopStandalone(context); }
                CheckInstalled(false);
                if (NuiKnobs.HeldImage.Changed != listener)
                    throw new InvalidDataException("Held setting listener survived retirement.");
            }
            finally { HotkeyServerLinkService.StopStandalone(); }

            void Send(ReadOnlySpan<byte> input, int pick, int image, int drag)
            {
                if (!HotkeyServerLinkService.ReceiveStandalone(input)) throw new InvalidDataException("Held setting refused.");
                Check(pick, image, drag);
            }

            void Check(int pick, int image, int drag)
            {
                var held = properties.Where(p => p.Name is "cx_cap_heldpick" or "cx_cap_heldimage").ToArray();
                var drags = properties.Where(p => p.Name == "cx_cap_drag").Select(p => p.Value);
                var menus = properties.Where(p => p.Name == "cx_cap_menu").Select(p => p.Value);
                if (!menus.SequenceEqual([drag]) || ItemMenuService.MenuWindow != null)
                    throw new InvalidDataException($"Menu admission {visit} received {string.Join(',', menus)}.");
                if (!held.SequenceEqual([("cx_cap_heldpick", pick), ("cx_cap_heldimage", image)]) ||
                    !drags.SequenceEqual([drag]))
                    throw new InvalidDataException($"Held admission {visit} received {string.Join(", ", held)} drag={string.Join(',', drags)}.");
                properties.Clear();
            }
        }
        Console.WriteLine("CX menu session accepted=2 property=1 hidden=live master=once retired=clean");
        Console.WriteLine("CX held login accepted=2 pick=2 image=3 drag=1 hidden=live setting=once master=once failure=recovered disconnect=silent");
    }

    private static void CheckInstalled(bool installed, bool menu = false)
    {
        var menus = Capabilities.Collect(Product.Version).Where(p => p.Name == "cx_cap_menu");
        if (!menus.Select(p => p.Value).SequenceEqual(menu ? [1] : Array.Empty<int>()))
            throw new InvalidDataException("Incorrect menu availability.");
        var list = Capabilities.Collect(Product.Version).Where(p => p.Name is "cx_cap_heldpick" or "cx_cap_heldimage");
        if (!list.SequenceEqual(installed ? [("cx_cap_heldpick", 2), ("cx_cap_heldimage", 3)] : Array.Empty<(string, int)>()))
            throw new InvalidDataException("Incorrect held service availability.");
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
                CheckInstalled(true);
                if (ServerWindowTextures.HasWindowImages(context) || Held.StandaloneRead.Active ||
                    Held.StandaloneRead.X != x || Held.StandaloneRead.Y != y || Held.StandaloneRead.Vertices != 0 ||
                    !before.SequenceEqual(UiHost.Windows)) throw new InvalidDataException("Hold survived suspension.");
                Held.ShowStandalone(context);
                Expect(HeldKind.Resref, "is_light");
                CheckInstalled(true);
                ServerPolicy.Set(Held.Key, "missing_iv_39");
                Expect(HeldKind.Resref, "missing_iv_39", 0);
                Expect(HeldKind.Resref, "missing_iv_39", 0);
                ServerPolicy.Set(Held.Key, "is_light");
                Expect(HeldKind.Resref, "is_light");
                WindowItemArtworkCheck.Mark("CX held image plain=6 pointer=live cursor=default,none undisclosed=empty model=6 release=clean resume=live absent=empty,recovered caps=2,3");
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
            WindowItemArtworkCheck.Mark("CX held artwork item=6 withdrawn=0 readmitted=6 policy=unchanged look=6");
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

                if (!ServerPolicy.Set(Held.ConfirmKey, "50") || ServerPolicy.Int(Held.ConfirmKey, 0) != 50)
                    throw new InvalidDataException("CX rejected the short child confirmation window.");
                Held.OnPress();
                Check(true, true);
                // Frame records the pick on its own TickCount64. A fixed sleep can
                // finish before that clock advances through the confirmation window.
                long observed = Environment.TickCount64;
                if (!SpinWait.SpinUntil(() => Environment.TickCount64 - observed >= 50, 2000))
                    throw new TimeoutException("The held-image clock did not advance.");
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
