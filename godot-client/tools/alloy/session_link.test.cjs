'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {recordLocalDisconnect, checkAreaVisits, checkBackpackVisits, checkCreatureExamine, checkPlaceableExamine, beginExit, observeExit} = require('./session_link.cjs');

test('the multiplayer session loads item assignment without the icon renderer', async () => {
  const guard = require('node:module').registerHooks({
    resolve(specifier, context, next) {
      const entry = next(specifier, context);
      assert.doesNotMatch(entry.url, /\/(?:network_quickbar_items|item_icon|native_ui_assets|inventory_layout)\.js$/);
      return entry;
    }
  });
  try {
    const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
    assert.equal(typeof NetworkGameSession, 'function');
  } finally {
    guard.deregister();
  }
});

test('a travel timeout or orderly close alone does not imply link loss', () => {
  const host = {success:false, failure:'Timed out', nativeSocketEvents:[{kind:'end'}, {kind:'close'}]};
  const before = structuredClone(host);
  recordLocalDisconnect(host, {protocol_finish_ack:true});
  assert.deepEqual(host, before);
});

test('separate bytes accepted by the client from unsent bytes at disconnect', () => {
  const host = {failure:'Native engine exited with failure', nativeSocketEvents:[
    {kind:'error', code:'ECONNRESET', syscall:'read', ending:false},
    {kind:'close', read:70, written:100, ending:true, incompleteCommand:true}
  ]};
  recordLocalDisconnect(host, {
    protocol_disconnect:{poll_error:0,status:0,input_bytes:92,incomplete_frame_bytes:9,output:{bytes_sent:80,queued_bytes:3,would_block:4}},
    protocol_output:{bytes_sent:100,queued_bytes:15}, alloy_live_check:{step:'journal open'}
  });
  assert.equal(host.success, false);
  assert.match(host.failure, /Local client connection/);
  assert.deepEqual(host.localDisconnect, {
    step:'journal open', clientObservedAt:null, pollError:0, status:0, readError:null, writeError:null,
    socketError:'ECONNRESET', socketOperation:'read', availableAtRead:null, hostEndingAtFirstEvent:false, inputEnded:false,
    hostWrittenAtClose:100, clientReadBytes:92, unconfirmedHostBytes:8,
    incompleteFrameBytes:9, incompleteCommand:true, outputAt:'disconnect',
    acceptedBytes:80, hostReadAtClose:70, unconfirmedBytes:10, queuedBytes:3, blockedWrites:4
  });
});

test('keep earlier errors and leave missing or incomparable counters unknown', () => {
  for (const events of [[], [{kind:'close',ending:true,read:9}]]) {
    const host = {failure:'Earlier failure', nativeSocketEvents:events};
    recordLocalDisconnect(host, {protocol_disconnect:{status:0,poll_error:0},
      protocol_output:{bytes_sent:5}, protocol_read_error:{error:11}, protocol_write_error:{error:12}});
    assert.equal(host.failure, 'Earlier failure');
    assert.equal(host.localDisconnect.unconfirmedBytes, null);
    assert.equal(host.localDisconnect.unconfirmedHostBytes, null);
    assert.equal(host.localDisconnect.clientReadBytes, null);
    assert.equal(host.localDisconnect.hostEndingAtFirstEvent, events.length ? true : null);
    assert.equal(host.localDisconnect.outputAt, 'shutdown');
    assert.equal(host.localDisconnect.readError, 11);
    assert.equal(host.localDisconnect.writeError, 12);
  }
});

test('a complete client write does not prove receipt in the opposite direction', () => {
  for (const [input,expected] of [[undefined,null],[0,3416],[3416,0],[3400,16],[3417,null],[-1,null]]) {
    const host={nativeSocketEvents:[{kind:'close',read:18459,written:3416}]};
    recordLocalDisconnect(host, {
      protocol_disconnect:{output:{bytes_sent:18459},input_bytes:input},
      protocol_read_error:{error:1,expected:1,available:0}
    });
    assert.equal(host.localDisconnect.unconfirmedBytes, 0);
    assert.equal(host.localDisconnect.unconfirmedHostBytes, expected);
    assert.equal(host.localDisconnect.availableAtRead, 0);
    assert.equal(host.localDisconnect.socketOperation, null);
  }
});

test('ordinary Alloy shutdown keeps the first failed local write alongside host events', () => {
  const host = require('node:fs').readFileSync(require.resolve('../native-session-host.cjs'), 'utf8');
  const guard = host.match(/^  if\([^\n]+value\.protocol_disconnect\)\n\s+require\('.\/alloy\/session_link.cjs'\).recordLocalDisconnect\(report,value\);/m);
  assert.ok(guard);
  const classify = require('node:vm').compileFunction(guard[0],
    ['require','alloyRenderer','alloyLiveTrial','report','value']);
  const report = {success:false,failure:'Native engine exited with failure',nativeSocketEvents:[
    {kind:'error',at:61,code:'ECONNRESET',syscall:'read',ending:false},
    {kind:'close',at:63,read:90,written:95,ending:false,incompleteCommand:false}
  ]};
  const loss = {status:0,poll_error:0,observed_at_ms:60,input_bytes:95,output:{bytes_sent:100,queued_bytes:16}};
  const load = path => require('../' + path);
  classify(load,true,false,report,{protocol_disconnect:loss,protocol_write_error:{error:1}});
  assert.equal(report.localDisconnect.clientObservedAt,60);
  assert.equal(report.localDisconnect.unconfirmedBytes,10);
  assert.equal(report.localDisconnect.unconfirmedHostBytes,0);
  assert.equal(report.localDisconnect.queuedBytes,16);
  assert.equal(report.localDisconnect.writeError,1);
  assert.equal(report.localDisconnect.readError,null);
  assert.equal(report.localDisconnect.socketOperation,'read');
  const normal = {success:true};
  classify(load,true,false,normal,{protocol_finish_ack:true});
  assert.deepEqual(normal,{success:true});
});

// Run the production socket reader without starting the host or sending chat.
function localReader(socket, pump, lobby, browser, directPortal, generalWork) {
  const fs = require('node:fs');
  const vm = require('node:vm');
  const {PassThrough} = require('node:stream');
  const host = fs.readFileSync(require.resolve('../native-session-host.cjs'), 'utf8');
  const start = host.indexOf('let buffered=', host.indexOf('server=net.createServer(client=>'));
  const stop = host.indexOf('const socketEvent=', start);
  assert.ok(start >= 0 && stop > start);
  const install = vm.compileFunction('let admissionStopped;\n' + host.slice(start, stop) + '\nreturn [() => buffered.length, () => admissionStopped];',
    ['client', 'socket', 'cxDevice', 'authenticated', 'isCxCommand', 'creationBridge',
      'directHandoffCheck', 'commandPump', 'finish', 'lobby', 'browser', 'ending', 'directPortal', 'generalWork', 'alloyRenderer', 'report']);
  const client = socket ?? new PassThrough();
  const commands = [], errors = [], sizes = [], report = {};
  const [remaining, retired] = install(client, client, undefined, true, () => false,
    (_stage, _kind, size) => sizes.push(size), false, pump ?? {push:m => commands.push(m),close(){}},
    reason => errors.push(reason), lobby, browser, !socket, directPortal, generalWork, true, report);
  return {client, commands, errors, sizes, remaining, retired, report};
}

test('split UTF-8 in a HUD command reaches the command pump intact and in order', async () => {
  const {once} = require('node:events');
  const {client, commands, errors, sizes, remaining} = localReader();
  const first = {kind:'chat', connection:7, channel:1, text:'Étoile, 雪, 🌙'};
  const second = {kind:'chat', connection:7, channel:1, text:'second'};
  const encode = value => Buffer.from(JSON.stringify(value) + '\n');
  const one = encode(first), two = encode(second);
  const end = once(client, 'end');
  for (const byte of one.subarray(0, -1)) client.write(Buffer.from([byte]));
  assert.equal(commands.length, 0);
  client.end(Buffer.concat([one.subarray(-1), two]));
  await end;
  assert.deepEqual(errors, []);
  assert.deepEqual(commands, [first, second]);
  assert.deepEqual(sizes, [one.length, two.length]);
  assert.equal(remaining(), 0);
});

test('only the complete local finish command records receipt before dispatch', async () => {
  const {once} = require('node:events');
  const {client, commands, report, errors} = localReader();
  const end = once(client, 'end');
  const finish = {kind:'finished', connection:4, success:true};
  client.write(JSON.stringify({kind:'lobby-leave', connection:4}) + '\n' + JSON.stringify(finish));
  assert.equal(report.nativeFinish, undefined);
  const before = Date.now();
  client.end('\n');
  await end;
  assert.deepEqual(errors, []);
  assert.equal(commands.length, 2);
  assert.deepEqual(commands[1], finish);
  assert.ok(report.nativeFinish.receivedAt >= before && report.nativeFinish.receivedAt <= Date.now());
  assert.equal(report.nativeFinish.ackAt, undefined);
});

test('a local close in a multibyte HUD command never submits the partial line', async () => {
  const {once} = require('node:events');
  const {client, commands, errors, remaining} = localReader();
  const end = once(client, 'end');
  client.end(Buffer.from('{"kind":"chat","text":"É').subarray(0, -1));
  await end;
  assert.ok(remaining() > 0);
  assert.deepEqual(commands, []);
  assert.deepEqual(errors, []);
});

test('retiring the command pump also stops control messages scheduled for the next turn', async () => {
  const {NativeCommandPump} = await import('../native-command-pump.mjs');
  const ran = [];
  const pump = new NativeCommandPump(message => ran.push(message.kind), assert.fail);
  const queued = [pump.push({kind:'browser-input'}), pump.push({kind:'item-use'})];
  pump.close();
  await Promise.all([...queued, pump.push({kind:'lobby-play'})]);
  assert.deepEqual(ran, []);
  assert.equal(pump.tasks.size, 0);
});

async function localPair(t) {
  const net = require('node:net');
  const {once} = require('node:events');
  const server = net.createServer();
  t.after(() => server.close());
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const accepted = once(server,'connection');
  const peer = net.createConnection(server.address().port,'127.0.0.1');
  t.after(() => peer.destroy());
  const [[client]] = await Promise.all([accepted, once(peer,'connect')]);
  t.after(() => client.destroy());
  client.on('error', error => assert.equal(error.code, 'ECONNRESET'));
  const closed = new Promise(resolve => client.once('close', resolve));
  return {client,peer,closed};
}

test('losing the local client retires admission and queued commands before process exit', async t => {
  const {NativeCommandPump} = await import('../native-command-pump.mjs');
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {NativeDirectPortal} = await import('../native-direct-portal.mjs');
  const {ServerBrowserService} = await import('../server-browser-service.mjs');
  const {ServerEndpointPolicy} = await import('../server-endpoint.mjs');
  const {defaultBrowserFilters} = await import('../server-browser-filters.mjs');
  for (const stage of ['browser', 'direct', 'attached']) {
    await t.test(stage, {timeout:5000}, async t => {
      let release, entered, scan, connects = 0, leaves = 0;
      const paused = new Promise(resolve => { entered = resolve; });
      const gate = new Promise(resolve => { release = resolve; });
      let portal, remote;
      const diagnostics = [];
      const work = require('../native-general-work-host.cjs').createGeneralWorkHost({
        currentConnection:() => lobby.connection,
        send:message => { if (message.kind === 'general-work-acquire') entered(); }
      });
      work.negotiate(1);
      const lobby = new NativeLobby({
        publish:() => {},
        listLocal:async ({signal}) => {
          scan = signal;
          if (stage !== 'attached') { entered(); await gate; }
          return [];
        },
        connect:async connection => {
          connects++;
          if (stage === 'attached') {
            const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
            const {NetworkPeer} = await import('../../../electron/network_peer.mjs');
            const onDiagnostic = event => diagnostics.push(event.code);
            remote = new NetworkPeer({runGeneralWork:work.run,onDiagnostic});
            const session = new NetworkGameSession({peer:remote,resources:{},onDiagnostic,
              identity:{dispose(){}},build:{dispose(){}}});
            lobby.attach(session,connection);
            portal.bind(session,connection);
            // Hold the real address request until the local client disconnects.
            await session.connect({host:'127.0.0.1',port:5135,metadata:{}});
          }
        },
        disconnect:({targetSession}) => {
          if (targetSession) leaves++;
          return targetSession?.disconnect();
        }
      });
      portal = new NativeDirectPortal({lobby,policy:{},configFor:() => null,prepare:assert.fail,install:assert.fail,
        isCurrent:(owner,id) => lobby.session === owner && lobby.connection === id});
      const browser = new ServerBrowserService({
        lobby, policy:new ServerEndpointPolicy(), settings:async () => ({hasSavedCdKey:true}),
        store:{load:async () => ({favorites:[],history:[],last:{},browserFilters:defaultBrowserFilters()}),
          remember:assert.fail,settled:async () => {}}, send:() => {}
      });
      const ran = [], failures = [];
      const pump = new NativeCommandPump(async message => {
        ran.push(message.kind);
        if (message.kind === 'chat') await gate;
        if (message.kind === 'browser-input') await browser.command(message);
        if (message.kind === 'browser-observed') await lobby.join(message);
      }, error => failures.push(error.message));
      const {client,peer,closed} = await localPair(t);
      try {
        const reader = localReader(client, pump, lobby, browser, portal, work);
        await browser.command({connection:0,operation:'open',listTab:'History'});
        const join = stage === 'direct' ? {kind:'browser-observed',connection:0,details:{}} :
          {kind:'browser-input',connection:0,viewId:browser.view.id,operation:'join',direct:true,
            values:{host:'127.0.0.1',port:5121,name:'Local',password:'',cdKey:''}};
        peer.write([ {kind:'chat'}, {kind:'item-use'}, join ].map(m => JSON.stringify(m)+'\n').join(''));
        await paused;
        if (stage === 'direct') peer.end();
        else peer.resetAndDestroy();
        await closed;
        const cancelledBeforeRelease = scan.aborted;
        const retirement = reader.retired();
        assert.ok(retirement);
        release();
        for (const job of await retirement) assert.equal(job.status,'fulfilled');
        await Promise.all([...pump.tasks]);
        await new Promise(resolve => setImmediate(resolve));
        assert.deepEqual([...reader.errors,...failures], []);
        assert.deepEqual({cancelledBeforeRelease,connects,leaves,ran},
          {cancelledBeforeRelease:true,connects:stage === 'attached' ? 1 : 0,
            leaves:stage === 'attached' ? 1 : 0,ran:['chat',join.kind]});
        assert.equal(lobby.session, null);
        assert.equal(lobby.phase, 'menu');
        assert.equal(browser.closed, true);
        assert.equal(work.available(), false);
        assert.equal(portal.snapshot().boundConnection, null);
        if (stage === 'attached') {
          assert.equal(remote.connectionStage, 'resolve-address');
          assert.equal(remote.closed, true);
          assert.ok(!remote.socket);
          assert.deepEqual(diagnostics.filter(code => code?.endsWith('connect-failed')), []);
        }
      } finally {
        release();
        work.close();
        await browser.retire();
        await portal.dispose();
      }
    });
  }
});

test('losing the local client after connect retires the resource owner before host exit', async t => {
  const {EventEmitter} = require('node:events');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {NativeDirectPortal} = await import('../native-direct-portal.mjs');
  const {ServerEndpointPolicy} = await import('../server-endpoint.mjs');
  const {ServerBrowserService} = await import('../server-browser-service.mjs');
  const {defaultBrowserFilters} = await import('../server-browser-filters.mjs');
  // A native 1/3 reply with no manifest, custom language table or HAKs.
  const {NativeMessageWriter} = await import('../../../src/native_message.js');
  const writer = new NativeMessageWriter(1);
  writer.create(64,0xffffffff,1);
  writer.writeStringBytes(new Uint8Array());
  writer.writeBool(false);
  writer.writeStringBytes(new Uint8Array());
  writer.writeStringBytes(Buffer.from('Prelude'));
  writer.writeByte(0);
  writer.setPrefix(Uint8Array.of(80,1,3));
  const resources = Uint8Array.from(writer.getWriteMessage().data);
  for (const stage of ['resources','resources-unavailable']) {
    await t.test(stage, {timeout:8000}, async t => {
      const {client,peer,closed} = await localPair(t);
      const network = new EventEmitter();
      const sent = [], leaves = [];
      let disposed = 0, disconnects = 0, rules = 0, release, opening;
      const loading = new Promise(resolve => { opening = resolve; });
      const gate = new Promise(resolve => { release = resolve; });
      network.connect = async () => ({build:{}});
      network.sendGameMessage = async bytes => sent.push([...bytes.slice(0,3)]);
      network.disconnect = async () => { disconnects++; network.emit('closed'); };
      const session = new NetworkGameSession({peer:network,identity:{dispose(){}},build:{build:{},dispose(){}},
        resources:{findFile:async () => ({}),close:() => { disposed++; }},
        openModule:async () => {
          if (stage === 'resources-unavailable') throw Error('Unavailable test module');
          opening(true);
          await gate;
          return {};
        },
        loadRules:async () => { rules++; return {}; }});
      const lobby = new NativeLobby({
        publish:() => {},listLocal:async () => [],
        connect:async connection => {
          lobby.attach(session,connection);
          portal.bind(session,connection);
          await session.connect({metadata:{connectionType:16}});
        },
        disconnect:({targetSession,saveCharacter}) => {
          leaves.push([targetSession === session,saveCharacter]);
          return targetSession.disconnect();
        }
      });
      const portal = new NativeDirectPortal({lobby,policy:{},configFor:() => null,prepare:assert.fail,install:assert.fail,
        isCurrent:(owner,id) => lobby.session === owner && lobby.connection === id});
      const browser = new ServerBrowserService({
        lobby,policy:new ServerEndpointPolicy(),settings:async () => ({hasSavedCdKey:true}),
        store:{load:async () => ({favorites:[],history:[],last:{},browserFilters:defaultBrowserFilters()}),
          remember:async () => {},settled:async () => {}},send:() => {}
      });
      const work = require('../native-general-work-host.cjs').createGeneralWorkHost({
        currentConnection:() => lobby.connection,send:assert.fail
      });
      t.after(async () => {
        release();
        await session.disconnect();
        await browser.retire();
        await portal.dispose();
        work.close();
      });
      const reader = localReader(client,undefined,lobby,browser,portal,work);
      await browser.command({connection:0,operation:'open',listTab:'History'});
      await browser.command({connection:0,viewId:browser.view.id,operation:'join',direct:true,
        values:{host:'127.0.0.1',port:5121,name:'Local',password:'',cdKey:''}});
      assert.equal(lobby.joinWork,null);
      assert.equal(browser.joining,false);
      assert.equal(lobby.session,session);
      network.emit('message',resources);
      if (stage === 'resources') assert.equal(await Promise.race([loading,session.delivery]),true);
      else await session.delivery;
      assert.equal(session.phase,stage);
      assert.equal(lobby.snapshot().canCancelJoin,true);
      const before = sent.length;
      if (stage === 'resources') peer.resetAndDestroy();
      else peer.end();
      await closed;
      for (const result of await reader.retired()) assert.equal(result.status,'fulfilled');
      const retired = session.closed;
      release();
      await session.delivery;
      assert.deepEqual({retired,leaves,disposed,disconnects,rules,extra:sent.slice(before)},
        {retired:true,leaves:[[true,false]],disposed:1,disconnects:1,rules:0,extra:[]});
      assert.equal(lobby.connection,2);
      assert.equal(lobby.phase,'menu');
      assert.equal(lobby.session,null);
    });
  }
});

test('a lost client cannot carry a portal into the next server', async t => {
  const {NativeMessageWriter} = await import('../../../src/native_message.js');
  const {encodeGffText} = await import('../../../src/gff_text.js');
  const packet = (major,minor,strings,flag) => {
    const writer = new NativeMessageWriter(1);
    writer.create(128,0xffffffff,1);
    for (const value of strings) writer.writeStringBytes(encodeGffText(value));
    writer.writeBool(flag);
    writer.setPrefix(Uint8Array.of(80,major,minor));
    return Uint8Array.from(writer.getWriteMessage().data);
  };
  const activate = packet(42,1,['127.0.0.1:5135','','Arrival'],false);
  const character = packet(43,3,['traveller'],true);
  const {EventEmitter} = require('node:events');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {NetworkPeer} = await import('../../../electron/network_peer.mjs');
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {NativeDirectPortal} = await import('../native-direct-portal.mjs');
  const {ServerEndpointPolicy} = await import('../server-endpoint.mjs');
  const {ServerBrowserService} = await import('../server-browser-service.mjs');
  for (const stage of ['playing','prepared','retiring','connecting']) {
    await t.test(stage, {timeout:5000}, async t => {
      const {client,peer,closed} = await localPair(t);
      const lobby = new NativeLobby({publish:() => {}});
      const policy = new ServerEndpointPolicy({allowed:[{host:'127.0.0.1',port:5135}]});
      const browser = new ServerBrowserService({lobby,policy,store:{settled:async () => {}}});
      const originPeer = new EventEmitter();
      const requests = [];
      originPeer.sendGameMessage = async bytes => requests.push([...bytes]);
      originPeer.disconnect = async () => { originPeer.emit('closed'); };
      const identity = () => ({forPortal:identity,dispose(){}});
      const origin = new NetworkGameSession({peer:originPeer,identity:identity(),resources:{},build:{dispose(){}}});
      lobby.connection = 1;
      lobby.attach(origin,1);
      Object.assign(origin,{phase:'playing',characterConfirmed:true,characterSubmitted:true,areaReadySent:true});
      origin.publish();
      let release, installs = 0;
      const gate = new Promise(resolve => { release = resolve; });
      const work = require('../native-general-work-host.cjs').createGeneralWorkHost({
        currentConnection:() => lobby.connection,send:() => {}
      });
      work.negotiate(1);
      const diagnostics = [];
      const onDiagnostic = event => diagnostics.push(event.code);
      const remote = new NetworkPeer({runGeneralWork:work.run,onDiagnostic});
      let next;
      const portal = new NativeDirectPortal({
        lobby,policy,configFor:() => ({}),isCurrent:(s,c) => s === lobby.session && c === lobby.connection,
        prepare:async request => {
          next = new NetworkGameSession({peer:remote,identity:request.loginIdentity,resources:{},build:{dispose(){}},onDiagnostic});
          return {session:next,metadata:{connectionType:16}};
        },
        retire:async () => { if (stage === 'retiring') await gate; },
        install:(value,connection) => { installs++; lobby.attach(value.session,connection); }
      });
      t.after(async () => {
        release();
        work.close();
        await portal.dispose();
        await origin.disconnect();
        if (next) await next.disconnect();
        else await remote.disconnect();
      });
      portal.bind(origin,1);
      const reader = localReader(client,undefined,lobby,browser,portal,work);
      const handoff = () => origin.receive(character);
      if (stage !== 'playing') {
        await origin.receive(activate);
        assert.deepEqual(requests,[[112,43,1]]);
        if (stage !== 'prepared') await handoff();
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(portal.snapshot().phase, stage);
      }
      peer.resetAndDestroy();
      await closed;
      release();
      if (stage === 'prepared') await handoff();
      await reader.retired();
      await new Promise(resolve => setImmediate(resolve));
      assert.deepEqual({installs,started:remote.started,bound:portal.snapshot().boundConnection},
        {installs:stage === 'connecting' ? 1 : 0,started:stage === 'connecting',bound:null});
      assert.equal(portal.snapshot().pending, false);
      assert.ok(!remote.socket);
      if (next) assert.equal(next.closed, true);
      else assert.equal(origin.closed, false);
      assert.deepEqual(diagnostics.filter(code => code?.endsWith('connect-failed')), []);
    });
  }
});

function readyCommand() {
  const fs = require('node:fs');
  const vm = require('node:vm');
  const source = fs.readFileSync(require.resolve('../native-session-host.cjs'), 'utf8');
  const start = source.indexOf("if(message.kind==='area-ready')");
  const stop = source.indexOf("if(playersFixture&&['native-players'", start);
  assert.ok(start > 0 && stop > start);
  return vm.compileFunction('return (async () => {' + source.slice(start, stop) + '})();',
    ['message','session','lobby','report','crashContext','entryPlayerArrivalSessions',
     'directPortal','ownsConnection','ending','authenticated']);
}

test('a ready send completing during rejoin stays with its original connection', async () => {
  const {EventEmitter} = require('node:events');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {createEntryPlayerArrivals} = require('../native-entry-player-arrivals.cjs');
  const run = readyCommand();
  const peer = new EventEmitter();
  let complete;
  peer.sendGameMessage = () => new Promise(resolve => { complete = resolve; });
  const session = new NetworkGameSession({peer, resources:{}});
  session.phase = 'area-loading';
  session.areaGeneration = 1;
  session.world.areaId = 51;
  const lobby = {connection:1};
  const report = {areas:[]}, recorded = [];
  const receipts = createEntryPlayerArrivals();
  const observer = receipts.attach(lobby.connection);
  observer.delivery(session, {kind:'client-area'});
  const pending = run({kind:'area-ready', connection:1, areaId:51, generation:1}, session, lobby, report,
    {record:(kind, data) => recorded.push([kind, data])}, new WeakMap([[session, observer]]));
  assert.equal(typeof complete, 'function');
  assert.deepEqual(report.areas, []);
  session.closed = true;
  lobby.connection = 3;
  complete();
  await pending;
  assert.equal(receipts.receipts[0].connection, 1);
  assert.deepEqual(report.areas, [{connection:1, id:51, generation:1}]);
  assert.deepEqual(recorded, [['area-ready', {connection:1, areaId:51, generation:1}]]);
  assert.equal(session.phase, 'area-loading');
});

test('failed area admission releases only the area that still owns the send', async t => {
  const {EventEmitter} = require('node:events');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {NativeDirectPortal} = await import('../native-direct-portal.mjs');
  const run = readyCommand();
  for (const change of ['current', 'generation', 'area', 'rejoin', 'cancel', 'closed']) {
    await t.test(change, async () => {
      const peer = new EventEmitter();
      let rejectSend, disconnects = 0, sent;
      peer.sendGameMessage = bytes => new Promise((_, reject) => {
        sent = [...bytes].slice(0, 3);
        rejectSend = reject;
      });
      peer.disconnect = async () => { disconnects++; };
      const session = new NetworkGameSession({peer, resources:{}, identity:{dispose(){}}, build:{dispose(){}}});
      session.areaGeneration = 3;
      session.world.areaId = 51;
      session.phase = 'area-loading';
      const published = [], report = {areas:[]};
      const lobby = new NativeLobby({
        publish: value => published.push(value),
        disconnect: async ({targetSession,saveCharacter}) => {
          assert.equal(targetSession, session);
          assert.equal(saveCharacter, false);
          assert.equal(portal.snapshot().boundConnection, null);
          await targetSession.disconnect();
        }
      });
      lobby.connection = 7;
      lobby.attach(session, 7);
      session.publish();
      const portal = new NativeDirectPortal({
        lobby, policy:{}, configFor:() => null, prepare:assert.fail, install:assert.fail,
        isCurrent:(s,c) => s === lobby.session && c === lobby.connection
      });
      portal.bind(session, 7);
      t.after(() => portal.dispose());
      const message = {kind:'area-ready',connection:7,generation:3,areaId:51};
      const pending = run(message, session, lobby, report, {record:assert.fail}, new WeakMap(),
        portal, m => m.connection === lobby.connection && !session.closed, false, true);
      assert.deepEqual(sent, [112,4,3]);
      assert.equal(session.areaReadySent, true);
      if (change === 'generation') session.areaGeneration++;
      if (change === 'area') session.world.areaId++;
      if (change === 'rejoin') {
        lobby.connection++;
        lobby.attach(new NetworkGameSession({peer:new EventEmitter(), resources:{}}), lobby.connection);
      }
      if (change === 'cancel') lobby.cancelling = true;
      if (change === 'closed') session.finish();
      const before = lobby.snapshot(), owner = lobby.session;
      rejectSend(Error('private transport detail'));
      await pending;
      assert.deepEqual(report.areas, []);
      if (change !== 'current') {
        assert.equal(disconnects, 0);
        assert.equal(lobby.session, owner);
        assert.deepEqual(lobby.snapshot(), before);
        assert.equal(report.areaReadyFailure, undefined);
        return;
      }
      assert.equal(disconnects, 1);
      assert.equal(session.closed, true);
      assert.equal(lobby.session, null);
      assert.deepEqual(published.slice(-2).map(m => [m.connection,m.state.phase]), [[8,'disconnecting'],[8,'menu']]);
      const {state} = published.at(-1);
      assert.equal(state.canJoin, true);
      assert.match(state.error, /could not confirm area entry.*reconnect/i);
      assert.doesNotMatch(JSON.stringify(published), /private transport detail/);
      assert.deepEqual(report.areaReadyFailure, {connection:7,id:51,generation:3});
    });
  }
});

test('first browser discovery keeps the entry failure until manual refresh', async () => {
  const {ServerBrowserService} = await import('../server-browser-service.mjs');
  const {ServerEndpointPolicy} = await import('../server-endpoint.mjs');
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {defaultBrowserFilters} = await import('../server-browser-filters.mjs');
  for (const offline of [false, true]) {
    let now = 10000, fetches = 0;
    const views = [], lobby = new NativeLobby({publish:assert.fail});
    lobby.error = 'Could not confirm area entry. Please reconnect.';
    const service = new ServerBrowserService({
      lobby, policy:new ServerEndpointPolicy({internet:true}), now:() => now,
      store:{load:async () => ({favorites:[],history:[],last:{},browserFilters:defaultBrowserFilters()}), settled:async () => {}},
      send:m => views.push(m), settings:async () => ({}),
      discover:async () => {
        if (++fetches === 1 && offline) throw Error('Discovery unavailable');
        return [{host:'127.0.0.1',port:5121,serverName:'Local'}];
      }
    });
    await service.command({connection:lobby.connection,operation:'open',listTab:'Internet'});
    assert.equal(fetches, 1);
    assert.deepEqual(views.map(v => v.busy), [true,false]);
    assert.ok(views.every(v => v.kind === 'browser-view' && v.status.startsWith(lobby.error)));
    assert.equal(views.at(-1).canJoin, true);
    assert.equal(views.at(-1).rows.length, offline ? 0 : 1);
    if (offline) assert.match(views.at(-1).status, /Discovery unavailable/);
    now += 2000;
    await service.command({connection:lobby.connection,operation:'refresh',viewId:views.at(-1).viewId});
    assert.equal(fetches, 2);
    assert.equal(views.at(-1).rows.length, 1);
    assert.doesNotMatch(views.at(-1).status, /reconnect/);
    await service.retire();
  }
});

test('browser retries and saved servers belong to the login that started them', async t => {
  const {ServerBrowserService} = await import('../server-browser-service.mjs');
  const {ServerEndpointPolicy} = await import('../server-endpoint.mjs');
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {defaultBrowserFilters} = await import('../server-browser-filters.mjs');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {EventEmitter} = require('node:events');
  for (const action of ['admitted', 'closed', 'leave', 'reopened', 'replaced', 'write-error', 'cancel-discovery', 'cancel-connect']) {
    await t.test(action, {timeout:3000}, async () => {
      const sent = [], events = [];
      let pause, release;
      const pending = new Promise(resolve => { pause = resolve; });
      const gate = new Promise(resolve => { release = resolve; });
      let writes = 0;
      const lobby = new NativeLobby({
        publish:() => {},
        listLocal:async () => {
          if (action === 'cancel-discovery') { pause(); await gate; }
          return [];
        },
        connect:async connection => {
          const peer = new EventEmitter();
          peer.disconnect = async () => {};
          const session = new NetworkGameSession({peer,resources:{},identity:{dispose(){}},build:{dispose(){}}});
          session.phase = 'character-selection';
          lobby.attach(session, connection);
          session.publish();
          if (action === 'cancel-connect') { pause(); await gate; }
        },
        disconnect:({targetSession}) => targetSession?.disconnect()
      });
      const browser = new ServerBrowserService({
        lobby, policy:new ServerEndpointPolicy(), settings:async () => ({hasSavedCdKey:true}),
        store:{
          load:async () => ({favorites:[],history:[],last:{},browserFilters:defaultBrowserFilters()}),
          remember:async () => {
            writes++;
            pause();
            await gate;
            if (action === 'write-error') throw Error('History unavailable');
          },
          settled:async () => {}
        },
        send:m => sent.push(m), onEvent:e => events.push(e.operation)
      });
      const open = () => browser.command({connection:lobby.connection,operation:'open',listTab:'History'});
      await open();
      const join = browser.command({connection:lobby.connection,viewId:browser.view.id,
        operation:'join',direct:true,values:{host:'127.0.0.1',port:5121,name:'Local',password:'',cdKey:''}});
      await pending;
      const owner = lobby.connection;
      if (action.startsWith('cancel-')) {
        const beforeCancel = sent.length;
        await lobby.cancelJoin({connection:owner});
        await join;
        assert.equal(sent.length, beforeCancel);
        assert.equal(browser.busy, false);
        await open();
        const view = sent.at(-1);
        assert.equal(view.tab, 'History');
        assert.equal(view.connection, lobby.connection);
        assert.equal(view.canJoin, true);
        release();
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(sent.at(-1), view);
        assert.equal(writes, 0);
        assert.deepEqual(events, []);
        await browser.retire();
        return;
      }
      if (action === 'closed') lobby.session.finish();
      if (['leave','reopened','replaced'].includes(action)) {
        await lobby.leave({connection:owner,saveCharacter:false});
        if (action === 'reopened') await open();
        if (action === 'replaced') await lobby.join({connection:lobby.connection});
      }
      const view = browser.view, before = sent.length;
      release();
      await join;
      if (action === 'admitted' || action === 'write-error') {
        assert.deepEqual(sent.slice(before), [{kind:'browser-closed',connection:owner}]);
        assert.deepEqual(events, action === 'admitted' ? ['join'] : ['history-save-failed','join']);
      } else {
        assert.deepEqual(sent.slice(before), []);
        assert.deepEqual(events, []);
        if (action === 'reopened') assert.equal(browser.view, view);
        if (lobby.snapshot().canJoin) {
          await open();
          assert.equal(sent.at(-1).tab, 'History');
          assert.equal(sent.at(-1).canJoin, true);
        }
      }
      assert.equal(browser.busy, false);
      await browser.retire();
      await lobby.session?.disconnect();
    });
  }
});

test('the current login owns every local character file and directory', async t => {
  const {NativeLobby} = await import('../native-lobby.mjs');
  const {EventEmitter} = require('node:events');
  const key = 'installed:unit.bic';
  for (const action of ['cancel', 'refresh', 'remote', 'late-rejection', 'failed-refresh', 'server-only']) {
    await t.test(action, {timeout:3000}, async () => {
      const paused = Promise.withResolvers(), resume = Promise.withResolvers(), finished = Promise.withResolvers();
      const reports = [], messages = [], reads = [];
      let delay = action === 'cancel';
      const lobby = new NativeLobby({
        publish:message => messages.push(message),
        async listLocal(scan) {
          const stale = delay;
          delay = false;
          const file = stale ? 'old' : 'current';
          scan.roots = [file, 'empty'];
          if (stale) {
            paused.resolve();
            await resume.promise;
            finished.resolve();
            if (action.endsWith('rejection') || action === 'failed-refresh') throw Error('Retired scan');
          }
          return [{key, file, source:'installed', nativeFile:{path:file,sha256:file}}];
        },
        onLocalDiscovery:(rows,roots) => reports.push([rows[0].file,...roots]),
        connect:async connection => {
          const session = Object.assign(new EventEmitter(), {
            closed:false, localVaultAllowed:action !== 'server-only', phase:'character-selection',
            previewLocalCharacter:async () => ({}), selectCharacter:async () => {}
          });
          lobby.attach(session,connection);
          lobby.phase = session.phase;
        },
        disconnect:async ({targetSession}) => { if (targetSession) targetSession.closed = true; },
        readLocal:async (id,ticket) => {
          const row = catalog.get(id);
          assert.equal(row.nativeFile, ticket);
          reads.push(row.file);
          return Buffer.from([42]);
        }
      });
      const catalog = lobby.locals;
      const join = () => lobby.join({connection:lobby.connection});
      const close = () => {
        lobby.session.closed = true;
        lobby.session.emit('state',{closed:true,phase:'closed'});
      };
      if (action === 'cancel') {
        const joining = join();
        await paused.promise;
        await lobby.cancelJoin({connection:lobby.connection});
        await joining;
        await join();
        resume.resolve();
        await finished.promise;
        await new Promise(resolve => setImmediate(resolve));
      } else {
        await join();
        if (action === 'remote') {
          close();
          assert.equal(catalog.size,0);
          await join();
        } else if (action !== 'server-only') {
          delay = true;
          const refreshing = lobby.refreshLocal({key,connection:lobby.connection,requestId:1,sha256:'current'});
          await paused.promise;
          if (action === 'late-rejection') close();
          if (action === 'refresh') {
            await lobby.leave({connection:lobby.connection,saveCharacter:false});
            await join();
          }
          resume.resolve();
          await refreshing;
        }
      }
      for (const {state,localCharacterRoots} of messages) {
        if (!['connecting','closed','disconnecting','menu'].includes(state.phase) && action !== 'server-only') continue;
        assert.deepEqual(state.choices,[]);
        assert.deepEqual(localCharacterRoots,[]);
        assert.equal(state.localAllowed,false);
      }
      assert.deepEqual(reports,Array(['refresh','remote'].includes(action) ? 2 : 1).fill(['current','current','empty']));
      if (action === 'late-rejection') {
        assert.equal(lobby.error,'');
        assert.equal(lobby.snapshot().localRefreshAck,null);
        assert.equal(lobby.snapshot().canJoin,true);
        assert.equal(catalog.size,0);
        return;
      }
      const input = {connection:lobby.connection,key};
      if (action === 'server-only') {
        await assert.rejects(lobby.choose(input),/allowed list/);
        assert.deepEqual(reads,[]);
      } else {
        if (action === 'failed-refresh') assert.equal(lobby.snapshot().localRefreshAck.accepted,false);
        assert.deepEqual(messages.at(-1).localCharacterRoots,['current','empty']);
        await lobby.choose(input);
        await lobby.play(input);
        assert.deepEqual(reads,['current','current']);
      }
    });
  }
});

function trip() {
  const host = {entryPlayerArrivals:[], areas:[], alloyTriggerSends:[{sent:true}]};
  const native = {entry_player_arrivals:[], alloy_live_check:{visits:[]}};
  function visit(connection, generation, areaId, serial) {
    const id = 0xffffffff;
    host.entryPlayerArrivals.push({connection, generation, areaId, controlledId:id,
      controlledBridgeId:id, controlledBridgeSerial:serial, areaReadyPeerAcceptedUsec:1});
    host.areas.push({connection, generation, id:areaId});
    native.entry_player_arrivals.push({connection, generation, area_id:areaId, controlled_chunk_id:id,
      controlled_chunk_serial:serial, controlled_canonical_id:id, controlled_canonical_serial:serial});
    return {connection, generation, area_id:areaId, controlled:{id}, entryPresented:true};
  }
  const first = visit(1, 1, 51, 6);
  first.travel = visit(1, 2, 78, 14);
  native.alloy_live_check.visits.push(first, visit(3, 1, 51, 40));
  return {host, native};
}

for (const [type, name] of [[5, 'creature'], [9, 'placeable']]) {
test('a queued ' + name + ' Examine belongs to the clicked disclosure, even when its ID is reused', async t => {
  const {EventEmitter} = require('node:events');
  const {NativeCommandPump} = await import('../native-command-pump.mjs');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const fs = require('node:fs');
  const source = fs.readFileSync(require.resolve('../native-session-host.cjs'),'utf8');
  const start = source.indexOf("else if(message.kind==='examine'){");
  const stop = source.indexOf("else if(message.kind==='chat'){",start);
  assert.ok(start > 0 && stop > start);
  const command = require('node:vm').compileFunction(
    'return (async()=>{if(false){} ' + source.slice(start,stop) + '})();',
    ['message','session','scope','alloyRenderer','traceHudTravel','report']);
  const packets = [], errors = [], report = {};
  const peer = new EventEmitter();
  peer.sendGameMessage = async bytes => packets.push([...bytes]);
  peer.disconnect = async () => {};
  const session = new NetworkGameSession({peer,resources:{},identity:{dispose(){}},build:{dispose(){}}});
  t.after(() => session.disconnect());
  const {world} = session, areaId = 51, actorId = 0xffffffff, targetId = 0x80000081;
  session.phase = 'playing';
  session.areaReadySent = true;
  session.areaGeneration = 1;
  world.areaId = areaId;
  world.localObjectId = actorId;
  world.cxInventory = true;
  const admit = id => {
    const object = {objectType:id === targetId ? type : 5, areaId, id};
    world.registry.addObjectAtPos(id,object);
    return world.entityDisclosures.token(object);
  };
  const actorLifetime = admit(actorId), targetLifetime = admit(targetId);
  const click = {kind:'examine',connection:1,actorId,targetId,actorLifetime,targetLifetime,areaId,generation:1};
  const scope = {areaId,areaGeneration:1};
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  const pump = new NativeCommandPump(message => message.kind === 'hold' ? gate :
    command(message,session,scope,true,true,report), error => errors.push(error.message));
  await pump.push(click);
  assert.equal(packets.length,1);
  assert.deepEqual(errors,[]);
  pump.push({kind:'hold'});
  const delayed = pump.push({...click});
  // A delete and later add may reuse even the same retained proxy.
  world.entityDisclosures.observeAccepted([{action:'delete',id:targetId}],world.registry);
  const replacement = world.entityDisclosures.token(world.registry.get(targetId));
  assert.notEqual(replacement,targetLifetime);
  release();
  await delayed;
  assert.equal(packets.length,1,'the replacement must not inherit a queued Examine');
  assert.equal(errors.length,1);
  await pump.push({...click,targetLifetime:replacement});
  assert.equal(packets.length,2);
  assert.deepEqual(packets[0],packets[1]);
  for (const change of [{actorLifetime:actorLifetime+1},{targetLifetime:0},{sourceCell:{}},{merchantAdmission:1}])
    await pump.push({...click,targetLifetime:replacement,...change});
  assert.equal(packets.length,2);
  const label = type === 9 ? 'Placeable' : 'Creature';
  assert.deepEqual(errors,Array(5).fill(label + ' examination selection changed'));
  const receipts = report['alloy' + label + 'ExamineRequests'];
  assert.deepEqual(receipts.map(row => row.lifetime),[targetLifetime,replacement]);
  if (type === 9) {
    assert.equal(report.alloyCreatureExamineRequests,undefined);
    assert.deepEqual(receipts.map(row => row.actorLifetime),[actorLifetime,actorLifetime]);
  }
  await pump.push({kind:'examine',connection:1,actorId,targetId,areaId,generation:1});
  assert.equal(errors.at(-1),label + ' examination selection missing');
  assert.equal(packets.length,2);
});
}

test('the moving creature selected by the pointer must own the menu, reply and CX Examine view', () => {
  const {host,native} = trip();
  const [first] = native.alloy_live_check.visits;
  const target = 0x80000080, actorId = first.controlled.id;
  first.actor_pick = {id:target};
  first.creatureCheck = {picked:target, selected:target, hud:target, menu:target, requested:target, reply:target,
    lifetime:21, examineView:{native:{owner:actorId, target}, closed:true, stale:true}};
  const reply = {connection:1, generation:1, areaId:51, actorId, target, lifetime:21};
  assert.equal(checkCreatureExamine(host,first),false);
  host.alloyCreatureExamineRequests = [{...reply}];
  assert.equal(checkCreatureExamine(host,first),false);
  host.alloyCreatureExamines = [reply];
  assert.equal(checkCreatureExamine(host,first),true);
  for (const source of ['alloyCreatureExamines','alloyCreatureExamineRequests']) {
    for (const key of Object.keys(reply))
      assert.equal(checkCreatureExamine({...host,[source]:[{...reply,[key]:reply[key]-1}]},first),false,key);
  }
  for (const key of ['picked','selected','hud','menu','requested','reply','lifetime']) {
    const copy = structuredClone(first);
    copy.creatureCheck[key]++;
    assert.equal(checkCreatureExamine(host,copy),false,key);
  }
  for (const key of ['target','owner','closed','stale']) {
    const copy = structuredClone(first);
    const view = copy.creatureCheck.examineView;
    if (key in view.native) view.native[key]++;
    else view[key] = false;
    assert.equal(checkCreatureExamine(host,copy),false,key);
  }
});

test('placeable Examine matches the CX selection, the player, the send, the reply and the retired view', () => {
  const {host,native} = trip();
  const [first] = native.alloy_live_check.visits;
  const target = 0x80000024, actorId = first.controlled.id;
  const receipt = {connection:1, generation:1, areaId:51, actorId, actorLifetime:4, target, lifetime:20};
  first.highlights = {picked:target};
  first.actionMenus = {placeable:{kind:'Placeable', target, actorLifetime:4, lifetime:20}};
  first.interaction = {resident:true, picked:target, examined:target};
  first.examineView = {native:{owner:actorId, target}, closed:true, stale:true};
  host.alloyPlaceableExamineRequests = [receipt];
  assert.equal(checkPlaceableExamine(host,first),false);
  host.alloyPlaceableExamines = [{...receipt}];
  assert.equal(checkPlaceableExamine(host,first),true);
  assert.equal(checkPlaceableExamine({...host,rejectedExamine:{}},first),false);
  for (const source of ['alloyPlaceableExamines','alloyPlaceableExamineRequests']) {
    for (const rows of [[], [receipt,receipt], undefined])
      assert.equal(checkPlaceableExamine({...host,[source]:rows},first),false);
    for (const key of Object.keys(receipt))
      assert.equal(checkPlaceableExamine({...host,[source]:[{...receipt,[key]:receipt[key]-1}]},first),false,key);
  }
  for (const change of [{target:actorId}, {actorLifetime:1}, {lifetime:2}, {kind:'Creature'}]) {
    const copy = structuredClone(first);
    Object.assign(copy.actionMenus.placeable,change);
    assert.equal(checkPlaceableExamine(host,copy),false);
  }
  for (const key of ['target','owner','closed','stale']) {
    const copy = structuredClone(first);
    const view = copy.examineView;
    if (key in view.native) view.native[key]++;
    else view[key] = false;
    assert.equal(checkPlaceableExamine(host,copy),false,key);
  }
});

test('the private HUD requires both CX backpack hits and the right Examine reply on every visit', () => {
  const {host, native} = trip();
  const [first, rejoin] = native.alloy_live_check.visits;
  host.alloyInventoryExamines = [];
  for (const visit of [first, first.travel, rejoin]) {
    const actorId = visit.controlled.id, item = 0x80000107;
    visit.partyInput = {identity:[actorId, 1, 2]};
    visit.hudTooltips = {item:{success:true, firstPage:0, secondPage:1, dragCancelled:true, departure:7, returned:8,
      hits:{Cell:{item, admission:4}}, menuHit:{item}, menu:{item}, child:{item}, menuCleared:2,
      menuCells:[8, 9].map(addSerial => ({presented:true, owned:true, channel:'R', admission:4, addSerial})),
      examined:item, examineAdmission:4, examineActorLifetime:2}};
    host.alloyInventoryExamines.push({connection:visit.connection, generation:visit.generation,
      areaId:visit.area_id, actorId, actorLifetime:2, item, admission:4});
  }
  assert.deepEqual(checkBackpackVisits(host, native), {complete:true});
  for (const edit of [r=>r.menuCells[1].admission++, r=>r.menuCells[0].presented=false,
      r=>r.menuCells.pop(), r=>r.child.item++, r=>r.examined++, r=>r.returned=r.departure,
      r=>r.examineActorLifetime++, r=>r.examineAdmission++, r=>delete r.secondPage]) {
    const copy = structuredClone(native);
    edit(copy.alloy_live_check.visits[0].travel.hudTooltips.item);
    assert.equal(checkBackpackVisits(host, copy).stage, 'travel');
  }
  host.alloyInventoryExamines.pop();
  assert.equal(checkBackpackVisits(host, native).stage, 'rejoin');
});

test('a new connection may reuse area, player and generation IDs, never the old receipts', () => {
  const {host, native} = trip();
  assert.deepEqual(checkAreaVisits(host, native), {complete:true});
  host.areas[2].connection = 1;
  assert.equal(checkAreaVisits(host, native).complete, false);
  host.areas[2].connection = 3;
  native.entry_player_arrivals[2].controlled_canonical_serial = 6;
  assert.equal(checkAreaVisits(host, native).stage, 'rejoin');
});

test('reject stale or ambiguous evidence even when the three CX visits all rendered', () => {
  for (const change of [
    (h, n) => { n.entry_player_arrivals[1].controlled_chunk_id = 17; },
    h => { h.entryPlayerArrivals[1].controlledBridgeId = 18; },
    h => { h.entryPlayerArrivals[1].areaId = 51; },
    h => { delete h.entryPlayerArrivals[1].areaReadyPeerAcceptedUsec; },
    h => h.entryPlayerArrivals.reverse(),
    h => h.entryPlayerArrivals.push({...h.entryPlayerArrivals[1]}),
    h => h.areas.push({...h.areas[1]}),
    h => { h.entryPlayerArrivals[1] = null; },
    (_h, n) => { n.alloy_live_check.visits = {}; },
    (h, n) => n.entry_player_arrivals.push({...n.entry_player_arrivals[1]}),
    (h, n) => { n.alloy_live_check.visits[0].travel.entryPresented = false; }
  ]) {
    const {host, native} = trip();
    change(host, native);
    assert.equal(checkAreaVisits(host, native).complete, false);
  }
});

test('a sent exit, an area disclosure and a displayed destination are distinct', () => {
  const {host, native} = trip();
  delete native.alloy_live_check.visits[0].travel;
  const destination = host.entryPlayerArrivals.splice(1, 1)[0];
  assert.match(checkAreaVisits(host, native).reason, /No server area disclosure/);
  host.entryPlayerArrivals.splice(1, 0, destination);
  assert.match(checkAreaVisits(host, native).reason, /No Alloy visit/);
});

test('the exit report follows the real decoded player path through a stop and retirement', async () => {
  const {NativeServerMessage} = await import('../../../src/native_message.js');
  const {decodeServerGameMessage} = await import('../../../src/network_game_messages.js');
  const packet = new NativeServerMessage(1);
  packet.create(64, 0xffffffff, 1);
  packet.setPrefix(Uint8Array.of(80, 5, 1));
  function update(sequence, moving) {
    packet.writeByte('U'.charCodeAt(0));
    packet.writeByte(5);
    packet.writeObjectIdServer(21);
    packet.writeDword(5); // position and animation with path
    packet.writeFloat(45, 100, 16);
    packet.writeFloat(35, 100, 16);
    packet.writeUnsigned(15420n, 18);
    packet.writeFloat(1);
    packet.writeWord(moving ? 4 : 0);
    packet.writeByte(sequence);
    packet.writeWord(moving ? 1 : 0);
    if (moving) {
      packet.writeBool(0);
      packet.writeFloat(49, 100, 16);
      packet.writeFloat(19, 100, 16);
    }
  }
  update(7, true);
  update(8, true);
  update(8, false);
  const decoded = decodeServerGameMessage(packet.getWriteMessage().data,
    {clientBuild:{number:8193,revision:37,postfix:17}});
  assert.equal(decoded.complete, true);
  const [prior, walk, stop] = decoded.records;
  const actor = walk.id, start = [45, 38, 0];
  const world = {localObjectId:actor, areaId:51, registry:new Map([[actor, {replicated:{position:start}}]])};
  const report = {};
  const exit = beginExit(report, world, {connection:2, generation:3, areaId:51, targetId:30, sequence:8,
    position:[49, 19, 0], clientPath:true});
  start[1] = 35;
  const a = exit.approach;
  assert.equal(a.start[1], 38);
  assert.equal(a.clientPath, true);
  observeExit(exit, world, 1, 3, [walk]);
  observeExit(exit, world, 2, 4, [walk]);
  observeExit(exit, {...world, areaId:78}, 2, 3, [walk]);
  observeExit(exit, world, 2, 3, [{...walk, id:22}]);
  assert.equal(a.lastPath, undefined);
  observeExit(exit, world, 2, 3, [prior]);
  assert.equal(a.firstMatchingPath, undefined);
  observeExit(exit, world, 2, 3, [walk, stop]);
  assert.deepEqual(a.firstMatchingPath, {sequence:8, animation:4, count:1, end:[49, 19]});
  assert.deepEqual(a.lastPath, {sequence:8, animation:0, count:0, end:null});
  assert.deepEqual(a.lastPosition.slice(0, 2), [45, 35]);
  assert.equal(exit.sent, false);
  observeExit(exit, world, 2, 3, [{action:'delete', id:actor}, walk]);
  observeExit(exit, world, 2, 3, [walk]);
  assert.equal(a.retired, true);
  assert.equal(a.lastPath.count, 0);
  const ordinary = beginExit({}, null, {connection:2, areaId:51, generation:3, sequence:8});
  observeExit(ordinary, world, 2, 3, [walk]);
  assert.equal(ordinary.approach, undefined);
});
