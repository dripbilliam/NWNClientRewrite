using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const string InformationVoiceModel = "ctl_cg_btn_snds";

        private bool InformationVoiceSlot(int slot) =>
            slot >= ChooserRowBase && slot - ChooserRowBase < _chooserRows.Count;

        // The gameplay owner keeps the physical soundset ID and sample cursor.
        // Changing its selected row never republishes the roster or scroll owner.
        internal void InformationVoice(int selectedIndex)
        {
            RequireActive();
            if (!IsInformation || _requested || _chooserCount != _chooserRows.Count ||
                (uint)selectedIndex >= _chooserRows.Count)
                throw new InvalidOperationException("Invalid Character Information voice selection.");
            _chooserSelected = selectedIndex;
        }

        private int PickInformationVoice(int x, int y, DbId hit, int part)
        {
            int slot = PickChooserRows(x, y, hit, part);
            if (slot >= 0) return slot;
            return hit == ChooserListBox ? 28 : -1;
        }
    }
}
