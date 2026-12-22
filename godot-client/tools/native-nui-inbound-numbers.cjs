const numericPatch = Symbol.for('nwnanalog.nuiInboundNumberPatch');
const maxFrameBytes = 1024 * 1024; // BridgeFrames.MAX_JSON excludes the newline.

function enabled({requested, localCheck, headless, runtime, portable, publicServers}) {
 return requested === '1' && localCheck === true && headless === true && runtime === 'editor' && !portable && !publicServers;
}

function current({enabled, authenticated, ending, session, lobby, owner, connection}) {
 return enabled && authenticated && !ending && owner != null && !owner.closed && owner === session && owner === lobby?.session && connection === lobby.connection;
}

function protocolFrame(message, generation, serial, preserveNumbers, recovery) {
 const payload = {...message, ...(message.kind === 'nui-create' ? {nativeSerial:serial} : {})};
 const inline = message.major === 55 && message.minor === 1 && message.kind === 'nui-create' && message.format === 1;
 const layout = message.major === 55 && message.minor === 5 && message.kind === 'nui-layout';
 if (recovery?.serial !== undefined) {
  if (!(inline || layout) || !recovery.current || generation !== recovery.generation || !Number.isSafeInteger(recovery.serial) || recovery.serial < 1 || recovery.serial !== serial) return null;
  payload.nativeSerial = serial;
  payload.stockNuiLayoutRecovery = true;
 }
 const eligible = inline || layout || message.major === 55 && message.minor === 4 && message.kind === 'nui-binds';
 if (preserveNumbers && eligible && message[numericPatch] !== undefined) payload.stockNuiNumbers = [1, message[numericPatch]];
 return {kind:'ui-protocol', generation, message:payload};
}

// Carry authored JSON directly through the outer bridge string. In particular,
// neither Godot's Variant parser nor the ordinary native64 wrapper owns it.
function alloyProtocolFrame(message, generation, windows, recovery) {
 if (message.major !== 55) return null;
 const {nuiTiming, ...payload} = message;
 const valid = serial => Number.isSafeInteger(serial) && serial > 0;
 const live = entry => {
  const serial = windows.get(entry.token)?.serial;
  return valid(serial) && (entry.nativeSerial === undefined || entry.nativeSerial === serial) ? serial : undefined;
 };
 if (message.kind === 'nui-binds' && message.minor === 4) {
  payload.updates = [];
  for (const update of message.updates) {
   const nativeSerial = live(update);
   if (nativeSerial !== undefined) payload.updates.push({...update, nativeSerial});
  }
  if (!payload.updates.length) return null;
 } else if (message.kind === 'nui-destroy' && message.minor === 2) {
  // The session read this serial immediately before applying the destruction.
  if (!valid(message.nativeSerial) || windows.has(message.token)) return null;
 } else if (message.kind === 'nui-create' && message.minor === 1 || message.kind === 'nui-layout' && message.minor === 5) {
  const nativeSerial = live(message);
  if (nativeSerial === undefined || recovery && (!recovery.current || generation !== recovery.generation || recovery.serial !== nativeSerial)) return null;
  payload.nativeSerial = nativeSerial;
  // The native resource worker receives the wire resref, never the empty
  // placeholder used for the session's deferred JUI admission.
  if (message.kind === 'nui-create' && message.format === 0) delete payload.layout;
 } else return null;
 const nativeNuiJson = JSON.stringify(payload, (_key, value) =>
  typeof value === 'bigint' ? JSON.rawJSON(String(value)) : Object.is(value, -0) ? JSON.rawJSON('-0') : value);
 return {kind:'ui-protocol', generation, message:{kind:message.kind, nativeNuiJson}};
}

function alloyInput(text) {
 if (typeof text !== 'string' || Buffer.byteLength(text, 'utf8') > maxFrameBytes) throw Error('Invalid native NUI reply');
 const body = JSON.parse(text, (_key, value, context) =>
  typeof value === 'number' && !Number.isSafeInteger(value) && /^-?\d+$/.test(context.source)
   ? BigInt(context.source) : value);
 const {token, serial, events, binds} = body;
 if (!Number.isInteger(token) || token === 0 || token !== (token | 0) ||
     !Number.isSafeInteger(serial) || serial <= 0 || !Array.isArray(events) || !Array.isArray(binds) ||
     events.length + binds.length !== 1) throw Error('Invalid native NUI reply');
 // All connection and player scope belongs to the active game session.
 return {token, serial, events, binds};
}

function frameText(frame) {
 const encode = value => JSON.stringify(value, (_key, entry) => typeof entry === 'bigint' ? {native64:String(entry)} : entry);
 let line = encode(frame);
 if (frame.kind === 'ui-protocol' && frame.message?.stockNuiNumbers !== undefined && Buffer.byteLength(line, 'utf8') > maxFrameBytes) {
  const {stockNuiNumbers, ...message} = frame.message;
  line = encode({...frame, message});
 }
 return line + '\n';
}

module.exports = {enabled, current, protocolFrame, alloyProtocolFrame, alloyInput, frameText};
