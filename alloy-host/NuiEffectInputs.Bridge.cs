#if NWNANALOG_STANDALONE
namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    internal interface IEffectViewport : IViewport
    {
        bool AddEffect(int appearance, ushort row, byte part, bool mute, NuiSourceEffect? source);
        void ClearEffects();
    }
}

// The original game's ambient effect records are inputs to CX. Keep the
// per-read fields in the project and let CX retain only its own VfxRows.
internal readonly record struct NuiSourceLight(string Model, string Clip, float Speed,
    string Anchor, string Head, float Forward, float Up, bool Attached);

internal readonly record struct NuiSourceEffect(int Id, ushort Row, byte Shown, byte Lasting, uint Source,
    string Node, int Count, int FirstScope, byte[] Declared, NuiSourceLight? Light);
#else
global using NuiSourceLight = CX.Services.Nui.NuiModelVfx.SourceLight;
global using NuiSourceEffect = CX.Services.Nui.NuiModelVfx.SourceEffect;
#endif
