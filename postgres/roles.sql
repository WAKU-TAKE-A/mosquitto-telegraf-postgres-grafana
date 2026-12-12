-- Idempotent least-privilege roles.
-- Required psql variables: telegraf_password, grafana_password.
CREATE EXTENSION IF NOT EXISTS timescaledb;

SELECT format('CREATE ROLE telegraf_writer LOGIN PASSWORD %L', :'telegraf_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'telegraf_writer')
\gexec
SELECT format('ALTER ROLE telegraf_writer WITH LOGIN PASSWORD %L', :'telegraf_password')
\gexec

SELECT format('CREATE ROLE grafana_reader LOGIN PASSWORD %L', :'grafana_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'grafana_reader')
\gexec
SELECT format('ALTER ROLE grafana_reader WITH LOGIN PASSWORD %L', :'grafana_password')
\gexec

SELECT format('GRANT CONNECT ON DATABASE %I TO telegraf_writer, grafana_reader', current_database())
\gexec
GRANT USAGE, CREATE ON SCHEMA public TO telegraf_writer;
GRANT USAGE ON SCHEMA public TO grafana_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO grafana_reader;
ALTER DEFAULT PRIVILEGES FOR ROLE telegraf_writer IN SCHEMA public
  GRANT SELECT ON TABLES TO grafana_reader;

-- Existing sample table from earlier versions was owned by the admin role.
-- Telegraf needs ownership to add columns and manage the hypertable.
DO $$
BEGIN
  IF to_regclass('public.test01') IS NOT NULL THEN
    EXECUTE 'ALTER TABLE public.test01 OWNER TO telegraf_writer';
  END IF;
END
$$;
