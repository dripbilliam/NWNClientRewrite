using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class LoadingBarCheck
{
    private static void CheckHoldChange(DbId bar)
    {
        // Use the real setting override and the installed status control. No writer is armed.
        var hold = Lightmap.HoldSeconds;
        if (hold.Enforced || !hold.Enforce("0")) throw new InvalidDataException("Cannot disable the test hold.");
        try
        {
            nint shell = LoadingBarBinding.Attach(bar);
            try
            {
                if (LightmapBake.AreaHoldAvailable || LoadingBarBinding.Status(bar, shell, 25) != 25)
                    throw new InvalidDataException("CX changed an engine-only load.");
                LoadScreen.End();
                if (LoadingBarBinding.Delivered(bar, shell).HasValue || LoadingBarBinding.Status(bar, shell, 35) != 35)
                    throw new InvalidDataException("CX filled a non-shared control.");
                hold.Release();
                if (!LightmapBake.AreaHoldAvailable) throw new InvalidDataException("Missing late hold.");
                LoadScreen.BakeStep(.5f, "", false);
                float? pushed = LoadingBarBinding.Delivered(bar, shell);
                float pending = LoadingBarBinding.Status(bar, shell, 90);
                if (!pushed.HasValue || pending != pushed)
                    throw new InvalidDataException("The engine overwrote CX during the late hold.");
                LoadScreen.End();
                if (!hold.Enforce("0")) throw new InvalidDataException("Cannot resume the engine load.");
                // Exactly the same input repeats after the hold. It was suppressed above.
                float resumed = LoadingBarBinding.Status(bar, shell, 90, pending);
                DbAnim.GetAnimation(bar, "percentage", out float at, out _);
                Console.WriteLine($"CX loading late hold pushed={pushed} resumed={resumed} sample={at}");
                if (resumed != 90 || !float.IsFinite(at) || Math.Abs(at - 3) > .0001f)
                    throw new InvalidDataException("An ended bake blocked a new engine update.");
            }
            finally
            {
                if (!LoadingBarBinding.Release(bar, shell)) throw new InvalidDataException("Lost late hold control.");
            }
        }
        finally { hold.Release(); }
    }

    internal static void Run(SessionCatalog source, SeamRegistry registry, Action<DbId, DbId, DbId> present) =>
        Run(source, registry, (scene, panel, bar, _) => present(scene, panel, bar));

    internal static void Run(SessionCatalog source, SeamRegistry registry, Action<DbId, DbId, DbId, Action> present)
    {
        var bytes = source.Read("load_screen", 2047) ?? throw new InvalidDataException("Missing LOAD_SCREEN.");
        if (Gff.TryParse(bytes, out string? why) is not { FileType: "GUI " } gui ||
            gui.Top.Get("Obj_ChildList") is not { Type: Gff.FieldType.List } list)
            throw new InvalidDataException($"Missing LOAD_SCREEN children. {why}");
        var control = list.List.Single(c => c.Get("Obj_Tag")?.Text == "LoadBar");
        if (control.Get("Obj_Type")?.Integer != 0 || control.Get("Obj_ResRef")?.Text is not { Length: > 0 } name)
            throw new InvalidDataException("No installed status control.");
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        if (gui.Top.Get("Obj_ResRef")?.Text is not { Length: > 0 } panelName ||
            gui.Top.Get("Obj_Type")?.Integer != 3 || control.Get("Obj_Parent_Hook")?.Text is not { Length: > 0 } hook ||
            !string.Equals(gui.Top.Get("Obj_Tag")?.Text, control.Get("Obj_Parent")?.Text, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Missing installed LOAD_SCREEN parent.");
        DbId Create(string model)
        {
            fixed (byte* key = System.Text.Encoding.UTF8.GetBytes(model + "\0"))
            {
                var id = Facade.ObjectId(create((nint)key, 0, 0));
                if (!SceneDb.Objects.Valid(id)) throw new InvalidDataException($"CX could not create {model}.");
                return id;
            }
        }

        if (LoadScreen.PanelUp || RustHost.LoadBarStandalone(0, true))
            throw new InvalidDataException("A previous or null loading bar was admitted.");
        var retired = Create(name);
        ObjectSlots.DestroyRecord(retired);
        DbId scene = DbScene.Create("sceneGUI_" + panelName.ToUpperInvariant());
        DbId panel = default, bar = default;
        nint window = Facade.Mint(FacadeKind.Scene, scene);
        try
        {
            panel = Create(panelName);
            bar = Create(name);
            SceneDb.ObjFlags[panel.Index] |= ObjFlag.Gui;
            SceneDb.ObjFlags[bar.Index] |= ObjFlag.Gui;
            ObjectSlots.JoinScene(panel, Facade.ObjectShell(panel), scene, window);
            int anchor = DbAnim.PartByName(panel, hook);
            if (anchor < 0 || SceneDb.PartObj[anchor] != panel)
                throw new InvalidDataException("Missing installed loading bar attachment.");
            ObjectSlots.AttachAt(bar, Facade.ObjectShell(bar), panel, anchor, SceneDb.AttachTranslate);
            if (SceneDb.ObjScene[panel.Index] != scene || SceneDb.ObjScene[bar.Index] != scene ||
                SceneDb.ObjAttachTo[bar.Index] != panel)
                throw new InvalidDataException("CX did not attach the installed status control.");
            bool released = false;
            int parts = SceneDb.ObjPartCount[bar.Index];
            if (parts == 0 || !LightmapBake.AreaHoldAvailable || SceneDb.Objects.Valid(retired))
                throw new InvalidDataException("Missing installed control or previous generation is live.");
            nint shell = LoadingBarBinding.Attach(bar);
            try
            {
                var other = Create(name);
                try
                {
                    nint wrong = Facade.ObjectShell(other);
                    if (wrong == 0 || wrong == shell || RustHost.LoadBarStandalone(wrong, true) ||
                        RustHost.LoadBarStandalone(wrong, false) || RustHost.LoadBarStandalone(shell, true) ||
                        LoadScreen.EngineStatus(wrong, 90, true) != 90)
                        throw new InvalidDataException("A foreign or stale loading control was accepted.");
                }
                finally { ObjectSlots.DestroyRecord(other); }

                if (LoadingBarBinding.Delivered(bar, shell).HasValue)
                    throw new InvalidDataException("A retired control's output leaked into this load.");
                float status = LoadingBarBinding.Status(bar, shell, 100);
                float regressed = LoadingBarBinding.Status(bar, shell, 20);
                RustHost.LoadBarState(out bool bake, out bool skip, out float shown);
                Console.WriteLine($"CX installed LOAD_SCREEN control={name} parts={parts} live={LoadScreen.Bar() == shell} " +
                    $"panel={LoadScreen.PanelUp} status={status} shown={shown} bake={bake} skip={skip}");
                if (!LoadScreen.PanelUp || LoadScreen.Bar() != shell || status >= 100 || status <= 0 ||
                    regressed != status || shown <= 0 || bake || skip)
                    throw new InvalidDataException("CX did not own progress for the installed loading bar.");
                if (LoadingBarBinding.Release(retired, shell))
                    throw new InvalidDataException("The earlier generation released the current loading bar.");
                RustHost.LoadBarState(out _, out _, out float retained);
                if (retained != shown) throw new InvalidDataException("Stale release reset loading progress.");
                DbAnim.GetAnimation(bar, "percentage", out float start, out float length);
                if (length <= 0 || Math.Abs(start - status / 30f) > .0001f)
                    throw new InvalidDataException($"Missing loading animation at {start}/{length}, status={status}.");
                void FinishLoading()
                {
                    if (released) throw new InvalidDataException("Loading control was released twice.");
                    if (!LightmapBake.Held)
                    {
                        if (LoadingBarBinding.Delivered(bar, shell) != 100 || LoadingBarBinding.Status(bar, shell, 10) != 100)
                            throw new InvalidDataException("CX did not deliver or retain the final status.");
                        DbAnim.GetAnimation(bar, "percentage", out float stop, out _);
                        if (!float.IsFinite(stop) || Math.Abs(stop - length) > .0001f)
                            throw new InvalidDataException($"CX ended the hold at {stop}/{length}.");
                        Console.WriteLine($"CX loading final sample verified start={start} stop={stop} length={length}");
                    }
                    RustHost.LoadBarState(out _, out _, out float afterHold);
                    if (LoadScreen.Bar() != shell || !LoadScreen.PanelUp ||
                        (!LightmapBake.Held && afterHold != 0))
                        throw new InvalidDataException("CX confused progress reset with control lifetime.");
                    Console.WriteLine($"CX loading panel attached={panelName} hook={hook} held={LightmapBake.Held} after={afterHold}");
                    if (!LoadingBarBinding.Release(bar, shell))
                        throw new InvalidDataException("CX refused to release the loading control.");
                    released = true;
                }

                present(scene, panel, bar, FinishLoading);
                if (!released) FinishLoading();
            }
            finally
            {
                if (!released && !LoadingBarBinding.Release(bar, shell))
                    throw new InvalidDataException("CX lost the bound control during presentation.");
            }
            DbAnim.GetAnimation(bar, "percentage", out float final, out float duration);
            if (duration <= 0 || !float.IsFinite(final) || Math.Abs(final - duration) > .0001f)
                throw new InvalidDataException("CX lost final status on withdrawal.");
            RustHost.LoadBarState(out bool active, out bool open, out float remaining);
            if (LoadScreen.PanelUp || RustHost.LoadBarStandalone(shell, false) ||
                active || open || remaining != 0 || !SceneDb.Objects.Valid(bar))
                throw new InvalidDataException("CX retained a loading control or released it too soon.");
            Console.WriteLine("CX loading bar released before destruction, stale owner rejected.");
            if (!LightmapBake.Held) CheckHoldChange(bar);
        }
        finally
        {
            if (SceneDb.Objects.Valid(bar)) ObjectSlots.DestroyRecord(bar);
            if (SceneDb.Objects.Valid(panel)) ObjectSlots.DestroyRecord(panel);
            if (window != 0) Facade.Retire(window);
            DbScene.Destroy(scene);
        }
    }
}
