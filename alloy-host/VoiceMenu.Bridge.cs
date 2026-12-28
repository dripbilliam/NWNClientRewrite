#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Chat;

internal static unsafe partial class VoiceMenu
{
    private static ChatConnection? _windowOwner;
    private static (byte Hotkey, string Text)[]? _observedPage;

    internal static Window BindVoiceInput(ChatConnection input)
    {
        if (_windowOwner != null || S.Window != null || !ChatService.StandaloneAreaActive ||
            TexRegistry.TextureFiles is not { } catalog)
            throw new InvalidOperationException("Missing or occupied voice menu catalog.");
        S.Skin.Raw.BindCatalog(catalog);
        _windowOwner = input;
        try { return NewWindow(); }
        catch
        {
            Panel.Select = null;
            ReleaseVoiceInput(input);
            throw;
        }
    }

    // The source publishes a fresh child array on every accepted category edge.
    // Hold its identity across draws, without manufacturing an engine address.
    private static void ReadWindowCategory(ref bool open, ref bool same)
    {
        if (_windowOwner == null) return;
        var page = _windowOwner.VoicePage;
        open = page != null;
        same = ReferenceEquals(_observedPage, page);
        _observedPage = page;
    }

    internal static void ReleaseVoiceInput(ChatConnection input)
    {
        if (_windowOwner != input) throw new InvalidOperationException("Retired voice menu owner.");
        _windowOwner = null;
        _observedPage = null;
        try { Reset(); }
        finally
        {
            try
            {
                if (S.HeldFacePx > 0f)
                {
                    TextRig.ReleaseFace(S.HeldFacePx, FaceOwner);
                    S.HeldFacePx = 0f;
                }
            }
            finally { S.Skin.Raw.ReleaseStandalone(); }
        }
    }
}
#endif
