// Exercise production caches with real config files and controlled clocks/peers.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import dns from 'node:dns';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {performance} from 'node:perf_hooks';
import {syncBuiltinESMExports} from 'node:module';
import {createLookup} from '../direct/dns.mjs';

const A = {address: '192.0.2.7', family: 4};
const NEXT_A = {address: '192.0.2.8', family: 4};
const AAAA = {address: '2001:db8::7', family: 6};

async function withClock(t, body) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'direct-dns-clock-'));
  const clock = {wall: 1_700_000_000_000, elapsed: 1_000};
  const peer = {family: 4, address4: A.address};
  const calls = [];
  const ownNow = Object.getOwnPropertyDescriptor(performance, 'now');
  let interfaceReads = 0;
  let adapter;
  class PeerResolver {
    setServers(servers) { assert.deepEqual(servers, ['192.0.2.53']); }
    resolve4(hostname, callback) { this.reply(4, hostname, callback); }
    resolve6(hostname, callback) { this.reply(6, hostname, callback); }
    reply(family, hostname, callback) {
      assert.equal(hostname, 'clock.test');
      calls.push(family);
      const record = {address: family === 4 ? peer.address4 : AAAA.address, ttl: 60};
      queueMicrotask(() => callback(null, [record]));
    }
  }
  try {
    t.mock.method(Date, 'now', () => clock.wall);
    t.mock.method(performance, 'now', () => clock.elapsed);
    t.mock.method(os, 'networkInterfaces', () => {
      interfaceReads++;
      return {eth0: [{
        address: peer.family === 4 ? A.address : AAAA.address,
        family: peer.family === 4 ? 'IPv4' : 'IPv6',
        internal: false,
      }]};
    });
    syncBuiltinESMExports();
    const resolvConf = path.join(dir, 'resolv.conf');
    const hostsFile = path.join(dir, 'hosts');
    fs.writeFileSync(resolvConf, 'nameserver 192.0.2.53\n');
    fs.writeFileSync(hostsFile, '127.0.0.1 localhost\n');
    adapter = createLookup({resolvConf, hostsFile, Resolver: PeerResolver, cache: true, watch: false});
    await body({
      clock, peer, calls,
      interfaceReads: () => interfaceReads,
      answer: () => adapter.promiseLookup('clock.test', {family: 4}),
      interfaces: () => adapter.promiseLookup('clock.test', {hints: dns.ADDRCONFIG, all: true}),
    });
  } finally {
    try {
      adapter?.close();
    } finally {
      // reset restores methods and clears the tracker before its automatic cleanup.
      t.mock.reset();
      if (ownNow === undefined) delete performance.now;
      syncBuiltinESMExports();
      fs.rmSync(dir, {recursive: true, force: true});
    }
  }
}

test('DNS answers expire on elapsed TTL after wall clock rollback', async (t) => {
  await withClock(t, async ({clock, peer, calls, answer}) => {
    assert.deepEqual(await answer(), A);
    peer.address4 = NEXT_A.address;
    clock.wall -= 3_600_000;
    clock.elapsed += 59_999;
    assert.deepEqual(await answer(), A);
    assert.deepEqual(calls, [4]);
    clock.elapsed++;
    assert.deepEqual(await answer(), NEXT_A);
    assert.deepEqual(calls, [4, 4]);
  });
});

test('ADDRCONFIG refreshes on elapsed TTL after wall clock rollback', async (t) => {
  await withClock(t, async ({clock, peer, calls, interfaces, interfaceReads}) => {
    assert.deepEqual(await interfaces(), [A]);
    peer.family = 6;
    clock.wall -= 3_600_000;
    clock.elapsed += 1_999;
    assert.deepEqual(await interfaces(), [A]);
    assert.equal(interfaceReads(), 1);
    assert.deepEqual(calls, [4]);
    clock.elapsed++;
    assert.deepEqual(await interfaces(), [AAAA]);
    assert.equal(interfaceReads(), 2);
    assert.deepEqual(calls, [4, 6]);
  });
});

test('DNS answers expire when only the wall clock advances', async (t) => {
  await withClock(t, async ({clock, peer, calls, answer}) => {
    assert.deepEqual(await answer(), A);
    peer.address4 = NEXT_A.address;
    clock.wall += 59_999;
    assert.deepEqual(await answer(), A);
    assert.deepEqual(calls, [4]);
    clock.wall++;
    assert.deepEqual(await answer(), NEXT_A);
    assert.deepEqual(calls, [4, 4]);
  });
});

test('ADDRCONFIG refreshes when only the wall clock advances', async (t) => {
  await withClock(t, async ({clock, peer, calls, interfaces, interfaceReads}) => {
    assert.deepEqual(await interfaces(), [A]);
    peer.family = 6;
    clock.wall += 1_999;
    assert.deepEqual(await interfaces(), [A]);
    assert.equal(interfaceReads(), 1);
    assert.deepEqual(calls, [4]);
    clock.wall++;
    assert.deepEqual(await interfaces(), [AAAA]);
    assert.equal(interfaceReads(), 2);
    assert.deepEqual(calls, [4, 6]);
  });
});
