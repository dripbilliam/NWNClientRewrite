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
        internal static void Original(Action present)
        {
            if (Environment.GetEnvironmentVariable("NWNANALOG_INTERACT_TRIAL") != "1") return;
            if (!TextRig.Ready || !GameGate.InGame || !KnobFile.Holding)
                throw new InvalidOperationException("Feedback trial needs an active private UI.");
            var before = UiHost.Windows.ToArray();
            Window Register()
            {
                FeedbackLine.Register();
                var created = UiHost.Windows.Except(before).Single();
                if (created.Focusable || created.DrawContent?.Method.DeclaringType != typeof(FeedbackLine))
                    throw new InvalidDataException("Missing original feedback registration.");
                return created;
            }
            if (TextRig.InteractFaces().Length != 0) throw new InvalidDataException("Previous Interact face.");
            var first = Register();
            int shown;
            try
            {
                var world = InteractWorldDouble.Install();
                try
                {
                    if (!world.Press('F')) throw new InvalidDataException("Missing CX press.");
                    new InteractEngineWorld().ShowLine(world.Lines.Single());
                }
                finally { InteractWorldDouble.Restore(); }
                shown = Vertices(first, present);
            }
            finally { UiHost.Unregister(first); }
            if (shown <= 0 || !before.SequenceEqual(UiHost.Windows))
                throw new InvalidDataException("Feedback was absent or its window did not retire.");

            var face = TextRig.InteractFaces().Single();
            TextRig.ReleaseFace(face.Typeface, face.Px, "interact");
            if (TextRig.InteractFaces().Length != 0) throw new InvalidDataException("Public face release failed.");
            var second = Register();
            int reacquired = TextRig.InteractFaces().Length;
            int retained;
            try { retained = Vertices(second, present); }
            finally { UiHost.Unregister(second); }
            Console.WriteLine($"CX Interact feedback original shown={shown} retained={retained} windows={UiHost.Windows.Count - before.Length} face={face.Px} reacquired={reacquired}");
            if (!before.SequenceEqual(UiHost.Windows) || retained != shown || reacquired != 0)
                throw new InvalidDataException("Recheck original feedback retirement.");
        }

        private static int Vertices(Window window, Action present)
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
