-- NatureServe MOBI: modeled richness of about 2,400 imperiled and endemic
-- species (max count per res-8 cell, conterminous US only), weighted by the
-- project land in each res-8 cell. One row per richness class, with the
-- summary repeated on every row.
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
proj8 AS (              -- project land per res-8 cell
  SELECT h0, h8, SUM(km2) AS wt FROM proj GROUP BY h0, h8
),
m AS (
  SELECT x.h0, x.h8, x.species_richness AS r
  FROM read_parquet('s3://public-mobi/mobi-species-richness-all/hex/h0=*/data_0.parquet') x
  SEMI JOIN proj8 p ON x.h0 = p.h0 AND x.h8 = p.h8
),
c AS MATERIALIZED (
  SELECT p.wt, m.r,
         CASE WHEN m.r = 0 THEN 0 WHEN m.r < 3 THEN 1 WHEN m.r < 5 THEN 2 WHEN m.r < 10 THEN 3 ELSE 4 END AS cls
  FROM proj8 p JOIN m ON m.h0 = p.h0 AND m.h8 = p.h8
),
s AS (
  SELECT SUM(wt * r) / NULLIF(SUM(wt), 0) AS mean_richness, MAX(r) AS max_richness,
         SUM(wt) FILTER (WHERE r >= 5) / NULLIF(SUM(wt), 0) AS frac_high
  FROM c
),
k AS (SELECT * FROM (VALUES (0, 'None modeled'), (1, '1–2 species'), (2, '3–4 species'), (3, '5–9 species'), (4, '10 or more species')) v(cls, richness))
SELECT k.richness, COALESCE(SUM(c.wt), 0) * 247.105 AS acres, s.mean_richness, s.max_richness, s.frac_high
FROM k CROSS JOIN s LEFT JOIN c ON c.cls = k.cls
GROUP BY k.cls, k.richness, s.mean_richness, s.max_richness, s.frac_high
ORDER BY k.cls DESC
