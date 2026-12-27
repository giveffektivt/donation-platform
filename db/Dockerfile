FROM postgres:17-trixie

RUN apt-get update \
    && apt-get install -y --no-install-recommends postgresql-17-cron \
    && rm -rf /var/lib/apt/lists/*

CMD ["-c", "shared_preload_libraries=pg_cron", "-c", "cron.database_name=giveffektivt"]
