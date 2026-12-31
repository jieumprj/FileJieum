'use strict';
const root = document.getElementById('shell');
const post = (kind, data) => window.webkit.messageHandlers.shell.postMessage({kind, data});
const term = new Terminal({
  fontFamily: 'Monaco, Menlo, "Apple SD Gothic Neo", monospace',
  // Monaco 12 has a 15px DOM line box. The reference iTerm profile
  // uses a 17-point cell (34 physical pixels on a Retina display).
  fontSize: 12, fontWeight: 'normal', lineHeight: 17 / 15, letterSpacing: 0, cursorBlink: false, cursorStyle: 'block',
  cursorWidth: 2, scrollback: 10000, macOptionIsMeta: false,
  allowProposedApi: false, allowTransparency: false,
  theme: { background:'#16181c', foreground:'#edf0f5', cursor:'#86baff',
    selectionBackground:'#375a88', selectionInactiveBackground:'#354963',
    black:'#30343a', red:'#ff8789', green:'#87d6a3', yellow:'#efce8d',
    blue:'#82baff', magenta:'#d4a4f3', cyan:'#7bd6e2', white:'#e4e7eb' }
});
term.open(root);
term.textarea.setAttribute('aria-label', '터미널 입력');
term.textarea.setAttribute('autocorrect', 'off');
term.textarea.setAttribute('autocapitalize', 'off');
term.textarea.spellcheck = false;
// Do not let terminal output set the system clipboard.
term.parser.registerOscHandler(52, () => true);
term.onData(data => post('input', data));
term.onBinary(data => post('binary', btoa(data)));
term.onResize(({cols, rows}) => post('size', [cols, rows]));
function fit() {
  const box = root.querySelector('.xterm-screen').getBoundingClientRect();
  if (!box.width || !box.height || !root.clientWidth || !root.clientHeight) return;
  const cols = Math.max(2, Math.floor((root.clientWidth - 15) * term.cols / box.width));
  const rows = Math.max(1, Math.floor(root.clientHeight * term.rows / box.height));
  if (cols !== term.cols || rows !== term.rows) term.resize(cols, rows);
}
new ResizeObserver(fit).observe(root);
function inputFocus() { fit(); term.focus(); }
function renderBytes(data) {
  const bytes = Uint8Array.from(atob(data), c => c.charCodeAt(0));
  term.write(bytes, () => post('written', bytes.length));
}
function copySelection() {
  const selection = term.getSelection();
  if (selection.length) post('copy', selection);
}
let start;
root.addEventListener('mousedown', event => {
  if (event.button === 0) start = [event.clientX, event.clientY];
}, true);
window.addEventListener('mouseup', event => {
  if (event.button !== 0 || !start) return;
  const moved = event.clientX !== start[0] || event.clientY !== start[1];
  start = null;
  if (moved) requestAnimationFrame(copySelection);
}, true);
window.addEventListener('blur', () => { start = null; });
fit();
post('ready', [term.cols, term.rows]);
