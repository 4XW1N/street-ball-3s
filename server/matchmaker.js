#!/usr/bin/env node
/**
 * matchmaker.js — dependency-free matchmaking server for "Street Ball 3s",
 * a Godot 4 online multiplayer basketball game.
 *
 * The server speaks two protocols:
 *   1. WebSocket (RFC 6455), implemented from scratch with node:http /
 *      node:crypto / node:net — used by the game clients for matchmaking.
 *   2. A tiny JSON-over-text-frames protocol documented in README.md.
 *
 * Once a room is formed the matchmaker designates a host, waits for that
 * host to open its ENet listening socket (`host_ready`), then hands every
 * player the host's address/port so they can play peer-to-peer.
 *
 * Zero npm dependencies: run it with plain `node matchmaker.js`.
 */

import http from 'node:http';
import crypto from 'node:crypto';
import net from 'node:net';
import { pathToFileURL } from 'node:url';

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

/** Magic GUID from RFC 6455 §1.3 used in the opening handshake. */
const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/** Largest message payload we accept, including all fragments (64 KB). */
const MAX_PAYLOAD = 64 * 1024;

/** Default ENet port the designated host is told to listen on. */
const GAME_PORT = 7777;

/** RFC 6455 opcodes. */
const OP = Object.freeze({
  CONT: 0x0,
  TEXT: 0x1,
  BINARY: 0x2,
  CLOSE: 0x8,
  PING: 0x9,
  PONG: 0xa,
});

/** RFC 6455 close status codes used by this server. */
const CLOSE = Object.freeze({
  NORMAL: 1000,
  PROTOCOL: 1002,
  TOO_BIG: 1009,
});

/** Maximum length for a player name handed to the game. */
const MAX_NAME_LENGTH = 24;

/** Defaults for every CLI flag (see README.md). */
const DEFAULTS = Object.freeze({
  port: 8080,
  host: '0.0.0.0',
  publicIp: null,
  target: 6,
  minPlayers: 2,
  rosterTimeout: 15000,
  verbose: false,
});

/** Thrown for bad CLI flags so main() can print usage + exit(2). */
class ConfigError extends Error {}

// ---------------------------------------------------------------------------
// CLI parsing
// ---------------------------------------------------------------------------

function toInt(value, flag) {
  const n = Number(value);
  if (!Number.isInteger(n)) throw new ConfigError(`${flag} expects an integer, got "${value}"`);
  return n;
}

/**
 * Validate and freeze a configuration object.
 * Unknown keys are dropped so callers may pass CLI/JSON blobs safely.
 */
function normalizeConfig(options) {
  const cfg = { ...DEFAULTS };
  for (const key of Object.keys(DEFAULTS)) {
    if (options[key] !== undefined) cfg[key] = options[key];
  }

  if (!Number.isInteger(cfg.port) || cfg.port < 0 || cfg.port > 65535) {
    throw new ConfigError(`--port must be an integer in [0, 65535], got "${cfg.port}"`);
  }
  if (typeof cfg.host !== 'string' || cfg.host.length === 0) {
    throw new ConfigError('--host must be a non-empty address');
  }
  if (cfg.publicIp !== null && net.isIP(cfg.publicIp) === 0) {
    throw new ConfigError(`--public-ip "${cfg.publicIp}" is not a valid IP address`);
  }
  if (!Number.isInteger(cfg.target) || cfg.target < 2) {
    throw new ConfigError(`--target must be an integer >= 2, got "${cfg.target}"`);
  }
  if (!Number.isInteger(cfg.minPlayers) || cfg.minPlayers < 2) {
    throw new ConfigError(`--min-players must be an integer >= 2, got "${cfg.minPlayers}"`);
  }
  if (cfg.minPlayers > cfg.target) {
    throw new ConfigError('--min-players cannot exceed --target');
  }
  if (!Number.isInteger(cfg.rosterTimeout) || cfg.rosterTimeout < 0) {
    throw new ConfigError(`--roster-timeout must be an integer >= 0, got "${cfg.rosterTimeout}"`);
  }
  if (typeof cfg.verbose !== 'boolean') {
    throw new ConfigError('--verbose must be a boolean');
  }
  return Object.freeze(cfg);
}

function parseArgs(argv) {
  const raw = {};
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i];
    const next = () => {
      const value = argv[++i];
      if (value === undefined) throw new ConfigError(`${flag} requires a value`);
      return value;
    };
    switch (flag) {
      case '--port': raw.port = toInt(next(), flag); break;
      case '--host': raw.host = next(); break;
      case '--public-ip': raw.publicIp = next(); break;
      case '--target': raw.target = toInt(next(), flag); break;
      case '--min-players': raw.minPlayers = toInt(next(), flag); break;
      case '--roster-timeout': raw.rosterTimeout = toInt(next(), flag); break;
      case '--verbose': raw.verbose = true; break;
      case '-h':
      case '--help':
        return { help: true };
      default:
        throw new ConfigError(`unknown argument "${flag}"`);
    }
  }
  return normalizeConfig(raw);
}

const USAGE = `Usage: node matchmaker.js [options]

Options:
  --port <n>             TCP port to listen on            (default 8080)
  --host <addr>          Address to bind                 (default 0.0.0.0)
  --public-ip <addr>      Public IP handed to clients instead of the
                          WebSocket peer address          (default: auto)
  --target <n>           Players per room                (default 6)
  --min-players <n>      Minimum players to start a match (default 2)
  --roster-timeout <ms>  Wait this long once >= min-players are queued
                          and < target, then start anyway  (default 15000)
  --verbose              Log lifecycle events
  -h, --help             Show this help`;

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

/** Clamp a client-supplied number into [lo, hi], falling back when invalid. */
function clampInt(value, lo, hi, fallback) {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(hi, Math.max(lo, Math.trunc(n)));
}

/** Random short id (8 lowercase hex chars) that is not already in use. */
function uniqueId(taken) {
  for (;;) {
    const id = crypto.randomBytes(4).toString('hex');
    if (!taken.has(id)) return id;
  }
}

/** Strip IPv4-mapped IPv6 prefixes so clients see a plain address. */
function normalizeRemoteAddress(address) {
  if (typeof address !== 'string') return 'unknown';
  const match = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/.exec(address);
  return match ? match[1] : address;
}

/** Remove control/format characters and cap the length of a player name. */
function cleanName(raw, sid) {
  if (typeof raw !== 'string') return `Player_${sid}`;
  const clean = raw.replace(/[\p{Cc}\p{Cf}]/gu, '').trim().slice(0, MAX_NAME_LENGTH);
  return clean || `Player_${sid}`;
}

// ---------------------------------------------------------------------------
// WebSocket (RFC 6455) server-side connection
// ---------------------------------------------------------------------------

/** Encode an unmasked server -> client frame. */
function encodeFrame(opcode, payload) {
  const len = payload.length;
  let header;
  if (len < 126) {
    header = Buffer.allocUnsafe(2);
    header[1] = len;
  } else if (len < 0x10000) {
    header = Buffer.allocUnsafe(4);
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.allocUnsafe(10);
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  header[0] = 0x80 | opcode; // FIN always set: the server never fragments.
  return Buffer.concat([header, payload]);
}

/**
 * Server-side WebSocket connection: frame parsing (masking, fragmentation,
 * control frames, payload limits) plus a tiny outbound API.
 *
 * Callbacks:
 *   onMessage(opcode, payload)  complete data frame (TEXT or BINARY)
 *   onError(code, reason)       about to close; caller may still send a frame
 *   onClose()                   underlying socket is gone (fires once)
 *   log(message)                verbose diagnostics
 */
class WebSocketConnection {
  constructor(socket, { onMessage, onError, onClose, log }) {
    this.socket = socket;
    this.onMessage = onMessage;
    this.onError = onError;
    this.onClose = onClose;
    this.log = log || (() => {});

    this.buffer = Buffer.alloc(0); // unparsed bytes
    this.fragments = []; // payload pieces of an in-flight message
    this.fragmentOpcode = 0; // opcode of the first fragment (0 = none)
    this.fragmentBytes = 0; // running total, guarded against MAX_PAYLOAD
    this.closeSent = false;
    this.finished = false;

    socket.on('data', (chunk) => this.receive(chunk));
    // A reset peer must not crash the process.
    socket.on('error', (err) => this.log(`socket error: ${err.message}`));
    socket.on('close', () => this.finish());
  }

  /** Send a UTF-8 text frame (server frames are never masked). */
  sendText(text) {
    if (this.closeSent || this.socket.destroyed) return;
    this.socket.write(encodeFrame(OP.TEXT, Buffer.from(text, 'utf8')));
  }

  /** Send a close frame, then half-close the socket. */
  close(code = CLOSE.NORMAL, reason = '') {
    if (this.closeSent || this.socket.destroyed) return;
    this.closeSent = true;
    const text = Buffer.from(reason.slice(0, 120), 'utf8');
    const payload = Buffer.allocUnsafe(2 + text.length);
    payload.writeUInt16BE(code, 0);
    text.copy(payload, 2);
    this.socket.write(encodeFrame(OP.CLOSE, payload));
    if (!this.socket.writableEnded) this.socket.end();
  }

  /** Tear the socket down immediately (server shutdown). */
  destroy() {
    this.closeSent = true;
    this.socket.destroy();
    this.finish();
  }

  /** Fire onClose exactly once. */
  finish() {
    if (this.finished) return;
    this.finished = true;
    this.onClose();
  }

  // -- inbound framing -----------------------------------------------------

  receive(chunk) {
    if (this.closeSent) return; // we are already tearing down
    this.buffer = this.buffer.length === 0 ? chunk : Buffer.concat([this.buffer, chunk]);
    while (!this.closeSent && this.buffer.length >= 2) {
      if (!this.parseFrame()) break;
    }
  }

  /**
   * Consume one complete frame from the head of the buffer.
   * Returns false when more bytes are needed.
   */
  parseFrame() {
    const buf = this.buffer;
    const fin = (buf[0] & 0x80) !== 0;
    const rsv = buf[0] & 0x70;
    const opcode = buf[0] & 0x0f;
    const masked = (buf[1] & 0x80) !== 0;
    let len = buf[1] & 0x7f;
    let pos = 2;

    if (rsv !== 0) return this.fail('protocol', 'reserved bits must be zero', CLOSE.PROTOCOL);

    if (len === 126) {
      if (buf.length < 4) return false;
      len = buf.readUInt16BE(2);
      pos = 4;
    } else if (len === 127) {
      if (buf.length < 10) return false;
      const big = buf.readBigUInt64BE(2);
      if (big > BigInt(MAX_PAYLOAD)) return this.fail('too_large', 'message exceeds 64 KB', CLOSE.TOO_BIG);
      len = Number(big);
      pos = 8;
    }
    if (len > MAX_PAYLOAD) return this.fail('too_large', 'message exceeds 64 KB', CLOSE.TOO_BIG);
    if (!masked) return this.fail('protocol', 'client frames must be masked', CLOSE.PROTOCOL);

    const total = pos + 4 + len;
    if (buf.length < total) return false;

    // Unmask into a fresh copy so we never alias the receive buffer.
    const key = buf.subarray(pos, pos + 4);
    const payload = Buffer.from(buf.subarray(pos + 4, total));
    for (let i = 0; i < payload.length; i++) payload[i] ^= key[i & 3];
    this.buffer = buf.subarray(total);

    this.handleFrame(fin, opcode, payload);
    return true;
  }

  handleFrame(fin, opcode, payload) {
    if (opcode >= 0x8) return this.handleControl(fin, opcode, payload);

    if (opcode === OP.CONT) {
      if (this.fragmentOpcode === 0) {
        return this.fail('protocol', 'unexpected continuation frame', CLOSE.PROTOCOL);
      }
      this.fragmentBytes += payload.length;
      if (this.fragmentBytes > MAX_PAYLOAD) {
        return this.fail('too_large', 'message exceeds 64 KB', CLOSE.TOO_BIG);
      }
      this.fragments.push(payload);
      if (!fin) return true;
      const data = Buffer.concat(this.fragments);
      const first = this.fragmentOpcode;
      this.resetFragments();
      this.onMessage(first, data);
      return true;
    }

    if (this.fragmentOpcode !== 0) {
      return this.fail('protocol', 'data frame interleaved with a fragmented message', CLOSE.PROTOCOL);
    }
    if (opcode !== OP.TEXT && opcode !== OP.BINARY) {
      return this.fail('protocol', `unknown opcode 0x${opcode.toString(16)}`, CLOSE.PROTOCOL);
    }
    if (fin) {
      this.onMessage(opcode, payload);
      return true;
    }
    this.fragmentOpcode = opcode;
    this.fragments = [payload];
    this.fragmentBytes = payload.length;
    return true;
  }

  handleControl(fin, opcode, payload) {
    // Control frames must be unfragmented and <= 125 bytes (RFC 6455 §5.5).
    if (!fin || payload.length > 125) {
      return this.fail('protocol', 'malformed control frame', CLOSE.PROTOCOL);
    }
    switch (opcode) {
      case OP.PING:
        if (!this.closeSent && !this.socket.destroyed) {
          this.socket.write(encodeFrame(OP.PONG, payload));
        }
        return true;
      case OP.PONG:
        return true; // unsolicited pong: nothing to do
      case OP.CLOSE: {
        if (payload.length === 1) {
          return this.fail('protocol', 'close frame payload too short', CLOSE.PROTOCOL);
        }
        this.closeSent = true;
        if (!this.socket.destroyed) this.socket.write(encodeFrame(OP.CLOSE, payload));
        if (!this.socket.writableEnded) this.socket.end();
        return true;
      }
      default:
        return this.fail('protocol', `unknown control opcode 0x${opcode.toString(16)}`, CLOSE.PROTOCOL);
    }
  }

  resetFragments() {
    this.fragments = [];
    this.fragmentOpcode = 0;
    this.fragmentBytes = 0;
  }

  /**
   * Report a problem to the application (which may answer with a JSON error
   * frame) and then close the connection. Always returns true so callers can
   * `return this.fail(...)` and stop parsing.
   */
  fail(code, reason, closeCode) {
    this.onError(code, reason);
    this.close(closeCode, reason);
    return true;
  }
}

/** Decode strictly: throws on invalid UTF-8. */
const UTF8 = new TextDecoder('utf-8', { fatal: true });

// ---------------------------------------------------------------------------
// Matchmaker
// ---------------------------------------------------------------------------

/**
 * Create (but do not start) a matchmaker instance.
 *
 * @param {object} options  Partial config, see DEFAULTS / README.md.
 * @returns {{listen: Function, close: Function, config: object, address: object}}
 */
export function createMatchmaker(options = {}) {
  const cfg = normalizeConfig(options);

  /** All connected clients, keyed by sid. */
  const clients = new Map();
  /** Global FIFO matchmaking queue (clients). */
  const queue = [];
  /** Pending rooms: formed but not yet announced (waiting for host_ready). */
  const rooms = new Map();
  /** Timer that starts a match once min-players are queued but target isn't. */
  let rosterTimer = null;
  let address = null;
  let closing = false;

  function log(tag, message) {
    if (!cfg.verbose) return;
    console.log(`[matchmaker ${new Date().toISOString()}] [${tag}] ${message}`);
  }

  function send(client, message) {
    if (client.closed) return;
    client.conn.sendText(JSON.stringify(message));
  }

  function sendError(client, code, reason) {
    log('error', `${client.id}: ${code} — ${reason}`);
    send(client, { type: 'error', code, reason });
  }

  // -- queue / rooms -------------------------------------------------------

  /** Tell every queued player where they stand. */
  function broadcastQueued() {
    if (queue.length === 0) return;
    const target = queue[0].queueState.want;
    queue.forEach((client, index) => {
      send(client, { type: 'queued', position: index + 1, players: queue.length, target });
    });
  }

  /**
   * Decide how large a room the front of the queue can support right now.
   *
   * The head of the queue supplies the desired room size (`want`). The room
   * grows beyond it only when a selected player asked for a larger minimum,
   * because every member's `min` must be honoured. Returns null when there
   * are not yet enough players to satisfy everyone.
   */
  function planRoom() {
    const head = queue[0];
    if (!head) return null;
    const cap = Math.min(queue.length, cfg.target);
    let size = Math.min(head.queueState.want, cap);
    for (;;) {
      let need = 0;
      for (let i = 0; i < size; i++) need = Math.max(need, queue[i].queueState.min);
      if (need <= size) return size;
      if (need > cap) return null; // wait for more players to join
      size = need; // strictly increasing, bounded by cap => terminates
    }
  }

  function stopRosterTimer() {
    if (!rosterTimer) return;
    clearTimeout(rosterTimer);
    rosterTimer = null;
  }

  function startRosterTimer() {
    if (rosterTimer) return;
    log('queue', `roster viable, starting ${cfg.rosterTimeout}ms grace period`);
    rosterTimer = setTimeout(() => {
      rosterTimer = null;
      const size = planRoom();
      if (size === null) return; // composition changed; a later sync re-arms it
      log('room', `roster timeout reached, forming room of ${size}`);
      formRoom(size);
      broadcastQueued();
    }, cfg.rosterTimeout);
    // Never hold the process open just for this timer.
    if (typeof rosterTimer.unref === 'function') rosterTimer.unref();
  }

  /** Form a room from the earliest `size` queued players. */
  function formRoom(size) {
    const members = queue.splice(0, size);
    const room = { id: uniqueId(rooms), members, host: members[0], port: GAME_PORT };
    rooms.set(room.id, room);
    for (const member of members) {
      member.room = room;
      member.queueState = null;
    }
    log('room', `formed ${room.id} with ${size} player(s); host=${room.host.id}`);
    send(room.host, { type: 'you_are_host', room: room.id, port: GAME_PORT });
    for (const member of members) {
      if (member === room.host) continue;
      // position 0 => "assigned to a room, no longer in the queue".
      send(member, { type: 'queued', position: 0, players: size, target: size });
    }
  }

  /**
   * Reconcile the queue after any mutation: form a room if the head's full
   * roster is available, otherwise arm (or keep) the roster timer, and push
   * fresh `queued` updates to everyone still waiting.
   */
  function syncQueue() {
    const head = queue[0];
    const plan = head ? planRoom() : null;
    if (plan !== null && queue.length >= head.queueState.want) {
      stopRosterTimer();
      formRoom(plan);
    } else if (plan !== null && rosterTimer === null) {
      startRosterTimer(); // viable roster: give target a chance to fill
    } else if (plan === null || queue.length === 0) {
      stopRosterTimer(); // not viable (or empty): countdown restarts on join
    }
    broadcastQueued();
  }

  function removeFromQueue(client) {
    const index = queue.indexOf(client);
    if (index === -1) return false;
    queue.splice(index, 1);
    client.queueState = null;
    return true;
  }

  /** Announce the finished match, then drop the room entirely. */
  function deliverMatch(room, port) {
    const hostIp = cfg.publicIp || room.host.ip;
    const players = room.members.map((member) => ({ id: member.id, name: member.name }));
    const message = {
      type: 'match',
      room: room.id,
      host_id: room.host.id,
      host: hostIp,
      port,
      players,
    };
    rooms.delete(room.id);
    for (const member of room.members) {
      member.room = null;
      send(member, message);
    }
    log('room', `match ${room.id} announced at ${hostIp}:${port} (${players.length} players)`);
  }

  /** Tear a pending room apart and tell the survivors why. */
  function cancelRoom(room, reason) {
    rooms.delete(room.id);
    for (const member of room.members) {
      member.room = null;
      if (member.closed) continue;
      send(member, { type: 'match_cancelled', reason });
    }
    log('room', `room ${room.id} cancelled: ${reason}`);
  }

  // -- message handling ----------------------------------------------------

  function handleHello(client, message) {
    client.name = cleanName(message.name, client.id);
    client.welcomed = true;
    log('hello', `${client.id} "${client.name}" (client version ${message.version ?? 'unknown'})`);
    send(client, {
      type: 'welcome',
      sid: client.id,
      server_time: Date.now(),
      target: cfg.target,
      min_players: cfg.minPlayers,
    });
  }

  function handleQueue(client, message) {
    if (client.room) {
      return sendError(client, 'in_room', 'you are already part of a forming match');
    }
    if (client.queueState) {
      return send(client, { // already queued: restate current position
        type: 'queued',
        position: queue.indexOf(client) + 1,
        players: queue.length,
        target: queue[0].queueState.want,
      });
    }
    const want = clampInt(message.count, cfg.minPlayers, cfg.target, cfg.target);
    const min = clampInt(message.min, cfg.minPlayers, want, Math.min(cfg.minPlayers, want));
    client.queueState = { want, min };
    queue.push(client);
    log('queue', `${client.id} queued (want=${want} min=${min}) — ${queue.length} waiting`);
    syncQueue();
  }

  function handleCancel(client) {
    if (!client.queueState) {
      return sendError(client, 'not_queued', 'you are not in the queue');
    }
    removeFromQueue(client);
    log('queue', `${client.id} left the queue — ${queue.length} waiting`);
    syncQueue();
  }

  function handleHostReady(client, message) {
    const room = client.room;
    if (!room) return sendError(client, 'no_room', 'you are not in a pending match');
    if (room.host !== client) return sendError(client, 'not_host', 'only the host can send host_ready');
    const port = Number.isInteger(message.port) && message.port >= 1 && message.port <= 65535
      ? message.port
      : room.port;
    log('room', `${client.id} is ready on port ${port}`);
    deliverMatch(room, port);
  }

  function handleMessage(client, text) {
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      return sendError(client, 'bad_json', 'message is not valid JSON');
    }
    if (message === null || typeof message !== 'object' || Array.isArray(message)) {
      return sendError(client, 'bad_json', 'message must be a JSON object');
    }
    if (typeof message.type !== 'string') {
      return sendError(client, 'bad_message', 'message is missing a string "type" field');
    }
    if (!client.welcomed) {
      if (message.type !== 'hello') {
        return sendError(client, 'expected_hello', 'the first message must be "hello"');
      }
      return handleHello(client, message);
    }
    switch (message.type) {
      case 'hello':
        return sendError(client, 'already_welcomed', 'hello was already received');
      case 'queue':
        return handleQueue(client, message);
      case 'cancel':
        return handleCancel(client);
      case 'host_ready':
        return handleHostReady(client, message);
      case 'ping':
        return send(client, { type: 'pong', t: message.t ?? null });
      default:
        return sendError(client, 'unknown_type', `unknown message type "${message.type}"`);
    }
  }

  function handleFrame(client, opcode, payload) {
    if (opcode === OP.BINARY) {
      return sendError(client, 'binary_unsupported', 'send JSON text frames only');
    }
    let text;
    try {
      text = UTF8.decode(payload);
    } catch {
      return sendError(client, 'bad_encoding', 'text frame is not valid UTF-8');
    }
    handleMessage(client, text);
  }

  /** Full cleanup when a socket goes away: queue, rooms and registry. */
  function handleDisconnect(client) {
    if (client.closed) return;
    client.closed = true;
    clients.delete(client.id);
    const wasQueued = removeFromQueue(client);
    log('close', `${client.id} disconnected (clients=${clients.size})`);
    const room = client.room;
    if (room) {
      cancelRoom(room, room.host === client ? 'host_disconnected' : 'player_disconnected');
    }
    // Re-broadcast positions only when this client actually left the queue.
    if (wasQueued || room) syncQueue();
  }

  // -- WebSocket upgrade ----------------------------------------------------

  function handleUpgrade(request, socket) {
    const key = request.headers['sec-websocket-key'];
    const upgrade = String(request.headers.upgrade || '').toLowerCase();
    const connection = String(request.headers.connection || '').toLowerCase();
    const version = request.headers['sec-websocket-version'];

    if (upgrade !== 'websocket' || !connection.includes('upgrade') || typeof key !== 'string' || !key) {
      socket.end('HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n');
      return;
    }
    if (version !== '13') {
      socket.end('HTTP/1.1 426 Upgrade Required\r\nSec-WebSocket-Version: 13\r\nContent-Length: 0\r\n\r\n');
      return;
    }

    const accept = crypto.createHash('sha1').update(key + WS_GUID).digest('base64');
    socket.write(
      'HTTP/1.1 101 Switching Protocols\r\n' +
      'Upgrade: websocket\r\n' +
      'Connection: Upgrade\r\n' +
      `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
    );
    socket.setNoDelay(true);

    const client = {
      id: uniqueId(clients),
      ip: normalizeRemoteAddress(socket.remoteAddress),
      name: null,
      welcomed: false,
      queueState: null,
      room: null,
      closed: false,
      conn: null,
    };
    client.conn = new WebSocketConnection(socket, {
      onMessage: (opcode, payload) => handleFrame(client, opcode, payload),
      onError: (code, reason) => sendError(client, code, reason),
      onClose: () => handleDisconnect(client),
      log: (message) => log('ws', `${client.id} ${message}`),
    });
    clients.set(client.id, client);
    log('connect', `${client.id} from ${client.ip} (clients=${clients.size})`);
  }

  // -- HTTP server ----------------------------------------------------------

  const server = http.createServer((request, response) => {
    if (request.method === 'GET' && (request.url === '/' || request.url === '/health')) {
      response.writeHead(200, { 'content-type': 'application/json' });
      response.end(JSON.stringify({
        ok: true,
        clients: clients.size,
        queue: queue.length,
        rooms: rooms.size,
      }));
      return;
    }
    response.writeHead(404, { 'content-type': 'text/plain' });
    response.end('not found\n');
  });
  server.on('upgrade', handleUpgrade);
  // Clients that vanish mid-handshake must not crash the server.
  server.on('clientError', (err, socket) => {
    if (socket.writable) socket.end('HTTP/1.1 400 Bad Request\r\n\r\n');
    log('http', `client error: ${err.message}`);
  });

  return {
    config: cfg,
    get address() { return address; },
    /** Bind the socket and resolve once listening. */
    listen() {
      return new Promise((resolve, reject) => {
        const onError = (err) => reject(err);
        server.once('error', onError);
        server.listen(cfg.port, cfg.host, () => {
          server.removeListener('error', onError);
          address = server.address();
          log('http', `listening on ${cfg.host}:${cfg.port}`);
          resolve(address);
        });
      });
    },
    /** Close timers, sockets and the listener; safe to call twice. */
    async close() {
      if (closing) return;
      closing = true;
      stopRosterTimer();
      for (const client of clients.values()) {
        client.closed = true; // suppress cancel messages during shutdown
        client.conn.destroy();
      }
      clients.clear();
      queue.length = 0;
      rooms.clear();
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
      log('http', 'shut down');
    },
  };
}

// ---------------------------------------------------------------------------
// CLI entry point
// ---------------------------------------------------------------------------

function main() {
  let cfg;
  try {
    cfg = parseArgs(process.argv.slice(2));
  } catch (err) {
    if (!(err instanceof ConfigError)) throw err;
    console.error(`matchmaker: ${err.message}\n\n${USAGE}`);
    process.exit(2);
  }
  if (cfg.help) {
    console.log(USAGE);
    return;
  }

  const app = createMatchmaker(cfg);
  app.listen()
    .then((address) => {
      const ip = cfg.publicIp ? `${cfg.publicIp} (public)` : 'auto-detected per peer';
      console.log(
        `[matchmaker] listening on ${cfg.host}:${address.port} | ` +
        `target=${cfg.target} min_players=${cfg.minPlayers} ` +
        `roster_timeout=${cfg.rosterTimeout}ms | public ip: ${ip}`,
      );
      if (cfg.verbose) console.log('[matchmaker] verbose logging enabled');
    })
    .catch((err) => {
      console.error(`matchmaker: failed to listen on ${cfg.host}:${cfg.port} — ${err.message}`);
      process.exit(1);
    });

  let shuttingDown = false;
  const shutdown = (signal) => {
    if (shuttingDown) return;
    shuttingDown = true;
    console.log(`[matchmaker] ${signal} received, shutting down`);
    app.close().then(() => process.exit(0), () => process.exit(1));
  };
  process.on('SIGINT', () => shutdown('SIGINT'));
  process.on('SIGTERM', () => shutdown('SIGTERM'));
}

// Run only when executed directly (`node matchmaker.js`), not when imported.
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
