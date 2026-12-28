using CX.Framework;
using CX.Services.Interact;
using CX.Ui;

namespace CX.Ui
{
    public static unsafe partial class TextRig
    {
        // Read the actual request. A cached glyph can outlive its owner.
        internal static (string Typeface, float Px)[] InteractFaces()
        {
            lock (_bakeLock)
                return _holders.Where(p => p.Value.Contains("interact")).Select(p => p.Key)
                    .Concat(_early.Where(e => e.Owner == "interact").Select(e => (e.Typeface, e.Px))).ToArray();
        }
    }
}

namespace NWNAnalog.Upgrade
{

    internal static class InteractFeedbackCheck
    {
        internal static void Lifetime(Action present)
        {
            if (!TextRig.Ready || !GameGate.InGame || !KnobFile.Holding)
                throw new InvalidOperationException("Feedback check needs an active private UI.");
            var before = UiHost.Windows.ToArray();
            void Retired()
            {
                if (TextRig.InteractFaces().Length != 0 || !before.SequenceEqual(UiHost.Windows))
                    throw new InvalidDataException("Interact feedback left a window or face behind.");
            }

            (Window Window, int Shown) Session()
            {
                FeedbackLine.RegisterStandalone();
                try
                {
                    var window = UiHost.Windows.Except(before).Single();
                    if (window.Focusable || window.DrawContent == null || TextRig.InteractFaces().Single().Px <= 0)
                        throw new InvalidDataException("Missing feedback registration.");
                    bool refused = false;
                    try { FeedbackLine.RegisterStandalone(); }
                    catch (InvalidOperationException) { refused = true; }
                    if (!refused || UiHost.Windows.Except(before).Single() != window)
                        throw new InvalidDataException("Duplicate feedback admission.");
                    if (Vertices(window, present) != 0)
                        throw new InvalidDataException("CX replayed the last area's feedback.");

                    var world = InteractWorldDouble.Install();
                    try
                    {
                        if (!world.Press('F')) throw new InvalidDataException("Missing CX press.");
                        new InteractEngineWorld().ShowLine(world.Lines.Single());
                    }
                    finally { InteractWorldDouble.Restore(); }
                    int shown = Vertices(window, present);
                    if (shown <= 0) throw new InvalidDataException("Missing CX interaction feedback.");
                    return (window, shown);
                }
                finally
                {
                    FeedbackLine.ReleaseStandalone();
                    FeedbackLine.ReleaseStandalone();
                    Retired();
                }
            }

            Retired();
            var first = Session();
            var second = Session();
            if (first.Window == second.Window || first.Window.DrawContent != null || second.Window.DrawContent != null)
                throw new InvalidDataException("CX retained a retired feedback draw.");
            Console.WriteLine($"CX Interact feedback live empty=0,0 duplicate=refused faces=reacquired release=clean shown={first.Shown},{second.Shown}");
        }

        internal static int Vertices(Window window, Action present)
        {
            var layer = UiHostService.Windows(window.DrawBand);
            int start = -1, end = -1;
            void Begin() => start = layer.VertN;
            void End() => end = layer.VertN;
            var draw = window.DrawContent;
            window.DrawContent = (Action)Begin + draw + End;
            try { present(); }
            finally { window.DrawContent = draw; }
            if (start < 0 || end < start) throw new InvalidDataException("Missing feedback draw callback.");
            return (end - start) / VertexBatch.Floats;
        }
    }
}
