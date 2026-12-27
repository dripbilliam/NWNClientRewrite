using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
#if !NWNANALOG_STANDALONE
using ChatAreaCreature = CX.Services.Chat.ChatService.AreaCreature;
#endif

namespace NWNAnalog.AlloyHost;

#if NWNANALOG_STANDALONE
// The view emits all the current area's creatures in native order on demand.
// Names are one character per engine byte, as in the player roster.
internal readonly record struct ChatAreaCreature(uint Id, bool Visible, string Name, Vector3 Position);
#endif

internal sealed unsafe partial class ChatConnection
{
    private readonly delegate* unmanaged<long, uint*, float*, nint, delegate* unmanaged<nint, uint, int, byte*, float*, int>, int> _area;
    internal readonly long View;
    private int _areaReads, _areaCount, _namedVisible;

    internal static string ByteText(string text) => Encoding.Latin1.GetString(WindowInputs.EncodeChat(text));

    [UnmanagedCallersOnly]
    private static int ReadCreature(nint context, uint id, int visible, byte* name, float* position)
    {
        try
        {
            if (name == null || position == null) return 1;
            var rows = (List<ChatAreaCreature>)GCHandle.FromIntPtr(context).Target!;
            rows.Add(new(id, visible != 0, ByteText(Marshal.PtrToStringUTF8((nint)name)!),
                new Vector3(position[0], position[1], position[2])));
            return 0;
        }
        catch { return 1; }
    }

    public (uint ControlledId, Vector3 ControlledPosition, IReadOnlyList<ChatAreaCreature> AreaCreatures) CompletionArea()
    {
        if (_area == null || View == 0) throw new InvalidOperationException("Missing chat completion input.");
        var rows = new List<ChatAreaCreature>();
        var handle = GCHandle.Alloc(rows);
        try
        {
            uint self;
            float* origin = stackalloc float[3];
            if (_area(View, &self, origin, GCHandle.ToIntPtr(handle), &ReadCreature) != rows.Count)
                throw new InvalidOperationException("Lost the active chat completion area.");
            ++_areaReads;
            _areaCount = rows.Count;
            uint actor = self;
            _namedVisible = rows.Count(row => row.Visible && row.Id != actor && row.Name.Length != 0);
            return (self, new Vector3(origin[0], origin[1], origin[2]), rows);
        }
        finally { handle.Free(); }
    }
}