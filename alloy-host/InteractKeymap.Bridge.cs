using System.Text;
using CX.Services.Interact;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private sealed partial class InteractArea : IWindowKeymap
    {
        internal delegate* unmanaged<long, int*, int, int> GameKeys;
        internal delegate* unmanaged<long, byte*, byte*, int*, int> GameCell;
        internal delegate* unmanaged<long, int, byte*, int, int> GameText;

        public int[] ReadKeymap()
        {
            var fields = new int[256];
            int count;
            fixed (int* p = fields) count = GameKeys(View, p, fields.Length);
            if (count < 0) throw new InvalidOperationException("Lost Interact keymap owner.");
            if (count > fields.Length)
            {
                fields = new int[count];
                fixed (int* p = fields)
                    if (GameKeys(View, p, count) != count)
                        throw new InvalidOperationException("Changed Interact keymap.");
            }
            else Array.Resize(ref fields, count);
            return fields;
        }

        public bool ReadKeymapCell(string row, string column, out int value)
        {
            int cell = 0, found;
            fixed (byte* r = Encoding.UTF8.GetBytes(row + "\0"))
            fixed (byte* c = Encoding.UTF8.GetBytes(column + "\0"))
                found = GameCell(View, r, c, &cell);
            if (found is not (0 or 1)) throw new InvalidOperationException("Lost Interact keymap cell.");
            value = cell;
            return found == 1;
        }

        public string? KeymapText(uint strref)
        {
            string text = Label(GameText, checked((int)strref));
            return text.Length == 0 ? null : text;
        }
    }
}
