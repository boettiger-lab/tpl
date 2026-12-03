// The one chart type glen-charts does not ship: a table of projects whose
// names open that project's own profile (its details). The link is the
// explorer's own hash, "#site/<tpl_id>" or "#wcb/<ProjectID>", with the
// current settings and the project's state, so the browser's Back button
// returns to the area.
// Loaded by the page and by the precompute CLI, so it must not touch the
// document when it loads.

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const num = (v, d = 0) => (v == null || Number.isNaN(Number(v)) ? '—' : Number(v).toLocaleString('en-US', { maximumFractionDigits: d }));
const usd = v => (v == null || Number.isNaN(Number(v)) ? '—' : '$' + num(v));

function link(row) {
    const q = new URLSearchParams((location.hash.split('?')[1]) || '');
    if (row.state) q.set('state', row.state);
    return `#${row.kind}/${encodeURIComponent(row.id)}?${q.toString()}`;
}

const projectTable = {
    render(el, chart, rows) {
        rows = (rows || []).filter(r => r.id != null);
        if (!rows.length) { el.innerHTML = '<div class="pt-empty">No projects of this set in the area.</div>'; return; }
        const limit = chart.limit || 40;
        const shown = rows.slice(0, limit);
        el.innerHTML = `
          <div class="pt-wrap"><table class="pt">
            <thead><tr><th>Project</th><th>Source</th><th>Year</th><th>County</th><th>Kind</th>
              <th class="n">Acres here</th><th class="n">Funding</th></tr></thead>
            <tbody>${shown.map(r => `
              <tr class="${r.duplicate ? 'dup' : ''}">
                <td><a href="${esc(link(r))}" title="Open this project's details">${esc(r.name)}</a>${r.duplicate ? ' <span class="pt-badge" title="Half or more of it lies in an Almanac site, so it is left out of the totals">duplicate</span>' : ''}</td>
                <td>${esc(r.source)}</td><td>${esc(r.year ?? '')}</td><td>${esc(r.county ?? '')}</td><td>${esc(r.ptype)}</td>
                <td class="n">${num(r.acres_in)}${r.share < 0.995 ? ` <span class="pt-share" title="Share of the project's footprint inside the area">(${Math.round(100 * r.share)}%)</span>` : ''}</td>
                <td class="n">${usd(r.funding)}</td></tr>`).join('')}
            </tbody></table></div>
          ${rows.length > limit ? `<div class="pt-more">${rows.length - limit} more projects not shown; the export lists them all.</div>` : ''}`;
    },
    css: `
      .pt-wrap { overflow-x: auto; max-height: 420px; overflow-y: auto; }
      .pt { width: 100%; border-collapse: collapse; font-size: 12.5px; }
      .pt th { position: sticky; top: 0; background: var(--card-bg, #fff); text-align: left; font-weight: 600;
               border-bottom: 1px solid var(--line-strong, #ccc); padding: 4px 6px; white-space: nowrap; }
      .pt td { border-bottom: 1px solid var(--line, #eee); padding: 4px 6px; vertical-align: top; }
      .pt .n { text-align: right; white-space: nowrap; }
      .pt a { color: var(--primary, #2e7d32); font-weight: 600; text-decoration: none; }
      .pt a:hover { text-decoration: underline; }
      .pt tr.dup td { color: var(--text-3, #888); }
      .pt-badge { font-size: 10.5px; border: 1px solid var(--line-strong, #ccc); border-radius: 8px; padding: 0 5px; }
      .pt-share { color: var(--text-3, #888); font-size: 11px; }
      .pt-more, .pt-empty { color: var(--text-2, #555); font-size: 12px; padding: 6px 0; }`,
};

export default { charts: { 'project-table': projectTable } };
