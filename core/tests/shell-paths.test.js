'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const sp = require('../lib/shell-paths');

function tmp() { return fs.mkdtempSync(path.join(os.tmpdir(), 'shell-paths-')); }

test('shell-paths: every shell dir nests under $DSH_HOME/oh-my-dsh', () => {
  assert.equal(sp.shellRoot('/h'), '/h/oh-my-dsh');
  for (const [fn, tail] of [
    ['shellDir', 'shell'], ['browserDir', 'browser'], ['repoWikiDir', 'repo-wiki'],
    ['channelRuntimeDir', 'channel-runtime'], ['channelsDir', 'channels'], ['tokensDir', 'tokens'],
  ]) {
    assert.equal(sp[fn]('/h'), '/h/oh-my-dsh/' + tail, fn);
  }
  assert.equal(sp.ghTokenPath('/h'), '/h/oh-my-dsh/gh-token');
  assert.equal(sp.browserPortPath('/h'), '/h/oh-my-dsh/browser-api.port');
  assert.equal(sp.shellPortPath('/h'), '/h/oh-my-dsh/shell-api.port');
});

test('shell-paths: migrateLegacyLayout moves legacy root entries and is idempotent', () => {
  const h = tmp();
  fs.mkdirSync(path.join(h, 'shell', 'snapshots'), { recursive: true });
  fs.writeFileSync(path.join(h, 'shell', 'config.json'), '{"a":1}');
  fs.mkdirSync(path.join(h, 'channels'), { recursive: true });
  fs.writeFileSync(path.join(h, 'channels', 'wx.json'), '{}');
  fs.mkdirSync(path.join(h, 'tokens'), { recursive: true });
  fs.writeFileSync(path.join(h, 'tokens', 'o-r'), 'T');
  fs.writeFileSync(path.join(h, 'gh-token'), 'G');
  fs.writeFileSync(path.join(h, 'browser-api.port'), '3081');
  fs.writeFileSync(path.join(h, 'shell-api.port'), '3081');

  const moved = sp.migrateLegacyLayout(h);
  assert.ok(moved.includes('shell -> shell'), 'reports shell');
  assert.equal(fs.existsSync(path.join(h, 'shell')), false, 'old shell gone');
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'shell', 'config.json'), 'utf8'), '{"a":1}');
  assert.ok(fs.existsSync(path.join(h, 'oh-my-dsh', 'shell', 'snapshots')), 'nested dirs move too');
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'channels', 'wx.json'), 'utf8'), '{}');
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'tokens', 'o-r'), 'utf8'), 'T');
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'gh-token'), 'utf8'), 'G');
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'browser-api.port'), 'utf8'), '3081');
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'shell-api.port'), 'utf8'), '3081');

  assert.deepEqual(sp.migrateLegacyLayout(h), [], 'second run is a no-op');
  assert.deepEqual(sp.migrateLegacyLayout(h), [], 'and stays a no-op');
});

test('shell-paths: migrateLegacyLayout never overwrites an existing new target', () => {
  const h = tmp();
  fs.mkdirSync(path.join(h, 'channels'), { recursive: true });
  fs.writeFileSync(path.join(h, 'channels', 'old.json'), 'old');
  fs.mkdirSync(path.join(h, 'oh-my-dsh', 'channels'), { recursive: true });
  fs.writeFileSync(path.join(h, 'oh-my-dsh', 'channels', 'new.json'), 'new');

  sp.migrateLegacyLayout(h);
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'channels', 'new.json'), 'utf8'), 'new');
  assert.equal(fs.existsSync(path.join(h, 'channels', 'old.json')), true, 'source kept when target exists');
});

test('shell-paths: canonical browser wins over stale browser-dev', () => {
  const h = tmp();
  fs.mkdirSync(path.join(h, 'browser'));
  fs.writeFileSync(path.join(h, 'browser', 'p'), 'release');
  fs.mkdirSync(path.join(h, 'browser-dev'));
  fs.writeFileSync(path.join(h, 'browser-dev', 'p'), 'dev');

  sp.migrateLegacyLayout(h);
  assert.equal(fs.readFileSync(path.join(h, 'oh-my-dsh', 'browser', 'p'), 'utf8'), 'release');
  assert.equal(fs.existsSync(path.join(h, 'browser-dev')), true, 'stale dev profile left untouched');
});

test('shell-paths: migration drops a human-readable rollback guide', () => {
  const h = tmp();
  fs.mkdirSync(path.join(h, 'shell'), { recursive: true });
  fs.writeFileSync(path.join(h, 'shell', 'config.json'), '{}');
  const moved = sp.migrateLegacyLayout(h, { appVersion: '1.2.3' });
  assert.ok(moved.length >= 1);
  const guide = fs.readFileSync(sp.rollbackGuidePath(h), 'utf8');
  assert.match(guide, /回退/);
  assert.match(guide, /shell -> shell/);
  assert.match(guide, /1\.2\.3/);
  assert.match(guide, /oh-my-dsh/);
  assert.match(guide, /ROLLBACK/i.test(guide) ? /ROLLBACK/i : /migration/i);
});

test('shell-paths: a fresh home still gets the guide, and a no-op run keeps the first record', () => {
  const h = tmp();
  sp.migrateLegacyLayout(h);
  const p = sp.rollbackGuidePath(h);
  assert.ok(fs.existsSync(p), 'guide created even with nothing to move');
  const first = fs.readFileSync(p, 'utf8');
  sp.migrateLegacyLayout(h);
  assert.equal(fs.readFileSync(p, 'utf8'), first, 'unchanged when nothing moved');
});

test('shell-paths: defaults are the isolated home, official helper stays ~/.dsh', () => {
  const prev = process.env.DSH_HOME;
  delete process.env.DSH_HOME;
  try {
    assert.equal(sp.dshHome(), path.join(os.homedir(), '.oh-my-dsh'));
    assert.equal(sp.officialHome(), path.join(os.homedir(), '.dsh'));
    assert.equal(sp.defaultAppHome(true), path.join(os.homedir(), '.oh-my-dsh-dev'));
  } finally {
    if (prev !== undefined) process.env.DSH_HOME = prev;
  }
});

test('shell-paths: migrateIsolatedHome moves once, writes marker + guide, and never repeats', () => {
  const root = tmp();
  const from = path.join(root, '.dsh');
  const to = path.join(root, '.oh-my-dsh');
  fs.mkdirSync(path.join(from, 'oh-my-dsh'), { recursive: true });
  fs.mkdirSync(path.join(from, 'sessions'), { recursive: true });
  fs.writeFileSync(path.join(from, 'settings.yaml'), 'x: 1');
  fs.writeFileSync(path.join(from, 'sessions', 's.json'), '{}');

  const first = sp.migrateIsolatedHome({ from, to, appVersion: '2.0.0' });
  assert.equal(first.migrated, true);
  assert.equal(first.reason, 'migrated');
  assert.equal(fs.existsSync(from), false, 'source moved');
  assert.equal(fs.readFileSync(path.join(to, 'settings.yaml'), 'utf8'), 'x: 1');
  assert.equal(fs.readFileSync(path.join(to, 'sessions', 's.json'), 'utf8'), '{}');
  const guide = fs.readFileSync(sp.homeMigrationGuidePath(to), 'utf8');
  assert.match(guide, /还原/);
  assert.match(guide, /2\.0\.0/);
  assert.match(guide, new RegExp(from.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')));
  const marker = sp.readHomeMigrationMarker(to);
  assert.equal(marker.migrated, true);
  assert.equal(marker.reason, 'migrated');
  assert.deepEqual(marker.moved, ['.dsh']);

  const again = sp.migrateIsolatedHome({ from, to });
  assert.equal(again.migrated, false);
  assert.equal(again.reason, 'already-migrated');

  // A recreated official home is NOT re-imported once the marker exists.
  fs.mkdirSync(from, { recursive: true });
  fs.writeFileSync(path.join(from, 'official.txt'), 'official');
  fs.writeFileSync(path.join(to, 'isolated.txt'), 'isolated');
  const blocked = sp.migrateIsolatedHome({ from, to });
  assert.equal(blocked.migrated, false);
  assert.equal(blocked.reason, 'already-migrated');
  assert.equal(fs.readFileSync(path.join(from, 'official.txt'), 'utf8'), 'official');
  assert.equal(fs.readFileSync(path.join(to, 'isolated.txt'), 'utf8'), 'isolated');
});

test('shell-paths: no-source writes a marker so a later official home is not imported', () => {
  const root = tmp();
  const from = path.join(root, '.dsh');
  const to = path.join(root, '.oh-my-dsh');
  const first = sp.migrateIsolatedHome({ from, to });
  assert.equal(first.migrated, false);
  assert.equal(first.reason, 'no-source');
  const marker = sp.readHomeMigrationMarker(to);
  assert.equal(marker.reason, 'no-source');
  assert.equal(fs.existsSync(from), false);

  fs.mkdirSync(from, { recursive: true });
  fs.writeFileSync(path.join(from, 'later.txt'), 'later');
  const again = sp.migrateIsolatedHome({ from, to });
  assert.equal(again.reason, 'already-migrated');
  assert.equal(fs.readFileSync(path.join(from, 'later.txt'), 'utf8'), 'later');
  assert.equal(fs.existsSync(path.join(to, 'later.txt')), false);
});

test('shell-paths: existing target without a marker merges missing entries and keeps conflicts', () => {
  const root = tmp();
  const from = path.join(root, '.dsh');
  const to = path.join(root, '.oh-my-dsh');
  fs.mkdirSync(path.join(from, 'oh-my-dsh'), { recursive: true });
  fs.mkdirSync(path.join(from, 'sessions'), { recursive: true });
  fs.mkdirSync(path.join(from, 'settings'), { recursive: true });
  fs.mkdirSync(path.join(to, 'settings'), { recursive: true });
  fs.writeFileSync(path.join(from, 'sessions', 's.json'), 'old');
  fs.writeFileSync(path.join(from, 'settings', 'old.txt'), 'old');
  fs.writeFileSync(path.join(to, 'settings', 'new.txt'), 'new');
  fs.writeFileSync(path.join(to, 'isolated.txt'), 'isolated');

  const res = sp.migrateIsolatedHome({ from, to });
  assert.equal(res.migrated, true);
  assert.equal(res.reason, 'merged-with-conflicts');
  assert.deepEqual(res.moved.sort(), ['oh-my-dsh', 'sessions']);
  assert.deepEqual(res.conflicts, ['settings']);
  assert.equal(fs.readFileSync(path.join(to, 'sessions', 's.json'), 'utf8'), 'old');
  assert.equal(fs.existsSync(path.join(from, 'sessions')), false);
  assert.equal(fs.readFileSync(path.join(from, 'settings', 'old.txt'), 'utf8'), 'old');
  assert.equal(fs.readFileSync(path.join(to, 'settings', 'new.txt'), 'utf8'), 'new');
  assert.equal(fs.readFileSync(path.join(to, 'isolated.txt'), 'utf8'), 'isolated');
  const marker = sp.readHomeMigrationMarker(to);
  assert.equal(marker.reason, 'merged-with-conflicts');
  assert.deepEqual(marker.conflicts, ['settings']);
  assert.equal(sp.migrateIsolatedHome({ from, to }).reason, 'already-migrated');
});

test('shell-paths: restoreIsolatedHome backs up an existing official home and moves data back', () => {
  const root = tmp();
  const appHome = path.join(root, '.oh-my-dsh');
  const official = path.join(root, '.dsh');
  fs.mkdirSync(path.join(appHome, 'sessions'), { recursive: true });
  fs.writeFileSync(path.join(appHome, 'sessions', 's.json'), 'isolated');
  fs.mkdirSync(official, { recursive: true });
  fs.writeFileSync(path.join(official, 'official.txt'), 'official');

  const res = sp.restoreIsolatedHome({ appHome, official, at: '2026-01-02T03:04:05.000Z' });
  assert.equal(res.restored, true);
  assert.ok(res.backup && fs.existsSync(res.backup), 'old official kept as backup');
  assert.equal(fs.readFileSync(path.join(res.backup, 'official.txt'), 'utf8'), 'official');
  assert.equal(fs.existsSync(appHome), false, 'isolated home moved away');
  assert.equal(fs.readFileSync(path.join(official, 'sessions', 's.json'), 'utf8'), 'isolated');
  assert.equal(sp.readHomeMigrationMarker(official), null, 'restore clears the isolation marker');

  const missing = sp.restoreIsolatedHome({ appHome, official });
  assert.equal(missing.restored, false);
  assert.equal(missing.reason, 'no-source');
});

test('shell-paths: restoreIsolatedHome moves directly when no official home exists', () => {
  const root = tmp();
  const appHome = path.join(root, '.oh-my-dsh');
  const official = path.join(root, '.dsh');
  fs.mkdirSync(appHome, { recursive: true });
  fs.writeFileSync(path.join(appHome, 'x'), '1');
  const res = sp.restoreIsolatedHome({ appHome, official });
  assert.equal(res.restored, true);
  assert.equal(res.backup, null);
  assert.equal(fs.readFileSync(path.join(official, 'x'), 'utf8'), '1');
});

test('shell-paths: a home used only by the official dsh is never migrated', () => {
  const root = tmp();
  const from = path.join(root, '.dsh');
  const to = path.join(root, '.oh-my-dsh');
  fs.mkdirSync(path.join(from, 'sessions'), { recursive: true });
  fs.mkdirSync(path.join(from, 'storages'), { recursive: true });
  fs.mkdirSync(path.join(from, 'skills'), { recursive: true });
  fs.writeFileSync(path.join(from, 'settings.yaml'), 'official: true');
  fs.writeFileSync(path.join(from, 'sessions', 's.json'), 'official');

  const res = sp.migrateIsolatedHome({ from, to });
  assert.equal(res.migrated, false);
  assert.equal(res.reason, 'no-oh-my-dsh');
  assert.equal(fs.existsSync(to), true, 'marker written under the new home');
  assert.equal(fs.readFileSync(path.join(from, 'settings.yaml'), 'utf8'), 'official: true');
  assert.equal(fs.readFileSync(path.join(from, 'sessions', 's.json'), 'utf8'), 'official');
  assert.equal(fs.existsSync(path.join(to, 'sessions')), false, 'official data not imported');
  const marker = sp.readHomeMigrationMarker(to);
  assert.equal(marker.reason, 'no-oh-my-dsh');
  assert.equal(sp.migrateIsolatedHome({ from, to }).reason, 'already-migrated');
});

test('shell-paths: very old oh-my-dsh homes with root shell entries still migrate', () => {
  const root = tmp();
  const from = path.join(root, '.dsh');
  const to = path.join(root, '.oh-my-dsh');
  fs.mkdirSync(path.join(from, 'shell'), { recursive: true });
  fs.mkdirSync(path.join(from, 'sessions'), { recursive: true });
  fs.writeFileSync(path.join(from, 'shell', 'config.json'), '{}');
  fs.writeFileSync(path.join(from, 'sessions', 's.json'), '{}');
  const res = sp.migrateIsolatedHome({ from, to });
  assert.equal(res.migrated, true);
  assert.equal(fs.existsSync(path.join(to, 'shell', 'config.json')), true);
  assert.equal(fs.existsSync(path.join(to, 'sessions', 's.json')), true);
});
