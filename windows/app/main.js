// The part of Bryathlon that talks to Windows: the window, files, Bluetooth chooser, Strava and sleep settings.
const { app, BrowserWindow, Menu, clipboard, dialog, ipcMain, net, powerSaveBlocker, protocol, safeStorage, session, shell } = require('electron');
const fs = require('node:fs'), path = require('node:path'), url = require('node:url');
const { Strava } = require('./strava.js');

const ROOT = __dirname, PAGE = 'app://bryathlon/index.html';
// For trying the app out without a trainer: BRYATHLON_SIM=1. BRYATHLON_HOME keeps a trial's files apart from the real ones.
const SIM = process.env.BRYATHLON_SIM === '1', HOME = process.env.BRYATHLON_HOME;
if (HOME) { app.setPath('userData', path.join(HOME, 'data')); app.setPath('documents', path.join(HOME, 'Documents')); }
app.setAppUserModelId('Bryathlon');
protocol.registerSchemesAsPrivileged([{ scheme: 'app', privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true } }]);
if (!app.requestSingleInstanceLock()) app.exit(0);

let win = null, riding = false, blocker = null, wentFull = false, mayClose = false, strava = null, choose = null;
const data = f => path.join(app.getPath('userData'), f), docs = (...p) => path.join(app.getPath('documents'), ...p);
const RIDES = () => docs('Bryathlon', 'Rides'), WORKOUTS = () => docs('Bryathlon', 'Workouts'), ZWIFT = () => docs('Zwift', 'Workouts');
const readJSON = (f, fallback) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return fallback; } };
/** Write beside the file, then swap it in, so a crash can't leave half a file. */
function write(f, bytes) { fs.mkdirSync(path.dirname(f), { recursive: true }); const t = f + '.new'; fs.writeFileSync(t, bytes); fs.renameSync(t, f); }
const inside = (f, dir) => { const r = path.relative(path.resolve(dir), path.resolve(f)); return !!r && !r.startsWith('..') && !path.isAbsolute(r); };
const plain = name => typeof name === 'string' && /^[^\\/:*?"<>|\0]{1,180}$/.test(name) && !name.startsWith('.');

function log(name, line) {
  if (!/^[a-z]{1,20}$/.test(name)) return;
  try {
    const dir = data('logs'), f = path.join(dir, `${name}.log`); fs.mkdirSync(dir, { recursive: true });
    if (fs.existsSync(f) && fs.statSync(f).size > 1e6) fs.renameSync(f, f + '.old');
    fs.appendFileSync(f, `${new Date().toISOString()}  ${String(line).slice(0, 500)}\n`);
  } catch {}
}

// ───── Workouts ─────
const isZWO = f => f.toLowerCase().endsWith('.zwo');
function firstRun() {
  if (fs.existsSync(WORKOUTS())) return;
  fs.mkdirSync(WORKOUTS(), { recursive: true });
  for (const f of fs.readdirSync(path.join(ROOT, 'workouts')).filter(isZWO)) fs.writeFileSync(path.join(WORKOUTS(), f), fs.readFileSync(path.join(ROOT, 'workouts', f)));
}
function listWorkouts() {
  const out = [], look = (dir, deep) => {
    let list = []; try { list = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const e of list) {
      const f = path.join(dir, e.name);
      if (e.isDirectory() && deep) look(f, false);
      else if (e.isFile() && isZWO(e.name)) try { if (fs.statSync(f).size < 2e6) out.push({ path: f, name: e.name.slice(0, -4), text: fs.readFileSync(f, 'utf8') }); } catch {}
    }
  };
  look(WORKOUTS(), false); look(ZWIFT(), true); return out;
}

// ───── Ride titles: kept in ride-names.json beside the .FIT files, which have no field Strava reads a title from ─────
const NAMES = () => path.join(RIDES(), 'ride-names.json');
function rideNames() { const n = readJSON(NAMES(), {}); return { names: n?.names && typeof n.names === 'object' ? n.names : {}, unfinished: n?.unfinished ?? null }; }
function editNames(f) { try { const n = rideNames(); f(n); if (fs.existsSync(RIDES())) write(NAMES(), JSON.stringify(n, null, 1)); } catch (e) { log('app', `ride names: ${e.message}`); } }      // a lost title must not lose the ride
const remember = (f, title, unfinished) => editNames(n => { const b = path.basename(f); n.names[b] = String(title).slice(0, 300); n.unfinished = unfinished ? b : null; });
const titleOf = f => { const t = rideNames().names[path.basename(f)]; return typeof t === 'string' ? t : 'Bryathlon Ride'; };
const aRide = f => { if (typeof f !== 'string' || !f.endsWith('.fit') || !inside(f, RIDES())) throw new Error('Not one of your rides.'); return f; };

// ───── What the screens may ask for ─────
const calls = {
  listWorkouts,
  saveWorkout(name, text, replace) {
    if (!plain(name) || !isZWO(name)) throw new Error('That name can’t be used for a file.');
    const f = path.join(WORKOUTS(), name); if (fs.existsSync(f) && !replace) return { exists: true, path: f };
    write(f, String(text)); return { path: f };
  },
  async trashWorkout(f) { if (!isZWO(f) || !(inside(f, WORKOUTS()) || inside(f, ZWIFT()))) throw new Error('Not one of your workouts.'); await shell.trashItem(path.resolve(f)); },
  async openWorkout() {
    const r = await dialog.showOpenDialog(win, { title: 'Open workout', filters: [{ name: 'Zwift workout', extensions: ['zwo'] }], properties: ['openFile'] });
    const f = r.filePaths[0]; return r.canceled || !f ? null : { path: f, name: path.basename(f).replace(/\.zwo$/i, ''), text: fs.readFileSync(f, 'utf8') };
  },
  reveal(f) { if (!(inside(f, docs('Bryathlon')) || inside(f, ZWIFT()))) throw new Error('Not a Bryathlon file.'); shell.showItemInFolder(path.resolve(f)); },
  /** Writes a ride and remembers its title. `draft` = the file it already has (written when STOP was pressed). */
  saveRide(name, bytes, title, unfinished, draft) {
    if (!plain(name) || !name.endsWith('.fit')) throw new Error('Bad file name.');
    let f = draft == null ? path.join(RIDES(), name) : aRide(draft); if (draft == null) for (let i = 2; fs.existsSync(f); i++) f = path.join(RIDES(), name.replace('.fit', `_${i}.fit`));
    write(f, Buffer.from(bytes)); remember(f, title, unfinished); return f;
  },
  nameRide(f, title) { remember(aRide(f), title, true); },
  /** Takes a draft away: to the Recycle Bin (true if it got there) or for good. */
  async dropRide(f, bin) {
    editNames(n => { n.unfinished = null; if (f) delete n.names[path.basename(f)]; }); if (!f) return false; aRide(f);
    if (bin) try { await shell.trashItem(path.resolve(f)); return true; } catch (e) { log('app', `recycle bin: ${e.message}`); }
    fs.rmSync(f, { force: true }); return false;
  },
  /** The ride that was waiting in the pop-up when the app last closed, if its file is still there. */
  takeUnfinished() {
    const f = rideNames().unfinished; if (typeof f !== 'string' || !plain(f)) return null; editNames(n => { n.unfinished = null; });
    const p = path.join(RIDES(), f); return fs.existsSync(p) ? { path: p, title: titleOf(p) } : null;
  },
  latestRide() { try { const f = fs.readdirSync(RIDES()).filter(f => f.endsWith('.fit')).map(f => path.join(RIDES(), f)).sort((a, b) => fs.statSync(b).mtimeMs - fs.statSync(a).mtimeMs)[0]; return f ? { path: f, title: titleOf(f) } : null; } catch { return null; } },
  openMain() {
    win.setResizable(true); win.setMaximizable(true); win.setMinimumSize(900, 600);
    const { width, height } = require('electron').screen.getDisplayMatching(win.getBounds()).workAreaSize;
    win.setSize(Math.min(1440, width), Math.min(900, height)); win.center(); if (width < 1500 && !HOME) win.maximize();
  },
  riding(on) {
    riding = !!on;
    if (riding && blocker == null) blocker = powerSaveBlocker.start('prevent-display-sleep');
    if (!riding && blocker != null) { powerSaveBlocker.stop(blocker); blocker = null; }
    if (HOME) return;
    if (riding && !win.isFullScreen()) { wentFull = true; win.setFullScreen(true); } else if (!riding && wentFull) { wentFull = false; win.setFullScreen(false); }
  },
  fullScreen() { wentFull = false; win.setFullScreen(!win.isFullScreen()); },
  quit() { mayClose = true; win.close(); },
  copy(text) { clipboard.writeText(String(text)); },
  strava(what, ...args) {
    if (!['connect', 'cancel', 'setKeys', 'disconnect', 'forgetApp', 'upload', 'setAuto', 'openSettings', 'openActivity'].includes(what)) throw new Error('Unknown request.');
    if (what === 'upload' && !(inside(args[0], RIDES()) && args[0].endsWith('.fit'))) throw new Error('Not one of your rides.');
    return strava[what](...args);
  },
};
const ours = e => e.senderFrame === win?.webContents.mainFrame && e.senderFrame.url.startsWith('app://bryathlon/');
ipcMain.handle('call', (e, name, ...args) => { if (!ours(e) || !Object.hasOwn(calls, name)) throw new Error('Not allowed.'); return calls[name](...args); });
ipcMain.on('boot', e => { e.returnValue = ours(e) ? { settings: readJSON(data('settings.json'), {}), flags: { simulate: SIM, debug: !!HOME }, strava: strava.state, version: app.getVersion() } : null; });
let saving = null, latest = null;
const saveNow = () => { clearTimeout(saving); saving = null; if (latest) try { write(data('settings.json'), JSON.stringify(latest, null, 1)); latest = null; } catch (x) { log('app', `settings: ${x.message}`); } };
ipcMain.on('settings', (e, s) => { if (!ours(e)) return; latest = s; saving ??= setTimeout(saveNow, 300); });
ipcMain.on('log', (e, name, line) => { if (ours(e)) log(name, line); });

// ───── Bluetooth: the page asks, Windows searches, and the page picks from the list ─────
ipcMain.on('bt-request', (e, { kind, token }) => {
  if (!ours(e) || SIM) return;
  // Searching needs a click in ordinary web pages; the `true` says this one is allowed without.
  win.webContents.executeJavaScript(`window.btRequest(${JSON.stringify({ kind: String(kind), token: Number(token) })})`, true).catch(x => log('bluetooth', x.message));
});
ipcMain.on('bt-choose', (e, id) => { if (!ours(e) || !choose) return; const c = choose; choose = null; c(String(id)); });

let leaving = false;      // the page ending is expected then
function open() {
  win = new BrowserWindow({
    width: 640, height: 372, useContentSize: true, resizable: false, maximizable: false, show: false, center: true, title: 'Bryathlon', backgroundColor: '#286291', autoHideMenuBar: true,
    icon: path.join(ROOT, 'img', 'icon.png'), webPreferences: { preload: path.join(ROOT, 'preload.js'), sandbox: true, contextIsolation: true, nodeIntegration: false, backgroundThrottling: false, autoplayPolicy: 'no-user-gesture-required', spellcheck: false },
  });
  const w = win.webContents;
  w.on('select-bluetooth-device', (e, list, cb) => { e.preventDefault(); choose = cb; w.send('bt-devices', list.map(d => ({ id: d.deviceId, name: d.deviceName }))); });
  w.setWindowOpenHandler(() => ({ action: 'deny' })); w.on('will-navigate', e => e.preventDefault());
  w.on('console-message', e => { if (e.level === 'error' || e.level === 'warning') log('app', e.message); });
  w.on('render-process-gone', (_, d) => { riding = false; log('app', `page stopped: ${d.reason}`); if (d.reason !== 'clean-exit' && !leaving) { dialog.showErrorBox('Bryathlon stopped', 'Something went wrong with the graphics or memory. Please start Bryathlon again.'); app.exit(1); } });
  win.on('unresponsive', () => { mayClose = true; }); win.on('responsive', () => { mayClose = false; });
  win.on('close', e => { if (riding && !mayClose) { e.preventDefault(); w.send('ask-quit'); } });
  win.on('session-end', () => { leaving = true; saveNow(); });      // Windows is shutting down
  win.on('closed', () => { leaving = true; });
  win.once('ready-to-show', () => { if (process.env.BRYATHLON_HIDDEN !== '1') win.show(); });
  win.loadURL(PAGE);
}

app.on('second-instance', () => { if (win) { if (win.isMinimized()) win.restore(); win.focus(); } });
app.on('window-all-closed', () => app.quit());
app.on('before-quit', () => { leaving = true; saveNow(); });
app.whenReady().then(() => {
  Menu.setApplicationMenu(null);
  protocol.handle('app', r => {
    const f = path.join(ROOT, decodeURIComponent(new URL(r.url).pathname));
    return inside(f, ROOT) ? net.fetch(url.pathToFileURL(f).href) : new Response('', { status: 404 });
  });
  const s = session.defaultSession;
  s.setPermissionRequestHandler((_, what, done) => { log('app', `permission not given: ${what}`); done(false); });
  s.setPermissionCheckHandler((_, what) => what === 'bluetooth');
  // Straps and trainers don't need pairing; if Windows wants a plain yes for one you picked, give it. Never a code.
  s.setBluetoothPairingHandler?.((d, done) => done({ confirmed: d.pairingKind === 'confirm' }));
  strava = new Strava({
    file: data('strava.json'), write, fetch: (u, o) => net.fetch(u, o), openExternal: u => shell.openExternal(u), changed: st => win?.webContents.send('strava', st), focus: () => win?.focus(),
    lock: t => { if (!safeStorage.isEncryptionAvailable()) throw new Error('Windows couldn’t protect your Strava keys, so they weren’t saved.'); return safeStorage.encryptString(t).toString('base64'); },
    unlock: t => safeStorage.decryptString(Buffer.from(t, 'base64')),
  });
  try { firstRun(); } catch (e) { log('app', `workouts: ${e.message}`); }
  open();
});
