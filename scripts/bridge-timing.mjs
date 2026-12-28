// Times bridge calls against the test Obsidian with its window visible, covered, hidden and minimised.
// Reads only. Calls go through the plugin repo's test-cli.sh, so they cannot reach the real Obsidian.
//   node scripts/bridge-timing.mjs [runs=20]        (source scripts/synthetic-env.sh first for the big vault)
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, join } from 'node:path';

const plugin = process.env.PURIST_PLUGIN_REPO ?? join(homedir(), 'Developer/Purist---Obsidian-Tasks');
const vault = realpathSync(process.env.PURIST_TEST_VAULT ?? join(plugin, 'test-vault'));
const runs = Number(process.argv[2] ?? 20);
const { connect } = await import(join(plugin, 'scripts/cdp.mjs'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const cdp = await connect();
const open = await cdp.evaluate('app.vault.adapter.basePath');
if (realpathSync(open) !== vault) throw new Error(`Refusing: ${open} is open, not ${vault}`);

const spool = mkdtempSync(join(tmpdir(), 'purist-spool-'));
mkdirSync(spool, { recursive: true, mode: 0o700 });
const spoolB64 = Buffer.from(realpathSync(spool)).toString('base64url');

async function call(method) {
	const id = randomBytes(16).toString('hex');
	const file = (kind) => join(spool, `${id}.${kind}.json`);
	const request = { protocol: 1, id, vaultPath: vault, startBy: new Date(Date.now() + 5000).toISOString(), readOnly: true, method, device: 'timing', params: {} };
	writeFileSync(`${file('request')}.tmp`, JSON.stringify(request), { mode: 0o600 });
	renameSync(`${file('request')}.tmp`, file('request'));
	const t0 = performance.now();
	const code = `void app.plugins.plugins.purist.bridge.run("${spoolB64}","${id}")`;
	let cli = '';
	execFile(join(plugin, 'scripts/test-cli.sh'), [`vault=${basename(vault)}`, 'eval', `code=${code}`], (error, out, err) => { cli = `${error ?? ''}${out}${err}`; });
	let started = null;
	for (;;) {
		const now = performance.now() - t0;
		if (started === null && existsSync(file('started'))) started = now;
		if (existsSync(file('response'))) {
			const text = readFileSync(file('response'), 'utf8');
			const response = JSON.parse(text);
			if (!response.ok) throw new Error(JSON.stringify(response.error));
			for (const kind of ['request', 'started', 'response']) rmSync(file(kind), { force: true });
			return { started: started ?? now, done: now, bytes: text.length };
		}
		if (now > 40000) throw new Error(`No answer to ${method} in 40 s. CLI said: ${cli}`);
		await sleep(2);
	}
}

const win = `const w = require('electron').remote.getCurrentWindow();`;
const states = {
	visible: `{ ${win} w.showInactive(); }`,
	covered: `{ ${win} const { BrowserWindow } = require('electron').remote; const b = w.getBounds();
		window.__cover = new BrowserWindow({ x: b.x - 20, y: b.y - 20, width: b.width + 40, height: b.height + 40, frame: false, enableLargerThanScreen: true, backgroundColor: '#444444', focusable: false });
		window.__cover.moveTop(); }`,
	hidden: `{ ${win} window.__cover?.destroy(); w.hide(); }`,
	minimised: `{ ${win} w.showInactive(); w.minimize(); }`,
};
const stat = (list) => {
	const s = [...list].sort((a, b) => a - b);
	return `${Math.round(s[s.length >> 1])} / ${Math.round(s[Math.floor(s.length * 0.95)])} / ${Math.round(s.at(-1))}`;
};
console.log('Milliseconds, median / p95 / max. The wrapper script adds its own start-up time.\n');
console.log('| Window | Method | Started | Answered | Response KB |\n|---|---|---|---|---|');
try {
	for (const [name, code] of Object.entries(states)) {
		await cdp.evaluate(code);
		await sleep(3000);
		const seen = await cdp.evaluate('document.visibilityState');
		for (const method of ['status', 'snapshot']) {
			const results = [];
			for (let i = 0; i < runs; i++) results.push(await call(method));
			console.log(`| ${name} (page ${seen}) | ${method} | ${stat(results.map((r) => r.started))} | ${stat(results.map((r) => r.done))} | ${Math.round(results[0].bytes / 1024)} |`);
		}
	}
} finally {
	await cdp.evaluate(`{ ${win} window.__cover?.destroy(); delete window.__cover; w.restore(); w.showInactive(); }`).catch(() => {});
	cdp.close();
	rmSync(spool, { recursive: true, force: true });
}
