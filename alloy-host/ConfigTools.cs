using System.Text;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ConfigWindow
{
    private sealed record ModData(string[] Profiles, int Profile, string Name, string[] Available,
        string[] Ordered, int Left, int Right, bool Busy, string Status, string Details, int Revision);
    private sealed record ToolData(int Tab, int Revision, bool Enabled, string Folder, string DevelopmentStatus,
        string[] Targets, int Target, string Preview, string Status, bool CanExport, bool CanImport, bool CanApply,
        bool CanRollback, bool CanCancel, ModData Mods);

    private void AcceptTools(nint ctx, Settings settings, ToolData data)
    {
        static bool Valid(string[] list, int index) => list != null && index >= -1 &&
            index < list.Length && !list.Any(s => s == null);
        var mods = data.Mods;
        if (settings.Fields != null || settings.Licences != null || settings.Inspector != null ||
            settings.Storage != null || settings.Auxiliary || data.Tab is < 0 or > 2 ||
            data.Folder == null || data.DevelopmentStatus == null || data.Status == null || data.Preview == null ||
            !Valid(data.Targets, data.Target) || mods == null || !Valid(mods.Profiles, mods.Profile) ||
            !Valid(mods.Available, mods.Left) || !Valid(mods.Ordered, mods.Right) || mods.Name == null ||
            mods.Details == null || mods.Status == null)
            throw new InvalidDataException("Invalid Client Tools data.");

        // The source lists have their own lifetime. An unrelated profile reply
        // must not interrupt a transfer, or a name edit in the same profile.
        if (_settings.Tools is not { } old || settings.Covered && !Covered || data.Tab != old.Tab ||
            data.Tab == 2 && (mods.Busy != old.Mods.Busy || mods.Profile != old.Mods.Profile))
            CancelInput(ctx);
        else if (data.Revision != old.Revision || data.Tab == 2 &&
            (mods.Revision != old.Mods.Revision || mods.Left != old.Mods.Left || mods.Right != old.Mods.Right ||
             !mods.Profiles.SequenceEqual(old.Mods.Profiles) || !mods.Available.SequenceEqual(old.Mods.Available) ||
             !mods.Ordered.SequenceEqual(old.Mods.Ordered)))
            CancelPointer(ctx);
    }

    private void ToolText(nint ctx, string id, string text, float height)
    {
        nk_layout_row_dynamic(ctx, height, 1);
        _bounds[id] = nk_widget_bounds(ctx);
        Edit(ctx, text, out _, readOnly: true);
    }

    private void ToolPicker(nint ctx, string id, string caption, string[] labels, int selected, int revision,
        bool busy = false)
    {
        nk_layout_row_template_begin(ctx, 28);
        nk_layout_row_template_push_static(ctx, 135);
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_end(ctx);
        nk_label(ctx, caption, TextLeft);
        var b = _bounds[id] = nk_widget_bounds(ctx);
        string current = selected >= 0 ? labels[selected] : "";
        if (busy || labels.Length == 0) { nk_label(ctx, current, TextLeft); return; }
        if (nk_combo_begin_label(ctx, current, new Scroll { X = b.W, Y = Math.Min(260, (labels.Length + 1) * 28) }) == 0)
            return;
        _popup = true;
        try
        {
            nk_layout_row_dynamic(ctx, 24, 1);
            for (int index = 0; index < labels.Length; ++index)
            {
                _bounds[id + "/" + index] = nk_widget_bounds(ctx);
                if (nk_combo_item_label(ctx, labels[index], TextLeft) != 0 && index != selected)
                    Send(id, new { index, revision });
            }
        }
        finally { nk_combo_end(ctx); }
    }

    private void DrawTools(nint ctx, ToolData data, Bounds content)
    {
        void Action(string id, string caption, bool enabled = true)
        {
            if (Button(ctx, id, caption, enabled)) Send(id, data.Revision);
        }
        nk_layout_row_dynamic(ctx, 29, 4);
        string[] tabs = ["Local Content", "Preference Transfer", "Mod Profiles"];
        for (int i = 0; i < tabs.Length; ++i)
            if (Button(ctx, "@tab/" + i, i == data.Tab ? "> " + tabs[i] : tabs[i]) && i != data.Tab)
                Send("@tab", i);
        Action("@cancel", "Close");

        if (data.Tab == 0)
        {
            nk_layout_row_dynamic(ctx, 28, 1);
            _bounds["@enabled"] = nk_widget_bounds(ctx);
            int enabled = data.Enabled ? 1 : 0;
            if (nk_checkbox_label(ctx, "Reload changed development assets", &enabled) != 0)
                Send("@enabled", enabled != 0);
            nk_layout_row_dynamic(ctx, 24, 1);
            nk_label(ctx, "Watch the selected folder and reload compatible changes during play.", TextLeft);
            nk_label(ctx, "Some edits take effect after re-entering the area or when the effect next spawns.", TextLeft);
            nk_label(ctx, "Server-required resources keep their priority.", TextLeft);
            nk_layout_row_dynamic(ctx, 29, 1);
            Action("@folder", "Choose development asset folder…");
            ToolText(ctx, "@folderPath", data.Folder, 52);
            ToolText(ctx, "@developmentStatus", data.DevelopmentStatus, Math.Max(45, content.H - 250));
        }
        else if (data.Tab == 1)
        {
            ToolPicker(ctx, "@target", "Transfer scope", data.Targets, data.Target, data.Revision);
            nk_layout_row_dynamic(ctx, 29, 3);
            Action("@export", "Export preferences…", data.CanExport);
            Action("@import", "Preview import…", data.CanImport);
            Action("@rollback", "Preview rollback", data.CanRollback);
            ToolText(ctx, "@preview", data.Preview.Length == 0
                ? "Changes appear here before you schedule an import." : data.Preview, Math.Max(60, content.H - 212));
            nk_layout_row_dynamic(ctx, 29, 2);
            Action("@apply", "Apply next launch", data.CanApply);
            Action("@cancelQueue", "Cancel queued change", data.CanCancel);
            ToolText(ctx, "@status", data.Status, 60);
        }
        else DrawModProfiles(ctx, data.Mods, content.H);
    }

    private void DrawModProfiles(nint ctx, ModData mods, float height)
    {
        void Action(string id, string caption, bool enabled = true)
        {
            if (Button(ctx, id, caption, !mods.Busy && enabled)) Send(id, mods.Revision);
        }
        void Sources(string id, string[] entries, int selected)
        {
            if (nk_group_begin(ctx, id, Border) == 0) return;
            try
            {
                nk_layout_row_dynamic(ctx, 24, 1);
                for (int index = 0; index < entries.Length; ++index)
                    if (Button(ctx, id + "/" + index, (index == selected ? "> " : "") + entries[index], !mods.Busy))
                        Send(id, new { index, revision = mods.Revision });
            }
            finally { nk_group_end(ctx); }
        }
        bool custom = mods.Profile > 0;
        ToolPicker(ctx, "@profile", "Mod profile", mods.Profiles, mods.Profile, mods.Revision, mods.Busy);
        nk_layout_row_dynamic(ctx, 20, 1);
        nk_label(ctx, "Select a profile for the next connection. Restart the client to update the main menu.", TextLeft);
        nk_layout_row_template_begin(ctx, 27);
        nk_layout_row_template_push_static(ctx, 100);
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_push_static(ctx, 80);
        nk_layout_row_template_push_static(ctx, 90);
        nk_layout_row_template_end(ctx);
        nk_label(ctx, "Profile name", TextLeft);
        _bounds["@name"] = nk_widget_bounds(ctx);
        if (mods.Busy) nk_label(ctx, mods.Name, TextLeft);
        else
        {
            string name = Edit(ctx, mods.Name, out _);
            if (name != mods.Name && name.EnumerateRunes().Count() <= 64) Send("@name", name);
        }
        Action("@new", "New");
        Action("@rename", "Rename", custom);
        nk_layout_row_dynamic(ctx, 21, 2);
        nk_label(ctx, "Available sources", TextLeft);
        nk_label(ctx, "Enabled, first priority at top", TextLeft);
        float room = Math.Max(90, height - 287);
        nk_layout_row_dynamic(ctx, room * .54f, 2);
        Sources("@available", mods.Available, mods.Left);
        Sources("@ordered", mods.Ordered, mods.Right);
        nk_layout_row_dynamic(ctx, 27, 4);
        Action("@enable", "Enable", custom && mods.Left >= 0);
        Action("@disable", "Disable", custom && mods.Right >= 0);
        Action("@raise", "Raise priority", custom && mods.Right > 0);
        Action("@lower", "Lower priority", custom && mods.Right >= 0 && mods.Right + 1 < mods.Ordered.Length);
        nk_layout_row_dynamic(ctx, 27, 2);
        Action("@modSave", "Save and check conflicts");
        Action("@original", "Use Original order");
        ToolText(ctx, "@status", mods.Status, 52);
        ToolText(ctx, "@details", mods.Details, room * .46f);
    }
}
