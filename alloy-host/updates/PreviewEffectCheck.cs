using System.Text.Json;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Nui;
using NWNAnalog.Upgrade;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Installed visualeffects.2da / progfx.2da inputs for the mounted trial.
    // Each accepted input is valid only for its exact prefix and body.
    internal interface IPreviewEffects : NuiModelView.IEffectViewport
    {
        DbId[] Riders { get; }
        int[] PhysicalIds { get; }
        int Calls { get; }
        int Clears { get; }
        int Rejected { get; }
        bool Muted { get; }
    }

    private sealed partial class ModelViewport : IPreviewEffects, IDisposable
    {
        private readonly List<(ushort Row, int Scope, DbId Rider, NuiSourceLight Input)> _listed = [];
        private readonly Dictionary<int, (int Physical, DbId Rider)> _lights = new();
        private readonly List<NuiCurveOwner> _lightCurves = [];
        public DbId[] Riders => _listed.Select(v => v.Rider).Concat(_lights.Values.Select(v => v.Rider)).ToArray();
        public int[] PhysicalIds => _lights.Values.Select(v => v.Physical).ToArray();

        public void RetainEffect(int index, NuiSourceEffect source) =>
            RetainPreviewLight(_model, _scene, _lights, index, source);

        public int Calls { get; private set; }
        public int Clears { get; private set; }
        public int Rejected { get; private set; }
        public bool Muted { get; private set; }

        public bool AddEffect(int appearance, ushort row, byte part, bool mute, NuiSourceEffect? source, int index)
        {
            RequireLive();
            Calls++;
            Muted = mute;
            if (source is { Light: { } program } physical)
            {
                if (part != 0 || appearance != 16 || physical.Row != row || _listed.Count != 0)
                    throw new InvalidDataException("Unexpected physical light target.");
                var obj = PreviewViewportCheck.CreateEffect(program.Model);
                NuiCurveOwner? curves = null;
                try
                {
                    SceneDb.ObjFlags[obj.Index] |= ObjFlag.Gui;
                    if (physical.Count != 0) curves = LiveClient.BindMirror(obj, physical);
                    SyncPreviewLight(obj, _model, _scene, program, program.Attached);
                    bool played = RequestEffectAnimation(obj, program.Clip, program.Speed, 3, 0);
                    if (played != (DbAnim.GetAnimation(obj, program.Clip, out _, out _) != 0))
                        throw new InvalidDataException("CX did not respect the installed mirror clip.");
                    _lights.Add(index, (physical.Id, obj));
                    if (curves != null) _lightCurves.Add(curves);
                    return true;
                }
                catch { curves?.Dispose(); DestroyModelObject(obj); throw; }
            }
            if (source != null || part != 0 || appearance is not (6 or 16))
                throw new InvalidDataException("Unexpected listed effect target.");
            var entry = CheckAppearanceData().GetProperty("effects").GetProperty($"{appearance}/{row}");
            if (entry.ValueKind == JsonValueKind.Number && entry.GetInt32() == -1) { Rejected++; return false; }
            if (!entry.GetProperty("prior").EnumerateArray().Select(x => x.GetInt32())
                    .SequenceEqual(_listed.SelectMany(v => new int[] { v.Row, v.Scope })))
                throw new InvalidDataException("CX reordered the installed light inputs.");
            var data = entry.GetProperty("light");
            var attached = data[8].EnumerateArray().Select(x => x.GetByte()).ToArray();
            var input = new NuiSourceLight(data[0].GetString()!, data[1].GetString()!, data[2].GetSingle(),
                data[3].GetString()!, data[4].GetString()!, data[5].GetSingle(), data[6].GetSingle(), attached[^1] != 0);
            var rider = PreviewViewportCheck.CreateEffect(input.Model);
            try
            {
                SceneDb.ObjFlags[rider.Index] |= ObjFlag.Gui;
                SyncPreviewLight(rider, _model, _scene, input, input.Attached);
                if (!RequestEffectAnimation(rider, input.Clip, input.Speed, 3, 0) ||
                    DbAnim.GetAnimation(rider, input.Clip, out _, out _) == 0)
                    throw new InvalidDataException("Missing listed clip " + input.Clip);
                AdmitListedLight(_model, _scene, _listed, row, data[7].GetInt32(), rider, input, attached);
                return true;
            }
            catch { DestroyModelObject(rider); throw; }
        }

        public void ClearEffects()
        {
            Clears++;
            foreach (var owner in _lightCurves)
            {
                owner.RequireValid();
                owner.Dispose();
            }
            _lightCurves.Clear();
            foreach (var entry in _lights.Values) DestroyModelObject(entry.Rider);
            _lights.Clear();
            foreach (var light in _listed) DestroyModelObject(light.Rider);
            _listed.Clear();
        }

        void IDisposable.Dispose()
        {
            try { ClearEffects(); }
            finally { Dispose(); }
        }
    }
}