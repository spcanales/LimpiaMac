import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync, utimesSync, linkSync, symlinkSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { arch, cpus, totalmem } from 'node:os';
import assert from 'node:assert/strict';

const variants = ['swift', 'optimized', 'rust'];
const scenarios = ['cache', 'review', 'duplicates', 'clean'];
if (process.argv.includes('--local')) scenarios.push('local');
const rounds = Number(process.env.ROUNDS ?? 12);
assert(Number.isInteger(rounds) && rounds > 0 && rounds <= 120);
const now = Math.floor(Date.now() / 1000);
const old = now - 60 * 86400;
const root = mkdtempSync('/private/tmp/LimpiaMacBench-');
const data = Buffer.alloc(4096, 31);

function put(relative, contents = data, stale = true) {
    const path = join(root, relative);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, contents, { flag: 'wx' });
    if (stale) utimesSync(path, old, old);
    return path;
}

function generate() {
    const paths = [
        'Caches/MediaApp/Cache', 'Caches/Google/Chrome/Profile 2/Cache/Cache_Data',
        'Containers/com.example.reader/Data/Library/Caches/Web', 'Logs/Diagnostics',
        'Application Support/Codex/Code Cache/js', 'Caches/Firefox/Profiles/p.default/cache2',
        'Application Support/Otra/Cache/Cache_Data', 'Caches/Homebrew/downloads',
        'Group Containers/team.reader/Library/Caches/WebKit/NetworkCache',
        'Caches/com.apple.Safari/fsCachedData',
    ];
    for (const [idx, path] of paths.entries()) {
        for (let i = 0; i < 2000; i++) {
            const ext = idx === 3 && i % 2 ? 'LOG' : 'data';
            put(`Account/Library/${path}/shard-${i % 40}/${i}.${ext}`, data, i % 4 !== 0);
        }
    }
    for (const excluded of ['Cookies', 'Local Storage', 'Sessions', 'Backups', 'OAuth/Keychains']) {
        put('Account/Library/Caches/Test/' + excluded + '/preserve');
    }
    const target = put('Account/Library/Caches/Con acentos/éxito.cache');
    linkSync(target, target + '.hardlink');
    symlinkSync(target, target + '.link');
    put('Account/Library/Caches/Con acentos/niño.cache');
    for (let i = 0; i < 24000; i++) {
        put(`Account/Documents/folder-${i % 400}/${i}.txt`, data, false);
    }
    for (const folder of ['node_modules', 'Application.app', '.private', 'Fotos.photoslibrary']) {
        put('Account/' + folder + '/excluded.iso', Buffer.alloc(1048576, 15));
    }
    for (let i = 0; i < 48; i++) {
        const path = ['Account/Downloads', 'Shared', 'Account/Documents'][i % 3];
        put(`${path}/file${i}.${['dmg','zip','part','pdf'][i % 4]}`, Buffer.alloc(1048576, i + 1));
    }
    for (let i = 0; i < 128; i++) {
        const content = Buffer.alloc(1048576, i < 64 ? Math.floor(i / 2) : i);
        put(`Duplicates/Set ${i % 5}/clip-${i}.mp4`, content);
    }
    for (let i = 0; i < 128; i++) put('Duplicates/file-' + i + '.zip', Buffer.alloc(4096 + i, 33));
    put('Duplicates/.hidden.mov');
    put('Duplicates/test.jpg', Buffer.alloc(1025, 32));
}

function run(engine, scenario) {
    const json = execFileSync('.build/bench/' + engine, [scenario, root, String(now)], { encoding: 'utf8' });
    const result = JSON.parse(json);
    assert.equal(result.engine, engine);
    assert.equal(result.scenario, scenario);
    return result;
}

const orders = [[0,1,2], [2,1,0], [1,2,0], [0,2,1], [2,0,1], [1,0,2]];
const sorted = numbers => numbers.slice().sort((a, b) => a - b);
function median(numbers) {
    const values = sorted(numbers);
    return (values[Math.floor((values.length - 1) / 2)] + values[Math.floor(values.length / 2)]) / 2;
}
const round = value => Math.round(value * 100) / 100;
const results = {};
const samples = [];
function comparison(row) {
    const { ms, rss, engine, ...rest } = row;
    return JSON.stringify(rest, Object.keys(rest).sort());
}
const version = (tool, args) => execFileSync(tool, args, { encoding: 'utf8' }).split('\n')[0];

try {
    generate();
    for (const scenario of scenarios) {
        const reference = run('swift', scenario);
        assert(reference.inspected > 0);
        if (scenario === 'duplicates') {
            assert.equal(reference.groups, 32);
            assert.equal(reference.count, 128);
        }
        if (scenario !== 'local') assert.equal(reference.issues, 0);
        const equal = value => comparison(reference) === comparison(value);
        let valid = variants.slice(1).map(engine => run(engine, scenario)).every(equal);
        for (let i = 0; i < rounds; i++) {
            for (const index of orders[i % orders.length]) {
                const value = run(variants[index], scenario);
                valid &&= equal(value);
                samples.push({ ...value, round: i + 1 });
            }
        }
        const { count, inspected, groups, bytes, issues } = reference;
        const stats = {};
        for (const engine of variants) {
            const rows = samples.filter(s => s.scenario === scenario && s.engine === engine);
            const times = sorted(rows.map(s => s.ms));
            stats[engine] = {
                ms: round(median(times)), min: round(times[0]), max: round(times.at(-1)),
                rssMiB: round(median(rows.map(s => s.rss)) / 1048576),
            };
        }
        results[scenario] = { valid, count, inspected, groups, bytes, issues, stats };
        console.log(scenario, JSON.stringify(results[scenario]));
        if (!valid) process.exitCode = 1;
    }
    const system = { macOS: version('sw_vers', ['-productVersion']), arch: arch(), cpu: cpus()[0]?.model,
        memoryGiB: totalmem() / 2**30, swift: version('swiftc', ['-version']), rust: version('rustc', ['-V']) };
    writeFileSync('.build/bench/results.json', JSON.stringify({ system, rounds, results, samples }, null, 2) + '\n');
} finally {
    rmSync(root, { recursive: true, force: true });
}
