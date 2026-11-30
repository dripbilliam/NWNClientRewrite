import {decodeGffText, encodeGffText} from './gff_text.js';
import {NativeMessageWriter} from './native_message.js';

function readChooserText(reader) {
 const start = reader.byteCursor44;
 const value = reader.readCExoString(32);
 if (reader.byteCursor44 < start + 4 || reader.byteCursor44 > reader.byteSize40)
  throw new Error('Invalid native DM Chooser text field');
 return value.bytes ? decodeGffText(value.bytes) : '';
}

function readChooserAreaName(reader) {
 if (reader.readBool()) return {text: readChooserText(reader)};
 return reader.readBool()
  ? {gender: reader.readByte(1, 1), strRef: reader.readDword(32)}
  : {text: readChooserText(reader)};
}

// Stock 31/7 replaces the current module's area list. Preserve the server's
// order and localized names so the consumer can resolve the active TLK.
export function readNetworkDmChooserAreas(reader) {
 const count = reader.readDword(32);
 if (count > Math.floor((reader.byteSize40 - reader.byteCursor44) / 12))
  throw new Error('Invalid native DM Chooser area count');

 const areas = [];
 for (let index = 0; index < count; index++) {
  const id = reader.readObjectIdClient();
  const name = readChooserAreaName(reader);
  const tag = readChooserText(reader);
  areas.push({id, name, tag});
 }
 if (reader.messageReadOverflow() || reader.messageReadUnderflow())
  throw new Error('Invalid native DM Chooser area fields');
 return {kind: 'dm-chooser-areas', areas};
}

function chooserSortKey(name) {
 const bytes = encodeGffText(name);
 const terminator = bytes.indexOf(0);
 const key = terminator < 0 ? bytes : bytes.subarray(0, terminator);
 return key.map(byte => byte >= 65 && byte <= 90 ? byte + 32 : byte);
}

function compareChooserNames(first, second) {
 const length = Math.min(first.length, second.length);
 for (let index = 0; index < length; index++) {
  if (first[index] !== second[index]) return first[index] - second[index];
 }
 return first.length - second.length;
}

// The stock module drops empty resolved names and inserts into the list in
// unsigned, ASCII-folded byte order. Equal names retain their receipt order.
export async function projectDmChooserAreas(areas, talkString) {
 const named = [];
 for (const {id, name, tag} of areas) {
  const text = name.text ?? (await talkString(name.strRef, name.gender))?.text;
  if (!text || text.charCodeAt(0) === 0) continue;
  named.push({area: {id, name: text, tag}, key: chooserSortKey(text)});
 }
 named.sort((first, second) => compareChooserNames(first.key, second.key));
 return named.map(({area}) => area);
}

// Once the real current module admits 31/7, stock automatically sends 31/8
// using every area ID in that snapshot. Opening the panel does not send this.
export function dmChooserAreaIdsRequest(areas) {
 const writer = new NativeMessageWriter(1);
 writer.create(4 + areas.length * 4, 0xffffffff, 1);
 writer.writeDword(areas.length, 32);
 for (const {id} of areas) {
  if (!Number.isInteger(id) || id < 0 || id > 0xffffffff)
   throw new Error('Invalid native DM Chooser area ID');
  writer.writeObjectIdClient(id);
 }
 writer.setPrefix(Uint8Array.of(112, 31, 8));
 return Uint8Array.from(writer.getWriteMessage().data);
}
