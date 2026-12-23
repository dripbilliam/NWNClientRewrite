using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ConfigWindow
{
    private sealed record ManifestRow(string Name, string Origin, string Played, string Size,
        string Help, bool Selectable, bool Selected);
    private sealed record StorageData(int Revision, bool Modules, bool Servers, int Sort,
        string[] SortLabels, string[] Headers, ManifestRow[] Rows, string Status, string Summary,
        string Confirmation, bool Working, float Progress, bool CanDelete, bool CanClean,
        bool CanClose, Dictionary<string, string> Captions);

    private void AcceptStorage(nint ctx, Settings settings, StorageData data)
    {
        string[] captions = ["modules", "servers", "delete", "clean", "close", "confirm", "cancel", "title"];
        if (settings.Fields != null || settings.Licences != null || settings.Inspector != null || settings.Auxiliary ||
            data.Headers is not { Length: 4 } || data.Headers.Any(s => s == null) ||
            data.SortLabels == null || (uint)data.Sort >= data.SortLabels.Length || data.SortLabels.Any(s => s == null) ||
            data.Captions == null || captions.Any(key => data.Captions.GetValueOrDefault(key) == null) ||
            data.Rows == null || data.Rows.Any(r => r == null || r.Name == null || r.Origin == null ||
                r.Played == null || r.Size == null || r.Help == null || r.Selected && !r.Selectable) ||
            data.Status == null || data.Summary == null || data.Confirmation == null ||
            data.Working && data.Confirmation.Length != 0 || !float.IsFinite(data.Progress) ||
            data.Progress != -1 && data.Progress is < 0 or > 100)
            throw new InvalidDataException("Invalid NWSync storage data.");

        // A press must refer to the same visible manifests and operation.
        // Progress and status updates alone must not lose a Cancel press.
        if (_settings.Storage is not { } old || settings.Covered && !Covered ||
            data.Confirmation != old.Confirmation || data.Working != old.Working)
            CancelInput(ctx);
        else if (data.Revision != old.Revision || data.Modules != old.Modules || data.Servers != old.Servers ||
            data.Sort != old.Sort || data.CanDelete != old.CanDelete || data.CanClean != old.CanClean ||
            data.CanClose != old.CanClose || !data.Rows.SequenceEqual(old.Rows))
            CancelPointer(ctx);
    }

    private void DrawStorage(nint ctx, StorageData data, Bounds content)
    {
        var captions = data.Captions;
        if (data.Confirmation.Length > 0)
        {
            nk_layout_row_dynamic(ctx, 28, 1);
            nk_label(ctx, captions["title"], TextLeft);
            nk_layout_row_dynamic(ctx, Math.Max(60, content.H - 76), 1);
            _bounds["@confirmation"] = nk_widget_bounds(ctx);
            Edit(ctx, data.Confirmation, out _, readOnly: true);
            nk_layout_row_dynamic(ctx, 29, 2);
            if (Button(ctx, "@confirm", captions["confirm"])) Send("@confirm", data.Revision);
            if (Button(ctx, "@cancel", captions["cancel"])) Send("@cancel", data.Revision);
            return;
        }

        void Filter(string key, bool value)
        {
            int active = value ? 1 : 0;
            _bounds["@" + key] = nk_widget_bounds(ctx);
            if (nk_checkbox_label(ctx, captions[key], &active) != 0 && !data.Working) Send("@" + key, active != 0);
        }

        nk_layout_row_dynamic(ctx, 28, 3);
        if (data.Working) nk_widget_disable_begin(ctx);
        try
        {
            Filter("modules", data.Modules);
            Filter("servers", data.Servers);
            var sort = _bounds["@sort"] = nk_widget_bounds(ctx);
            string label = data.SortLabels[data.Sort];
            if (data.Working) nk_label(ctx, label, TextLeft);
            else if (nk_combo_begin_label(ctx, label, new Scroll { X = sort.W, Y = (data.SortLabels.Length + 1) * 28 }) != 0)
            {
                _popup = true;
                try
                {
                    nk_layout_row_dynamic(ctx, 24, 1);
                    for (int i = 0; i < data.SortLabels.Length; ++i)
                    {
                        _bounds["@sort/" + i] = nk_widget_bounds(ctx);
                        if (nk_combo_item_label(ctx, data.SortLabels[i], TextLeft) != 0) Send("@sort", i);
                    }
                }
                finally { nk_combo_end(ctx); }
            }
        }
        finally { if (data.Working) nk_widget_disable_end(ctx); }

        void Columns()
        {
            nk_layout_row_template_begin(ctx, 24);
            nk_layout_row_template_push_static(ctx, content.W * .30f);
            nk_layout_row_template_push_static(ctx, content.W * .30f);
            nk_layout_row_template_push_dynamic(ctx);
            nk_layout_row_template_push_dynamic(ctx);
            nk_layout_row_template_end(ctx);
        }
        Columns();
        foreach (string header in data.Headers) nk_label(ctx, header, TextLeft);
        string help = "";
        nk_layout_row_dynamic(ctx, Math.Max(42, content.H - 225 - (data.Progress < 0 ? 0 : 24)), 1);
        var table = nk_widget_bounds(ctx);
        if (nk_group_begin(ctx, "Manifests", Border) != 0)
        {
            try
            {
                Columns();
                if (data.Working) nk_widget_disable_begin(ctx);
                try
                {
                    for (int i = 0; i < data.Rows.Length; ++i)
                    {
                        var row = data.Rows[i];
                        var hit = _bounds["@row/" + i] = nk_widget_bounds(ctx);
                        if (row.Selectable)
                        {
                            int selected = row.Selected ? 1 : 0;
                            if (nk_checkbox_label(ctx, row.Name, &selected) != 0 && !data.Working)
                                Send("@row", new { index = i, revision = data.Revision, selected = selected != 0 });
                        }
                        else nk_label(ctx, row.Name, TextLeft);
                        nk_label(ctx, row.Origin, TextLeft);
                        nk_label(ctx, row.Played, TextLeft);
                        nk_label(ctx, row.Size, TextLeft);
                        if (!_popup && !data.Working && _x >= table.X && _x < table.X + table.W &&
                            _y >= table.Y && _y < table.Y + table.H && _y >= hit.Y && _y < hit.Y + hit.H)
                            help = row.Help;
                    }
                }
                finally { if (data.Working) nk_widget_disable_end(ctx); }
            }
            finally { nk_group_end(ctx); }
        }
        nk_layout_row_dynamic(ctx, 64, 1);
        _bounds["@status"] = nk_widget_bounds(ctx);
        Edit(ctx, help.Length == 0 ? data.Status : help, out _, readOnly: true);
        nk_layout_row_dynamic(ctx, 47, 1);
        _bounds["@summary"] = nk_widget_bounds(ctx);
        Edit(ctx, data.Summary, out _, readOnly: true);
        if (data.Progress >= 0)
        {
            nk_layout_row_dynamic(ctx, 20, 1);
            _bounds["@progress"] = nk_widget_bounds(ctx);
            nuint percent = (nuint)data.Progress;
            nk_progress(ctx, &percent, 100, 0);
        }
        nk_layout_row_dynamic(ctx, 29, 3);
        if (Button(ctx, "@delete", captions["delete"], !data.Working && data.CanDelete)) Send("@delete", data.Revision);
        if (Button(ctx, "@clean", captions["clean"], !data.Working && data.CanClean)) Send("@clean", data.Revision);
        if (Button(ctx, "@cancel", captions[data.Working ? "cancel" : "close"], data.CanClose)) Send("@cancel", data.Revision);
    }
}
