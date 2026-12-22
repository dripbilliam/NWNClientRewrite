// Uses the media decoders in the client's existing Electron distribution.
// The window is off-screen. Only movie frames and status leave this process.
const {app,BrowserWindow,net,protocol}=require('electron');
const fs=require('node:fs');
const {createConnection}=require('node:net');
const path=require('node:path');
const {pathToFileURL}=require('node:url');

const argument=name=>process.argv.find(value=>value.startsWith('--'+name+'='))?.slice(name.length+3);
const install=argument('install');
const profile=argument('runtime-home');
const port=Number(argument('transport-port'));
const token=argument('transport-token');
const clips=(argument('clips')??'').split(',');
const gain=Number(argument('volume')??'1');
const verifyAudio=argument('verify-audio')==='true';
const alloyRgba=argument('alloy-rgba')==='true';
if(!install||!path.isAbsolute(install)||!profile||!path.isAbsolute(profile)||!Number.isInteger(port)||port<1||port>65535||
 !/^[a-f0-9]{64}$/.test(token??'')||clips.length>20||
 clips.some(clip=>!/^[a-z0-9_]{1,32}$/.test(clip))||!Number.isFinite(gain))process.exit(2);
const movieFiles=clips.map(clip=>path.join(install,'data','mov',clip+'.wbm'));
fs.mkdirSync(profile,{recursive:true});
app.setPath('userData',profile);
app.setPath('sessionData',profile);
app.disableHardwareAcceleration();
app.commandLine.appendSwitch('disable-background-networking');
app.commandLine.appendSwitch('no-first-run');
app.commandLine.appendSwitch('force-device-scale-factor','1');
protocol.registerSchemesAsPrivileged([{scheme:'nwn-movie',privileges:{standard:true,secure:true,supportFetchAPI:true,stream:true}}]);

let window,rendering=false,frameInFlight=false,stopping=false,clipActive=false,skipPending=false;
let acknowledgeFrame;
const transport=createConnection({host:'127.0.0.1',port},()=>transport.write(token));
transport.setNoDelay(true);
function packet(kind,payload,size) {
 if(stopping)return;
 const header=Buffer.allocUnsafe(size?9:5);
 header.writeUInt32LE(payload.length+header.length-4);
 header[4]=kind;
 if(size){
  header.writeUInt16LE(size.width,5);
  header.writeUInt16LE(size.height,7);
 }
 transport.write(header);
 transport.write(payload);
}
function status(value){packet(2,Buffer.from(JSON.stringify(value)));}
transport.on('error',()=>shutdown(1));
transport.on('end',()=>shutdown(0));
transport.on('data',bytes=>{
 if(bytes.includes(97)&&frameInFlight){
  frameInFlight=false;
  acknowledgeFrame?.();
  acknowledgeFrame=undefined;
 }
 if(bytes.includes(115)&&clipActive){
  skipPending=true;
  if(window?.webContents)void window.webContents.executeJavaScript('globalThis.skipMovie?.()').catch(()=>{});
 }
});

function shutdown(code,flush=false){
 if(stopping)return;
 stopping=true;
 rendering=false;
 window?.destroy();
 const exit=()=>app.exit(code);
 if(flush)transport.end(exit);
 else{transport.destroy();exit();}
}

const html=`<!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src 'self'; style-src 'unsafe-inline'">
${alloyRgba?'':'<style>html,body,video{margin:0;width:100%;height:100%;background:#000}video{display:block;object-fit:contain}</style>'}<video playsinline></video>`;

async function browserOpen(){
 window=new BrowserWindow({width:640,height:480,show:false,focusable:false,useContentSize:true,
  webPreferences:{offscreen:true,backgroundThrottling:false,sandbox:true,contextIsolation:true,nodeIntegration:false,partition:'nwn-local-movie'}});
 window.webContents.session.protocol.handle('nwn-movie',async request=>{
  const url=new URL(request.url);
  if(url.hostname!=='local')return new Response(null,{status:404});
  if(url.pathname==='/')return new Response(html,{headers:{'content-type':'text/html'}});
  const match=/^\/clip\/(\d+)\.wbm$/.exec(url.pathname);
  const file=match&&movieFiles[Number(match[1])];
  if(!file||!['GET','HEAD'].includes(request.method))return new Response(null,{status:404});
  try{
   const result=await net.fetch(pathToFileURL(file).href,{method:request.method,headers:request.headers});
   const headers=new Headers(result.headers);
   headers.set('content-type','video/webm');
   return new Response(result.body,{status:result.status,headers});
  }catch{return new Response(null,{status:404});}
 });
 window.webContents.setWindowOpenHandler(()=>({action:'deny'}));
 window.webContents.on('will-navigate',event=>event.preventDefault());
 if(!alloyRgba)window.webContents.on('paint',(_event,_dirty,image)=>{
  if(!rendering||frameInFlight)return;
  const size=image.getSize();
  if(size.width<1||size.height<1||size.width>1280||size.height>720)return;
  const surface=image.toBitmap({scaleFactor:1});
  if(surface.length!==size.width*size.height*4)return;
  frameInFlight=true;
  packet(1,surface,size);
 });
 await window.loadURL('nwn-movie://local/');
}

function configureClip(index){
 return window.webContents.executeJavaScript(`new Promise(resolve=>{
  const video=document.querySelector('video');
  let finished=false;
  const timer=setTimeout(()=>complete(null),8000);
  function complete(size){
   if(finished)return;
   finished=true;
   clearTimeout(timer);
   video.onloadedmetadata=null;
   video.onerror=null;
   globalThis.skipMovie=null;
   resolve(size);
  }
  globalThis.skipMovie=()=>complete({skipped:true});
  video.onloadedmetadata=()=>complete({width:video.videoWidth,height:video.videoHeight,duration:video.duration});
  video.onerror=()=>complete(null);
  video.src='nwn-movie://local/clip/${index}.wbm';
  video.load();
 })`);
}

async function playClip(){
 let result=await window.webContents.executeJavaScript(`new Promise(async resolve=>{
  const video=document.querySelector('video');
  let frames=0,maxPcm=0,complete=false,frameCallback=0,stallTimer;
  const audio=globalThis.movieAudio;
  const direct=${alloyRgba};
  // The first request comes with play(). A new request arrives only after
  // the client has consumed the previous frame. The media clock never waits.
  let requested=resolve,copying=false,ending=false;
  if(direct)globalThis.nextMovieFrame=()=>new Promise(take=>{requested=take;});
  function finish(outcome){
   if(complete)return;
   if(outcome==='ended'&&copying){ending=true;return;}
   complete=true;
   clearTimeout(stallTimer);
   if(frameCallback)video.cancelVideoFrameCallback(frameCallback);
   video.pause();
   video.onended=null;
   video.onerror=null;
   globalThis.skipMovie=null;
   const end={outcome,frames,maxPcm,mediaTime:video.currentTime};
   if(direct)globalThis.nextMovieFrame=requested?null:()=>end;
   requested?.(end);
   requested=null;
  }
  async function deliver(){
   copying=true;
   let frame;
   try{
    frame=new VideoFrame(video);
    const {width,height}=frame.visibleRect;
    if(!width||!height||width>65535||height>65535||width*height*4+5>0xffffffff)
     throw Error('Invalid movie dimensions');
    const rgba=new ArrayBuffer(width*height*4);
    const planes=await frame.copyTo(rgba,{format:'RGBA',layout:[{offset:0,stride:width*4}]});
    if(complete)return;
    if(planes.length!==1||planes[0].offset!==0||planes[0].stride!==width*4)
     throw Error('Invalid movie rows');
    requested({width,height,rgba});
    requested=null;
   }catch{finish('failed');}
   finally{
    frame?.close();
    copying=false;
    if(ending)finish('ended');
   }
  }
  function armTimeout(){clearTimeout(stallTimer);stallTimer=setTimeout(()=>finish('failed'),8000);}
  function presented(){
   if(complete)return;
   frames++;
   if(audio){
    audio.analyser.getFloatTimeDomainData(audio.pcm);
    for(const sample of audio.pcm)maxPcm=Math.max(maxPcm,Math.abs(sample));
   }
   armTimeout();
   frameCallback=video.requestVideoFrameCallback(presented);
   if(direct&&requested&&!copying)void deliver();
  }
  globalThis.skipMovie=()=>finish('skipped');
  video.onended=()=>finish('ended');
  video.onerror=()=>finish('failed');
  video.volume=${Math.max(0,Math.min(1,gain))};
  armTimeout();
  try{
   if(audio)await audio.context.resume();
   if(complete)return;
   frameCallback=video.requestVideoFrameCallback(presented);
   await video.play();
  }catch{finish('failed');}
 })`,true);
 if(!alloyRgba)return result;
 // The renderer settles with either one decoded plane or the clip's final
 // status. Drain even the last ACK before allowing the next clip to load.
 let decoded;
 while(!result.outcome&&!stopping){
  if(!skipPending){
   const {width,height,rgba}=result;
   if(!(rgba instanceof ArrayBuffer)||rgba.byteLength!==width*height*4||frameInFlight)
    throw Error('Invalid decoded movie frame');
   decoded??={rowWidth:width,rowHeight:height};
   frameInFlight=true;
   packet(1,Buffer.from(rgba),{width,height});
   await new Promise(resolve=>{acknowledgeFrame=resolve;});
  }
  if(stopping)return;
  result=await window.webContents.executeJavaScript('globalThis.nextMovieFrame()');
 }
 return {...result,...decoded};
}

async function run(){
 await browserOpen();
 if(verifyAudio){
  await window.webContents.executeJavaScript(`(()=>{
   const context=new AudioContext(), analyser=context.createAnalyser(), mute=context.createGain();
   mute.gain.value=0;
   context.createMediaElementSource(document.querySelector('video')).connect(analyser);
   analyser.connect(mute);
   mute.connect(context.destination);
   globalThis.movieAudio={context,analyser,pcm:new Float32Array(analyser.fftSize)};
   return true;
  })()`);
 }
 for(let index=0;index<clips.length&&!stopping;index++){
  clipActive=true;
  skipPending=false;
  const name=clips[index];
  status({event:'loading',name});
  const metadata=await configureClip(index);
  if(stopping)return;
  let result={outcome:skipPending||metadata?.skipped?'skipped':'failed',frames:0,maxPcm:0};
  if(metadata?.width>0&&metadata.height>0&&!skipPending){
   if(!alloyRgba){
    const scale=Math.min(1,1280/metadata.width,720/metadata.height);
    window.setContentSize(Math.max(1,Math.round(metadata.width*scale)),Math.max(1,Math.round(metadata.height*scale)));
   }
   status({event:'playing',name,...metadata});
   rendering=true;
   result=await playClip();
   rendering=false;
  }
  clipActive=false;
  if(!stopping)status({event:'clip-ended',name,...result});
  if(alloyRgba&&!stopping&&(result.outcome==='failed'||(result.outcome==='ended'&&!result.frames)))
   throw Object.assign(Error('Movie decoder unavailable'),{code:'MOVIE_DECODE_FAILED'});
 }
 if(!stopping){packet(3,Buffer.alloc(0));shutdown(0,true);}
}
app.whenReady().then(run).catch(error=>{
 status({event:'worker-error',code:typeof error.code==='string'?error.code:'PLAYBACK_UNAVAILABLE'});
 shutdown(1,true);
});
