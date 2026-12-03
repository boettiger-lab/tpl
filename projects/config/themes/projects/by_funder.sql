-- Recorded funding by type of funder. Almanac transactions keep their sponsor
-- type; WCB awards count as state funding. Each project's funding is allocated
-- by the share of its footprint inside the area.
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
alm_f AS (
  SELECT CASE f.sponsor_type WHEN 'FED' THEN 'Federal' WHEN 'STAT' THEN 'State' WHEN 'LOC' THEN 'Local'
              WHEN 'PRIV' THEN 'Private and nonprofit' WHEN 'NGO' THEN 'Private and nonprofit' WHEN 'LTNP' THEN 'Private and nonprofit'
              WHEN 'TRB' THEN 'Tribal' ELSE 'Unknown' END AS funder,
         f.amount * r.share AS usd
  FROM read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet') f
  JOIN prj r ON r.source = 'Almanac' AND r.id = CAST(f.tpl_id AS VARCHAR)
  WHERE f.tpl_id IN (SELECT tpl_id FROM alm_hit)
),
all_f AS (
  SELECT funder, usd, 'Almanac' AS source FROM alm_f
  UNION ALL
  SELECT 'State', funding * share, 'WCB' FROM prj WHERE source = 'WCB' AND NOT duplicate
)
SELECT funder,
       COALESCE(SUM(usd) FILTER (WHERE source = 'Almanac'), 0) AS almanac_usd,
       COALESCE(SUM(usd) FILTER (WHERE source = 'WCB'), 0) AS wcb_usd
FROM all_f GROUP BY funder ORDER BY SUM(usd) DESC NULLS LAST
