#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;

namespace CX.Framework
{
    public static partial class Capabilities
    {
        // Live predicates belong to the process, the sender to one character.
        internal static void DisconnectStandalone()
        {
            _s.LoggedIn = false;
            _s.Send = null;
        }
    }
}

namespace CX.Services.Hotkeys
{
    public sealed unsafe partial class HotkeyHandshakeService
    {
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_login_accepted(
            delegate* unmanaged[Cdecl]<byte*, nuint, int, byte> property,
            delegate* unmanaged[Cdecl]<byte> accepted,
            delegate* unmanaged[Cdecl]<byte, byte, byte*, nuint, byte> contact,
            byte* bytes, nuint length);

        private sealed class Admission
        {
            internal readonly int Owner = Environment.CurrentManagedThreadId;
            internal Action<string, int>? Property;
            internal Action<byte, string>? Contact;
        }

        private static Admission? _login;

        internal static void AcceptStandalone(Action<string, int> property, Action<byte, string> contact)
        {
            ArgumentNullException.ThrowIfNull(property);
            ArgumentNullException.ThrowIfNull(contact);
            if (_login != null) throw new InvalidOperationException("CX login already active.");
            var admission = new Admission { Property = property, Contact = contact };
            HotkeyServerLinkService.Announce(() =>
            {
                _login = admission;
                try
                {
                    var bytes = Encoding.ASCII.GetBytes(HotkeyProtocol.AbuseContact);
                    fixed (byte* ptr = bytes)
                        if (cxrs_login_accepted(&OnProperty, &OnAccepted, &OnContact, ptr, (nuint)bytes.Length) != 1)
                            throw new InvalidOperationException("CX login announcement failed.");
                }
                catch
                {
                    Capabilities.DisconnectStandalone();
                    _login = null;
                    throw;
                }
                finally
                {
                    // After acceptance only Capabilities retains the property sender.
                    admission.Property = null;
                    admission.Contact = null;
                }
            });
        }

        internal static void StopStandalone()
        {
            if (_login is not { } admission) return;
            if (admission.Owner != Environment.CurrentManagedThreadId || admission.Property != null)
                throw new InvalidOperationException("Close CX login on its owner after announcement.");
            Capabilities.DisconnectStandalone();
            _login = null;
        }

        // Neither exceptions nor server or callback details cross the native boundary.
        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static byte OnProperty(byte* name, nuint length, int value)
        {
            if (_login?.Property is not { } send) return 0;
            try { send(Encoding.ASCII.GetString(name, checked((int)length)), value); return 1; }
            catch (Exception) { return 0; }
        }

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static byte OnAccepted()
        {
            if (_login?.Property is not { } property) return 0;
            try { Accepted(property); return 1; }
            catch (Exception) { return 0; }
        }

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static byte OnContact(byte major, byte minor, byte* text, nuint length)
        {
            if (_login?.Contact is not { } send || major != HotkeyProtocol.AbuseContactMajor) return 0;
            try { send(minor, Encoding.ASCII.GetString(text, checked((int)length))); return 1; }
            catch (Exception) { return 0; }
        }
    }
}
#endif