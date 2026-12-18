// Electron on Linux shows its default application menu when Alt is pressed,
// even for windows created with autoHideMenuBar. OpenCode Desktop sets
// autoHideMenuBar but never removes the menu, so holding Alt (push-to-talk)
// flashes the menu bar. Remove the application menu once Electron is ready.
//
// Rewrites app.asar in place, preserving offsets/ordering, unpacked entries
// and per-file integrity hashes.
const fs = require("node:fs");
const crypto = require("node:crypto");

const asarPath = process.argv[2];
if (!asarPath) {
  throw new Error("usage: patch-menu.js path/to/app.asar");
}

const fd = fs.openSync(asarPath, "r");
const prefix = Buffer.alloc(16);
fs.readSync(fd, prefix, 0, 16, 0);
if (prefix.readUInt32LE(0) !== 4) {
  throw new Error("unexpected asar header");
}
const headerSize = prefix.readUInt32LE(4);
const jsonSize = prefix.readUInt32LE(12);
const jsonBuf = Buffer.alloc(jsonSize);
fs.readSync(fd, jsonBuf, 0, jsonSize, 16);
const header = JSON.parse(jsonBuf.toString("utf8"));
const oldDataStart = 8 + headerSize;

function entryAt(filePath) {
  let node = header;
  for (const part of filePath.split("/")) {
    node = node.files[part];
    if (!node) throw new Error(`missing ${filePath} in app.asar`);
  }
  return node;
}

const patched = new Map();

const mainEntry = entryAt("out/main/index.js");
const mainSource = (() => {
  const buf = Buffer.alloc(mainEntry.size);
  fs.readSync(fd, buf, 0, mainEntry.size, oldDataStart + Number(mainEntry.offset));
  return buf.toString("utf8");
})();

const importNeedle = "import m,{BrowserWindow as h,";
const readyNeedle = "g.whenReady().then(async()=>{if(";
if (
  mainSource.split(importNeedle).length !== 2 ||
  mainSource.split(readyNeedle).length !== 2
) {
  throw new Error("unexpected OpenCode Desktop main bundle; patch needs updating");
}

const patchedMain = mainSource
  .replace(importNeedle, `${importNeedle}Menu as OpencodeMenu,`)
  .replace(
    readyNeedle,
    "g.whenReady().then(async()=>{OpencodeMenu.setApplicationMenu(null);if(",
  );

patched.set("out/main/index.js", Buffer.from(patchedMain, "utf8"));

function integrity(buf) {
  const blockSize = 4194304;
  const blocks = [];
  for (let offset = 0; offset < buf.length; offset += blockSize) {
    blocks.push(
      crypto
        .createHash("sha256")
        .update(buf.subarray(offset, offset + blockSize))
        .digest("hex"),
    );
  }
  return {
    algorithm: "SHA256",
    hash: crypto.createHash("sha256").update(buf).digest("hex"),
    blockSize,
    blocks,
  };
}

// Walk entries in their original order and lay out data sequentially in the
// rewritten archive. Offsets are relative to the start of the data section.
const files = [];
let offset = 0;
function walk(node, dir) {
  for (const [name, entry] of Object.entries(node.files || {})) {
    const filePath = dir ? `${dir}/${name}` : name;
    if (entry.files) {
      walk(entry, filePath);
    } else if (entry.unpacked || entry.link) {
      continue;
    } else {
      const newBuf = patched.get(filePath);
      const size = newBuf ? newBuf.length : entry.size;
      const next = {
        entry,
        oldOffset: Number(entry.offset),
        oldSize: entry.size,
        newBuf,
        newOffset: offset,
        newSize: size,
      };
      entry.offset = String(next.newOffset);
      entry.size = next.newSize;
      if (newBuf) {
        entry.integrity = integrity(newBuf);
      }
      files.push(next);
      offset += size;
    }
  }
}
walk(header, "");

const newJson = Buffer.from(JSON.stringify(header), "utf8");
const padLen = (4 - (newJson.length % 4)) % 4;
const payload = Buffer.concat([
  Buffer.alloc(4),
  newJson,
  Buffer.alloc(padLen),
]);
payload.writeUInt32LE(newJson.length, 0);
const headerPickle = Buffer.concat([Buffer.alloc(4), payload]);
headerPickle.writeUInt32LE(payload.length, 0);
const newPrefix = Buffer.alloc(8);
newPrefix.writeUInt32LE(4, 0);
newPrefix.writeUInt32LE(headerPickle.length, 4);
const newDataStart = newPrefix.length + headerPickle.length;

const tmpPath = `${asarPath}.tmp`;
const out = fs.openSync(tmpPath, "w", 0o644);
fs.writeSync(out, newPrefix, 0, newPrefix.length, 0);
fs.writeSync(out, headerPickle, 0, headerPickle.length, newPrefix.length);

const chunk = Buffer.alloc(1024 * 1024);
let written = newDataStart;
for (const file of files) {
  if (file.newBuf) {
    fs.writeSync(out, file.newBuf, 0, file.newBuf.length, written);
  } else {
    let remaining = file.oldSize;
    let pos = oldDataStart + file.oldOffset;
    while (remaining > 0) {
      const n = Math.min(remaining, chunk.length);
      fs.readSync(fd, chunk, 0, n, pos);
      fs.writeSync(out, chunk, 0, n, written);
      pos += n;
      written += n;
      remaining -= n;
    }
    continue;
  }
  written += file.newBuf.length;
}
fs.closeSync(out);
fs.closeSync(fd);
fs.renameSync(tmpPath, asarPath);
