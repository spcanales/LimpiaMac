import { execFileSync } from 'node:child_process';
import { writeFileSync, appendFileSync } from 'node:fs';
import { arch, cpus, totalmem } from 'node:os';
import assert from 'node:assert/strict';

const rounds = Number(process.env.ROUNDS ?? 4);
assert(Number.isInteger(rounds) && rounds >= 2 && rounds <= 12);
const now = String(Math.floor(Date.now() / 1000));
const samples = [];
const output = '.build/bench/full';
const system = { macOS: execFileSync('sw_vers', ['-productVersion'], {encoding:'utf8'}).trim(),
    arch: arch(), cpu: cpus()[0]?.model, memoryGiB: totalmem()/2**30 };
const schedules = {
    disk: [['optimized',4], ['rust',4]],
    analysis: [['optimized',1], ['optimized',2], ['rust',2], ['rust',1]],
};
const median = rows => {
    const sorted = rows.slice().sort((a,b) => a-b);
    return (sorted[Math.floor((sorted.length-1)/2)] + sorted[Math.floor(sorted.length/2)])/2;
};
const n = v => Math.round(v * 1000)/1000;
const unique = (rows, key) => new Set(rows.map(s => s[key])).size;
const results = {};
writeFileSync(output + '.jsonl', '');
for (const [scenario, variants] of Object.entries(schedules)) {
    const rows = [];
    // Rotate starting engines. The two disk variants also alternate first/last.
    for (let i = 0; i < rounds; i++) {
        for (let j = 0; j < variants.length; j++) {
            const [engine, workers] = variants[(j + i) % variants.length];
            const text = execFileSync('.build/bench/' + engine, [scenario, String(workers), now],
                { encoding:'utf8', timeout: 300000 });
            const sample = { ...JSON.parse(text), round: i+1, position: j+1 };
            assert.equal(sample.scenario, scenario);
            assert.equal(sample.engine, engine);
            assert.equal(sample.workers, workers);
            assert(sample.files > 0 && sample.ms > 0);
            rows.push(sample);
            samples.push(sample);
            appendFileSync(output + '.jsonl', JSON.stringify(sample) + '\n');
            console.log(scenario, i+1, engine, workers, n(sample.ms/1000), 's', sample.files, 'archivos', sample.issues, 'incidencias');
        }
    }
    const stats = {};
    for (const [engine, workers] of variants) {
        const series = rows.filter(r => r.engine === engine && r.workers === workers);
        const ms = series.map(r => r.ms);
        stats[engine + workers] = { median: n(median(ms)), min: n(Math.min(...ms)), max: n(Math.max(...ms)),
            rssMiB: n(median(series.map(r => r.rss))/1048576) };
    }
    const counts = rows.map(s => s.files);
    const sameScope = unique(rows,'scope') === 1;
    const coverageDrift = 1 - Math.min(...counts) / Math.max(...counts);
    const sameManifests = unique(rows,'fingerprint') === 1 && unique(rows,'reviewFingerprint') === 1;
    const sameIssues = unique(rows,'issueFingerprint') === 1;
    results[scenario] = { stats, sameScope, sameManifests, sameIssues, coverageDrift };
    console.log(JSON.stringify(results[scenario]));
    // A live disk can change. Report drift instead of claiming exact parity.
    if (!sameScope || coverageDrift > 0.01 || (scenario === 'analysis' && !sameManifests)) process.exitCode = 1;
}
writeFileSync(output + '.json', JSON.stringify({ system, rounds, results, samples }, null, 2) + '\n');
