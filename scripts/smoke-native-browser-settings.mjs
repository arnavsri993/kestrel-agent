import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdtemp, mkdir, readFile, realpath, rm, writeFile } from 'node:fs/promises';
import { createServer as createHttpServer } from 'node:http';
import { createServer as createHttpsServer } from 'node:https';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { deflateSync } from 'node:zlib';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from '@playwright/test';
import { candidateDigest } from './native-retirement-evidence.mjs';
import { selectSettingsSection } from './desktop-browser-test-helpers.mjs';
import { selectNativeBrowserFixtureStorage, prepareNativeBrowserFixtureProfile, nativeBrowserFixtureStorageArgs,
 nativeBrowserFixtureStorageEnv, captureNativeBrowserFixtureStorage, assertNativeBrowserFixtureStopped } from './native-browser-fixture-storage.mjs';

// This test launches only a caller-selected, noncanonical candidate with a new
// private profile. Never use it to exercise the user's installed application.
assert(process.env.KESTREL_NATIVE_TEST_APP, 'Set KESTREL_NATIVE_TEST_APP to the exact disposable candidate.');
const storage = await selectNativeBrowserFixtureStorage({ candidate: resolve(process.env.KESTREL_NATIVE_TEST_APP), root: process.cwd() });
const app = storage.candidate;
assert.equal(storage.mode, process.env.KESTREL_TEST_NATIVE_LOCAL_VAULT === '1' ? 'production-vault' : 'test-key');
const canonical = await realpath('/Applications/Kestrel.app').catch(() => '/Applications/Kestrel.app');
assert.notEqual(app, canonical, 'The canonical app cannot be used by this canary.');
assert(app.endsWith('.app'), 'Candidate must be an app bundle.');
const executable = join(app, 'Contents/MacOS/Kestrel');
await readFile(executable);
const candidateExecutable = await realpath(executable);
const processRows = execFileSync('/bin/ps', ['-axo', 'pid=,comm='], { encoding: 'utf8' }).split('\n');
for (const row of processRows) {
 const match = row.trim().match(/^(\d+)\s+(.+)$/);
 if (!match || !match[2].endsWith('/Contents/MacOS/Kestrel')) continue;
 const existing = await realpath(match[2]).catch(() => '');
 assert.notEqual(existing, candidateExecutable, 'The candidate is already running; the canary requires its own single instance.');
}
const profile = await realpath(await mkdtemp(join(tmpdir(), 'kestrel-chromium-desktop-canary-')));
let testAssets;
const discardFixtureSetup = async () => {
 await rm(profile, { recursive: true, force: true });
 if (testAssets) await rm(testAssets, { recursive: true, force: true });
};
try {
 await prepareNativeBrowserFixtureProfile({ profile, storage });
 testAssets = await realpath(await mkdtemp(join(tmpdir(), 'kestrel-chromium-browser-settings-assets-')));
}
catch (error) { await discardFixtureSetup(); throw error; }
const helper = join(testAssets, 'send-external-url');
const passwordFillKey = join(testAssets, 'password-fill-key.pem');
const passwordFillCertificate = join(testAssets, 'password-fill-certificate.pem');
const passwordFillOpenSslConfig = join(testAssets, 'password-fill-openssl.cnf');
try {
 execFileSync('/usr/bin/xcrun', ['clang++', '-std=c++17', '-fobjc-arc', '-framework', 'Foundation', resolve('apps/native-chromium-host/tests/send_external_url.mm'), '-o', helper], { timeout: 30000, stdio: 'pipe' });
 await writeFile(passwordFillOpenSslConfig, '[req]\ndistinguished_name=dn\nx509_extensions=v3_req\nprompt=no\n[dn]\nCN=Kestrel local password-fill test\n[v3_req]\nsubjectAltName=@alt_names\n[alt_names]\nDNS.1=localhost\nIP.1=127.0.0.1\n', { mode: 0o600 });
 execFileSync('/usr/bin/openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-days', '1', '-keyout', passwordFillKey, '-out', passwordFillCertificate, '-config', passwordFillOpenSslConfig], { timeout: 30000, stdio: 'pipe' });
 await rm(passwordFillOpenSslConfig, { force: true });
}
catch (error) { await discardFixtureSetup(); throw error; }
const evidence = resolve(process.env.KESTREL_NATIVE_SETTINGS_EVIDENCE || '.tmp/native-browser-settings-evidence');
await mkdir(evidence, { recursive: true, mode: 0o700 });
const receipt = { version: 1, startedAt: new Date().toISOString(), candidate: app, candidateSha256: await candidateDigest(app), storageMode: storage.mode, launches: [], stops: [], phases: [] };
const server = createHttpServer((req, res) => { res.writeHead(200, { 'content-type': 'text/html' }); res.end('<!doctype html><title>Owned URL canary</title><h1>Owned URL canary</h1>'); });
const passwordFillHtml = '<!doctype html><title>Kestrel password fill canary</title><form><label>Login name <input id="username" type="email" autocomplete="username"></label><label>Password <input id="password" type="password" autocomplete="current-password"></label><label>First name <input id="given-name" autocomplete="given-name"></label><label>Email <input id="email" type="email" autocomplete="email" value="existing@example.invalid"></label></form>';
const passwordSaveHtml = '<!doctype html><title>Kestrel password save canary</title><form method="post" action="/signed-in"><label>Login name <input id="save-username" name="username" type="email" autocomplete="username" required></label><label>Password <input id="save-password" name="password" type="password" autocomplete="current-password" required></label><button type="submit">Sign in</button></form>';
const passwordFillServer = createHttpsServer({ key: await readFile(passwordFillKey), cert: await readFile(passwordFillCertificate) }, (req, res) => {
	if (req.url === '/signed-in' && req.method === 'POST') {
		req.resume();
		res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); res.end('<!doctype html><title>Signed in</title><h1>Signed in</h1>');
		return;
	}
	const body = req.url === '/login' ? passwordFillHtml : req.url === '/save-login' ? passwordSaveHtml : undefined;
	if (!body) { res.writeHead(404); res.end(); return; }
	res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); res.end(body);
});
await Promise.all([
 new Promise((done, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', done); }),
 new Promise((done, reject) => { passwordFillServer.once('error', reject); passwordFillServer.listen(0, '127.0.0.1', done); }),
]);
const origin = `http://127.0.0.1:${server.address().port}`;
const passwordFillOrigin = `https://127.0.0.1:${passwordFillServer.address().port}`;
const passwordFillUrl = `${passwordFillOrigin}/login`;
const passwordSaveUrl = `${passwordFillOrigin}/save-login`;
let child, browser, endpoint, output = '', home, settings;
let passwordSaveFixtureUsername;
let currentOperation = 'launch native Chromium candidate';
const generatedFixtureValues = new Set();
const phase = (name, details = {}) => { receipt.phases.push({ phase: name, passed: true, ...details }); currentOperation = name; console.log(`PASS ${name}`); };
function diagnosticOutput(value) {
 return String(value)
  .replace(/\b(?:https?|chrome-extension|chrome):\/\/[^\s"'<>]+/gi, '[redacted URL]')
  .replace(/((?:api[_-]?key|token|secret|password|cookie|authorization)[=: ]+)\S+/gi, '$1[redacted]');
}
async function eventually(fn, description, timeout = 30000) {
 const end = Date.now() + timeout; let last;
 while (Date.now() < end) { try { last = await fn(); if (last) return last; } catch (error) { last = error; } await delay(150); }
 throw new Error(`${description}: ${last instanceof Error ? last.message : JSON.stringify(last)}`);
}
async function cdpTargets() { const s = await browser.newBrowserCDPSession(); try { return (await s.send('Target.getTargets')).targetInfos; } finally { await s.detach(); } }
async function windowId(targetId) { const s = await browser.newBrowserCDPSession(); try { return (await s.send('Browser.getWindowForTarget', { targetId })).windowId; } finally { await s.detach(); } }
async function targetFor(url) { return eventually(async () => (await cdpTargets()).find(t => t.type === 'page' && t.url === url), `Missing target ${url}`); }
async function pageFor(predicate) {
 let page = browser.contexts().flatMap(c => c.pages()).find(p => predicate(p.url()));
 if (page) return page;
 await eventually(async () => (await cdpTargets()).some(target => target.type === 'page' && predicate(target.url)), 'Owned target was not created');
 // CEF can create a target after Playwright auto-attachment; reconnect only to
 // the child-owned endpoint, without closing product tabs.
 await browser.close(); browser = await chromium.connectOverCDP(endpoint, { noDefaults: true });
 return eventually(() => browser.contexts().flatMap(c => c.pages()).find(p => predicate(p.url())), 'Could not attach target');
}
async function installIdentityFault(page) {
 // Fault injection is confined to this disposable first-party document. The
 // native API itself and every web tab remain unchanged.
 await page.addInitScript(() => {
  if (location.protocol !== 'chrome-extension:' || location.search) return;
  const getCurrent = chrome.tabs.getCurrent.bind(chrome.tabs);
  let calls = 0;
  chrome.tabs.getCurrent = (...args) => {
   window.__nativeIdentityAttempts = ++calls;
   if (sessionStorage.getItem('kestrel-test-document-id') === 'unavailable' || calls === 1) return Promise.resolve(undefined);
   return getCurrent(...args);
  };
 });
}
async function start(coldUrl) {
 output = '';
 assertNativeBrowserFixtureStopped(storage);
 assert.equal(await candidateDigest(app), receipt.candidateSha256);
 const args = ['--kestrel-chromium-desktop', '--kestrel-cache-path', profile, '--kestrel-durable-profile', ...nativeBrowserFixtureStorageArgs(storage), '--remote-debugging-port=0', '--ignore-certificate-errors'];
 if (storage.mode === 'production-vault') {
  assert(!args.some(arg => /test-profile-key|mock-keychain|real-keychain/i.test(arg)));
  args.push('--enable-automation');
 }
 if (coldUrl) args.push(coldUrl);
 child = spawn(executable, args, { stdio: ['ignore', 'pipe', 'pipe'], env: nativeBrowserFixtureStorageEnv(storage) });
 receipt.launches.push({ pid: child.pid });
 child.stdout.on('data', b => { output += b; }); child.stderr.on('data', b => { output += b; });
 endpoint = await eventually(() => {
  assert.equal(child.exitCode, null, output);
  return output.match(/DevTools listening on (ws:\/\/127\.0\.0\.1:\d+\/devtools\/browser\/[a-f0-9-]+)/)?.[1];
 }, 'Owned DevTools endpoint missing');
 await eventually(() => {
  assert.equal(child.exitCode, null, output);
  return output.includes('KESTREL_CHROMIUM_DESKTOP_DOCUMENT_LOADED') && output.includes('KESTREL_CHROMIUM_DESKTOP_BRIDGE_READY');
 }, 'Owned UI document and authenticated bridge were not ready');
 browser = await chromium.connectOverCDP(endpoint, { noDefaults: true });
 if (storage.mode === 'production-vault') {
  const session = await browser.newBrowserCDPSession();
  try {
   const { arguments: effective } = await session.send('Browser.getBrowserCommandLine');
   assert(Array.isArray(effective) && effective.includes('--kestrel-durable-profile'));
   assert(!effective.some(arg => /^--(?:use-mock-keychain|kestrel-real-keychain|kestrel-test-profile-key)(?:=|$)/.test(arg)));
   assert(output.includes('KESTREL_NATIVE_SECRET_STORAGE selected=local-vault'));
   assert(!output.includes('KESTREL_NATIVE_SECRET_STORAGE selected=mock'));
  } finally { await session.detach(); }
 }
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 await home.waitForFunction(() => typeof window.kestrel?.request === 'function', undefined, { polling: 100 });
 await home.evaluate(() => { localStorage.setItem('kestrel:onboarded', 'yes'); localStorage.setItem('kestrel:default-browser-prompted', 'yes'); });
 await installIdentityFault(home);
 await home.reload(); await home.waitForFunction(() => typeof window.kestrel?.request === 'function', undefined, { polling: 100 });
 await home.locator('.kestrel-sidebar').waitFor();
 assert((await home.evaluate(() => window.__nativeIdentityAttempts)) >= 2, 'Transient missing native identity must recover through a fresh API read');
 return home;
}
async function stop() {
 if (!child) return;
 const current = child;
 assert(current.exitCode === null && current.signalCode === null, 'Owned candidate exited before clean shutdown');
 const exited = new Promise(done => current.once('exit', (code, signal) => done({ code, signal })));
 current.kill('SIGTERM');
 const result = await Promise.race([exited, delay(15000).then(() => null)]);
 if (!result) { current.kill('SIGKILL'); await exited; throw new Error('Owned candidate did not shut down.'); }
 assert.deepEqual(result, { code: 0, signal: null }, output);
 await browser?.close().catch(() => {}); browser = undefined;
 const deadline = Date.now() + 10000;
 for (;;) {
  try { assertNativeBrowserFixtureStopped(storage); break; }
  catch (error) { if (Date.now() >= deadline) throw error; await delay(100); }
 }
 receipt.stops.push({ pid: current.pid, ...result });
 child = undefined;
}
function crc32(bytes) { let c = 0xffffffff; for (const b of bytes) { c ^= b; for (let i = 0; i < 8; i++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1)); } return (c ^ 0xffffffff) >>> 0; }
function chunk(type, data) { const name = Buffer.from(type); const size = Buffer.alloc(4); size.writeUInt32BE(data.length); const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(Buffer.concat([name, data]))); return Buffer.concat([size, name, data, crc]); }
function imageFixture() {
 const width = 640, height = 640, rows = Buffer.alloc(height * (1 + width * 3));
 for (let y = 0; y < height; y++) randomBytes(width * 3).copy(rows, y * (1 + width * 3) + 1);
 const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(width); ihdr.writeUInt32BE(height, 4); ihdr[8] = 8; ihdr[9] = 2;
 return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0))]);
}
async function pageByNativeTabId(id) {
 return eventually(async () => {
  for (const page of browser.contexts().flatMap(context => context.pages())) {
   if (!page.url().startsWith('chrome-extension://') || !page.url().includes('/index.html')) continue;
   try { if (await page.evaluate(async () => (await chrome.tabs.getCurrent())?.id) === id) return page; } catch {}
  }
 }, `Could not attach own UI tab ${id}`);
}
async function reconnect() {
 await browser.close();
 browser = await chromium.connectOverCDP(endpoint, { noDefaults: true });
}
function ownedCorePid() {
 const rows = execFileSync('/bin/ps', ['-axo', 'pid=,ppid=,comm='], { encoding: 'utf8' }).split('\n')
  .map(line => line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/)).filter(Boolean)
  .map(match => ({ pid: Number(match[1]), ppid: Number(match[2]), command: match[3] }));
 const owned = new Set([child.pid]);
 let changed = true;
 while (changed) { changed = false; for (const row of rows) if (owned.has(row.ppid) && !owned.has(row.pid)) { owned.add(row.pid); changed = true; } }
 const nodes = rows.filter(row => owned.has(row.pid) && row.command.endsWith('/node'));
 const core = nodes.find(node => !nodes.some(other => other.ppid === node.pid));
 assert.equal(nodes.length, 3, 'Expected the owned broker, relay, and Core');
 assert(core, 'Could not identify the owned Core process');
 return core.pid;
}
async function sendOwnedUrl(url) {
 assert.equal(child.exitCode, null, 'Owned candidate is not running');
 const owned = execFileSync('/bin/ps', ['-p', String(child.pid), '-o', 'comm='], { encoding: 'utf8' }).trim();
 assert.equal(await realpath(owned), await realpath(executable), 'Owned PID no longer belongs to the candidate executable');
 const parsed = new URL(url);
 assert(['http:', 'https:'].includes(parsed.protocol) && parsed.hostname && !parsed.username && !parsed.password, 'Invalid external URL');
 execFileSync(helper, [String(child.pid), url], { timeout: 10000, stdio: 'pipe' });
}
async function state() { home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url)); const response = await home.evaluate(() => window.kestrel.request({ type: 'browser-get-state' })); assert(response.ok, response.error); return response.browserState; }
async function activateUi(page) {
 // Playwright bringToFront alone does not select a CEF Chrome tab. Ask the
 // first-party document for its own tab, then activate that exact tab.
 const tab = await page.evaluate(async () => {
  const current = await chrome.tabs.getCurrent();
  if (!Number.isInteger(current?.id) || !Number.isInteger(current?.windowId)) throw new Error('UI document has no own Chromium tab');
  await chrome.tabs.update(current.id, { active: true });
  await chrome.windows.update(current.windowId, { focused: true });
  return { id: current.id, windowId: current.windowId };
 });
 await page.bringToFront();
 await eventually(() => page.evaluate(async ({ id, windowId }) => {
  const active = await chrome.tabs.query({ active: true, windowId });
  if (active.length !== 1 || active[0].id !== id) return false;
  const stored = await chrome.storage.session.get('kestrel.native.browser.tabIds.v1');
  const mapped = stored['kestrel.native.browser.tabIds.v1']?.[String(id)];
  const response = await window.kestrel.request({ type: 'browser-get-state' });
  return !!mapped && response.ok && response.browserState?.activeTabId === mapped;
 }, tab), 'Chromium did not activate the owned UI tab');
}
async function openSettings() {
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 await activateUi(home);
 await home.getByRole('button', { name: 'Open settings', exact: true }).click();
 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
 await settings.locator('[data-app-page="settings"]').waitFor();
}
async function assertUploadedPreviewLayout() {
 const geometry = await settings.locator('.background-upload-card').evaluate(card => {
  const bounds = element => { const r=element.getBoundingClientRect(); return {left:r.left,right:r.right,top:r.top,bottom:r.bottom,width:r.width,height:r.height}; };
  return {card:bounds(card),preview:bounds(card.querySelector('.background-option-preview')),copy:bounds(card.querySelector('.background-upload-copy')),stacked:matchMedia('(max-width: 760px)').matches};
 });
 assert(geometry.preview.width>0 && geometry.preview.height>0, 'Uploaded background preview must remain visible');
 assert(geometry.preview.left>=geometry.card.left-1 && geometry.preview.right<=geometry.card.right+1, 'Uploaded background preview escaped its card');
 assert(geometry.stacked ? geometry.preview.bottom<=geometry.copy.top+1 : geometry.preview.right<=geometry.copy.left+1, 'Uploaded background preview overlaps its text or controls');
}
async function section(id, label) {
 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
 await selectSettingsSection(settings, id, label);
}
async function exerciseNativePasswordFill() {
 currentOperation = 'fill a generated login on its exact HTTPS origin';
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 const created = await home.evaluate(input => window.kestrel.request({ type: 'browser-create-tab', input, active: true }), passwordFillUrl);
 assert(created.ok, created.error);
	let loginPage = await pageFor(url => url === passwordFillUrl);
 await eventually(() => loginPage.locator('#password').isVisible(), 'HTTPS login fixture did not become visible');

 await openSettings();
	// Attaching to the new Settings target may reconnect CDP, so reacquire the
	// login page handle before using it again.
	loginPage = await pageFor(url => url === passwordFillUrl);
 await section('browser-autofill', 'Autofill');
 await settings.locator('.password-add-card > summary').click();
 const addForm = settings.locator('.password-add-form');
 const username = `kestrel-fill-${randomBytes(5).toString('hex')}`;
 const password = `Kestrel-${randomBytes(24).toString('base64url')}`;
 generatedFixtureValues.add(username);
 generatedFixtureValues.add(password);
 await addForm.getByLabel('Website').fill(passwordFillOrigin);
 await addForm.getByLabel('Login name').fill(username);
 await addForm.getByLabel('Password').fill(password);
 await addForm.getByRole('button', { name: 'Add login', exact: true }).click();
	await eventually(async () => (await settings.locator('.password-settings-message.success').innerText().catch(() => '')).includes('Saved login added.'), 'Generated login was not saved');
	const activePageAtFill = await settings.evaluate(async () => {
		const [window, tabs] = await Promise.all([
			chrome.windows.getLastFocused({ windowTypes: ['normal'] }),
			chrome.tabs.query({ active: true, lastFocusedWindow: true }),
		]);
		const tab = tabs[0];
		let protocol = '';
		try { protocol = new URL(tab?.url || '').protocol; } catch {}
		return { windowFocused: window?.focused === true, matchingWindow: tab?.windowId === window?.id, active: tab?.active === true, protocol };
	});
	receipt.passwordFillPreflight = activePageAtFill;

	const fillButton = settings.getByRole('button', { name: 'Fill 127.0.0.1 login on its matching site tab', exact: true });
 await fillButton.click();
 await eventually(async () => await loginPage.locator('#username').inputValue() === username &&
  await loginPage.locator('#password').inputValue() === password, 'Native password fill did not populate the exact-origin empty fields');
 phase('native-password-fill-exact-origin-visible-empty-fields', { origin: new URL(passwordFillUrl).origin, filledFields: 2 });

 await loginPage.locator('#username').fill('preexisting-user');
 await loginPage.locator('#password').fill('preexisting-password');
	 await activateUi(settings);
 await fillButton.click();
 await eventually(async () => (await settings.getByRole('alert').innerText().catch(() => '')).includes('empty matching login field'), 'Native password fill did not report that no empty fields were available');
 assert.equal(await loginPage.locator('#username').inputValue(), 'preexisting-user');
 assert.equal(await loginPage.locator('#password').inputValue(), 'preexisting-password');
 phase('native-password-fill-preserves-nonempty-fields');

 const wrongOriginUrl = passwordFillUrl.replace('127.0.0.1', 'localhost');
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 const wrongCreated = await home.evaluate(input => window.kestrel.request({ type: 'browser-create-tab', input, active: true }), wrongOriginUrl);
 assert(wrongCreated.ok, wrongCreated.error);
 const wrongPage = await pageFor(url => url === wrongOriginUrl);
 await eventually(() => wrongPage.locator('#password').isVisible(), 'Cross-origin HTTPS fixture did not become visible');
	 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
	 const crossOriginResult = await settings.evaluate(async () => {
	  const listing = await window.kestrel.request({ type: 'password-list' });
	  if (!listing.ok || !Array.isArray(listing.passwords) || listing.passwords.length !== 1) return { ok: false, error: 'The generated login could not be confirmed.' };
	  return window.kestrel.request({ type: 'password-fill-page', passwordId: listing.passwords[0].id });
	 });
	 assert.equal(crossOriginResult.ok, false, 'Native password fill must reject a different active HTTPS origin');
	 assert.match(crossOriginResult.error, /different HTTPS website/);
 assert.equal(await wrongPage.locator('#username').inputValue(), '');
 assert.equal(await wrongPage.locator('#password').inputValue(), '');
 phase('native-password-fill-refuses-cross-origin');

 currentOperation = 'save and fill generated personal info from the native Settings UI';
 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
 await activateUi(settings);
 await section('browser-autofill', 'Autofill');
 await settings.locator('.password-profile-card > summary').click();
 const profileForm = settings.locator('.autofill-profile-grid');
 const firstName = `KestrelFirst${randomBytes(5).toString('hex')}`;
 const email = `kestrel-${randomBytes(5).toString('hex')}@example.invalid`;
 generatedFixtureValues.add(firstName);
 generatedFixtureValues.add(email);
 await profileForm.getByLabel('First name').fill(firstName);
 await profileForm.getByLabel('Email').fill(email);
 await profileForm.getByRole('button', { name: 'Save info', exact: true }).click();
 await eventually(async () => (await settings.locator('.password-settings-message.success').innerText().catch(() => '')).includes('Form info saved securely on this Mac.'), 'Generated personal info was not saved from the native Settings UI');
 const savedProfile = await settings.evaluate(() => window.kestrel.request({ type: 'autofill-profile-get' }));
 assert(savedProfile.ok, savedProfile.error);
 assert.equal(savedProfile.autofillProfile?.['given-name'], firstName);
 assert.equal(savedProfile.autofillProfile?.email, email);

 const activeTarget = await settings.evaluate(async targetUrl => {
  const matches = (await chrome.tabs.query({})).filter(tab => tab.url === targetUrl);
  if (matches.length !== 1 || !Number.isInteger(matches[0].id) || !Number.isInteger(matches[0].windowId)) return { ok: false, count: matches.length };
  await chrome.windows.update(matches[0].windowId, { focused: true });
  await chrome.tabs.update(matches[0].id, { active: true });
  const [window, active] = await Promise.all([
   chrome.windows.getLastFocused({ windowTypes: ['normal'] }),
   chrome.tabs.query({ active: true, lastFocusedWindow: true }),
  ]);
  return { ok: window?.focused === true && active.length === 1 && active[0].id === matches[0].id && active[0].url === targetUrl };
 }, passwordFillUrl);
 assert(activeTarget.ok, 'The generated HTTPS fixture must be the active page before personal-info fill.');
 const fillProfileButton = settings.getByRole('button', { name: 'Fill matching empty fields', exact: true });
 await fillProfileButton.evaluate(button => button.click());
 await eventually(async () => (await settings.locator('.password-settings-message.success').innerText().catch(() => '')).includes('Filled saved info into matching empty fields on the active HTTPS page.'), 'Native personal-info fill did not complete from Settings');
 loginPage = await pageFor(url => url === passwordFillUrl);
 assert.equal(await loginPage.locator('#given-name').inputValue(), firstName);
 assert.equal(await loginPage.locator('#email').inputValue(), 'existing@example.invalid', 'Native personal-info fill must preserve a prefilled field.');
 phase('native-personal-info-vault-save-read-and-active-https-fill', { filledFields: 1, prefilledFieldsPreserved: true });
}
async function exerciseNativePasswordSave() {
	currentOperation = 'capture, dismiss, and explicitly save a generated HTTPS login';
	const username = `kestrel-save-${randomBytes(5).toString('hex')}@example.invalid`;
	const password = `Kestrel-${randomBytes(24).toString('base64url')}`;
	passwordSaveFixtureUsername = username;
	generatedFixtureValues.add(username);
	generatedFixtureValues.add(password);
	home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
	const nativeHomeUrl = home.url();
	const created = await home.evaluate(input => window.kestrel.request({ type: 'browser-create-tab', input, active: true }), passwordSaveUrl);
	assert(created.ok, created.error);
	let page = await pageFor(url => url === passwordSaveUrl);
	const signedInUrl = `${passwordFillOrigin}/signed-in`;
	const submitLogin = async () => {
		await page.locator('#save-username').fill(username);
		await page.locator('#save-password').fill(password);
		await page.getByRole('button', { name: 'Sign in', exact: true }).click();
		await eventually(() => page.url() === signedInUrl, 'HTTPS login did not reach the successful destination');
	};
	await submitLogin();
	let prompt = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html\?passwordOverlay=1&passwordPromptId=[0-9a-f-]{36}$/i.test(url));
	home = await pageFor(url => url === nativeHomeUrl);
	page = await pageFor(url => url === signedInUrl);
	await prompt.getByRole('dialog', { name: 'Save password' }).waitFor();
	assert(!prompt.url().includes(username) && !prompt.url().includes(password), 'Password details must never appear in the popup URL');
	assert(!(await prompt.locator('.password-overlay-card').innerText()).includes(password), 'The saved secret must never appear in the prompt text');
	await prompt.getByRole('button', { name: 'Not now', exact: true }).click();
	await eventually(async () => !(await cdpTargets()).some(target => target.type === 'page' && target.url === prompt.url()), 'Dismissed password prompt did not close');
	let listing = await home.evaluate(() => window.kestrel.request({ type: 'password-list' }));
	assert(listing.ok && !listing.passwords.some(entry => entry.username === username), 'Dismissing the prompt must not save the login');
	phase('native-password-save-prompt-dismiss-does-not-write');

	await page.goto(passwordSaveUrl);
	await page.locator('#save-password').waitFor();
	await submitLogin();
	prompt = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html\?passwordOverlay=1&passwordPromptId=[0-9a-f-]{36}$/i.test(url));
	home = await pageFor(url => url === nativeHomeUrl);
	page = await pageFor(url => url === signedInUrl);
	await prompt.getByRole('dialog', { name: 'Save password' }).waitFor();
	assert(!(await prompt.locator('.password-overlay-card').innerText()).includes(password));
	await prompt.getByRole('button', { name: 'Save password', exact: true }).click();
	await eventually(async () => {
		listing = await home.evaluate(() => window.kestrel.request({ type: 'password-list' }));
		return listing.ok && listing.passwords.some(entry => entry.origin === passwordFillOrigin && entry.username === username);
	}, 'Explicit save did not add the submitted HTTPS login');
	phase('native-password-save-explicit-confirmation', { origin: passwordFillOrigin });
}
async function assertNativePasswordSavePersisted() {
	assert(passwordSaveFixtureUsername, 'The generated password-save login was not recorded.');
	await eventually(async () => {
		const listing = await home.evaluate(() => window.kestrel.request({ type: 'password-list' }));
		return listing.ok && listing.passwords.some(entry => entry.origin === passwordFillOrigin && entry.username === passwordSaveFixtureUsername);
	}, 'Explicitly saved login did not survive a native browser restart');
	phase('native-password-save-survives-restart', { origin: passwordFillOrigin });
}
async function clickChromeRoute(sectionId, sectionLabel, buttonLabel, url, expectedWindow) {
 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
 await activateUi(settings); await section(sectionId, sectionLabel);
 await settings.getByRole('button', { name: buttonLabel, exact: true }).click();
 const target = await targetFor(url); assert.equal(await windowId(target.targetId), expectedWindow, `${url} opened in a different Chromium window`);
 const panel = await eventually(async () => (await cdpTargets()).find(t => t.url.includes('index.html?surface=panel')), 'Native companion panel did not open');
 assert(panel.targetId); return target;
}
try {
 if (storage.mode === 'production-vault') {
  // Keep the production-vault profile pristine until the native host creates
  // its local vault. This mode focuses on password and personal-info vault
  // actions; the default test-key mode below retains the full settings canary.
  await start();
  await exerciseNativePasswordFill();
  await exerciseNativePasswordSave();
  await stop();
  await start();
  await assertNativePasswordSavePersisted();
  await stop();
  receipt.fixtureStorage = await captureNativeBrowserFixtureStorage({ profile, storage });
  receipt.scope = 'Generated production-vault profile; submitted HTTPS password capture and confirmation, exact-origin password fill, protected personal-info save/read/fill, restart persistence, refusal checks, and cleanup.';
  receipt.result = 'passed';
 } else {
 const cold = `${origin}/cold`; await start(cold);
 const homeTarget = await targetFor(home.url()); const ownerWindow = await windowId(homeTarget.targetId);
 const coldTarget = await targetFor(cold); assert.equal(await windowId(coldTarget.targetId), ownerWindow);
 await delay(1200); assert.equal((await cdpTargets()).filter(t => t.type === 'page' && t.url === cold).length, 1, 'Cold URL opened more than once');
 const coldPage = await pageFor(url => url === cold); assert.equal(await coldPage.evaluate(() => typeof window.kestrel), 'undefined');
 phase('cold-positional-url-same-window-once', { windowId: ownerWindow });
 const warm = `${origin}/warm`;
 // Address only our live child PID, never LaunchServices or another app.
 await sendOwnedUrl(warm);
 const warmTarget = await targetFor(warm); assert.equal(await windowId(warmTarget.targetId), ownerWindow);
 await delay(1200); assert.equal((await cdpTargets()).filter(t => t.type === 'page' && t.url === warm).length, 1, 'Warm URL opened more than once');
 const warmPage = await pageFor(url => url === warm); assert.equal(await warmPage.evaluate(() => typeof window.kestrel), 'undefined');
 phase('warm-pid-targeted-apple-event-url-same-window-once');
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 await activateUi(home);
 // A CDP reconnect creates new Playwright page ownership; register the fault
 // on this attachment before reloading the document.
 await installIdentityFault(home);
 await home.evaluate(() => sessionStorage.setItem('kestrel-test-document-id', 'unavailable'));
 await home.reload();
 await home.waitForFunction(() => window.__nativeIdentityAttempts >= 1);
 await home.getByRole('heading', { name: 'Could not open this tab.', exact: true }).waitFor({ timeout: 15000 });
 await home.evaluate(() => sessionStorage.removeItem('kestrel-test-document-id'));
 await home.getByRole('button', { name: 'Try again', exact: true }).click();
 await home.locator('.kestrel-sidebar').waitFor();
 phase('native-document-identity-transient-failure-and-visible-manual-recovery');
 await activateUi(home);
 const homeId = await home.evaluate(async () => (await chrome.tabs.getCurrent()).id);
 const draft = 'Owned unsent draft for document ownership';
 await home.locator('#new-tab-chat-input').fill(draft);
 const createdSession = await home.evaluate(() => window.kestrel.request({ type: 'runtime-create-session', title: 'Native document ownership canary', kind: 'conversation' }));
 assert(createdSession.ok && createdSession.session?.id, JSON.stringify(createdSession));
 const sessionId = createdSession.session.id;
 await openSettings();
 const systemBefore = await settings.evaluate(() => window.kestrel.request({ type: 'get-system-state' }));
 const defaultStatus = await settings.evaluate(() => window.kestrel.request({ type: 'get-default-browser-status' }));
 assert(systemBefore.ok && defaultStatus.ok, 'Native system status must be connected');
 assert.equal(defaultStatus.canSetAsDefault, false, 'The disposable development candidate must refuse system-setting mutations');
 await selectSettingsSection(settings, 'agent-general', 'General');
 const loginSwitch = settings.getByRole('switch', { name: 'Run Kestrel at login', exact: true });
 await eventually(() => loginSwitch.isEnabled(), 'Run-at-login status did not finish loading');
 const checkedBefore = await loginSwitch.getAttribute('aria-checked');
 // The same production-identity guard protects both setters. This owned dev
 // candidate must return its refusal and display it, without touching macOS.
 await loginSwitch.click();
 await settings.getByRole('alert').filter({ hasText: 'Install the production Kestrel app in /Applications' }).waitFor();
 assert.equal(await loginSwitch.getAttribute('aria-checked'), checkedBefore, 'A refused mutation must not change the displayed state');
 const systemAfter = await settings.evaluate(() => window.kestrel.request({ type: 'get-system-state' }));
 assert.equal(systemAfter.launchAtLogin, systemBefore.launchAtLogin);
 assert.equal(systemAfter.launchStatus, systemBefore.launchStatus);
 phase('native-system-status-and-visible-development-guard-refusal');
 const computerBefore = await settings.evaluate(() => window.kestrel.request({ type: 'computer-use-status' }));
 assert(computerBefore.ok && computerBefore.computerUseStatus?.platform === 'darwin', 'Native computer-use status did not reach the macOS owner');
 assert.equal(computerBefore.computerUseStatus.enabled, false, 'A fresh native profile must not enable desktop access');
 assert.equal(computerBefore.computerUseStatus.captureReady, false);
 assert.equal(computerBefore.computerUseStatus.controlReady, false);
 const disabledComputer = await settings.evaluate(() => window.kestrel.request({ type: 'computer-use-update', enabled: false }));
 assert(disabledComputer.ok && disabledComputer.computerUseStatus?.enabled === false, 'Native opt-out did not report its enforced state');
 await selectSettingsSection(settings, 'agent-permissions', 'Permissions & sandbox');
 const computerSwitch = settings.getByRole('switch', { name: 'Enable whole-desktop computer use', exact: true });
 await eventually(() => computerSwitch.isEnabled(), 'Native computer-use status did not finish rendering');
 assert.equal(await computerSwitch.getAttribute('aria-checked'), 'false');
 await settings.locator('.computer-use-loading').waitFor({ state: 'hidden' });
 await settings.screenshot({ path: join(evidence, 'native-computer-use-off.png') });
 phase('native-computer-use-actual-owner-status-and-enforced-opt-out', { status: disabledComputer.computerUseStatus, scope: 'No desktop capture, input, permission prompt or enablement was invoked.' });
 const firstSettingsId = await settings.evaluate(async () => (await chrome.tabs.getCurrent()).id);
 await selectSettingsSection(settings, 'agent-diagnostics', 'Diagnostics');
 await settings.getByRole('button', { name: 'Check readiness', exact: true }).click();
 const diagnostics = settings.locator('.diagnostics-readiness');
 await diagnostics.getByText('Needs attention', { exact: true }).waitFor();
 await diagnostics.getByText(/Local agent core · The local agent process responded/).waitFor();
 await diagnostics.getByText(/No project folder is granted/).waitFor();
 const readinessCreated = await settings.evaluate(() => window.kestrel.request({ type: 'browser-create-tab', input: 'kestrel://readiness' }));
 assert(readinessCreated.ok, JSON.stringify(readinessCreated));
 const readinessPage = await pageFor(url => /index\.html\?app=readiness(?:&|$)/.test(url));
 await activateUi(readinessPage);
 await readinessPage.getByRole('heading', { name: 'Readiness', exact: true }).waitFor();
 await readinessPage.locator('.readiness-checks .check-pass').filter({ hasText: 'Local agent core' }).waitFor();
 await readinessPage.locator('.readiness-checks .check-fail').filter({ hasText: 'Installed build' }).waitFor();
 await readinessPage.locator('.loading-screen').waitFor({ state: 'hidden' });
 await readinessPage.screenshot({ path: join(evidence, 'native-readiness.png') });
 await readinessPage.close();
 settings = await pageByNativeTabId(firstSettingsId);
 phase('native-settings-diagnostics-and-Readiness-page-live-Core-checks');
 home = await pageByNativeTabId(homeId);
 const second = await home.evaluate(() => window.kestrel.request({ type: 'browser-create-tab', input: 'kestrel://settings' }));
 assert(second.ok, JSON.stringify(second));
 const ids = await eventually(async () => {
  const tabs = await home.evaluate(() => chrome.tabs.query({}));
  const matches = tabs.filter(tab => tab.url?.endsWith('/index.html?app=settings')).map(tab => tab.id);
  return matches.length === 2 && matches.includes(firstSettingsId) ? matches : null;
 }, 'Two independent Settings tabs were not created');
 const secondSettingsId = ids.find(id => id !== firstSettingsId); assert(Number.isInteger(secondSettingsId));
 await reconnect();
 home = await pageByNativeTabId(homeId);
 await home.waitForFunction(() => typeof window.kestrel?.request === 'function', undefined, { polling: 100 });
 settings = await pageByNativeTabId(firstSettingsId);
 const duplicateSettings = await pageByNativeTabId(secondSettingsId);
 const warmNativeId = await home.evaluate(async target => (await chrome.tabs.query({})).find(tab => tab.url === target)?.id, warm);
 assert(Number.isInteger(warmNativeId));
 await home.evaluate(id => chrome.tabs.update(id, { active: true }), warmNativeId);
 await eventually(async () => (await home.evaluate(() => chrome.tabs.query({ active: true, currentWindow: true })))[0]?.id === warmNativeId, 'Owned public tab did not become active');
 await home.locator('#new-tab-title').waitFor();
 assert.equal(await home.locator('#new-tab-chat-input').inputValue(), draft, 'Background Home lost its unsent draft');
 await settings.locator('[data-app-page="settings"]').waitFor();
 await duplicateSettings.locator('[data-app-page="settings"]').waitFor();
 const listing = await home.evaluate(sessionId => window.kestrel.request({ type: 'runtime-call-tool', sessionId, toolName: 'browser.tabs', input: {}, approvalStatus: 'approved', idempotencyKey: crypto.randomUUID() }), sessionId);
 assert.equal(listing.execution?.status, 'verified', JSON.stringify(listing));
 assert(listing.execution.output?.tabs?.some(tab => tab.url === warm && tab.active === true), 'Core must observe the actual active public tab');
 await home.evaluate(id => chrome.tabs.remove(id), secondSettingsId);
 await eventually(async () => !(await home.evaluate(() => chrome.tabs.query({}))).some(tab => tab.id === secondSettingsId), 'Duplicate Settings tab did not close');
 phase('document-ownership-and-actual-Core-active-tab', { homeId, firstSettingsId, secondSettingsId, sessionId });
 // Resize only this owned Chromium window, and restore it before other phases.
 const boundsSession = await browser.newBrowserCDPSession();
 const oldBounds = (await boundsSession.send('Browser.getWindowBounds', { windowId: ownerWindow })).bounds;
 try {
  await boundsSession.send('Browser.setWindowBounds', { windowId: ownerWindow, bounds: { windowState: 'normal' } });
  await boundsSession.send('Browser.setWindowBounds', { windowId: ownerWindow, bounds: { width: 1024, height: 800 } });
  await activateUi(home);
  await eventually(() => home.evaluate(() => innerWidth <= 1120), 'Owned Chromium window did not enter narrow layout');
  await eventually(() => home.evaluate(() => {
   const saved = localStorage.getItem('kestrel:navigation-sidebar');
   const expected = saved === 'open' ? 'false' : saved === 'collapsed' ? 'true' : String(matchMedia('(max-width: 1120px)').matches);
   return document.querySelector('.kestrel-sidebar')?.dataset.collapsed === expected;
  }), 'Sidebar did not apply the responsive state before activation');
  const expand = home.getByRole('button', { name: 'Expand sidebar', exact: true });
  if (await expand.isVisible()) await expand.click();
  await home.getByRole('heading', { name: 'Projects', exact: true }).waitFor();
  const sidebarWidth = await eventually(async () => {
   const width = await home.locator('.kestrel-sidebar').evaluate(element => ({ collapsed: element.dataset.collapsed, width: element.getBoundingClientRect().width }));
   return width.collapsed === 'false' && width.width >= 200 ? width.width : false;
  }, 'Expanded sidebar did not reach its readable width');
  assert(sidebarWidth > 56, `Expanded sidebar too narrow: ${sidebarWidth}`);
  await home.getByRole('button', { name: 'Collapse sidebar', exact: true }).click();
  await home.getByRole('heading', { name: 'Projects', exact: true }).waitFor({ state: 'hidden' });
  await home.getByRole('button', { name: 'Expand sidebar', exact: true }).click();
  phase('narrow-window-expand-collapse-projects', { sidebarWidth });
 } finally {
  await boundsSession.send('Browser.setWindowBounds', { windowId: ownerWindow, bounds: { windowState: 'normal' } });
  await boundsSession.send('Browser.setWindowBounds', { windowId: ownerWindow, bounds: { left: oldBounds.left, top: oldBounds.top, width: oldBounds.width, height: oldBounds.height } });
  if (oldBounds.windowState && oldBounds.windowState !== 'normal') await boundsSession.send('Browser.setWindowBounds', { windowId: ownerWindow, bounds: { windowState: oldBounds.windowState } });
  await boundsSession.detach();
 }
 settings = await pageByNativeTabId(firstSettingsId);
 const searchTarget = await clickChromeRoute('browser-search', 'Search & address bar', 'Open Search engine', 'chrome://settings/search', ownerWindow);
 phase('browser-settings-search-and-companion', { windowId: await windowId(searchTarget.targetId) });
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 const supported = await home.evaluate(() => typeof chrome.search?.query === 'function'); assert(supported, 'Chrome search API is unavailable in the extension');
 const searchPage = await pageFor(url => url === 'chrome://settings/search');
 // Chrome 152 exposes the provider choice through a dialog in its actual UI.
 await searchPage.getByRole('button', { name: 'Change', exact: true }).click();
 await searchPage.locator('cr-radio-button').filter({ hasText: 'DuckDuckGo' }).click();
 await searchPage.getByRole('button', { name: 'Set as Default', exact: true }).click();
 const searchQuery = async (suffix) => {
  currentOperation = `run native search query ${suffix}`;
  home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
  const before = new Set((await cdpTargets()).map(t => t.targetId));
  const result = await home.evaluate(input => window.kestrel.request({ type: 'browser-create-tab', input }), `kestrel canary ${suffix}`); assert(result.ok, result.error);
  return eventually(async () => (await cdpTargets()).find(t => { try { const host = new URL(t.url).hostname; return !before.has(t.targetId) && (host === 'duckduckgo.com' || host.endsWith('.duckduckgo.com')); } catch { return false; } }), 'Search did not open a new DuckDuckGo target');
 };
 await searchQuery('before restart'); phase('native-search-provider-change-and-query');
 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
 await clickChromeRoute('browser-downloads', 'Downloads', 'Open Download settings', 'chrome://settings/downloads', ownerWindow);
 phase('browser-settings-downloads-and-companion');
 await exerciseNativePasswordFill();
 await exerciseNativePasswordSave();
 settings = await pageFor(url => /index\.html\?app=settings(?:&|$)/.test(url));
 await activateUi(settings); await section('browser-appearance', 'Appearance & new tab');
 const png = imageFixture(); assert(png.length > 1024 * 1024 && png.length < 5 * 1024 * 1024);
 const chooser = settings.waitForEvent('filechooser'); await settings.getByRole('button', { name: 'Choose image' }).click();
 await (await chooser).setFiles({ name: 'owned-canary.png', mimeType: 'image/png', buffer: png });
 await eventually(async () => { const s = await state(); return s.settings.newTabBackground === 'custom' && s.settings.newTabBackgroundCustomDataUrl?.length > 1024 * 1024; }, 'Custom Home image not saved');
 await assertUploadedPreviewLayout();
 await settings.screenshot({ path: join(evidence, 'home-image.png') }); phase('home-image-upload', { bytes: png.length });
 currentOperation = 'stop and restart candidate to verify persisted Home image and search settings';
 await stop(); await start();
 await assertNativePasswordSavePersisted();
 const restoredComputer = await home.evaluate(() => window.kestrel.request({ type: 'computer-use-status' }));
 assert(restoredComputer.ok && restoredComputer.computerUseStatus?.enabled === false && restoredComputer.computerUseStatus.captureReady === false && restoredComputer.computerUseStatus.controlReady === false, 'Desktop opt-out did not survive restart');
 phase('native-computer-use-opt-out-persists-after-restart');
 await eventually(async () => { const s = await state(); return s.settings.newTabBackground === 'custom' && s.settings.newTabBackgroundCustomDataUrl?.length > 1024 * 1024; }, 'Custom Home image did not survive restart');
 await searchQuery('after restart'); phase('home-image-and-search-persist-after-restart');
 currentOperation = 'remove uploaded Home image after restart';
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url)); await openSettings(); await activateUi(settings); await section('browser-appearance', 'Appearance & new tab');
 await assertUploadedPreviewLayout();
 await settings.getByRole('button', { name: 'Remove upload' }).click();
 await eventually(async () => { const s = await state(); return s.settings.newTabBackground !== 'custom' && !s.settings.newTabBackgroundCustomDataUrl; }, 'Custom Home image was not removed');
 phase('home-image-removal');
 currentOperation = 'verify Core session persisted after restart';
 const persistedSession = await home.evaluate(() => window.kestrel.request({ type: 'runtime-list-sessions' }));
 assert(persistedSession.ok && persistedSession.sessions?.some(item => item.id === sessionId), 'Core session did not survive restart');
 currentOperation = 'close and reopen the last native window while preserving Core';
 const corePid = ownedCorePid();
 const worker = await eventually(() => browser.contexts().flatMap(context => context.serviceWorkers()).find(item => item.url().startsWith('chrome-extension://')), 'Owned extension worker not attached');
 const normalWindows = await worker.evaluate(() => chrome.windows.getAll({ windowTypes: ['normal'] }));
 assert(normalWindows.length > 0, 'Expected an owned normal Chromium window');
 for (const window of normalWindows) await worker.evaluate(id => chrome.windows.remove(id), window.id).catch(() => {});
 await eventually(async () => {
  assert.equal(child.exitCode, null, 'Closing windows killed the owned app');
  return (await worker.evaluate(() => chrome.windows.getAll({ windowTypes: ['normal'] }))).length === 0;
 }, 'Normal windows did not close');
 const reopenedUrl = `${origin}/after-last-window`;
 await sendOwnedUrl(reopenedUrl);
 const reopenedTarget = await targetFor(reopenedUrl);
 const reopenedWindow = await windowId(reopenedTarget.targetId);
 await delay(1200);
 assert.equal((await cdpTargets()).filter(target => target.type === 'page' && target.url === reopenedUrl).length, 1, 'Reopen URL did not open exactly once');
 await reconnect();
 home = await pageFor(url => /^chrome-extension:\/\/[^/]+\/index\.html$/.test(url));
 // The externally opened URL is active, leaving Home hidden. Its bridge can
 // initialize without a paint; default animation-frame polling may stay paused.
 await home.waitForFunction(() => typeof window.kestrel?.request === 'function', undefined, { polling: 100 });
 const reopenedHomeTarget = await targetFor(home.url());
 assert.equal(await windowId(reopenedHomeTarget.targetId), reopenedWindow, 'Reopened Home and URL must share Chromium window');
 assert.equal((await cdpTargets()).filter(target => target.type === 'page' && /^chrome-extension:\/\/[^/]+\/index\.html$/.test(target.url)).length, 1, 'Expected exactly one reopened Home');
 await activateUi(home);
 await home.locator('.kestrel-sidebar').waitFor({ state: 'visible' });
 const reopenedSessions = await home.evaluate(() => window.kestrel.request({ type: 'runtime-list-sessions' }));
 assert(reopenedSessions.ok && reopenedSessions.sessions?.some(item => item.id === sessionId), 'Core session was lost after all windows closed');
 assert.equal(ownedCorePid(), corePid, 'Closing and reopening windows must reuse the same Core process');
 phase('external-url-reopens-last-window-and-preserves-Core-session', { windowId: reopenedWindow, sessionId, corePid, backgroundHomeBridgeVerified: true, visibleHomeSidebarVerified: true });
 await stop();
 receipt.fixtureStorage = await captureNativeBrowserFixtureStorage({ profile, storage });
 receipt.result = 'passed';
 }
} catch (error) {
 receipt.result = 'failed'; receipt.error = String(error?.stack || error);
 try { if (home && !home.isClosed()) receipt.documentAtFailure = await home.evaluate(() => ({ bridgeReady: typeof window.kestrel?.request === 'function', identityAttempts: window.__nativeIdentityAttempts, injectedFailure: sessionStorage.getItem('kestrel-test-document-id'), visibility: document.visibilityState, text: document.body.innerText.slice(0, 2000) })); } catch {}
 try { if (settings && !settings.isClosed()) await settings.screenshot({ path: join(evidence, 'failure.png') }); else if (home && !home.isClosed()) await home.screenshot({ path: join(evidence, 'failure.png') }); } catch {}
 try { if (browser) receipt.targetsAtFailure = (await cdpTargets()).map(({ targetId, type, url }) => ({ targetId, type, url })); } catch {}
 try { if (home && !home.isClosed()) { const s = await state(); receipt.browserStateAtFailure = { activeTabId: s.activeTabId, tabs: s.tabs, settings: { newTabBackground: s.settings.newTabBackground, customImageBytes: s.settings.newTabBackgroundCustomDataUrl?.length || 0 } }; } } catch {}
 const childState = child ? { pid: child.pid, exitCode: child.exitCode, signalCode: child.signalCode, killed: child.killed } : null;
 process.stderr.write(`Native settings smoke failed during ${currentOperation}: ${diagnosticOutput(receipt.error)}\n`);
 process.stderr.write(`Native settings smoke process state: ${JSON.stringify(childState)}\n`);
 process.stderr.write(`Native settings smoke final candidate output (last 40 lines):\n${diagnosticOutput(output.split(/\r?\n/).slice(-40).join('\n'))}\n`);
 process.exitCode = 1;
} finally {
 try { await stop(); } catch (error) {
  receipt.result = 'failed'; receipt.shutdownError = String(error?.stack || error); process.exitCode = 1;
  process.stderr.write(`Native settings smoke shutdown failed during ${currentOperation}: ${diagnosticOutput(receipt.shutdownError)}\n`);
  process.stderr.write(`Native settings smoke shutdown process state: ${JSON.stringify(child ? { pid: child.pid, exitCode: child.exitCode, signalCode: child.signalCode, killed: child.killed } : null)}\n`);
 }
 if (child && child.exitCode === null && child.signalCode === null) { child.kill('SIGKILL'); await new Promise(done => child.once('exit', done)); }
 await browser?.close().catch(() => {});
 await new Promise(done => server.close(done));
 await new Promise(done => passwordFillServer.close(done));
 await rm(testAssets, { recursive: true, force: true });
 try { receipt.candidateSha256After = await candidateDigest(app); if (receipt.candidateSha256After !== receipt.candidateSha256) { receipt.result = 'failed'; receipt.candidateChanged = true; process.exitCode = 1; } } catch (error) { receipt.result = 'failed'; receipt.digestError = String(error); process.exitCode = 1; }
 receipt.finishedAt = new Date().toISOString();
	const safeOutput = [...generatedFixtureValues].reduce((text, value) => text.split(value).join('[redacted fixture value]'), output);
	await writeFile(join(evidence, 'runtime.log'), safeOutput);
 if (!child || (child.exitCode !== null || child.signalCode !== null)) {
  try { assertNativeBrowserFixtureStopped(storage); await rm(profile, { recursive: true, force: true }); receipt.generatedProfileRemoved = true; }
  catch (error) { receipt.generatedProfileRemoved = false; receipt.result = 'failed'; receipt.cleanupError = String(error); process.exitCode = 1; }
 } else { receipt.generatedProfileRemoved = false; receipt.result = 'failed'; process.exitCode = 1; }
 await writeFile(join(evidence, 'receipt.json'), JSON.stringify(receipt, null, 2));
}
