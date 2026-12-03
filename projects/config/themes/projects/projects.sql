-- One row per project with any footprint in the area: Conservation Almanac
-- sites and WCB projects of the chosen set. Acres and funding are allocated by
-- the share of each project's res-10 cells that fall inside the area, as in
-- tpl-cities. Summary columns are repeated on every row; duplicates (WCB
-- projects mostly inside an Almanac site of the set) are left out of them.
WITH aoi10 AS MATERIALIZED ({{AOI10}}),
alm AS MATERIALIZED (   -- Almanac site cells of the chosen project set inside the area
  SELECT DISTINCT s.h0, s.h8, s.h10, s.tpl_id
  FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites/hex/h0=*/data_0.parquet') s
  JOIN aoi10 a ON s.h0 = a.h0 AND s.h10 = a.h10
  WHERE {{ALM_PICK}}
),
wcb AS MATERIALIZED (   -- WCB project cells of the chosen project set inside the area
  SELECT DISTINCT w.h0, w.h8, w.h10, w.ProjectID
  FROM read_parquet('s3://public-tpl/wcb-approved-projects/hex/h0=*/data_0.parquet') w
  JOIN aoi10 a ON w.h0 = a.h0 AND w.h10 = a.h10
  WHERE {{WCB_PICK}}
),
alm_hit AS (SELECT tpl_id, COUNT(DISTINCT h10) AS cells_in FROM alm GROUP BY tpl_id),
alm_tot AS (            -- each site's whole footprint, to allocate its acres and funding by the share inside the area
  SELECT tpl_id, COUNT(DISTINCT h10) AS cells_all
  FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites/hex/h0=*/data_0.parquet')
  WHERE h0 IN (SELECT DISTINCT h0 FROM aoi10) AND tpl_id IN (SELECT tpl_id FROM alm_hit)
  GROUP BY tpl_id
),
fund AS (
  SELECT tpl_id, SUM(amount) AS amount
  FROM read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet')
  WHERE tpl_id IN (SELECT tpl_id FROM alm_hit)
  GROUP BY tpl_id
),
wcb_hit AS (SELECT ProjectID, COUNT(DISTINCT h10) AS cells_in FROM wcb GROUP BY ProjectID),
wcb_tot AS (
  SELECT ProjectID, COUNT(DISTINCT h10) AS cells_all
  FROM read_parquet('s3://public-tpl/wcb-approved-projects/hex/h0=*/data_0.parquet')
  WHERE h0 IN (SELECT DISTINCT h0 FROM aoi10) AND ProjectID IN (SELECT ProjectID FROM wcb_hit)
  GROUP BY ProjectID
),
wcb_dup AS (            -- a WCB project is a duplicate when half or more of its cells here are in an Almanac site of the set
  SELECT w.ProjectID,
         COUNT(DISTINCT w.h10) FILTER (WHERE a.h10 IS NOT NULL) / COUNT(DISTINCT w.h10) AS overlap
  FROM wcb w LEFT JOIN (SELECT DISTINCT h0, h10 FROM alm) a ON a.h0 = w.h0 AND a.h10 = w.h10
  GROUP BY w.ProjectID
),
prj AS (
  SELECT 'Almanac' AS source, 'site' AS kind, CAST(s.tpl_id AS VARCHAR) AS id,
         COALESCE(NULLIF(s.site, ''), 'Site ' || s.tpl_id) AS name, s.state_id AS state, s.county, s.year,
         CASE s.purchase_type WHEN 'FSP' THEN 'Fee purchase' WHEN 'ESM' THEN 'Easement' ELSE 'Other or unknown' END AS ptype,
         s.owner AS holder, s.acres, h.cells_in / t.cells_all AS share, f.amount AS funding, FALSE AS duplicate
  FROM alm_hit h JOIN alm_tot t USING (tpl_id)
  JOIN read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet') s USING (tpl_id)
  LEFT JOIN fund f USING (tpl_id)
  UNION ALL
  SELECT 'WCB', 'wcb', p.ProjectID, p.ProjName, 'CA', CASE WHEN p.County IN ('Multiple', 'Statewide') THEN p.County ELSE p.County || ' County' END, year(p.dtmBoardAp),
         CASE p.Function WHEN 'Fee Title' THEN 'Fee purchase' WHEN 'Conservation Easement' THEN 'Easement'
              WHEN 'Restoration/Enhancement' THEN 'Restoration grant' WHEN 'Public Access' THEN 'Public access grant'
              ELSE 'Other or unknown' END,
         p.PrimGrante, GREATEST(p.Acres, 0), h.cells_in / t.cells_all, p.WCBFunding, d.overlap >= 0.5
  FROM wcb_hit h JOIN wcb_tot t USING (ProjectID) JOIN wcb_dup d USING (ProjectID)
  JOIN read_parquet('s3://public-tpl/wcb-approved-projects.parquet') p USING (ProjectID)
),
summary AS (
  SELECT COUNT(*) FILTER (WHERE NOT duplicate) AS n_projects,
         COUNT(*) FILTER (WHERE source = 'Almanac') AS n_almanac,
         COUNT(*) FILTER (WHERE source = 'WCB' AND NOT duplicate) AS n_wcb,
         COUNT(*) FILTER (WHERE duplicate) AS n_duplicate,
         SUM(acres * share) FILTER (WHERE NOT duplicate) AS total_acres,
         SUM(funding * share) FILTER (WHERE NOT duplicate) AS total_funding,
         MIN(year) AS first_year, MAX(year) AS last_year,
         (SELECT SUM(h3_cell_area(h10, 'km^2')) * 247.105 FROM (SELECT DISTINCT h0, h10 FROM alm UNION SELECT DISTINCT h0, h10 FROM wcb)) AS footprint_acres
  FROM prj
)
SELECT r.source, r.kind, r.id, r.name, r.state, r.county, r.year, r.ptype, r.holder,
       r.acres, r.share, r.acres * r.share AS acres_in, r.funding, r.funding * r.share AS funding_in, r.duplicate,
       s.*, CAST(s.first_year AS VARCHAR) || '–' || CAST(s.last_year AS VARCHAR) AS years
FROM summary s LEFT JOIN prj r ON TRUE
ORDER BY r.duplicate, acres_in DESC NULLS LAST
