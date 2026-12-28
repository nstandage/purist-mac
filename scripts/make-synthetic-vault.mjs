// Generates ./.synthetic/vault: invented projects and tasks, about the size of a real vault.
// Nothing is copied from any vault except plugin code (main.js, manifest.json, styles.css).
//   node scripts/make-synthetic-vault.mjs [projects=80] [tasks per project=12] [other notes=1500]
import { copyFileSync, existsSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const plugin = process.env.PURIST_PLUGIN_REPO ?? join(homedir(), 'Developer/Purist---Obsidian-Tasks');
const [projects = 80, perProject = 12, others = 1500] = process.argv.slice(2).map(Number);
const base = join(root, '.synthetic');
const vault = join(base, 'vault');
const profile = join(base, 'profile');

if (existsSync(vault)) {
	if (!existsSync(join(vault, '.purist-synthetic'))) throw new Error(`${vault} was not made by this script`);
	const running = execFileSync('ps', ['-axo', 'command='], { encoding: 'utf8' }).includes(`--user-data-dir=${profile}`);
	if (running) throw new Error('Quit the synthetic Obsidian first');
	rmSync(vault, { recursive: true });
}
const write = (path, text) => {
	mkdirSync(dirname(join(vault, path)), { recursive: true });
	writeFileSync(join(vault, path), text);
};
write('.purist-synthetic', 'Generated. Safe to delete.\n');

// Same numbers every run, so timings can be compared.
let seed = 42;
const rand = (n) => Math.floor(((seed = (seed * 48271) % 2147483647) / 2147483647) * n);
const pick = (list) => list[rand(list.length)];
const day = (offset) => new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
const verbs = ['Draft', 'Review', 'Book', 'Sort', 'Call about', 'Measure', 'Order', 'Test', 'Plan', 'Repair'];
const things = ['sample invoice', 'garden shed', 'demo slides', 'blue lamp', 'test recipe', 'spare keys', 'paper map', 'bike wheel'];
let n = 0;
function task(indent = '') {
	const bits = [`${indent}- [ ] ${pick(verbs)} the ${pick(things)} ${++n}`];
	if (rand(4) === 0) bits.push(`#context/${pick(['errand', 'waiting', 'phone', 'desk'])}`);
	if (rand(8) === 0) bits.push('⏫');
	if (rand(15) === 0) bits.push('🔁 every week');
	if (rand(6) === 0) bits.push(`🛫 ${day(rand(20) - 5)}`);
	if (rand(4) === 0) bits.push(`📅 ${day(rand(60) - 10)}`);
	return bits.join(' ');
}
function tasks(count) {
	const lines = [];
	for (let i = 0; i < count; i++) {
		lines.push(task());
		if (rand(6) === 0) lines.push(task('\t'), '\t- a plain note line');
	}
	return lines.join('\n');
}

const areas = ['Alpha', 'Beta', 'Gamma', 'Delta', 'Epsilon'];
for (const area of areas) write(`8. Hubs/${area}.md`, `# ${area}\n`);
for (let i = 1; i <= projects; i++) {
	const status = i % 8 === 0 ? 'on-hold' : i % 10 === 0 ? 'ongoing' : i % 7 === 0 ? 'someday' : i % 9 === 0 ? 'completed' : 'active';
	const front = [`status: ${status}`, `area: "[[${pick(areas)}]]"`, `sequential: ${rand(2) === 0}`];
	if (i % 6 === 0) front.push(`parent: "[[Project ${String(i - 1).padStart(3, '0')}]]"`);
	if (i % 11 === 0) front.push(`due: ${day(rand(40) - 5)}`);
	const done = Array.from({ length: 10 }, (_, k) => `- [x] Finished step ${i}.${k} ✅ ${day(-rand(200) - 1)}`).join('\n');
	write(`4. Projects/Project ${String(i).padStart(3, '0')}.md`,
		`---\n${front.join('\n')}\n---\n## Actions\n${tasks(perProject)}\n\n${done}\n\n## Ideas & Notes\nInvented text.\n`);
}
write('6. Lists/Inbox.md', `${tasks(20)}\n`);
write('6. Lists/Sample list.md', '## One\n- first\n\n## Two\n- second\n');
for (let i = 0; i < others; i++) write(`5. Reference/Note ${i}.md`, `# Note ${i}\n\n${'Invented filler sentence. '.repeat(40)}\n\n[[Note ${rand(others)}]]\n`);

const json = (path, value) => write(path, JSON.stringify(value, null, 2));
for (const id of ['obsidian-tasks-plugin', 'purist']) {
	const from = id === 'purist' ? plugin : join(plugin, 'test-vault/.obsidian/plugins', id);
	mkdirSync(join(vault, '.obsidian/plugins', id), { recursive: true });
	for (const file of ['main.js', 'manifest.json', 'styles.css']) {
		if (existsSync(join(from, file))) copyFileSync(join(from, file), join(vault, '.obsidian/plugins', id, file));
	}
}
json('.obsidian/community-plugins.json', ['obsidian-tasks-plugin', 'purist']);
json('.obsidian/core-plugins.json', { 'file-explorer': true, sync: false, publish: false });
json('.obsidian/app.json', {});
json('.obsidian/plugins/purist/data.json', {
	schemaVersion: 1,
	perspectives: [{ id: 'now', name: 'Now', icon: 'star', query: 'not done\nsort by due', groupBy: 'none', onlyAvailable: true }],
});
mkdirSync(profile, { recursive: true });
writeFileSync(join(profile, 'obsidian.json'), JSON.stringify({ vaults: { purist0synth0vault: { path: vault, ts: 0, open: true } }, updateDisabled: true, cli: true }));
console.log(`${vault}: ${projects} projects, ${n} open tasks, ${others} other notes`);
