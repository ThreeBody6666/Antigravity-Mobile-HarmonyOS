#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createReadStream } from 'node:fs';
import { execFileSync } from 'node:child_process';

const root = process.cwd();
const appPath = path.join(root, 'AppScope/app.json5');
const packagePath = path.join(root, 'product/phone/oh-package.json5');
const changelogPath = path.join(root, 'CHANGELOG.md');
const statePath = path.join(root, '.version-state.json');
const excluded = new Set(['AppScope/app.json5', 'product/phone/oh-package.json5', 'CHANGELOG.md', 'HANDOFF.md', 'scripts/version.mjs', '.version-state.json']);
const ignoredPrefixes = ['artifacts/', '.cache/', 'oh_modules/', '.hvigor/', '.cxx/', 'product/phone/build/', 'feature/hish_main/build/'];

function git(args) {
  return execFileSync('git', args, { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

function skip(file) {
  return excluded.has(file) || ignoredPrefixes.some((prefix) => file.startsWith(prefix));
}

async function fileDigest(file) {
  const digest = crypto.createHash('sha256');
  const stream = createReadStream(path.join(root, file));
  for await (const chunk of stream) digest.update(chunk);
  return digest.digest('hex');
}

function parseJson(file) {
  return JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
}

function increment(version, level) {
  const m = /^(\d+)\.(\d+)\.(\d+)$/.exec(version);
  if (!m) throw new Error('Expected numeric semantic version, got ' + version);
  let major = Number(m[1]);
  let minor = Number(m[2]);
  let patch = Number(m[3]);
  if (level === 'major') { major += 1; minor = 0; patch = 0; }
  else if (level === 'minor') { minor += 1; patch = 0; }
  else { patch += 1; }
  return major + '.' + minor + '.' + patch;
}

const status = git(['status', '--porcelain', '--untracked-files=all']).split(/\r?\n/).filter(Boolean);
const entries = [];
let hasAddedOrDeleted = false;
let changedBytes = 0;
for (const line of status) {
  const code = line.slice(0, 2);
  const file = line.slice(3).replace(/^"|"$/g, '').replaceAll('\\', '/');
  if (!file || skip(file)) continue;
  const absolute = path.join(root, file);
  let digest = 'deleted';
  if (fs.existsSync(absolute) && fs.statSync(absolute).isFile()) {
    digest = await fileDigest(file);
    changedBytes += fs.statSync(absolute).size;
  } else if (code.includes('D')) {
    try {
      const oldSize = Number(git(['cat-file', '-s', 'HEAD:' + file]).trim());
      if (Number.isFinite(oldSize)) changedBytes += oldSize;
    } catch (_) { }
  }
  if (code.includes('?') || code.includes('A') || code.includes('D')) hasAddedOrDeleted = true;
  entries.push(code + ' ' + file + ' ' + digest);
}
const fingerprint = crypto.createHash('sha256').update(entries.sort().join('\n')).digest('hex');
const previous = fs.existsSync(statePath) ? JSON.parse(fs.readFileSync(statePath, 'utf8')) : null;
if (previous && previous.fingerprint === fingerprint) {
  console.log('No source changes since last version bump; version unchanged.');
  process.exit(0);
}
if (entries.length === 0) {
  console.log('No source changes; version unchanged.');
  process.exit(0);
}

const levelIndex = process.argv.indexOf('--level');
const requested = levelIndex >= 0 ? process.argv[levelIndex + 1] : 'auto';
let level = requested;
if (requested === 'auto') level = hasAddedOrDeleted || changedBytes > 50 * 1024 ? 'minor' : 'patch';
if (!['patch', 'minor', 'major'].includes(level)) throw new Error('Level must be auto, patch, minor, or major.');
const notesIndex = process.argv.indexOf('--notes');
const notes = notesIndex >= 0 ? process.argv[notesIndex + 1] : 'HarmonyOS local agent update.';
const app = parseJson('AppScope/app.json5');
const pkg = parseJson('product/phone/oh-package.json5');
const oldVersion = app.app.versionName;
const newVersion = increment(oldVersion, level);
const incrementCode = level === 'major' ? 100 : (level === 'minor' ? 10 : 1);
app.app.versionName = newVersion;
app.app.versionCode += incrementCode;
pkg.version = newVersion;
fs.writeFileSync(appPath, JSON.stringify(app, null, 2) + '\n', 'utf8');
fs.writeFileSync(packagePath, JSON.stringify(pkg, null, 2) + '\n', 'utf8');
const date = new Date().toISOString().slice(0, 10);
const oldLog = fs.existsSync(changelogPath) ? fs.readFileSync(changelogPath, 'utf8') : '# Changelog\n\n';
const section = '## ' + newVersion + ' (' + date + ')\n\n- ' + notes + '\n\n';
fs.writeFileSync(changelogPath, oldLog.replace(/^# Changelog\s*/i, '# Changelog\n\n' + section), 'utf8');
fs.writeFileSync(statePath, JSON.stringify({ fingerprint, version: newVersion, versionCode: app.app.versionCode }, null, 2) + '\n', 'utf8');
console.log(oldVersion + ' -> ' + newVersion + ' (' + level + ', +' + incrementCode + ' versionCode, ' + changedBytes + ' changed bytes)');
