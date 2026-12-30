// Timeline pagination: the page size is remembered per-browser in localStorage
// and sent on every timeline refresh so the server returns the right slice.
function ffTimelinePageSize() {
  var n = parseInt(localStorage.getItem('ff_timeline_page_size'), 10);
  return (n === 10 || n === 20 || n === 50) ? n : 20;
}
function ffRefreshTimeline() {
  if (window.ffAdventureId) {
    htmx.ajax('GET',
      '/adventures/' + window.ffAdventureId + '/timeline?limit=' + ffTimelinePageSize(),
      {target: '#timeline-area', swap: 'outerHTML'});
  }
}

// Shows a message at the bottom of the screen. `action` is an optional
// {label, run} button. Text is never interpreted as HTML.
function ffToast(type, message, action) {
  const cls = {success:'is-success', error:'is-danger', info:'is-info', warning:'is-warning'}[type] || 'is-info';
  const node = document.createElement('div');
  node.className = `notification ${cls}`;
  const text = document.createElement('span');
  text.textContent = message;
  node.appendChild(text);
  if (action) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'button';
    btn.textContent = action.label;
    btn.addEventListener('click', () => { node.remove(); action.run(); });
    node.appendChild(btn);
  }
  document.getElementById('flash-area').appendChild(node);
  setTimeout(() => node.remove(), action ? 10000 : 5000);
  return node;
}
document.body.addEventListener('showFlash', (e) => ffToast(e.detail.type, e.detail.message));

// htmx does not swap error responses, so show their message as a toast.
document.body.addEventListener('htmx:responseError', (e) => {
  const doc = new DOMParser().parseFromString(e.detail.xhr.responseText || '', 'text/html');
  const note = doc.querySelector('.notification');
  ffToast('error', note ? note.textContent.trim() : document.getElementById('flash-area').dataset.error);
});

// "Undo" for the latest inventory action. Only the newest offer is valid.
let ffUndoToast = null;
document.body.addEventListener('offer-undo', (e) => {
  if (ffUndoToast) ffUndoToast.remove();
  const {url, text, label} = e.detail;
  ffUndoToast = ffToast('info', text, {label: label, run: () =>
    htmx.ajax('POST', url, {target: '#inventory-panel', swap: 'outerHTML'})});
});
document.body.addEventListener('graph-changed', () => { if (ffUndoToast) ffUndoToast.remove(); });

// Add dialog that stays open: confirm the added item and clear the form.
document.body.addEventListener('item-added', (e) => {
  const note = document.getElementById('item-added');
  if (!note) return;
  note.textContent = e.detail.text;
  note.hidden = false;
  const qty = document.getElementById('tpl-qty');
  if (qty) qty.value = 1;
  const form = document.getElementById('add-item-form');
  if (form && form.contains(e.target)) {
    form.reset();
    form.elements.keep_open.checked = true;
  }
});
document.addEventListener('click', (e) => {
  const btn = e.target.closest('[data-ff-stepper] [data-step]');
  if (!btn) return;
  const input = btn.parentNode.querySelector('input');
  input.value = Math.max(1, (parseInt(input.value, 10) || 0) + Number(btn.dataset.step));
});

// Settings of this device. Without a choice the dice animation follows the
// system preference for reduced motion.
function ffDiceAnimation() {
  const stored = localStorage.getItem('ff_dice_animation');
  return stored === null ? !matchMedia('(prefers-reduced-motion: reduce)').matches : stored === '1';
}
function ffApplySettings() {
  const on = ffDiceAnimation();
  document.documentElement.classList.toggle('ff-no-dice-animation', !on);
  const box = document.querySelector('[data-ff-dice-animation]');
  if (box) box.checked = on;
}
document.addEventListener('change', (e) => {
  if (!e.target.matches('[data-ff-dice-animation]')) return;
  localStorage.setItem('ff_dice_animation', e.target.checked ? '1' : '0');
  ffApplySettings();
});
ffApplySettings();

// Combat counters: hits are counted here and stored as differences when the
// fight is confirmed. The base is fixed (own values) or typed in (enemy).
function ffShowCounter(box) {
  const field = box.dataset.baseField;
  const raw = field ? box.closest('form').elements[field].value : box.dataset.base;
  const base = Math.max(0, parseInt(raw, 10) || 0);
  const delta = box.querySelector('input[type=hidden]');
  delta.value = Math.max(-base, Number(delta.value));
  const value = base + Number(delta.value);
  box.querySelector('[data-ff-value]').textContent = raw === '' ? '\u2014' : value;
  const zero = box.querySelector('[data-ff-zero]');
  if (zero) zero.hidden = base === 0 || value > 0;
}
document.addEventListener('click', (e) => {
  const btn = e.target.closest('[data-ff-count]');
  if (!btn) return;
  const box = btn.closest('[data-ff-counter]');
  const delta = box.querySelector('input[type=hidden]');
  delta.value = Number(delta.value) + Number(btn.dataset.ffCount);
  ffShowCounter(box);
});
document.addEventListener('input', (e) => {
  const box = e.target.closest('[data-ff-counter]');
  if (!box) return;
  // A new start value begins a new count.
  box.querySelector('input[type=hidden]').value = 0;
  ffShowCounter(box);
});

// Inventory: collapsed groups and the search text survive panel refreshes.
let ffInvFilter = '';
function ffClosedGroups() {
  try { return JSON.parse(localStorage.getItem('ff_inv_closed')) || []; } catch (e) { return []; }
}
function ffApplyInventoryView() {
  const search = document.querySelector('[data-ff-inv-search]');
  if (!search) ffInvFilter = '';
  else if (search.value !== ffInvFilter) search.value = ffInvFilter;
  const needle = ffInvFilter.trim().toLowerCase();
  const closed = ffClosedGroups();
  document.querySelectorAll('.ff-inv-group').forEach(group => {
    let hits = 0;
    group.querySelectorAll('.ff-inv-row').forEach(row => {
      row.hidden = needle !== '' && !row.dataset.ffName.toLowerCase().includes(needle);
      if (!row.hidden) hits++;
    });
    group.hidden = hits === 0;
    group.open = needle !== '' || !closed.includes(group.dataset.ffGroup);
  });
}
document.addEventListener('input', (e) => {
  if (e.target.matches && e.target.matches('[data-ff-inv-search]')) {
    ffInvFilter = e.target.value;
    ffApplyInventoryView();
  }
});
document.addEventListener('toggle', (e) => {
  const group = e.target;
  if (!group.matches || !group.matches('.ff-inv-group') || ffInvFilter.trim() !== '' || !group.isConnected) return;
  const closed = ffClosedGroups().filter(k => k !== group.dataset.ffGroup);
  if (!group.open) closed.push(group.dataset.ffGroup);
  localStorage.setItem('ff_inv_closed', JSON.stringify(closed));
}, true);
document.body.addEventListener('htmx:afterSwap', ffApplyInventoryView);
document.addEventListener('DOMContentLoaded', ffApplyInventoryView);

// Listen on `document`, not `document.body`: inline cancel/background handlers
// dispatch on `document`, and htmx HX-Trigger events fired on `body` bubble up.
document.addEventListener('close-modal', () => {
  document.querySelectorAll('.modal.is-active').forEach(m => m.classList.remove('is-active'));
});

document.body.addEventListener('graph-changed', () => {
  if (window.ffRefreshGraph) window.ffRefreshGraph();
});

document.body.addEventListener('step-logged', ffRefreshTimeline);
document.body.addEventListener('timeline-changed', ffRefreshTimeline);

// Accessible tab switcher: wires any `[data-ff-tabs]` group to its `[role=tabpanel]`s
// via aria-controls. Replaces inline onclick show/hide.
document.addEventListener('DOMContentLoaded', () => {
  document.querySelectorAll('[data-ff-tabs]').forEach(group => {
    const tabs = Array.from(group.querySelectorAll('[role="tab"]'));
    const panels = tabs.map(t => document.getElementById(t.getAttribute('aria-controls')));
    function activate(idx) {
      tabs.forEach((t, i) => {
        const on = i === idx;
        t.setAttribute('aria-selected', on ? 'true' : 'false');
        t.tabIndex = on ? 0 : -1;
        if (panels[i]) panels[i].hidden = !on;
      });
    }
    tabs.forEach((t, i) => {
      t.addEventListener('click', () => activate(i));
      t.addEventListener('keydown', e => {
        if (e.key === 'ArrowRight') { activate((i + 1) % tabs.length); tabs[(i + 1) % tabs.length].focus(); }
        if (e.key === 'ArrowLeft')  { activate((i - 1 + tabs.length) % tabs.length); tabs[(i - 1 + tabs.length) % tabs.length].focus(); }
      });
    });
  });
});

// Initialise the timeline page-size selector from localStorage and re-fetch
// when the preference differs from the server default or the user changes it.
document.addEventListener('DOMContentLoaded', () => {
  const sel = document.getElementById('timeline-page-size');
  if (!sel) return;
  const stored = ffTimelinePageSize();
  sel.value = String(stored);
  if (stored !== 20) ffRefreshTimeline();   // honour a non-default size on first paint
  sel.addEventListener('change', () => {
    localStorage.setItem('ff_timeline_page_size', sel.value);
    ffRefreshTimeline();
  });
});

// Re-entry highlight: a section the player has already moved TO this run is
// flagged live as they type the next-step target. The map (section -> seqs)
// is fetched from the server (the timeline is paginated, so the DOM alone is
// not a reliable source) on load and after every logged step.
window.ffVisitedSections = {};
function ffUpdateReentryHint() {
  var input = document.getElementById('step-to');
  var hint = document.getElementById('reentry-hint');
  if (!input || !hint) return;
  var val = input.value.trim();
  var seqs = window.ffVisitedSections[val];
  if (val !== '' && seqs && seqs.length) {
    input.classList.add('is-danger');
    var labels = seqs.map(function (s) { return '#' + s; }).join(', ');
    hint.textContent = (hint.dataset.fmt || 'Already visited (step %s)').split('%s').join(labels);
    hint.hidden = false;
  } else {
    input.classList.remove('is-danger');
    hint.hidden = true;
  }
}
function ffRefreshVisited() {
  if (!window.ffAdventureId) return;
  fetch('/adventures/' + window.ffAdventureId + '/visited-sections.json')
    .then(function (r) { return r.ok ? r.json() : {}; })
    .then(function (d) { window.ffVisitedSections = d || {}; ffUpdateReentryHint(); })
    .catch(function () { /* leave the last good map in place */ });
}
// Delegated input listener survives HTMX swaps of the step form.
document.addEventListener('input', function (e) {
  if (e.target && e.target.id === 'step-to') ffUpdateReentryHint();
});
document.body.addEventListener('graph-changed', ffRefreshVisited);
document.addEventListener('DOMContentLoaded', ffRefreshVisited);
