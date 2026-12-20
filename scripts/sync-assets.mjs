#!/usr/bin/env node
// Keeps binary assets and shared JSON specs byte-identical across mac/ and windows/.
// Usage: node scripts/sync-assets.mjs [--verify]
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const verifyOnly = process.argv.includes('--verify');

const MAPPINGS = [
  ['assets/cat.png', ['mac/KatTodo/cat.png', 'windows/renderer/cat.png']],
  ['assets/led.jpg', ['mac/KatTodo/led.jpg', 'windows/renderer/led.jpg']],
  ['assets/PixelifySans-SemiBold.ttf', ['mac/KatTodo/PixelifySans-SemiBold.ttf', 'windows/renderer/pixelify.ttf']],
  ['shared/coats.json', ['mac/KatTodo/coats.json', 'windows/shared/coats.json', 'windows/renderer/coats.json']],
  ['shared/moves.json', ['mac/KatTodo/moves.json', 'windows/shared/moves.json', 'windows/renderer/moves.json']],
];

const sha256 = filePath => crypto.createHash('sha256').update(fs.readFileSync(filePath)).digest('hex');

let mismatches = 0;
let copied = 0;

for (const [srcRel, targets] of MAPPINGS) {
  const srcAbs = path.join(root, srcRel);
  if (!fs.existsSync(srcAbs)) {
    console.error(`MISSING source: ${srcRel}`);
    mismatches++;
    continue;
  }
  const srcHash = sha256(srcAbs);

  for (const dstRel of targets) {
    const dstAbs = path.join(root, dstRel);
    const exists = fs.existsSync(dstAbs);
    const matches = exists && sha256(dstAbs) === srcHash;

    if (verifyOnly) {
      if (!matches) {
        console.error(`DRIFT: ${dstRel} does not match ${srcRel}${exists ? '' : ' (missing)'}`);
        mismatches++;
      }
    } else if (!matches) {
      fs.mkdirSync(path.dirname(dstAbs), { recursive: true });
      fs.copyFileSync(srcAbs, dstAbs);
      copied++;
    }
  }
}

if (verifyOnly) {
  if (mismatches > 0) {
    console.error(`sync-assets verify FAILED (${mismatches} issue(s))`);
    process.exit(1);
  }
  console.log('sync-assets verify OK (all targets byte-identical)');
} else {
  console.log(`sync-assets OK (${copied} file(s) synced)`);
}
