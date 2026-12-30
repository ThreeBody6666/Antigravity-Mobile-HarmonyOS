'use strict';

const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const fs = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const path = require('node:path');
const { PassThrough } = require('node:stream');
const { test } = require('node:test');
const { createBridge } = require('../feature/hish_main/src/main/resources/rawfile/agent/acp-bridge.js');

function rpc(fields) { return { jsonrpc: '2.0', ...fields }; }
function line(packet) { return Buffer.from(JSON.stringify(packet) + '\n'); }
function again() { return Object.assign(new Error('no data'), { code: 'EAGAIN' }); }
function guestFixture() {
  const input = [];
  const output = [];
  const firstFrames = [];
  const children = [];
  let holdWrites = false;
  const port = {
    read() { if (input.length === 0) throw again(); return input.shift(); },
    write(buf) {
      if (holdWrites) throw again();
      const slice = Buffer.from(buf.subarray(0, 5));
      output.push(slice);
      return slice.length;
    },
    close() { this.isClosed = true; }
  };
  const bridge = createBridge(port, () => {
    const child = new EventEmitter();
    child.stdin = new PassThrough();
    child.stdout = new PassThrough();
    child.exitCode = null;
    child.signalCode = null;
    child.kill = (signal) => { child.signalCode = signal; child.emit('exit', null, signal); };
    child.stdin.on('data', (data) => firstFrames.push(Buffer.from(data)));
    children.push(child);
    return child;
  });
  return { input, output, children, firstFrames, port, bridge, pauseOutput: b => { holdWrites = b; } };
}

function drain(f) {
  for (let i = 0; i < 100 && f.bridge.tick(); i++) {}
  return Buffer.concat(f.output).toString('utf8').split('\n').filter(Boolean).map(str => JSON.parse(str));
}

test('guest: launch once after fragmented initialize, preserve short writes, close and reopen', () => {
  const f = guestFixture();
  try {
    const hello = line(rpc({ id: 1, method: 'initialize', params: { protocolVersion: 1 } }));
    f.input.push(hello.subarray(0, 15));
    f.bridge.tick();
    assert.equal(f.children.length, 0);
    f.input.push(hello.subarray(15));
    f.bridge.tick();
    assert.equal(f.children.length, 1);
    assert.deepEqual(Buffer.concat(f.firstFrames), hello);
    f.pauseOutput(true);
    f.children[0].stdout.write(line(rpc({ id: 1, result: { protocolVersion: 1, text: '鸿蒙🙂' } })));
    f.bridge.tick();
    assert.equal(f.output.length, 0);
    f.pauseOutput(false);
    assert.equal(drain(f)[0].result.text, '鸿蒙🙂');
    f.input.push(Buffer.alloc(0));
    f.bridge.tick();
    assert.equal(f.children[0].signalCode, 'SIGTERM');
    f.input.push(hello);
    f.bridge.tick();
    assert.equal(f.children.length, 2);
  } finally { f.bridge.close(); }
  assert.equal(f.port.isClosed, true);
});

test('guest: non-initialize frames never start an agent', () => {
  const f = guestFixture();
  try {
    f.input.push(line(rpc({ id: 1, method: 'session/prompt' })));
    assert.equal(drain(f)[0].method, 'bridge/error');
    assert.equal(f.children.length, 0);
  } finally { f.bridge.close(); }
});

class FakeSocket extends EventEmitter {
  sent = [];
  isClosed = false;
  authRequired = false;
  sequenceOfSessions = 0;
  failNextNewSession = false;
  protocolVersion = 1;

  async connect(opts) {
    assert.equal(opts.address.address, '/private/test/agy.sock');
  }

  async close() { this.isClosed = true; this.emit('close'); }
  off(event, cb) { return cb ? super.off(event, cb) : this.removeAllListeners(event); }

  receive(data) {
    this.emit('message', { message: data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) });
  }

  push(packet) { this.receive(line(packet)); }

  async send(options) {
    const packet = JSON.parse(options.data);
    this.sent.push(packet);
    if (packet.method === 'initialize') {
      this.push(rpc({ id: packet.id, result: { protocolVersion: this.protocolVersion, authMethods: [{ id: 'browser', name: 'Browser' }] } }));
    } else if (packet.method === 'session/new') {
      assert.equal(packet.params.cwd, '/mnt/share');
      if (this.authRequired) this.push(rpc({ id: packet.id, error: { code: -32000, message: 'Authentication required' } }));
      else if (this.failNextNewSession) { this.failNextNewSession = false; this.push(rpc({id:packet.id,error:{code:-32002,message:'New session failed'}})); }
      else { this.sequenceOfSessions++; this.push(rpc({id:packet.id,result:{sessionId:this.sequenceOfSessions===1?'test-session':'session-'+this.sequenceOfSessions}})); }
    } else if (packet.method === 'authenticate') {
      this.authRequired = false;
      this.push(rpc({ id: packet.id, result: {} }));
    }
  }
}

async function mockClient() {
  const source = fs.readFileSync(path.join(__dirname, '../feature/hish_main/src/main/ets/lib/LocalAcpClient.ets'), 'utf8');
  const stub = Symbol();
  const name = '__hishAcpTest' + Math.random().toString(36).slice(2);
  const transport = new FakeSocket();
  const util = { TextDecoder: { create: (_, opts) => ({ decodeToString: bytes => new TextDecoder('utf-8', opts).decode(bytes) }) } };
  globalThis[name] = { socket: { constructLocalSocketInstance: () => transport }, util, stub };
  try {
    const js = stripTypeScriptTypes(source.replace(/^import .* from '@kit\.[^']+';\r?\n/gm, ''), { mode: 'strip' });
    const shim = 'const { socket, util } = globalThis[' + JSON.stringify(name) + '];\n';
    const { LocalAcpClient } = await import('data:text/javascript;base64,' + Buffer.from(shim + js).toString('base64'));
    return { client: new LocalAcpClient(), transport };
  } finally { delete globalThis[name]; }
}

function permission(id, sessionId = 'test-session') {
  return rpc({ id, method: 'session/request_permission', params: {
    sessionId,
    toolCall: { title: 'Review the fixture', toolCallId: 'tool-1' },
    options: [
      { optionId: 'once', name: 'Allow once', kind: 'allow_once' },
      { optionId: 'never', name: 'Reject once', kind: 'reject_once' },
      { optionId: 'always', name: 'Persistent approval', kind: 'allow_always' }
    ]
  } });
}

test('ArkTS client: existing sign-in, split UTF-8, stale session and one-time permission', async () => {
  const { client, transport } = await mockClient();
  try {
    assert.deepEqual(await client.connect('/private/test/agy.sock', 'test'), []);
    const chunks = [];
    const approvals = [];
    client.onText = value => chunks.push(value);
    client.onPermission = value => { if (value) approvals.push(value); };
    const turn = client.sendPrompt('test');
    const requestId = transport.sent.at(-1).id;
    const update = (sessionId, text) => rpc({ method: 'session/update', params: {
      sessionId, update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text } }
    } });
    const frame = line(update('test-session', '中文🙂'));
    const split = frame.indexOf(Buffer.from('中')) + 1;
    transport.receive(frame.subarray(0, split));
    transport.receive(Buffer.concat([frame.subarray(split), line(update('another-session', 'stale'))]));
    assert.deepEqual(chunks, ['中文🙂']);
    transport.push(permission('p1'));
    transport.push(permission('p2'));
    assert.deepEqual(approvals[0].options.map(o => o.id), ['once', 'never']);
    await assert.rejects(client.respondToPermission('p1', 'always'), /一次性/);
    await client.respondToPermission('p1', 'once');
    assert.deepEqual(transport.sent.at(-1).result, { outcome: { outcome: 'selected', optionId: 'once' } });
    assert.equal(approvals[1].requestId, 'p2');
    await client.cancelTurn();
    assert.equal(transport.sent.at(-2).method, 'session/cancel');
    assert.deepEqual(transport.sent.at(-1).result, { outcome: { outcome: 'cancelled' } });
    transport.push(rpc({ id: requestId, result: { stopReason: 'cancelled' } }));
    assert.equal(await turn, 'cancelled');
  } finally { await client.disconnect(); }
});

test('ArkTS client: authentication is offered only when required; disconnect rejects the active prompt', async () => {
  const { client, transport } = await mockClient();
  transport.authRequired = true;
  try {
    const methods = await client.connect('/private/test/agy.sock', 'test');
    assert.deepEqual(methods.map(x => x.id), ['browser']);
    await client.authenticate('browser');
    const pending = assert.rejects(client.sendPrompt('pending'), /断开/);
    transport.emit('close');
    await pending;
    await assert.rejects(client.sendPrompt('after close'), /建立会话/);
  } finally { await client.disconnect(); }
});

test('ArkTS client: unsupported version and oversized frames close the channel', async () => {
  const first = await mockClient();
  first.transport.protocolVersion = 2;
  await assert.rejects(first.client.connect('/private/test/agy.sock', 'test'), /ACP v1/);
  assert.equal(first.transport.isClosed, true);
  const second = await mockClient();
  try {
    await second.client.connect('/private/test/agy.sock', 'test');
    const pending = assert.rejects(second.client.sendPrompt('oversize'), /过大/);
    second.transport.receive(Buffer.alloc(1024 * 1024 + 1, 65));
    await pending;
    assert.equal(second.transport.isClosed, true);
  } finally { await second.client.disconnect(); }
});


test('ArkTS client: new conversation reuses authentication; failed creation keeps prior session', async()=>{
 const {client,transport}=await mockClient();
 try {
   await client.connect('/private/test/agy.sock','test');
   const prompt=client.sendPrompt('first');
   const first=transport.sent.at(-1);
   await assert.rejects(client.startNewSession(),/正在处理|仍在处理/);
   transport.push(rpc({id:first.id,result:{stopReason:'end_turn'}})); await prompt;
   transport.failNextNewSession=true; await assert.rejects(client.startNewSession(),/New session failed/);
   const still=client.sendPrompt('same conversation');const old=transport.sent.at(-1);
   assert.equal(old.params.sessionId,'test-session');transport.push(rpc({id:old.id,result:{stopReason:'end_turn'}}));await still;
   await client.startNewSession();const after=client.sendPrompt('separate conversation');const next=transport.sent.at(-1);
   assert.equal(next.params.sessionId,'session-2');transport.push(rpc({id:next.id,result:{stopReason:'end_turn'}}));await after;
   assert.equal(transport.sent.filter(p=>p.method==='initialize').length,1);
   assert.equal(transport.sent.filter(p=>p.method==='authenticate').length,0);
 } finally {await client.disconnect();}
});
