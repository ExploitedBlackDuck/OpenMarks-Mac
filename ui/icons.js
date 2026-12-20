'use strict';
const $ = (id) => document.getElementById(id);
const paths = {
  download: 'M4 15V20H20V15M12 3V15M7 10L12 15L17 10',
  upload: 'M4 15V20H20V15M12 15V3M7 8L12 3L17 8',
  clock: 'M21 12A9 9 0 1 1 3 12A9 9 0 1 1 21 12M12 7V12L16 14',
  more: 'M5 12h.1M12 12h.1M19 12h.1',
  mark: 'M6 4Q6 3 7 3H17Q18 3 18 4V21L12 17L6 21Z',
  side: 'M3 5H21V19H3ZM9 5V19',
  search: 'M17 10a7 7 0 1 1-14 0a7 7 0 1 1 14 0M15 15L21 21',
  plus: 'M12 4V20M4 12H20',
  x: 'M6 6L18 18M18 6L6 18',
  all: 'M4 4H10V20H4ZM14 4L18 3L22 19L18 20Z',
  star: 'M12 2L15 8.5L22 9.5L17 14.5L18.3 21.5L12 18L5.7 21.5L7 14.5L2 9.5L9 8.5Z',
  unread: 'M3 6H21V19H3ZM3 6L12 13L21 6',
  archive: 'M3 4H21V8H3ZM5 8V20H19V8M10 12H14',
  folder: 'M3 6Q3 5 4 5H10L12 8H20Q21 8 21 9V18Q21 19 20 19H4Q3 19 3 18Z',
  trash: 'M4 6H20M9 6V3H15V6M6 6L7 21H17L18 6M10 10V17M14 10V17',
  rows: 'M4 6H5M9 6H20M4 12H5M9 12H20M4 18H5M9 18H20',
  cards: 'M4 4H10V10H4ZM14 4H20V10H14ZM4 14H10V20H4ZM14 14H20V20H14Z',
  code: 'M8 6L2 12L8 18M16 6L22 12L16 18M14 4L10 20',
  disk: 'M3 14L6 5H18L21 14V19H3ZM3 14H21M16 16.5H17',
  lock: 'M5 10H19V21H5ZM8 10V7A4 4 0 0 1 16 7V10M12 14V17',
  book: 'M12 6Q7 3 2 5V19Q7 17 12 20Q17 17 22 19V5Q17 3 12 6V20',
  data: 'M4 6A8 3 0 1 0 20 6A8 3 0 1 0 4 6V18A8 3 0 0 0 20 18V6M4 12A8 3 0 0 0 20 12',
  pen: 'M4 16L16 4L20 8L8 20L3 21ZM13 7L17 11',
  globe: 'M21 12A9 9 0 1 1 3 12A9 9 0 0 1 21 12M3 12H21M12 3C6 7 6 17 12 21C18 17 18 7 12 3',
  branch:
    'M7 9V15M9 18C17 18 17 15 17 9M10 6A3 3 0 1 0 4 6A3 3 0 1 0 10 6M20 6A3 3 0 1 0 14 6A3 3 0 1 0 20 6M10 18A3 3 0 1 0 4 18A3 3 0 1 0 10 18',
};
const icon = (k) => '<svg aria-hidden="true" viewBox="0 0 24 24"><path d="' + paths[k] + '"/></svg>';
document.querySelectorAll('[data-icon]').forEach((e) => {
  e.innerHTML = icon(e.dataset.icon);
});
const esc = (v) =>
  String(v).replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c],
  );
const palettes = [
  ['#b74813', '#ffeadc'],
  ['#105bc1', '#e0edff'],
  ['#05785e', '#daf5eb'],
  ['#7844b9', '#f0e6fe'],
  ['#be304c', '#ffe4eb'],
  ['#245c76', '#dff3fa'],
];
