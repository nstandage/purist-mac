// Live test of quick add: drives the real panel in the dev app (never shown), and checks what lands in test-vault.
// Restores every note it touched. Usage: node scripts/quick-add-test.mjs [--with-obsidian-restarts]
import { execFileSync, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';

const support = join(homedir(), 'Library/Application Support/com.nathanstandage.purist.dev');
const { vault, profile } = JSON.parse(readFileSync(join(support, 'dev-instance.json'), 'utf8'));
if (!vault.endsWith('/test-vault')) throw new Error(`Refusing to run against ${vault}`);
const app = join(import.meta.dirname, '../.build/xcode/Build/Products/Debug/Purist Dev.app/Contents/MacOS/Purist Dev');
const temp = mkdtempSync(join(tmpdir(), 'purist-panel-'));
const pictures = process.env.PICTURES;
const DOMAIN = 'com.nathanstandage.purist.dev';
let failed = 0, passed = 0;
const check = (what, ok, more = '') => { ok ? passed++ : failed++; console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}${ok ? '' : `\n     ${more}`}`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function run(steps, seconds) {
	const file = join(temp, 'steps.json');
	writeFileSync(file, JSON.stringify(steps));
	const r = spawnSync(app, steps.length ? ['--panel', file] : ['--drain', String(seconds ?? 20)], { encoding: 'utf8', timeout: 120000 });
	const lines = r.stdout.trim().split('\n').filter((l) => l.startsWith('{')).map((l) => JSON.parse(l));
	return { said: lines, end: lines.at(-1), killed: r.signal === 'SIGKILL', err: r.stderr };
}
const type = (t) => ['type', t], key = (k) => ['key', k], say = ['say'];

const LIST = '6. Lists/Shopping List.md';
const data = JSON.parse(readFileSync(join(vault, '.obsidian/plugins/purist/data.json'), 'utf8'));
const INBOX = data.inboxFile ?? '6. Lists/Inbox.md', PROJECT = `${data.projectsFolder ?? '4. Projects'}/Tennis.md`;
const read = (p) => readFileSync(join(vault, p), 'utf8');
const files = [INBOX, PROJECT, LIST];
const before = Object.fromEntries(files.map((f) => [f, read(f)]));
const count = (text) => files.reduce((n, f) => n + read(f).split('\n').filter((l) => l.includes(text)).length, 0);
const line = (f, text) => read(f).split('\n').find((l) => l.includes(text));
const saved = (name) => (existsSync(join(support, name)) ? JSON.parse(readFileSync(join(support, name), 'utf8')) : null);
const mine = () => (saved('outbox.json') ?? []).filter((i) => i.title.startsWith('ZZQ'));
const testObsidian = () => spawnSync('pgrep', ['-f', `MacOS/Obsidian --user-data-dir=${profile} `], { encoding: 'utf8' }).stdout.trim().split('\n').filter(Boolean).map(Number);

const day = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };

if (saved('outbox.json')?.length || saved('draft.json')) throw new Error('The dev app has a queue or a draft already. Clear it first.');
const oldLists = spawnSync('defaults', ['read', DOMAIN, 'listNotes'], { encoding: 'utf8' });
execFileSync('defaults', ['write', DOMAIN, 'listNotes', '-array', LIST]);
try {
	let r = run([['focus'], type('ZZQ one'), key('return')]);
	check('↩ adds to the Inbox', count('ZZQ one') === 1 && !!line(INBOX, 'ZZQ one') && r.end.waiting.length === 0, JSON.stringify(r));

	r = run([['focus'], type('ZZQ full'), key('tab'), type('Tennis'), say, ...(pictures ? [['picture', join(pictures, 'project.png')]] : []), key('tab'), say, type('tom'), key('tab'), type('2w'), key('tab'), type('+3'), key('tab'),
		type('every week'), key('tab'), type('note one'), key('return'), type('note two'), key('cmd+shift+l'), say, ...(pictures ? [['picture', join(pictures, 'full.png')]] : []), key('cmd+return')]);
	check('Tab picks the project and goes on to Start', r.said[0].suggestions[0] === 'Tennis' && r.said[1].place === 'Tennis' && r.said[1].focus === 'Start date', JSON.stringify(r.said));
	const full = line(PROJECT, 'ZZQ full') ?? '';
	check('every field lands', [day(1), day(14), day(3), 'every week', '⏫'].every((t) => full.includes(t)), `${full}\n${JSON.stringify(r)}`);
	const at = read(PROJECT).split('\n').findIndex((l) => l.includes('ZZQ full'));
	check('the note is under it', read(PROJECT).split('\n').slice(at + 1, at + 3).map((l) => l.trim()).join('|') === '- note one|- note two', read(PROJECT).split('\n').slice(at, at + 4).join('\n'));

	r = run([['focus'], type('ZZQ s1'), key('shift+return'), type('ZZQ s2'), key('shift+return'), type('ZZQ s3'), say, key('esc'), say, key('up'), key('return'), say, type(' edited'), key('shift+return'), say,
		...(pictures ? [['picture', join(pictures, 'stack.png')]] : []), key('return')]);
	check('Esc goes to the stack, and ↩ opens one', r.said[1].focus === 'Stacked tasks' && r.said[2].form === 'ZZQ s1', JSON.stringify(r.said));
	check('⇧↩ puts the edit back and returns to what was being typed', r.said[3].stack.join() === 'ZZQ s1 edited,ZZQ s2' && r.said[3].form === 'ZZQ s3', JSON.stringify(r.said[3]));
	const order = read(INBOX).split('\n').filter((l) => l.includes('ZZQ s')).map((l) => l.match(/ZZQ s\d( edited)?/)[0]).join();
	check('a stack lands once each, in order', order === 'ZZQ s1 edited,ZZQ s2,ZZQ s3' || order === 'ZZQ s3,ZZQ s2,ZZQ s1 edited', order);

	r = run([['focus'], type('ZZQ line'), key('tab'), type('shopping'), key('tab'), ['wait', '1'], say, ...(pictures ? [['picture', join(pictures, 'list.png')]] : []), key('return')]);
	check('a list line is plain text', /^- ZZQ line$/.test(line(LIST, 'ZZQ line') ?? ''), `${line(LIST, 'ZZQ line')} ${JSON.stringify(r)}`);

	r = run([['focus'], type('ZZQ bad'), key('tab'), key('tab'), type('someday'), key('return'), say, key('esc'), key('esc'), say, key('cmd+z'), say, key('esc'), key('esc')]);
	check('an unreadable date blocks saving', count('ZZQ bad') === 0 && r.said[0].message.includes('not a date') && r.said[0].focus === 'Start date', JSON.stringify(r.said));
	check('Esc discards and ⌘Z brings it back', r.said[1].form === '' && r.said[2].form === 'ZZQ bad', JSON.stringify(r.said));

	r = run([['focus'], type('ZZQ draft'), key('shift+return'), type('ZZQ half'), ['die']]);
	const draft = run([say, key('cmd+return')]);
	check('killed while typing: nothing is lost', r.killed && draft.said[0].form === 'ZZQ half' && draft.said[0].stack[0] === 'ZZQ draft' && count('ZZQ draft') === 1 && count('ZZQ half') === 1, JSON.stringify(draft));

	let settled = 0;
	const delays = [0, 5, 10, 20, 35, 50, 80, 120];
	for (const ms of delays) {
		const name = `ZZQ kill ${ms}ms`;
		const dead = run([['focus'], type(name), key('return'), ['dieWhenSending', String(ms)]]);
		const after = run([], 20);
		const ok = dead.killed && count(name) === 1 && after.end.waiting.length === 0 && after.end.attention.length === 0;
		if (ok) settled++; else console.log(`     ${ms}ms: ${count(name)} copies, ${JSON.stringify(after.end)} killed=${dead.killed}`);
	}
	check(`killing the app mid-send leaves exactly one (${settled}/${delays.length})`, settled === delays.length);

	if (process.argv.includes('--with-obsidian-restarts')) {
		for (const pid of testObsidian()) process.kill(pid, 'SIGTERM');
		for (let i = 0; i < 100 && testObsidian().length; i++) await sleep(100);
		r = run([['focus'], type('ZZQ off 1'), key('shift+return'), type('ZZQ off 2'), key('return'), ['die']]);
		check('with Obsidian closed, both are kept on disk', mine().length === 2 && count('ZZQ off') === 0, JSON.stringify(mine()));
		r = run([], 60);
		check('Obsidian is started, and both land once', testObsidian().length > 0 && count('ZZQ off 1') === 1 && count('ZZQ off 2') === 1 && !r.end.waiting.length && !r.end.attention.length, JSON.stringify(r.end));

		for (const ms of [0, 15, 40]) {
			const name = `ZZQ crash ${ms}ms`;
			const dead = run([['focus'], type(name), key('return'), ['dieWhenSending', String(ms)]]);
			for (const pid of testObsidian()) process.kill(pid, 'SIGKILL');
			for (let i = 0; i < 100 && testObsidian().length; i++) await sleep(50);
			const after = run([], 60), n = count(name), stuck = after.end.attention.some((a) => a[0] === name);
			check(`app and Obsidian both killed after ${ms} ms: ${n} in the vault${stuck ? ', and it needs attention' : ''}`, dead.killed && n <= 1 && (n === 1 || stuck) && !after.end.waiting.length, JSON.stringify(after.end));
			if (stuck) writeFileSync(join(support, 'outbox.json'), JSON.stringify(saved('outbox.json').filter((i) => i.title !== name)));
		}
	}
} finally {
	for (const f of files) if (read(f) !== before[f]) writeFileSync(join(vault, f), before[f]);
	if (oldLists.status !== 0) spawnSync('defaults', ['delete', DOMAIN, 'listNotes']);
	for (const f of ['draft.json', 'discarded-draft.json']) { const s = saved(f); if (s && JSON.stringify(s).includes('ZZQ')) rmSync(join(support, f)); }
	const left = saved('outbox.json');
	if (left?.length) writeFileSync(join(support, 'outbox.json'), JSON.stringify(left.filter((i) => !i.title.startsWith('ZZQ'))));
	rmSync(temp, { recursive: true, force: true });
	console.log(`${passed} passed, ${failed} failed. Spool files left: ${readdirSync(join(support, 'spool')).length}`);
}
process.exit(failed ? 1 : 0);
