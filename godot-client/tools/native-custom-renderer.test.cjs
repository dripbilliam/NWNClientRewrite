const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {validateHostOptions,resolvePerformanceOptions}=require('./native-client-flags.cjs');

test('custom renderer is an explicit bare switch with the ordinary gameplay runtime',()=>{
 const base=['--local-only','--server=127.0.0.1:5123'];
 const custom=[...base,'--custom-renderer'];
 validateHostOptions(custom);
 assert.deepEqual(resolvePerformanceOptions(custom),resolvePerformanceOptions(base));
 assert.throws(()=>validateHostOptions([...custom,'--custom-renderer']),/Repeated/);
 assert.throws(()=>validateHostOptions([...base,'--custom-renderer=false']),/bare switch/);
});

test('launcher forwards the opt-in once after the Godot user argument separator',()=>{
 const join=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
 const host=fs.readFileSync(path.join(__dirname,'native-session-host.cjs'),'utf8');
 assert.match(join,/\[switch\]\$CustomRenderer\b/);
 assert.match(join,/if\(\$CustomRenderer\)\{\$nativeStart\.ArgumentList\.Add\('--custom-renderer'\)\}/);
 const separator=host.indexOf("'res://native_session_world.gd']:[]),'--'");
 const forward=host.indexOf("if(process.argv.includes('--custom-renderer'))nativeArgs.push('--custom-renderer')");
 assert.ok(separator>=0&&forward>separator&&forward<host.indexOf('launchArgs=nativeArgs'));
 assert.equal(host.match(/nativeArgs\.push\('--custom-renderer'\)/g)?.length,1);
});
