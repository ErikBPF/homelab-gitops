\set ON_ERROR_STOP on
CREATE EXTENSION vector;
REVOKE ALL ON DATABASE history FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
\getenv backup_password BACKUP_PASSWORD
CREATE ROLE "svc-history-postgres-backup" LOGIN PASSWORD :'backup_password';
GRANT CONNECT ON DATABASE history TO "svc-history-postgres-backup";
GRANT pg_read_all_data TO "svc-history-postgres-backup";
