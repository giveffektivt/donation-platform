-- migrate:up

alter table giveffektivt.admin_passkey
    add column name text check (char_length(name) between 1 and 80),
    add column last_used_at timestamptz;

grant update (name, last_used_at), delete on giveffektivt.admin_passkey to writer;


-- migrate:down

