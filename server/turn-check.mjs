// Live check of the relay (TURN) built into official apps: the
// BEAMX_TURN_URL, BEAMX_TURN_USERNAME and BEAMX_TURN_PASSWORD repository
// settings (docs/SETUP.md, section 6).
// Run in CI: node server/turn-check.mjs
// Verifies that the relay hands out a relayed address (a TURN Allocate
// with that login succeeds) over UDP and TCP. Skipped when not set.
import { createHash, createHmac, randomBytes } from 'node:crypto';
import dgram from 'node:dgram';
import net from 'node:net';

const url = (process.env.BEAMX_TURN_URL ?? '').trim();
const USER = process.env.BEAMX_TURN_USERNAME ?? '';
const PASS = process.env.BEAMX_TURN_PASSWORD ?? '';
if (!url) {
  console.log('No BEAMX_TURN_URL set: skipped');
  process.exit(0);
}
// turn:host:port (turns: needs TLS and isn't checked here).
const m = /^turn:([^:?]+)(?::(\d+))?/.exec(url);
if (!m) {
  console.log(`Only turn: addresses are checked here, not ${url.split(':')[0]}:`);
  process.exit(0);
}
const HOSTS = [m[1]];
const PORT = Number(m[2] ?? 3478);
const MAGIC = 0x2112a442;

function attr(type, value) {
  const pad = (4 - (value.length % 4)) % 4;
  const b = Buffer.alloc(4 + value.length + pad);
  b.writeUInt16BE(type, 0);
  b.writeUInt16BE(value.length, 2);
  value.copy(b, 4);
  return b;
}

function message(type, attrs, key) {
  const tid = randomBytes(12);
  let body = Buffer.concat(attrs);
  const header = (len) => {
    const h = Buffer.alloc(20);
    h.writeUInt16BE(type, 0);
    h.writeUInt16BE(len, 2);
    h.writeUInt32BE(MAGIC, 4);
    tid.copy(h, 8);
    return h;
  };
  if (key) {
    // MESSAGE-INTEGRITY covers the header with the length including itself.
    const mac = createHmac('sha1', key)
      .update(Buffer.concat([header(body.length + 24), body]))
      .digest();
    body = Buffer.concat([body, attr(0x0008, mac)]);
  }
  return Buffer.concat([header(body.length), body]);
}

function parse(buf) {
  const type = buf.readUInt16BE(0);
  const len = buf.readUInt16BE(2);
  const attrs = {};
  for (let o = 20; o + 4 <= 20 + len; ) {
    const t = buf.readUInt16BE(o);
    const l = buf.readUInt16BE(o + 2);
    attrs[t] = buf.subarray(o + 4, o + 4 + l);
    o += 4 + l + ((4 - (l % 4)) % 4);
  }
  return { type, attrs };
}

function relayedAddress(v) {
  if (!v || v[1] !== 0x01) return 'ipv6 address';
  const port = v.readUInt16BE(2) ^ (MAGIC >>> 16);
  const ip = (v.readUInt32BE(4) ^ MAGIC) >>> 0;
  return `${ip >>> 24}.${(ip >>> 16) & 255}.${(ip >>> 8) & 255}.${ip & 255}:${port}`;
}

// One request/response exchange over UDP or TCP.
function exchanger(proto, host) {
  if (proto === 'udp') {
    const s = dgram.createSocket('udp4');
    let fail;
    s.on('error', (e) => fail?.(e));
    return {
      send: (m) =>
        new Promise((res, rej) => {
          const t = setTimeout(() => rej(new Error('no answer')), 5000);
          fail = (e) => (clearTimeout(t), rej(e));
          s.once('message', (d) => (clearTimeout(t), res(d)));
          s.send(m, PORT, host);
        }),
      close: () => s.close(),
    };
  }
  const s = net.connect(PORT, host);
  let pending = Buffer.alloc(0);
  let waiter;
  s.on('data', (d) => {
    pending = Buffer.concat([pending, d]);
    if (pending.length >= 20 && pending.length >= 20 + pending.readUInt16BE(2)) {
      const n = 20 + pending.readUInt16BE(2);
      const m = pending.subarray(0, n);
      pending = pending.subarray(n);
      waiter?.(m);
    }
  });
  let fail;
  s.on('error', (e) => fail?.(e));
  return {
    send: (m) =>
      new Promise((res, rej) => {
        const t = setTimeout(() => rej(new Error('no answer')), 5000);
        fail = (e) => (clearTimeout(t), rej(e));
        waiter = (d) => (clearTimeout(t), res(d));
        s.write(m);
      }),
    close: () => s.destroy(),
  };
}

async function check(proto, host) {
  const x = exchanger(proto, host);
  try {
    const transport = attr(0x0019, Buffer.from([17, 0, 0, 0]));
    const first = parse(await x.send(message(0x0003, [transport])));
    const realm = first.attrs[0x0014];
    const nonce = first.attrs[0x0015];
    if (!realm || !nonce) throw new Error('no login challenge');
    const key = createHash('md5').update(`${USER}:${realm}:${PASS}`).digest();
    const auth = [
      transport,
      attr(0x0006, Buffer.from(USER)),
      attr(0x0014, realm),
      attr(0x0015, nonce),
    ];
    const r = parse(await x.send(message(0x0003, auth, key)));
    if (r.type !== 0x0103) {
      const e = r.attrs[0x0009];
      throw new Error(`refused: ${e ? `${e[2] * 100 + e[3]} ${e.subarray(4)}` : r.type}`);
    }
    // Free the allocation again (Refresh with lifetime 0).
    const lifetime0 = attr(0x000d, Buffer.alloc(4));
    await x
      .send(message(0x0004, [lifetime0, ...auth.slice(1)], key))
      .catch(() => {});
    return relayedAddress(r.attrs[0x0016]);
  } finally {
    x.close();
  }
}

let ok = 0;
for (const host of HOSTS) {
  for (const proto of ['udp', 'tcp']) {
    try {
      console.log(`ok   ${proto} ${host}: relayed address ${await check(proto, host)}`);
      ok++;
    } catch (e) {
      console.log(`FAIL ${proto} ${host}: ${e.message}`);
    }
  }
}
if (ok === 0) {
  console.error("The relay doesn't work: check BEAMX_TURN_* (docs/SETUP.md)");
  process.exit(1);
}
