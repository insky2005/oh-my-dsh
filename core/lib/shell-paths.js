'use strict';

/**
 * core/lib/shell-paths.js — the single source of truth for where oh-my-dsh
 * SHELL work data lives, plus the one-time layout migration.
 *
 * Layout (docs/design/shell/storage-layout-refactor.md):
 *
 *   $DSH_HOME/oh-my-dsh/
 *     projects/         projects panel workspaces (ProjectsCore.defaultSubpath)
 *     shell/            shell settings + snapshot state/snapshots
 *     browser/          CEF/Chromium profile (release + dev unified)
 *     repo-wiki/        wiki panel DSH_HOME-private root
 *     channel-runtime/  channel runner runtime
 *     channels/         channel credentials/sessions/messages/state
 *     tokens/           per-repo GitHub tokens
 *     gh-token          generic GitHub token
 *     browser-api.port  browser panel localhost API port
 *     shell-api.port    tasks panel localhost API port
 *
 * dsh's own data (sessions/ storages/ settings.yaml ...) and the upstream
 * contract path $DSH_HOME/skills/ are NOT touched.
 */

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

/** Directory name of the shell data root, nested inside $DSH_HOME. */
const SHELL_ROOT = 'oh-my-dsh';

/** Official dsh home (terminal `dsh` keeps using this). */
const OFFICIAL_HOME_NAME = '.dsh';
/** oh-my-dsh isolated dsh home (the app launches dsh with DSH_HOME pointing here). */
const APP_HOME_NAME = '.oh-my-dsh';
/** Development build isolated dsh home (was ~/.dsh-dev). */
const DEV_APP_HOME_NAME = '.oh-my-dsh-dev';
/** Legacy development home before the isolation rename. */
const LEGACY_DEV_HOME_NAME = '.dsh-dev';
/** Bilingual migration / restore note written into the isolated home. */
const HOME_MIGRATION_FILE = 'HOME-MIGRATION.md';
/** Machine-readable marker recording that the home migration decision was made. */
const HOME_MIGRATION_MARKER = 'home-migration.json';

/** Human-readable migration/rollback note written into the shell root. */
const ROLLBACK_FILE = 'ROLLBACK.md';

/** Official dsh default home (~/.dsh). */
function officialHome() { return path.join(os.homedir(), OFFICIAL_HOME_NAME); }

/** Default isolated home for oh-my-dsh (~/.oh-my-dsh, dev ~/.oh-my-dsh-dev). */
function defaultAppHome(isDev) {
  return path.join(os.homedir(), isDev ? DEV_APP_HOME_NAME : APP_HOME_NAME);
}

/** Resolve the dsh data home: explicit arg > $DSH_HOME > ~/.oh-my-dsh. */
function dshHome(explicit) {
  if (explicit && String(explicit).trim()) return String(explicit).trim();
  const env = process.env.DSH_HOME;
  if (env && env.trim()) return env.trim();
  return defaultAppHome(false);
}

function shellRoot(explicit) { return path.join(dshHome(explicit), SHELL_ROOT); }
function shellDir(explicit) { return path.join(shellRoot(explicit), 'shell'); }
function browserDir(explicit) { return path.join(shellRoot(explicit), 'browser'); }
function repoWikiDir(explicit) { return path.join(shellRoot(explicit), 'repo-wiki'); }
function channelRuntimeDir(explicit) { return path.join(shellRoot(explicit), 'channel-runtime'); }
function channelsDir(explicit) { return path.join(shellRoot(explicit), 'channels'); }
function tokensDir(explicit) { return path.join(shellRoot(explicit), 'tokens'); }
function ghTokenPath(explicit) { return path.join(shellRoot(explicit), 'gh-token'); }
function browserPortPath(explicit) { return path.join(shellRoot(explicit), 'browser-api.port'); }
function shellPortPath(explicit) { return path.join(shellRoot(explicit), 'shell-api.port'); }

/**
 * Legacy $DSH_HOME-root entries -> new shell-root entries. Order matters:
 * browser is moved before browser-dev, so a home that has both keeps the
 * canonical profile and leaves the (stale) dev one alone rather than clobbering.
 */
const LEGACY_MOVES = [
  ['shell', 'shell'],
  ['browser', 'browser'],
  ['browser-dev', 'browser'],
  ['repo-wiki', 'repo-wiki'],
  ['channel-runtime', 'channel-runtime'],
  ['channels', 'channels'],
  ['tokens', 'tokens'],
  ['gh-token', 'gh-token'],
  ['browser-api.port', 'browser-api.port'],
  ['shell-api.port', 'shell-api.port'],
];

/**
 * One-time, idempotent move of legacy $DSH_HOME-root shell data into
 * $DSH_HOME/oh-my-dsh/. Never overwrites an existing target; a failed rename
 * leaves the source in place. Returns the list of "old -> new" names moved
 * (for logging); absent/skipped entries are not reported.
 */
function migrateLegacyLayout(explicit, opts = {}) {
  const home = dshHome(explicit);
  const root = shellRoot(home);
  const moved = [];
  for (const [oldName, newName] of LEGACY_MOVES) {
    const from = path.join(home, oldName);
    try { fs.lstatSync(from); } catch { continue; }
    const to = path.join(root, newName);
    if (fs.existsSync(to)) continue;   // keep the new data, never overwrite
    try {
      fs.mkdirSync(path.dirname(to), { recursive: true });
      fs.renameSync(from, to);
      moved.push(oldName + ' -> ' + newName);
    } catch {
      // cross-device or permissions: keep the source, try again next launch
    }
  }
  writeRollbackGuide(root, moved, opts);
  return moved;
}

function homeMigrationGuidePath(home) {
  return path.join(shellRoot(home), HOME_MIGRATION_FILE);
}

function homeMigrationMarkerPath(home) {
  return path.join(shellRoot(home), HOME_MIGRATION_MARKER);
}

/** Read the migration marker, or null when it does not exist / is unreadable. */
function readHomeMigrationMarker(home) {
  try {
    const raw = fs.readFileSync(homeMigrationMarkerPath(home), 'utf8');
    const obj = JSON.parse(raw);
    return obj && typeof obj === 'object' && !Array.isArray(obj) ? obj : null;
  } catch {
    return null;
  }
}

/** Write the migration marker (best effort; returns whether it was written). */
function writeHomeMigrationMarker(home, record) {
  try {
    const file = homeMigrationMarkerPath(home);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, JSON.stringify(record, null, 2) + '\n', 'utf8');
    return true;
  } catch {
    return false;
  }
}

/** Plain-text (bilingual) note explaining the home-isolation migration and how to restore. */
function renderHomeMigrationGuide({ from, to, at = new Date().toISOString(), appVersion = '' } = {}) {
  const ver = appVersion ? '`' + appVersion + '`' : '（未知）';
  const devNote = String(to || '').includes('.oh-my-dsh-dev')
    ? '开发版目录是 `~/.oh-my-dsh-dev`（旧开发版为 `~/.dsh-dev`）。'
    : '';
  return [
    '# oh-my-dsh 数据目录迁移 / 还原说明',
    '',
    '生成时间：`' + at + '`　App 版本：' + ver,
    '',
    'oh-my-dsh 已把 **dsh 数据主目录**从 `' + from + '` 迁移到 `' + to + '`。',
    'oh-my-dsh 里启动的 dsh 之后只读写这个独立目录；在终端直接运行官方 `dsh` 仍使用默认目录。',
    devNote,
    '',
    '## 还原回官方默认目录',
    '',
    '1. 退出 oh-my-dsh；',
    '2. 在菜单选择「设置 → 还原为官方数据目录…」，或手动执行：',
    '',
    '```bash',
    '# 先把之后重新创建的官方目录挪到备份位置（不存在则跳过）',
    '[ -e "$HOME/.dsh" ] && mv "$HOME/.dsh" "$HOME/.dsh.oh-my-dsh-backup-$(date +%s)"',
    'mv "$HOME/.oh-my-dsh" "$HOME/.dsh"',
    '# 开发版：mv "$HOME/.oh-my-dsh-dev" "$HOME/.dsh-dev"',
    '```',
    '',
    '还原后再次启动 oh-my-dsh 会继续使用官方目录，除非在菜单里重新启用独立目录。',
    '',
    '---',
    '',
    '# oh-my-dsh data home migration / restore',
    '',
    'oh-my-dsh moved the **dsh data home** from `' + from + '` to `' + to + '`.',
    'The dsh launched by oh-my-dsh now uses only that isolated directory; running the official `dsh`',
    'in a terminal keeps using the default home.',
    '',
    'To restore the official default: quit oh-my-dsh, use Settings → Restore Official Data Directory…,',
    'or run the bash commands above. Restarting oh-my-dsh afterwards keeps using the official home until',
    'the isolated directory is enabled again from the menu.',
    '',
  ].join('\n');
}

/**
 * Whether a dsh home was ever used by oh-my-dsh. Official-only homes (sessions,
 * storages, settings.yaml, skills ...) have no `oh-my-dsh/` shell root and must
 * not be imported; very old app versions kept shell data at the root instead.
 */
function hasOhMyDshData(home) {
  if (fs.existsSync(path.join(home, SHELL_ROOT))) return true;
  return LEGACY_MOVES.some(([name]) => fs.existsSync(path.join(home, name)));
}

/**
 * First-launch migration decided by the migration marker at
 * \$DSH_HOME/oh-my-dsh/home-migration.json:
 *   - marker present -> never migrate again (even if the old dir reappeared);
 *   - no source -> record a "no-source" marker so a later official dir is not imported;
 *   - source has no oh-my-dsh data (official dsh only) -> record "no-oh-my-dsh", never move it;
 *   - source only -> rename the whole home (fast, same volume);
 *   - source + target -> move only missing top-level entries, never overwrite; conflicts stay in the source;
 *   - after the decision the marker is written (and a restore guide after a real move).
 */
function migrateIsolatedHome({ from, to, appVersion = '', at = new Date().toISOString() } = {}) {
  if (!from || !to || path.resolve(from) === path.resolve(to)) {
    return { migrated: false, from, to, reason: 'invalid' };
  }
  const marker = homeMigrationMarkerPath(to);
  const prior = readHomeMigrationMarker(to);
  if (prior) {
    return { migrated: false, from: prior.from || from, to, reason: 'already-migrated', marker, record: prior };
  }
  const base = { version: 1, from, to, at, appVersion };

  if (!fs.existsSync(from)) {
    writeHomeMigrationMarker(to, { ...base, migrated: false, reason: 'no-source', moved: [], conflicts: [] });
    return { migrated: false, from, to, reason: 'no-source', marker };
  }
  // A home used only by the official `dsh` must NOT be moved: keep it untouched
  // and record the decision so this check never runs again.
  if (!hasOhMyDshData(from)) {
    writeHomeMigrationMarker(to, { ...base, migrated: false, reason: 'no-oh-my-dsh', moved: [], conflicts: [] });
    return { migrated: false, from, to, reason: 'no-oh-my-dsh', marker };
  }

  const moved = [];
  const conflicts = [];
  try {
    if (!fs.existsSync(to)) {
      fs.mkdirSync(path.dirname(to), { recursive: true });
      fs.renameSync(from, to);
      moved.push(path.basename(from));
      writeHomeMigrationMarker(to, { ...base, migrated: true, reason: 'migrated', moved, conflicts });
      const guide = homeMigrationGuidePath(to);
      fs.mkdirSync(path.dirname(guide), { recursive: true });
      fs.writeFileSync(guide, renderHomeMigrationGuide({ from, to, at, appVersion }), 'utf8');
      return { migrated: true, from, to, reason: 'migrated', moved, conflicts, marker, guide };
    }

    // Target already exists without a marker (e.g. an early/failed run): merge
    // missing top-level entries only; never overwrite the target's own data.
    for (const name of fs.readdirSync(from)) {
      const src = path.join(from, name);
      const dest = path.join(to, name);
      if (fs.existsSync(dest)) { conflicts.push(name); continue; }
      fs.renameSync(src, dest);
      moved.push(name);
    }
    const reason = conflicts.length ? 'merged-with-conflicts' : 'merged';
    writeHomeMigrationMarker(to, { ...base, migrated: moved.length > 0, reason, moved, conflicts });
    let guide = null;
    if (moved.length > 0) {
      guide = homeMigrationGuidePath(to);
      fs.mkdirSync(path.dirname(guide), { recursive: true });
      fs.writeFileSync(guide, renderHomeMigrationGuide({ from, to, at, appVersion }), 'utf8');
    }
    return { migrated: moved.length > 0, from, to, reason, moved, conflicts, marker, guide };
  } catch (e) {
    return { migrated: false, from, to, reason: 'failed', error: e && e.message ? e.message : String(e), moved, conflicts, marker };
  }
}

/**
 * Restore the isolated home back to the official default. If the official
 * directory was recreated in the meantime it is kept as a timestamped backup
 * (never overwritten); a failed rename restores that backup in place.
 */
function restoreIsolatedHome({ appHome, official = officialHome(), at = new Date().toISOString() } = {}) {
  if (!appHome) return { restored: false, reason: 'invalid' };
  if (path.resolve(appHome) === path.resolve(official)) return { restored: false, reason: 'same' };
  if (!fs.existsSync(appHome)) return { restored: false, reason: 'no-source', from: appHome, to: official };
  let backup = null;
  try {
    if (fs.existsSync(official)) {
      const stamp = String(at).replace(/[^0-9A-Za-z]+/g, '-').replace(/^-+|-+$/g, '') || String(Date.now());
      backup = official + '.oh-my-dsh-backup-' + stamp;
      let n = 1;
      while (fs.existsSync(backup)) backup = official + '.oh-my-dsh-backup-' + stamp + '-' + (n++);
      fs.renameSync(official, backup);
    }
    fs.mkdirSync(path.dirname(official), { recursive: true });
    fs.renameSync(appHome, official);
  } catch (e) {
    if (backup && !fs.existsSync(official) && fs.existsSync(backup)) {
      try { fs.renameSync(backup, official); } catch { /* best effort */ }
    }
    return { restored: false, reason: 'failed', from: appHome, to: official, error: e && e.message ? e.message : String(e) };
  }
  // The isolated-home decision marker is meaningless in official mode; remove
  // it so re-enabling the isolated home starts from a clean migration decision.
  try { fs.unlinkSync(homeMigrationMarkerPath(official)); } catch { /* best effort */ }
  return { restored: true, reason: 'restored', from: appHome, to: official, backup };
}

function rollbackGuidePath(explicit) {
  return path.join(shellRoot(explicit), ROLLBACK_FILE);
}

/** Plain-text (bilingual) rollback note for a human. */
function renderRollbackGuide({ moved = [], at = new Date().toISOString(), appVersion = '' } = {}) {
  const movedList = moved.length
    ? moved.map((m) => '  - `' + m + '`').join('\n')
    : '  - （无：本机此前已完成迁移）';
  const ver = appVersion ? '`' + appVersion + '`' : '（未知）';
  return [
    '# oh-my-dsh 壳层数据目录迁移 / 回退说明',
    '',
    '生成时间：`' + at + '`　App 版本：' + ver,
    '',
    'oh-my-dsh 已把**壳层自己的工作数据**从 `$DSH_HOME` 根目录收敛到 `$DSH_HOME/oh-my-dsh/` 下',
    '（与 `projects/` 并列）。dsh 自有的 `sessions/`、`storages/`、`settings.yaml` 以及',
    '上游契约路径 `$DSH_HOME/skills/` **未改动**。迁移是同卷 `rename`：数据未复制、未丢失。',
    '',
    '本次实际迁移：',
    movedList,
    '',
    '## 回退到只认旧根目录的旧版 App',
    '',
    '1. 退出 oh-my-dsh；',
    '2. 在终端执行（默认 `$DSH_HOME=~/.oh-my-dsh`）：',
    '',
    '```bash',
    'H="${DSH_HOME:-$HOME/.oh-my-dsh}"',
    'for n in shell browser repo-wiki channel-runtime channels tokens gh-token browser-api.port shell-api.port; do',
    '  [ -e "$H/$n" ] && continue            # 目标已存在，跳过（不覆盖）',
    '  [ -e "$H/oh-my-dsh/$n" ] && mv "$H/oh-my-dsh/$n" "$H/$n"',
    'done',
    '# 开发版（DSH_DEV_BUILD）旧路径是 browser-dev 而非 browser：',
    '# [ -e "$H/browser-dev" ] || { [ -e "$H/browser" ] && mv "$H/browser" "$H/browser-dev"; }',
    '```',
    '',
    '3. 重新打开旧版 App。',
    '',
    '说明：反向移动前请先退出 App；重新升级到新版会再次自动归位。此文件由壳层迁移时生成，可安全删除。',
    '',
    '---',
    '',
    '# oh-my-dsh shell data directory migration / rollback',
    '',
    'The shell moved its own work data from the `$DSH_HOME` root into `$DSH_HOME/oh-my-dsh/`',
    '(next to `projects/`). dsh\'s own `sessions/`, `storages/`, `settings.yaml` and the upstream',
    'contract path `$DSH_HOME/skills/` are untouched. It was a same-volume rename: nothing was',
    'copied or lost.',
    '',
    'To roll back to an older app that only reads the root paths: quit oh-my-dsh, run the bash',
    'loop above, then relaunch the older app. Re-upgrading to a newer version moves the data back',
    'automatically. This file is generated by the shell and can be deleted safely.',
    '',
  ].join('\n');
}

/** Write the rollback note; keep the first record when nothing new was moved. */
function writeRollbackGuide(root, moved, opts = {}) {
  const file = path.join(root, ROLLBACK_FILE);
  if (!moved.length && fs.existsSync(file)) return file;
  try {
    fs.mkdirSync(root, { recursive: true });
    fs.writeFileSync(file, renderRollbackGuide({ moved, at: opts.at, appVersion: opts.appVersion }), 'utf8');
  } catch { /* best effort */ }
  return file;
}

module.exports = {
  SHELL_ROOT,
  OFFICIAL_HOME_NAME,
  APP_HOME_NAME,
  DEV_APP_HOME_NAME,
  LEGACY_DEV_HOME_NAME,
  HOME_MIGRATION_FILE,
  HOME_MIGRATION_MARKER,
  officialHome,
  defaultAppHome,
  dshHome,
  shellRoot,
  shellDir,
  browserDir,
  repoWikiDir,
  channelRuntimeDir,
  channelsDir,
  tokensDir,
  ghTokenPath,
  browserPortPath,
  shellPortPath,
  migrateLegacyLayout,
  ROLLBACK_FILE,
  rollbackGuidePath,
  renderRollbackGuide,
  homeMigrationGuidePath,
  homeMigrationMarkerPath,
  hasOhMyDshData,
  readHomeMigrationMarker,
  writeHomeMigrationMarker,
  renderHomeMigrationGuide,
  migrateIsolatedHome,
  restoreIsolatedHome,
  writeRollbackGuide,
};
