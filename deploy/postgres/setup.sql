-- Richtet die Datenbank für FlagMe ein (AD-3, AD-28). Mehrfach ausführbar.
--
-- Auf dem Datenbankserver als Superuser, mit psql:
--   sudo -u postgres psql -X -v ON_ERROR_STOP=1 -f setup.sql
-- Fragt am Ende die Passwörter der beiden Rollen verdeckt ab. psql schickt
-- davon nur den SCRAM-Hash.

\set ON_ERROR_STOP on

SELECT 'CREATE ROLE iam_owner' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'iam_owner') \gexec
SELECT 'CREATE ROLE iam_app' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'iam_app') \gexec

ALTER ROLE iam_owner LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
ALTER ROLE iam_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;

SELECT 'CREATE DATABASE flagme ENCODING ''UTF8'' TEMPLATE template0' WHERE NOT EXISTS
  (SELECT FROM pg_database WHERE datname = 'flagme') \gexec

REVOKE ALL ON DATABASE flagme FROM PUBLIC;
GRANT CONNECT ON DATABASE flagme TO iam_owner, iam_app;

\connect flagme

REVOKE ALL ON SCHEMA public FROM PUBLIC;
CREATE SCHEMA IF NOT EXISTS iam AUTHORIZATION iam_owner;
REVOKE ALL ON SCHEMA iam FROM PUBLIC;
GRANT USAGE ON SCHEMA iam TO iam_app;

ALTER ROLE iam_owner IN DATABASE flagme SET search_path = iam;
ALTER ROLE iam_app IN DATABASE flagme SET search_path = iam;

-- Gilt je Sitzung, muss also nach \connect stehen; \password fragt den Wert ab.
SET password_encryption = 'scram-sha-256';
\echo 'Passwort für iam_owner (nur Migrationen):'
\password iam_owner
\echo 'Passwort für iam_app (laufender Service):'
\password iam_app
