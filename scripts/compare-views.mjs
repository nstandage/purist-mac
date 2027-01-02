// Checks that every view in the app reads the same as in Purist, in the test Obsidian: each row's title,
// details, notes, depth and dimming, closed and with everything opened, and the sidebar.
//   scripts/build.sh && node scripts/compare-views.mjs
// The same for the iPhone app, in a booted simulator and through the development server:
//   scripts/ios.sh && node scripts/compare-views.mjs --ios
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, realpathSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const plugin = process.env.PURIST_PLUGIN_REPO ?? join(homedir(), 'Developer/Purist---Obsidian-Tasks');
const vault = realpathSync(process.env.PURIST_TEST_VAULT ?? join(plugin, 'test-vault'));
const { connect } = await import(join(plugin, 'scripts/cdp.mjs'));
const cdp = await connect();
if (realpathSync(await cdp.evaluate('app.vault.adapter.basePath')) !== vault) throw new Error(`Refusing: ${vault} is not open`);

const file = join(mkdtempSync(join(tmpdir(), 'purist-dump-')), 'dump.json');
if (process.argv.includes('--ios')) {
	const device = process.env.PURIST_DEVICE ?? 'booted', token = join(process.env.PURIST_BACKEND_REPO ?? join(homedir(), 'Developer/Purist-backend'), '.dev/token');
	const simctl = (args, env = {}) => execFileSync('xcrun', ['simctl', ...args], { env: { ...process.env, DEVELOPER_DIR: process.env.DEVELOPER_DIR ?? '/Applications/Xcode.app/Contents/Developer', ...env } });
	simctl(['install', device, join(root, '.build/ios/Build/Products/Debug-iphonesimulator/Purist.app')]);
	simctl(['launch', '--terminate-running-process', device, 'com.nathanstandage.purist.ios.dev'], {
		SIMCTL_CHILD_PURIST_RESET: '1', SIMCTL_CHILD_PURIST_DUMP: file, SIMCTL_CHILD_PURIST_TOKEN: readFileSync(token, 'utf8').trim(),
		SIMCTL_CHILD_PURIST_SERVER: process.env.PURIST_SERVER ?? 'http://127.0.0.1:8799',
	});
	for (let i = 0; i < 300 && !existsSync(file); i++) await new Promise((r) => setTimeout(r, 100));
} else execFileSync(join(root, '.build/xcode/Build/Products/Debug/Purist Dev.app/Contents/MacOS/Purist Dev'), ['--dump', file], { timeout: 180_000, stdio: 'inherit' });
const mac = JSON.parse(readFileSync(file, 'utf8'));

const obsidian = await cdp.evaluate(`await (async () => {
	const p = app.plugins.plugins.purist;
	await p.openPurist();
	await p.store.reload();
	const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
	await sleep(1500);
	const leaf = app.workspace.getLeavesOfType('purist-view')[0].view;
	const el = leaf.containerEl, state = leaf.state;
	const layout = { collapsed: state.collapsed, childToggles: state.childToggles, sidebar: state.sidebar };
	state.collapsed = [];
	state.sidebar = { ...state.sidebar, hidden: false };
	const text = (n) => n.textContent.replace(/\\s+/g, ' ').trim();
	const read = () => ({
		title: text(el.querySelector('.purist-header h2')),
		rows: [...el.querySelector('.purist-list').children].map((n) => {
			if (n.matches('h3')) return { kind: 'header', title: text(n) };
			if (n.matches('.purist-empty')) return { kind: 'empty', title: text(n) };
			if (n.matches('.purist-error')) return { kind: 'error', title: text(n) };
			if (n.matches('.purist-project-due')) return { kind: 'project', name: text(n.querySelector('.purist-project-due-name')), label: text(n.querySelector('.purist-project-due-label')), late: n.classList.contains('is-late') };
			return {
				kind: 'task', title: text(n.querySelector('.purist-text')), depth: Number(n.style.getPropertyValue('--purist-depth')), dimmed: n.classList.contains('is-dimmed'),
				details: [...n.querySelectorAll('.purist-meta > :not(.purist-nested-toggle), .purist-nested-part')].map(text).filter(Boolean),
				notes: [...n.querySelectorAll('.purist-nested-text')].map(text),
			};
		}),
	});
	const out = {};
	const routes = ${JSON.stringify(Object.keys(mac.views).filter((k) => k.startsWith('closed|')).map((k) => k.slice(7)))};
	const route = (name) => { const [type, ...r] = name.split(':'); const v = r.join(':'); return type === 'perspective' ? { type, id: v } : type === 'project' ? { type, path: v } : type === 'tag' ? { type, tag: v } : { type }; };
	state.childToggles = { open: [], closed: [] };
	for (const name of routes) { state.go(route(name)); await sleep(40); out['closed|' + name] = read(); }
	for (const name of routes) {
		state.childToggles = { open: [], closed: [] };
		state.go(route(name)); await sleep(30);
		for (let i = 0; i < 12; i++) {
			const shut = [...el.querySelectorAll('.purist-nested-toggle[aria-expanded=false], .purist-project-due-toggle[aria-expanded=false]:not(:disabled)')];
			if (!shut.length) break;
			for (const b of shut) b.click();
			await sleep(30);
		}
		out['open|' + name] = read();
	}
	const sidebar = [...el.querySelectorAll('.purist-sidebar .purist-nav, .purist-sidebar .purist-area, .purist-sidebar .purist-heading-toggle')].map((n) => ({
		title: n.matches('.purist-nav') ? text(n.querySelector('.purist-nav-name')) : text(n),
		count: Number(n.querySelector('.purist-count')?.textContent ?? 0), overdue: Number(n.querySelector('.purist-pill.is-overdue')?.textContent ?? 0), today: Number(n.querySelector('.purist-pill.is-today')?.textContent ?? 0),
		depth: Number(n.style.getPropertyValue('--purist-depth') || 0), onHold: n.classList.contains('is-on-hold'), stalled: !!n.querySelector('.purist-stalled'),
		urgency: n.classList.contains('is-late') ? 'late' : n.classList.contains('is-soon') ? 'soon' : '', notStarted: n.classList.contains('is-not-started'),
	}));
	Object.assign(state, layout);
	state.go({ type: 'inbox' });
	return { views: out, sidebar };
})()`);
cdp.close();

const squash = (s) => s.replace(/\s+/g, ' ').trim();
const priorities = new Set(['Highest', 'Medium', 'Low', 'Lowest']);
/** The app's row, put the way Purist's is. The app also shows a flag for priority, which Purist shows by colour. */
function put(row) {
	if (row.kind === 'project') {
		const name = row.path.split('/').at(-1).replace(/\.md$/, '');
		return { kind: 'project', name, label: `Project due${row.count ? ` · ${row.count} ${row.count === 1 ? 'task' : 'tasks'}` : ''}`, late: row.late };
	}
	if (row.kind === 'nothing') return { kind: 'empty', title: 'Nothing.' };
	if (row.kind === 'header') return { kind: 'header', title: squash(row.title) };
	const details = row.details.flatMap((d, i) => (i === 0 ? d.split(' · ') : [d])).filter((d) => d && !priorities.has(d)).map(squash);
	return { kind: 'task', title: squash(row.title), depth: row.depth, dimmed: row.dimmed, details, notes: row.notes.map(squash) };
}
function sorted(row) { return JSON.stringify({ ...row, details: row.details && [...row.details].sort() }); }
let same = 0, rows = 0;
const bad = [];
for (const [name, theirs] of Object.entries(obsidian.views)) {
	const mine = mac.views[name];
	// Opening a due project in Purist's Upcoming does nothing (a bug in 0.1.11, though its README describes it), so
	// what the app lists there is checked against the project's own view instead.
	const under = Map.groupBy(mine.rows.filter((r) => r.under), (r) => r.under);
	const list = mine.rows.filter((r) => !r.under).map(put);
	for (const [path, rows] of under) {
		const all = obsidian.views[`open|project:${path}`].rows;
		const linked = all.findIndex((r) => r.kind === 'header');
		const own = (linked < 0 ? all : all.slice(0, linked)).map(sorted);
		if (JSON.stringify(own) !== JSON.stringify(rows.map(put).map(sorted))) bad.push(`${name} › ${path}`);
		else console.log(`${name.split('|')[1]}: ${rows.length} rows listed under a due project match its own view`);
	}
	const want = theirs.rows.filter((r) => !(list.length === 0 && r.kind === 'empty'));
	const wrong = want.findIndex((r, i) => !list[i] || sorted(r) !== sorted(list[i]));
	const errors = want.some((r) => r.kind === 'error');
	if (errors ? !!mine.error : mine.title === theirs.title && want.length === list.length && wrong < 0) same++;
	else bad.push(`${name}\n  Purist: ${JSON.stringify(want[wrong] ?? want.length)}\n  app:    ${JSON.stringify(list[wrong] ?? list.length)}`);
	rows += list.length;
}
const strip = (list) => list.map((x) => JSON.stringify({ ...x, title: squash(x.title) }, Object.keys(x).sort()));
const a = strip(obsidian.sidebar), b = strip(mac.sidebar);
const off = a.findIndex((x, i) => x !== b[i]);
console.log(`${same} of ${Object.keys(obsidian.views).length} views match (${rows} rows)`);
console.log(a.length === b.length && off < 0 ? `sidebar matches (${a.length} items)` : `SIDEBAR differs at ${off}\n  Purist: ${a[off]}\n  app:    ${b[off]}`);
for (const line of bad.slice(0, 10)) console.log(`MISMATCH ${line}`);
process.exit(bad.length || a.length !== b.length || off >= 0 ? 1 : 0);
