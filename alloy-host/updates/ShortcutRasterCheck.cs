namespace CX.Alloy.Db;

// Exists only in the installed session check. Account for CX IconFrames
// reads separately from texture uploads, which use the file-source path.
internal sealed unsafe partial class SessionCatalog
{
    internal readonly List<string> FrameReads = [];
    internal int VerifiedFrameReads { get; private set; }

    partial void ObserveRaster(string name) => FrameReads.Add(name);

    internal void VerifyShortcutFrames(IEnumerable<string> expected) => VerifyFrames("shortcut", expected);

    internal void VerifyInventoryFrames(IEnumerable<string> expected) =>
        VerifyFrames("inventory", expected);

    private void VerifyFrames(string source, IEnumerable<string> expected)
    {
        var names = new HashSet<string>(expected, StringComparer.OrdinalIgnoreCase);
        Console.WriteLine($"CX {source} frame reads={string.Join(',', FrameReads)}");
        if (names.Contains("solid_noise") || names.Count != FrameReads.Count || !names.SetEquals(FrameReads))
            throw new InvalidDataException($"Unexpected {source} item sheet reads. Expected {string.Join(',', names)}.");
        VerifiedFrameReads += FrameReads.Count;
        FrameReads.Clear();
    }
}