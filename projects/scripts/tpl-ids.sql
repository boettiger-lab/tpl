-- Regenerates config/tpl-ids.json (then run scripts/build-app-json.py).
-- A TPL project is an Almanac site or WCB project whose records mention the
-- Trust for Public Land or "TPL". The same rule is in app.json's ALM_SET and
-- WCB_SET tokens, which the queries use; this list only filters the map.
SELECT 'almanac' AS src, list(tpl_id ORDER BY tpl_id) AS ids FROM (
  SELECT tpl_id FROM read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet')
  WHERE regexp_matches(concat_ws(' ', sponsor, program, data_provider, data_source), '(?i)trust for public land|\bTPL\b')
  UNION
  SELECT tpl_id FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet')
  WHERE regexp_matches(concat_ws(' ', owner, manager, easement, comments, site), '(?i)trust for public land|\bTPL\b'))
UNION ALL
SELECT 'wcb', list(ProjectID ORDER BY ProjectID) FROM read_parquet('s3://public-tpl/wcb-approved-projects.parquet')
WHERE regexp_matches(concat_ws(' ', PrimGrante, ProjName, Comment), '(?i)trust for public land|\bTPL\b');
