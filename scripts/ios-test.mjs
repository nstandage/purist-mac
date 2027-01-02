// Live test of the iPhone app: taps through the real app in a simulator, against the development server and
// test-vault, and checks the notes. Makes its own notes (ZZA to ZZK), and puts
// back every note afterwards. Each group of tests has its own notes and simulator, so they run side by side.
//   ~/Developer/Purist-backend/scripts/dev-server.sh --writes     (in another window, with the test Obsidian open)
//   scripts/ios.sh build-for-testing && node scripts/ios-test.mjs [--ipad] [--dark] [Group/test ...]
import { spawn, spawnSync } from 'node:child_process';
import { mkdirSync, readFileSync, readdirSync, realpathSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer, request } from 'node:http';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

const root = dirname(import.meta.dirname);
const plugin = process.env.PURIST_PLUGIN_REPO ?? join(homedir(), 'Developer/Purist---Obsidian-Tasks');
const vault = realpathSync(join(plugin, 'test-vault'));
const token = readFileSync(join(process.env.PURIST_BACKEND_REPO ?? join(homedir(), 'Developer/Purist-backend'), '.dev/token'), 'utf8').trim();
const { connect } = await import(join(plugin, 'scripts/cdp.mjs'));
const cdp = await connect();
const obsidian = (code) => cdp.evaluate(`await (async () => { ${code} })()`);
if (realpathSync(await obsidian('return app.vault.adapter.basePath')) !== vault) throw new Error(`Refusing: ${vault} is not open`);
const status = await (await fetch('http://127.0.0.1:8799/v1/status', { headers: { authorization: `Bearer ${token}` } })).json();
if (status.vault.name !== 'test-vault' || !status.writesEnabled) throw new Error('Start the development server with --writes first.');

function notes(dir = vault, out = {}) {
	for (const name of readdirSync(dir)) {
		if (name.startsWith('.')) continue;
		const path = join(dir, name);
		if (statSync(path).isDirectory()) notes(path, out); else if (name.endsWith('.md')) out[path.slice(vault.length + 1)] = readFileSync(path, 'utf8');
	}
	return out;
}
const day = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const front = (Z) => `---\nstatus: active\narea: "[[${Z} Area]]"\nsequential: false\n---\n## Actions\n`;
/** A group's own notes. Each group has its own letters, so that they can run side by side. */
const fixture = (Z) => ({
	[`4. Projects/${Z} One.md`]: `${front(Z)}- [ ] #task ${Z} parent 📅 ${day(0)}\n\t- [ ] #task ${Z} child\n\t\t- deep note\n\t- a note\n- [ ] #task ${Z} weekly 🔁 every week 📅 ${day(0)}\n- [ ] #task ${Z} plain\n- [ ] #task ${Z} last\n\n## Notes\n`,
	[`4. Projects/${Z} Two.md`]: `${front(Z)}- [ ] #task ${Z} other\n\n## Notes\n`,
	[`6. Lists/${Z} List.md`]: '# First\n- one\n\n# Second\n- two\n',
});
const inboxLines = (Z) => `- [ ] #task ${Z} in one 📅 ${day(1)}\n\t- [ ] #task ${Z} under\n\t- in note\n- [ ] #task ${Z} in two\n- [ ] #task ${Z} in three\n`;
const original = notes();
const inbox = '6. Lists/Inbox.md';
const kept = await obsidian(`const s = app.plugins.plugins.purist.settings; return JSON.stringify({ favorites: s.favorites, perspectives: s.perspectives, confirmSubtasks: s.confirmSubtasks, showOnStartDay: s.showOnStartDay, projectTemplateAcceptsAnswers: s.projectTemplateAcceptsAnswers })`);
if (Object.entries(original).some(([p, t]) => /ZZ[A-K] /.test(p + t))) throw new Error('There are ZZ notes in the vault already');

/** A group's notes as they should be at the start of a test. Waits until Purist has read them. */
async function reset(Z, gone = false) {
	const want = gone ? {} : fixture(Z), now = notes(), lines = gone ? '' : inboxLines(Z);
	// Through Obsidian, so that nothing is written over while another group's change is being made.
	await obsidian(`
		const want = ${JSON.stringify(want)}, Z = ${JSON.stringify(Z)};
		for (const p of ${JSON.stringify(Object.keys(now).filter((k) => k.includes(`${Z} `)))}) if (!(p in want)) { const f = app.vault.getAbstractFileByPath(p); if (f) await app.vault.delete(f); }
		for (const [p, t] of Object.entries(want)) { const f = app.vault.getAbstractFileByPath(p); if (!f) await app.vault.create(p, t); else if (await app.vault.read(f) !== t) await app.vault.modify(f, t); }
		const add = ${JSON.stringify(lines)};
		await app.vault.process(app.vault.getAbstractFileByPath(${JSON.stringify(inbox)}), (t) => {
			// A group's lines, with whatever is indented under them.
			const keep = []; let out = false;
			for (const l of t.replace(/\\n*$/, '').split('\\n')) { if (!/^\\s/.test(l)) out = l.includes(Z + ' '); if (!out) keep.push(l); }
			return keep.join('\\n') + '\\n' + add;
		});
	`);
	const expected = [...Object.values(want), lines].flatMap((t) => t.split('\n')).filter((l) => l.includes('- [ ] #task')).map((l) => l.trim()).sort().join('\n');
	let seen = '';
	for (let i = 0; i < 60 && seen !== expected; i++) {
		await new Promise((r) => setTimeout(r, 120));
		const snap = await (await fetch('http://127.0.0.1:8799/v1/snapshot', { headers: { authorization: `Bearer ${token}` } })).json();
		seen = Object.values((snap.data ?? snap).tasks ?? {}).map((t) => t.ref.raw.trim()).filter((t) => t.includes(`${Z} `)).sort().join('\n');
	}
	return seen === expected ? 'ok' : `Purist sees:\n${seen}`;
}

// Between the app and the server. What it does to requests is set by the tests:
//   readonly (as if changes were turned off on the server),
//   ok, down (no answer at all), lost (a change reaches the server and its answer does not come back), hold (the same, but the app is left waiting)
function startProxy(Z, port) {
let mode = 'ok', log = [], held = [];
return createServer((req, res) => {
	const body = [];
	req.on('data', (d) => body.push(d));
	req.on('end', async () => {
		if (req.url.startsWith('/__')) {
			const [, what, arg] = req.url.slice(1).split('/');
			let out = 'ok';
			if (req.url.startsWith('/__page')) { res.writeHead(200, { 'content-type': 'text/html' }); return res.end(`<title>${Z} page title</title><h1>${Z} heading</h1><p>Some text.</p>`); }
			if (what === 'mode') { mode = arg; if (arg === 'ok') { for (const r of held) r.destroy(); held = []; } }
			if (what === 'log') out = JSON.stringify(log);
			if (what === 'reset') { mode = 'ok'; log = []; out = await reset(Z).catch((e) => String(e)); }
			if (what === 'set') { await obsidian(Buffer.concat(body).toString()); }
			res.writeHead(200);
			return res.end(out);
		}
		const key = req.headers['idempotency-key'];
		if (key) log.push({ path: req.url, key, mode });
		if (mode === 'down') return req.socket.destroy();
		if (key && mode === 'readonly') { res.writeHead(403, { 'content-type': 'application/json' }); return res.end(JSON.stringify({ error: { code: 'read_only', message: 'Changes are turned off.', retryable: false, details: null } })); }
		const up = request({ host: '127.0.0.1', port: 8799, path: req.url, method: req.method, headers: req.headers }, (back) => {
			const all = [];
			back.on('data', (d) => all.push(d));
			back.on('end', () => {
				if (key && mode === 'lost') return req.socket.destroy();
				if (key && mode === 'hold') return held.push(req.socket);
				let out = Buffer.concat(all);
				if (mode === 'readonly' && req.url === '/v1/status') { out = Buffer.from(JSON.stringify({ ...JSON.parse(out), writesEnabled: false })); delete back.headers['content-length']; }
				res.writeHead(back.statusCode, back.headers);
				res.end(out);
			});
		});
		up.on('error', () => req.socket.destroy());
		up.end(Buffer.concat(body));
	});
}).listen(port, '127.0.0.1');
}

const args = process.argv.slice(2), ipad = args.includes('--ipad');
const asked = args.filter((a) => !a.startsWith('--'));
const groups = ['Reading', 'Capture', 'Trouble', 'Tasks', 'Order', 'Projects', 'Places', 'Fields', 'Looks', 'Lists'].map((name, i) => ({ name, Z: `ZZ${'ABCDEFGHIJK'[i]}`, port: 8770 + i, tests: asked.filter((a) => a.split('/')[0] === name) })).filter((g) => !asked.length || g.tests.length);
const devices = (ipad ? process.env.PURIST_IPADS ?? 'iPad Air 11-inch (M3)|iPad mini (A17 Pro)|iPad Pro 13-inch (M4)|iPad (A16)|iPad Air 13-inch (M3)' : process.env.PURIST_IPHONES ?? 'iPhone 16 Pro|iPhone 16e|iPhone 16|iPhone 16 Plus|iPhone 16 Pro Max').split('|');
const shots = join(root, '.build/shots', ipad ? 'ipad' : 'iphone'), products = join(root, '.build/ios/Build/Products');
mkdirSync(shots, { recursive: true });
const plan = join(products, readdirSync(products).find((f) => f.endsWith('.xctestrun')));
const at = process.env.PURIST_AT_ONCE ? Number(process.env.PURIST_AT_ONCE) : 6;

const dark = args.includes('--dark'), xcode = process.env.DEVELOPER_DIR ?? '/Applications/Xcode.app/Contents/Developer';
const look = (device, style) => { const env = { ...process.env, DEVELOPER_DIR: xcode }; spawnSync('xcrun', ['simctl', 'boot', device], { env }); spawnSync('xcrun', ['simctl', 'ui', device, 'appearance', style], { env }); };
const run = (g, device) => new Promise((done) => {
	if (dark) look(device, 'dark');
	const proxy = startProxy(g.Z, g.port);
	const p = spawn('xcodebuild', ['-xctestrun', plan, '-destination', `platform=iOS Simulator,name=${device}`, ...(g.tests.length ? g.tests : [g.name]).map((t) => `-only-testing:PuristUITests/${t}`), '-collect-test-diagnostics', 'never', 'test-without-building'], {
		env: { ...process.env, DEVELOPER_DIR: xcode, TEST_RUNNER_PURIST_VAULT: vault, TEST_RUNNER_PURIST_TOKEN: token, TEST_RUNNER_PURIST_SHOTS: shots, TEST_RUNNER_PURIST_Z: g.Z, TEST_RUNNER_PURIST_PORT: g.port, TEST_RUNNER_PURIST_DARK: dark ? '1' : '' },
	});
	running.add(p);
	let rest = '', last = '';
	const show = (d) => {
		const all = (rest + d).split('\n');
		rest = all.pop();
		for (const l of all) if (l !== last && /^Test Case .*(passed|failed|skipped)|: error:|^\s*Executed|xcodebuild: error|^AUDIT/.test(l)) { last = l; console.log(`${g.Z} ${l.replace(root, '').trim().slice(0, 700)}`); }
	};
	p.stdout.on('data', show);
	p.stderr.on('data', show);
	p.on('exit', (code) => { running.delete(p); if (dark) look(device, 'light'); proxy.close(); proxy.closeAllConnections(); done(code); });
});
let code = 0;
// A failure anywhere still puts things back, below.
process.on('uncaughtException', (e) => { console.error(e); code = 1; for (const p of running) p.kill('SIGINT'); });
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => { groups.length = 0; waiting.length = 0; for (const p of running) p.kill('SIGINT'); });
const waiting = [...groups], running = new Set();
try {
	// The question is on, as it is when Purist is new.
	await obsidian(`const p = app.plugins.plugins.purist; Object.assign(p.settings, { projectTemplateAcceptsAnswers: true, confirmSubtasks: true }); await p.saveSettings()`);
	await Promise.all(devices.slice(0, at).map(async (d) => { for (let g; (g = waiting.shift()); ) { const c = await run(g, d); code ||= c; await reset(g.Z, true); } }));
} finally {
	// First, because Purist writes its Perspectives note from them.
	await obsidian(`const p = app.plugins.plugins.purist; Object.assign(p.settings, ${kept}); await p.saveSettings()`);
	await new Promise((r) => setTimeout(r, 1500));
	const now = notes(), left = [];
	for (const k of Object.keys(now)) if (original[k] === undefined) { if (/ZZ[A-K] /.test(k) || k.endsWith('Purist Perspectives.md')) rmSync(join(vault, k)); else left.push(k); }
	for (const [k, t] of Object.entries(original)) if (now[k] !== t) { writeFileSync(join(vault, k), t); if (k !== inbox) left.push(k); }
	cdp.close();
	console.log(left.length ? `NOT AS IT WAS: ${left.join(', ')}` : 'The vault is as it was.');
	if (left.length) code = 1;
}
process.exit(code ? 1 : 0);
