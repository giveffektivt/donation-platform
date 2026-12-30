-- migrate:up

create table transfer_history (
    id uuid primary key default gen_random_uuid(),
    source_row integer unique check (source_row > 1),
    exchange_rate numeric check (exchange_rate > 0),
    ecb_rate_on date check (ecb_rate_on is null or exchange_rate is not null),
    unit_gw text,
    unit_cost_notes text,
    life_cost_notes text,
    message_recipient text,
    effectiveness_status text,
    receipt_on date,
    receipt text,
    allocation_receipt text,
    report text,
    geography text,
    todo_fields text[] not null default '{}',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create trigger transfer_history_update_timestamp
before update on transfer_history for each row
execute function trigger_update_timestamp ();

create trigger trigger_audit_log_transfer_history
after insert
or
update
or delete on transfer_history for each row
execute function record_audit_log ();

create table transfer_history_member (
    transfer_id uuid primary key references transfer(id) on delete restrict,
    history_id uuid not null references transfer_history(id) on delete cascade
);

create index on transfer_history_member (history_id);

create table transfer_history_ecb_rate (
    booked_on date primary key,
    observed_on date not null check (observed_on between booked_on - 7 and booked_on),
    rate numeric not null check (rate > 0)
);

grant select, insert, update on transfer_history, transfer_history_member to writer;
grant select, insert on transfer_history_ecb_rate to writer;

-- migrate:down
