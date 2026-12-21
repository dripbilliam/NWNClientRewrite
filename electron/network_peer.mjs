import dgram from 'node:dgram';
import {lookup} from 'node:dns/promises';
import {EventEmitter} from 'node:events';
import {NetworkCrypto} from './network_crypto.mjs';
import {NetworkPacketCipher,requiresSessionEncryption} from './network_packet_cipher.mjs';
import {NetworkMessageInflater} from './network_message_inflater.mjs';
import {NetworkLogin} from '../src/network_login.js';
import {NetworkWindow} from '../src/network_window.js';
import {NetworkMessageAssembler,packetizeUncompressedMessage} from '../src/network_messages.js';
import {disconnectRequest,readDisconnectResponse} from '../src/network_login_packets.js';
import {readReliableFrame,writeReliableFrame} from '../src/network_frames.js';
import {isNetworkBytes} from '../src/network_bytes.js';
import {runtimeDiagnostics} from '../src/runtime_diagnostics.js';
import {networkConnectionFailure} from '../src/network_connection_failure.js';

// Stock NonWindowMessages dispatch (0x140246bf4 through 0x14024bbfb).
const stockDirectTags=new Set(['BNCR','BNCS','BNDM','BNDP','BNDR','BNDS','BNER','BNES','BNK0','BNK1',
 'BNK2','BNK3','BNK4','BNLM','BNLR','BNVR','BNVS','BNXI','BNXR']);
const directMessageId=bytes=>((bytes[0]<<24)|(bytes[1]<<16)|(bytes[2]<<8)|bytes[3])>>>0;

// Main-process connection owner. It has no observation-duration limit and no
// resource, character, renderer or local simulation policy. Game messages are
// delivered to the session owner, which controls admission/area readiness.
// Credentials and native crypto state never appear in emitted packet metadata.
export class NetworkPeer extends EventEmitter {
 #debugNetworkObserver=null;
 #debugAssertObserver=null;
 #inboundChecksumAssertion=null;
 #addressLookupAbort=null;
 constructor({crypto=new NetworkCrypto(),onDiagnostic=d=>runtimeDiagnostics.record(d.code,d.reason,d),runGeneralWork=null}={}){
  super();this.crypto=crypto;this.onDiagnostic=onDiagnostic;this.runGeneralWork=runGeneralWork;this.inflater=new NetworkMessageInflater();this.queue=Promise.resolve();this.started=false;this.closed=false;this.disconnecting=false;
 }
 setDebugNetworkObserver(observer){
  if(observer!==null&&typeof observer!=='function')throw new TypeError('Invalid native network debug observer');
  this.#debugNetworkObserver=this.closed?null:observer;
 }
 setDebugAssertObserver(observer){
  if(observer!==null&&typeof observer!=='function')throw new TypeError('Invalid native Debug Assert observer');
  this.#debugAssertObserver=this.closed?null:observer;
  this.#inboundChecksumAssertion=this.#debugAssertObserver?()=>observer('reliable-frame-checksum-mismatch'):null;
 }
 #observeDebugNetwork(event){
  try{this.#debugNetworkObserver(event);}catch{/* Logging cannot fail the game connection. */}
 }
 diagnose(d){this.onDiagnostic(d);this.emit('diagnostic',d);}
 enqueue(task){const result=this.queue.then(()=>{if(this.closed)throw new Error('Native network peer is closed');return task();});this.queue=result.catch(error=>{if(!this.window&&!this.connectionFailure)this.connectionFailure=networkConnectionFailure(error,this.connectionStage??'key-exchange');this.finish(new Error('Native network peer operation failed'));});return result;}
 async #resolveAddress(host){
  if(!this.runGeneralWork)return lookup(host,{family:4});
  const controller=new AbortController();
  this.#addressLookupAbort=controller;
  try{return await this.runGeneralWork(()=>lookup(host,{family:4}),{signal:controller.signal});}
  finally{this.#addressLookupAbort=null;}
 }
 async connect(identity,{host,port=5121,metadata,expectedServerPublicKey=null,timeout=12000}={}){
  if(this.started||this.closed)throw new Error('Native network peer has already started');this.started=true;
  if(typeof host!=='string'||!host.length||!Number.isInteger(port)||port<1||port>65535||!metadata||!Number.isInteger(timeout)||timeout<1||timeout>120000){const error=new Error('Invalid native network connection settings');this.connectionFailure=networkConnectionFailure(error,'validate-options');this.finish();throw error;}
  this.port=port;
  this.connectionStage='resolve-address';
  try{
   this.host=(await this.#resolveAddress(host)).address;
   if(this.closed)throw new Error('Native network connection closed');
   this.connectionStage='bind-socket';
   this.socket=dgram.createSocket('udp4');
   this.socket.on('error',()=>this.finish(new Error('Native network socket failed')));
   await new Promise((resolve,reject)=>{
    this.socket.once('error',reject);this.socket.bind(0,'0.0.0.0',()=>{this.bound=true;this.socket.removeListener('error',reject);if(this.closed){this.socket.close();this.bound=false;}resolve();});
   });
   if(this.closed)throw new Error('Native network connection closed');
   this.connectionStage='application-identity';
   const nativeMetadata={...metadata,port:this.socket.address().port,applicationId:metadata.applicationId??await this.crypto.applicationId()};
   this.connectionStage='platform-identity';
   if(typeof nativeMetadata.platformIdentifier==='function')nativeMetadata.platformIdentifier=await nativeMetadata.platformIdentifier(this.crypto);
   if(this.closed)throw new Error('Native network connection closed');
   this.connectionStage='login-context';
   this.login=new NetworkLogin(this.crypto,identity,nativeMetadata,{expectedServerPublicKey,onDiagnostic:d=>this.diagnose(d)});
   this.socket.on('message',(bytes,peer)=>{
    if(this.closed||peer.address!==this.host||peer.port!==this.port)return;
    const arrival=this.window?.roundTrip?performance.now():undefined;
    void this.enqueue(()=>this.receive(Uint8Array.from(bytes),arrival));
   });
   const admitted=new Promise((resolve,reject)=>{this.resolveConnect=resolve;this.rejectConnect=reject;});
   this.connectTimer=setTimeout(()=>this.finish(new Error('Native network login timed out')),timeout);
   void this.enqueue(async()=>{this.connectionStage='key-exchange';const next=await this.login.begin();this.connectionStage='send-key-exchange';await this.send(next.send);this.connectionStage='await-admission';});
   return await admitted;
  }catch(error){if(!this.disconnecting){this.connectionFailure??=networkConnectionFailure(error,this.connectionStage);this.diagnose({code:'network.connect-failed',reason:'Native connection preparation or admission failed',failure:this.connectionFailure});}this.finish();throw new Error(error?.message==='Native network login timed out'?error.message:'Native network connection failed',{cause:error});}
 }
 packet(direction,plain,wire){
  const p={direction,tag:plain[0]===77?'M':Buffer.from(plain.subarray(0,4)).toString('ascii').replace(/[^A-Za-z0-9]/g,'?'),length:plain.length,wireLength:wire.length,encrypted:wire[0]===73};
  if(plain[0]===77){const f=readReliableFrame(plain,direction==='in'?this.#inboundChecksumAssertion:null);p.frame={kind:f.kind,sequence:f.sequence,acknowledgement:f.acknowledgement};}this.emit('packet',p);return p;
 }
 async send(plain){
  const wire=this.cipher?await this.cipher.encode(plain):plain;if(this.closed)throw new Error('Native network peer is closed');
  const packet=this.packet('out',plain,wire);
  if(this.window?.roundTrip&&packet.frame?.kind===0)this.window.noteRoundTripSend(packet.frame.sequence,performance.now());
  await new Promise((resolve,reject)=>this.socket.send(wire,this.port,this.host,e=>e?reject(new Error('Native network send failed')):resolve()));
  if(this.#debugNetworkObserver&&plain.length>=4&&plain[0]===66){
   this.#observeDebugNetwork({kind:'direct-send',id:directMessageId(plain),length:plain.length});
  }
 }
 async receive(bytes,arrival){
  if(this.cipher&&bytes[0]!==73&&requiresSessionEncryption(bytes))throw new Error('Unencrypted native session packet');
  const plain=this.cipher&&bytes[0]===73?await this.cipher.decode(bytes):bytes;this.packet('in',plain,bytes);
  // The owned server sends authenticated ACK-only frames while a fresh key is
  // still being validated. Keep that transport alive without admitting the
  // player or accepting any game data before the explicit BNVR acceptance.
  if(this.cipher&&!this.window&&this.login?.phase==='validate'&&plain[0]===77){
   const frame=readReliableFrame(plain);
   if(frame.kind===1&&plain.length===12){await this.send(writeReliableFrame({kind:1,expected:0}));return;}
  }
  if(this.window&&plain[0]===77){
   const result=this.window.receive(plain,performance.now(),arrival);for(const response of result.send)await this.send(response);
   for(const frame of result.delivered){this.emit('frame',Uint8Array.from(frame.bytes));this.assembler.push(frame.bytes);}
   for(const message of this.assembler.drain()){
    let payload;
    try{payload=await this.inflater.decode(message.bytes,this.#debugAssertObserver);}catch{this.diagnose({code:'network.message-decompression-failed',reason:'Native message decompression failed',length:message.bytes.length});this.finish(new Error('Native message stream failed'));return;}
    if(this.#debugNetworkObserver&&payload.length>=3&&payload[0]===80){
     this.#observeDebugNetwork({kind:'application',direction:'in',major:payload[1],minor:payload[2],length:payload.length});
    }
    this.emit('message',payload);
   }
   return;
  }
  const tag=String.fromCharCode(...plain.subarray(0,4));
  if(this.#debugNetworkObserver&&plain.length>=4&&plain[0]===66){
   const id=directMessageId(plain),length=plain.length;
   this.#observeDebugNetwork({kind:'direct-receive',id,length});
   if(plain[1]===78){
    if(!stockDirectTags.has(tag))this.#observeDebugNetwork({kind:'direct-unhandled',id,length});
    else if(tag==='BNDP'&&!this.window)this.#observeDebugNetwork({kind:'direct-disconnected',id,length});
   }
  }
  if(this.window&&tag==='BNDP'){this.disconnectReason=readDisconnectResponse(plain);this.diagnose({code:'network.server-disconnected',reason:'Native server closed the connection',...this.disconnectReason});this.finish();return;}
  const next=await this.login.receive(plain);
  if(this.login.exchange.identity&&!this.cipher)this.cipher=new NetworkPacketCipher(this.crypto,this.login.exchange.identity);
  if(next.send)await this.send(next.send);
  if(next.failed){this.finish(new Error('Native server rejected login'));return;}
  if(next.admitted){
   this.window=new NetworkWindow({now:performance.now(),onDiagnostic:d=>this.diagnose(d)});this.assembler=new NetworkMessageAssembler({onDiagnostic:d=>this.diagnose(d)});
   if(this.#debugNetworkObserver)this.#observeDebugNetwork({kind:'window-assigned'});
   this.pollTimer=setInterval(()=>{if(!this.closed&&!this.disconnecting)void this.enqueue(async()=>{for(const response of this.window.poll(performance.now()))await this.send(response);});},100);
   clearTimeout(this.connectTimer);this.resolveConnect?.(next.remote);this.resolveConnect=this.rejectConnect=null;this.emit('admitted',next.remote);
  }
 }
 sendGameMessage(bytes){
  if(!isNetworkBytes(bytes)||bytes.length<3||bytes[0]!==112)throw new Error('Invalid native player request');
  if(this.closed||this.disconnecting||this.login?.phase!=='admitted'||!this.window)return Promise.reject(new Error('Native game connection is not ready'));
  const major=bytes[1],minor=bytes[2],length=bytes.length;
  // Only player and group input belongs to the local gameplay listener.
  // Keep the original request intact, before the reliable transport splits it.
  if((major===6||major===38)&&this.listenerCount('playerInput'))this.emit('playerInput',Uint8Array.from(bytes));
  const frames=packetizeUncompressedMessage(Uint8Array.from(bytes));
  return this.enqueue(async()=>{
   // Local cancellation is a request outcome, not a failed protocol operation.
   // Reject its caller after this serial task, so queued disconnect can finish.
   if(this.disconnecting)return false;
   if(this.login?.phase!=='admitted'||!this.window)throw new Error('Native game connection is not ready');
   for(const frame of frames)for(const response of this.window.enqueue(frame,performance.now()))await this.send(response);
   if(this.#debugNetworkObserver)this.#observeDebugNetwork({kind:'application',direction:'out',major,minor,length});
   return true;
  }).then(sent=>{if(!sent)throw new Error('Native game connection is not ready');});
 }
 disconnect(){
  if(this.closed)return Promise.resolve();if(this.disconnectPromise)return this.disconnectPromise;
  this.disconnecting=true;clearInterval(this.pollTimer);
  if(this.login?.phase!=='admitted'){this.finish();return Promise.resolve();}
  this.disconnectPromise=this.enqueue(async()=>{try{if(this.login?.phase==='admitted'){await this.send(disconnectRequest());await this.crypto.reset();}}finally{this.finish();}});return this.disconnectPromise;
 }
 finish(error=null){
  if(this.closed)return;this.closed=true;this.#debugNetworkObserver=null;this.#debugAssertObserver=null;this.#inboundChecksumAssertion=null;clearTimeout(this.connectTimer);clearInterval(this.pollTimer);this.inflater.close();this.crypto.close();
  this.#addressLookupAbort?.abort(new Error('Native network connection closed'));
  if(this.bound){try{this.socket.close();}catch{}}
  if(this.rejectConnect)this.rejectConnect(error??new Error('Native network connection closed'));this.resolveConnect=this.rejectConnect=null;
  if(error)this.diagnose({code:'network.peer-failed',reason:error.message});this.emit('closed',{failed:Boolean(error),...(this.disconnectReason?{reason:this.disconnectReason}:{})});
 }
 snapshot(){return{phase:this.closed?'closed':this.login?.phase??'new',loginPhase:this.login?.phase??'new',closed:this.closed,admitted:this.login?.phase==='admitted'&&!this.closed};}
}
