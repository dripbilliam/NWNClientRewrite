#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;

namespace CX.Services.Nui;

// The window holds a reference until its last use. CX owns the image,
// its model slot, the texture job and the scene.
internal static unsafe partial class NuiModelView
{
    internal static bool HasWindowImages(nint context) =>
        context != 0 && (_sharedContext == context || _s.Views.Exists(v => v.WindowContext == context));

    internal sealed class StandaloneImage : IDisposable
    {
        private readonly ViewData _view;
        private StandaloneImage(ViewData view) => _view = view;

        internal static StandaloneImage? Load(nint context, string name, StandaloneImage? held)
        {
            if (_openViewport == null || !NuiFlush.OwnsStandalone(context))
                throw new InvalidOperationException("Missing native NUI image owner.");
            if (!NuiKnobs.Enabled.V || !NuiKnobs.ModelView.V || ImageNames.ModelKey(name) is not { } key) return null;
            if (key.Length > MaxKey) key = key[..MaxKey];
            if (held != null && !held._view.Gone && held._view.WindowContext == context && held._view.Key == key)
                return held;

            PreparePixels(key, out uint[] pixels, out int width, out int height, out string standin, out string rect);
            CX.Alloy.Db.TexRegistry.CheckCatalogAccess();
            var view = ClaimImage(key, width, height, 0, 0, standin.Length == 0 ? null : pixels, standin);
            if (view == null) return null;
            view.WindowContext = context;
            view.StandinRect = rect;
            return new StandaloneImage(view);
        }

        internal ReadOnlySpan<uint> PendingStandin => _view.Gone ? default : _view.Standin;

        internal int Resolve(out int width, out int height)
        {
            var view = _view;
            width = view.W;
            height = view.H;
            if (view.Gone || !NuiFlush.OwnsStandalone(view.WindowContext) ||
                view.OwnTex == 0 || NuiModelDoll.OfTexture(view.OwnTex) != view.Slot) return 0;
            if (!view.Built || !view.Slot.Rendered)
            {
                if (view.StandinName.Length == 0 || view.Standin != null || !GuiPassVk.HasStandin(view.OwnTex))
                    return 0;
                if (view.Epoch != ServerPolicy.Epoch &&
                    (Policy(view.Key, "standin", "") != view.StandinName ||
                     Policy(view.Key, "standinrect", "") != view.StandinRect)) return 0;
                return unchecked((int)view.OwnTex);
            }
            // A disclosure or appearance can change before the next frame.
            if (!CurrentItem(view) || view.Slot.Gear.Input?.Current() == false) return 0;
            if (view.CreatureSource != null && !ReferenceEquals(view.CreatureSource, CurrentCreature(view)))
                return 0;
            if (view.AppearanceSource != null && !ReferenceEquals(view.AppearanceSource, CurrentAppearance))
                return 0;
            // A target can change in the document before the next PrePresent.
            if (view.Epoch != ServerPolicy.Epoch &&
                (NuiModelTarget.Parse(Policy(view.Key, "target", "")) != view.BuiltTgt ||
                 Policy(view.Key, "wear", "") != view.Wear)) return 0;
            return unchecked((int)view.OwnTex);
        }

        public void Dispose()
        {
            if (!_view.Gone) Release(_s, _view);
            ForgetItem(_view);
        }
    }
}
#endif