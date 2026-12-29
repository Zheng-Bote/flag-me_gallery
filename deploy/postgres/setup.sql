-- Richtet die Datenbank für FlagMe ein (AD-3, AD-28). Mehrfach ausführbar.
--
-- Auf dem Datenbankserver als Superuser, mit psql:
--   sudo -u postgres psql -X -v ON_ERROR_STOP=1 -f setup.sql
-- Fragt am Ende verdeckt nach Passwörtern, aber nur für Rollen, die noch keines
-- haben. psql schickt davon nur den SCRAM-Hash.
--
-- Testdatenbank für die SQL-Tests, mit denselben Rollen und ohne Passwortabfrage:
--   psql … -v db=flagme_test -v keep_passwords=1 -f setup.sql

\set ON_ERROR_STOP on
\if :{?db}
\else
  \set db flagme
\endif

SELECT 'CREATE ROLE iam_owner' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'iam_owner') \gexec
SELECT 'CREATE ROLE iam_app' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'iam_app') \gexec
SELECT 'CREATE ROLE api_owner' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'api_owner') \gexec
SELECT 'CREATE ROLE api_app' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'api_app') \gexec

ALTER ROLE iam_owner LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
ALTER ROLE iam_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
ALTER ROLE api_owner LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
ALTER ROLE api_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;

SELECT format('CREATE DATABASE %I ENCODING ''UTF8'' TEMPLATE template0', :'db') WHERE NOT EXISTS
  (SELECT FROM pg_database WHERE datname = :'db') \gexec

REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"db" TO iam_owner, iam_app, api_owner, api_app;

\connect :"db"

REVOKE ALL ON SCHEMA public FROM PUBLIC;
CREATE SCHEMA IF NOT EXISTS iam AUTHORIZATION iam_owner;
REVOKE ALL ON SCHEMA iam FROM PUBLIC;
GRANT USAGE ON SCHEMA iam TO iam_app;
-- Einziges Schema der api (AD-35).
CREATE SCHEMA IF NOT EXISTS audit AUTHORIZATION api_owner;
REVOKE ALL ON SCHEMA audit FROM PUBLIC;
GRANT USAGE ON SCHEMA audit TO api_app;

ALTER ROLE iam_owner IN DATABASE :"db" SET search_path = iam;
ALTER ROLE iam_app IN DATABASE :"db" SET search_path = iam;
ALTER ROLE api_owner IN DATABASE :"db" SET search_path = audit;
ALTER ROLE api_app IN DATABASE :"db" SET search_path = audit;

\if :{?keep_passwords}
  \echo Passwörter bleiben unverändert.
\else
-- Gilt je Sitzung, muss also nach \connect stehen; \password fragt den Wert ab.
SET password_encryption = 'scram-sha-256';
SELECT bool_or(rolname = 'iam_owner') AS ask_iam_owner, bool_or(rolname = 'iam_app') AS ask_iam_app,
       bool_or(rolname = 'api_owner') AS ask_api_owner, bool_or(rolname = 'api_app') AS ask_api_app
  FROM (SELECT rolname FROM pg_authid WHERE rolpassword IS NULL UNION ALL SELECT '') AS without \gset
\if :ask_iam_owner
  \echo 'Passwort für iam_owner (nur Migrationen):'
  \password iam_owner
\endif
\if :ask_iam_app
  \echo 'Passwort für iam_app (laufender Service):'
  \password iam_app
\endif
\if :ask_api_owner
  \echo 'Passwort für api_owner (nur Migrationen):'
  \password api_owner
\endif
\if :ask_api_app
  \echo 'Passwort für api_app (laufender Service):'
  \password api_app
\endif
\endif
