'use strict';

const icons = {
  brand: '<path d="M3 9 7 5h10l4 4v7H3z"/><path d="M3 12h18M7 16v3h10v-3m-2-2h3"/>',
  grid: '<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
  bolt: '<path d="m13 2-9 12h7l-1 8 10-12h-7z"/>',
  folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 3h8a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>',
  cloud: '<path d="M6 17a4 4 0 0 1-.7-7.9 6 6 0 0 1 11.6.1A4 4 0 0 1 18 17z"/>',
  cloudOff: '<path d="m3 3 18 18M6 17a4 4 0 0 1-.7-7.9m3.3-3.4a6 6 0 0 1 8.3 3.5A4 4 0 0 1 19 17H6"/>',
  shield: '<path d="m12 22 4-2a7 7 0 0 0 4-6V6l-8-4-8 4v8a7 7 0 0 0 4 6z"/><path d="m9 12 2 2 4-4"/>',
  report: '<path d="M5 3h9l5 5v13H5zM14 3v6h5M8 13h8m-8 4h6"/>',
  pulse: '<path d="M2 12h5l3-7 4 14 3-7h5"/>',
  settings: '<path d="M10 3h4l.6 2.4 2 .9 2.2-1.1 2 3.5-1.7 1.7v2.3l1.7 1.7-2 3.5-2.2-.9-2 .9-.6 2.4h-4l-.6-2.4-2-.9-2.2.9-2-3.5L5 12.7v-2.3L3.2 8.7l2-3.5 2.2 1.1 2-.9z"/><circle cx="12" cy="11.6" r="2.6"/>',
  panel: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
  menu: '<path d="M4 6h16M4 12h16M4 18h16"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1m0-14-1 1M6 18l-1 1"/>',
  moon: '<path d="M20 15a8.6 8.6 0 0 1-11-11 8.6 8.6 0 1 0 11 11z"/>',
  pause: '<path d="M9 5v14m6-14v14"/>',
  play: '<path d="m8 5 12 7-12 7z"/>',
  stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>',
  disk: '<rect x="3" y="6" width="18" height="12" rx="2"/><path d="M3 13h18m-5 2.5h2"/>',
  list: '<path d="M10 6h11M10 12h11m-11 6h11M3 6l1 1 3-3m-4 8 1 1 3-3m-4 8h3"/>',
  arrow: '<path d="M4 12h15m-5-5 5 5-5 5"/>',
  chevron: '<path d="m9 6 6 6-6 6"/>',
  down: '<path d="m6 9 6 6 6-6"/>',
  alert: '<path d="m12 3 10 17H2zM12 9v4m0 3v.2"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  check: '<path d="m5 12 4 4L19 6"/>',
  search: '<circle cx="10.5" cy="10.5" r="5.5"/><path d="m15 15 5 5"/>',
  refresh: '<path d="M20 7v5h-5m5 0a8 8 0 1 0-2 5"/>',
  plus: '<path d="M4 12h16m-8-8v16"/>',
  x: '<path d="m5 5 14 14m0-14L5 19"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-8v.1"/>',
  history: '<path d="M4 10a8 8 0 1 1 2 8m-2-8V5m0 5h5m3-3v5l3 2"/>'
};

function icon(name, size = 18) {
  return `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${icons[name] || ''}</svg>`;
}
