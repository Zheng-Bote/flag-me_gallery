-- Zeilenzahl jeder Tabelle, zum Vergleich vor und nach dem Umzug.
SELECT format('%I.%I', schemaname, tablename) AS tabelle,
       (xpath('/row/n/text()', query_to_xml(
         format('SELECT count(*) AS n FROM %I.%I', schemaname, tablename), false, true, '')))[1]::text AS zeilen
  FROM pg_tables
 WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
 ORDER BY 1;
