# Wiring the SDK for an experiment

Read only your SDK's section. Every SDK needs the same four things: **events enabled**, a **stable identity**, the flag read through the **experiment call** (records the exposure), and **`trackEvent` with the exact metric name**.

Minimum versions that can send events: JS/React `@flagsmith/flagsmith` 12.4.0, Node `@flagsmith/nodejs` 9.1.0 (not the old `flagsmith-nodejs`), Python `flagsmith` 6.3.0.
Self-hosted: point the flags API at `<host>/api/v1/` and the events URL at `<host>/api/`.

## Browser JS (`@flagsmith/flagsmith`)

```js
import flagsmith from '@flagsmith/flagsmith';

await flagsmith.init({
  environmentID: '<client-side env key>',
  identity: visitorId,                 // stable per user: same ID for flags and events
  enableEvents: true,
  // self-hosted only:
  // api: 'https://flags.example.com/api/v1/',
  // eventProcessorConfig: { eventsApiUrl: 'https://flags.example.com/api/' },
  defaultFlags: { my_flag: { enabled: true, value: 'control' } }, // fallback = control
});

const flag = flagsmith.getExperimentFlag('my_flag');  // records the exposure
render(flag?.value === 'variant_a' ? <A/> : <Control/>);

flagsmith.trackEvent('signup_clicked');                // exact metric event
window.addEventListener('pagehide', () => flagsmith.flushEvents());
```

An anonymous visitor ID can be a random UUID kept in `localStorage` (wrap it in try/catch). Generating a new ID on each load re-buckets the visitor.

## React (`@flagsmith/flagsmith/react`)

```jsx
<FlagsmithProvider flagsmith={flagsmith} options={{ environmentID, identity: visitorId, enableEvents: true }}>
  <App />
</FlagsmithProvider>

function Hero() {
  const flag = useExperiment('my_flag');                // resolves + records exposure once
  const flagsmith = useFlagsmith();
  return <button onClick={() => flagsmith.trackEvent('signup_clicked')}>
    {flag?.value === 'variant_a' ? 'Start free' : 'Sign up'}
  </button>;
}
```
Wait for flags before rendering a version (`useFlagsmithLoading()`), so visitors don't see one screen flip into the other.

## Node.js server (`@flagsmith/nodejs` ≥ 9.1.0)

```js
import Flagsmith from '@flagsmith/nodejs';
const flagsmith = new Flagsmith({ environmentKey: '<server-side key>', enableEvents: true });

const flag = await flagsmith.getExperimentFlag('my_flag', userId);   // records exposure
// ... later, where success happens:
flagsmith.trackEvent('checkout_completed', { identifier: userId });  // identifier is required server-side
// on shutdown:
await flagsmith.close();
```

## Python (`flagsmith` ≥ 6.3.0)

```python
from flagsmith import Flagsmith
flagsmith = Flagsmith(environment_key="<server-side key>", enable_events=True)

flag = flagsmith.get_experiment_flag("my_flag", identifier=user_id)   # records exposure
variant = str(flag.value)
flagsmith.track_event("checkout_completed", identifier=user_id)       # same identifier
flagsmith.close()   # flushes buffered events; in short scripts call flagsmith.flush_events()
```

## Other SDKs

Go, Java and Flutter have the same three calls (`GetExperimentFlag`/`getExperimentFlag`, `TrackEvent`/`trackEvent`, an events-enabled option). Check that SDK's README for exact names before writing code, and don't guess.