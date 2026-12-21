// Temporary protected-settings broker. There is no BrowserWindow, renderer,
// scene preparation or game asset decoding in this process.
const {app,safeStorage,Notification}=require('electron'),path=require('node:path'),fs=require('node:fs/promises'),{spawn}=require('node:child_process');
app.setName('nwn-model-viewer-research');
const developmentWorkspace=path.resolve(__dirname,'../..');
const localFs=require('node:fs');
// A profile-window trial must be isolated before Electron resolves the
// settings directory or the broker asks for the first profile status.
const profileTrial=process.env.NWNANALOG_ALLOY_LOGIN_CHECK;
function emptyLoginWorkspace(){
 if(!['locked','draft'].includes(profileTrial)||process.env.NWNANALOG_ALLOY_PRE_MAIN_CHECK!=='1'||
    !['--menu-check','--alloy-renderer'].every(flag=>process.argv.includes(flag))||
    process.argv.some(arg=>/^--(.*pipe|player-name|server|public-servers|portable-data)(=|$)/.test(arg)))
  throw Error('Login window check requires an offline menu with no account arguments');
 const parent=path.join(developmentWorkspace,'.cache','alloy-host','trial-profiles');
 localFs.mkdirSync(parent,{recursive:true});
 if(!localFs.realpathSync(parent).startsWith(localFs.realpathSync(developmentWorkspace)+path.sep))
  throw Error('Profile trial directory outside workspace');
 const directory=localFs.mkdtempSync(path.join(parent,'login-'));
 localFs.writeFileSync(path.join(directory,'.nwnanalog-dev-data'),'',{flag:'wx'});
 const documents=path.join(directory,'Documents');
 localFs.mkdirSync(documents);
 app.setPath('documents',documents);
 return directory;
}
const testData=profileTrial?emptyLoginWorkspace():process.env.NWN_DEVELOPMENT_DATA;
const developmentData=testData && path.isAbsolute(testData) && localFs.existsSync(path.join(testData,'.nwnanalog-dev-data'))
 ? testData
 : path.join(path.dirname(developmentWorkspace),path.basename(developmentWorkspace)+'-Data');
if(localFs.existsSync(path.join(developmentData,'.nwnanalog-dev-data'))){
 const roaming=path.join(developmentData,'Roaming');
 const local=path.join(developmentData,'Local');
 const temp=path.join(developmentData,'Temp');
 const userData=path.join(roaming,app.getName());
 for(const directory of [roaming,local,temp,userData])localFs.mkdirSync(directory,{recursive:true});
 app.setPath('appData',roaming);
 app.setPath('userData',userData);
 app.setPath('temp',temp);
 Object.assign(process.env,{APPDATA:roaming,LOCALAPPDATA:local,TEMP:temp,TMP:temp,TMPDIR:temp,NWN_DEVELOPMENT_DATA:developmentData});
}
app.whenReady().then(async()=>{
 const {ClientSettings,defaultModsDirectory}=await import('../../electron/client_settings.mjs');
 const {windowsProfileProtection}=await import('../../electron/windows_profile_protection.mjs');
 const project=path.resolve(__dirname,'..'),root=path.dirname(project),settingsDirectory=app.getPath('userData'),install=path.resolve(root,'../FullDecomp/NwnRootInstall');
 if(profileTrial&&(settingsDirectory!==path.join(testData,'Roaming',app.getName())||
    localFs.existsSync(path.join(settingsDirectory,'client-settings.json'))))
  throw Error('Profile trial settings must start empty');
 const settings=new ClientSettings({directory:settingsDirectory,encryption:safeStorage,windowsProtection:windowsProfileProtection(path.join(project,'.tools/native-profile/nwn-windows-profile.exe')),modsDirectory:profileTrial?path.join(testData,'Mods'):await defaultModsDirectory(install)});
 const loginPipe=process.argv.find(value=>value.startsWith('--private-login-pipe='))?.slice(21);
 let privateTestKey='';
 if(loginPipe){
  const privateLogin=require('./private-login.cjs'),input=privateLogin.connectPrivatePipe(loginPipe);
  if(['--action-check','--local-check','--creation-check','--script-floating-check','--script-floating-visual','--direct-handoff-check'].some(flag=>process.argv.includes(flag)))privateTestKey=await privateLogin.readPrivateKey(input);
  else await privateLogin.savePrivateLogin(input,settings);
 }
 const partnerPipe=process.argv.find(value=>value.startsWith('--barter-peer-key-pipe='))?.slice('--barter-peer-key-pipe='.length);
 let barterPeerCdKey='';
 if(partnerPipe){
  if(!process.argv.includes('--action-check')||!process.argv.includes('--action-barter-check')&&!process.argv.includes('--action-lobby-pages-check'))throw Error('Participant credentials require an owned two-participant test');
  const privateLogin=require('./private-login.cjs');barterPeerCdKey=await privateLogin.readPrivateKey(privateLogin.connectPrivatePipe(partnerPipe));
 }
 const status=await settings.status();
 if(process.env.NWNANALOG_ALLOY_PLAYERS_PEER==='1'&&process.argv.includes('--alloy-live-trial')){
  if(partnerPipe||loginPipe||!['--alloy-renderer','--local-only','--server=127.0.0.1:5135','--detailed-profiling=off',
     '--native-shadow-lights=4'].every(arg=>process.argv.includes(arg))||process.argv.includes('--public-servers')||
     !['PLAYERS_CHECK','HUD_CHECK','FUNCTIONAL_CHECK'].every(flag=>process.env['NWNANALOG_ALLOY_'+flag]==='1'))
   throw Error('The second player requires the dedicated local Players test');
  // Keep the main player selected. The second participant uses the other
  // saved login only for this visit, through the existing session startup.
  barterPeerCdKey=await settings.otherLocalPlayerKey();
 }
 let userDirectory;for(const name of ['Neverwinter Nights.0','Neverwinter Nights']){const candidate=path.join(app.getPath('documents'),name);try{await fs.access(path.join(candidate,'nwsync/nwsyncmeta.sqlite3'));userDirectory=candidate;break;}catch{}}
 userDirectory??=path.join(app.getPath('documents'),'Neverwinter Nights');
 const args=process.argv.slice(2);let cdKey=privateTestKey;privateTestKey='';
 const child=spawn('node',[path.join(__dirname,'native-session-host.cjs'),...args],{cwd:root,windowsHide:true,env:{...process.env,NWN_CLIENT_NOTICE_ELECTRON_DIRECTORY:path.dirname(process.execPath),NWN_CLIENT_MOVIE_RUNTIME:process.execPath},stdio:['pipe','inherit','inherit','ipc']});
 const removeBroker=require('./settings-broker.cjs').installSettingsBroker(child,profileTrial?{status:()=>settings.status()}:settings);child.once('exit',removeBroker);
 const removeTellBroker=require('./chat-tell-notice.cjs').installChatTellNoticeBroker(child,Notification);
 child.once('exit',removeTellBroker);
 child.once('error',()=>app.exit(1));child.once('exit',code=>app.exit(code??1));
 const bytes=Buffer.from(JSON.stringify({settingsDirectory,userDirectory,settings:status,cdKey,barterPeerCdKey}));cdKey='';barterPeerCdKey='';child.stdin.end(bytes,()=>bytes.fill(0));
}).catch(error=>{
 console.error('Native client startup failed:',error instanceof Error?error.message:'Unknown startup error');
 app.exit(1);
});
