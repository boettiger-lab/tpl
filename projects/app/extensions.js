// What glen-charts does not ship, for the TPL Projects Explorer:
//
//   - a "project-table" chart: the projects in the area, whose names open the
//     Project tab;
//   - a "Project" tab (an extension view) with one project's records, its
//     funding, why it counts as a TPL project, and its land at a glance, while
//     the area's report stays chosen on the Profile tab;
//   - the ALM_PICK and WCB_PICK tokens: the chosen project set within the
//     chosen years, which every theme query reads (one project's own area
//     ignores the years);
//   - attach(explorer), called by the page once the explorer has started: a
//     click on a project footprint opens the Project tab instead of choosing
//     the area under it, and the chosen project is outlined on the map.
//
// The precompute CLI imports this module under Node, so nothing here may touch
// the document or the map when it loads.

import { jurisdictionAoi, paramTokens } from 'https://cdn.jsdelivr.net/gh/SchmidtDSE/glen-charts@v0.23.1/core/engine.js';
import { fmt, escapeHtml as esc } from 'https://cdn.jsdelivr.net/gh/SchmidtDSE/glen-charts@v0.23.1/core/format.js';

const SITES = "read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet')";
const FUNDING = "read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet')";
const WCB = "read_parquet('s3://public-tpl/wcb-approved-projects.parquet')";

// The TPL rule of app.json (ALM_SET / WCB_SET), here only to show which fields matched.
const CLEAN = /(former\s+)?TPL\s+(unique\s+)?ids?\b|dissolved\s+by\s+TPL|TPL\s+dissolved|TPL\s+website/gi;
const namesTpl = v => {
    if (v == null) return false;
    const s = String(v).replace(CLEAN, '');
    return /trust\s+for\s+(the\s+)?public\s+lands?/i.test(s) || /\bT\.?\s?P\.?\s?L\b/.test(s);
};
const mark = v => esc(v).replace(/(trust\s+for\s+(the\s+)?public\s+lands?|\bT\.?\s?P\.?\s?L\b)/gi, '<mark>$1</mark>');

const CODES = {
    purchase_type: { FSP: 'Fee simple purchase', ESM: 'Conservation easement', FNE: 'Fee, no easement', OTH: 'Other', UNK: 'Unknown' },
    owner_type: { FED: 'Federal', STAT: 'State', LOC: 'Local', DIST: 'Special district', NGO: 'Nonprofit', PVT: 'Private', TRIB: 'Tribal', JNT: 'Joint', UNK: 'Unknown' },
    access_type: { OA: 'Open access', RA: 'Restricted access', XA: 'Closed', UK: 'Unknown' },
    purpose_type: { ENV: 'Environment and biodiversity', FARM: 'Farmland', FOR: 'Forest', REC: 'Recreation', RAN: 'Ranchland',
                    HIST: 'Historic', SCE: 'Scenic', OTH: 'Other', UNK: 'Unknown' },
    duration_type: { PERM: 'Permanent', TEMP: 'Temporary', UNK: 'Unknown' },
    sponsor_type: { FED: 'Federal', STAT: 'State', LOC: 'Local', PRIV: 'Private', TRB: 'Tribal', NGO: 'Nonprofit', LTNP: 'Land trust', UNK: 'Unknown' },
};
const code = (field, v) => (v == null || v === '' ? null : CODES[field]?.[v] ? `${CODES[field][v]} (${v})` : v);

// Panels of the report that the Project tab shows for one project's land.
const GLANCE = [
    ['climate', 'hazards', 'land_acres', 'Mapped footprint', 'acres'],
    ['climate', 'heat', 'bio5_increase_c', 'Hottest-month warming by 2041–70', 'degC'],
    ['climate', 'hazards', 'fld100_share', 'In the 100-year floodplain', 'pct'],
    ['climate', 'hazards', 'burned_share', 'Burned by large wildfires 2015–24', 'pct'],
    ['climate', 'hazards', 'whp_high_share', 'High or very high wildfire hazard', 'pct'],
    ['biodiversity', 'mobi', 'mean_richness', 'Imperiled species richness', 'num1'],
    ['biodiversity', 'critical_habitat', 'n_ch_species', 'Species with critical habitat', 'int'],
    ['carbon', 'carbon', 'irrecoverable_t', 'Irrecoverable carbon (t C)', 'compact'],
    ['landcover', 'landcover', 'share_2025', 'Forest in 2025', 'pct', { cover: 'Forest' }],
    ['parks', 'parks', 'n_parks', 'ParkServe parks on it', 'int'],
    ['parks', 'walk', 'walk_pop', 'Residents within a 10-minute walk of them', 'compact'],
    ['equity', 'svi', 'svi_pctl', 'Social vulnerability percentile', 'num1'],
];

let current = null;     // { kind: 'site' | 'wcb', id, name }
// read before the explorer starts, since it rewrites the link without this param
const ASKED = typeof location === 'undefined' ? null : new URLSearchParams(location.hash.split('?')[1] || '').get('project');
let explorer = null;

/** The project to show: the one last opened, else the area itself when it is one project. */
function shown(ex) {
    if (current) return current;
    const a = ex?.state?.aoi;
    return a && (a.kind === 'site' || a.kind === 'wcb') && a.id != null ? { kind: a.kind, id: String(a.id), name: a.label } : null;
}

function cleanId(kind, id) {
    const s = String(id ?? '').replace(/\.0+$/, '');
    return kind === 'site' ? (/^\d+$/.test(s) ? s : null) : (/^\w+$/.test(s) ? s : null);
}

export function openProject(kind, id, name = '', { zoom = false } = {}) {
    id = cleanId(kind, id);
    if (!id) return;
    current = { kind, id, name, zoom };
    highlight();
    explorer?.setView('project').then(() => linkProject(kind, id));
}

/** Keep the open project in the link (?project=site:123), without a hashchange. */
function linkProject(kind, id) {
    if (typeof location === 'undefined') return;
    const [path, query] = location.hash.slice(1).split('?');
    const qs = new URLSearchParams(query || '');
    qs.set('view', 'project');
    qs.set('project', `${kind}:${id}`);
    history.replaceState(null, '', `#${path}?${qs}`);
}

function highlight() {
    const m = explorer?.mapView?.map;
    if (!m?.getLayer('sel-almanac')) return;
    const none = ['==', ['literal', 1], 0];
    m.setFilter('sel-almanac', current?.kind === 'site' ? ['==', ['to-string', ['get', 'tpl_id']], current.id] : none);
    m.setFilter('sel-wcb', current?.kind === 'wcb' ? ['==', ['to-string', ['get', 'ProjectID']], current.id] : none);
}

function table(rows) {
    return `<table class="pd-kv">${rows.filter(([, v]) => v != null && String(v).trim() !== '').map(([k, v, html]) =>
        `<tr><th>${esc(k)}</th><td>${html ? v : esc(v)}</td></tr>`).join('')}</table>`;
}

async function renderProject(el, { engine, app, explorer: ex }) {
    const p = shown(ex);
    if (!p) {
        el.innerHTML = `<div class="pd"><h2>Project details</h2><p>Click a project footprint on the map, or a project's name in the
            <b>Projects in this area</b> table on the Profile tab, to see its records, its funding and its land here.</p></div>`;
        return;
    }
    const q = sql => engine.client.query(sql);
    el.innerHTML = `<div class="pd"><div class="pd-head"><div class="pd-kind">${p.kind === 'site' ? 'Conservation Almanac site' : 'WCB project'}</div>
        <h2>${esc(p.name || '…')}</h2>
        <div class="pd-actions">
          <button type="button" data-act="back">‹ Area report</button>
          <button type="button" data-act="zoom">Zoom to project</button>
          <button type="button" data-act="report">Full report on this project</button>
        </div></div>
        <div class="pd-body"><div class="skeleton" style="height:140px"></div></div></div>`;
    const body = el.querySelector('.pd-body');
    let bbox = null;
    el.querySelector('[data-act=back]').onclick = () => ex.setView('profile');
    el.querySelector('[data-act=zoom]').onclick = () => bbox && ex.mapView.map.fitBounds([[bbox.xmin, bbox.ymin], [bbox.xmax, bbox.ymax]], { padding: 60, maxZoom: 15 });
    el.querySelector('[data-act=report]').onclick = async () => {
        const qs = new URLSearchParams((location.hash.split('?')[1]) || '');
        qs.delete('view');
        current = null;
        await ex.setView('profile');
        location.hash = `#${p.kind}/${encodeURIComponent(p.id)}?${qs}`;
    };

    try {
        let html = '';
        if (p.kind === 'site') {
            const [rec] = await q(`SELECT tpl_id, site, state, state_id, county, municipality, year, acres, owner, owner_type, manager, manager_type,
                purchase_type, easement, easement_type, access_type, purpose_type, duration_type, comments,
                ST_XMin(geom) AS xmin, ST_YMin(geom) AS ymin, ST_XMax(geom) AS xmax, ST_YMax(geom) AS ymax
                FROM ${SITES} WHERE tpl_id = ${p.id}`);
            if (!rec) throw new Error(`No Almanac site ${p.id}`);
            const fund = await q(`SELECT program, sponsor, sponsor_type, amount, data_provider, data_source
                FROM ${FUNDING} WHERE tpl_id = ${p.id} ORDER BY amount DESC NULLS LAST`);
            bbox = rec; p.state = rec.state_id; p.name = rec.site || `Site ${rec.tpl_id}`;
            el.querySelector('h2').textContent = p.name;
            const total = fund.reduce((s, f) => s + (Number(f.amount) || 0), 0);
            const why = [['Owner', rec.owner], ['Manager', rec.manager], ['Easement holder', rec.easement], ['Notes', rec.comments], ['Name', rec.site],
                ...fund.flatMap(f => [['Funding sponsor', f.sponsor], ['Funding program', f.program], ['Data provider', f.data_provider], ['Data source', f.data_source]])]
                .filter(([, v]) => namesTpl(v));
            html += `<div class="pd-tiles">
                <div class="pd-tile"><div>Acres</div><b>${fmt(rec.acres, 'acres')}</b></div>
                <div class="pd-tile"><div>Year protected</div><b>${esc(rec.year ?? '—')}</b></div>
                <div class="pd-tile"><div>Recorded funding</div><b>${fmt(total, 'usd')}</b><div>${fund.length} transaction${fund.length === 1 ? '' : 's'}</div></div></div>`;
            html += `<h3>Record</h3>` + table([
                ['Location', [rec.municipality, rec.county, rec.state].filter(Boolean).join(', ')],
                ['Kind', code('purchase_type', rec.purchase_type)], ['Purpose', code('purpose_type', rec.purpose_type)],
                ['Owner', [rec.owner, code('owner_type', rec.owner_type)].filter(Boolean).join(' · ')],
                ['Manager', [rec.manager, code('owner_type', rec.manager_type)].filter(Boolean).join(' · ')],
                ['Easement holder', [rec.easement, code('owner_type', rec.easement_type)].filter(Boolean).join(' · ')],
                ['Public access', code('access_type', rec.access_type)], ['Duration', code('duration_type', rec.duration_type)],
                ['Notes', rec.comments], ['Almanac id', rec.tpl_id]]);
            html += `<h3>Funding</h3>` + (fund.length ? `<div class="pd-wrap"><table class="pt"><thead><tr><th>Program</th><th>Sponsor</th><th>Type</th><th class="n">Amount</th><th>Data from</th></tr></thead><tbody>${
                fund.map(f => `<tr><td>${mark(f.program ?? '')}</td><td>${mark(f.sponsor ?? '')}</td><td>${esc(code('sponsor_type', f.sponsor_type) ?? '')}</td>
                    <td class="n">${Number(f.amount) ? fmt(f.amount, 'usd') : '—'}</td><td>${mark([f.data_provider, f.data_source].filter(Boolean).join(' / '))}</td></tr>`).join('')}</tbody></table></div>
                <p class="pd-note">An amount of $0 means the amount is not known.</p>` : '<p>No funding transactions recorded.</p>');
            html += `<h3>Why it counts as a TPL project</h3>` + (why.length
                ? table(why.map(([k, v]) => [k, mark(v), true]))
                : '<p>None of its records name TPL; it is shown because the <b>All</b> projects setting is on.</p>');
        } else {
            const [rec] = await q(`SELECT ProjectID, ProjName, dtmBoardAp, Type, Function, Program, PrimPurp, PrimGrante, County, WCBFunding, TotalCost, Acres, Comment,
                ST_XMin(Shape) AS xmin, ST_YMin(Shape) AS ymin, ST_XMax(Shape) AS xmax, ST_YMax(Shape) AS ymax
                FROM ${WCB} WHERE ProjectID = '${p.id}'`);
            if (!rec) throw new Error(`No WCB project ${p.id}`);
            bbox = rec; p.state = 'CA'; p.name = rec.ProjName;
            el.querySelector('h2').textContent = p.name;
            const why = [['Grantee', rec.PrimGrante], ['Name', rec.ProjName], ['Notes', rec.Comment]].filter(([, v]) => namesTpl(v));
            html += `<div class="pd-tiles">
                <div class="pd-tile"><div>WCB award</div><b>${fmt(rec.WCBFunding, 'usd')}</b></div>
                <div class="pd-tile"><div>Total cost</div><b>${fmt(rec.TotalCost, 'usd')}</b><div>with partner funds</div></div>
                <div class="pd-tile"><div>Board approval</div><b>${esc(String(rec.dtmBoardAp ?? '').slice(0, 10) || '—')}</b></div></div>`;
            html += `<h3>Record</h3>` + table([
                ['County', rec.County], ['Type', [rec.Type, rec.Function].filter(Boolean).join(' · ')], ['Program', rec.Program],
                ['Primary purpose', rec.PrimPurp], ['Grantee', rec.PrimGrante],
                ['Reported acres', rec.Acres != null ? fmt(rec.Acres, 'acres') : null], ['Notes', rec.Comment], ['WCB project id', rec.ProjectID]]);
            html += `<h3>Why it counts as a TPL project</h3>` + (why.length
                ? table(why.map(([k, v]) => [k, mark(v), true]))
                : '<p>None of its records name TPL; it is shown because the <b>All</b> projects setting is on.</p>');
        }
        const wcbSet = paramTokens(app, ex.state.params).WCB_SET;
        const same = await q(sameLandSql(p, wcbSet)).catch(err => { console.error(err); return []; });
        const others = same.filter(r => !(p.kind === 'wcb' && String(r.ProjectID) === String(p.id)));
        if (others.length) {
            html += p.kind === 'site'
                ? `<h3>WCB board actions on the same land</h3><p class="pd-note">These Wildlife Conservation Board records cover mostly the same land as this site, so the report counts them as part of this project: its land once, and their awards added to its funding.</p>`
                : `<h3>All WCB board actions on this land</h3><p class="pd-note">WCB records one row per board action (the grant, then augmentations, fund shifts and later phases). These share nearly the same footprint, so the report counts them as one project: its land once, and their awards added up.</p>`;
            html += sameLandTable(same, p.kind === 'wcb' ? p.id : null);
        }
        html += `<h3>Its land at a glance</h3><p class="pd-note">The report's own queries, run on this project's footprint. Open <b>Full report on this project</b> for the charts and the SQL.</p>
            <div class="pd-tiles pd-glance">${GLANCE.map((g, i) => `<div class="pd-tile skeleton" data-g="${i}"><div>${esc(g[3])}</div><b>…</b></div>`).join('')}</div>`;
        body.innerHTML = html;
        body.querySelectorAll('a[data-project]').forEach(a => a.addEventListener('click', e => {
            e.preventDefault();
            const [kind, id] = a.dataset.project.split(':');
            openProject(kind, id, a.dataset.name, { zoom: true });
        }));
        highlight();
        if (p.zoom) { p.zoom = false; el.querySelector('[data-act=zoom]').click(); }

        // the land tiles, from the report's theme queries over this project's cells
        const jur = app.jurisdictions.find(j => j.id === p.kind);
        const aoi = jurisdictionAoi(jur, { id: p.id, name: p.name }, app, ex.state.params);
        for (const [i, [themeId, query, field, , format, row]] of GLANCE.entries()) {
            const theme = engine.config.themes.find(t => t.id === themeId);
            const tile = body.querySelector(`[data-g="${i}"]`);
            if (!theme) { tile.remove(); continue; }
            engine.run(theme, query, aoi).then(rows => {
                const r = row ? rows.find(x => Object.entries(row).every(([k, v]) => x[k] === v)) : rows[0];
                tile.classList.remove('skeleton');
                tile.querySelector('b').textContent = fmt(r?.[field], format);
            }).catch(err => { tile.classList.remove('skeleton'); tile.querySelector('b').textContent = 'failed'; console.error(err); });
        }
    } catch (err) {
        console.error(err);
        body.innerHTML = `<div class="err">Could not load this project: ${esc(err.message)}</div>`;
    }
}

const measureTable = {
    render(el, chart, rows) {
        rows = (rows || []).filter(r => r.landvote_id != null);
        if (!rows.length) { el.innerHTML = '<div class="pt-empty">No LandVote measures cover the project land in these years.</div>'; return; }
        const limit = chart.limit || 60;
        el.innerHTML = `
          <div class="pt-wrap"><table class="pt">
            <thead><tr><th>Year</th><th>Place</th><th>Level</th><th>Result</th><th>Mechanism</th>
              <th class="n">Conservation funds</th><th>Purpose</th></tr></thead>
            <tbody>${rows.slice(0, limit).map(r => `
              <tr class="${r.passed ? '' : 'dup'}">
                <td>${esc(r.year ?? '')}</td><td>${esc(r.place ?? '')}, ${esc(r.state ?? '')}</td><td>${esc(r.jurisdiction ?? '')}</td>
                <td>${esc(r.status ?? '')}${r.percent_yes ? ` <span class="pt-share">(${esc(r.percent_yes)} yes)</span>` : ''}</td>
                <td>${esc(r.mechanism ?? '')}</td>
                <td class="n">${fmt(r.passed ? r.cons_approved : r.cons_at_stake, 'usd')}</td>
                <td class="lv-purpose">${esc(r.purpose ?? '')}</td></tr>`).join('')}
            </tbody></table></div>
          <div class="pt-more">Funds are the amount approved, or for a failed measure the amount on the ballot.${rows.length > limit ? ` ${rows.length - limit} more measures not shown; the export lists them all.` : ''}</div>`;
    },
    css: `.lv-purpose { min-width: 180px; color: var(--text-2, #555); }`,
};

// WCB board actions on this project's land, by the rules of the Projects SQL
// (scripts/build-project-sql.py): for a WCB record, records sharing 90% or
// more of the larger footprint; for an Almanac site, records sharing half or
// more of each one's cells. Whole footprints here, not the cells in an area.
const WCB_HEX = "read_parquet('s3://public-tpl/wcb-approved-projects/hex/h0=*/data_0.parquet')";
const ALM_HEX = "read_parquet('s3://public-tpl/conservation-almanac-2024-sites/hex/h0=*/data_0.parquet')";
function sameLandSql(p, wcbSet) {
    const me = p.kind === 'site'
        ? `SELECT DISTINCT h0, h10 FROM ${ALM_HEX} WHERE tpl_id = ${Number(p.id)}`
        : `SELECT DISTINCT h0, h10 FROM ${WCB_HEX} WHERE ProjectID = '${String(p.id).replace(/'/g, "''")}'`;
    const keep = p.kind === 'site'
        ? 's.shared >= 0.5 * c.n AND s.shared >= 0.5 * (SELECT COUNT(*) FROM me)'
        : 's.shared >= 0.9 * GREATEST(c.n, (SELECT COUNT(*) FROM me))';
    return `WITH me AS MATERIALIZED (${me}),
      w AS MATERIALIZED (SELECT DISTINCT ProjectID, h0, h10 FROM ${WCB_HEX} WHERE h0 IN (SELECT DISTINCT h0 FROM me) AND (${wcbSet})),
      c AS (SELECT ProjectID, COUNT(*) AS n FROM w GROUP BY 1),
      s AS (SELECT w.ProjectID, COUNT(*) AS shared FROM w JOIN me ON me.h0 = w.h0 AND me.h10 = w.h10 GROUP BY 1)
      SELECT p.ProjectID, p.ProjName, CAST(p.dtmBoardAp AS DATE) AS approved, p.Function, p.WCBFunding
      FROM s JOIN c USING (ProjectID) JOIN ${WCB} p USING (ProjectID)
      WHERE ${keep}
      ORDER BY p.dtmBoardAp, p.ProjectID`;
}
const sameLandTable = (rows, selfId) => `<div class="pd-wrap"><table class="pt"><thead><tr><th>Approved</th><th>WCB record</th><th>Function</th><th class="n">Award</th></tr></thead><tbody>${
    rows.map(r => `<tr><td>${esc(String(r.approved ?? '').slice(0, 10))}</td>
      <td>${String(r.ProjectID) === String(selfId) ? `<b>${esc(r.ProjName)}</b> (this record)`
        : `<a href="#" data-project="wcb:${esc(r.ProjectID)}" data-name="${esc(r.ProjName)}">${esc(r.ProjName)}</a>`}</td>
      <td>${esc(r.Function ?? '')}</td><td class="n">${fmt(r.WCBFunding, 'usd')}</td></tr>`).join('')}
    <tr><td></td><td><b>Total</b></td><td></td><td class="n"><b>${fmt(rows.reduce((t, r) => t + (Number(r.WCBFunding) || 0), 0), 'usd')}</b></td></tr>
    </tbody></table></div>`;

// ---- the year range --------------------------------------------------------

const yearSpan = (app, params) => {
    const p = app.params.find(x => x.id === 'years');
    const t = paramTokens(app, params);
    const lo = Number(t.YEAR_MIN), hi = Number(t.YEAR_MAX);
    const all = lo <= p.options[0] && hi >= p.options[p.options.length - 1];
    return { lo, hi, all, t };
};
// a project's own area (One project, or its Project tab) keeps it whatever the years
const pick = (setToken, yearExpr) => (aoi, app, params) => {
    const { lo, hi, all, t } = yearSpan(app, params);
    const one = aoi?.kind === 'site' || aoi?.kind === 'wcb';
    return all || one ? `(${t[setToken]})` : `(${t[setToken]}) AND ${yearExpr} BETWEEN ${lo} AND ${hi}`;
};
const tokens = {
    ALM_PICK: pick('ALM_SET', 'year'),
    WCB_PICK: pick('WCB_SET', 'year(dtmBoardAp)'),
};
// the same years on the map's project layers
const yearFilter = expr => (params, app) => {
    const { lo, hi, all } = yearSpan(app, params);
    return all ? null : ['all', ['>=', expr, lo], ['<=', expr, hi]];
};
const YEAR_EXPR = {
    almanac: ['to-number', ['get', 'year'], 0],
    wcb: ['to-number', ['slice', ['to-string', ['get', 'dtmBoardAp']], 0, 4], 0],
};

// WCB board actions merged into a project (scripts/build-project-sql.py)
const badge = r => {
    const n = Number(r.n_wcb_records) || 0;
    if (r.kind === 'site' && n > 0) return ` <span class="pt-badge" title="WCB records on mostly the same land are counted as part of this site">+ ${n} WCB</span>`;
    if (r.kind === 'wcb' && n > 1) return ` <span class="pt-badge" title="WCB board actions on nearly the same land, counted as one project">${n} board actions</span>`;
    return '';
};

const projectTable = {
    render(el, chart, rows) {
        rows = (rows || []).filter(r => r.id != null);
        if (!rows.length) { el.innerHTML = '<div class="pt-empty">No projects of this set in the area.</div>'; return; }
        const limit = chart.limit || 40;
        const shownRows = rows.slice(0, limit);
        el.innerHTML = `
          <div class="pt-wrap"><table class="pt">
            <thead><tr><th>Project</th><th>Source</th><th>Year</th><th>County</th><th>Kind</th>
              <th class="n">Acres here</th><th class="n">Funding</th></tr></thead>
            <tbody>${shownRows.map(r => `
              <tr class="${r.duplicate ? 'dup' : ''}">
                <td><a href="#${esc(r.kind)}/${esc(encodeURIComponent(r.id))}" data-project="${esc(r.kind)}:${esc(r.id)}" data-name="${esc(r.name)}"
                       title="Open this project's details">${esc(r.name)}</a>${badge(r)}</td>
                <td>${esc(r.source)}</td><td>${esc(r.year ?? '')}</td><td>${esc(r.county ?? '')}</td><td>${esc(r.ptype)}</td>
                <td class="n">${fmt(r.acres_in, 'int')}${r.share < 0.995 ? ` <span class="pt-share" title="Share of the project's footprint inside the area">(${Math.round(100 * r.share)}%)</span>` : ''}</td>
                <td class="n">${fmt(r.funding, 'usd')}</td></tr>`).join('')}
            </tbody></table></div>
          ${rows.length > limit ? `<div class="pt-more">${rows.length - limit} more projects not shown; the export lists them all.</div>` : ''}`;
        el.querySelectorAll('a[data-project]').forEach(a => a.addEventListener('click', e => {
            if (!explorer) return;          // before attach(), the link opens the project as the area
            e.preventDefault();
            const [kind, id] = a.dataset.project.split(':');
            openProject(kind, id, a.dataset.name, { zoom: true });
        }));
    },
    css: `
      .pt-wrap, .pd-wrap { overflow-x: auto; max-height: 420px; overflow-y: auto; }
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
      .pt-more, .pt-empty { color: var(--text-2, #555); font-size: 12px; padding: 6px 0; }
      .pd { padding: 4px 2px 24px; }
      .pd h2 { margin: 2px 0 8px; }
      .pd h3 { margin: 18px 0 6px; font-size: 14px; }
      .pd-kind { color: var(--text-2, #555); font-size: 12px; text-transform: uppercase; letter-spacing: .04em; }
      .pd-actions { display: flex; flex-wrap: wrap; gap: 6px; }
      .pd-actions button { border: 1px solid var(--line-strong, #ccc); background: var(--card-bg, #fff); color: var(--text, #222);
                           border-radius: 6px; padding: 4px 10px; font: inherit; font-size: 12.5px; cursor: pointer; }
      .pd-actions button:hover { background: var(--hover, #f2f2f2); }
      .pd-tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); gap: 8px; margin-top: 12px; }
      .pd-tile { background: var(--surface, #f6f7f5); border-radius: 8px; padding: 8px 10px; font-size: 12px; color: var(--text-2, #555); }
      .pd-tile b { display: block; font-size: 20px; color: var(--text, #222); margin: 2px 0; }
      .pd-kv { border-collapse: collapse; font-size: 13px; width: 100%; }
      .pd-kv th { text-align: left; font-weight: 600; color: var(--text-2, #555); padding: 3px 10px 3px 0; vertical-align: top; white-space: nowrap; width: 1%; }
      .pd-kv td { padding: 3px 0; }
      .pd mark { background: #fff3b0; color: inherit; padding: 0 1px; }
      .pd-note { color: var(--text-2, #555); font-size: 12px; }`,
};

/** Called by the page once the explorer has started. */
export function attach(ex) {
    explorer = ex;
    if (typeof window !== "undefined") window.tplExplorer = ex;   // for tests and the console
    const m = ex.mapView?.map;
    if (!m) return;
    for (const o of ex.overlays || []) if (YEAR_EXPR[o.id]) o.filter = yearFilter(YEAR_EXPR[o.id]);
    ex.syncOverlayFilters?.();
    const LAYERS = ['ov-almanac-fill', 'ov-wcb-fill'];
    const hit = point => {
        const layers = LAYERS.filter(l => m.getLayer(l) && m.getLayoutProperty(l, 'visibility') !== 'none');
        return layers.length ? m.queryRenderedFeatures(point, { layers })[0] : null;
    };
    // In the one-project modes a click chooses the project as the area, as before.
    const intercept = () => !ex.mapView._drawing && ex.state.mode !== 'site' && ex.state.mode !== 'wcb';
    let downAt = null;
    m.on('mousedown', e => { downAt = e.point; });
    m.on('touchstart', e => { downAt = e.point; });
    const pick = ex.mapView.onPick;
    ex.mapView.onPick = id => {
        if (intercept() && downAt && hit(downAt)) return;     // a project was clicked: it opens below
        pick(id);
    };
    m.on('click', e => {
        if (!intercept()) return;
        const f = hit(e.point);
        if (!f) return;
        const p = f.properties || {};
        if (f.layer.id === 'ov-almanac-fill') openProject('site', p.tpl_id, p.site);
        else openProject('wcb', p.ProjectID, p.ProjName);
    });
    m.on('mousemove', e => { if (intercept() && hit(e.point)) m.getCanvas().style.cursor = 'pointer'; });
    const addSel = () => {
        for (const [id, src, layer] of [['sel-almanac', 'ov-almanac', 'conservation-almanac-2024-sites'], ['sel-wcb', 'ov-wcb', 'wcb-approved-projects']]) {
            if (!m.getSource(src) || m.getLayer(id)) continue;
            m.addLayer({ id, type: 'line', source: src, 'source-layer': layer, paint: { 'line-color': '#c2410c', 'line-width': 3 },
                         filter: ['==', ['literal', 1], 0] });
        }
        highlight();
    };
    if (m.loaded()) addSel();
    m.on('idle', addSel);
    // a link that names a project opens its details
    if (ASKED && /^(site|wcb):\w+$/.test(ASKED)) openProject(...ASKED.split(':'), '', { zoom: true });
}

export default {
    tokens,
    charts: { 'project-table': projectTable, 'measure-table': measureTable },
    views: [{ id: 'project', label: 'Project', render: renderProject }],
};
