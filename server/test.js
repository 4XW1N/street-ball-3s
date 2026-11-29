/**
 * test.js — automated tests for matchmaker.js
 *
 * Run with:  node --test test.js
 *
 * Every test boots a real server on an ephemeral port (127.0.0.1:0) and
 * drives it with fake clients. The public `WebSocket` global (Node >= 22)
 * is used for the JSON protocol; a hand-rolled raw socket at the bottom
 * exercises the RFC 6455 codec itself (masking, fragmentation, ping/pong).
 */

import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import net from 'node:net';
import { once } from 'node:events';
import { test } from 'node:test';
import { createMatchmaker } from './matchmaker.js';

/** Default wait for any expected server message. */
const MESSAGE_TIMEOUT = 4000;
const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Boot a matchmaker on 127.0.0.1:0 and return it with its ws:// URL. */
async function startServer(options = {}) {
  const app = createMatchmaker({ host: '127.0.0.1', port: 0, ...options });
  const address = await app.listen();
  return { app, port: address.port, url: `ws://127.0.0.1:${address.port}` };
}

/**
 * A scripted client: records every message, lets tests await the next
 * message of a given type (optionally filtered), and awaits close events.
 */
class TestClient {
  constructor(url) {
    this.inbox = []; // every parsed message, in arrival order
    this.consumed = new Set(); // indexes already handed to a test
    this.waiters = [];
    this.closeInfo = null;
    this.closeWaiters = [];
    this.sid = null;
    this.ws = new WebSocket(url);
    this.ws.addEventListener('message', (event) => this.onMessage(event.data));
    this.ws.addEventListener('close', (event) => {
      this.closeInfo = { code: event.code, reason: event.reason };
      for (const waiter of this.closeWaiters.splice(0)) waiter.resolve(this.closeInfo);
    });
    this.ws.addEventListener('error', () => { /* surfaced through 'close' */ });
  }

  onMessage(data) {
    let message;
    try {
      message = JSON.parse(data);
    } catch {
      message = { type: 'unparsable', raw: String(data) };
    }
    const index = this.inbox.push(message) - 1;
    for (let i = 0; i < this.waiters.length; i++) {
      const waiter = this.waiters[i];
      if (waiter.type === message.type && waiter.predicate(message)) {
        this.waiters.splice(i, 1);
        clearTimeout(waiter.timer);
        this.consumed.add(index);
        waiter.resolve(message);
        break;
      }
    }
  }

  open() {
    return new Promise((resolve, reject) => {
      this.ws.addEventListener('open', resolve, { once: true });
      this.ws.addEventListener('error', () => reject(new Error(`websocket error for ${this.ws.url}`)), { once: true });
    });
  }

  send(message) {
    this.ws.send(typeof message === 'string' ? message : JSON.stringify(message));
  }

  /** Resolve with the first unconsumed message of `type` matching `predicate`. */
  next(type, predicate = () => true, timeout = MESSAGE_TIMEOUT) {
    const index = this.inbox.findIndex((m, i) => !this.consumed.has(i) && m.type === type && predicate(m));
    if (index !== -1) {
      this.consumed.add(index);
      return Promise.resolve(this.inbox[index]);
    }
    return new Promise((resolve, reject) => {
      const waiter = { type, predicate, resolve, timer: null };
      waiter.timer = setTimeout(() => {
        const at = this.waiters.indexOf(waiter);
        if (at !== -1) this.waiters.splice(at, 1);
        reject(new Error(`timeout waiting for "${type}"; inbox=${JSON.stringify(this.inbox)}`));
      }, timeout);
      this.waiters.push(waiter);
    });
  }

  /** Every message of `type` seen so far (consumed or not). */
  all(type) {
    return this.inbox.filter((m) => m.type === type);
  }

  /** Resolve when the socket closes. */
  waitClose(timeout = MESSAGE_TIMEOUT) {
    if (this.closeInfo) return Promise.resolve(this.closeInfo);
    return new Promise((resolve, reject) => {
      const waiter = { resolve, timer: null };
      waiter.timer = setTimeout(() => reject(new Error('timeout waiting for close')), timeout);
      this.closeWaiters.push(waiter);
    });
  }

  /** Perform the hello handshake and remember the assigned sid. */
  async hello(name) {
    this.send({ type: 'hello', name, version: '1.0' });
    const welcome = await this.next('welcome');
    this.sid = welcome.sid;
    return welcome;
  }

  close() {
    try { this.ws.close(); } catch { /* already gone */ }
  }
}

/** Open a socket and complete the hello handshake. */
async function helloClient(url, name) {
  const client = new TestClient(url);
  await client.open();
  await client.hello(name);
  return client;
}

// ---------------------------------------------------------------------------
// Raw RFC 6455 client
//
// The WHATWG WebSocket API cannot emit ping frames, fragmented messages or
// deliberately malformed frames, so codec-level behaviour is tested over a
// plain TCP socket that speaks the protocol by hand.
// ---------------------------------------------------------------------------

const F = Object.freeze({ TEXT: 0x1, CLOSE: 0x8, PING: 0x9, PONG: 0xa });

/** Encode a masked client -> server frame (masking is mandatory per RFC). */
function encodeClientFrame(opcode, payload, fin = true) {
  const len = payload.length;
  let headerLen = 2;
  if (len >= 126 && len < 0x10000) headerLen = 4;
  else if (len >= 0x10000) headerLen = 10;
  const header = Buffer.alloc(headerLen + 4);
  header[0] = (fin ? 0x80 : 0x00) | opcode;
  if (len < 126) {
    header[1] = 0x80 | len;
  } else if (len < 0x10000) {
    header[1] = 0x80 | 126;
    header.writeUInt16BE(len, 2);
  } else {
    header[1] = 0x80 | 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  const mask = crypto.randomBytes(4);
  mask.copy(header, headerLen);
  const masked = Buffer.allocUnsafe(len);
  for (let i = 0; i < len; i++) masked[i] = payload[i] ^ mask[i & 3];
  return Buffer.concat([header, masked]);
}

class RawClient {
  constructor(socket, buffer) {
    this.socket = socket;
    this.buffer = buffer;
    this.frames = [];
    this.consumed = new Set();
    this.waiters = [];
    socket.on('data', (chunk) => this.receive(chunk));
    // The handshake paused the stream; attaching a listener alone does not
    // resume an explicitly paused socket, so do it here.
    socket.resume();
    socket.on('error', () => { /* connection resets are expected in tests */ });
    socket.on('close', () => {
      for (const waiter of this.waiters.splice(0)) {
        clearTimeout(waiter.timer);
        waiter.reject(new Error('socket closed while waiting for a frame'));
      }
    });
  }

  /** Connect and perform the opening handshake, asserting the accept key. */
  static async connect(port) {
    const socket = net.createConnection({ host: '127.0.0.1', port });
    await new Promise((resolve, reject) => {
      socket.once('connect', resolve);
      socket.once('error', reject);
    });
    const key = crypto.randomBytes(16).toString('base64');
    socket.write(
      'GET / HTTP/1.1\r\n' +
      `Host: 127.0.0.1:${port}\r\n` +
      'Upgrade: websocket\r\n' +
      'Connection: Upgrade\r\n' +
      `Sec-WebSocket-Key: ${key}\r\n` +
      'Sec-WebSocket-Version: 13\r\n\r\n',
    );

    // Read headers, keeping whatever bytes follow them for the frame parser.
    let pending = Buffer.alloc(0);
    const head = await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('handshake timeout')), 3000);
      const onData = (chunk) => {
        pending = Buffer.concat([pending, chunk]);
        const end = pending.indexOf('\r\n\r\n');
        if (end === -1) return;
        clearTimeout(timer);
        // Pause first so no byte can slip past while the parser swaps in.
        socket.pause();
        socket.off('data', onData);
        resolve({ text: pending.subarray(0, end).toString('latin1'), rest: pending.subarray(end + 4) });
      };
      socket.on('data', onData);
      socket.once('error', reject);
    });

    assert.match(head.text, /^HTTP\/1\.1 101 /i, 'server must answer with 101 Switching Protocols');
    const expected = crypto.createHash('sha1').update(key + WS_GUID).digest('base64');
    assert.ok(
      head.text.toLowerCase().includes(`sec-websocket-accept: ${expected.toLowerCase()}`),
      'Sec-WebSocket-Accept must be base64(sha1(key + GUID))',
    );
    return new RawClient(socket, Buffer.from(head.rest));
  }

  sendFrame(opcode, payload, fin = true) {
    this.socket.write(encodeClientFrame(opcode, payload, fin));
  }

  sendText(text) {
    this.sendFrame(F.TEXT, Buffer.from(text, 'utf8'));
  }

  /** Write a raw, deliberately invalid frame (e.g. unmasked). */
  sendRaw(buffer) {
    this.socket.write(buffer);
  }

  receive(chunk) {
    this.buffer = this.buffer.length === 0 ? chunk : Buffer.concat([this.buffer, chunk]);
    while (this.buffer.length >= 2) {
      const buf = this.buffer;
      const fin = (buf[0] & 0x80) !== 0;
      const opcode = buf[0] & 0x0f;
      const masked = (buf[1] & 0x80) !== 0;
      let len = buf[1] & 0x7f;
      let pos = 2;
      if (len === 126) {
        if (buf.length < 4) return;
        len = buf.readUInt16BE(2);
        pos = 4;
      } else if (len === 127) {
        if (buf.length < 10) return;
        len = Number(buf.readBigUInt64BE(2));
        pos = 8;
      }
      const total = pos + (masked ? 4 : 0) + len;
      if (buf.length < total) return;
      let payload;
      if (masked) {
        const maskKey = buf.subarray(pos, pos + 4);
        payload = Buffer.from(buf.subarray(pos + 4, total));
        for (let i = 0; i < payload.length; i++) payload[i] ^= maskKey[i & 3];
      } else {
        payload = Buffer.from(buf.subarray(pos, total));
      }
      this.buffer = buf.subarray(total);
      this.onFrame({ fin, opcode, payload });
    }
  }

  onFrame(frame) {
    const index = this.frames.push(frame) - 1;
    for (let i = 0; i < this.waiters.length; i++) {
      const waiter = this.waiters[i];
      if (waiter.predicate(frame)) {
        this.waiters.splice(i, 1);
        clearTimeout(waiter.timer);
        this.consumed.add(index);
        waiter.resolve(frame);
        break;
      }
    }
  }

  nextFrame(predicate, timeout = MESSAGE_TIMEOUT) {
    const index = this.frames.findIndex((f, i) => !this.consumed.has(i) && predicate(f));
    if (index !== -1) {
      this.consumed.add(index);
      return Promise.resolve(this.frames[index]);
    }
    return new Promise((resolve, reject) => {
      const waiter = { predicate, resolve, timer: null };
      waiter.timer = setTimeout(() => {
        const at = this.waiters.indexOf(waiter);
        if (at !== -1) this.waiters.splice(at, 1);
        reject(new Error(`timeout waiting for frame; got=${JSON.stringify(this.frames.map((f) => f.opcode))}`));
      }, timeout);
      this.waiters.push(waiter);
    });
  }

  close() {
    this.socket.destroy();
  }
}

test('hello/welcome handshake', async (t) => {
  const { app, url } = await startServer();
  t.after(() => app.close());

  // The plain HTTP endpoint reports live counters (useful for ops/monitoring).
  const health = await fetch(`${url.replace('ws://', 'http://')}/health`);
  assert.equal(health.status, 200);
  assert.deepEqual(await health.json(), { ok: true, clients: 0, queue: 0, rooms: 0 });

  const client = new TestClient(url);
  await client.open();

  // Anything but hello as the first message is rejected.
  client.send({ type: 'queue', count: 6 });
  assert.equal((await client.next('error')).code, 'expected_hello');

  const welcome = await client.hello('Alice');
  assert.match(welcome.sid, /^[0-9a-f]{8}$/, 'sid is a short id');
  assert.equal(typeof welcome.server_time, 'number');
  assert.equal(welcome.target, 6);
  assert.equal(welcome.min_players, 2);

  // hello is single-shot.
  client.send({ type: 'hello', name: 'Alice', version: '1.0' });
  assert.equal((await client.next('error')).code, 'already_welcomed');

  // Every connection gets a distinct sid.
  const other = await helloClient(url, 'Bob');
  assert.notEqual(other.sid, client.sid);

  client.close();
  other.close();
});

test('queue broadcasts positions whenever the queue changes', async (t) => {
  const { app, url } = await startServer({ rosterTimeout: 60000 });
  t.after(() => app.close());

  const a = await helloClient(url, 'A');
  a.send({ type: 'queue', count: 6, min: 2 });
  assert.deepEqual(await a.next('queued'), { type: 'queued', position: 1, players: 1, target: 6 });

  const b = await helloClient(url, 'B');
  b.send({ type: 'queue', count: 6, min: 2 });
  assert.deepEqual(await a.next('queued'), { type: 'queued', position: 1, players: 2, target: 6 });
  assert.deepEqual(await b.next('queued'), { type: 'queued', position: 2, players: 2, target: 6 });

  const c = await helloClient(url, 'C');
  c.send({ type: 'queue', count: 6, min: 2 });
  assert.deepEqual(await a.next('queued'), { type: 'queued', position: 1, players: 3, target: 6 });
  assert.deepEqual(await b.next('queued'), { type: 'queued', position: 2, players: 3, target: 6 });
  assert.deepEqual(await c.next('queued'), { type: 'queued', position: 3, players: 3, target: 6 });

  // Leaving reshuffles everyone behind the departed player.
  b.send({ type: 'cancel' });
  assert.deepEqual(await a.next('queued'), { type: 'queued', position: 1, players: 2, target: 6 });
  assert.deepEqual(await c.next('queued'), { type: 'queued', position: 2, players: 2, target: 6 });

  // Cancelling twice is an error, and the leaver hears nothing more.
  b.send({ type: 'cancel' });
  assert.equal((await b.next('error')).code, 'not_queued');
  assert.equal(b.all('queued').length, 2, 'b saw only its own join and c joining');
  await sleep(100);
  assert.equal(b.all('queued').length, 2, 'no queued update after leaving');

  // count is clamped to the server's limits.
  const d = await helloClient(url, 'D');
  d.send({ type: 'queue', count: 99, min: 1 });
  const position = await d.next('queued');
  assert.equal(position.target, 6, 'count is clamped to --target');
  assert.equal(position.position, 3);
});

test('six players: you_are_host -> host_ready -> match for everyone', async (t) => {
  const { app, url } = await startServer({
    target: 6,
    minPlayers: 2,
    rosterTimeout: 60000,
    publicIp: '203.0.113.5',
  });
  t.after(() => app.close());

  const names = ['Ari', 'Blake', 'Cleo', 'Dev', 'Ekin', 'Fay'];
  const players = [];
  for (const name of names) players.push(await helloClient(url, name));
  for (const player of players) player.send({ type: 'queue', count: 6, min: 2 });

  // The first queued player is the host and is told to open ENet.
  const host = players[0];
  const hostMsg = await host.next('you_are_host');
  assert.equal(hostMsg.port, 7777);
  assert.match(hostMsg.room, /^[0-9a-f]{8}$/);

  // The other five only learn that they were placed in a room (position 0).
  for (const player of players.slice(1)) {
    const placed = await player.next('queued', (m) => m.position === 0);
    assert.equal(placed.players, 6);
    assert.equal(placed.target, 6);
  }

  host.send({ type: 'host_ready', port: 7777 });
  for (let i = 0; i < players.length; i++) {
    const match = await players[i].next('match');
    assert.equal(match.room, hostMsg.room);
    assert.equal(match.host_id, host.sid);
    assert.equal(match.host, '203.0.113.5', '--public-ip overrides the peer address');
    assert.equal(match.port, 7777);
    assert.equal(match.players.length, 6);
    assert.deepEqual(match.players.map((p) => p.name), names, 'players keep queue order');
    assert.deepEqual(match.players.map((p) => p.id), players.map((p) => p.sid));
  }

  // The match is announced exactly once and the room is dropped.
  await sleep(100);
  for (const player of players) assert.equal(player.all('match').length, 1);
});

test('roster timeout starts a match with only min-players', async (t) => {
  const { app, url } = await startServer({ target: 6, minPlayers: 2, rosterTimeout: 300 });
  t.after(() => app.close());

  const a = await helloClient(url, 'A');
  const b = await helloClient(url, 'B');
  const started = Date.now();
  a.send({ type: 'queue', count: 6, min: 2 });
  b.send({ type: 'queue', count: 6, min: 2 });

  const hostMsg = await a.next('you_are_host');
  const elapsed = Date.now() - started;
  assert.ok(elapsed >= 250, `should wait for --roster-timeout first (waited ${elapsed}ms)`);
  const placed = await b.next('queued', (m) => m.position === 0);
  assert.equal(placed.players, 2);

  a.send({ type: 'host_ready', port: 7777 });
  const fromHost = await a.next('match');
  const fromGuest = await b.next('match');
  assert.deepEqual(fromGuest, fromHost);
  assert.equal(fromHost.players.length, 2);
  assert.equal(fromHost.host, '127.0.0.1', 'auto-detected peer address when no --public-ip');
  assert.equal(fromHost.host_id, a.sid);
  assert.deepEqual(fromHost.players.map((p) => p.name), ['A', 'B']);
});

test('host disconnect before host_ready cancels the match', async (t) => {
  const { app, url } = await startServer({ target: 2, minPlayers: 2, rosterTimeout: 60000 });
  t.after(() => app.close());

  const host = await helloClient(url, 'Host');
  const guest = await helloClient(url, 'Guest');
  host.send({ type: 'queue', count: 2, min: 2 });
  guest.send({ type: 'queue', count: 2, min: 2 });
  await host.next('you_are_host');
  await guest.next('queued', (m) => m.position === 0);

  host.close();
  const cancelled = await guest.next('match_cancelled');
  assert.equal(cancelled.reason, 'host_disconnected');

  // Cancelled players are dropped from matchmaking and must queue again.
  guest.send({ type: 'queue', count: 2, min: 2 });
  const requeued = await guest.next('queued');
  assert.equal(requeued.position, 1);
  assert.equal(requeued.players, 1);
  assert.equal(requeued.target, 2);
  guest.close();
});

test('a non-host leaving before host_ready also cancels the room', async (t) => {
  const { app, url } = await startServer({ target: 2, minPlayers: 2, rosterTimeout: 60000 });
  t.after(() => app.close());

  const host = await helloClient(url, 'Host');
  const guest = await helloClient(url, 'Guest');
  host.send({ type: 'queue', count: 2, min: 2 });
  guest.send({ type: 'queue', count: 2, min: 2 });
  await host.next('you_are_host');

  guest.close();
  const cancelled = await host.next('match_cancelled');
  assert.equal(cancelled.reason, 'player_disconnected');
  host.close();
});

test('malformed and oversized messages get errors, not crashes', async (t) => {
  const { app, url } = await startServer();
  t.after(() => app.close());
  const client = await helloClient(url, 'Moe');

  client.send('this is not json');
  assert.equal((await client.next('error')).code, 'bad_json');

  client.send('[1,2,3]');
  assert.equal((await client.next('error')).code, 'bad_json');

  client.send({ name: 'no type field' });
  assert.equal((await client.next('error')).code, 'bad_message');

  client.send({ type: 'nope' });
  assert.equal((await client.next('error')).code, 'unknown_type');

  client.ws.send(new Uint8Array([1, 2, 3]));
  assert.equal((await client.next('error')).code, 'binary_unsupported');

  // The connection survives all of the above.
  client.send({ type: 'ping', t: 7 });
  assert.equal((await client.next('pong')).t, 7);

  // Payloads over 64 KB are refused, then the socket is closed with 1009.
  client.send('x'.repeat(70000));
  assert.equal((await client.next('error')).code, 'too_large');
  const closed = await client.waitClose();
  assert.equal(closed.code, 1009);
});

test('ping is answered with an echo pong', async (t) => {
  const { app, url } = await startServer();
  t.after(() => app.close());
  const client = await helloClient(url, 'Pat');

  client.send({ type: 'ping', t: 1700000000123 });
  assert.equal((await client.next('pong')).t, 1700000000123);

  // A missing timestamp is echoed as null instead of dropping the field.
  client.send({ type: 'ping' });
  assert.equal((await client.next('pong')).t, null);
  client.close();
});

test('RFC 6455 codec: ping frames, fragmentation and masking', async (t) => {
  const { app, port } = await startServer();
  t.after(() => app.close());
  const raw = await RawClient.connect(port);
  t.after(() => raw.close());

  // WebSocket-level ping is echoed as a pong with the same payload.
  raw.sendFrame(F.PING, Buffer.from('ping-payload'));
  const pong = await raw.nextFrame((f) => f.opcode === F.PONG);
  assert.equal(pong.payload.toString('utf8'), 'ping-payload');

  // A fragmented text message is reassembled before it reaches the app.
  const hello = JSON.stringify({ type: 'hello', name: 'Frag', version: '1.0' });
  raw.sendFrame(F.TEXT, Buffer.from(hello.slice(0, 12)), false);
  raw.sendFrame(0x0, Buffer.from(hello.slice(12)), true);
  const welcome = await raw.nextFrame((f) => f.opcode === F.TEXT);
  const parsed = JSON.parse(welcome.payload.toString('utf8'));
  assert.equal(parsed.type, 'welcome');
  assert.match(parsed.sid, /^[0-9a-f]{8}$/);

  // Unmasked client frames break the RFC: error reply, then close 1002.
  raw.sendRaw(Buffer.from([0x81, 0x01, 0x58]));
  const error = await raw.nextFrame((f) => f.opcode === F.TEXT);
  assert.equal(JSON.parse(error.payload.toString('utf8')).code, 'protocol');
  const close = await raw.nextFrame((f) => f.opcode === F.CLOSE);
  assert.equal(close.payload.readUInt16BE(0), 1002);
});
