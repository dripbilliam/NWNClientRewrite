#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Nui;
using CX.Services.Panels;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Cards;

public sealed unsafe partial class CardService
{
    private sealed class Inputs(nint context, Func<uint, PanelSubject> subject, Func<uint, bool> item)
    {
        internal readonly nint Context = context;
        internal readonly ServerWindowTextures Textures = new();
        internal Window? Window;
        internal readonly Func<uint, bool> Item = item;
        internal bool Named, Stacked;
        internal int Floats, ImageFloats;

        internal void Observe(Action draw)
        {
            if (Window == null || !ReferenceEquals(this, Owner(Context)))
                throw new InvalidOperationException("Detached card window.");
            var layer = UiHostService.Windows(Window.DrawBand);
            int start = layer.VertN;
            Floats = ImageFloats = 0;
            try { ItemArtwork.WithCardItems(Item, draw); }
            finally { Textures.Sweep(); }

            // The private server checks read only what this popup submitted.
            // Adjacent submissions with identical state may share a command.
            Floats = layer.VertN - start;
            for (int index = layer.CmdN - 1; index >= 0 && Floats != 0; index--)
            {
                ref var cmd = ref layer.Cmds[index];
                int end = (cmd.First + cmd.Count) * VertexBatch.Floats;
                if (end <= start) break;
                if (cmd.Kind is UiDrawKind.Icon or UiDrawKind.IconPlt)
                    ImageFloats += end - Math.Max(start, cmd.First * VertexBatch.Floats);
            }
        }

        internal PanelSubject Subject(uint serverId)
        {
            var data = subject(NuiItemIcons.ClientItemId(serverId));
            Named = !string.IsNullOrEmpty(data.Name);
            Stacked = !string.IsNullOrEmpty(data.Stack);
            return data;
        }
    }

    private static Inputs? _inputs;
    private static bool _registered;
    internal static nint Context => _inputs?.Context ?? 0;
    internal static (bool Attached, int Icons, int Looks, int Floats, int Images, string Key, bool Named, bool Stacked)
        StandaloneRead => (_inputs?.Window != null, _inputs?.Textures.Count ?? 0, CardLooks.StandaloneCount,
            _inputs?.Floats ?? 0, _inputs?.ImageFloats ?? 0, _s.Presenter.Set?.Key ?? "",
            _inputs?.Named == true, _inputs?.Stacked == true);
    private static Inputs Owner(nint context) =>
        _inputs is { } input && input.Context == context && NuiFlush.OwnsStandalone(context)
            ? input : throw new InvalidOperationException("Stale hover card owner.");

    private static bool TexturesReady => ItemArtwork.Standalone && NuiFlush.OwnsStandalone(Context);
    private static int TextureId(string resref) =>
        Owner(Context).Textures.Use(Context, resref, out _, out _, allowMissing: true);

    internal static void StartStandalone(nint context, ExtenderLog log,
        Func<uint, PanelSubject> subject, Func<uint, bool> item)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(subject);
        ArgumentNullException.ThrowIfNull(item);
        if (_inputs != null || _s.Ready || !NuiFlush.StandaloneLive || !NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Missing or busy hover card session.");
        _inputs = new(context, subject, item);
        try
        {
            // The recorder already refreshes the capabilities on master changes.
            Prepare(log, register: !_registered, listenMaster: false);
            _registered = true;
            _s.Presenter.SubjectOf = _inputs.Subject;
            _s.Ready = true;
        }
        catch { StopStandalone(context); throw; }
    }

    internal static void ShowStandalone(nint context)
    {
        var input = Owner(context);
        if (!ItemArtwork.Standalone || TexRegistry.TextureFiles is not { } catalog ||
            !GuiPass.Capturing || !TextRig.Ready)
            throw new InvalidOperationException("Missing hover card catalog or UI.");
        if (input.Window != null) return;
        _s.Skin.Raw.BindCatalog(catalog);
        try
        {
            input.Window = NewWindow();
            var draw = input.Window.DrawContent!;
            input.Window.DrawContent = () => input.Observe(draw);
        }
        catch
        {
            if (input.Window != null) HideStandalone(context);
            else _s.Skin.Raw.ReleaseStandalone();
            throw;
        }
    }

    internal static void HideStandalone(nint context)
    {
        var input = Owner(context);
        if (input.Window == null) return;
        UiHost.Unregister(input.Window);
        input.Window = null;
        try
        {
            _s.Presenter.Cut();
            _s.Skin.Raw.ReleaseStandalone();
        }
        finally
        {
            // Cut ends the hover. A fresh presenter also releases its old view.
            var previous = _s;
            input.Named = input.Stacked = false;
            input.Floats = input.ImageFloats = 0;
            _s = new CardServiceState
            {
                Log = previous.Log, Ready = previous.Ready,
                FileGen = previous.FileGen, LoadedAt = previous.LoadedAt, LateDone = previous.LateDone
            };
            _s.Presenter.SubjectOf = previous.Presenter.SubjectOf;
            try { CardLooks.ReleaseStandalone(); }
            finally { input.Textures.Dispose(); }
        }
    }

    internal static void StopStandalone(nint context)
    {
        _ = Owner(context);
        try { HideStandalone(context); }
        finally
        {
            _inputs = null;
            _s = new CardServiceState();
            NuiKnobs.Cards.Changed -= Capabilities.Refresh;
            TextRig.FontChanged -= PanelFonts.WantAll;
            ServerPolicy.Unhandle(CardRegistry.Prefix);
            ServerPolicy.Unhandle(CardRegistry.StyleKey);
            CardRegistry.Release("");
            CardRegistry.SetStyle("", "");
        }
    }
}
#endif
