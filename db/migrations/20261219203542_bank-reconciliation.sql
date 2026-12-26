-- migrate:up
create table bank_transaction (
    id bigint generated always as identity primary key,
    booked date not null,
    value_date date not null,
    description text not null,
    amount numeric(16,2) not null,
    balance numeric(16,2) not null,
    occurrence integer not null,
    imported_at timestamptz not null default now(),
    kind text not null check (kind in ('bank','clearhaus','mobilepay','mobilepay_qr','ignored','external')),
    historical boolean not null default false,
    matched_at timestamptz,
    settlement text unique,
    fee numeric(16,2),
    problem text,
    sending_at timestamptz,
    sent_at timestamptz,
    matched_rule text,
    check (fee >= 0 or amount < 0),
    unique (booked, value_date, amount, balance, occurrence)
);
create index bank_chronology on bank_transaction (booked, id);
create index bank_unmatched on bank_transaction (kind, booked) where matched_at is null;
create table bank_rule (
    description text primary key,
    bank_msg text check (bank_msg ~ '^d-[0-9a-z]{4}$'),
    check (bank_msg is null or position('*' in description) = 0)
);
create table provider_payout (
    key text primary key,
    kind text not null check (kind in ('clearhaus','mobilepay')),
    paid date not null,
    amount numeric(16,2) not null check (amount > 0),
    reference text
);
create index provider_payout_amount on provider_payout (amount, paid);
alter table charge add column bank_transaction_id bigint references bank_transaction,
    add column received_at timestamptz,
    add constraint bank_receipt_complete check ((bank_transaction_id is null) = (received_at is null));
create index charge_bank_transaction on charge(bank_transaction_id) where bank_transaction_id is not null;
alter table transfer add column bank_transaction_id bigint references bank_transaction;
create index transfer_bank_transaction on transfer(bank_transaction_id) where bank_transaction_id is not null;
create index donation_bank_msg on donation ((gateway_metadata->>'bank_msg'), created_at desc) where method = 'Bank transfer';
create index charge_quickpay_reference on charge ((gateway_metadata->>'quickpay_id')) where gateway_metadata ? 'quickpay_id';
grant select, insert, update on bank_transaction to writer;
grant select, insert, delete on bank_rule to writer;
grant select, insert, update on provider_payout to writer;
grant usage on sequence bank_transaction_id_seq to writer;
drop table ops_budget cascade;

-- migrate:down
