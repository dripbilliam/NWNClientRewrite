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

function frameText(frame) {
 const encode = value => JSON.stringify(value, (_key, entry) => typeof entry === 'bigint' ? {native64:String(entry)} : entry);
 let line = encode(frame);
 if (frame.kind === 'ui-protocol' && frame.message?.stockNuiNumbers !== undefined && Buffer.byteLength(line, 'utf8') > maxFrameBytes) {
  const {stockNuiNumbers, ...message} = frame.message;
  line = encode({...frame, message});
 }
 return line + '\n';
}

module.exports = {enabled, current, protocolFrame, frameText};
