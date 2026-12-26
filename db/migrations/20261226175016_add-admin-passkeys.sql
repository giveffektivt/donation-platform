-- migrate:up

create table giveffektivt.admin_passkey (
    id text primary key,
    subject text not null,
    public_key bytea not null,
    counter bigint not null check (counter >= 0),
    created_at timestamptz not null default now()
);

create index admin_passkey_subject_idx on giveffektivt.admin_passkey (subject);

create table giveffektivt.admin_passkey_enrollment (
    subject text primary key,
    token_hash bytea not null,
    expires_at timestamptz not null
);

create table giveffektivt.admin_passkey_challenge (
    login_id text primary key,
    challenge text not null,
    expires_at timestamptz not null,
    enrollment_hash bytea
);

create table giveffektivt.admin_passkey_session (
    token_hash bytea primary key,
    credential_id text not null references giveffektivt.admin_passkey (id) on delete cascade,
    expires_at timestamptz not null
);

create index admin_passkey_session_credential_idx on giveffektivt.admin_passkey_session (credential_id);

grant select, insert on giveffektivt.admin_passkey to writer;
grant update (counter) on giveffektivt.admin_passkey to writer;
grant select, delete on giveffektivt.admin_passkey_enrollment to writer;
grant select, insert, update, delete on giveffektivt.admin_passkey_challenge to writer;
grant select, insert, delete on giveffektivt.admin_passkey_session to writer;

-- migrate:down

