-- migrate:up
create table skat_export_draft (
    active boolean primary key default true check (active),
    id uuid not null default gen_random_uuid(),
    year integer not null,
    rows jsonb not null,
    total numeric not null,
    ledger_version text not null
);

grant select on skat_export_draft to reader_sensitive;
grant insert, delete on skat_export_draft to writer;

-- migrate:down

