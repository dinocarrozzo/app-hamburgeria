#!/usr/bin/env bash
# Libreria condivisa (source): cluster Postgres 16 locale per i test, senza Docker.
# Non eseguire insieme test-db.sh ed e2e-sql.sh: usano lo stesso cluster.

PGBIN="${PGBIN:-/usr/lib/postgresql/16/bin}"
PGDATA="${HAMBURGERIA_PGDATA:-/var/lib/hamburgeria-pgdata}"
PGPORT="${HAMBURGERIA_PGPORT:-54329}"
PGSOCK="${PGDATA}-sock"
export PGHOST="$PGSOCK" PGPORT

# Esegue un comando come utente postgres se siamo root (Postgres rifiuta di girare da root).
pg_as() {
  if [ "$(id -u)" -eq 0 ]; then runuser -u postgres -- "$@"; else "$@"; fi
}

pg_start() {
  if [ "$(id -u)" -eq 0 ]; then
    mkdir -p "$PGDATA" "$PGSOCK"
    chown postgres:postgres "$PGDATA" "$PGSOCK"
  else
    mkdir -p "$PGDATA" "$PGSOCK"
  fi
  chmod 700 "$PGDATA"
  if [ ! -f "$PGDATA/PG_VERSION" ]; then
    pg_as "$PGBIN/initdb" -D "$PGDATA" -U postgres --auth=trust -E UTF8 >/dev/null || return 1
  fi
  if ! pg_as "$PGBIN/pg_ctl" -D "$PGDATA" status >/dev/null 2>&1; then
    pg_as "$PGBIN/pg_ctl" -D "$PGDATA" -w -t 60 -l "$PGDATA/server.log" \
      -o "-c listen_addresses='' -c unix_socket_directories='$PGSOCK' -c port=$PGPORT -c fsync=off" \
      start >/dev/null 2>&1 || { echo "avvio Postgres fallito, vedi $PGDATA/server.log" >&2; return 1; }
  fi
}

# psql come superutente postgres sul cluster locale.
pgsql() { pg_as "$PGBIN/psql" -h "$PGSOCK" -p "$PGPORT" -U postgres -X -q "$@"; }

# Ricrea da zero il database $1.
pg_fresh_db() {
  pgsql -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$1\" with (force)" \
        -c "create database \"$1\"" >/dev/null
}

# Applica il file SQL $2 al database $1; esce con 2 se fallisce.
pg_apply() {
  if ! pgsql -d "$1" -v ON_ERROR_STOP=1 -f "$2" >/dev/null; then
    echo "errore applicando $2" >&2
    exit 2
  fi
}
