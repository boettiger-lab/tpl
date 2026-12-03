-- Regenerates config/tpl-ids.json (then run scripts/build-app-json.py).
-- A record names TPL when, after its bookkeeping mentions are removed ("TPL ID
-- 10432695", "dissolved by TPL to align with the GIS data", "TPL website"), it
-- contains "Trust for Public Land(s)" in any case, with or without "the", or the
-- capitalised abbreviation TPL or T.P.L. The same rule is in app.json's ALM_SET
-- and WCB_SET tokens, which the queries use; this list only filters the map.
SELECT 'almanac' AS src, list(tpl_id ORDER BY tpl_id) AS ids FROM (
  SELECT tpl_id FROM read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet')
  WHERE regexp_matches(regexp_replace(concat_ws(' | ', sponsor, program, data_provider, data_source), '(?i)(former\s+)?TPL\s+(unique\s+)?ids?\b|dissolved\s+by\s+TPL|TPL\s+dissolved|TPL\s+website', '', 'g'), '(?i:trust\s+for\s+(the\s+)?public\s+lands?)|\bT\.?\s?P\.?\s?L\b')
  UNION
  SELECT tpl_id FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet')
  WHERE regexp_matches(regexp_replace(concat_ws(' | ', owner, manager, easement, comments, site), '(?i)(former\s+)?TPL\s+(unique\s+)?ids?\b|dissolved\s+by\s+TPL|TPL\s+dissolved|TPL\s+website', '', 'g'), '(?i:trust\s+for\s+(the\s+)?public\s+lands?)|\bT\.?\s?P\.?\s?L\b'))
UNION ALL
SELECT 'wcb', list(ProjectID ORDER BY ProjectID) FROM read_parquet('s3://public-tpl/wcb-approved-projects.parquet')
WHERE regexp_matches(regexp_replace(concat_ws(' | ', PrimGrante, ProjName, Comment), '(?i)(former\s+)?TPL\s+(unique\s+)?ids?\b|dissolved\s+by\s+TPL|TPL\s+dissolved|TPL\s+website', '', 'g'), '(?i:trust\s+for\s+(the\s+)?public\s+lands?)|\bT\.?\s?P\.?\s?L\b');
