// End-to-end tests for embedded ds-harness-remote v1 Host + multi-host Companion-Client
// adapter in runtime/agent-host: crypto/framing vectors, password+2FA/OAuth/dsh-pairing-v1,
// same-key unification & rotation, Noise IK over relay / relay.attach / WebRTC DataChannel,
// agents-only describe + synthetic $events + agentBackends/{call,watch,image}, multi-host
// concurrent Hive linking with allowedFeed fence, HTTP/SSE secrecy, and CLI subcommands.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { generateKey, NoiseSession } from '../agent-host/lib/gateway/noise.js';
import { RtcChunkCodec } from '../agent-host/lib/gateway/p2p.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { ClientHivePool, PeerHiveTunnel } from '../agent-host/lib/remote/client-hive.js';
import { HostTunnel } from '../agent-host/lib/remote/host-tunnel.js';
import {
  createControlFrame, createNoisePrologue, createRemoteMessage, decodeControlFrame,
  decodeRelayDataFrame, decodeRemoteMessage, DshfCodec, encodeControlFrame, encodeRelayDataFrame,
  encodeRemoteMessage, formatFingerprint, fromBase64Url, identityFingerprint,
  LARGE_SECURE_MESSAGE_BYTES, MAX_CONTROL_FRAME_BYTES, MAX_RELAY_FRAME_BYTES,
  pairingFingerprint, REMOTE_PROTOCOL_CLIENT_VERSION, remoteClientVersion,
  SECURE_FRAGMENT_CHUNK_BYTES, toBase64Url, uuidV7,
} from '../agent-host/lib/remote/protocol.js';
import {
  computePairingProof, computePairingProofKey, normalizeServerUrl, RemoteServerApi,
} from '../agent-host/lib/remote/server-api.js';
import { startAgentHost } from '../agent-host/lib/server.js';
import { acceptUpgrade } from '../agent-host/lib/ws.js';

const execFileAsync = promisify(execFile);
const CLI = fileURLToPath(new URL('../agent-host/bin/dsh-go-agents.js', import.meta.url));
const PAIRING_VECTORS = JSON.parse(
  readFileSync(new URL('../../packages/dsh_remote/test/fixtures/pairing/proof_v1.json', import.meta.url), 'utf8'),
);
const TIMEOUT = { timeout: 30_000 };

const testHome = mkdtempSync(join(tmpdir(), 'agent-host-remote-home-'));
const savedEnv = {
  HOME: process.env.HOME,
  USERPROFILE: process.env.USERPROFILE,
  DSH_GO_P2P: process.env.DSH_GO_P2P,
  DSH_GO_STUN_URLS: process.env.DSH_GO_STUN_URLS,
};
process.env.HOME = process.env.USERPROFILE = testHome;
process.env.DSH_GO_P2P = '0';
process.env.DSH_GO_STUN_URLS = '';
after(() => {
  for (const [k, v] of Object.entries(savedEnv)) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
  rmSync(testHome, { recursive: true, force: true });
});

async function until(check, ms = 10_000) {
  for (const stop = Date.now() + ms; ;) {
    const val = await check();
    if (val) return val;
    if (Date.now() > stop) throw new Error(`timed out waiting for condition: ${check}`);
    await sleep(15);
  }
}

function cleanup(t) {
  const fns = [];
  t.after(async () => { for (const fn of fns.reverse()) await fn(); });
  return fn => fns.push(fn);
}

// ── In-test ds-harness-remote v1 mock server (zero npm dependencies) ────────

function createMockRemoteServer({
  account = 'alice@example.test',
  password = 'secret-password-99',
  require2fa = false,
  totpCode = '654321',
  relayAttach = false,
  webrtc = false,
} = {}) {
  const serverKeys = generateKey();
  const serverPubB64 = toBase64Url(serverKeys.publicKey);
  const devices = new Map(); // deviceId -> { descriptor, revoked, account, restricted }
  const tokens = new Map(); // token -> { kind, deviceId, expiresAt, used }
  const webTokens = new Map(); // webToken -> { account }
  const twoFaChallenges = new Map(); // challengeToken -> { account }
  const qrSessions = new Map(); // qrId -> { status, token, expiresAt }
  const pairingSessions = new Map(); // sessionId -> session record
  const peers = new Map(); // deviceId -> Set<{ ws, deviceId, role, capabilities }>
  const links = new Map(); // connectionId -> { id, host, client, hostPeer, clientPeer, stage, counters, assignments }
  const relayTickets = new Map(); // ticket -> { connectionId, deviceId, peerDeviceId }
  const relayAttachments = new Map(); // `${connectionId}:${deviceId}` -> { ws, connectionId, deviceId, peerDeviceId }
  const sockets = new Set();

  const state = {
    url: '',
    relayAttach,
    webrtc,
    require2fa,
    refreshCount: 0,
    relayDataFrames: 0,
    relayAttaches: 0,
    controlRelayFrames: 0,
    devices,
    links,
    peers,
    pairingSessions,
    serverKeys,
    rejectRegisterOnce: null, // { status, code }
    twoFaWireMode: 'hosted', // 'hosted' ({ twoFactorRequired, challenge }) or 'legacy' ({ requires2fa, challengeToken })
    lastTwoFaBody: null,
    failConfirmOnce: false,
    confirmSubmissions: [],
    approveQr(qrId) {
      const s = qrSessions.get(qrId);
      if (!s) throw new Error(`unknown qrId ${qrId}`);
      const tok = `web-${randomBytes(24).toString('base64url')}`;
      webTokens.set(tok, { account });
      s.token = tok;
    },
    claimPairing(qrText, { mobileName = 'Test Pixel', verificationCode = '00123456' } = {}) {
      const m = /\/pair#v1\.([A-Za-z0-9_-]{43})$/.exec(qrText);
      assert.ok(m, `unexpected qrText: ${qrText}`);
      const ticket = m[1];
      const session = [...pairingSessions.values()].find(s => s.scanSecret === ticket);
      assert.ok(session, 'pairing session not found for ticket');
      const mobileKeys = generateKey();
      const mobileDevice = {
        deviceId: uuidV7(),
        name: mobileName,
        role: 'client',
        platform: 'dsh-app-android',
        identityKey: toBase64Url(mobileKeys.publicKey),
      };
      session.mobile = mobileDevice;
      session.mobileKeys = mobileKeys;
      session.verificationCode = verificationCode;
      session.state = 'claimed';
      return { session, mobileDevice, verificationCode };
    },
    expireAccessTokens(deviceId) {
      for (const tok of tokens.values()) {
        if (tok.kind === 'access' && (!deviceId || tok.deviceId === deviceId)) {
          tok.expiresAt = Date.now() - 1000;
        }
      }
    },
    issueTokens(deviceId) {
      const access = `acc-${randomBytes(24).toString('base64url')}`;
      const refresh = `ref-${randomBytes(24).toString('base64url')}`;
      const accessExpires = Date.now() + 3600_000;
      const refreshExpires = Date.now() + 30 * 86400_000;
      tokens.set(access, { kind: 'access', deviceId, expiresAt: accessExpires, used: false });
      tokens.set(refresh, { kind: 'refresh', deviceId, expiresAt: refreshExpires, used: false });
      return {
        accessToken: access,
        accessTokenExpiresAt: accessExpires,
        refreshToken: refresh,
        refreshTokenExpiresAt: refreshExpires,
      };
    },
    registerRawDevice(descriptor) {
      devices.set(descriptor.deviceId, { descriptor, revoked: false, account, restricted: false });
      return state.issueTokens(descriptor.deviceId);
    },
  };

  function authDevice(header) {
    if (!header?.startsWith('Bearer ')) return null;
    const tok = tokens.get(header.slice(7));
    if (!tok || tok.kind !== 'access') return null;
    if (tok.expiresAt <= Date.now()) return { expired: true };
    const dev = devices.get(tok.deviceId);
    if (!dev || dev.revoked) return { revoked: true };
    return dev;
  }

  function peerSet(id) {
    return peers.get(id);
  }

  function primaryPeer(id) {
    const set = peers.get(id);
    if (!set || set.size === 0) return null;
    return [...set][set.size - 1];
  }

  function sendCtrl(peer, type, payload) {
    if (!peer?.ws || peer.ws.closed) return;
    peer.ws.send(encodeControlFrame(createControlFrame(type, payload)));
  }

  function sendJson(res, status, body) {
    const bytes = Buffer.from(JSON.stringify(body), 'utf8');
    res.writeHead(status, { 'content-type': 'application/json', 'content-length': bytes.length });
    res.end(bytes);
  }

  function sendErr(res, status, code, message = code) {
    sendJson(res, status, { error: { code, message, retryable: status >= 500 } });
  }

  async function readRaw(req) {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    return Buffer.concat(chunks).toString('utf8');
  }

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const path = url.pathname;
    const raw = req.method === 'POST' ? await readRaw(req) : '';
    const jsonBody = () => (raw ? JSON.parse(raw) : {});
    const auth = req.headers.authorization;

    if (req.method === 'GET' && path === '/health') return sendJson(res, 200, { status: 'ok' });

    if (req.method === 'GET' && path === '/api/v1/auth/oauth/providers') {
      return sendJson(res, 200, {
        capabilities: { devicePairing: 'dsh-pairing-v1', devicePairingQr: 'fragment-ticket-v1' },
        items: [{
          id: 'github',
          displayName: 'GitHub',
          startUrl: '/api/v1/auth/oauth/github/start',
          qrStartUrl: '/api/v1/auth/oauth/qr/start?provider=github',
        }],
      });
    }

    if (req.method === 'POST' && path === '/api/v1/auth/oauth/qr/start') {
      const qrId = `qr-${randomBytes(20).toString('base64url')}`;
      qrSessions.set(qrId, { status: 'pending', token: null, expiresAt: Date.now() + 120_000 });
      return sendJson(res, 200, {
        qrId,
        scanUrl: `${state.url}/app/qr/${qrId}`,
        expiresIn: 120,
        provider: url.searchParams.get('provider') || 'github',
      });
    }

    if (req.method === 'GET' && path.startsWith('/api/v1/auth/oauth/qr/')) {
      const qrId = decodeURIComponent(path.slice('/api/v1/auth/oauth/qr/'.length));
      const s = qrSessions.get(qrId);
      if (!s) return sendErr(res, 404, 'NOT_FOUND');
      if (s.token) {
        const tok = s.token;
        s.token = null;
        s.status = 'expired';
        return sendJson(res, 200, { status: 'complete', token: tok });
      }
      return sendJson(res, 200, { status: s.status });
    }

    if (req.method === 'POST' && path === '/api/v1/auth/login') {
      const b = jsonBody();
      if (b.email !== account || b.password !== password) return sendErr(res, 401, 'AUTH_INVALID', 'Invalid credentials');
      if (state.require2fa) {
        const challenge = `2fa-${randomBytes(18).toString('base64url')}`;
        twoFaChallenges.set(challenge, { account });
        if (state.twoFaWireMode === 'legacy') {
          return sendJson(res, 200, { requires2fa: true, challengeToken: challenge, message: 'Enter 6-digit TOTP code' });
        }
        return sendJson(res, 200, { twoFactorRequired: true, challenge, message: 'Enter 6-digit TOTP code' });
      }
      const tok = `web-${randomBytes(24).toString('base64url')}`;
      webTokens.set(tok, { account });
      return sendJson(res, 200, { token: tok, account, expiresAt: Date.now() + 3600_000 });
    }

    if (req.method === 'POST' && path === '/api/v1/auth/2fa/verify') {
      const b = jsonBody();
      state.lastTwoFaBody = b;
      const token = b.challenge ?? b.challengeToken;
      const ch = twoFaChallenges.get(token);
      if (!ch || b.code !== totpCode) return sendErr(res, 401, 'AUTH_INVALID', 'Invalid 2FA code');
      twoFaChallenges.delete(token);
      const tok = `web-${randomBytes(24).toString('base64url')}`;
      webTokens.set(tok, { account: ch.account });
      return sendJson(res, 200, { token: tok, account: ch.account, expiresAt: Date.now() + 3600_000 });
    }

    if (req.method === 'GET' && path === '/api/v1/auth/me') {
      const entry = auth?.startsWith('Bearer ') ? webTokens.get(auth.slice(7)) : null;
      if (!entry) return sendErr(res, 401, 'ACCOUNT_AUTH_REQUIRED');
      return sendJson(res, 200, { account: entry.account });
    }

    if (req.method === 'POST' && path === '/api/v1/devices/register') {
      const entry = auth?.startsWith('Bearer ') ? webTokens.get(auth.slice(7)) : null;
      if (!entry) return sendErr(res, 401, 'ACCOUNT_AUTH_REQUIRED');
      if (state.rejectRegisterOnce) {
        const err = state.rejectRegisterOnce;
        state.rejectRegisterOnce = null;
        return sendErr(res, err.status, err.code);
      }
      const { device } = jsonBody();
      const prev = devices.get(device.deviceId);
      if (prev?.revoked) return sendErr(res, 403, 'DEVICE_REVOKED');
      if (prev && prev.descriptor.identityKey !== device.identityKey) {
        return sendErr(res, 409, 'PEER_IDENTITY_MISMATCH');
      }
      devices.set(device.deviceId, { descriptor: device, revoked: false, account: entry.account, restricted: false });
      return sendJson(res, 200, state.issueTokens(device.deviceId));
    }

    if (req.method === 'POST' && path === '/api/v1/auth/refresh') {
      const b = jsonBody();
      const tok = tokens.get(b.refreshToken);
      if (!tok || tok.kind !== 'refresh' || tok.deviceId !== b.deviceId) return sendErr(res, 401, 'AUTH_INVALID');
      if (tok.used) {
        for (const [k, v] of tokens) if (v.deviceId === tok.deviceId) tokens.delete(k);
        return sendErr(res, 401, 'AUTH_INVALID', 'Refresh token reused');
      }
      tok.used = true;
      state.refreshCount++;
      return sendJson(res, 200, state.issueTokens(tok.deviceId));
    }

    // ── dsh-pairing-v1 endpoints ──
    if (req.method === 'POST' && path === '/api/v1/device-pairing/sessions') {
      const { device } = jsonBody();
      const sessionId = uuidV7();
      const scanSecret = toBase64Url(randomBytes(32));
      const expiresAt = Date.now() + 180_000;
      const session = {
        sessionId,
        scanSecret,
        expiresAt,
        recoverUntil: Date.now() + 480_000,
        host: device,
        mobile: null,
        state: 'created',
        failureReason: null,
        verificationCode: null,
        hostCreds: null,
        mobileCreds: null,
      };
      pairingSessions.set(sessionId, session);
      return sendJson(res, 200, {
        v: 1,
        sessionId,
        expiresAt,
        serverPublicKey: serverPubB64,
        scanSecret,
        host: device,
      });
    }

    const pairMatch = /^\/api\/v1\/device-pairing\/sessions\/([^/]+)\/(.+)$/.exec(path);
    if (req.method === 'POST' && pairMatch) {
      const [, sessionId, op] = pairMatch;
      const session = pairingSessions.get(sessionId);
      if (!session) return sendErr(res, 404, 'PAIRING_NOT_FOUND');
      const side = op.startsWith('host/') ? 'host' : 'mobile';
      const peerKey = side === 'host' ? session.host.identityKey : session.mobile?.identityKey;
      if (!peerKey) return sendErr(res, 409, 'PAIRING_NOT_CLAIMED');
      // Symmetric X25519 proof check: X25519(serverPriv, devicePub) == X25519(devicePriv, serverPub).
      const expectedProof = computePairingProof(serverKeys.privateKey, peerKey, sessionId, path, raw, side);
      if (req.headers['x-dsh-pairing-proof'] !== expectedProof) {
        return sendErr(res, 401, 'PAIRING_PROOF_INVALID');
      }
      if (op === 'host/status') {
        return sendJson(res, 200, {
          v: 1,
          sessionId,
          state: session.state,
          expiresAt: session.expiresAt,
          recoverUntil: session.recoverUntil,
          failureReason: session.failureReason,
          host: session.host,
          mobile: session.mobile,
          credentials: session.state === 'completed' ? session.hostCreds : null,
        });
      }
      if (op === 'host/confirm') {
        const b = jsonBody();
        state.confirmSubmissions.push(b.submissionId);
        if (state.failConfirmOnce) {
          state.failConfirmOnce = false;
          return sendErr(res, 503, 'SERVICE_UNAVAILABLE', 'Transient failure');
        }
        if (session.state !== 'claimed') return sendErr(res, 409, 'PAIRING_CLOSED');
        if (b.verificationCode !== session.verificationCode) {
          session.state = 'failed';
          session.failureReason = 'verification_failed';
          return sendJson(res, 200, { v: 1, sessionId, state: 'failed', failureReason: 'verification_failed', host: session.host, mobile: session.mobile, credentials: null });
        }
        const pairAccount = `dsh-device:${uuidV7()}`;
        devices.set(session.host.deviceId, { descriptor: session.host, revoked: false, account: pairAccount, restricted: true });
        devices.set(session.mobile.deviceId, { descriptor: session.mobile, revoked: false, account: pairAccount, restricted: true });
        session.hostCreds = {
          account: pairAccount,
          accountKind: 'device_only',
          device: session.host,
          inboundOnly: true,
          pairingRestricted: true,
          tokens: state.issueTokens(session.host.deviceId),
        };
        session.state = 'completed';
        return sendJson(res, 200, {
          v: 1,
          sessionId,
          state: 'completed',
          expiresAt: session.expiresAt,
          recoverUntil: session.recoverUntil,
          failureReason: null,
          host: session.host,
          mobile: session.mobile,
          credentials: session.hostCreds,
        });
      }
      if (op === 'host/cancel') {
        session.state = 'cancelled';
        return sendJson(res, 200, { v: 1, sessionId, state: 'cancelled' });
      }
      return sendErr(res, 404, 'NOT_FOUND');
    }

    // ── Authenticated device endpoints ──
    const caller = authDevice(auth);
    if (!caller) return sendErr(res, 401, 'AUTH_INVALID');
    if (caller.expired) return sendErr(res, 401, 'TOKEN_EXPIRED');
    if (caller.revoked) return sendErr(res, 403, 'DEVICE_REVOKED');

    if (req.method === 'POST' && path === '/api/v1/devices/register-owned-role') {
      if (caller.restricted) return sendErr(res, 403, 'PAIRING_RESTRICTED');
      const { device } = jsonBody();
      const prev = devices.get(device.deviceId);
      if (prev?.revoked) return sendErr(res, 403, 'DEVICE_REVOKED');
      if (prev && prev.descriptor.identityKey !== device.identityKey) return sendErr(res, 409, 'PEER_IDENTITY_MISMATCH');
      devices.set(device.deviceId, { descriptor: device, revoked: false, account: caller.account, restricted: false });
      return sendJson(res, 200, state.issueTokens(device.deviceId));
    }

    if (req.method === 'DELETE' && path === '/api/v1/devices/self') {
      caller.revoked = true;
      return sendJson(res, 200, { status: 'revoked' });
    }

    const membershipMatch = /^\/api\/v1\/device-memberships\/([^/]+)$/.exec(path);
    if (req.method === 'DELETE' && membershipMatch) {
      if (state.disableMembershipDelete) return sendErr(res, 404, 'METHOD_NOT_FOUND');
      const peerId = decodeURIComponent(membershipMatch[1]);
      const target = devices.get(peerId);
      if (!target || target.revoked || target.account !== caller.account || target.descriptor.role === caller.descriptor.role) {
        return sendErr(res, 403, 'MEMBERSHIP_REQUIRED');
      }
      state.revokedMemberships ??= new Set();
      const pairKey = `${caller.descriptor.deviceId}:${peerId}`;
      if (state.revokedMemberships.has(pairKey)) return sendErr(res, 403, 'MEMBERSHIP_REQUIRED');
      state.revokedMemberships.add(pairKey);
      return sendJson(res, 200, { status: 'revoked' });
    }

    if (req.method === 'GET' && path === '/api/v1/devices') {
      if (caller.descriptor.role !== 'client') return sendErr(res, 403, 'MEMBERSHIP_REQUIRED');
      const items = [...devices.values()]
        .filter(d => d.descriptor.role === 'host' && !d.revoked && d.account === caller.account
          && !state.revokedMemberships?.has(`${caller.descriptor.deviceId}:${d.descriptor.deviceId}`))
        .map(d => {
          const copy = { ...d.descriptor, membershipId: `account:${d.account}`, online: Boolean(primaryPeer(d.descriptor.deviceId)), lastSeenAt: Date.now() };
          delete copy.identityKey;
          return copy;
        });
      return sendJson(res, 200, { items, nextCursor: null });
    }

    if (req.method === 'GET' && path.startsWith('/api/v1/routing/hosts/')) {
      return sendErr(res, 404, 'NOT_FOUND');
    }

    if (req.method === 'GET' && path === '/api/v1/turn/credentials') {
      return sendJson(res, 200, { iceServers: [] });
    }

    const devMatch = /^\/api\/v1\/devices\/([^/]+)$/.exec(path);
    if (req.method === 'GET' && devMatch) {
      const target = devices.get(decodeURIComponent(devMatch[1]));
      if (!target || target.revoked || target.account !== caller.account) return sendErr(res, 404, 'DEVICE_NOT_FOUND');
      return sendJson(res, 200, {
        ...target.descriptor,
        membershipId: `account:${target.account}`,
        online: Boolean(primaryPeer(target.descriptor.deviceId)),
        lastSeenAt: Date.now(),
      });
    }

    sendErr(res, 404, 'METHOD_NOT_FOUND');
  });

  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    sockets.add(ws);
    ws.once('close', () => sockets.delete(ws));

    if (url.pathname === '/ws/v1/relay') {
      let attached = null;
      ws.on('message', text => {
        const frame = decodeRelayDataFrame(text);
        const p = frame.payload;
        if (!attached) {
          const t = frame.type === 'relay.attach' ? relayTickets.get(p.ticket) : null;
          if (!t || t.connectionId !== p.connectionId || t.deviceId !== p.deviceId || t.peerDeviceId !== p.peerDeviceId) {
            return ws.close(4001, 'RELAY_TICKET_INVALID');
          }
          relayTickets.delete(p.ticket);
          attached = { ws, connectionId: p.connectionId, deviceId: p.deviceId, peerDeviceId: p.peerDeviceId };
          relayAttachments.set(`${p.connectionId}:${p.deviceId}`, attached);
          state.relayAttaches++;
          ws.send(encodeRelayDataFrame(createControlFrame('relay.ready', { connectionId: p.connectionId, epoch: 7 })));
          ws.send(encodeRelayDataFrame(createControlFrame('ping', { nonce: 'relay-ping-1' })));
          return;
        }
        if (frame.type === 'relay') {
          state.relayDataFrames++;
          const other = relayAttachments.get(`${attached.connectionId}:${attached.peerDeviceId}`);
          if (other && !other.ws.closed) other.ws.send(text);
        }
      });
      ws.once('close', () => {
        if (!attached) return;
        const key = `${attached.connectionId}:${attached.deviceId}`;
        if (relayAttachments.get(key) === attached) relayAttachments.delete(key);
        const other = relayAttachments.get(`${attached.connectionId}:${attached.peerDeviceId}`);
        if (other && !other.ws.closed) {
          other.ws.send(encodeRelayDataFrame(createControlFrame('relay.detach', { connectionId: attached.connectionId })));
        }
      });
      return;
    }

    if (url.pathname !== '/ws/v1/connect') return ws.close(1008, 'not found');

    let peer = null;
    ws.on('message', text => {
      const frame = decodeControlFrame(text);
      const p = frame.payload;
      if (!peer) {
        if (frame.type !== 'hello') return ws.close(4001, 'AUTH_REQUIRED');
        const dev = authDevice(`Bearer ${p.accessToken}`);
        if (!dev) {
          ws.send(encodeControlFrame(createControlFrame('error', { code: 'AUTH_INVALID', message: 'AUTH_INVALID' })));
          return ws.close(4001, 'AUTH_INVALID');
        }
        if (dev.expired) {
          ws.send(encodeControlFrame(createControlFrame('error', { code: 'TOKEN_EXPIRED', message: 'TOKEN_EXPIRED' })));
          return ws.close(4001, 'TOKEN_EXPIRED');
        }
        if (dev.revoked) {
          ws.send(encodeControlFrame(createControlFrame('error', { code: 'DEVICE_REVOKED', message: 'DEVICE_REVOKED' })));
          return ws.close(4004, 'DEVICE_REVOKED');
        }
        if (dev.descriptor.deviceId !== p.deviceId || dev.descriptor.role !== p.role) {
          return ws.close(4001, 'AUTH_INVALID');
        }
        peer = { ws, deviceId: p.deviceId, role: p.role, capabilities: p.capabilities, account: dev.account };
        if (p.role === 'host') {
          // Single control socket per host; replace old host socket.
          for (const old of [...(peerSet(p.deviceId) ?? [])]) old.ws.close(4003, 'CONNECTION_REPLACED');
          peers.set(p.deviceId, new Set([peer]));
        } else {
          // Multi-host: allow up to 16 concurrent client Control WS connections per client deviceId!
          let set = peers.get(p.deviceId);
          if (!set) { set = new Set(); peers.set(p.deviceId, set); }
          set.add(peer);
        }
        const negotiated = [];
        if (state.webrtc) {
          for (const c of ['transport.lan', 'transport.p2p', 'transport.turn']) {
            if (p.capabilities.includes(c)) negotiated.push(c);
          }
        }
        if (p.capabilities.includes('transport.relay')) negotiated.push('transport.relay');
        if (state.relayAttach && p.capabilities.includes('transport.relay.attach')) negotiated.push('transport.relay.attach');
        sendCtrl(peer, 'hello.ack', {
          protocol: 1,
          serverVersion: 'mock/1.0.0',
          connectionSessionId: uuidV7(),
          heartbeatIntervalMs: 25_000,
          maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES,
          maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES,
          capabilities: negotiated,
          webrtcEnabled: state.webrtc,
        });
        return;
      }

      if (frame.type === 'ping') return sendCtrl(peer, 'pong', { nonce: p.nonce });
      if (frame.type === 'pong') return;

      if (frame.type === 'connect.request') {
        const hostPeer = primaryPeer(p.hostDeviceId);
        if (!hostPeer || hostPeer.role !== 'host' || hostPeer.account !== peer.account) {
          return sendCtrl(peer, 'error', { code: 'HOST_OFFLINE', message: 'Host is offline', retryable: true });
        }
        const connectionId = uuidV7();
        const useAttach = state.relayAttach
          && peer.capabilities.includes('transport.relay.attach')
          && hostPeer.capabilities.includes('transport.relay.attach');
        const assign = (deviceId, peerDeviceId) => {
          const ticket = `dshrt.${randomBytes(24).toString('base64url')}`;
          relayTickets.set(ticket, { connectionId, deviceId, peerDeviceId });
          return {
            relayEndpoint: `${state.url.replace(/^http/, 'ws')}/ws/v1/relay`,
            relayTicket: ticket,
            relayNodeId: 'mock-relay-1',
            relayEpoch: 7,
          };
        };
        const assignments = useAttach
          ? { [hostPeer.deviceId]: assign(hostPeer.deviceId, peer.deviceId), [peer.deviceId]: assign(peer.deviceId, hostPeer.deviceId) }
          : {};
        links.set(connectionId, { id: connectionId, host: hostPeer.deviceId, client: peer.deviceId, hostPeer, clientPeer: peer, stage: 'pending', assignments });
        const clientDesc = devices.get(peer.deviceId).descriptor;
        sendCtrl(hostPeer, 'connect.incoming', {
          connectionId,
          clientDeviceId: peer.deviceId,
          clientIdentityKey: clientDesc.identityKey,
          authorization: 'account',
          preferredTransports: state.webrtc ? p.preferredTransports : ['relay'],
          ...(assignments[hostPeer.deviceId] ?? {}),
        });
        return;
      }

      const link = links.get(p.connectionId);
      if (!link) return;
      const other = peer === link.hostPeer ? link.clientPeer : link.hostPeer;
      if (frame.type === 'connect.accepted') {
        link.stage = 'accepted';
        sendCtrl(other, 'connect.accepted', { ...p, ...(link.assignments[link.client] ?? {}) });
        return;
      }
      if (frame.type === 'connect.rejected') {
        links.delete(link.id);
        sendCtrl(other, 'connect.rejected', p);
        return;
      }
      if (frame.type === 'relay') state.controlRelayFrames++;
      if (other && !other.ws.closed) other.ws.send(text);
    });

    ws.once('close', () => {
      if (!peer) return;
      const set = peers.get(peer.deviceId);
      set?.delete(peer);
      if (set?.size === 0) peers.delete(peer.deviceId);
      for (const [id, link] of [...links]) {
        if (link.hostPeer === peer || link.clientPeer === peer) {
          links.delete(id);
          const other = link.hostPeer === peer ? link.clientPeer : link.hostPeer;
          sendCtrl(other, 'error', { code: 'CONNECTION_FAILED', message: 'Peer disconnected', connectionId: id, retryable: true });
        }
      }
    });
  });

  return {
    state,
    async start() {
      await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
      state.url = `http://127.0.0.1:${server.address().port}`;
      return state;
    },
    async close() {
      for (const ws of [...sockets]) ws.close(1001, 'shutdown');
      await new Promise(resolve => server.close(resolve));
    },
  };
}

// ── Helper: minimal Noise IK client talking to HostTunnel ───────────────────

async function connectNoiseTestClient(mock, { hostDeviceId, hostIdentityKey, rtcFactory = null }) {
  const clientKey = generateKey();
  const clientDeviceId = uuidV7();
  const tokens = mock.registerRawDevice({
    deviceId: clientDeviceId,
    name: 'Test Phone',
    role: 'client',
    platform: 'dsh-app-android',
    identityKey: toBase64Url(clientKey.publicKey),
    clientVersion: '1.0.0',
  });

  const ws = new WebSocket(`${mock.url.replace(/^http/, 'ws')}/ws/v1/connect`);
  let dataWs = null;
  let rtcPc = null;
  let rtcDc = null;
  const rtcIn = new RtcChunkCodec();
  const rtcOut = new RtcChunkCodec();
  const dshfIn = new DshfCodec();
  const dshfOut = new DshfCodec();
  let noise = null;
  let connectionId = null;
  let viaRtc = false;
  const pending = new Map();
  const events = [];

  const sendCtrl = (type, payload) => ws.send(encodeControlFrame(createControlFrame(type, payload)));

  let readyResolve, readyReject;
  const ready = new Promise((res, rej) => { readyResolve = res; readyReject = rej; });
  let closedResolve;
  const closed = new Promise(res => { closedResolve = res; });

  const onCiphertext = (ct, counter) => {
    if (counter !== null && counter !== noise.counters.receiving) throw new Error('counter mismatch');
    const plain = noise.decrypt(ct);
    const full = dshfIn.decode(plain);
    if (!full) return;
    const msg = decodeRemoteMessage(full);
    if (msg.type === 'rpc.response') {
      pending.get(msg.payload.requestId)?.resolve(msg.payload.result);
      pending.delete(msg.payload.requestId);
    } else if (msg.type === 'rpc.error') {
      pending.get(msg.payload.requestId)?.reject(Object.assign(new Error(msg.payload.message), { code: msg.payload.code }));
      pending.delete(msg.payload.requestId);
    } else if (msg.type === 'event') {
      events.push(msg.payload);
    }
  };

  const offered = rtcFactory
    ? ['transport.lan', 'transport.p2p', 'transport.turn', 'transport.relay', 'transport.relay.attach']
    : ['transport.relay', 'transport.relay.attach'];

  ws.addEventListener('open', () => {
    sendCtrl('hello', {
      role: 'client',
      deviceId: clientDeviceId,
      accessToken: tokens.accessToken,
      protocols: [1],
      capabilities: offered,
    });
  });

  ws.addEventListener('message', async ev => {
    const frame = decodeControlFrame(ev.data);
    const p = frame.payload;
    if (frame.type === 'hello.ack') {
      sendCtrl('connect.request', {
        hostDeviceId,
        preferredTransports: rtcFactory ? ['p2p', 'relay'] : ['relay'],
      });
    } else if (frame.type === 'connect.accepted') {
      connectionId = p.connectionId;
      if (rtcFactory) {
        rtcPc = await rtcFactory({ iceServers: [] });
        rtcDc = rtcPc.createDataChannel('dsh', { ordered: true });
        rtcDc.addEventListener('message', msgEv => {
          const ct = rtcIn.decode(msgEv.data);
          if (ct) onCiphertext(ct, null);
        });
        rtcDc.addEventListener('open', () => {
          viaRtc = true;
          sendCtrl('transport.selected', { connectionId, targetDeviceId: hostDeviceId, transport: 'p2p' });
          noise = new NoiseSession({
            initiator: true,
            privateKey: clientKey.privateKey,
            remotePublicKey: fromBase64Url(hostIdentityKey),
            prologue: createNoisePrologue(connectionId, hostDeviceId, clientDeviceId),
          });
          sendCtrl('secure.handshake', {
            connectionId, targetDeviceId: hostDeviceId, step: 1,
            data: toBase64Url(noise.writeHandshake(Buffer.alloc(0))),
          });
        });
        rtcPc.addEventListener('icecandidate', iceEv => {
          if (iceEv?.candidate) sendCtrl('signal.ice', { connectionId, targetDeviceId: hostDeviceId, candidate: iceEv.candidate });
        });
        const offer = await rtcPc.createOffer();
        await rtcPc.setLocalDescription(offer);
        sendCtrl('signal.offer', { connectionId, targetDeviceId: hostDeviceId, sdp: offer.sdp });
      } else if (p.relayEndpoint && p.relayTicket) {
        dataWs = new WebSocket(p.relayEndpoint);
        await new Promise((res, rej) => {
          dataWs.addEventListener('open', () => {
            dataWs.send(encodeRelayDataFrame(createControlFrame('relay.attach', {
              connectionId, deviceId: clientDeviceId, peerDeviceId: hostDeviceId, ticket: p.relayTicket,
            })));
          });
          dataWs.addEventListener('message', dEv => {
            const df = decodeRelayDataFrame(dEv.data);
            if (df.type === 'relay.ready') res();
            else if (df.type === 'ping') dataWs.send(encodeRelayDataFrame(createControlFrame('pong', df.payload)));
            else if (df.type === 'relay') onCiphertext(fromBase64Url(df.payload.ciphertext), df.payload.counter);
            else if (df.type === 'relay.detach') closedResolve();
          });
          dataWs.addEventListener('error', rej);
        });
        sendCtrl('transport.selected', { connectionId, targetDeviceId: hostDeviceId, transport: 'relay' });
        noise = new NoiseSession({
          initiator: true,
          privateKey: clientKey.privateKey,
          remotePublicKey: fromBase64Url(hostIdentityKey),
          prologue: createNoisePrologue(connectionId, hostDeviceId, clientDeviceId),
        });
        sendCtrl('secure.handshake', {
          connectionId, targetDeviceId: hostDeviceId, step: 1,
          data: toBase64Url(noise.writeHandshake(Buffer.alloc(0))),
        });
      } else {
        sendCtrl('transport.selected', { connectionId, targetDeviceId: hostDeviceId, transport: 'relay' });
        noise = new NoiseSession({
          initiator: true,
          privateKey: clientKey.privateKey,
          remotePublicKey: fromBase64Url(hostIdentityKey),
          prologue: createNoisePrologue(connectionId, hostDeviceId, clientDeviceId),
        });
        sendCtrl('secure.handshake', {
          connectionId, targetDeviceId: hostDeviceId, step: 1,
          data: toBase64Url(noise.writeHandshake(Buffer.alloc(0))),
        });
      }
    } else if (frame.type === 'signal.answer' && rtcPc) {
      await rtcPc.setRemoteDescription({ type: 'answer', sdp: p.sdp });
    } else if (frame.type === 'signal.ice' && rtcPc) {
      await rtcPc.addIceCandidate(p.candidate);
    } else if (frame.type === 'secure.handshake' && p.step === 2) {
      noise.readHandshake(fromBase64Url(p.data));
      readyResolve();
    } else if (frame.type === 'relay' && !dataWs && !viaRtc) {
      onCiphertext(fromBase64Url(p.ciphertext), p.counter);
    } else if (frame.type === 'error') {
      readyReject(Object.assign(new Error(p.message), { code: p.code }));
      closedResolve();
    }
  });
  ws.addEventListener('close', () => closedResolve());

  await ready;

  const sendRawRelay = (counter, ciphertext) => {
    const payload = { connectionId, targetDeviceId: hostDeviceId, counter, ciphertext: toBase64Url(ciphertext) };
    if (dataWs) dataWs.send(encodeRelayDataFrame(createControlFrame('relay', payload)));
    else sendCtrl('relay', payload);
  };

  const rpc = (method, params = {}) => {
    const msg = createRemoteMessage('rpc.request', { method, params });
    const promise = new Promise((resolve, reject) => pending.set(msg.id, { resolve, reject }));
    for (const frag of dshfOut.encode(encodeRemoteMessage(msg))) {
      const counter = noise.counters.sending;
      const sealed = noise.encrypt(frag);
      if (viaRtc) {
        for (const chunk of rtcOut.encode(sealed)) rtcDc.send(chunk);
      } else {
        sendRawRelay(counter, sealed);
      }
    }
    return promise;
  };

  return {
    rpc,
    events,
    sendRawRelay,
    closed,
    close() {
      try { rtcDc?.close(); } catch {}
      try { rtcPc?.close(); } catch {}
      try { dataWs?.close(); } catch {}
      try { ws.close(); } catch {}
    },
  };
}

/** Minimal in-memory mock RTCPeerConnection pair for deterministic WebRTC DataChannel testing. */
function createInMemoryRtcPair() {
  let offerPc = null, answerPc = null;
  function makeDc(label, getPeerDc) {
    const target = new EventTarget();
    const dc = {
      label,
      readyState: 'connecting',
      binaryType: 'arraybuffer',
      addEventListener: target.addEventListener.bind(target),
      removeEventListener: target.removeEventListener.bind(target),
      send(data) {
        const peer = getPeerDc();
        const copy = Buffer.from(data);
        queueMicrotask(() => {
          if (peer && peer.readyState === 'open') peer._dispatch('message', { data: copy });
        });
      },
      close() {
        if (dc.readyState === 'closed') return;
        dc.readyState = 'closed';
        target.dispatchEvent(new Event('close'));
        const peer = getPeerDc();
        if (peer && peer.readyState !== 'closed') {
          peer.readyState = 'closed';
          peer._dispatch('close', {});
        }
      },
      _dispatch(type, detail) {
        const ev = new Event(type);
        Object.assign(ev, detail);
        target.dispatchEvent(ev);
      },
    };
    return dc;
  }

  function makePc(isOfferer) {
    const target = new EventTarget();
    let localDc = null;
    const pc = {
      connectionState: 'new',
      iceConnectionState: 'new',
      addEventListener: target.addEventListener.bind(target),
      removeEventListener: target.removeEventListener.bind(target),
      createDataChannel(label) {
        localDc = makeDc(label, () => answerPc?._dc);
        pc._dc = localDc;
        return localDc;
      },
      async createOffer() { return { type: 'offer', sdp: 'v=0\r\na=mock-offer' }; },
      async createAnswer() { return { type: 'answer', sdp: 'v=0\r\na=mock-answer' }; },
      async setLocalDescription() {
        queueMicrotask(() => {
          const ev = new Event('icecandidate');
          ev.candidate = { candidate: `candidate:1 1 udp 2122260223 127.0.0.1 ${isOfferer ? 50001 : 50002} typ host`, sdpMid: '0', sdpMLineIndex: 0 };
          target.dispatchEvent(ev);
        });
      },
      async setRemoteDescription(desc) {
        if (desc.type === 'answer' && offerPc && answerPc) {
          const hostDc = makeDc(offerPc._dc.label, () => offerPc._dc);
          answerPc._dc = hostDc;
          queueMicrotask(() => {
            const dcEv = new Event('datachannel');
            dcEv.channel = hostDc;
            answerPc._target.dispatchEvent(dcEv);
            hostDc.readyState = 'open';
            offerPc._dc.readyState = 'open';
            hostDc._dispatch('open', {});
            offerPc._dc._dispatch('open', {});
          });
        }
      },
      async addIceCandidate() {},
      close() { pc.connectionState = 'closed'; pc.iceConnectionState = 'closed'; },
      _target: target,
      _dc: null,
    };
    if (isOfferer) offerPc = pc;
    else answerPc = pc;
    return pc;
  }

  return {
    clientFactory: async () => makePc(true),
    hostFactory: async () => makePc(false),
  };
}

async function apiPost(hostUrl, token, path, body) {
  const res = await fetch(new URL(path, hostUrl), {
    method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
  return { status: res.status, body: await res.json() };
}

async function apiGet(hostUrl, token, path) {
  const res = await fetch(new URL(path, hostUrl), {
    headers: token ? { authorization: `Bearer ${token}` } : {},
  });
  return { status: res.status, body: await res.json() };
}

// ── Tests ───────────────────────────────────────────────────────────────────

test('protocol conformance: Noise prologue, DSHF 17-byte framing, and golden pairing proof vectors', () => {
  // 1. Noise prologue byte-exact match with noise_ik.dart
  const prologue = createNoisePrologue('conn-1', 'host-1', 'client-1');
  assert.equal(prologue.toString('utf8'), 'DSH-REMOTE\u0000v=1\u0000connection=conn-1\u0000host=host-1\u0000client=client-1');
  assert.throws(() => createNoisePrologue('', 'h', 'c'));
  assert.throws(() => createNoisePrologue('a\u0000b', 'h', 'c'));

  // 2. DSHF multi-chunk encode/decode exact 17-byte header
  const enc = new DshfCodec();
  const dec = new DshfCodec();
  const small = Buffer.from('hello small');
  assert.deepEqual(enc.encode(small), [small]);
  assert.deepEqual(dec.decode(small), small);

  const big = randomBytes(SECURE_FRAGMENT_CHUNK_BYTES * 2 + 1234);
  const chunks = enc.encode(big);
  assert.equal(chunks.length, 3);
  for (let i = 0; i < chunks.length; i++) {
    assert.equal(chunks[i].subarray(0, 4).toString('ascii'), 'DSHF');
    assert.equal(chunks[i].readUInt8(4), 1);
    assert.equal(chunks[i].readUInt32BE(5), 1);
    assert.equal(chunks[i].readUInt16BE(9), i);
    assert.equal(chunks[i].readUInt16BE(11), 3);
    assert.equal(chunks[i].readUInt32BE(13), big.length);
  }
  assert.equal(dec.decode(chunks[0]), null);
  assert.equal(dec.decode(chunks[1]), null);
  assert.deepEqual(dec.decode(chunks[2]), big);

  // Out-of-order fragment fails closed
  const badChunks = enc.encode(big);
  assert.throws(() => dec.decode(badChunks[1]));

  // Large messages (16 MiB)
  enc.enableLargeMessages();
  assert.equal(enc.maxMessageBytes, LARGE_SECURE_MESSAGE_BYTES);

  // Duplicate JSON key rejected
  assert.throws(() => decodeControlFrame('{"v":1,"v":1,"id":"a","type":"ping","timestamp":1,"payload":{"nonce":"x"}}'));

  // 3. Golden vectors from packages/dsh_remote/test/fixtures/pairing/proof_v1.json
  for (const v of PAIRING_VECTORS.vectors) {
    const key = computePairingProofKey(
      PAIRING_VECTORS.devicePrivateKey,
      PAIRING_VECTORS.serverPublicKey,
      PAIRING_VECTORS.sessionId,
      v.side,
    );
    assert.equal(toBase64Url(key), v.proofKey, `proofKey mismatch for ${v.side} ${v.path}`);
    const proof = computePairingProof(
      PAIRING_VECTORS.devicePrivateKey,
      PAIRING_VECTORS.serverPublicKey,
      PAIRING_VECTORS.sessionId,
      v.path,
      v.body,
      v.side,
    );
    assert.equal(proof, v.proof, `proof mismatch for ${v.side} ${v.path}`);
  }

  // 4. Server URL normalization
  assert.equal(normalizeServerUrl('dsh.r2049.cn/'), 'https://dsh.r2049.cn');
  assert.equal(normalizeServerUrl('http://127.0.0.1:8787/'), 'http://127.0.0.1:8787');
  assert.throws(() => normalizeServerUrl('http://dsh.r2049.cn'));
  assert.throws(() => normalizeServerUrl('https://dsh.r2049.cn/extra'));

  // 5. Protocol clientVersion normalization (>= 0.2.15 so hosted server never treats host as legacy)
  assert.equal(remoteClientVersion('0.1.0'), `${REMOTE_PROTOCOL_CLIENT_VERSION}+dsh-go.0.1.0`);
  assert.equal(remoteClientVersion('0.2.14'), `${REMOTE_PROTOCOL_CLIENT_VERSION}+dsh-go.0.2.14`);
  assert.equal(remoteClientVersion('0.2.15'), '0.2.15');
  assert.equal(remoteClientVersion('1.2.3'), '1.2.3');
  assert.equal(remoteClientVersion(undefined), `${REMOTE_PROTOCOL_CLIENT_VERSION}+dsh-go.0.1.0`);
  assert.equal(remoteClientVersion(''), `${REMOTE_PROTOCOL_CLIENT_VERSION}+dsh-go`);
});

test('password login (+2FA), OAuth QR login, same-key unification, rotation on 409/revocation, and HTTP/SSE secrecy', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer({ require2fa: true });
  await mock.start();
  undo(() => mock.close());

  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-remote-auth-'));
  undo(() => rmSync(dataRoot, { recursive: true, force: true }));
  const host = await startAgentHost({
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: { oauthPollMs: 30, pairingPollMs: 30 },
  });
  undo(() => host.close());
  const url = new URL(host.url), token = url.searchParams.get('token');

  // Unauthenticated request refused
  assert.equal((await apiGet(url, null, '/dsh-go/v1/remote-account')).status, 401);

  // Providers check
  const prov = await apiPost(url, token, '/dsh-go/v1/remote-account', { action: 'providers', serverUrl: mock.state.url });
  assert.equal(prov.status, 200);
  assert.equal(prov.body.supportsPairing, true);
  assert.equal(prov.body.providers[0].id, 'github');

  // Password login with 2FA challenge
  const step1 = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
  });
  assert.equal(step1.status, 200);
  assert.equal(step1.body.needs2fa, true);
  assert.ok(step1.body.challengeToken);

  // Verify 2FA completes login using hosted wire `{ challenge, code }`
  const step2 = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'login-2fa', challengeToken: step1.body.challengeToken, code: '654321',
  });
  assert.equal(step2.status, 200);
  assert.equal(mock.state.lastTwoFaBody?.challenge, step1.body.challengeToken);
  assert.equal(mock.state.lastTwoFaBody?.code, '654321');
  assert.equal(step2.body.signedIn, true);
  assert.equal(step2.body.account, 'alice@example.test');
  assert.equal(step2.body.hostOnly, false);
  // Legacy `{ requires2fa, challengeToken }` response is also accepted by RemoteServerApi
  mock.state.twoFaWireMode = 'legacy';
  const legacyChallenge = await new RemoteServerApi(mock.state.url).loginWithPassword('alice@example.test', 'secret-password-99');
  assert.equal(legacyChallenge.kind, '2fa');
  assert.ok(legacyChallenge.challengeToken);
  mock.state.twoFaWireMode = 'hosted';
  // Same-key identity unification: hostIdentityKey === gateway.key.publicKey!
  const gwPub = toBase64Url(host.gateway.key.publicKey);
  assert.equal(step2.body.hostIdentityKey, gwPub);
  assert.equal(step2.body.gatewayId, host.gateway.id);
  await until(async () => (await apiGet(url, token, '/dsh-go/v1/remote-account')).body.status === 'connected');

  // Companion client registered via register-owned-role with distinct deviceId & key and modern clientVersion!
  const regDevices = [...mock.state.devices.values()].map(d => d.descriptor);
  const hostDev = regDevices.find(d => d.role === 'host');
  const clientDev = regDevices.find(d => d.role === 'client');
  assert.ok(hostDev && clientDev);
  assert.equal(hostDev.identityKey, gwPub);
  assert.ok(hostDev.clientVersion.startsWith(REMOTE_PROTOCOL_CLIENT_VERSION), `host clientVersion=${hostDev.clientVersion}`);
  assert.ok(clientDev.clientVersion.startsWith(REMOTE_PROTOCOL_CLIENT_VERSION), `client clientVersion=${clientDev.clientVersion}`);
  assert.notEqual(clientDev.deviceId, hostDev.deviceId);
  assert.notEqual(clientDev.identityKey, hostDev.identityKey);

  // HTTP GET secrecy: ZERO tokens/privateKey/password anywhere in JSON!
  const getRes = await apiGet(url, token, '/dsh-go/v1/remote-account');
  const serialized = JSON.stringify(getRes.body);
  assert.equal(serialized.includes('accessToken'), false);
  assert.equal(serialized.includes('refreshToken'), false);
  assert.equal(serialized.includes('privateKey'), false);
  assert.equal(serialized.includes('secret-password-99'), false);
  assert.equal(serialized.includes('acc-'), false);
  assert.equal(serialized.includes('ref-'), false);

  // Logout, then test 409 PEER_IDENTITY_MISMATCH triggers automatic host key rotation while keeping gatewayId!
  await apiPost(url, token, '/dsh-go/v1/remote-account', { action: 'logout' });
  mock.state.require2fa = false;
  mock.state.rejectRegisterOnce = { status: 409, code: 'PEER_IDENTITY_MISMATCH' };
  const rotated = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99',
  });
  assert.equal(rotated.status, 200);
  assert.equal(rotated.body.signedIn, true);
  assert.notEqual(rotated.body.hostIdentityKey, gwPub, 'must rotate X25519 key on 409 PEER_IDENTITY_MISMATCH');
  assert.equal(rotated.body.gatewayId, host.gateway.id, 'gatewayId remains unchanged after key rotation');

  // OAuth QR login + SSE stream verification
  await apiPost(url, token, '/dsh-go/v1/remote-account', { action: 'logout' });
  const sseChunks = [];
  const sseAc = new AbortController();
  const sseRes = await fetch(new URL('/dsh-go/v1/remote-account?watch=1', url), {
    headers: { authorization: `Bearer ${token}` },
    signal: sseAc.signal,
  });
  const sseReader = sseRes.body.getReader();
  const ssePump = (async () => {
    const dec = new TextDecoder();
    try {
      while (true) {
        const { done, value } = await sseReader.read();
        if (done) break;
        for (const line of dec.decode(value).split('\n')) {
          if (line.startsWith('data: ')) sseChunks.push(JSON.parse(line.slice(6)));
        }
      }
    } catch { /* aborted */ }
  })();

  const oauthStart = await apiPost(url, token, '/dsh-go/v1/remote-account', { action: 'oauth-start', providerId: 'github' });
  assert.equal(oauthStart.status, 200);
  assert.ok(oauthStart.body.oauth?.loginUrl);
  const qrId = oauthStart.body.oauth.loginUrl.split('/').at(-1);
  mock.state.approveQr(qrId);
  await until(() => sseChunks.some(s => s.signedIn && s.provider === 'github' && s.status === 'connected'));
  sseAc.abort();
  await ssePump;
  assert.equal(JSON.stringify(sseChunks).includes('acc-'), false, 'SSE must never leak tokens');
});

test('dsh-pairing-v1 host flow: pair-start -> phone claim -> 8-digit confirm -> hostOnly online', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer();
  await mock.start();
  undo(() => mock.close());

  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-remote-pair-'));
  undo(() => rmSync(dataRoot, { recursive: true, force: true }));
  const host = await startAgentHost({
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: { pairingPollMs: 25 },
  });
  undo(() => host.close());
  const url = new URL(host.url), token = url.searchParams.get('token');

  const started = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'pair-start', serverUrl: mock.state.url,
  });
  assert.equal(started.status, 200);
  assert.ok(started.body.pairing.qrText.startsWith(`${mock.state.url}/pair#v1.`));
  assert.equal(started.body.pairing.fingerprint, pairingFingerprint(host.gateway.key.publicKey));
  assert.equal(started.body.pairing.status, 'created');

  // Phone scans & claims
  const { verificationCode } = mock.state.claimPairing(started.body.pairing.qrText, {
    mobileName: 'Pixel 9 Pro',
    verificationCode: '00123456',
  });
  await until(async () => {
    const s = (await apiGet(url, token, '/dsh-go/v1/remote-account')).body;
    return s.pairing?.status === 'claimed' && s.pairing?.mobileName === 'Pixel 9 Pro';
  });

  // Host submits 8-digit verification code: transient 503 retry must reuse identical submissionId!
  mock.state.failConfirmOnce = true;
  const firstTry = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'pair-confirm', code: verificationCode,
  });
  assert.equal(firstTry.status, 503);
  const confirmed = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'pair-confirm', code: verificationCode,
  });
  assert.equal(confirmed.status, 200);
  assert.equal(mock.state.confirmSubmissions.length, 2);
  assert.ok(mock.state.confirmSubmissions[0]);
  assert.equal(mock.state.confirmSubmissions[0], mock.state.confirmSubmissions[1], 'confirm retry must reuse submissionId');
  const pairedSession = [...mock.state.pairingSessions.values()][0];
  assert.ok(pairedSession.host.clientVersion.startsWith(REMOTE_PROTOCOL_CLIENT_VERSION));
  assert.equal(confirmed.body.signedIn, true);
  assert.equal(confirmed.body.hostOnly, true);
  assert.equal(confirmed.body.provider, 'pairing');
  assert.equal(confirmed.body.pairing, null);
  await until(async () => (await apiGet(url, token, '/dsh-go/v1/remote-account')).body.status === 'connected');
});

for (const mode of ['control-relay', 'relay-attach', 'webrtc']) {
  test(`Noise IK tunnel (${mode}): describe (agents-only), synthetic $events, agentBackends/{call,watch,image}, replay fail-closed`, TIMEOUT, async t => {
    const undo = cleanup(t);
    const mock = createMockRemoteServer({
      relayAttach: mode === 'relay-attach',
      webrtc: mode === 'webrtc',
    });
    await mock.start();
    undo(() => mock.close());

    const rtcPair = mode === 'webrtc' ? createInMemoryRtcPair() : null;
    const dataRoot = mkdtempSync(join(tmpdir(), `agent-remote-tunnel-${mode}-`));
    undo(() => rmSync(dataRoot, { recursive: true, force: true }));

    let emitSession;
    const imageBytes = Buffer.from([0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4]);
    const mockSession = {
      ref: { backendId: 'claude', sessionId: 's-remote-1' },
      cwd: dataRoot,
      status: 'idle',
      capabilities: {},
      history: async () => [{
        type: 'user.message', id: 'u1', text: 'hi remote', source: 'user',
        images: [{ id: 'img-1', width: 2, height: 2, mediaType: 'image/png', bytes: imageBytes.length, read: async () => imageBytes }],
      }],
      submit: async input => {
        emitSession?.([{ type: 'user.message', id: input.clientMessageId, text: input.text, source: 'user' }]);
        return { accepted: true };
      },
      subscribe(listener) { emitSession = listener; return () => {}; },
      dispose: async () => {},
    };
    const host = await startAgentHost({
      dataRoot,
      gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
      remote: rtcPair ? { rtcFactory: rtcPair.hostFactory, env: { ...process.env, DSH_GO_P2P: '1', DSH_GO_STUN_URLS: '' } } : {},
      hub: {
        load: async () => ({
          claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: true }), open: async () => mockSession },
          codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
          ACP_PRESETS: [],
          createAcpBackend: spec => ({ id: `acp:${spec.key}`, descriptor: { label: spec.label }, detect: async () => ({ installed: false }) }),
        }),
      },
    });
    undo(() => host.close());
    const url = new URL(host.url), token = url.searchParams.get('token');

    const login = await apiPost(url, token, '/dsh-go/v1/remote-account', {
      action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
    });
    assert.equal(login.body.signedIn, true);
    await until(async () => (await apiGet(url, token, '/dsh-go/v1/remote-account')).body.status === 'connected');

    const client = await connectNoiseTestClient(mock.state, {
      hostDeviceId: login.body.hostDeviceId,
      hostIdentityKey: login.body.hostIdentityKey,
      rtcFactory: rtcPair?.clientFactory ?? null,
    });
    undo(() => client.close());

    // 1. harness.transport.describe (agents-only, no DSH)
    const desc = await client.rpc('harness.transport.describe', {});
    assert.equal(desc.hasDsh, false);
    assert.equal(desc.harnessVersion, null);
    assert.equal(desc.gatewayId, host.gateway.id);
    assert.ok(desc.capabilities.includes('harness.remote.v3'));
    assert.ok(desc.capabilities.includes('agent.backends.v1'));
    assert.ok(desc.capabilities.includes('dsh.go.agents.v1'));
    assert.ok(desc.capabilities.includes('dshgo.agents-only.v1'));

    // 2. Synthetic $events ready frame
    const evStreamId = uuidV7();
    await client.rpc('harness.remote.stream.open', { streamId: evStreamId, endpoint: '$events', payload: { args: {} } });
    await until(() => client.events.some(e => e.event === 'harness.remote.frame' && e.data.streamId === evStreamId));
    const readyEv = client.events.find(e => e.event === 'harness.remote.frame' && e.data.streamId === evStreamId);
    assert.equal(readyEv.data.hasValue, true);
    assert.equal(readyEv.data.value.type, 'ready');
    assert.equal(readyEv.data.value.generation, 1);

    // 3. Non-agent endpoint returns DSH_NOT_AVAILABLE cleanly
    const noDsh = await client.rpc('harness.remote.call', {
      endpoint: 'session/list', payload: { args: { _request: {} } },
    });
    assert.equal(noDsh.ok, false);
    assert.equal(noDsh.error.code, 'DSH_NOT_AVAILABLE');

    // 4. agentBackends/call (list + open + submit), watch, and image
    const listed = await client.rpc('harness.remote.call', {
      endpoint: 'agentBackends/call', payload: { args: { request: { op: 'list' } } },
    });
    assert.equal(listed.ok, true);
    assert.equal(listed.value.ok, true);
    assert.equal(listed.value.result.backends.find(b => b.id === 'claude').installed, true);

    const opened = await client.rpc('harness.remote.call', {
      endpoint: 'agentBackends/call',
      payload: { args: { request: { op: 'open', backend: 'claude', target: { kind: 'resume', sessionId: 's-remote-1', cwd: dataRoot } } } },
    });
    assert.equal(opened.ok, true);
    assert.equal(opened.value.ok, true);
    const key = opened.value.result.key;

    const watchId = uuidV7();
    await client.rpc('harness.remote.stream.open', {
      streamId: watchId, endpoint: 'agentBackends/watch', payload: { args: { request: { key } } },
    });
    await until(() => client.events.some(e => e.event === 'harness.remote.frame' && e.data.streamId === watchId && e.data.value?.op === 'attached'));

    const subRes = await client.rpc('harness.remote.call', {
      endpoint: 'agentBackends/call',
      payload: { args: { request: { op: 'submit', key, input: { text: 'ping', clientMessageId: 'msg-1' } } } },
    });
    assert.equal(subRes.value.ok, true);
    await until(() => client.events.some(e => e.event === 'harness.remote.frame' && e.data.streamId === watchId && e.data.value?.op === 'events'));

    const imgRes = await client.rpc('harness.remote.call', {
      endpoint: 'agentBackends/image', payload: { args: { request: { key, id: 'img-1' } } },
    });
    assert.equal(imgRes.ok, true);
    assert.deepEqual(Buffer.from(imgRes.value.base64, 'base64'), imageBytes);

    if (mode === 'relay-attach') {
      assert.ok(mock.state.relayAttaches >= 2, 'both host and client must attach to relay data WS');
      assert.ok(mock.state.relayDataFrames > 0, 'ciphertext must flow on relay data WS');
    }

    // 5. Strict counter replay protection on relay modes (replaying counter 0 fails closed!)
    if (mode !== 'webrtc') {
      client.sendRawRelay(0, Buffer.alloc(32, 7));
      if (mode === 'relay-attach') {
        await Promise.race([
          client.closed,
          sleep(2000).then(() => { throw new Error('expected host to detach relay data socket on replay'); }),
        ]);
      } else {
        await sleep(60);
        const raced = await Promise.race([
          client.rpc('harness.transport.describe', {}).then(() => 'answered'),
          sleep(150).then(() => 'dropped'),
        ]);
        assert.equal(raced, 'dropped', 'replayed client connection must be dropped fail-closed');
      }
      assert.equal(host.remote.state().status, 'connected', 'Host Control WS stays online after dropping one bad client');
    }
  });
}

test('multi-host concurrent Hive across Remote tunnels (A -> B & C simultaneously) with allowedFeed fence and CLI', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer({ relayAttach: true });
  await mock.start();
  undo(() => mock.close());

  const makeHost = async name => {
    const dataRoot = mkdtempSync(join(tmpdir(), `agent-remote-hive-${name}-`));
    undo(() => rmSync(dataRoot, { recursive: true, force: true }));
    const h = await startAgentHost({
      dataRoot,
      gateway: { name, listen: { host: '127.0.0.1', discoveryPort: null } },
    });
    undo(() => h.close());
    const url = new URL(h.url), token = url.searchParams.get('token');
    const login = await apiPost(url, token, '/dsh-go/v1/remote-account', {
      action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
    });
    assert.equal(login.body.signedIn, true);
    await until(async () => (await apiGet(url, token, '/dsh-go/v1/remote-account')).body.status === 'connected');
    return { name, dataRoot, host: h, url, token, hostDeviceId: login.body.hostDeviceId };
  };

  const [a, b, c] = await Promise.all([makeHost('comp-a'), makeHost('comp-b'), makeHost('comp-c')]);

  // Publish public Hive feeds AND private session feeds on A, B, and C.
  b.host.hub.node.feed('hive').append({ here: { id: 'b', name: 'Comp B' } });
  b.host.hub.node.feed('talk').append({ from: 'b', text: 'hello from B' });
  b.host.hub.node.feed('s/claude/private-b').append({ type: 'user.message', text: 'B secret' });

  c.host.hub.node.feed('hive').append({ here: { id: 'c', name: 'Comp C' } });
  c.host.hub.node.feed('t/room-c').append({ open: { title: 'Room C' } });

  a.host.hub.node.feed('hive').append({ here: { id: 'a', name: 'Comp A' } });
  a.host.hub.node.feed('s/claude/private-a').append({ type: 'user.message', text: 'A secret' });

  // Refresh hosts on A: must list B and C (excluding A itself) with fingerprints!
  const refreshed = await apiPost(a.url, a.token, '/dsh-go/v1/remote-account', { action: 'refresh-hosts' });
  assert.equal(refreshed.status, 200);
  assert.equal(refreshed.body.hosts.length, 2);
  const hostB = refreshed.body.hosts.find(h => h.id === b.hostDeviceId);
  const hostC = refreshed.body.hosts.find(h => h.id === c.hostDeviceId);
  assert.equal(hostB.online, true);
  assert.equal(hostB.fingerprint, formatFingerprint(identityFingerprint(b.host.gateway.key.publicKey)));
  assert.equal(hostC.online, true);

  // Connect A -> B AND A -> C CONCURRENTLY!
  const connB = await apiPost(a.url, a.token, '/dsh-go/v1/remote-account', { action: 'connect-host', hostId: b.hostDeviceId });
  assert.equal(connB.status, 200);
  const connC = await apiPost(a.url, a.token, '/dsh-go/v1/remote-account', { action: 'connect-host', hostId: c.hostDeviceId });
  assert.equal(connC.status, 200);
  assert.deepEqual(new Set(connC.body.connectedHostIds), new Set([b.hostDeviceId, c.hostDeviceId]));
  assert.equal(connC.body.hosts.every(h => h.connected), true);

  // Real Hive frames flow across BOTH tunnels simultaneously!
  const seenB = [], seenC = [], seenAonB = [];
  let privateBBlocked = false, privateABlocked = false;
  const privateBEntries = [], privateAEntries = [];
  a.host.hub.node.subscribe(`${b.host.hub.node.id}/talk`, {}, entries => seenB.push(...entries.map(([, body]) => body)));
  a.host.hub.node.subscribe(`${c.host.hub.node.id}/t/room-c`, {}, entries => seenC.push(...entries.map(([, body]) => body)));
  b.host.hub.node.subscribe(`${a.host.hub.node.id}/hive`, {}, entries => seenAonB.push(...entries.map(([, body]) => body)));

  // Private chats MUST be blocked in BOTH directions by allowedFeed!
  a.host.hub.node.subscribe(`${b.host.hub.node.id}/s/claude/private-b`, {}, e => privateBEntries.push(...e), {
    onGone: () => { privateBBlocked = true; },
  });
  b.host.hub.node.subscribe(`${a.host.hub.node.id}/s/claude/private-a`, {}, e => privateAEntries.push(...e), {
    onGone: () => { privateABlocked = true; },
  });

  await until(() => seenB.length > 0 && seenC.length > 0 && seenAonB.length > 0 && privateBBlocked && privateABlocked);
  assert.equal(seenB[0].text, 'hello from B');
  assert.equal(seenC[0].open.title, 'Room C');
  assert.equal(seenAonB.some(e => e.here?.id === 'a'), true);
  assert.deepEqual(privateBEntries, []);
  assert.deepEqual(privateAEntries, []);

  // CLI remote subcommands against live A!
  const cliJson = async (...args) => {
    const { stdout } = await execFileAsync(process.execPath, [CLI, 'remote', ...args, '--data', a.dataRoot, '--json'], { timeout: 10_000 });
    return JSON.parse(stdout);
  };
  const cliStatus = await cliJson('status');
  assert.equal(cliStatus.signedIn, true);
  assert.equal(cliStatus.connectedHostIds.length, 2);

  const cliHosts = await cliJson('hosts');
  assert.equal(cliHosts.length, 2);

  // Disconnect ONLY B via CLI -> C remains connected!
  const afterDiscB = await cliJson('disconnect', b.hostDeviceId);
  assert.deepEqual(afterDiscB.connectedHostIds, [c.hostDeviceId]);
  assert.equal(afterDiscB.connectedHostId, c.hostDeviceId);

  // Disconnect all via CLI
  const afterDiscAll = await cliJson('disconnect');
  assert.deepEqual(afterDiscAll.connectedHostIds, []);
  assert.equal(afterDiscAll.connectedHostId, null);

  // Logout via CLI
  const afterLogout = await cliJson('logout');
  assert.equal(afterLogout.signedIn, false);
});

test('single-flight token refresh on TOKEN_EXPIRED and auto-reconnect on host restart', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer();
  await mock.start();
  undo(() => mock.close());

  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-remote-refresh-'));
  undo(() => rmSync(dataRoot, { recursive: true, force: true }));

  const host1 = await startAgentHost({
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
  });
  const url1 = new URL(host1.url), token1 = url1.searchParams.get('token');
  await apiPost(url1, token1, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
  });
  await until(async () => (await apiGet(url1, token1, '/dsh-go/v1/remote-account')).body.status === 'connected');
  await host1.close();

  // Expire access tokens on server before host2 restarts from persisted account.json!
  mock.state.expireAccessTokens();
  const host2 = await startAgentHost({
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
  });
  undo(() => host2.close());
  const url2 = new URL(host2.url), token2 = url2.searchParams.get('token');

  // Host2 auto-restores account.json, hits TOKEN_EXPIRED on hello, refreshes once, and connects!
  await until(async () => (await apiGet(url2, token2, '/dsh-go/v1/remote-account')).body.status === 'connected');
  assert.equal(mock.state.refreshCount, 1);
  assert.equal((await apiGet(url2, token2, '/dsh-go/v1/remote-account')).body.account, 'alice@example.test');
});

test('ClientHivePool falls back from { node, hiveOnly: true } to { node } on strict upstream plugin host while keeping local allowedFeed fence', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer();
  await mock.start();
  undo(() => mock.close());

  // Register a strict upstream plugin Host peer that rejects `hiveOnly` on `agentBackends/watch`.
  const strictKey = generateKey();
  const strictDeviceId = uuidV7();
  const strictTokens = mock.state.registerRawDevice({
    deviceId: strictDeviceId,
    name: 'Strict Upstream Host',
    role: 'host',
    platform: 'linux',
    identityKey: toBase64Url(strictKey.publicKey),
    clientVersion: '0.6.12',
  });
  const watchRequests = [];
  const receivedFrames = [];

  const strictWs = new WebSocket(`${mock.state.url.replace(/^http/, 'ws')}/ws/v1/connect`);
  undo(() => { try { strictWs.close(); } catch {} });
  let strictReady;
  const strictOnline = new Promise(resolve => { strictReady = resolve; });
  const sendCtrl = (type, payload) => strictWs.send(encodeControlFrame(createControlFrame(type, payload)));
  let conn = null;

  strictWs.addEventListener('open', () => {
    sendCtrl('hello', {
      accessToken: strictTokens.accessToken,
      deviceId: strictDeviceId,
      role: 'host',
      protocols: [1],
      clientVersion: '0.6.12',
      capabilities: ['transport.relay.v1'],
    });
  });
  strictWs.addEventListener('message', ev => {
    const frame = decodeControlFrame(String(ev.data));
    const p = frame.payload ?? {};
    if (frame.type === 'hello.ack') {
      strictReady();
      return;
    }
    if (frame.type === 'connect.incoming') {
      conn = {
        id: p.connectionId,
        clientDeviceId: p.clientDeviceId,
        noise: new NoiseSession({
          initiator: false,
          privateKey: strictKey.privateKey,
          prologue: createNoisePrologue(p.connectionId, strictDeviceId, p.clientDeviceId),
        }),
        dshfIn: new DshfCodec(),
        dshfOut: new DshfCodec(),
      };
      sendCtrl('connect.accepted', { connectionId: p.connectionId });
      return;
    }
    if (frame.type === 'secure.handshake' && conn && p.connectionId === conn.id && p.step === 1) {
      conn.noise.readHandshake(fromBase64Url(p.data));
      const reply = conn.noise.writeHandshake(Buffer.alloc(0));
      sendCtrl('secure.handshake', {
        connectionId: conn.id,
        targetDeviceId: conn.clientDeviceId,
        step: 2,
        data: toBase64Url(reply),
      });
      return;
    }
    if (frame.type === 'relay' && conn && p.connectionId === conn.id) {
      const sendCipher = bytes => {
        const counter = conn.noise.counters.sending;
        const sealed = conn.noise.encrypt(bytes);
        sendCtrl('relay', { connectionId: conn.id, targetDeviceId: conn.clientDeviceId, counter, ciphertext: toBase64Url(sealed) });
      };
      const sendMsg = msg => {
        for (const frag of conn.dshfOut.encode(encodeRemoteMessage(msg))) sendCipher(frag);
      };
      const ct = fromBase64Url(p.ciphertext);
      const plain = conn.noise.decrypt(ct);
      const full = conn.dshfIn.decode(plain);
      if (!full) return;
      const msg = decodeRemoteMessage(full);
      if (msg.type !== 'rpc.request') return;
      const { method, params } = msg.payload;
      if (method === 'harness.transport.describe') {
        sendMsg(createRemoteMessage('rpc.response', {
          requestId: msg.id,
          result: { v: 1, capabilities: ['harness.remote.v3'] },
        }));
      } else if (method === 'harness.remote.stream.open' && params.endpoint === 'agentBackends/watch') {
        const reqObj = params.payload?.args?.request;
        watchRequests.push(reqObj);
        if (reqObj && 'hiveOnly' in reqObj) {
          sendMsg(createRemoteMessage('rpc.error', {
            requestId: msg.id,
            code: 'INVALID_PARAMS',
            message: 'unrecognized_keys: hiveOnly',
          }));
          return;
        }
        sendMsg(createRemoteMessage('rpc.response', {
          requestId: msg.id,
          result: { streamId: params.streamId },
        }));
        sendMsg(createRemoteMessage('event', {
          event: 'harness.remote.frame',
          data: { streamId: params.streamId, hasValue: true, value: { node: 'strict-peer-node' } },
        }));
        sendMsg(createRemoteMessage('event', {
          event: 'harness.remote.frame',
          data: { streamId: params.streamId, hasValue: true, value: { frames: [['open', 7, 's/claude/private-a']] } },
        }));
      } else if (method === 'harness.remote.call' && params.endpoint === 'agentBackends/call') {
        const frames = params.payload?.args?.request?.frames ?? [];
        receivedFrames.push(...frames);
        sendMsg(createRemoteMessage('rpc.response', { requestId: msg.id, result: { ok: true } }));
      }
    }
  });
  await strictOnline;

  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-remote-strict-hive-'));
  undo(() => rmSync(dataRoot, { recursive: true, force: true }));
  const hostA = await startAgentHost({
    dataRoot,
    gateway: { name: 'comp-a', listen: { host: '127.0.0.1', discoveryPort: null } },
  });
  undo(() => hostA.close());
  const url = new URL(hostA.url), token = url.searchParams.get('token');
  await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
  });
  await until(async () => (await apiGet(url, token, '/dsh-go/v1/remote-account')).body.status === 'connected');

  const connected = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'connect-host', hostId: strictDeviceId,
  });
  assert.equal(connected.status, 200);
  assert.deepEqual(connected.body.connectedHostIds, [strictDeviceId]);
  assert.equal(watchRequests.length, 2, 'must try hiveOnly:true first, then fall back to { node }');
  assert.equal(watchRequests[0].hiveOnly, true);
  assert.equal('hiveOnly' in watchRequests[1], false);

  // Even without server-side hiveOnly, local allowedFeed fence must reject private s/* opens!
  await until(() => receivedFrames.some(f => Array.isArray(f) && f[0] === 'data' && f[1] === 7 && f[2] === null));
});

async function unusedLoopbackPort() {
  const probe = http.createServer();
  await new Promise(resolve => probe.listen(0, '127.0.0.1', resolve));
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  return port;
}

test('PeerHiveTunnel emits zero unhandledRejection on unreachable WS, connect.rejected, and openWatch failure', TIMEOUT, async t => {
  const undo = cleanup(t);
  const unhandled = [];
  const onUnhandled = err => unhandled.push(err);
  process.on('unhandledRejection', onUnhandled);
  undo(() => process.off('unhandledRejection', onUnhandled));

  const clientIdentity = { deviceId: uuidV7(), ...generateKey() };
  const hostKey = generateKey();
  const hostId = uuidV7();
  const hostPub = toBase64Url(hostKey.publicKey);
  const hub = { node: new Node('local-node') };

  // 1. Unreachable control WebSocket port
  const closedPort = await unusedLoopbackPort();
  const unreachableTunnel = new PeerHiveTunnel({
    api: {
      getDeviceDescriptor: async () => ({
        deviceId: hostId, role: 'host', name: 'Down', identityKey: hostPub, online: true,
      }),
      discoverHostGateway: async () => `http://127.0.0.1:${closedPort}`,
    },
    clientIdentity,
    getClientAccessToken: async () => 'tok-1',
    hub,
    hostId,
    timeoutMs: 3000,
  });
  await assert.rejects(unreachableTunnel.connect(), { code: 'CONNECTION_FAILED' });

  // 2. Server responds with connect.rejected after hello.ack
  const rejectServer = http.createServer();
  const rejectSockets = new Set();
  rejectServer.on('upgrade', (req, socket, head) => {
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    rejectSockets.add(ws);
    ws.once('close', () => rejectSockets.delete(ws));
    ws.on('message', text => {
      const frame = decodeControlFrame(text);
      if (frame.type === 'hello') {
        ws.send(encodeControlFrame(createControlFrame('hello.ack', {
          protocol: 1, serverVersion: 'mock/1', connectionSessionId: uuidV7(),
          heartbeatIntervalMs: 25_000, maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES,
          maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES, capabilities: ['transport.relay'], webrtcEnabled: false,
        })));
      } else if (frame.type === 'connect.request') {
        ws.send(encodeControlFrame(createControlFrame('connect.rejected', {
          connectionId: uuidV7(), code: 'CONNECTION_REJECTED', message: 'Host refused peer',
        })));
      }
    });
  });
  await new Promise(resolve => rejectServer.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...rejectSockets]) s.close(1001, 'bye');
    await new Promise(resolve => rejectServer.close(resolve));
  });
  const rejectUrl = `http://127.0.0.1:${rejectServer.address().port}`;
  const rejectedTunnel = new PeerHiveTunnel({
    api: {
      getDeviceDescriptor: async () => ({
        deviceId: hostId, role: 'host', name: 'Rejecting', identityKey: hostPub, online: true,
      }),
      discoverHostGateway: async () => rejectUrl,
    },
    clientIdentity,
    getClientAccessToken: async () => 'tok-1',
    hub,
    hostId,
    timeoutMs: 3000,
  });
  await assert.rejects(rejectedTunnel.connect(), { code: 'CONNECTION_REJECTED' });

  // 3. Handshake + describe succeed, then agentBackends/watch stream.open returns rpc.error
  const watchFailServer = http.createServer();
  const watchSockets = new Set();
  watchFailServer.on('upgrade', (req, socket, head) => {
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    watchSockets.add(ws);
    ws.once('close', () => watchSockets.delete(ws));
    let connId = null;
    let noise = null;
    const dshfIn = new DshfCodec();
    const dshfOut = new DshfCodec();
    const sendCtrl = (type, payload) => ws.send(encodeControlFrame(createControlFrame(type, payload)));
    const sendMsg = msg => {
      for (const frag of dshfOut.encode(encodeRemoteMessage(msg))) {
        const counter = noise.counters.sending;
        const sealed = noise.encrypt(frag);
        sendCtrl('relay', { connectionId: connId, targetDeviceId: clientIdentity.deviceId, counter, ciphertext: toBase64Url(sealed) });
      }
    };
    ws.on('message', text => {
      const frame = decodeControlFrame(text);
      const p = frame.payload ?? {};
      if (frame.type === 'hello') {
        sendCtrl('hello.ack', {
          protocol: 1, serverVersion: 'mock/1', connectionSessionId: uuidV7(),
          heartbeatIntervalMs: 25_000, maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES,
          maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES, capabilities: ['transport.relay'], webrtcEnabled: false,
        });
      } else if (frame.type === 'connect.request') {
        connId = uuidV7();
        noise = new NoiseSession({
          initiator: false,
          privateKey: hostKey.privateKey,
          prologue: createNoisePrologue(connId, hostId, clientIdentity.deviceId),
        });
        sendCtrl('connect.accepted', { connectionId: connId });
      } else if (frame.type === 'secure.handshake' && p.step === 1) {
        noise.readHandshake(fromBase64Url(p.data));
        sendCtrl('secure.handshake', {
          connectionId: connId, targetDeviceId: clientIdentity.deviceId, step: 2,
          data: toBase64Url(noise.writeHandshake(Buffer.alloc(0))),
        });
      } else if (frame.type === 'relay') {
        const full = dshfIn.decode(noise.decrypt(fromBase64Url(p.ciphertext)));
        if (!full) return;
        const msg = decodeRemoteMessage(full);
        if (msg.type !== 'rpc.request') return;
        if (msg.payload.method === 'harness.transport.describe') {
          sendMsg(createRemoteMessage('rpc.response', {
            requestId: msg.id,
            result: { capabilities: ['harness.remote.v3', 'agent.backends.v1'] },
          }));
        } else if (msg.payload.method === 'harness.remote.stream.open') {
          sendMsg(createRemoteMessage('rpc.error', {
            requestId: msg.id,
            code: 'INTERNAL_ERROR',
            message: 'watch stream refused',
          }));
        }
      }
    });
  });
  await new Promise(resolve => watchFailServer.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...watchSockets]) s.close(1001, 'bye');
    await new Promise(resolve => watchFailServer.close(resolve));
  });
  const watchFailUrl = `http://127.0.0.1:${watchFailServer.address().port}`;
  const watchFailTunnel = new PeerHiveTunnel({
    api: {
      getDeviceDescriptor: async () => ({
        deviceId: hostId, role: 'host', name: 'WatchFail', identityKey: hostPub, online: true,
      }),
      discoverHostGateway: async () => watchFailUrl,
    },
    clientIdentity,
    getClientAccessToken: async () => 'tok-1',
    hub,
    hostId,
    timeoutMs: 3000,
  });
  await assert.rejects(watchFailTunnel.connect(), { code: 'INTERNAL_ERROR' });

  await sleep(60);
  assert.deepEqual(unhandled, [], `unexpected unhandled rejections: ${unhandled.map(e => e?.message ?? e)}`);
});

test('ClientHivePool.disconnect/close and RemoteManager.logout abort in-flight peer connect without leaking tunnels or pins', TIMEOUT, async t => {
  const undo = cleanup(t);
  const clientIdentity = { deviceId: uuidV7(), ...generateKey() };
  const hostId = uuidV7();
  const hostPub = toBase64Url(generateKey().publicKey);
  const hub = { node: new Node('pool-node') };

  // 1. disconnect(hostId) while getDeviceDescriptor is suspended
  const pool1 = new ClientHivePool();
  undo(() => pool1.close());
  const descGate = Promise.withResolvers();
  let pins1 = 0;
  const connectP1 = pool1.connect({
    api: {
      getDeviceDescriptor: () => descGate.promise,
      discoverHostGateway: async () => 'http://127.0.0.1:1',
    },
    clientIdentity,
    getClientAccessToken: async () => 'tok',
    hub,
    hostId,
    onPin: () => { pins1++; },
  });
  await sleep(10);
  assert.equal(pool1.disconnect(hostId), true, 'disconnect must abort in-flight #connecting entry');
  descGate.resolve({ deviceId: hostId, role: 'host', name: 'Peer', identityKey: hostPub, online: true });
  await assert.rejects(connectP1, { code: 'TRANSPORT_CLOSED' });
  assert.equal(pool1.has(hostId), false);
  assert.deepEqual(pool1.connectedHostIds, []);
  assert.equal(pins1, 0);

  // 2. pool.close() while WS connect.request is held open
  const holdServer = http.createServer();
  const holdSockets = new Set();
  const sawConnectReq = Promise.withResolvers();
  holdServer.on('upgrade', (req, socket, head) => {
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    holdSockets.add(ws);
    ws.once('close', () => holdSockets.delete(ws));
    ws.on('message', text => {
      const frame = decodeControlFrame(text);
      if (frame.type === 'hello') {
        ws.send(encodeControlFrame(createControlFrame('hello.ack', {
          protocol: 1, serverVersion: 'mock/1', connectionSessionId: uuidV7(),
          heartbeatIntervalMs: 25_000, maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES,
          maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES, capabilities: ['transport.relay'], webrtcEnabled: false,
        })));
      } else if (frame.type === 'connect.request') {
        sawConnectReq.resolve(ws);
      }
    });
  });
  await new Promise(resolve => holdServer.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...holdSockets]) s.close(1001, 'bye');
    await new Promise(resolve => holdServer.close(resolve));
  });
  const holdUrl = `http://127.0.0.1:${holdServer.address().port}`;
  const pool2 = new ClientHivePool();
  let pins2 = 0;
  const connectP2 = pool2.connect({
    api: {
      getDeviceDescriptor: async () => ({ deviceId: hostId, role: 'host', name: 'Held', identityKey: hostPub, online: true }),
      discoverHostGateway: async () => holdUrl,
    },
    clientIdentity,
    getClientAccessToken: async () => 'tok',
    hub,
    hostId,
    onPin: () => { pins2++; },
  });
  await sawConnectReq.promise;
  pool2.close();
  await assert.rejects(connectP2, { code: 'TRANSPORT_CLOSED' });
  assert.deepEqual(pool2.connectedHostIds, []);
  assert.equal(pins2, 0);
  await assert.rejects(pool2.connect({
    api: { getDeviceDescriptor: async () => ({}), discoverHostGateway: async () => holdUrl },
    clientIdentity,
    getClientAccessToken: async () => 'tok',
    hub,
    hostId,
  }), { code: 'TRANSPORT_CLOSED' });

  // 3. RemoteManager.logout() while connectHost() is in-flight aborts connect & never writes pin
  const mock = createMockRemoteServer();
  await mock.start();
  undo(() => mock.close());

  const rootA = mkdtempSync(join(tmpdir(), 'agent-remote-abort-a-'));
  const rootB = mkdtempSync(join(tmpdir(), 'agent-remote-abort-b-'));
  undo(() => rmSync(rootA, { recursive: true, force: true }));
  undo(() => rmSync(rootB, { recursive: true, force: true }));

  const descStarted = Promise.withResolvers();
  const descRelease = Promise.withResolvers();
  let blockPeerLookup = false;
  const interceptFetch = async (input, init) => {
    const urlStr = String(input);
    if (blockPeerLookup && /\/api\/v1\/devices\/[^/]+$/.test(urlStr) && (!init?.method || init.method === 'GET')) {
      blockPeerLookup = false;
      descStarted.resolve();
      await descRelease.promise;
    }
    return fetch(input, init);
  };

  const hostB = await startAgentHost({
    dataRoot: rootB,
    gateway: { name: 'abort-peer-b', listen: { host: '127.0.0.1', discoveryPort: null } },
  });
  undo(() => hostB.close());
  const bUrl = new URL(hostB.url), bTok = bUrl.searchParams.get('token');
  const bLogin = await apiPost(bUrl, bTok, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
  });
  await until(async () => (await apiGet(bUrl, bTok, '/dsh-go/v1/remote-account')).body.status === 'connected');

  const hostA = await startAgentHost({
    dataRoot: rootA,
    gateway: { name: 'abort-peer-a', listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: { fetchImpl: interceptFetch },
  });
  undo(() => hostA.close());
  const aUrl = new URL(hostA.url), aTok = aUrl.searchParams.get('token');
  await apiPost(aUrl, aTok, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
  });
  await until(async () => (await apiGet(aUrl, aTok, '/dsh-go/v1/remote-account')).body.status === 'connected');

  blockPeerLookup = true;
  const inflightConnect = hostA.remote.connectHost(bLogin.body.hostDeviceId);
  await descStarted.promise;
  await hostA.remote.logout();
  descRelease.resolve();
  await assert.rejects(inflightConnect, { code: 'TRANSPORT_CLOSED' });
  assert.deepEqual(hostA.remote.state().connectedHostIds, []);
  const persisted = JSON.parse(readFileSync(join(rootA, 'remote', 'account.json'), 'utf8'));
  assert.equal(bLogin.body.hostDeviceId in (persisted.pins ?? {}), false, 'aborted connect must not persist pin');
});

test('HostTunnel stops fail-closed on 4003 CONNECTION_REPLACED and terminal error codes with zero reconnects', TIMEOUT, async t => {
  const undo = cleanup(t);
  let connects = 0;
  const sockets = new Set();
  const server = http.createServer();
  server.on('upgrade', (req, socket, head) => {
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    connects++;
    sockets.add(ws);
    ws.once('close', () => sockets.delete(ws));
    ws.on('message', text => {
      const frame = decodeControlFrame(text);
      if (frame.type === 'hello') {
        ws.close(4003, 'CONNECTION_REPLACED');
      }
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...sockets]) s.close(1001, 'bye');
    await new Promise(resolve => server.close(resolve));
  });
  const url = `http://127.0.0.1:${server.address().port}`;
  const terminals = [];
  const tunnel = new HostTunnel({
    api: { serverUrl: url, discoverHostGateway: async () => url },
    deviceId: uuidV7(),
    key: generateKey(),
    getAccessToken: async () => 'tok-host',
    hub: { node: new Node('replaced-node') },
    gateway: { id: 'gw-replaced' },
    dsh: { endpoint: async () => undefined },
    version: '0.1.0',
    backoff: { min: 15, max: 30 },
  });
  undo(() => tunnel.stop());
  tunnel.on('terminal', ev => terminals.push(ev));
  tunnel.start();

  await until(() => terminals.length === 1);
  assert.equal(terminals[0].code, 'CONNECTION_REPLACED');
  assert.equal(tunnel.status, 'error');
  assert.equal(tunnel.lastError, 'CONNECTION_REPLACED');

  await sleep(160);
  assert.equal(connects, 1, 'HostTunnel must not reconnect after 4003 CONNECTION_REPLACED');
});

test('HostTunnel local DSH proxy rejects path traversal, returns DSH_PROXY_ERROR on unreachable DSH, and clears stale stream cookie', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer();
  await mock.start();
  undo(() => mock.close());

  const seenPaths = [];
  let loginCount = 0;
  let activeCookie = 'dsh-auth-local=cookie-1';
  let requireCookie = 'dsh-auth-local=cookie-1';
  const dshWsSockets = new Set();

  const fakeDshServer = http.createServer((req, res) => {
    const u = new URL(req.url, 'http://127.0.0.1');
    if (req.method === 'GET' && u.pathname === '/') {
      loginCount++;
      activeCookie = `dsh-auth-local=cookie-${loginCount}`;
      res.writeHead(303, { location: '/', 'set-cookie': `${activeCookie}; Path=/; HttpOnly` });
      res.end();
      return;
    }
    seenPaths.push(u.pathname + u.search);
    if (req.headers.cookie !== requireCookie) {
      res.writeHead(401, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'unauthorized' }));
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ result: { ok: true, value: { path: u.pathname } } }));
  });
  fakeDshServer.on('upgrade', (req, socket, head) => {
    if (req.headers.cookie !== requireCookie) {
      socket.end('HTTP/1.1 401 Unauthorized\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
      return;
    }
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    dshWsSockets.add(ws);
    ws.once('close', () => dshWsSockets.delete(ws));
    ws.on('message', text => {
      const msg = JSON.parse(text);
      if (msg.type === 'open') {
        ws.send(JSON.stringify({ type: 'item', streamId: msg.streamId, value: { refreshed: true, cookie: req.headers.cookie } }));
        ws.send(JSON.stringify({ type: 'end', streamId: msg.streamId }));
      }
    });
  });
  await new Promise(resolve => fakeDshServer.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...dshWsSockets]) s.close(1001, 'bye');
    await new Promise(resolve => fakeDshServer.close(resolve));
  });

  const dshPort = fakeDshServer.address().port;
  const closedPort = await unusedLoopbackPort();
  let currentDshEndpoint = { port: dshPort, token: 'dsh-tok' };

  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-remote-dsh-proxy-'));
  undo(() => rmSync(dataRoot, { recursive: true, force: true }));
  const host = await startAgentHost({
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: {
      dsh: {
        endpoint: async () => currentDshEndpoint,
        status: async () => ({ running: true, version: '0.2.1' }),
      },
    },
  });
  undo(() => host.close());
  const url = new URL(host.url), token = url.searchParams.get('token');
  const login = await apiPost(url, token, '/dsh-go/v1/remote-account', {
    action: 'login-password', email: 'alice@example.test', password: 'secret-password-99', serverUrl: mock.state.url,
  });
  await until(async () => (await apiGet(url, token, '/dsh-go/v1/remote-account')).body.status === 'connected');

  const client = await connectNoiseTestClient(mock.state, {
    hostDeviceId: login.body.hostDeviceId,
    hostIdentityKey: login.body.hostIdentityKey,
  });
  undo(() => client.close());

  // 1. Path traversal / malformed endpoints are rejected before touching local DSH HTTP
  for (const bad of [
    '../dsh-go/v1/plugin-config',
    'a/../b',
    './session/list',
    '/session/list',
    'session/list?x=1',
    'session/list#frag',
    'session/list bad',
    'session//list',
  ]) {
    await assert.rejects(
      client.rpc('harness.remote.call', { endpoint: bad, payload: { args: {} } }),
      { code: 'INVALID_MESSAGE' },
      `must reject call endpoint: ${bad}`,
    );
    await assert.rejects(
      client.rpc('harness.remote.stream.open', { streamId: uuidV7(), endpoint: bad, payload: { args: {} } }),
      { code: 'INVALID_MESSAGE' },
      `must reject stream endpoint: ${bad}`,
    );
  }
  assert.deepEqual(seenPaths, [], 'malformed endpoints must never hit local DSH');

  // 2. Valid unary call succeeds and caches cookie-1
  const okCall = await client.rpc('harness.remote.call', { endpoint: 'session/list', payload: { args: {} } });
  assert.equal(okCall.ok, true);
  assert.equal(okCall.value.path, '/api/session/list');
  assert.equal(loginCount, 1);

  // 3. Stale stream cookie fails WS upgrade before open -> clears cached cookie -> next stream re-authenticates with cookie-2!
  requireCookie = 'dsh-auth-local=cookie-2';
  const staleStreamId = uuidV7();
  await client.rpc('harness.remote.stream.open', { streamId: staleStreamId, endpoint: 'session/watch', payload: { args: {} } });
  await until(() => client.events.some(e => e.event === 'harness.remote.stream.closed' && e.data.streamId === staleStreamId));
  const staleClosed = client.events.find(e => e.event === 'harness.remote.stream.closed' && e.data.streamId === staleStreamId);
  assert.equal(staleClosed.data.reason, 'failed');

  const freshStreamId = uuidV7();
  await client.rpc('harness.remote.stream.open', { streamId: freshStreamId, endpoint: 'session/watch', payload: { args: {} } });
  await until(() => client.events.some(e => e.event === 'harness.remote.frame' && e.data.streamId === freshStreamId));
  const freshFrame = client.events.find(e => e.event === 'harness.remote.frame' && e.data.streamId === freshStreamId);
  assert.equal(freshFrame.data.value.refreshed, true);
  assert.equal(freshFrame.data.value.cookie, 'dsh-auth-local=cookie-2');
  assert.equal(loginCount, 2);

  // 4. Unreachable local DSH returns DSH_PROXY_ERROR immediately (never hangs 65s)
  currentDshEndpoint = { port: closedPort, token: 'dsh-tok' };
  const errCall = await client.rpc('harness.remote.call', { endpoint: 'session/list', payload: { args: {} } });
  assert.equal(errCall.ok, false);
  assert.equal(errCall.error.code, 'DSH_PROXY_ERROR');
});

test('RemoteManager concurrent pollPairingStatus and confirmPairing commits once without double registerOwnedRole', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer();
  await mock.start();
  undo(() => mock.close());

  let registerOwnedRoleCount = 0;
  let confirmStarted = false;
  let pollCompletedOnce = false;
  const confirmBodyReady = Promise.withResolvers();
  const registerStarted = Promise.withResolvers();
  let completedBody = null;

  const racingFetch = async (input, init) => {
    const urlStr = String(input);
    if (urlStr.endsWith('/api/v1/devices/register-owned-role')) {
      registerOwnedRoleCount++;
      registerStarted.resolve();
      await sleep(80);
      return fetch(input, init);
    }
    if (/\/host\/confirm$/.test(urlStr)) {
      confirmStarted = true;
      const res = await fetch(input, init);
      const body = await res.json();
      // Convert mock's pairing result into an unrestricted account so #commitPairingResult calls registerOwnedRole.
      if (body.credentials) {
        body.credentials.pairingRestricted = false;
        body.credentials.inboundOnly = false;
        body.credentials.accountKind = 'user';
        const dev = mock.state.devices.get(body.credentials.device.deviceId);
        if (dev) dev.restricted = false;
      }
      completedBody = body;
      confirmBodyReady.resolve();
      // Hold confirm response until #pollPairing has entered #commitPairingResult and is awaiting registerOwnedRole.
      await registerStarted.promise;
      return new Response(JSON.stringify(body), { status: res.status, headers: { 'content-type': 'application/json' } });
    }
    if (/\/host\/status$/.test(urlStr) && confirmStarted && !pollCompletedOnce) {
      pollCompletedOnce = true;
      await confirmBodyReady.promise;
      return new Response(JSON.stringify(completedBody), { status: 200, headers: { 'content-type': 'application/json' } });
    }
    return fetch(input, init);
  };

  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-remote-pair-race-'));
  undo(() => rmSync(dataRoot, { recursive: true, force: true }));
  const host = await startAgentHost({
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: { pairingPollMs: 20, fetchImpl: racingFetch },
  });
  undo(() => host.close());

  const started = await host.remote.startPairing({ serverUrl: mock.state.url });
  const { verificationCode } = mock.state.claimPairing(started.pairing.qrText, {
    mobileName: 'Race Phone',
    verificationCode: '12345678',
  });
  await until(() => host.remote.state().pairing?.status === 'claimed');

  const finalState = await host.remote.confirmPairing({ code: verificationCode });
  assert.equal(registerOwnedRoleCount, 1, 'registerOwnedRole must only run once despite concurrent poll + confirm');
  assert.equal(finalState.signedIn, true);
  assert.equal(finalState.hostOnly, false);
  assert.equal(finalState.pairing, null);
});

test('HostTunnel helloTimeoutMs closes silent WS and enters reconnect backoff cleanly', TIMEOUT, async t => {
  const undo = cleanup(t);
  let attempts = 0;
  let silentClosed = false;
  const sockets = new Set();
  const server = http.createServer();
  server.on('upgrade', (req, socket, head) => {
    const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
    if (!ws) return;
    attempts++;
    const attempt = attempts;
    sockets.add(ws);
    ws.once('close', () => {
      sockets.delete(ws);
      if (attempt === 1) silentClosed = true;
    });
    ws.on('message', text => {
      const frame = decodeControlFrame(text);
      if (frame.type === 'hello' && attempt >= 2) {
        ws.send(encodeControlFrame(createControlFrame('hello.ack', {
          protocol: 1, serverVersion: 'mock/1', connectionSessionId: uuidV7(),
          heartbeatIntervalMs: 25_000, maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES,
          maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES, capabilities: ['transport.relay'], webrtcEnabled: false,
        })));
      }
      // Attempt 1 intentionally never answers hello.
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...sockets]) s.close(1001, 'bye');
    await new Promise(resolve => server.close(resolve));
  });
  const url = `http://127.0.0.1:${server.address().port}`;
  const statuses = [];
  const tunnel = new HostTunnel({
    api: { serverUrl: url, discoverHostGateway: async () => url },
    deviceId: uuidV7(),
    key: generateKey(),
    getAccessToken: async () => 'tok-host',
    hub: { node: new Node('hello-timeout-node') },
    gateway: { id: 'gw-hello-timeout' },
    dsh: { endpoint: async () => undefined },
    version: '0.1.0',
    backoff: { min: 25, max: 50 },
    helloTimeoutMs: 120,
  });
  undo(() => tunnel.stop());
  tunnel.on('status', ev => statuses.push(ev));
  tunnel.start();

  await until(() => tunnel.status === 'connected');
  assert.ok(attempts >= 2, 'must reconnect after silent hello timeout');
  assert.equal(silentClosed, true, 'silent WS must be closed on hello timeout');
  assert.ok(statuses.some(s => s.status === 'error' && s.error === 'CONNECTION_FAILED'));
});

test('PeerHiveTunnel closes tunnel when agentBackends/call Hive frame batch returns an inner or outer error', TIMEOUT, async t => {
  const undo = cleanup(t);
  for (const [label, batchResponse] of [
    ['inner-error', { ok: true, value: { ok: false, error: { code: 'bad-request', message: 'rejected frames' } } }],
    ['outer-error', { ok: false, error: { code: 'DSH_PROXY_ERROR', message: 'bridge unavailable' } }],
  ]) {
    const clientIdentity = { deviceId: uuidV7(), ...generateKey() };
    const hostKey = generateKey();
    const hostId = uuidV7();
    const hostPub = toBase64Url(hostKey.publicKey);
    const hub = { node: new Node(`local-${label}`) };
    const sockets = new Set();
    const server = http.createServer();
    server.on('upgrade', (req, socket, head) => {
      const ws = acceptUpgrade(req, socket, head, { maxMessage: MAX_RELAY_FRAME_BYTES });
      if (!ws) return;
      sockets.add(ws);
      ws.once('close', () => sockets.delete(ws));
      let connId = null;
      let noise = null;
      const dshfIn = new DshfCodec();
      const dshfOut = new DshfCodec();
      const sendCtrl = (type, payload) => ws.send(encodeControlFrame(createControlFrame(type, payload)));
      const sendMsg = msg => {
        for (const frag of dshfOut.encode(encodeRemoteMessage(msg))) {
          const counter = noise.counters.sending;
          const sealed = noise.encrypt(frag);
          sendCtrl('relay', { connectionId: connId, targetDeviceId: clientIdentity.deviceId, counter, ciphertext: toBase64Url(sealed) });
        }
      };
      ws.on('message', text => {
        const frame = decodeControlFrame(text);
        const p = frame.payload ?? {};
        if (frame.type === 'hello') {
          sendCtrl('hello.ack', {
            protocol: 1, serverVersion: 'mock/1', connectionSessionId: uuidV7(),
            heartbeatIntervalMs: 25_000, maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES,
            maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES, capabilities: ['transport.relay'], webrtcEnabled: false,
          });
        } else if (frame.type === 'connect.request') {
          connId = uuidV7();
          noise = new NoiseSession({
            initiator: false,
            privateKey: hostKey.privateKey,
            prologue: createNoisePrologue(connId, hostId, clientIdentity.deviceId),
          });
          sendCtrl('connect.accepted', { connectionId: connId });
        } else if (frame.type === 'secure.handshake' && p.step === 1) {
          noise.readHandshake(fromBase64Url(p.data));
          sendCtrl('secure.handshake', {
            connectionId: connId, targetDeviceId: clientIdentity.deviceId, step: 2,
            data: toBase64Url(noise.writeHandshake(Buffer.alloc(0))),
          });
        } else if (frame.type === 'relay') {
          const full = dshfIn.decode(noise.decrypt(fromBase64Url(p.ciphertext)));
          if (!full) return;
          const msg = decodeRemoteMessage(full);
          if (msg.type !== 'rpc.request') return;
          const { method, params } = msg.payload;
          if (method === 'harness.transport.describe') {
            sendMsg(createRemoteMessage('rpc.response', {
              requestId: msg.id,
              result: { capabilities: ['harness.remote.v3', 'agent.backends.v1'] },
            }));
          } else if (method === 'harness.remote.stream.open') {
            sendMsg(createRemoteMessage('rpc.response', { requestId: msg.id, result: { opened: true, streamId: params.streamId } }));
            sendMsg(createRemoteMessage('event', {
              event: 'harness.remote.frame',
              data: { streamId: params.streamId, hasValue: true, value: { node: `peer-${label}` } },
            }));
          } else if (method === 'harness.remote.call' && params.endpoint === 'agentBackends/call') {
            sendMsg(createRemoteMessage('rpc.response', { requestId: msg.id, result: batchResponse }));
          }
        }
      });
    });
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    undo(async () => {
      for (const s of [...sockets]) s.close(1001, 'bye');
      await new Promise(resolve => server.close(resolve));
    });
    const url = `http://127.0.0.1:${server.address().port}`;
    const tunnel = new PeerHiveTunnel({
      api: {
        getDeviceDescriptor: async () => ({
          deviceId: hostId, role: 'host', name: label, identityKey: hostPub, online: true,
        }),
        discoverHostGateway: async () => url,
      },
      clientIdentity,
      getClientAccessToken: async () => 'tok-1',
      hub,
      hostId,
      timeoutMs: 3000,
    });
    undo(() => tunnel.close());
    const closeReason = new Promise(resolve => tunnel.once('close', resolve));
    await tunnel.connect();
    // Trigger outgoing Hive frame batch to the peer.
    hub.node.subscribe(`peer-${label}/t/test`, {}, () => {});
    assert.equal(await closeReason, 'frames-send-failed', `${label} must close tunnel instead of dropping frames`);
  }
});

test('RemoteManager authGen ignores stale enrollments, cancels in-flight OAuth/pairing start, and surfaces post-approval OAuth errors', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mockA = createMockRemoteServer({ account: 'alice@example.test', password: 'secret-password-99' });
  const mockB = createMockRemoteServer({ account: 'bob@example.test', password: 'secret-password-99' });
  await mockA.start();
  await mockB.start();
  undo(() => mockA.close());
  undo(() => mockB.close());

  // 1. Stale loginWithPassword enrollment ignored when setServer() switches servers mid-flight.
  const regStarted = Promise.withResolvers();
  const regRelease = Promise.withResolvers();
  let holdRegister = false;
  const fetch1 = async (input, init) => {
    if (holdRegister && String(input).endsWith('/api/v1/devices/register')) {
      holdRegister = false;
      regStarted.resolve();
      await regRelease.promise;
    }
    return fetch(input, init);
  };
  const root1 = mkdtempSync(join(tmpdir(), 'agent-remote-authgen-1-'));
  undo(() => rmSync(root1, { recursive: true, force: true }));
  const host1 = await startAgentHost({
    dataRoot: root1,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: { fetchImpl: fetch1, oauthPollMs: 25, pairingPollMs: 25 },
  });
  undo(() => host1.close());
  await host1.remote.setServer(mockA.state.url);
  holdRegister = true;
  const staleLogin = host1.remote.loginWithPassword({ email: 'alice@example.test', password: 'secret-password-99' });
  await regStarted.promise;
  await host1.remote.setServer(mockB.state.url);
  regRelease.resolve();
  await staleLogin;
  assert.equal(host1.remote.state().signedIn, false, 'stale password login must not commit after setServer');
  assert.equal(host1.remote.state().serverUrl, mockB.state.url);

  // 2. cancelOAuth() while startOAuthQr is in-flight prevents zombie oauth state.
  const oauthStartHit = Promise.withResolvers();
  const oauthStartRelease = Promise.withResolvers();
  let holdOAuthStart = false;
  const pairStartHit = Promise.withResolvers();
  const pairStartRelease = Promise.withResolvers();
  let holdPairStart = false;
  let failNextRegister = false;
  const fetch2 = async (input, init) => {
    const u = String(input);
    if (holdOAuthStart && u.includes('/api/v1/auth/oauth/qr/start')) {
      holdOAuthStart = false;
      oauthStartHit.resolve();
      await oauthStartRelease.promise;
    }
    if (holdPairStart && u.endsWith('/api/v1/device-pairing/sessions')) {
      holdPairStart = false;
      pairStartHit.resolve();
      await pairStartRelease.promise;
    }
    if (failNextRegister && u.endsWith('/api/v1/devices/register')) {
      failNextRegister = false;
      return new Response(JSON.stringify({ error: { code: 'DEVICE_LIMIT_REACHED', message: 'too many devices', retryable: false } }), {
        status: 403, headers: { 'content-type': 'application/json' },
      });
    }
    return fetch(input, init);
  };
  const root2 = mkdtempSync(join(tmpdir(), 'agent-remote-authgen-2-'));
  undo(() => rmSync(root2, { recursive: true, force: true }));
  const host2 = await startAgentHost({
    dataRoot: root2,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
    remote: { fetchImpl: fetch2, oauthPollMs: 25, pairingPollMs: 25 },
  });
  undo(() => host2.close());
  await host2.remote.setServer(mockA.state.url);

  holdOAuthStart = true;
  const startingOAuth = host2.remote.startOAuth({ providerId: 'github' });
  await oauthStartHit.promise;
  host2.remote.cancelOAuth();
  oauthStartRelease.resolve();
  await startingOAuth;
  assert.equal(host2.remote.state().oauth, null, 'cancelOAuth during in-flight start must leave oauth null');

  // 3. cancelPairing() while createPairingSession is in-flight prevents zombie pairing state & cancels server session.
  holdPairStart = true;
  const startingPair = host2.remote.startPairing();
  await pairStartHit.promise;
  await host2.remote.cancelPairing();
  pairStartRelease.resolve();
  await startingPair;
  assert.equal(host2.remote.state().pairing, null, 'cancelPairing during in-flight start must leave pairing null');
  await until(() => [...mockA.state.pairingSessions.values()].every(s => s.state === 'cancelled'));

  // 4. OAuth post-approval enrollment error still sets error and emits 'change' after oauth is cleared.
  let changes = 0;
  host2.remote.on('change', () => { changes++; });
  const oauthStarted = await host2.remote.startOAuth({ providerId: 'github' });
  assert.ok(oauthStarted.oauth?.loginUrl);
  const qrId = oauthStarted.oauth.loginUrl.split('/').pop();
  failNextRegister = true;
  const changesBefore = changes;
  mockA.state.approveQr(qrId);
  await until(() => host2.remote.state().error === 'DEVICE_LIMIT_REACHED');
  assert.equal(host2.remote.state().oauth, null);
  assert.equal(host2.remote.state().signedIn, false);
  assert.ok(changes > changesBefore, 'must emit change when post-approval OAuth enrollment fails');
});

test('RemoteManager removeHost revokes membership host-authoritatively and updates hosts list', TIMEOUT, async t => {
  const undo = cleanup(t);
  const mock = createMockRemoteServer({ account: 'alice@example.test', password: 'secret-password-99' });
  await mock.start();
  undo(() => mock.close());

  const root = mkdtempSync(join(tmpdir(), 'agent-remote-remove-'));
  undo(() => rmSync(root, { recursive: true, force: true }));
  const host = await startAgentHost({
    dataRoot: root,
    gateway: { listen: { host: '127.0.0.1', discoveryPort: null } },
  });
  undo(() => host.close());

  await host.remote.setServer(mock.state.url);
  await host.remote.loginWithPassword({ email: 'alice@example.test', password: 'secret-password-99' });

  // Register a stale offline sibling host under the same account.
  const staleId = uuidV7();
  const staleKey = toBase64Url(generateKey().publicKey);
  mock.state.devices.set(staleId, {
    descriptor: {
      deviceId: staleId,
      name: 'Old Laptop',
      role: 'host',
      platform: 'win32',
      identityKey: staleKey,
      clientVersion: '0.6.12+dsh-go.test',
    },
    revoked: false,
    account: 'alice@example.test',
    restricted: false,
  });

  await host.remote.refreshHosts();
  assert.equal(host.remote.state().hosts.some(h => h.id === staleId), true);

  // Older server returning 404 fails closed and leaves host in state.
  mock.state.disableMembershipDelete = true;
  await assert.rejects(() => host.remote.removeHost(staleId), err => err.code === 'METHOD_NOT_FOUND');
  assert.equal(host.remote.state().hosts.some(h => h.id === staleId), true);

  // Supported server revokes membership and drops host from state & future refresh.
  mock.state.disableMembershipDelete = false;
  const after = await host.remote.removeHost(staleId);
  assert.equal(after.hosts.some(h => h.id === staleId), false);
  await host.remote.refreshHosts();
  assert.equal(host.remote.state().hosts.some(h => h.id === staleId), false);
});
