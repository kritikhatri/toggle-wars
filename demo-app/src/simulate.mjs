// Simulated traffic for FitCheck. Use it on a SEPARATE Flagsmith environment
// (e.g. "Staging") so your real experiment only contains real visitors.
//
// Usage:  npm run simulate -- --users 300
// Env:    SIM_FLAGSMITH_ENVIRONMENT_KEY  client-side key of the STAGING environment (required)
//         PROD_FLAGSMITH_ENVIRONMENT_KEY (optional) your production key; the script refuses to run against it
//         VITE_FLAGSMITH_API_URL, VITE_FLAGSMITH_EVENTS_URL (self-hosted only)
//
// Each fake visitor gets its own identity (prefix "sim_"), fetches the experiment
// flag (recording the exposure), then behaves according to the made-up rates
// below. These rates are invented, so simulated results only prove the pipeline
// works. They are not a finding about real people.

import { createFlagsmithInstance } from '@flagsmith/flagsmith/isomorphic';

const FLAG = 'first_screen';
const EVENTS = { saved: 'look_saved', built: 'look_built', builderOpened: 'builder_opened' };

// Invented behaviour per variant.
const BEHAVIOUR = {
  control:      { saveSample: 0.0,  openBuilder: 0.45, finishBuild: 0.5 },
  sample_looks: { saveSample: 0.30, openBuilder: 0.25, finishBuild: 0.5 },
};

const args = Object.fromEntries(
  process.argv.slice(2).join(' ').split('--').filter(Boolean).map((a) => a.trim().split(/\s+/))
);
const USERS = Number(args.users ?? 300);
const CONCURRENCY = Number(args.concurrency ?? 10);

const environmentID = process.env.SIM_FLAGSMITH_ENVIRONMENT_KEY;
const prodKey = process.env.PROD_FLAGSMITH_ENVIRONMENT_KEY;
if (!environmentID) {
  console.error('Set SIM_FLAGSMITH_ENVIRONMENT_KEY to the client-side key of a separate staging environment.');
  process.exit(1);
}
if (prodKey && environmentID === prodKey && !('allow-prod' in args)) {
  console.error('SIM_FLAGSMITH_ENVIRONMENT_KEY is your production key. Simulated visitors would mix with real ones.');
  console.error('Use a staging environment, or pass --allow-prod if you really mean it.');
  process.exit(1);
}
const api = process.env.VITE_FLAGSMITH_API_URL;
const eventsApiUrl = process.env.VITE_FLAGSMITH_EVENTS_URL;

const runId = Date.now().toString(36);
const stats = {};

async function visit(i) {
  const fs = createFlagsmithInstance();
  await fs.init({
    environmentID,
    identity: `sim_${runId}_${i}`,
    enableEvents: true,
    ...(api ? { api } : {}),
    ...(eventsApiUrl ? { eventProcessorConfig: { eventsApiUrl } } : {}),
  });
  const flag = fs.getExperimentFlag(FLAG); // records $flag_exposure if enrolled
  const variant = String(flag?.value ?? 'control');
  const b = BEHAVIOUR[variant] ?? BEHAVIOUR.control;
  const s = (stats[variant] ||= { visitors: 0, enrolled: 0, saved: 0, built: 0 });
  s.visitors++;
  if (flag?.experiment?.inExperiment) s.enrolled++;

  const meta = { metadata: { source: 'simulator', variant } };
  let saved = false;
  if (Math.random() < b.saveSample) saved = true;
  if (Math.random() < b.openBuilder) {
    fs.trackEvent(EVENTS.builderOpened, meta);
    if (Math.random() < b.finishBuild) {
      fs.trackEvent(EVENTS.built, meta);
      s.built++;
      saved = true;
    }
  }
  if (saved) { fs.trackEvent(EVENTS.saved, meta); s.saved++; }

  await fs.close(5000); // flush this visitor's events
}

let next = 0;
async function worker() {
  while (next < USERS) {
    const i = next++;
    try { await visit(i); } catch (e) { console.error(`visitor ${i}:`, e.message); }
    if ((i + 1) % 50 === 0) console.log(`${i + 1}/${USERS} visitors…`);
  }
}
await Promise.all(Array.from({ length: CONCURRENCY }, worker));

console.log('\nSimulated run', runId, '(staging environment)');
console.table(stats);
if (!Object.values(stats).some((s) => s.enrolled > 0)) {
  console.warn('\nNo visitor was enrolled. Is the staging experiment started? Does the variation have a key?');
}
console.log('Refresh results in Flagsmith (at most once every 5 minutes).');