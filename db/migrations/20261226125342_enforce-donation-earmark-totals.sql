-- migrate:up

create or replace function giveffektivt.earmark_sum_check() returns trigger language plpgsql as $$
declare
    v_donation_ids uuid[];
    v_donation_id uuid;
    v_amount numeric;
    v_sum numeric;
begin
    if tg_table_name = 'donation' then
        v_donation_ids := array[new.id];
    elsif tg_op = 'INSERT' then
        v_donation_ids := array[new.donation_id];
    elsif tg_op = 'DELETE' then
        v_donation_ids := array[old.donation_id];
    else
        v_donation_ids := array[old.donation_id, new.donation_id];
    end if;

    for v_donation_id in
        select distinct id from unnest(v_donation_ids) as ids(id) order by id
    loop
        select amount into v_amount
        from giveffektivt.donation
        where id = v_donation_id
        for no key update;

        if not found then
            continue;
        end if;

        select coalesce(sum(amount), 0) into v_sum
        from giveffektivt.earmark
        where donation_id = v_donation_id;

        if v_sum <> v_amount then
            raise exception 'donation % earmarks must sum to donation amount %, got %', v_donation_id, v_amount, v_sum
                using errcode = '23514', constraint = tg_name;
        end if;
    end loop;

    return null;
end;
$$;

create constraint trigger earmark_sum_check
    after insert or update of id, amount on giveffektivt.donation
    deferrable initially deferred for each row
    execute function giveffektivt.earmark_sum_check();

-- migrate:down
