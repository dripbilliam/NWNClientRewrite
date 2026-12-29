using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.AlloyHost
{
    internal sealed unsafe partial class ChatConnection
    {
        internal ChatConnection() { }

        internal ChatConnection(long view, delegate* unmanaged<long, uint*, float*, nint,
            delegate* unmanaged<nint, uint, int, byte*, float*, int>, int> area,
            delegate* unmanaged<long, uint, byte*, int, int> label)
        {
            View = view;
            _area = area;
            _label = label;
        }

        internal int CompletionReads => _areaReads;
        internal int ChannelReads => _labels;
    }
}

namespace NWNAnalog.Upgrade
{
    // Replay only the area reader's input records from the local server.
    // The editor, area read, callbacks, routing and Rust matcher are the live implementations.
    internal sealed unsafe class ChatCompletionCheck : IDisposable
    {
        private readonly JsonDocument _players = JsonDocument.Parse(File.ReadAllBytes(
            Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        private GCHandle _lease;
        private readonly JsonElement _areas;
        internal readonly ChatConnection Input;
        private int Visit;
        private int Calls;
        private readonly string[] Labels;
        private int LabelCalls;

        internal ChatCompletionCheck()
        {
            var player = _players.RootElement.EnumerateArray().Single(row => row.TryGetProperty("chatAreas", out _));
            _areas = player.GetProperty("chatAreas");
            Labels = player.GetProperty("chatChannelLabels").Deserialize<string[]>()!;
            _lease = GCHandle.Alloc(this);
            Input = new ChatConnection((long)GCHandle.ToIntPtr(_lease), &Read, &ReadLabel) { Focused = true };
        }

        [UnmanagedCallersOnly]
        private static int ReadLabel(long view, uint strref, byte* buffer, int capacity)
        {
            try
            {
                var source = (ChatCompletionCheck)GCHandle.FromIntPtr((nint)view).Target!;
                ++source.LabelCalls;
                var label = source.Labels[strref - 66751];
                int length = Encoding.UTF8.GetByteCount(label);
                if (length <= capacity) Encoding.UTF8.GetBytes(label.AsSpan(), new Span<byte>(buffer, capacity));
                return length;
            }
            catch { return -1; }
        }

        internal void CheckChannelLabels()
        {
            if (Labels.Length != 6 || Labels.Any(string.IsNullOrEmpty))
                throw new InvalidDataException("Missing installed chat channel labels.");
            int before = LabelCalls;
            var rows = FilterChannel.Editable();
            if (LabelCalls != before + 6 || Input.ChannelReads != 63)
                throw new InvalidDataException("CX did not request all six live chat words.");
            // Expected channel bits in TLK order, including the nonconsecutive Party and DM flags.
            ReadOnlySpan<uint> bits = [4, 8, 2, 1, 64, 1024];
            for (int i = 0; i < Labels.Length; ++i)
            {
                uint bit = bits[i];
                if (rows.Single(r => r.Bit == bit).Label != Labels[i] || FilterChannel.Label(bit) != Labels[i])
                    throw new InvalidDataException("CX settings and notification channel words disagree with the TLK.");
            }
            // Supply another installed word through the same reader for one lookup.
            string prior = Labels[0];
            try
            {
                Labels[0] = Labels[1];
                if (prior == Labels[0] || FilterChannel.Label(bits[0]) != Labels[0])
                    throw new InvalidDataException("CX retained the old channel word.");
            }
            finally { Labels[0] = prior; }
            if (FilterChannel.Label(bits[0]) != prior)
                throw new InvalidDataException("CX did not restore the base channel word.");
            Console.WriteLine("CX chat channels settings=6 notifications=6 mask=63 replacement=read restored=clean");
        }

        internal void CheckChannelRelease()
        {
            int before = LabelCalls;
            try { FilterChannel.Editable(); }
            catch (InvalidOperationException e) when (e.Message == "Retired chat language table." && before == LabelCalls) { return; }
            throw new InvalidDataException("The chat reader survived its area.");
        }

        [UnmanagedCallersOnly]
        private static int Read(long view, uint* self, float* origin, nint context,
            delegate* unmanaged<nint, uint, int, byte*, float*, int> emit)
        {
            try
            {
                var source = (ChatCompletionCheck)GCHandle.FromIntPtr((nint)view).Target!;
                ++source.Calls;
                if (source.Visit < 0) return -1;
                var area = source._areas[source.Visit];
                *self = area.GetProperty("self").GetUInt32();
                area.GetProperty("position").Deserialize<float[]>()!.AsSpan().CopyTo(new Span<float>(origin, 3));
                var rows = area.GetProperty("rows");
                foreach (var row in rows.EnumerateArray())
                {
                    fixed (float* pos = row.GetProperty("position").Deserialize<float[]>()!)
                    fixed (byte* name = Encoding.UTF8.GetBytes(row.GetProperty("name").GetString() + "\0"))
                        if (emit(context, row.GetProperty("id").GetUInt32(),
                            row.GetProperty("visible").GetBoolean() ? 1 : 0, name, pos) != 0) return -1;
                }
                return rows.GetArrayLength();
            }
            catch { return -1; }
        }

        internal delegate void CheckKey(int index, string expected, string text = "", bool ctrl = false, bool shift = false);

        internal void Verify(CheckKey check, Action refuseRetired, Action present)
        {
            int previousTab = ChatKnobs.Tab.V;
            bool drafts = ChatKnobs.Drafts.V;
            void Replace(string text)
            {
                check(5, ChatService.Edit.Text, ctrl: true);
                check(3, "");
                if (text.Length != 0) check(8, text, text);
            }
            void Reads(int expected, int failed = 0)
            {
                if (Input.CompletionReads != expected || Calls != expected + failed)
                    throw new InvalidDataException($"Unexpected area access. Calls={Calls} reads={Input.CompletionReads} expected={expected} failed={failed}.");
            }
            try
            {
                ChatKnobs.Drafts.SetTransient(false);
                check(0, "");
                check(8, "Mer", "Mer");
                ChatKnobs.Tab.SetTransient(ChatKnobs.TabOff);
                check(11, "Mer");
                ChatKnobs.Tab.SetTransient(ChatKnobs.TabChannel);
                check(11, "Mer");
                check(11, "Mer", shift: true);
                ChatKnobs.Tab.SetTransient(ChatKnobs.TabComplete);
                check(11, "Mer", ctrl: true);
                Reads(0);

                check(11, "Mercenary");
                Reads(1);
                // The next press still belongs to the current cycle even after moving.
                Visit = 1;
                check(11, "Merchant");
                check(11, "Mercenary");
                check(11, "Merchant", shift: true);
                Reads(1);
                Replace("Mer");
                check(11, "Merchant");
                check(11, "Mercenary");
                Reads(2);

                // The roster is empty. Neither the hidden actor nor self is an area match.
                Replace("Grim");
                check(11, "Grim");
                Replace("Eay");
                check(11, "Eay");
                Replace("/t \"Bod");
                check(11, "/t \"Boddyknock Glinckle\" ");
                Reads(5);
                Replace("Mer");
                Visit = -1;
                try
                {
                    check(11, "Mer");
                    throw new InvalidDataException("A lost chat area was silently accepted.");
                }
                catch (InvalidOperationException error) when (error.Message == "Lost the active chat completion area.") { }
                if (ChatService.Edit.Text != "Mer") throw new InvalidDataException("A retired match leaked into the line.");
                Reads(5, 1);
                Visit = 1;
                check(11, "Merchant");
                Reads(6, 1);
                ChatSendCheck.Edge(Input, true);
                ChatService.ReleaseStandaloneArea();
                refuseRetired();
                Reads(6, 1);
                Visit = 2;
                ChatService.BeginStandaloneArea();
                present();
                check(1, "");
                check(8, "Mer", "Mer");
                check(11, "Mer");
                Replace("Mil");
                check(11, "Militia Soldier");
                Reads(8, 1);
                Replace("");
                check(2, "");
                ChatSendCheck.Edge(Input, true);
                ChatSendCheck.Edge(Input, false);
                Console.WriteLine("CX chat completion reads=8 loss=1 order=reversed cycle=stable duplicates=collapsed hidden=excluded self=excluded tell=closed travel=clean");
            }
            finally
            {
                ChatKnobs.Drafts.SetTransient(drafts);
                ChatKnobs.Tab.SetTransient(previousTab);
            }
        }

        public void Dispose()
        {
            _lease.Free();
            _players.Dispose();
        }
    }
}