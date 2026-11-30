import { encodeGffText } from './gff_text.js';
import { NativeMessageWriter } from './native_message.js';

export function playerDmLoginRequest(password) {
  // The stock console and masked Debug panel share the same CExoString writer.
  if (typeof password !== 'string' || password.length > 255 || password.includes('\0')) {
    throw new Error('Invalid native DM password');
  }

  let bytes;
  try {
    bytes = encodeGffText(password);
  } catch {
    throw new Error('Invalid native DM password');
  }

  try {
    // Stock 0x1407bc900 writes one CExoString, then sends DM message 31/20.
    const writer = new NativeMessageWriter(1);
    writer.create(bytes.length + 4, 0xffffffff, 1);
    writer.writeStringBytes(bytes);
    writer.setPrefix(Uint8Array.of(112, 31, 20));
    return writer.getWriteMessage().data;
  } finally {
    bytes.fill(0);
  }
}

export function playerDmLogoutRequest() {
  // Original 0x1407bc9b0 sends the 31/21 command without a payload.
  return Uint8Array.of(112, 31, 21);
}
