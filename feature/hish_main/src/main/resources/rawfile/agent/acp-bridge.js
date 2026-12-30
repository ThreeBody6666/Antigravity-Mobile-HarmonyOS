'use strict';

const fs = require('node:fs');
const { spawn } = require('node:child_process');

const PORT_PATH = '/dev/virtio-ports/org.antigravity.acp.0';
const WORKSPACE = '/mnt/share';
const LIMIT = 1024 * 1024;
const EMPTY = Buffer.alloc(0);

function openPort() {
  const fd = fs.openSync(PORT_PATH, fs.constants.O_RDWR | fs.constants.O_NONBLOCK);
  const block = Buffer.alloc(16384);
  return {
    read() {
      const size = fs.readSync(fd, block, 0, block.length, null);
      return size === 0 ? EMPTY : Buffer.from(block.subarray(0, size));
    },
    write(chunk) { return fs.writeSync(fd, chunk, 0, chunk.length, null); },
    close() { fs.closeSync(fd); }
  };
}

function terminate(child) {
  if (!child) return;
  child.stdin.destroy();
  if (child.exitCode !== null || child.signalCode !== null) return;
  child.kill('SIGTERM');
  const timer = setTimeout(() => {
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
  }, 1500);
  timer.unref();
  child.once('exit', () => clearTimeout(timer));
}

function isRetryable(error) {
  return ['EAGAIN', 'EWOULDBLOCK', 'EINTR'].includes(error.code);
}

function createBridge(port, makeAgent) {
  let agent = null;
  let status = 'waiting';
  let first = EMPTY;
  let queue = [];
  let queuedBytes = 0;
  let closed = false;

  function clear() {
    const old = agent;
    agent = null;
    status = 'waiting';
    first = EMPTY;
    queue = [];
    queuedBytes = 0;
    terminate(old);
  }

  function emitError(message, discard = false) {
    const old = agent;
    agent = null;
    status = 'done';
    if (discard) {
      queue = [];
      queuedBytes = 0;
    }
    const frame = Buffer.from('\n' + JSON.stringify({jsonrpc: '2.0', method: 'bridge/error', params: {message}}) + '\n');
    queue.push(frame);
    queuedBytes += frame.length;
    terminate(old);
  }

  function forward(chunk) {
    if (!agent || status !== 'connected') return;
    if (agent.stdin.destroyed || agent.stdin.writableLength + chunk.length > LIMIT) {
      emitError('Guest agent input queue is unavailable.', true);
      return;
    }
    agent.stdin.write(chunk);
  }

  function accept(chunk) {
    if (status === 'connected') return forward(chunk);
    if (status !== 'waiting') return;
    if (first.length + chunk.length > LIMIT) return emitError('Initialize frame is too large.', true);
    first = Buffer.concat([first, chunk]);
    const newline = first.indexOf(10);
    if (newline < 0) return;
    let greeting;
    try { greeting = JSON.parse(first.subarray(0, newline).toString('utf8')); }
    catch { return emitError('Invalid ACP initialize frame.', true); }
    if (!greeting || greeting.jsonrpc !== '2.0' || greeting.method !== 'initialize' ||
        (typeof greeting.id !== 'number' && typeof greeting.id !== 'string')) {
      return emitError('Expected an ACP initialize request.', true);
    }
    let child;
    try { child = makeAgent(); }
    catch { return emitError('Failed to start the guest CLI. Check agy --version in the terminal.'); }
    agent = child;
    status = 'connected';
    child.stdin.on('error', () => { if (agent === child) emitError('Guest agent input closed.'); });
    child.stdout.on('error', () => { if (agent === child) emitError('Guest agent output closed.'); });
    child.stdout.on('data', (data) => {
      if (agent !== child) return;
      if (queuedBytes + data.length > LIMIT) {
        emitError('Guest agent output queue is full.', true);
        return;
      }
      queue.push(data);
      queuedBytes += data.length;
    });
    child.on('error', () => {
      if (agent === child) emitError('Failed to start the guest CLI. Check agy --version in the terminal.');
    });
    child.on('close', (code) => {
      if (agent === child) emitError(code === 0 ? 'Guest agent exited.' : 'Guest agent ended. Check its sign-in and installation.');
    });
    const initial = first;
    first = EMPTY;
    forward(initial);
  }

  function tick() {
    if (closed) return false;
    let activity = false;
    try {
      const chunk = port.read();
      if (chunk.length === 0) clear();
      else { accept(chunk); activity = true; }
    } catch (error) {
      if (!isRetryable(error)) throw error;
    }
    for (let writes = 0; writes < 4 && queue.length > 0; writes += 1) {
      const frame = queue[0];
      try {
        const written = port.write(frame);
        if (written <= 0) break;
        queuedBytes -= written;
        if (written === frame.length) queue.shift();
        else queue[0] = frame.subarray(written);
        activity = true;
      } catch (error) {
        if (error.code === 'EPIPE' || error.code === 'ENOTCONN') clear();
        else if (!isRetryable(error)) throw error;
        break;
      }
    }
    return activity;
  }

  return {
    tick,
    close() {
      if (closed) return;
      closed = true;
      clear();
      port.close();
    }
  };
}

function main() {
  if (!fs.statSync(WORKSPACE).isDirectory()) throw new Error('Guest workspace is missing.');
  const bridge = createBridge(openPort(), () => spawn('agy', ['acp'], {
    cwd: WORKSPACE,
    stdio: ['pipe', 'pipe', 'ignore'],
    shell: false
  }));
  let timer;
  function stop() { clearTimeout(timer); bridge.close(); }
  function pump() {
    try { timer = setTimeout(pump, bridge.tick() ? 10 : 80); }
    catch (error) {
      stop();
      process.stderr.write('[local-acp] serial transport ended: ' + (error.code || 'I/O error') + '\n');
      process.exitCode = 1;
    }
  }
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
  process.stdout.write('[local-acp] ready for a private VM connection\n');
  pump();
}

if (require.main === module) {
  try { main(); }
  catch (error) {
    process.stderr.write('[local-acp] setup failed: ' + (error.code || error.message) + '\n');
    process.exitCode = 1;
  }
}
module.exports = { createBridge };
