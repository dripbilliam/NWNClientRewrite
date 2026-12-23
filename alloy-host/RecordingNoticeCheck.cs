using CX.Alloy.Db;
using CX.Framework;
using System.Text;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class RecordingNotice
{
    // The GUI runtime exports stb_truetype even with --headless. The plain
    // .NET local-window test process cannot bake a CX text atlas.
    internal static void Check(ExtenderLog log)
    {
        FontRegistry.Load(log);
        const string name = FontRegistry.DefaultName;
        var font = FontRegistry.Bytes(name) ?? throw new InvalidDataException("Missing CX default font.");
        var sheet = AtlasSheet.Bake([new FaceRequest(name, font, 18)], [(32, 255, name, false)],
            (name, null), 512, log, buildMips: false) ?? throw new InvalidDataException("CX notice font bake failed.");
        int count = UiHost.Windows.Count;
        var focus = UiHost.Focused;
        var hit = UiHost.HitTest(18, 48);
        using (var notice = new RecordingNotice())
        {
            UiHost.Focus(notice._window);
            if (UiHost.Windows.Count != count + 1 || UiHost.Focused != focus || UiHost.HitTest(18, 48) != hit ||
                notice._window.DrawOver == null || notice._window.Hit(0, 0))
                throw new InvalidOperationException("Recording notice changed CX input routing.");
            float? oneLine = null;
            foreach (var (width, inModule) in new[] { (1280, false), (1280, true), (320, true), (1280, false) })
            {
                var data = notice.Layout(sheet.Default, width, inModule).AsSpan();
                int yellow = 0;
                float bottom = 0, top = inModule ? 40 : 80;
                for (int i = 0; i < data.Length; i += VertexBatch.Floats)
                {
                    if (data[i] < 0 || data[i] > width || data[i + 1] < top - 4) throw new InvalidDataException("Clipped recording notice.");
                    bottom = Math.Max(bottom, data[i + 1]);
                    if (data[i + 4] == 1 && data[i + 5] == 1 && data[i + 6] == 0) yellow++;
                }
                // Compare to the actual wide line. Glyph overhang and the
                // outline can extend past the atlas's line advance.
                float extent = bottom - top;
                oneLine ??= extent;
                bool wrapped = width == 320;
                if (yellow != Message.Count(c => c != ' ') * 6 || (wrapped
                    ? extent < oneLine.Value + sheet.Default.LineHeight * .5f
                    : Math.Abs(extent - oneLine.Value) > .01f))
                    throw new InvalidDataException($"Recording notice at {width} had {yellow} yellow vertices, bottom {bottom}.");
            }
        }
        if (UiHost.Windows.Count != count || UiHost.Focused != focus || UiHost.HitTest(18, 48) != hit)
            throw new InvalidOperationException("Recording notice survived its UI lifetime.");
        Console.WriteLine("CX recording notice verified at 1280, 320 and 1280 with unchanged focus and hits.");
    }
}

internal sealed partial class LiveArea
{
    internal static void CheckLoadingNotice(SessionCatalog source)
    {
        // Exercise CX's panel document with installed metrics before a GPU
        // exists. The live panel obtains its font from LOAD_SCREEN's caption.
        const string name = "fnt_galahad14";
        var txi = source.Read(name, TextFontLoad.ResTxi);
        if (txi == null || !TextFonts.ParseTxi(name, Encoding.Latin1.GetString(txi), out var font))
            throw new InvalidDataException("Missing installed font metrics for the loading notice.");
        var (scene, camera) = MapScene("LOAD_SCREEN");
        DbId id = default;
        try
        {
            id = TextObjects.Create(scene, -1);
            var doc = TextObjects.Of(id) ?? throw new InvalidOperationException("Missing CX loading notice.");
            TextObjects.SetFont(doc, font);
            TextSlots.SetTextWrapping(id, true);
            var bytes = Encoding.Latin1.GetBytes(RecordingNotice.Message);
            foreach (int width in new[] { 1280, 320, 1280 })
            {
                LoadingPanel.PlaceNotice(id, bytes, width, 600, 40);
                if (doc.LineCount < 1 || doc.VisibleLines != doc.LineCount || (doc.LineCount > 1) != (width == 320))
                    throw new InvalidDataException($"Loading notice at {width} showed {doc.VisibleLines}/{doc.LineCount} lines.");
            }
        }
        finally
        {
            if (SceneDb.Objects.Valid(id)) TextObjects.Destroy(id);
            DestroySceneCamera(camera);
            DestroyScene(scene);
        }
        if (TextObjects.Of(id) != null || SceneDb.Cameras.Valid(camera) || SceneDb.Scenes.Valid(scene))
            throw new InvalidOperationException("CX retained a retired loading notice.");
        Console.WriteLine("CX loading notice wrapped, expanded and retired with installed font metrics.");
    }
}
