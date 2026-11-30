import {OBJECT_INVALID} from './game_object_array.js';
import {NativeMessageWriter} from './native_message.js';

const CURRENT_AREA = new Uint8Array();

function stockJumpCoordinate(value) {
 if (!Number.isFinite(value)) throw new Error('Invalid native jump coordinates');
 const point = Math.fround(value);
 if (!Number.isFinite(point)) throw new Error('Invalid native jump coordinates');

 // Action103 formats native f32 with six decimal places before the DM
 // command parses it back to f32. Stock rounds exact ties away from zero.
 // Scaling an f32 by 1,000,000 is exact in f64 before that rounding step.
 const magnitude = Math.round(Math.abs(point) * 1_000_000) / 1_000_000;
 return Math.fround(point < 0 || Object.is(point, -0) ? -magnitude : magnitude);
}

// The keyboard route supplies no area name and lets the server choose Z.
// The connected owner supplies only a current, authorized scene point.
export function dmJumpToPointRequest({x, y}) {
 const nativeX = stockJumpCoordinate(x);
 const nativeY = stockJumpCoordinate(y);
 const writer = new NativeMessageWriter(1);
 writer.create(64, 0xffffffff, 1);
 writer.writeStringBytes(CURRENT_AREA);
 writer.writeFloat(nativeX, 1, 32);
 writer.writeFloat(nativeY, 1, 32);
 writer.writeFloat(0, 1, 32);
 writer.setPrefix(Uint8Array.of(112, 15, 1));
 return Uint8Array.from(writer.getWriteMessage().data);
}

// The stock keyboard action writes the current controlled actor before the hit target.
export function dmInstantKillRequest({actorId, targetId}) {
 for (const id of [actorId, targetId]) {
  if (!Number.isInteger(id) || id < 0 || id > 0xffffffff || id === OBJECT_INVALID) {
   throw new Error('Invalid native Instant Kill object ID');
  }
 }
 const writer = new NativeMessageWriter(1);
 writer.create(8, 0xffffffff, 1);
 writer.writeObjectIdClient(actorId);
 writer.writeObjectIdClient(targetId);
 writer.setPrefix(Uint8Array.of(112, 15, 7));
 return Uint8Array.from(writer.getWriteMessage().data);
}
