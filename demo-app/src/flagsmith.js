// Flagsmith setup shared by the app.
// One stable visitor ID per browser: exposures and conversions are joined
// per identity, so the flag call and the conversion event must use the same ID.

export const FLAG = 'first_screen';        // multivariate flag under test

// Event names must match the metrics in Flagsmith exactly (case-sensitive).
export const EVENTS = {
  saved: 'look_saved',          // PRIMARY: visitor saved at least one look (any source)
  built: 'look_built',          // SECONDARY / guardrail: visitor saved a look they built themselves
  builderOpened: 'builder_opened', // diagnostic: visitor opened the outfit builder
};

const ID_KEY = 'fitcheck_visitor_id';

export function getVisitorId() {
  try {
    let id = localStorage.getItem(ID_KEY);
    if (!id) {
      id = 'v_' + crypto.randomUUID();
      localStorage.setItem(ID_KEY, id);
    }
    return id;
  } catch {
    // Storage blocked (private mode etc.): fall back to a per-session ID.
    return (window.__fitcheckId ||= 'v_' + crypto.randomUUID());
  }
}

const apiUrl = import.meta.env.VITE_FLAGSMITH_API_URL; // e.g. http://localhost:8000/api/v1/ for self-hosted
const eventsUrl = import.meta.env.VITE_FLAGSMITH_EVENTS_URL; // e.g. http://localhost:8000/api/

export const flagsmithOptions = {
  environmentID: import.meta.env.VITE_FLAGSMITH_ENVIRONMENT_KEY,
  identity: getVisitorId(),
  enableEvents: true,
  ...(apiUrl ? { api: apiUrl } : {}),
  ...(eventsUrl ? { eventProcessorConfig: { eventsApiUrl: eventsUrl } } : {}),
  // If Flagsmith can't be reached, everyone gets the control experience.
  defaultFlags: { [FLAG]: { enabled: true, value: 'control' } },
};