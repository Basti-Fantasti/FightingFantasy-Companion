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
      '#timeline-area');
  }
}

document.body.addEventListener('showFlash', (e) => {
  const {type, message} = e.detail;
  const cls = {success:'is-success', error:'is-danger', info:'is-info', warning:'is-warning'}[type] || 'is-info';
  const node = document.createElement('div');
  node.className = `notification ${cls}`;
  node.innerHTML = `<button class="delete" onclick="this.parentNode.remove()"></button>${message}`;
  document.getElementById('flash-area').appendChild(node);
  setTimeout(() => node.remove(), 5000);
});

// Listen on `document`, not `document.body`: inline cancel/background handlers
// dispatch on `document`, and htmx HX-Trigger events fired on `body` bubble up.
document.addEventListener('close-modal', () => {
  document.querySelectorAll('.modal.is-active').forEach(m => m.classList.remove('is-active'));
});

document.body.addEventListener('graph-changed', () => {
  if (window.ffRefreshGraph) window.ffRefreshGraph();
});

document.body.addEventListener('step-logged', () => {
  ffRefreshTimeline();
});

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
