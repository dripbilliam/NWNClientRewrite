#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Framework;
#endif

namespace CX.Alloy;

// Diagnostics only. Inspect the block CX already staged for this frame.
public sealed unsafe partial class AlloyRenderer
{
#if NWNANALOG_STANDALONE
    internal static bool TargetUploaded(int frame, int[] integers, float[] floats, float[] point, Vector4[] vectors)
    {
        if (_vkc.Dev == null || _vkc.ArenaKey == 0) return false;
        bool found = false;
        foreach (var p in _vkc.Progs)
        {
            if (p is not { Lit: true, LooseAt: >= 0 } || p.LooseFrame != frame || p.Loose == 0 ||
                p.LooseDev != _vkc.ArenaKey || p.LooseGen != _vkc.ArenaGen) continue;
            if (p.BlockBytes <= 0 || p.LooseAt > _vkc.ArenaUsed - p.BlockBytes) return false;
            var match = TargetBlockMatches(VkMembers(p), _vkc.ArenaBytes.Slice(p.LooseAt, p.BlockBytes),
                integers, floats, point, vectors);
            if (match == false) return false;
            found |= match == true;
        }
        return found;
    }

    // Names from CX's frame::feat. Reflection supplies the offsets for each compiled variant.
    private static readonly string[] TargetIntegerNames =
    [
        "targetShape", "targetShapeHarmsEnemies", "targetShapeHarmsAllies", "targetShapeHelpsAllies",
        "targetShapeIgnoresSelf", "targetShapeOriginOnSelf", "targetShapeSpellId", "targetShapeFeatId", "targetObjectType"
    ];

    // Null means this program lacks the target fields needed to verify an upload.
    internal static bool? TargetBlockMatches(LooseMember[] members, ReadOnlySpan<byte> block,
        int[] integers, float[] floats, float[] point, Vector4[] vectors)
    {
        static bool Same<T>(ReadOnlySpan<byte> block, LooseMember field, T value) where T : unmanaged
            => field.Bytes >= sizeof(T) && field.Offset >= 0 && field.Offset <= block.Length - sizeof(T) &&
               block.Slice(field.Offset, sizeof(T)).SequenceEqual(MemoryMarshal.AsBytes(new ReadOnlySpan<T>(in value)));

        bool shape = false, kind = false, range = false, colour = false, world = false, ok = true;
        foreach (var field in members)
        {
            switch (field.Name)
            {
                case "targetShapeSizeX": ok &= Same(block, field, floats[TgtSizeX]); break;
                case "targetShapeSizeY": ok &= Same(block, field, floats[TgtSizeY]); break;
                case "targetShapeSpellRange": range = true; ok &= Same(block, field, floats[TgtRange]); break;
                case "targetShapeColour": colour = true; ok &= Same(block, field, vectors[TgtColour]); break;
                case "targetWorldCoords": world = true; ok &= Same(block, field, new Vector3(point)); break;
                default:
                    int i = Array.IndexOf(TargetIntegerNames, field.Name);
                    if (i < 0) continue;
                    shape |= i == 0;
                    kind |= i == TgtObjType - TgtShape;
                    ok &= Same(block, field, integers[TgtShape + i]);
                    break;
            }
        }
        return shape && kind && range && colour && world ? ok : null;
    }
#else
    // Read-only evidence from the lit program's actual frame arena slice,
    // after VkLooseStage. A populated input table alone proves no upload.
    internal static bool TargetUploaded(int frame, int[] integers, float[] floats, float[] point,
                                        System.Numerics.Vector4[] vectors)
    {
        foreach (var program in _vkc.Progs)
        {
            if (program is not { Lit: true, LooseAt: >= 0 } || !program.HasKey ||
                program.LooseFrame != frame || program.LooseGen != _vkc.ArenaGen) continue;
            var loc = program.L.Feat;
            if (loc.TgtInt[0] < 0 || loc.TgtInt[TgtObjType - TgtShape] < 0 ||
                loc.TgtRangeL < 0 || loc.TgtWorldL < 0 || loc.TgtColL < 0) continue;
            bool Same<T>(int slot, T value) where T : unmanaged
            {
                if (slot < 0) return true; // This variant did not declare the optional lane.
                int offset = program.LooseAt + program.Members[slot].Offset;
                return _vkc.ArenaBytes.AsSpan(offset, sizeof(T)).SequenceEqual(
                    System.Runtime.InteropServices.MemoryMarshal.AsBytes(new ReadOnlySpan<T>(in value)));
            }
            for (int i = 0; i < TgtInts; ++i)
                if (!Same(loc.TgtInt[i], integers[TgtShape + i])) return false;
            return Same(loc.TgtSizeXL, floats[TgtSizeX]) && Same(loc.TgtSizeYL, floats[TgtSizeY]) &&
                   Same(loc.TgtRangeL, floats[TgtRange]) && Same(loc.TgtColL, vectors[TgtColour]) &&
                   Same(loc.TgtWorldL, new System.Numerics.Vector3(point[0], point[1], point[2]));
        }
        return false;
    }
#endif
}
