-- Conservation International irrecoverable, vulnerable and manageable carbon
-- (v2, 2024; nested pools: manageable includes vulnerable includes
-- irrecoverable), native res-9 cells in Mg C. Each res-9 cell counts by the
-- share of its area that is project land.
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
proj AS MATERIALIZED (  -- the union of the project footprints: res-10 cells and their area
  SELECT h0, h8, h10, h3_cell_area(h10, 'km^2') AS km2
  FROM (SELECT h0, h8, h10 FROM alm UNION SELECT h0, h8, h10 FROM wcb)
),
p9 AS MATERIALIZED (
  SELECT h0, h3_cell_to_parent(h10, 9) AS h9, SUM(km2) / any_value(h3_cell_area(h3_cell_to_parent(h10, 9), 'km^2')) AS f
  FROM proj GROUP BY 1, 2
),
irr AS (SELECT c.h0, c.h9, c.carbon FROM read_parquet('s3://public-carbon/irrecoverable-carbon-2024/hex/h0=*/data_0.parquet') c SEMI JOIN p9 ON c.h0 = p9.h0 AND c.h9 = p9.h9),
vul AS (SELECT c.h0, c.h9, c.carbon FROM read_parquet('s3://public-carbon/vulnerable-carbon-2024/hex/h0=*/data_0.parquet') c SEMI JOIN p9 ON c.h0 = p9.h0 AND c.h9 = p9.h9),
man AS (SELECT c.h0, c.h9, c.carbon FROM read_parquet('s3://public-carbon/manageable-carbon-2024/hex/h0=*/data_0.parquet') c SEMI JOIN p9 ON c.h0 = p9.h0 AND c.h9 = p9.h9),
s AS (
  SELECT (SELECT SUM(i.carbon * p9.f) FROM irr i JOIN p9 USING (h0, h9) WHERE NOT isnan(i.carbon)) AS irrecoverable_t,
         (SELECT SUM(v.carbon * p9.f) FROM vul v JOIN p9 USING (h0, h9) WHERE NOT isnan(v.carbon)) AS vulnerable_t,
         (SELECT SUM(m.carbon * p9.f) FROM man m JOIN p9 USING (h0, h9) WHERE NOT isnan(m.carbon)) AS manageable_t,
         (SELECT SUM(km2) FROM proj) * 247.105 AS land_acres
)
SELECT pool, t, s.irrecoverable_t, s.vulnerable_t, s.manageable_t,
       s.irrecoverable_t / NULLIF(s.land_acres, 0) AS irrecoverable_t_per_acre,
       s.manageable_t / NULLIF(s.land_acres, 0) AS manageable_t_per_acre
FROM s, (VALUES ('Manageable', 1), ('Vulnerable', 2), ('Irrecoverable', 3)) v(pool, o),
     LATERAL (SELECT CASE v.o WHEN 1 THEN s.manageable_t WHEN 2 THEN s.vulnerable_t ELSE s.irrecoverable_t END AS t)
ORDER BY v.o
