import { useEffect, useState } from 'react';
import { useExperiment, useFlagsmith, useFlagsmithLoading } from '@flagsmith/flagsmith/react';
import { FLAG, EVENTS } from './flagsmith.js';
import { WARDROBE, SAMPLE_LOOKS } from './looks.js';

const showDebug = new URLSearchParams(location.search).has('debug');

export default function App() {
  const flagsmith = useFlagsmith();
  const loading = useFlagsmithLoading();
  // Resolves the variant AND records one $flag_exposure if this visitor is enrolled.
  const flag = useExperiment(FLAG);
  const variant = String(flag?.value ?? 'control');

  const [saved, setSaved] = useState([]);
  const [building, setBuilding] = useState(false);

  function track(event, metadata = {}) {
    flagsmith.trackEvent(event, { metadata: { variant, ...metadata } });
    flagsmith.flushEvents?.();
  }

  function saveLook(look, source) {
    setSaved((s) => (s.some((l) => l.id === look.id) ? s : [...s, look]));
    track(EVENTS.saved, { source });                    // primary metric
    if (source === 'builder') track(EVENTS.built);      // secondary / guardrail metric
  }

  function openBuilder(from) {
    setBuilding(true);
    track(EVENTS.builderOpened, { from });
  }

  // Wait briefly for real flags so visitors don't see one screen flip to the other.
  // On error or after 3s, show whatever we have (defaultFlags = control).
  const [timedOut, setTimedOut] = useState(false);
  useEffect(() => { const t = setTimeout(() => setTimedOut(true), 3000); return () => clearTimeout(t); }, []);
  const ready = timedOut || Boolean(loading?.error) || (loading && !loading.isLoading && !loading.isFetching);

  return (
    <div className="page">
      <header className="top">
        <div className="logo">Fit<span>Check</span></div>
        <div className="count">{saved.length} saved {saved.length === 1 ? 'look' : 'looks'}</div>
      </header>

      <main>
        <h1>Your lookbook</h1>
        <p className="sub">Save the outfits you love. Plan tomorrow in ten seconds.</p>

        {!ready ? (
          <div className="skeleton" aria-label="Loading" />
        ) : building ? (
          <Builder
            onCancel={() => setBuilding(false)}
            onSave={(look) => { saveLook(look, 'builder'); setBuilding(false); }}
          />
        ) : variant === 'sample_looks' ? (
          <SampleLooks saved={saved} onSave={(l) => saveLook(l, 'sample')} onBuild={() => openBuilder('sample_screen')} />
        ) : (
          <EmptyState saved={saved} onBuild={() => openBuilder('empty_screen')} />
        )}

        {saved.length > 0 && !building && (
          <section className="saved">
            <h2>Saved</h2>
            <ul>{saved.map((l) => <li key={l.id}>{l.name}</li>)}</ul>
          </section>
        )}
      </main>

      {showDebug && (
        <div className="debug">
          variant: <b>{variant}</b> · in experiment: <b>{String(flag?.experiment?.inExperiment ?? false)}</b>
        </div>
      )}
    </div>
  );
}

/* Control: an empty first screen. */
function EmptyState({ saved, onBuild }) {
  if (saved.length) return <button className="btn ghost" onClick={onBuild}>+ Build another look</button>;
  return (
    <div className="empty">
      <div className="hanger" aria-hidden>⌒</div>
      <h3>Your lookbook is empty</h3>
      <p>Pick a top, bottom and shoes to save your first look.</p>
      <button className="btn" onClick={onBuild}>Build your first look</button>
    </div>
  );
}

/* Variant: the same screen, pre-filled with sample looks. */
function SampleLooks({ saved, onSave, onBuild }) {
  return (
    <>
      <div className="grid">
        {SAMPLE_LOOKS.map((look) => {
          const isSaved = saved.some((l) => l.id === look.id);
          return (
            <article className="card" key={look.id}>
              <div className="swatch">
                {look.palette.map((c) => <span key={c} style={{ background: c }} />)}
              </div>
              <h3>{look.name}</h3>
              <p className="vibe">{look.vibe}</p>
              <ul className="items">
                <li>{look.items.top}</li><li>{look.items.bottom}</li><li>{look.items.shoes}</li>
              </ul>
              <button className="btn" disabled={isSaved} onClick={() => onSave(look)}>
                {isSaved ? 'Saved ✓' : 'Save look'}
              </button>
            </article>
          );
        })}
      </div>
      <button className="btn ghost" onClick={onBuild}>+ Or build your own</button>
    </>
  );
}

function Builder({ onSave, onCancel }) {
  const [pick, setPick] = useState({ top: null, bottom: null, shoes: null });
  const complete = pick.top && pick.bottom && pick.shoes;
  return (
    <div className="builder">
      {Object.entries(WARDROBE).map(([slot, options]) => (
        <div className="slot" key={slot}>
          <h4>{slot}</h4>
          <div className="chips">
            {options.map((o) => (
              <button
                key={o}
                className={'chip' + (pick[slot] === o ? ' on' : '')}
                onClick={() => setPick((p) => ({ ...p, [slot]: o }))}
              >{o}</button>
            ))}
          </div>
        </div>
      ))}
      <div className="row">
        <button className="btn ghost" onClick={onCancel}>Cancel</button>
        <button
          className="btn"
          disabled={!complete}
          onClick={() => onSave({ id: 'own_' + Date.now(), name: `${pick.top} + ${pick.bottom}`, items: pick })}
        >Save look</button>
      </div>
    </div>
  );
}