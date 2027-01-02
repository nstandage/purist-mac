// Live test of the main window: drives a real one in the dev app (never shown) with key events, and checks
// the notes in test-vault after each action and after its undo. Makes its own notes and removes them.
//   node scripts/window-test.mjs [name of one check]
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, rmdirSync, statSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

const support = join(homedir(), 'Library/Application Support/com.nathanstandage.purist.dev');
const { vault } = JSON.parse(readFileSync(join(support, 'dev-instance.json'), 'utf8'));
if (!vault.endsWith('/test-vault')) throw new Error(`Refusing to run against ${vault}`);
const { connect } = await import(join(vault, '../scripts/cdp.mjs'));
const cdp = await connect();
const obsidian = (code) => cdp.evaluate(`await (async () => { ${code} })()`);
const base = await obsidian('return app.vault.adapter.basePath');
if (!base.endsWith('/test-vault') || realpathSync(base) !== vault) throw new Error(`Refusing to run against ${base}`);

const app = join(import.meta.dirname, '../.build/xcode/Build/Products/Debug/Purist Dev.app/Contents/MacOS/Purist Dev');
const temp = mkdtempSync(join(tmpdir(), 'purist-window-'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const only = process.argv.slice(2).find((a) => !a.startsWith('--'));
let passed = 0;
const failures = [];
const check = (what, ok, more = '') => { ok ? passed++ : failures.push(what); console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}${ok ? '' : `\n     ${more}`}`); };

function notes(dir = vault, out = {}) {
	for (const name of readdirSync(dir)) {
		if (name.startsWith('.')) continue;
		const path = join(dir, name);
		if (statSync(path).isDirectory()) notes(path, out);
		else if (name.endsWith('.md')) out[path.slice(vault.length + 1)] = readFileSync(path, 'utf8');
	}
	return out;
}
const diff = (a, b) => [...new Set([...Object.keys(a), ...Object.keys(b)])].filter((k) => a[k] !== b[k]);

const day = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const A = '4. Projects/ZZW One.md', B = '4. Projects/ZZW Two.md', C = '4. Projects/ZZW Three.md', D = '4. Projects/ZZW Links.md';
const pageFolder = '6. Lists/ZZW Folder', page = `${pageFolder}/ZZW Page.md`;
const web = 'ZZW site https://example.com/a?b=1', wiki = 'ZZW page [[ZZW Page|a page]]', long = `ZZW long ${'many words that wrap '.repeat(12)}[[ZZW Page]]`;
const front = (extra = '') => `---\nstatus: active\narea: "[[ZZW Area]]"\n${extra}sequential: false\n---\n## Actions\n`;
const mine = {
	[A]: `${front()}- [ ] #task ZZW parent 📅 ${day(0)}\n\t- [ ] #task ZZW child\n\t\t- deep note\n\t- a note\n- [ ] #task ZZW weekly 🔁 every week 📅 ${day(0)}\n- [ ] #task ZZW plain\n- [ ] #task ZZW last\n\n## Notes\nSee [[ZZW Two]].\n`,
	[B]: `${front('parent: "[[ZZW One]]"\n')}- [ ] #task ZZW other\n\n## Notes\n`,
	[C]: `${front()}\n## Notes\n`,
	[D]: `${front()}- [ ] #task ${web}\n- [ ] #task ${wiki}\n- [ ] #task ${long}\n- [ ] #task ZZW to [[ZZW Two]]\n- [ ] #task ZZW gone [[ZZW Nowhere]]\n- [ ] #task ZZW noted\n\t- see [[ZZW Page#Part]]\n- [ ] #task ZZW planned ⏳ ${day(2)} 📅 ${day(4)}\n- [ ] #task ZZW starts 🛫 ${day(2)}\n\n## Notes\n`,
	[page]: 'A page.\n',
};
const original = notes();
for (const p of Object.keys(mine)) if (original[p] !== undefined) throw new Error(`${p} already exists`);
for (const f of ['outbox.json', 'typing.json']) if (existsSync(join(support, f)) && !['[]', '{}'].includes(readFileSync(join(support, f), 'utf8'))) throw new Error(`The dev app has something in ${f}. Clear it first.`);
const accepts = await obsidian(`const s = app.plugins.plugins.purist.settings; const old = s.projectTemplateAcceptsAnswers; s.projectTemplateAcceptsAnswers = true; return old`);
const asks = await obsidian(`return app.plugins.plugins.purist.settings.confirmSubtasks`);
const kept = await obsidian(`const s = app.plugins.plugins.purist.settings; return JSON.stringify({ favorites: s.favorites, perspectives: s.perspectives, confirmSubtasks: s.confirmSubtasks, showOnStartDay: s.showOnStartDay })`);
await obsidian(`app.plugins.plugins.purist.settings.showOnStartDay = false`);

const text = (p) => readFileSync(join(vault, p), 'utf8');
const lineWith = (p, t) => text(p).split('\n').find((l) => l.includes(t)) ?? '';
const go = (p) => ['go', 'project', p], sel = (...t) => ['select', ...t], key = (k) => ['key', k], type = (t) => ['type', t], settle = ['settle'], say = ['say'], undo = [key('cmd+z'), settle, say];

/** Runs steps, looks at the notes in between, then undoes `undos` times and compares every note byte for byte. */
async function trip(name, steps, look, undos = 1) {
	if (only && !name.includes(only)) return;
	const start = notes(), snap = join(temp, 'mid.json');
	// The app waits while this looks: two runs would lose the undo list, so a pause is a file that appears.
	const said = await new Promise((resolve) => {
		const all = [...steps, settle, say, ['mark', join(temp, 'ready')], ['until', join(temp, 'go')], ...Array(undos).fill(undo).flat()];
		writeFileSync(join(temp, 'steps.json'), JSON.stringify(all));
		for (const f of ['ready', 'go']) rmSync(join(temp, f), { force: true });
		{
			const p = spawn(app, ['--window', join(temp, 'steps.json')]);
			let out = '', err = '';
			p.stdout.on('data', (d) => (out += d));
			p.stderr.on('data', (d) => (err += d));
			// Changes a perspective in Obsidian while the app has it open.
			const other = setInterval(async () => {
				if (!existsSync(join(temp, 'other'))) return;
				clearInterval(other);
				rmSync(join(temp, 'other'));
				await obsidian(`const p = app.plugins.plugins.purist; p.settings.perspectives = p.settings.perspectives.map((x) => x.name === 'ZZW View' ? { ...x, icon: 'flag' } : x); await p.saveSettings()`);
				writeFileSync(join(temp, 'changed'), '');
			}, 50);
			p.on('exit', () => clearInterval(other));
			const done = setInterval(() => {
				if (!existsSync(join(temp, 'ready'))) return;
				clearInterval(done);
				writeFileSync(snap, JSON.stringify(notes()));
				writeFileSync(join(temp, 'go'), '');
			}, 20);
			const kill = setTimeout(() => p.kill('SIGKILL'), 60000);
			p.on('exit', (code) => {
				clearInterval(done); clearTimeout(kill);
				const lines = out.split('\n').filter((l) => l.startsWith('{')).map((l) => JSON.parse(l));
				resolve(Object.assign(lines, { failed: code !== 0 ? `exit ${code} ${err.slice(-500)}` : '' }));
			});
		}
	});
	if (said.failed || !existsSync(snap)) return check(name, false, said.failed || 'never got to the end');
	const now = JSON.parse(readFileSync(snap, 'utf8'));
	rmSync(snap);
	const mid = said.at(-1 - undos);
	let good = false, detail = '';
	try { [good, detail] = look(now, mid, said); } catch (e) { detail = String(e); }
	check(name, good, `${detail}\n     ${JSON.stringify(mid)}\n     ${diff(start, now).map((k) => `${k}: ${now[k]}`).join('\n')}`);
	if (undos) {
		const wrong = diff(start, notes());
		check('  undo puts every note back byte for byte', wrong.length === 0 && !said.at(-1).alerts.length, `${wrong.join(', ')} ${JSON.stringify(said.at(-1).alerts)}`);
		for (const k of wrong) if (start[k] !== undefined) writeFileSync(join(vault, k), start[k]); else rmSync(join(vault, k), { force: true });
		if (wrong.length) await sleep(1500);
	}
}
const find = (t, s) => t.split('\n').find((l) => l.includes(s)) ?? '';
const titles = (t) => t.split('\n').filter((l) => /- \[.\]/.test(l)).map((l) => `${l.match(/^\t*/)[0].length}${l.match(/\[(.)\]/)[1]}${l.match(/ZZW [\w ]*\w/)?.[0]}`).join(' ');

try {
	for (const [p, t] of Object.entries(mine)) { mkdirSync(dirname(join(vault, p)), { recursive: true }); writeFileSync(join(vault, p), t); }
	const inbox = '6. Lists/Inbox.md';
	writeFileSync(join(vault, inbox), `${original[inbox].replace(/\n*$/, '\n')}- [ ] #task ZZW in one [[ZZW Three]] 📅 ${day(1)}\n\t- [ ] #task ZZW under\n\t- in note\n- [ ] #task ZZW in two 🆔 zzwtwo\n- [ ] #task ZZW in three ⛔ zzwtwo\n`);
	const mineIn = text(inbox);
	await sleep(2500);

	await trip('Space completes, and the row stays ticked', [go(A), sel('ZZW plain'), key('space')], (n, w) => [/\[x\].*ZZW plain/.test(find(n[A], 'ZZW plain')) && w.rows.includes('ZZW plain (completed)') && w.selected[0] === 'ZZW plain', '']);
	await trip('⌘K cleans it up', [go(A), sel('ZZW plain'), key('space'), settle, key('cmd+k')], (n, w) => [!w.rows.some((r) => r.includes('ZZW plain')), '']);
	await trip('Space on a ticked task reopens it', [go(A), sel('ZZW plain'), key('space'), settle, key('space')], (n, w) => [n[A] === mine[A] && w.rows.includes('ZZW plain'), ''], 2);
	await obsidian(`app.plugins.plugins.purist.settings.confirmSubtasks = false`);
	await trip('with Purist’s question turned off, it does not ask', [go(A), sel('ZZW parent'), key('space')], (n, w) => [/\[x\]/.test(find(n[A], 'ZZW child')) && !w.alerts.length, '']);
	await obsidian(`app.plugins.plugins.purist.settings.confirmSubtasks = ${JSON.stringify(asks)}`);
	await trip('a parent asks, and closes what is under it', [go(A), sel('ZZW parent'), key('right'), sel('ZZW parent'), key('space')], (n, w) => [/\[x\]/.test(find(n[A], 'ZZW child')) && w.alerts[0].includes('and 1 subtask') && w.rows.includes('> ZZW child (completed)'), '']);
	await trip('No leaves it alone', [go(A), ['no'], sel('ZZW parent'), key('space')], (n) => [n[A] === mine[A], ''], 0);
	await trip('a repeating task leaves its next occurrence', [go(A), sel('ZZW weekly'), key('space')], (n, w) => [n[A].split('ZZW weekly').length === 3 && w.rows.includes('ZZW weekly') && w.rows.includes('ZZW weekly (completed)'), '']);
	await trip('and reopening removes it again', [go(A), sel('ZZW weekly'), key('space'), settle, sel('ZZW weekly'), ['run', 'cleanUp']], (n, w) => [w.rows.filter((r) => r.includes('weekly')).length === 1, '']);
	const d1 = (f, b) => ['day', f, b];
	await trip('date buttons set, add and clear', [go(A), sel('ZZW plain'), d1('Start', 'Today'), settle, d1('Scheduled', '+1w'), settle, d1('Due', '+1d'), d1('Due', '+1d'), d1('Due', '+1d'), settle, d1('Start', 'Clear')], (n, w) => [find(n[A], 'ZZW plain') === `- [ ] #task ZZW plain ⏳ ${day(7)} 📅 ${day(3)}` && w.focus === 'Tasks' && w.selected[0] === 'ZZW plain', find(n[A], 'ZZW plain')], 6);
	await trip('each selected task counts from its own date', [go(A), sel('ZZW last'), d1('Due', '+1w'), settle, sel('ZZW parent', 'ZZW last'), d1('Due', '+1d')], (n) => [find(n[A], 'ZZW parent').endsWith(day(1)) && find(n[A], 'ZZW last').endsWith(day(8)), n[A]], 3);
	await trip('a day picked in the calendar', [go(A), sel('ZZW parent', 'ZZW last'), ['calendar', 'Due', day(45)]], (n) => [find(n[A], 'ZZW parent').endsWith(day(45)) && find(n[A], 'ZZW last').endsWith(day(45)), n[A]]);
	await trip('the calendar opens, and arrows and Return pick a day', [go(A), sel('ZZW plain'), ['popover', 'Due', 'down', 'right', 'return']], (n, w, all) => [all[0].popover && all[0].keyboard && !all[1].popoverAfter && find(n[A], 'ZZW plain').endsWith(day(8)), JSON.stringify(all.slice(0, 2))]);
	if (process.env.PICTURES) await trip('pictures of the date buttons', [go(A), sel('ZZW parent'), ...['picture', 'calendar'].map((k) => (k === 'picture' ? [k, join(process.env.PICTURES, 'dates.png')] : [k, 'Due', 'picture', join(process.env.PICTURES, 'calendar.png')]))], () => [true, ''], 0);
	await trip('a button adds to what is being typed', [go(A), sel('ZZW plain'), key('d'), type('2w'), d1('Due', '+1d')], (n, w) => [find(n[A], 'ZZW plain').endsWith(day(15)) && w.focus === 'Tasks', find(n[A], 'ZZW plain')], 2);
	await trip('and replaces what it can’t read', [go(A), sel('ZZW plain'), key('d'), type('blah'), d1('Due', 'Today')], (n, w) => [find(n[A], 'ZZW plain').endsWith(day(0)) && w.focus === 'Tasks', find(n[A], 'ZZW plain')]);
	await trip('a project’s dates have them too', [go(A), ['clickTitle'], d1('Due', '+1w'), settle, ['calendar', 'Start', day(1)]], (n) => [n[A].includes(`due: ${day(7)}`) && n[A].includes(`start: ${day(1)}`), n[A]], 2);
	await trip('⇧X skips to the next date', [go(A), sel('ZZW weekly'), key('shift+x')], (n, w) => [find(n[A], 'ZZW weekly') === `- [ ] #task ZZW weekly 🔁 every week 📅 ${day(7)}` && w.rows.some((r) => r.startsWith('ZZW weekly') && !/completed|cancelled/.test(r)), find(n[A], 'ZZW weekly')]);
	await trip('X cancels', [go(A), sel('ZZW plain'), key('x')], (n, w) => [/\[-\]/.test(find(n[A], 'ZZW plain')) && w.rows.includes('ZZW plain (cancelled)'), '']);
	await trip('⌘⌫ deletes, with what is under it', [go(A), sel('ZZW parent'), key('cmd+delete')], (n, w) => [titles(n[A]) === '0 ZZW weekly 0 ZZW plain 0 ZZW last' && !n[A].includes('deep note') && !w.rows.some((r) => r.includes('parent')), titles(n[A])]);
	await trip('F flags several, with one undo', [go(A), sel('ZZW plain', 'ZZW last'), key('f')], (n, w) => [find(n[A], 'ZZW plain').includes('⏫') && find(n[A], 'ZZW last').includes('⏫') && w.undo.length === 1, '']);
	await trip('D sets a due date on several', [go(A), sel('ZZW parent', 'ZZW plain'), say, key('d'), type('+3'), key('return')], (n, w, all) => [find(n[A], 'ZZW parent').includes(day(3)) && find(n[A], 'ZZW plain').includes(day(3)) && all[0].inspector.duePlaceholder === 'Multiple' && w.focus === 'Tasks', JSON.stringify(all[0].inspector)]);
	await trip('S, ⇧S and R set the others', [go(A), sel('ZZW plain'), key('s'), type('tom'), key('return'), key('shift+s'), type('2d'), key('return'), key('d'), type('1w'), key('return'), key('r'), type('every month'), key('return')], (n) => [[`🛫 ${day(1)}`, `⏳ ${day(2)}`, `📅 ${day(7)}`, '🔁 every month'].every((x) => find(n[A], 'ZZW plain').includes(x)), find(n[A], 'ZZW plain')], 4);
	await trip('an unreadable date is not sent', [go(A), sel('ZZW plain'), key('d'), type('whenever'), key('return'), say, key('esc')], (n, w, all) => [n[A] === mine[A] && all[0].focus === 'Due' && w.focus === 'Tasks', JSON.stringify(all[0].focus)], 0);
	await trip('E edits the title in place', [go(A), sel('ZZW plain'), key('e'), type('ZZW renamed'), key('return')], (n, w) => [lineIs(n[A], '- [ ] #task ZZW renamed') && w.rows.includes('ZZW renamed') && w.focus === 'Tasks', '']);
	await trip('Esc gives up a title', [go(A), sel('ZZW plain'), key('cmd+return'), type('no'), key('esc')], (n, w) => [n[A] === mine[A] && w.rows.includes('ZZW plain'), ''], 0);
	await trip('⇧E edits the note, and ⌘↩ saves it', [go(A), sel('ZZW parent'), key('shift+e'), key('return'), type('more'), key('cmd+return')], (n, w) => [n[A].includes('\t- a note\n\t- more\n') && w.focus === 'Tasks', '']);
	await trip('M moves to a project, and the row stays', [go(A), sel('ZZW parent'), key('m'), ['palette', 'ZZW two']], (n, w) => [titles(n[B]).includes('0 ZZW parent 1 ZZW child') && !n[A].includes('ZZW parent') && w.rows.includes('ZZW parent (left)'), '']);
	await trip('↩ adds a task below, in the same note', [go(A), sel('ZZW plain'), key('return'), type('ZZW new'), key('return')], (n, w) => [titles(n[A]).endsWith('0 ZZW plain 0 ZZW new 0 ZZW last') && w.selected[0] === 'ZZW new', titles(n[A])]);
	await trip('⇧↩ adds one above', [go(A), sel('ZZW plain'), key('shift+return'), type('ZZW new'), key('return')], (n) => [titles(n[A]).includes('ZZW new 0 ZZW plain'), titles(n[A])]);
	await trip('below a parent means after its subtasks', [go(A), sel('ZZW parent'), key('right'), sel('ZZW parent'), key('return'), type('ZZW new'), key('return')], (n) => [titles(n[A]).startsWith('0 ZZW parent 1 ZZW child 0 ZZW new'), titles(n[A])]);
	await trip('beside a subtask it is a subtask', [go(A), sel('ZZW parent'), key('right'), sel('ZZW child'), key('return'), type('ZZW new'), key('return')], (n, w) => [titles(n[A]).startsWith('0 ZZW parent 1 ZZW child 1 ZZW new') && w.rows.includes('> ZZW new'), titles(n[A])]);
	await trip('an empty new task creates nothing', [go(A), sel('ZZW plain'), key('c'), key('return')], (n, w) => [n[A] === mine[A] && !w.rows.includes('draft'), ''], 0);
	await trip('in Upcoming it goes in the same note and stays in sight', [['go', 'upcoming'], sel('ZZW weekly'), key('return'), type('ZZW new'), key('return')], (n, w) => [titles(n[A]).includes('ZZW weekly 0 ZZW new') && w.rows.some((r) => r.startsWith('ZZW new')), titles(n[A])]);
	await trip('with nothing selected it goes to the Inbox', [['go', 'upcoming'], key('c'), type('ZZW new'), key('return')], (n) => [n['6. Lists/Inbox.md'].includes('ZZW new'), '']);
	await trip('an edited task in Upcoming stays put', [['go', 'upcoming'], sel('ZZW weekly'), key('d'), type('+9'), key('return'), settle, say, key('cmd+k')], (n, w, all) => [all[0].rows.includes('ZZW weekly (left)') || all[0].rows.includes('ZZW weekly'), JSON.stringify(all[0].rows)]);
	await trip('dragging reorders at once', [go(A), ['drop', 'ZZW last', 'before', 'ZZW plain']], (n, w) => [titles(n[A]).endsWith('ZZW last 0 ZZW plain') && w.rows.indexOf('ZZW last') < w.rows.indexOf('ZZW plain'), titles(n[A])]);
	await trip('dragging onto a task nests it', [go(A), ['drop', 'ZZW last', 'under', 'ZZW plain']], (n) => [titles(n[A]).endsWith('0 ZZW plain 1 ZZW last'), titles(n[A])]);
	await trip('A goes to the project and selects the task', [['go', 'upcoming'], sel('ZZW weekly'), key('a')], (n, w) => [w.title === 'ZZW One' && w.selected[0] === 'ZZW weekly', ''], 0);
	const pic = (name) => (process.env.PICTURES ? [['picture', join(process.env.PICTURES, `${name}.png`)]] : []);
	await trip('search: / goes to the search field, which finds a subtask and opens what it is under', [['go', 'inbox'], key('slash'), ['search', 'zzw chi'], say, key('return')], (n, w, all) => [all[0].focus === 'Search tasks' && all[0].found.join() === 'ZZW child' && w.title === 'ZZW One' && w.selected[0] === 'ZZW child' && w.searching === '' && w.focus === 'Tasks', JSON.stringify(all)], 0);
	await trip('search: ↓ picks the next one, and Esc clears it', [['go', 'inbox'], key('slash'), ['search', 'zzw pla'], key('esc'), say, key('slash'), ['search', 'zzw p'], say, key('down'), key('return')], (n, w, all) => [all[0].searching === '' && !all[0].found.length && all[0].focus === 'Tasks' && all[0].title === 'Inbox' && w.selected[0] === all[1].found[1], JSON.stringify(all)], 0);
	await trip('search: what was found goes away with the window, and ↓ brings it back', [['go', 'inbox'], key('slash'), ['search', 'zzw chi'], ['leave'], say, key('down')], (n, w, all) => [!all[0].found.length && all[0].searching === 'zzw chi' && w.found.join() === 'ZZW child', JSON.stringify(all)], 0);
	await trip('search: / works in the narrowest window', [['go', 'inbox'], ['narrow', '620'], ['wait', '0.3'], key('slash'), ['wait', '0.5'], ['search', 'zzw chi'], say, ...pic('search-narrow'), key('return')], (n, w, all) => [all[0].focus === 'Search tasks' && all[0].found.join() === 'ZZW child' && w.title === 'ZZW One', JSON.stringify(all)], 0);
	await trip('links: a web address opens', [go(D), ['click', 'link', web]], (n, w) => [w.opened.join() === 'https://example.com/a?b=1' && !w.selected.length, ''], 0);
	await trip('links: a note in any folder opens by its name', [go(D), ['click', 'link', wiki]], (n, w) => [w.opened.join() === page && !w.alerts.length, ''], 0);
	await trip('links: on the last line of a long title', [go(D), ['click', 'end', long], ...pic('links')], (n, w) => [w.opened.join() === page, ''], 0);
	await trip('links: in a note under a task', [go(D), sel('ZZW noted'), key('right'), ['click', 'note', 'ZZW noted']], (n, w) => [w.opened.join() === page, ''], 0);
	await trip('links: a project is shown here', [go(D), ['click', 'link', 'ZZW to [[ZZW Two]]']], (n, w) => [w.title === 'ZZW Two' && w.heading === 'ZZW Two' && !w.opened.length, ''], 0);
	await trip('links: a note that is not there says so', [go(D), ['click', 'link', 'ZZW gone [[ZZW Nowhere]]']], (n, w) => [!w.opened.length && w.alerts[0]?.includes('ZZW Nowhere'), ''], 0);
	await trip('links: a click on the rest of the title goes to the table, which selects', [go(D), ['click', 'text', web]], (n, w) => [w.clicked === 'TaskTable' && !w.opened.length, ''], 0);
	await trip('title: a click selects the project, and its fields can be edited from there', [go(C), go(A), sel('ZZW plain'), say, ['clickTitle'], say, key('d'), type('+5'), key('return')], (n, w, all) => [!all[0].titleSelected && all[1].titleSelected && all[1].focus === 'Tasks' && all[1].inspector.title === 'ZZW One' && n[A].includes(`due: ${day(5)}`) && w.titleSelected && w.focus === 'Tasks', JSON.stringify(all)]);
	await trip('title: ↑ from the first task reaches it, and ↓ goes back', [go(A), sel('ZZW parent'), key('up'), say, key('up'), say, key('down'), say, key('down')], (n, w, all) => [all[0].titleSelected && all[0].inspector.title === 'ZZW One' && all[1].titleSelected && all[2].selected.join() === 'ZZW parent' && !all[2].titleSelected && w.selected.join() === 'ZZW weekly', JSON.stringify(all)], 0);
	await trip('title: E goes to its name, and ⇧A opens its note', [go(A), ['clickTitle'], key('shift+a'), say, key('e')], (n, w, all) => [all[0].opened.join() === A && w.focus === 'Title', JSON.stringify(all)], 0);
	await trip('title: a click on an empty place deselects everything, and the keys start again from there', [go(A), sel('ZZW plain'), ['clickEmpty'], settle, say, settle, key('up'), say, ['clickEmpty'], settle, key('down')], (n, w, all) => [!all[0].selected.length && !all[0].titleSelected && all[0].emptyInspector && all[1].titleSelected && !all[1].emptyInspector && w.selected.join() === 'ZZW parent', JSON.stringify(all)], 0);
	await trip('title: and in a project with no tasks', [go(C), say, ['clickEmpty'], settle, say, ['sidebar', C], settle], (n, w, all) => [all[0].titleSelected && !all[1].titleSelected && all[1].emptyInspector && w.titleSelected, JSON.stringify(all)], 0);
	await trip('title: other views have nothing to select', [['go', 'inbox'], ['clickTitle'], ['banner', 'A line above it.'], ...pic('header-banner'), go(A), ['clickTitle'], ['narrow', '820'], ...pic('header-narrow'), ['go', 'inbox']], (n, w) => [!w.titleSelected && w.heading === 'Inbox', ''], 0);
	await trip('Upcoming: planned days are listed, and its button shows start dates', [go(A), ['upcomingMenu'], ['go', 'upcoming'], ['upcomingMenu'], say, ...pic('upcoming'), ['upcomingMenu', 'press'], settle, ['upcomingMenu'], say, ['upcomingMenu', 'press'], settle], (n, w, all) => [!all[0].shown && all[1].shown && all[1].items[0] === 'Show Start Dates' && all[2].rows.filter((r) => r === 'ZZW planned').length === 2 && !all[2].rows.includes('ZZW starts') && all[4].items[0] === 'Show Start Dates on' && all[5].rows.includes('ZZW starts') && !w.rows.includes('ZZW starts'), JSON.stringify(all)], 0);
	await trip('⌘O jumps', [['go', 'inbox'], key('cmd+o'), ['palette', 'zzw two']], (n, w) => [w.title === 'ZZW Two', ''], 0);
	await trip('Esc and Tab move between the areas', [go(A), sel('ZZW plain'), key('tab'), say, key('esc'), say, key('esc')], (n, w, all) => [all[0].focus === 'Title' && all[1].focus === 'Tasks' && w.focus === 'Sidebar', JSON.stringify(all.map((x) => x.focus))], 0);
	await trip('two quick changes in a row both land', [go(A), sel('ZZW plain'), key('f'), key('x'), sel('ZZW last'), key('space')], (n) => [/\[-\].*⏫/.test(find(n[A], 'ZZW plain')) && /\[x\]/.test(find(n[A], 'ZZW last')), ''], 3);

	// Projects
	await trip('↩ in the sidebar makes a sibling project', [go(C), ['sidebar', C], key('return'), type('ZZW Made'), key('return'), ['wait', '1']], (n, w) => [/area: "?\[\[ZZW Area\]\]/.test(n['4. Projects/ZZW Made.md'] ?? '') && /status: "?active/.test(n['4. Projects/ZZW Made.md']) && n['4. Projects/ZZW Made.md'].includes('sequential: true') && w.title === 'ZZW Made', '']);
	await trip('from a sub-project it gets the same parent', [go(B), ['sidebar', B], key('shift+return'), type('ZZW Made'), key('return'), ['wait', '1']], (n) => [/parent: "?\[\[ZZW One\]\]/.test(n['4. Projects/ZZW Made.md'] ?? ''), '']);
	await trip('Esc before naming makes nothing', [go(C), ['sidebar', C], key('return'), type('ZZW No'), key('esc')], (n, w) => [!n['4. Projects/ZZW No.md'] && w.focus === 'Sidebar', ''], 0);
	await trip('⌘↩ renames, with its links', [go(B), ['sidebar', B], key('cmd+return'), type('ZZW Renamed'), key('return'), ['wait', '1']], (n, w) => [!!n['4. Projects/ZZW Renamed.md'] && n[A].includes('[[ZZW Renamed]]') && w.title === 'ZZW Renamed', '']);
	await trip('dropping onto a project makes it a child', [go(C), ['dropProject', C, 'project', A, '-1']], (n) => [/parent: "?\[\[ZZW One\]\]/.test(n[C]), n[C]]);
	await trip('dropping onto an area takes it out of its parent', [go(B), ['dropProject', B, 'area', 'ZZW Area', '-1']], (n) => [!/parent: .*One/.test(n[B]), n[B]]);
	await trip('dropping above a sibling orders it', [go(C), ['dropProject', C, 'area', 'ZZW Area', '0']], (n) => [/order: /.test(n[C]), n[C]]);
	await trip('a project can’t go under itself', [go(A), ['dropProject', A, 'project', B, '-1']], (n, w, all) => [all[0].refused === true && n[A] === mine[A], ''], 0);
	await trip('its due date is set in the inspector', [go(C), ['run', 'back'], ['inspect', 'due'], type('+5'), key('return')], (n) => [n[C].includes(`due: ${day(5)}`), n[C]]);

	// Process Inbox. Each starts by skipping to the task.
	const pk = (k) => ['process', 'key', k], pt = (t) => ['process', 'type', t], ps = ['process', 'say'], at = (t) => ['process', 'until', t], z = [['go', 'inbox'], key('z')];
	const one = 'ZZW in one [[ZZW Three]]';
	await trip('Z opens Process Inbox, with what is under the task and its linked project first', [...z, at(one), ps, ...(process.env.PICTURES ? [['process', 'picture', join(process.env.PICTURES, 'process.png')], ['picture', join(process.env.PICTURES, 'inbox.png')]] : [])], (n, w, all) => [all[0].process === one && all[0].children.includes('1 subtask · 1 note') && all[0].children.includes('ZZW under') && all[0].choices[0] === 'ZZW Three' && all[0].choices.at(-1).startsWith('Turn into') && all[0].focus === 'Search projects', JSON.stringify(all[0])], 0);
	await trip('↩ moves it, with everything under it, and shows the next', [...z, at(one), pt('zzw two'), pk('return'), ps], (n, w, all) => [titles(n[B]).includes('0 ZZW in one') && n[B].includes('\t- in note') && !n[inbox].includes('ZZW in one') && all[0].process === 'ZZW in two', JSON.stringify(all[0])]);
	await trip('a new title and date are saved as it moves', [...z, at('ZZW in two'), ['process', 'title'], pt('ZZW better'), pk('return'), ps, pk('cmd+return'), pt('+4'), ps, pt(''), pk('return')], (n, w, all) => [all[0].focus === 'Search projects' && all[1].focus === 'Due' && Object.values(n).some((t) => find(t, 'ZZW better').includes(day(4))) && !n[inbox].includes('ZZW better') && !n[inbox].includes('ZZW in two'), JSON.stringify(all)], 2);
	await trip('an unreadable date holds it there', [...z, at('ZZW in two'), pk('cmd+return'), pt('whenever'), pk('return'), ps, pk('cmd+right')], (n, w, all) => [n[inbox] === mineIn && all[0].process === 'ZZW in two' && all[0].focus === 'Due', JSON.stringify(all[0])], 0);
	await trip('⌘→ skips, and a subtask comes up in its own right', [...z, at(one), pk('cmd+right'), ps, at('no such task'), ps], (n, w, all) => [n[inbox] === mineIn && all[0].process === 'ZZW under' && all[1].count === 'Nothing left to process.', JSON.stringify(all)], 0);
	await trip('⌘D completes, after asking about subtasks', [...z, at(one), pk('cmd+d'), ps], (n, w, all) => [/\[x\]/.test(find(n[inbox], 'ZZW in one')) && /\[x\]/.test(find(n[inbox], 'ZZW under')) && all[0].alerts[0].includes('1 subtask') && all[0].process === 'ZZW in two', JSON.stringify(all[0])]);
	await trip('⌘⌫ cancels', [...z, at('ZZW in two'), pk('cmd+delete')], (n) => [/\[-\]/.test(find(n[inbox], 'ZZW in two')), '']);
	await trip('⌘⇧⌫ deletes', [...z, at(one), pk('cmd+shift+delete')], (n) => [!n[inbox].includes('ZZW in one') && !n[inbox].includes('ZZW under') && n[inbox].includes('ZZW in two'), '']);
	const madeNote = '4. Projects/ZZW Made.md';
	// Undoing "turn into project" leaves the note, as Purist does, so these put things back themselves.
	const reset = async () => { rmSync(join(vault, madeNote), { force: true }); writeFileSync(join(vault, inbox), mineIn); await sleep(1500); };
	const tidy = async (name, steps, look) => { await trip(name, steps, look, 0); if (!only || name.includes(only)) await reset(); };
	await tidy('⌘⇧P turns it into a project, after a warning that a task waits for it', [...z, at('ZZW in two'), ['projectNamed', 'ZZW Made', 'ZZW Area'], pk('cmd+shift+p'), settle, ['wait', '2'], ps], (n, w, all) => [!!n[madeNote] && !n[inbox].includes('ZZW in two') && all[0].alerts[0].includes('ZZW in three') && all[0].process === 'ZZW in three', JSON.stringify(all[0])]);
	await tidy('No to that warning leaves the task', [...z, at('ZZW in two'), ['no'], ['projectNamed', 'ZZW Made'], pk('cmd+shift+p'), settle, ['wait', '1'], ps], (n, w, all) => [!n[madeNote] && n[inbox] === mineIn && all[0].process === 'ZZW in two', JSON.stringify(all[0])]);
	await tidy('⌘⇧N makes a project and moves the task into it', [...z, at(one), ['projectNamed', 'ZZW Made', 'ZZW Area'], pk('cmd+shift+n'), settle, ['wait', '2'], ps], (n, w, all) => [titles(n[madeNote] ?? '').startsWith('0 ZZW in one') && !n[inbox].includes('ZZW in one'), n[madeNote]]);

	await tidy('M can turn one task into a new project', [['go', 'inbox'], sel('ZZW in three'), ['projectNamed', 'ZZW Made', 'ZZW Area'], key('m'), ['palette', 'no such project'], settle, ['wait', '2']], (n, w) => [!!n[madeNote] && !n[inbox].includes('ZZW in three') && w.title === 'ZZW Made', n[madeNote]]);
	await tidy('and move several into one', [['go', 'inbox'], sel('ZZW in two', 'ZZW in three'), ['projectNamed', 'ZZW Made', 'ZZW Area'], key('m'), ['palette', 'no such project'], settle, ['wait', '2']], (n) => [titles(n[madeNote] ?? '') === '0 ZZW in two 0 ZZW in three' && !n[inbox].includes('ZZW in t'), n[madeNote]]);

	await trip('the start day switch is Purist’s own', [['startDay'], settle, say, ['startDay'], settle], (n, w, all) => [all[0].startDay !== w.startDay, ''], 0);
	// Favorites and perspectives, which Purist keeps in its settings. No undo.
	const says = (w) => JSON.stringify({ favorites: w.favorites, perspectives: w.perspectives, title: w.title });
	await trip('a project becomes a favorite, moves to the top and stops being one', [go(A), ['favorite'], settle, say, ['favoriteAt', '0'], settle, say, ['favorite'], settle], (n, w, all) => [all[0].favorites.at(-1) === 'ZZW One' && all[1].favorites[0] === 'ZZW One' && !w.favorites.includes('ZZW One') && w.favorites.length === all[0].favorites.length - 1, all.map(says).join()], 0);
	await trip('right-clicking a project offers what it should', [['menu', 'project', A]], (n, w, all) => [all[0].menu.join() === 'Add to Favorites,,New Project Beside It,Rename,,Open in Obsidian', JSON.stringify(all[0])], 0);
	await trip('a perspective is previewed, made, changed and deleted', [
		['perspective', 'new'], ['perspective', 'name', 'ZZW View'], ['perspective', 'query', 'not done\nnonsense here'], ['wait', '1.5'], ['perspective', 'say'], ['perspective', 'save'], settle, ['perspective', 'say'],
		['perspective', 'query', 'not done\ndescription includes ZZW plain'], ['wait', '1.5'], ['perspective', 'say'], ['perspective', 'save'], settle, say,
		['perspective', 'edit'], ['perspective', 'name', 'ZZW View 2'], ['perspective', 'save'], settle, say, ['perspective', 'edit'], ['perspective', 'delete'], settle], (n, w, all) => [
		all[0].error && all[1].problem.includes('Tasks can') && all[2].preview === '1 open task match.' && all[3].title === 'ZZW View' && all[3].rows.includes('ZZW plain') && all[4].title === 'ZZW View 2' && !w.perspectives.some((p) => p.includes('ZZW')) && w.title === 'Inbox', JSON.stringify(all)], 0);
	await trip('a perspective changed in Obsidian is not overwritten unasked', [
		['perspective', 'new'], ['perspective', 'name', 'ZZW View'], ['perspective', 'save'], settle, ['perspective', 'edit'], ['perspective', 'name', 'ZZW Mine'], ['mark', join(temp, 'other')], ['until', join(temp, 'changed')], ['perspective', 'save'], settle, ['perspective', 'say'], ['perspective', 'save'], settle, say, ['perspective', 'edit'], ['perspective', 'delete'], settle], (n, w, all) => [
		all[0].problem.includes('changed somewhere else') && all[1].perspectives.includes('ZZW Mine'), JSON.stringify(all)], 0);

	// Last, because it quits the test Obsidian. The app starts it again.
	if (process.argv.includes('--offline')) {
		const profile = JSON.parse(readFileSync(join(support, 'dev-instance.json'), 'utf8')).profile;
		const running = () => spawnSync('pgrep', ['-f', `MacOS/Obsidian --user-data-dir=${profile} `], { encoding: 'utf8' }).stdout.trim().split('\n').filter(Boolean).map(Number);
		await trip('make sure the lists are saved for reading offline', [go(A), say], (n, w) => [w.rows.length === 4, ''], 0);
		await sleep(500);
		for (const pid of running()) process.kill(pid, 'SIGTERM');
		for (let i = 0; i < 100 && running().length; i++) await sleep(100);
		await trip('offline: lists can be read, completing waits, and other changes say why not', [go(A), sel('ZZW parent'), key('x'), sel('ZZW plain'), key('space'), say, ['drain']], (n, w, all) => [
			/\[x\]/.test(find(n[A], 'ZZW plain')) && all[0].alerts.some((a) => a.includes('Not while Obsidian')) && all[0].waiting.join() === 'ZZW plain' && all[0].rows.includes('ZZW plain (completed)') && /\[ \]/.test(find(n[A], 'ZZW parent')), JSON.stringify(all[0])]);
	}
} finally {
	// Connected again, because --offline restarts the test Obsidian.
	const back = (await connect().catch(() => cdp));
	await Promise.race([((code) => back.evaluate(`await (async () => { ${code} })()`))(`const p = app.plugins.plugins.purist; p.settings.projectTemplateAcceptsAnswers = ${JSON.stringify(accepts)}; Object.assign(p.settings, ${kept}); await p.saveSettings()`).catch(() => {}), sleep(2000)]);
	for (const p of Object.keys(mine)) rmSync(join(vault, p), { force: true });
	if (existsSync(join(vault, pageFolder)) && !readdirSync(join(vault, pageFolder)).length) rmdirSync(join(vault, pageFolder));
	const left = diff(original, notes());
	for (const k of left) if (original[k] !== undefined) writeFileSync(join(vault, k), original[k]); else if (k.includes('ZZW')) rmSync(join(vault, k));
	console.log(`${passed} passed, ${failures.length} failed.${left.length ? ` Put back: ${left.join(', ')}` : ' The vault is as it was.'}`);
	rmSync(temp, { recursive: true, force: true });
}
function lineIs(t, l) { return t.split('\n').includes(l); }
process.exit(failures.length ? 1 : 0);
