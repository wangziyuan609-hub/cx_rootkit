// Deterministic ZIP builder for the cx_rootkit KernelSU module.
// Usage: node make_zip.mjs <stage-dir> <out.zip>
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const stage = process.argv[2];
const outFile = process.argv[3];
if (!stage || !outFile) {
  console.error('usage: node make_zip.mjs <stage-dir> <out.zip>');
  process.exit(2);
}

function dosDateTime(d = new Date(2026, 11, 26, 22, 0, 0)) {
  const time = ((d.getHours() & 31) << 11) | ((d.getMinutes() & 63) << 5) | ((d.getSeconds() >> 1) & 31);
  const date = (((d.getFullYear() - 1980) & 127) << 9) | (((d.getMonth() + 1) & 15) << 5) | (d.getDate() & 31);
  return { time, date };
}
const { time, date } = dosDateTime();

function isExec(rel) {
  const base = path.posix.basename(rel);
  if (rel.endsWith('.sh')) return true;
  if (base === 'cli' || base === 'daemon') return true;
  if (rel.includes('/bin/')) return true;
  if (/dex2oat\d+$/.test(base)) return true;
  return false;
}

const entries = [];
function walk(dir, prefix) {
  const names = fs.readdirSync(dir).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  for (const name of names) {
    const abs = path.join(dir, name);
    const rel = prefix ? prefix + '/' + name : name;
    const st = fs.statSync(abs);
    if (st.isDirectory()) {
      entries.push({ rel: rel + '/', abs, dir: true, mode: 0o040755 });
      walk(abs, rel);
    } else if (st.isFile()) {
      const mode = isExec(rel) ? 0o100755 : 0o100644;
      entries.push({ rel, abs, dir: false, mode });
    }
  }
}
walk(stage, '');

const chunks = [];
const central = [];
let offset = 0;

function crc32(buf) {
  return zlib.crc32(buf) >>> 0;
}

for (const e of entries) {
  const nameBuf = Buffer.from(e.rel, 'utf8');
  const raw = e.dir ? Buffer.alloc(0) : fs.readFileSync(e.abs);
  let comp;
  let method;
  if (e.dir) {
    comp = Buffer.alloc(0);
    method = 0;
  } else if (raw.length === 0) {
    comp = Buffer.alloc(0);
    method = 0;
  } else {
    comp = zlib.deflateRawSync(raw, { level: 9 });
    method = 8;
    if (comp.length >= raw.length) {
      comp = raw;
      method = 0;
    }
  }
  const crc = crc32(raw);
  const lfh = Buffer.alloc(30);
  lfh.writeUInt32LE(0x04034b50, 0);
  lfh.writeUInt16LE(20, 4); // version needed
  lfh.writeUInt16LE(0x0800, 6); // UTF-8 names
  lfh.writeUInt16LE(method, 8);
  lfh.writeUInt16LE(time, 10);
  lfh.writeUInt16LE(date, 12);
  lfh.writeUInt32LE(crc, 14);
  lfh.writeUInt32LE(comp.length, 18);
  lfh.writeUInt32LE(raw.length, 22);
  lfh.writeUInt16LE(nameBuf.length, 26);
  lfh.writeUInt16LE(0, 28);
  chunks.push(lfh, nameBuf, comp);

  const cdh = Buffer.alloc(46);
  cdh.writeUInt32LE(0x02014b50, 0);
  cdh.writeUInt16LE((3 << 8) | 20, 4); // version made by: Unix
  cdh.writeUInt16LE(20, 6);
  cdh.writeUInt16LE(0x0800, 8);
  cdh.writeUInt16LE(method, 10);
  cdh.writeUInt16LE(time, 12);
  cdh.writeUInt16LE(date, 14);
  cdh.writeUInt32LE(crc, 16);
  cdh.writeUInt32LE(comp.length, 20);
  cdh.writeUInt32LE(raw.length, 24);
  cdh.writeUInt16LE(nameBuf.length, 28);
  cdh.writeUInt16LE(0, 30);
  cdh.writeUInt16LE(0, 32);
  cdh.writeUInt16LE(0, 34);
  cdh.writeUInt16LE(0, 36);
  cdh.writeUInt32LE((e.mode << 16) >>> 0, 38);
  cdh.writeUInt32LE(offset, 42);
  central.push(cdh, nameBuf);

  offset += 30 + nameBuf.length + comp.length;
}

const cdBuf = Buffer.concat(central);
const eocd = Buffer.alloc(22);
eocd.writeUInt32LE(0x06054b50, 0);
eocd.writeUInt16LE(0, 4);
eocd.writeUInt16LE(0, 6);
eocd.writeUInt16LE(entries.length, 8);
eocd.writeUInt16LE(entries.length, 10);
eocd.writeUInt32LE(cdBuf.length, 12);
eocd.writeUInt32LE(offset, 16);
eocd.writeUInt16LE(0, 20);

fs.mkdirSync(path.dirname(outFile), { recursive: true });
fs.writeFileSync(outFile, Buffer.concat([...chunks, cdBuf, eocd]));
console.log('wrote', outFile, fs.statSync(outFile).size, 'bytes,', entries.length, 'entries');
