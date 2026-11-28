import React from 'react';
import { createRoot } from 'react-dom/client';
import flagsmith from '@flagsmith/flagsmith';
import { FlagsmithProvider } from '@flagsmith/flagsmith/react';
import { flagsmithOptions } from './flagsmith.js';
import App from './App.jsx';
import './styles.css';

// Send any buffered events if the visitor closes the tab.
window.addEventListener('pagehide', () => {
  flagsmith.flushEvents?.();
});

createRoot(document.getElementById('root')).render(
  <FlagsmithProvider flagsmith={flagsmith} options={flagsmithOptions}>
    <App />
  </FlagsmithProvider>
);