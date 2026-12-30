\restrict dbmate

-- Dumped from database version 17.12 (Debian 17.12-1.pgdg13+1)
-- Dumped by pg_dump version 18.7

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: giveffektivt; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA giveffektivt;


--
-- Name: charge_status; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.charge_status AS ENUM (
    'created',
    'waiting',
    'charged',
    'refunded',
    'error'
);


--
-- Name: donation_frequency; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.donation_frequency AS ENUM (
    'once',
    'monthly',
    'yearly',
    'match'
);


--
-- Name: donation_recipient; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.donation_recipient AS ENUM (
    'medlemskab',
    'stor-velkendt-effekt',
    'smart-fordeling',
    'drift',
    'smart-fordeling-global',
    'smart-fordeling-dyr',
    'dyrevelfærd',
    'fødevareomstilling',
    'andet',
    'myggenet',
    'kontantoverførsler',
    'malariamedicin',
    'a-vitamin',
    'ormekur',
    'spædbørnsvacciner'
);


--
-- Name: emailed_status; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.emailed_status AS ENUM (
    'no',
    'attempted',
    'yes',
    'renew-no',
    'renew-attempted'
);


--
-- Name: gavebrev_status; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.gavebrev_status AS ENUM (
    'created',
    'rejected',
    'signed',
    'error'
);


--
-- Name: gavebrev_type; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.gavebrev_type AS ENUM (
    'percentage',
    'amount'
);


--
-- Name: payment_gateway; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.payment_gateway AS ENUM (
    'Quickpay',
    'Scanpay',
    'Bank transfer'
);


--
-- Name: payment_method; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.payment_method AS ENUM (
    'Credit card',
    'MobilePay',
    'Bank transfer'
);


--
-- Name: transfer_recipient; Type: TYPE; Schema: giveffektivt; Owner: -
--

CREATE TYPE giveffektivt.transfer_recipient AS ENUM (
    'GiveWell Top Charities Fund',
    'GiveWell All Grants Fund',
    'Against Malaria Foundation',
    'Malaria Consortium',
    'Helen Keller International',
    'New Incentives',
    'Give Directly',
    'SCI Foundation',
    'TaRL Africa',
    'Evidence Action',
    'Taimaka',
    'Lafiya',
    'Giv Effektivt',
    'Good Food Institute',
    'The Humane League'
);


--
-- Name: bank_matched_text(text, date, bigint); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.bank_matched_text(p_text text, p_day date, p_bank bigint) RETURNS TABLE(donor_id uuid, monthly_code text, last_booked date)
    LANGUAGE sql STABLE
    AS $$
    select min(d.donor_id::text)::uuid,
        case when count(distinct d.gateway_metadata->>'bank_msg') filter (where d.frequency = 'monthly') = 1
            then min(d.gateway_metadata->>'bank_msg') filter (where d.frequency = 'monthly') end,
        max(b.booked)
    from bank_transaction b join charge c on c.bank_transaction_id = b.id join donation d on d.id = c.donation_id
    where b.kind = 'bank' and b.matched_at is not null and b.amount > 0 and c.status = 'charged'
        and d.method = 'Bank transfer' and (b.booked, b.id) < (p_day, p_bank)
        and p_text not in ('', 'overførsel', 'overfoersel', 'overforsel', 'transfer')
        and lower(regexp_replace(btrim(b.description), '\s+', ' ', 'g')) = p_text
    having count(distinct d.donor_id) = 1;
$$;


--
-- Name: bank_month_paid(uuid, date); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.bank_month_paid(p_donation uuid, p_day date) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
    select exists (
        select from donation target join donation d on d.donor_id = target.donor_id
            and d.gateway_metadata->>'bank_msg' = target.gateway_metadata->>'bank_msg'
        join charge c on c.donation_id = d.id
        where target.id = p_donation and d.method = 'Bank transfer' and d.frequency = 'monthly' and c.status = 'charged'
            and c.created_at >= date_trunc('month', p_day::timestamp)
            and c.created_at < date_trunc('month', p_day::timestamp) + interval '1 month'
    );
$$;


--
-- Name: bank_monthly_start(bigint); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.bank_monthly_start(p_bank bigint) RETURNS TABLE(donation_id uuid, first_booked date)
    LANGUAGE sql STABLE
    AS $_$
    select d.id, prior.booked
    from bank_transaction b
    cross join lateral (select lower(regexp_replace(btrim(b.description), '\s+', ' ', 'g')) as description) t
    join lateral bank_matched_text(t.description, b.booked, b.id) h on true
    join lateral (
        select p.id, p.booked, p.amount from bank_transaction p
        where p.booked = h.last_booked and (p.booked, p.id) < (b.booked, b.id)
            and p.kind = 'bank' and p.amount > 0 and p.matched_at is not null
            and lower(regexp_replace(btrim(p.description), '\s+', ' ', 'g')) = t.description
            and exists (select from charge pc join donation pd on pd.id = pc.donation_id
                where pc.bank_transaction_id = p.id and pc.status = 'charged' and pd.method = 'Bank transfer')
        order by p.id desc limit 1
    ) prior on true
    join charge c on c.bank_transaction_id = prior.id and c.status = 'charged'
    join donation d on d.id = c.donation_id and d.donor_id = h.donor_id
    left join bank_rule r on r.description = t.description
    where b.id = p_bank and b.kind = 'bank' and b.matched_at is null and b.amount = prior.amount and b.amount = d.amount
        and b.booked - prior.booked between 20 and 45
        and date_trunc('month', b.booked::timestamp) <> date_trunc('month', prior.booked::timestamp)
        and length(t.description) >= 2 and position('*' in t.description) = 0
        and t.description !~ '^d-[0-9a-z]{4}'
        and d.method = 'Bank transfer' and d.frequency = 'once' and not d.cancelled
        and d.gateway_metadata->>'bank_msg' ~ '^d-[0-9a-z]{4}$'
        and (r.description is null or r.bank_msg = d.gateway_metadata->>'bank_msg')
        and not exists (select from charge other where other.id <> c.id
            and (other.bank_transaction_id = prior.id or other.donation_id = d.id))
        and not exists (select from donation other where other.method = 'Bank transfer' and other.id <> d.id
            and ((other.gateway_metadata->>'bank_msg' = d.gateway_metadata->>'bank_msg' and other.donor_id <> d.donor_id)
                or (other.donor_id = d.donor_id and other.frequency = 'monthly' and not other.cancelled)));
$_$;


--
-- Name: bank_previous_donation(uuid, date, bigint); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.bank_previous_donation(p_donor uuid, p_day date, p_bank bigint) RETURNS uuid
    LANGUAGE sql STABLE
    AS $$
    select d.id
    from donation d join charge c on c.donation_id = d.id join bank_transaction b on b.id = c.bank_transaction_id
    where d.donor_id = p_donor and d.method = 'Bank transfer' and c.status = 'charged'
        and b.kind = 'bank' and b.matched_at is not null and (b.booked, b.id) < (p_day, p_bank)
    order by b.booked desc, b.id desc, c.created_at desc, c.id desc limit 1;
$$;


--
-- Name: bank_scaled_earmarks(uuid, numeric); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.bank_scaled_earmarks(p_donation uuid, p_amount numeric) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
    with scaled as (
        select recipient, round(e.amount * p_amount / nullif(d.amount, 0), 2) as share
        from earmark e join donation d on d.id = e.donation_id where d.id = p_donation
    ), adjusted as (
        select recipient, share + case when row_number() over (order by share desc, recipient) = 1
            then p_amount - sum(share) over () else 0 end as amount from scaled
    )
    select jsonb_agg(jsonb_build_object('recipient', recipient, 'amount', amount) order by recipient)
        filter (where amount > 0) from adjusted having min(amount) >= 0;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: donation; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.donation (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    donor_id uuid NOT NULL,
    emailed giveffektivt.emailed_status DEFAULT 'no'::giveffektivt.emailed_status NOT NULL,
    amount numeric NOT NULL,
    frequency giveffektivt.donation_frequency NOT NULL,
    cancelled boolean DEFAULT false NOT NULL,
    method giveffektivt.payment_method NOT NULL,
    tax_deductible boolean NOT NULL,
    gateway giveffektivt.payment_gateway NOT NULL,
    gateway_metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    fundraiser_id uuid,
    message text,
    public_message_author boolean DEFAULT false NOT NULL,
    message_author text,
    referral_code text,
    subscription_confirmed_at timestamp with time zone
);


--
-- Name: change_donation(uuid, numeric, jsonb, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.change_donation(p_donation_id uuid, p_amount numeric DEFAULT NULL::numeric, p_earmarks jsonb DEFAULT NULL::jsonb, p_tin text DEFAULT NULL::text) RETURNS giveffektivt.donation
    LANGUAGE plpgsql
    AS $$
declare
    v_donor donor%rowtype;
    v_old_earmarks jsonb;
    v_old_donation donation%rowtype;
    v_new_donation donation%rowtype;
begin
    if p_amount is null and p_earmarks is null and p_tin is null then
        raise exception 'nothing to change, all arguments are null';
    end if;

    select * from donation where id = p_donation_id into v_old_donation;

    if v_old_donation.id is null then
        raise exception 'donation with ID % not found', p_donation_id;
    end if;

    if v_old_donation.frequency <> 'monthly' then
        raise exception 'donation with ID % is not monthly', p_donation_id;
    end if;

    if v_old_donation.cancelled then
        raise exception 'donation with ID % is cancelled', p_donation_id;
    end if;

    select * from donor where id = v_old_donation.donor_id into v_donor;

    select json_agg(json_build_object(
        'recipient', recipient,
        'amount', round(amount * coalesce(p_amount, v_old_donation.amount) / v_old_donation.amount)
    ))
    from earmark
    where donation_id = p_donation_id
    into v_old_earmarks;

    if p_earmarks is null then
        select sum((e->>'amount')::numeric)
        from jsonb_array_elements(v_old_earmarks) e
        into p_amount;
    end if;

    update donation set cancelled = true where id = p_donation_id;

    select * from register_donation(
        p_amount => coalesce(p_amount, v_old_donation.amount),
        p_frequency => v_old_donation.frequency,
        p_gateway => v_old_donation.gateway,
        p_method => v_old_donation.method,
        p_tax_deductible => v_old_donation.tax_deductible,
        p_fundraiser_id => v_old_donation.fundraiser_id,
        p_public_message_author => v_old_donation.public_message_author,
        p_message_author => v_old_donation.message_author,
        p_message => v_old_donation.message,
        p_earmarks => coalesce(p_earmarks, v_old_earmarks),
        p_email => v_donor.email,
        p_tin => coalesce(p_tin, v_donor.tin),
        p_name => v_donor.name,
        p_address => v_donor.address,
        p_postcode => v_donor.postcode,
        p_city => v_donor.city,
        p_country => v_donor.country,
        p_birthday => v_donor.birthday,
        p_emailed => v_old_donation.emailed
    ) into v_new_donation;

    update donation
    set gateway_metadata = v_old_donation.gateway_metadata,
        subscription_confirmed_at = v_old_donation.subscription_confirmed_at
    where id = v_new_donation.id
    returning * into v_new_donation;

    if v_old_donation.method != 'Bank transfer' then
        insert into charge (donation_id, status, created_at)
        select v_new_donation.id, 'created', next_created_at
        from (
            select max(created_at) + interval '1 month' as next_created_at
            from charge
            where donation_id = v_old_donation.id
        )
        where next_created_at is not null;
    end if;

    return v_new_donation;
end
$$;


--
-- Name: donor; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.donor (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text,
    email text NOT NULL,
    address text,
    postcode text,
    city text,
    tin text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    country text,
    birthday date
);


--
-- Name: change_donor_tax_unit(uuid, text, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.change_donor_tax_unit(p_donor_id uuid, p_new_name text, p_new_tin text) RETURNS giveffektivt.donor
    LANGUAGE plpgsql
    AS $$
declare
    v_old_donor donor%rowtype;
    v_new_donor donor%rowtype;
    v_year_start timestamptz := date_trunc('year', now());
    v_donation donation%rowtype;
    v_new_donation donation%rowtype;
    v_donation_has_historical_charges boolean;
    v_donation_has_recent_charges boolean;
begin
    update donor
    set name = p_new_name
    where id = p_donor_id
    returning * into v_old_donor;

    if not found then
        raise exception 'donor with ID % not found', p_donor_id;
    end if;

    if coalesce(v_old_donor.tin, '') = coalesce(p_new_tin, '') then
        return v_old_donor;
    end if;

    update donor
    set name = p_new_name
    where email = v_old_donor.email
      and coalesce(tin, '') = coalesce(p_new_tin, '')
    returning * into v_new_donor;

    if v_new_donor.id is null then
        insert into donor (email, tin, name, address, postcode, city, country, birthday, created_at)
        values (
            v_old_donor.email, p_new_tin, p_new_name,
            v_old_donor.address, v_old_donor.postcode, v_old_donor.city,
            v_old_donor.country, v_old_donor.birthday, v_old_donor.created_at
        )
        returning * into v_new_donor;
    end if;

    for v_donation in
        select *
        from donation
        where donor_id = p_donor_id
    loop
        if exists (
            select 1
            from earmark e
            where e.donation_id = v_donation.id
              and e.recipient = 'medlemskab'
        )
        and (
            not v_donation.cancelled
            or exists (
                select 1
                from charge c
                where c.donation_id = v_donation.id
                  and c.status in ('charged', 'waiting')
            )
        ) then
            continue;
        end if;

        select
            count(*) filter (where created_at < v_year_start) > 0,
            count(*) filter (where created_at >= v_year_start) > 0
        into v_donation_has_historical_charges, v_donation_has_recent_charges
        from charge
        where donation_id = v_donation.id;

        if not v_donation_has_historical_charges then
            update donation
            set donor_id = v_new_donor.id
            where id = v_donation.id;

            continue;
        end if;

        if not v_donation_has_recent_charges and (v_donation.frequency = 'once' or v_donation.cancelled) then
            continue;
        end if;

        insert into donation (
            donor_id, amount, frequency, gateway, method, tax_deductible,
            gateway_metadata, fundraiser_id, message,
            public_message_author, message_author, emailed, cancelled, created_at
        )
        values (
            v_new_donor.id, v_donation.amount, v_donation.frequency,
            v_donation.gateway, v_donation.method, v_donation.tax_deductible,
            v_donation.gateway_metadata, v_donation.fundraiser_id, v_donation.message,
            v_donation.public_message_author, v_donation.message_author,
            v_donation.emailed, v_donation.cancelled, v_donation.created_at
        )
        returning * into v_new_donation;

        insert into earmark (donation_id, recipient, amount)
        select v_new_donation.id, recipient, amount
        from earmark
        where donation_id = v_donation.id;

        update charge
        set donation_id = v_new_donation.id
        where donation_id = v_donation.id and created_at >= v_year_start;

        update donation
        set cancelled = true
        where id = v_donation.id;
    end loop;

    if not exists (select 1 from donation where donor_id = v_new_donor.id) and not exists (select 1 from gavebrev where donor_id = v_new_donor.id) then
        update survey
        set donor_id = v_old_donor.id
        where donor_id = v_new_donor.id;

        delete from donor where id = v_new_donor.id;
        v_new_donor := v_old_donor;
    end if;

    if v_new_donor.id <> p_donor_id and not exists (select 1 from donation where donor_id = p_donor_id) and not exists (select 1 from gavebrev where donor_id = p_donor_id) then
        update survey
        set donor_id = v_new_donor.id
        where donor_id = p_donor_id;

        delete from donor where id = p_donor_id;
    end if;

    if not exists (
        select 1 from donation
        where donor_id = v_new_donor.id
    ) then
        update donor
        set tin = p_new_tin
        where id = v_new_donor.id
        returning * into v_new_donor;

        return v_old_donor;
    end if;

    return v_new_donor;
end
$$;


--
-- Name: check_charge_transfer_allocation_total(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.check_charge_transfer_allocation_total() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
declare
    v_donation_id uuid := coalesce(new.donation_id, old.donation_id);
    v_earmark donation_recipient;
    v_conflict record;
begin
    if tg_table_name = 'earmark' then
        v_earmark := coalesce(new.recipient, old.recipient);
    else
        v_earmark := coalesce(new.earmark, old.earmark);
    end if;

    select ct.charge_id, sum(ct.amount) as allocated, e.amount as available
    into v_conflict
    from charge_transfer ct
    join earmark e on e.donation_id = ct.donation_id and e.recipient = ct.earmark
    where ct.donation_id = v_donation_id and ct.earmark = v_earmark
    group by ct.charge_id, e.amount
    having sum(ct.amount) > e.amount
    limit 1;

    if found then
        raise exception 'Transfer allocations for charge %, earmark % exceed earmark amount %: allocated %',
            v_conflict.charge_id, v_earmark, v_conflict.available, v_conflict.allocated
            using errcode = '23514', constraint = 'charge_transfer_allocation_total';
    end if;

    return null;
end
$$;


--
-- Name: confirm_subscription_from_capture(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.confirm_subscription_from_capture() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
    if new.status = 'charged' then
        update donation
        set subscription_confirmed_at = new.created_at
        where id = new.donation_id
            and subscription_confirmed_at is null
            and gateway in ('Quickpay', 'Scanpay')
            and frequency in ('monthly', 'yearly');
    end if;
    return new;
end
$$;


--
-- Name: copy_donation(uuid, numeric, giveffektivt.donation_frequency, jsonb, giveffektivt.payment_gateway, giveffektivt.payment_method, boolean, jsonb, uuid, boolean, text, text, giveffektivt.emailed_status, boolean, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.copy_donation(p_donation_id uuid, p_amount numeric DEFAULT NULL::numeric, p_frequency giveffektivt.donation_frequency DEFAULT NULL::giveffektivt.donation_frequency, p_earmarks jsonb DEFAULT NULL::jsonb, p_gateway giveffektivt.payment_gateway DEFAULT NULL::giveffektivt.payment_gateway, p_method giveffektivt.payment_method DEFAULT NULL::giveffektivt.payment_method, p_tax_deductible boolean DEFAULT NULL::boolean, p_gateway_metadata jsonb DEFAULT NULL::jsonb, p_fundraiser_id uuid DEFAULT NULL::uuid, p_public_message_author boolean DEFAULT NULL::boolean, p_message_author text DEFAULT NULL::text, p_message text DEFAULT NULL::text, p_emailed giveffektivt.emailed_status DEFAULT NULL::giveffektivt.emailed_status, p_cancelled boolean DEFAULT NULL::boolean, p_referral_code text DEFAULT NULL::text) RETURNS giveffektivt.donation
    LANGUAGE plpgsql
    AS $$
declare
    v_source donation%rowtype;
    v_donor donor%rowtype;
    v_copy donation%rowtype;
    v_amount numeric;
    v_gateway payment_gateway;
    v_metadata jsonb;
    v_earmarks jsonb;
begin
    select * into v_source from donation where id = p_donation_id;

    if not found then
        raise exception 'donation with ID % not found', p_donation_id;
    end if;

    select * into v_donor from donor where id = v_source.donor_id;
    v_amount := coalesce(p_amount, v_source.amount);
    v_gateway := coalesce(p_gateway, v_source.gateway);

    if v_amount <= 0 then
        raise exception 'donation amount must be > 0';
    end if;

    if p_earmarks is not null then
        v_earmarks := p_earmarks;
    elsif v_amount = v_source.amount then
        select jsonb_agg(jsonb_build_object('recipient', recipient, 'amount', amount))
        into v_earmarks
        from earmark where donation_id = p_donation_id;
    else
        select jsonb_agg(jsonb_build_object(
            'recipient', recipient,
            'amount', scaled_amount + case when position = 1 then v_amount - total else 0 end
        )) into v_earmarks
        from (
            select recipient, scaled_amount,
                row_number() over (order by scaled_amount desc, recipient) as position,
                sum(scaled_amount) over () as total
            from (
                select recipient, round(amount * v_amount / nullif(v_source.amount, 0), 2) as scaled_amount
                from earmark where donation_id = p_donation_id
            ) scaled
        ) adjusted;
    end if;

    if v_earmarks is null or jsonb_typeof(v_earmarks) <> 'array' then
        raise exception 'earmarks must be a non-empty JSON array of {recipient, amount}';
    end if;

    select * into v_copy from register_donation(
        p_amount => v_amount,
        p_frequency => coalesce(p_frequency, v_source.frequency),
        p_gateway => v_gateway,
        p_method => coalesce(p_method, v_source.method),
        p_tax_deductible => coalesce(p_tax_deductible, v_source.tax_deductible),
        p_earmarks => v_earmarks,
        p_email => v_donor.email,
        p_tin => v_donor.tin,
        p_name => v_donor.name,
        p_fundraiser_id => coalesce(p_fundraiser_id, v_source.fundraiser_id),
        p_public_message_author => coalesce(p_public_message_author, v_source.public_message_author),
        p_message_author => coalesce(p_message_author, v_source.message_author),
        p_message => coalesce(p_message, v_source.message),
        p_address => v_donor.address,
        p_postcode => v_donor.postcode,
        p_city => v_donor.city,
        p_country => v_donor.country,
        p_birthday => v_donor.birthday,
        p_emailed => coalesce(p_emailed, v_source.emailed),
        p_referral_code => coalesce(p_referral_code, v_source.referral_code)
    );

    v_metadata := coalesce(p_gateway_metadata,
        case when v_gateway = v_source.gateway then v_source.gateway_metadata else v_copy.gateway_metadata end);

    update donation
    set donor_id = v_source.donor_id,
        gateway_metadata = v_metadata,
        subscription_confirmed_at = case
            when v_gateway = v_source.gateway
                and v_metadata = v_source.gateway_metadata
                and v_copy.frequency in ('monthly', 'yearly')
            then v_source.subscription_confirmed_at
            else null
        end,
        cancelled = coalesce(p_cancelled, v_source.cancelled)
    where id = v_copy.id
    returning * into v_copy;

    return v_copy;
end
$$;


--
-- Name: earmark_sum_check(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.earmark_sum_check() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: gavebrev_promised_amount(giveffektivt.gavebrev_type, numeric, numeric, numeric, numeric, numeric); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.gavebrev_promised_amount(p_type giveffektivt.gavebrev_type, p_rate_or_amount numeric, p_minimum numeric, p_upper_rate numeric, p_tier_threshold numeric, p_income numeric) RETURNS numeric
    LANGUAGE sql IMMUTABLE
    AS $$
    select case
        when p_type = 'amount' and coalesce(p_minimum, 0) <= 0 then p_rate_or_amount
        when p_income is null then null
        when p_type = 'amount' then greatest(0, (p_income > 0 and p_income >= p_minimum)::int * p_rate_or_amount)
        when p_upper_rate is null then greatest(0, p_income - coalesce(p_minimum, 0)) * p_rate_or_amount / 100
        when p_tier_threshold is null or p_tier_threshold < coalesce(p_minimum, 0) then null
        else greatest(0, least(p_income, p_tier_threshold) - coalesce(p_minimum, 0)) * p_rate_or_amount / 100
            + greatest(0, p_income - p_tier_threshold) * p_upper_rate / 100
    end
$$;


--
-- Name: gavebrev_tax_year_result(numeric, numeric, numeric, numeric, numeric, numeric, boolean); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.gavebrev_tax_year_result(p_expected numeric, p_actual numeric, p_income numeric, p_limit_normal numeric, p_max_deduction numeric, p_previous_balance numeric, p_has_previous boolean) RETURNS TABLE(can_be_reported_this_year numeric, non_gavebrev_total numeric, gavebrev_total numeric, aconto_debt numeric)
    LANGUAGE sql IMMUTABLE
    AS $$
    select
        a.reportable,
        c.non_gavebrev,
        b.gavebrev,
        case
            when not p_has_previous then p_actual - p_expected - c.non_gavebrev
            when b.gavebrev = 0 and p_previous_balance > 0 then 0
            else a.available - p_expected - c.non_gavebrev + least(0, p_previous_balance)
        end
    from lateral (
        select
            case when p_has_previous then greatest(0, p_expected - least(0, p_previous_balance)) else p_expected end as reportable,
            case when p_has_previous then p_actual + greatest(0, p_previous_balance) else p_actual end as available
    ) a
    cross join lateral (
        select
            round(least(p_income * 0.15, least(a.reportable, a.available))) as gavebrev,
            least(a.reportable, a.available) as uncapped
    ) b
    cross join lateral (
        select least(coalesce(least(p_max_deduction, p_limit_normal), 0), greatest(0, a.available - b.uncapped)) as non_gavebrev
    ) c
$$;


--
-- Name: gen_random_string(integer, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.gen_random_string(length integer, chars text) RETURNS text
    LANGUAGE plpgsql STRICT
    AS $$
declare
    output text = '';
    i int4;
    pos int4;
begin
    for i in 1..length loop
        pos := 1 + cast(random() * (length(chars) - 1) as int4);
        output := output || substr(chars, pos, 1);
    end loop;
    return output;
end
$$;


--
-- Name: gen_short_id(text, text, text, integer, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.gen_short_id(table_name text, column_name text, prefix text DEFAULT ''::text, min_length integer DEFAULT 4, chars text DEFAULT '23456789abcdefghjkmnpqrstuvwxyz'::text) RETURNS text
    LANGUAGE plpgsql STRICT
    AS $_$
declare
    random_id text;
    temp text;
    current_len int4 := min_length;
    sql text;
    advisory_1 int4 := hashtext(format('%I:%I', table_name, column_name));
    advisory_2 int4;
    advisory_ok bool;
begin
    sql := format('select %s from giveffektivt.%I where %s = $1', column_name, table_name, column_name);
    loop
        random_id := prefix || gen_random_string(current_len, chars);
        advisory_2 := hashtext(random_id);
        advisory_ok := pg_try_advisory_xact_lock(advisory_1, advisory_2);
        if advisory_ok then
            execute sql into temp
            using random_id;
            exit
            when temp is null;
        end if;
            current_len := current_len + 1;
        end loop;
        return random_id;
end
$_$;


--
-- Name: general_assembly_invitations(timestamp with time zone); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.general_assembly_invitations(meeting_time timestamp with time zone) RETURNS TABLE(email text, first_names text, can_vote text, voting_codes text)
    LANGUAGE plpgsql
    AS $$
begin return query
with
    members_within_last_2_years as (
        select
            min(m.email) as email,
            min(m.name) as name,
            min(m.charged_at) as min_charged_at,
            max(m.charged_at) as max_charged_at
        from
            charged_memberships m
        where
            m.charged_at >= meeting_time - interval '2 years'
        group by
            m.tin
    ),
    participants as (
        select
            a.email,
            a.name,
            a.min_charged_at,
            a.max_charged_at,
            case
                when a.max_charged_at between meeting_time - interval '1 year' and meeting_time - interval '3 months' then 'Yes'
                when meeting_time - interval '3 months' between a.min_charged_at and a.max_charged_at  then 'Yes'
                when a.max_charged_at between greatest(now() - interval '1 year', meeting_time - interval '1 year 3 months') and meeting_time - interval '1 year' then 'Maybe'
                else 'No'
            end as can_vote
        from
            members_within_last_2_years a
        where
            a.max_charged_at >= now() - interval '1 year'
    ),
    invitations as (
        select
            a.email,
            string_agg(split_part(a.name, ' ', 1), ', ') as first_names,
            string_agg(split_part(a.can_vote, ' ', 1), ', ') as can_vote,
            string_agg(to_char(a.min_charged_at, 'yyyy-mm-dd'), ', ') as min_charged_at,
            string_agg(to_char(a.max_charged_at, 'yyyy-mm-dd'), ', ') as max_charged_at,
            count(
                case
                    when a.can_vote != 'No' then 1
                end
            ) as votes
        from
            participants a
        group by
            a.email
    ),
    invitations_ordered as (
        select
            *,
            coalesce(
                sum(a.votes) over (
                    order by
                        a.votes desc,
                        a.email rows between unbounded preceding
                        and 1 preceding
                ),
                0
            ) as start_offset
        from
            invitations a
        order by
            a.votes desc,
            a.email
    ),
    voting_codes as (
        select
            a.code,
            row_number() over () as rn
        from
            general_assembly_voting_code a
    ),
    data as (
        select
            *,
            (
                select
                    string_agg(
                        coalesce(c.code, 'missing'),
                        ', '
                        order by
                            gs
                    )
                from
                    generate_series(1, p.votes) as gs
                    left join voting_codes c on c.rn = p.start_offset + gs
            ) as voting_codes
        from
            invitations_ordered p
    )
select
    a.email,
    a.first_names,
    a.can_vote,
    a.voting_codes
from
    data a;
end
$$;


--
-- Name: initialize_company_receipt_status(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.initialize_company_receipt_status() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $_$
begin
    if exists (
        select 1 from giveffektivt.donation d join giveffektivt.donor p on p.id = d.donor_id
        where d.id = new.donation_id and p.tin ~ '^[1-9][0-9]{7}$'
    ) then
        new.company_receipt_status := 'pending';
    end if;
    return new;
end;
$_$;


--
-- Name: match_bank_payment(bigint, text, text, boolean, text, uuid, boolean); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.match_bank_payment(p_id bigint, p_msg text, p_rule text DEFAULT NULL::text, p_link_only boolean DEFAULT false, p_action text DEFAULT 'auto'::text, p_target uuid DEFAULT NULL::uuid, p_remember_text boolean DEFAULT false) RETURNS boolean
    LANGUAGE plpgsql
    AS $_$
declare
    b bank_transaction%rowtype;
    d donation%rowtype;
    payments uuid[];
    last_paid date;
    source_id uuid;
    allocation jsonb;
    sender_text text;
    prefix text := case when p_rule is null then format('Koden %s kunne ikke bruges', p_msg)
        else format('Reglen «%s» → %s kunne ikke bruges', p_rule, p_msg) end;
begin
    select * into b from bank_transaction where id = p_id and kind = 'bank'
        and matched_at is null and amount > 0 for update;
    if not found or p_msg is null or p_msg !~ '^d-[0-9a-z]{4}$' then return false; end if;

    if p_action = 'auto' then
        select array[c.id] into payments from charge c join donation s on s.id = c.donation_id
        where s.method = 'Bank transfer' and s.gateway_metadata->>'bank_msg' = p_msg
            and s.amount = b.amount and c.status = 'charged'
            and c.bank_transaction_id is null
            and c.created_at::date between b.booked - 3 and b.booked
        order by b.booked - c.created_at::date, c.created_at desc, c.id limit 1 for update of c;

        if payments is null then
            select array_agg(c.id) into payments from charge c join donation s on s.id = c.donation_id
            where s.method = 'Bank transfer' and s.gateway_metadata->>'bank_msg' = p_msg and c.status = 'charged'
                and c.bank_transaction_id is null and c.created_at::date = b.booked
            having count(*) > 1 and sum(s.amount) = b.amount;
        end if;
    end if;
    if payments is null then
        if p_link_only then return false; end if;
        select * into d from donation where method = 'Bank transfer' and gateway_metadata->>'bank_msg' = p_msg
            and (p_action <> 'start_monthly' or id = p_target)
        order by (frequency = 'monthly' and not cancelled) desc, created_at desc, cancelled, id limit 1 for update;
        if not found then
            return refuse_bank_payment(p_id, prefix || ': der findes ingen bankoverførsel med koden.');
        end if;
        if p_target is not null and p_target <> d.id then
            return refuse_bank_payment(p_id, prefix || ': donationen er ændret. Vælg den igen.');
        end if;
        if d.frequency not in ('monthly','once') then
            return refuse_bank_payment(p_id, prefix || format(': donationen har frekvensen %s.', d.frequency));
        end if;
        if exists (select from donation s where s.method = 'Bank transfer' and s.gateway_metadata->>'bank_msg' = p_msg
            and s.donor_id <> d.donor_id) then
            return refuse_bank_payment(p_id, prefix || ': koden bruges af flere donorer.');
        end if;
        if exists (select from donation s where s.method = 'Bank transfer' and s.gateway_metadata->>'bank_msg' = p_msg
            and s.id <> d.id and not s.cancelled and s.frequency = 'monthly') then
            return refuse_bank_payment(p_id, prefix || ': koden har flere aktive månedlige donationer.');
        end if;

        select max(c.created_at)::date into last_paid from charge c where donation_id = d.id and status = 'charged';
        if exists (
            select from charge c join donation s on s.id = c.donation_id
            where s.method = 'Bank transfer' and s.gateway_metadata->>'bank_msg' = p_msg
                and c.created_at::date = b.booked and c.status = 'charged'
                and c.bank_transaction_id is null
        ) then
            return refuse_bank_payment(p_id, prefix || ': der findes allerede en betaling fra bogføringsdagen med et andet beløb, som ikke er knyttet til en postering.');
        end if;
        if p_action = 'auto' then
            if d.frequency = 'monthly' and not d.cancelled and d.amount = b.amount
                and not bank_month_paid(d.id, b.booked)
                and coalesce(last_paid, d.created_at::date) + interval '3 months' > b.booked
                and coalesce((d.gateway_metadata->>'afstem_monthly_from')::date <= b.booked, true) then
                p_action := 'monthly';
            elsif d.frequency = 'once' and not d.cancelled and last_paid is null and d.amount = b.amount then
                p_action := 'new';
            else
                update bank_transaction set problem = null where id = b.id and problem is not null;
                return false;
            end if;
        end if;

        case p_action
        when 'new' then
            if d.cancelled or last_paid is not null or d.amount <> b.amount
                or (d.frequency = 'monthly' and bank_month_paid(d.id, b.booked)) then
                return refuse_bank_payment(p_id, prefix || ': der er ingen ny donation, der passer til beløbet.');
            end if;
        when 'monthly', 'change' then
            if d.frequency <> 'monthly' or d.cancelled or bank_month_paid(d.id, b.booked) then
                return refuse_bank_payment(p_id, prefix || ': der er ingen aktiv, ubetalt månedsdonation for måneden.');
            end if;
            if p_action = 'monthly' and d.amount <> b.amount then
                return refuse_bank_payment(p_id, prefix || ': beløbet svarer ikke til det månedlige beløb.');
            end if;
            if p_action = 'change' then
                if d.amount = b.amount or last_paid > b.booked then
                    return refuse_bank_payment(p_id, prefix || ': det månedlige beløb kan ikke ændres for denne postering.');
                end if;
                allocation := bank_scaled_earmarks(d.id, b.amount);
                if allocation is null then
                    return refuse_bank_payment(p_id, prefix || ': donationens fordeling kunne ikke skaleres til det nye beløb.');
                end if;
                select * into d from change_donation(d.id, p_amount => b.amount, p_earmarks => allocation);
                update donation set emailed = 'yes' where id = d.id;
            end if;
        when 'start_monthly' then
            if not exists (select from bank_monthly_start(b.id) s where s.donation_id = d.id) then
                return refuse_bank_payment(p_id, prefix || ': posteringerne kan ikke samles som en månedlig donation.');
            end if;
            if p_remember_text then
                sender_text := lower(regexp_replace(btrim(b.description), '\s+', ' ', 'g'));
                insert into bank_rule(description, bank_msg) values (sender_text, p_msg) on conflict do nothing;
                if not exists (select from bank_rule where description = sender_text and bank_msg = p_msg) then
                    return refuse_bank_payment(p_id, prefix || ': teksten er allerede gemt som en anden regel.');
                end if;
            end if;
            update donation set frequency = 'monthly',
                gateway_metadata = gateway_metadata || jsonb_build_object('afstem_monthly_from', b.booked)
            where id = d.id;
        when 'once' then
            source_id := bank_previous_donation(d.donor_id, b.booked, b.id);
            allocation := bank_scaled_earmarks(source_id, b.amount);
            if allocation is null then
                return refuse_bank_payment(p_id, prefix || ': der er ingen tidligere afstemt donation med en fordeling, der kan genbruges.');
            end if;
            if jsonb_array_length(allocation) > 1 and allocation @> '[{"recipient":"medlemskab"}]' then
                return refuse_bank_payment(p_id, prefix || ': medlemskab kan ikke kombineres med en anden fordeling.');
            end if;
            insert into donation(donor_id, amount, frequency, gateway, method, tax_deductible, gateway_metadata, emailed)
            select s.donor_id, b.amount, 'once', 'Bank transfer', 'Bank transfer', s.tax_deductible,
                jsonb_build_object('bank_msg', p_msg), 'yes'
            from donation s where s.id = source_id returning * into d;
            insert into earmark(donation_id, recipient, amount)
            select d.id, e.recipient, e.amount
            from jsonb_to_recordset(allocation) e(recipient donation_recipient, amount numeric);
        else
            return false;
        end case;
        insert into charge(donation_id, status, created_at) values (d.id,'charged',b.booked) returning array[id] into payments;
    end if;
    update charge set bank_transaction_id = b.id, received_at = b.booked where id = any(payments);
    update bank_transaction set matched_at = now(), fee = 0, problem = null, matched_rule = p_rule where id = b.id;
    return true;
end
$_$;


--
-- Name: match_bank_transfer(bigint, uuid[], numeric); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.match_bank_transfer(p_id bigint, p_transfers uuid[] DEFAULT NULL::uuid[], p_fee_max numeric DEFAULT 0) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
    b bank_transaction%rowtype;
    chosen uuid[];
    total numeric;
begin
    select * into b from bank_transaction where id = p_id and kind = 'bank'
        and matched_at is null and amount < 0 for update;
    if not found then return false; end if;
    with candidates as (
        select t.id, t.recipient, t.created_at::date as day,
            coalesce((select sum(ct.amount) from charge_transfer ct where ct.transfer_id = t.id), 0) as amount
        from transfer t where t.created_at <= now() and t.bank_transaction_id is null
    ), options as (
        select array[id] as ids, -b.amount - amount as fee, abs(day - b.booked) as distance
        from candidates where day between b.booked - 14 and b.booked + 3
            and amount between -b.amount - p_fee_max and -b.amount
        union
        select array_agg(id order by id), -b.amount - sum(amount), abs(day - b.booked)
        from candidates where day between b.booked - 14 and b.booked + 3 group by day, recipient
        having sum(amount) between -b.amount - p_fee_max and -b.amount
        union
        select array_agg(id order by id), -b.amount - sum(amount), abs(day - b.booked)
        from candidates where day between b.booked - 14 and b.booked + 3 group by day
        having sum(amount) between -b.amount - p_fee_max and -b.amount
    ), preferred as (
        select * from options where fee = 0 or not exists (select from options where fee = 0)
    ), nearest as (
        select * from preferred where distance = (select min(distance) from preferred)
    )
    select case when p_transfers is null then
            (select ids from nearest where (select count(*) from nearest) = 1)
        when cardinality(p_transfers) > 0 and
            (select count(*) from candidates where id = any(p_transfers)) = cardinality(p_transfers) then p_transfers
        end
    into chosen;
    if chosen is null then return false; end if;
    select coalesce(sum(amount), 0) into total from charge_transfer where transfer_id = any(chosen);
    update transfer set bank_transaction_id = b.id where id = any(chosen);
    update bank_transaction set matched_at = now(), fee = -b.amount - total, problem = null where id = b.id;
    return true;
end
$$;


--
-- Name: one_edit_apart(text, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.one_edit_apart(a text, b text) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    AS $$
    select case
        when a = b then true
        when length(a) = length(b) then
            (select count(*) from generate_series(1, length(a)) i where substr(a, i, 1) <> substr(b, i, 1)) = 1
        when abs(length(a) - length(b)) = 1 then exists (
            select from generate_series(1, greatest(length(a), length(b))) i
            where overlay(case when length(a) > length(b) then a else b end placing '' from i for 1)
                = case when length(a) > length(b) then b else a end)
        else false
    end
$$;


--
-- Name: prepare_charge_transfer_allocation(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.prepare_charge_transfer_allocation() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
declare
    v_key record;
    v_amount numeric;
begin
    for v_key in
        select distinct donation_id, earmark
        from (
            values
                (case when tg_op <> 'INSERT' then old.donation_id end,
                 case when tg_op <> 'INSERT' then old.earmark end),
                (case when tg_op <> 'DELETE' then new.donation_id end,
                 case when tg_op <> 'DELETE' then new.earmark end)
        ) keys(donation_id, earmark)
        where donation_id is not null
        order by donation_id, earmark
    loop
        update earmark
        set amount = amount
        where donation_id = v_key.donation_id
            and recipient = v_key.earmark
        returning amount into v_amount;

        if tg_op = 'INSERT' and new.amount is null
            and new.donation_id = v_key.donation_id and new.earmark = v_key.earmark then
            new.amount := v_amount;
        end if;
    end loop;

    return case when tg_op = 'DELETE' then old else new end;
end
$$;


--
-- Name: record_audit_log(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.record_audit_log() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if tg_op = 'UPDATE' and
    (to_jsonb(new) - 'updated_at') is not distinct from (to_jsonb(old) - 'updated_at')
  then
    return new;
  end if;

  insert into audit_log(table_name, operation, data)
  values (
    tg_table_name,
    tg_op,
    case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end
  );

  return case when tg_op = 'DELETE' then old else new end;
end;
$$;


--
-- Name: recreate_failed_recurring_donation(uuid); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.recreate_failed_recurring_donation(p_donation_id uuid) RETURNS giveffektivt.donation
    LANGUAGE plpgsql
    AS $$
declare
    v_donor donor%rowtype;
    v_old_earmarks jsonb;
    v_old_donation donation%rowtype;
    v_new_donation donation%rowtype;
begin
    select * from donation where id = p_donation_id into v_old_donation;

    if v_old_donation.id is null then
        raise exception 'recurring donation with ID % not found', p_donation_id;
    end if;

    select * from donor where id = v_old_donation.donor_id into v_donor;

    select json_agg(json_build_object('recipient', recipient, 'amount', amount))
    from earmark
    where donation_id = p_donation_id
    into v_old_earmarks;

    update donation set cancelled = true where id = p_donation_id;

    select * from register_donation(
        p_amount => v_old_donation.amount,
        p_frequency => v_old_donation.frequency,
        p_gateway => 'Quickpay'::payment_gateway,
        p_method => 'Credit card'::payment_method,
        p_tax_deductible => v_old_donation.tax_deductible,
        p_fundraiser_id => v_old_donation.fundraiser_id,
        p_public_message_author => v_old_donation.public_message_author,
        p_message_author => v_old_donation.message_author,
        p_message => v_old_donation.message,
        p_earmarks => v_old_earmarks,
        p_email => v_donor.email,
        p_tin => v_donor.tin,
        p_name => v_donor.name,
        p_address => v_donor.address,
        p_postcode => v_donor.postcode,
        p_city => v_donor.city,
        p_country => v_donor.country,
        p_birthday => v_donor.birthday,
        p_emailed => 'renew-no'
    ) into v_new_donation;

    return v_new_donation;
end
$$;


--
-- Name: refuse_bank_payment(bigint, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.refuse_bank_payment(p_id bigint, p_reason text) RETURNS boolean
    LANGUAGE sql
    AS $$
    update bank_transaction set problem = p_reason where id = p_id;
    select false;
$$;


--
-- Name: register_donation(numeric, giveffektivt.donation_frequency, giveffektivt.payment_gateway, giveffektivt.payment_method, boolean, jsonb, text, text, text, uuid, boolean, text, text, text, text, text, text, date, giveffektivt.emailed_status, text); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.register_donation(p_amount numeric, p_frequency giveffektivt.donation_frequency, p_gateway giveffektivt.payment_gateway, p_method giveffektivt.payment_method, p_tax_deductible boolean, p_earmarks jsonb, p_email text, p_tin text DEFAULT NULL::text, p_name text DEFAULT NULL::text, p_fundraiser_id uuid DEFAULT NULL::uuid, p_public_message_author boolean DEFAULT NULL::boolean, p_message_author text DEFAULT NULL::text, p_message text DEFAULT NULL::text, p_address text DEFAULT NULL::text, p_postcode text DEFAULT NULL::text, p_city text DEFAULT NULL::text, p_country text DEFAULT NULL::text, p_birthday date DEFAULT NULL::date, p_emailed giveffektivt.emailed_status DEFAULT 'no'::giveffektivt.emailed_status, p_referral_code text DEFAULT NULL::text) RETURNS giveffektivt.donation
    LANGUAGE plpgsql
    AS $$
declare
    v_donor donor%rowtype;
    v_donation donation%rowtype;
    v_total numeric;
    v_dup text;
    v_has_nonpos boolean;
    v_membership_present boolean;
    v_gateway_metadata jsonb;
begin
    if p_tax_deductible and p_tin is null then
        raise exception 'tax-deductible donation requires tin';
    end if;

    if jsonb_typeof(p_earmarks) <> 'array' or jsonb_array_length(p_earmarks) = 0 then
        raise exception 'earmarks must be a non-empty JSON array of {recipient, amount}';
    end if;

    select exists(
        select 1 from jsonb_array_elements(p_earmarks) e
        where e->>'recipient' = 'medlemskab'
    ) into v_membership_present;

    if jsonb_array_length(p_earmarks) > 1 and v_membership_present then
        raise exception 'including membership with another earmark is not supported yet';
    end if;

    select coalesce(sum((e->>'amount')::numeric),0) into v_total
    from jsonb_array_elements(p_earmarks) e;

    if v_total <> p_amount then
        raise exception 'sum of earmark amounts must equal donation amount %, got %', p_amount, v_total;
    end if;

    select exists(
        select 1
        from jsonb_array_elements(p_earmarks) e
        where (e->>'amount')::numeric <= 0
    ) into v_has_nonpos;

    if v_has_nonpos then
        raise exception 'all earmark amounts must be > 0';
    end if;

    select r into v_dup
    from (
        select (e->>'recipient') as r, count(*) as c
        from jsonb_array_elements(p_earmarks) e
        group by 1
        having count(*) > 1
    ) d
    limit 1;

    if v_dup is not null then
        raise exception 'duplicate earmark %', v_dup;
    end if;

    if p_gateway = 'Quickpay' then
        v_gateway_metadata := format('{"quickpay_order": "%s"}', gen_short_id('donation', 'gateway_metadata->>''quickpay_order''', 'd-'))::jsonb;
    elsif p_gateway = 'Bank transfer' then
        v_gateway_metadata := format('{"bank_msg": "%s"}', gen_short_id('donation', 'gateway_metadata->>''bank_msg''', 'd-'))::jsonb;
    else
        raise exception 'unsupported gateway: %', p_gateway;
    end if;

    insert into donor(email, tin, name, address, postcode, city, country, birthday)
    values (lower(trim(p_email)), p_tin, p_name, p_address, p_postcode, p_city, p_country, p_birthday)
    on conflict (email, coalesce(tin,'')) do update
    set
        name     = coalesce(excluded.name, donor.name),
        address  = coalesce(excluded.address, donor.address),
        postcode = coalesce(excluded.postcode, donor.postcode),
        city     = coalesce(excluded.city, donor.city),
        country  = coalesce(excluded.country, donor.country),
        birthday = coalesce(excluded.birthday, donor.birthday)
    returning * into v_donor;

    insert into donation (donor_id, amount, frequency, gateway, method, tax_deductible, fundraiser_id, public_message_author, message_author, message, gateway_metadata, emailed, referral_code)
    values (
        v_donor.id,
        p_amount,
        p_frequency,
        p_gateway,
        p_method,
        p_tax_deductible,
        p_fundraiser_id,
        coalesce(p_public_message_author, false),
        p_message_author,
        p_message,
        v_gateway_metadata,
        p_emailed,
        p_referral_code
    )
    returning * into v_donation;

    insert into earmark (donation_id, recipient, amount)
    select v_donation.id, (e->>'recipient')::donation_recipient, (e->>'amount')::numeric
    from jsonb_array_elements(p_earmarks) e;

    return v_donation;
end
$$;


--
-- Name: gavebrev; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.gavebrev (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    donor_id uuid NOT NULL,
    status giveffektivt.gavebrev_status NOT NULL,
    type giveffektivt.gavebrev_type NOT NULL,
    amount numeric NOT NULL,
    minimal_income numeric,
    started_at timestamp with time zone NOT NULL,
    stopped_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    shared_skat_access_at timestamp with time zone,
    percentage_above_threshold numeric,
    CONSTRAINT gavebrev_percentage_above_threshold_check CHECK (((percentage_above_threshold IS NULL) OR ((type = 'percentage'::giveffektivt.gavebrev_type) AND (percentage_above_threshold > (0)::numeric) AND (percentage_above_threshold <= (100)::numeric))))
);


--
-- Name: register_gavebrev(text, text, text, giveffektivt.gavebrev_type, numeric, numeric, numeric, date, date); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.register_gavebrev(p_name text, p_email text, p_tin text, p_type giveffektivt.gavebrev_type, p_amount numeric, p_minimal_income numeric, p_percentage_above_threshold numeric, p_started_at date, p_stopped_at date) RETURNS giveffektivt.gavebrev
    LANGUAGE plpgsql
    AS $$
declare
    v_donor donor%rowtype;
    v_gavebrev gavebrev%rowtype;
begin
    insert into donor(email, tin, name)
    values (lower(trim(p_email)), p_tin, p_name)
    on conflict (email, coalesce(tin,'')) do update
    set name = coalesce(excluded.name, donor.name)
    returning * into v_donor;

    insert into gavebrev(donor_id, status, type, amount, minimal_income, percentage_above_threshold, started_at, stopped_at)
    values (v_donor.id, 'created', p_type, p_amount, p_minimal_income, p_percentage_above_threshold, p_started_at, p_stopped_at)
    returning * into v_gavebrev;

    return v_gavebrev;
end
$$;


--
-- Name: set_transfer_default_unit(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.set_transfer_default_unit() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
    if new.unit is null then
        new.unit := case new.recipient
            when 'Against Malaria Foundation' then 'Antimalaria myggenet'
            when 'Malaria Consortium' then 'Malariabehandlinger'
            when 'Helen Keller International' then 'A-vitamintilskud'
            when 'New Incentives' then 'Vaccinationsprogrammer'
            when 'Give Directly' then 'Dollars'
            when 'SCI Foundation' then 'Ormekure'
            when 'TaRL Africa' then 'Børn med målrettet undervisning'
            when 'Taimaka' then 'Børn behandlet for akut underernæring'
            when 'Lafiya' then 'Par-år med præventionsbeskyttelse'
        end;
    end if;
    return new;
end
$$;


--
-- Name: trigger_update_timestamp(); Type: FUNCTION; Schema: giveffektivt; Owner: -
--

CREATE FUNCTION giveffektivt.trigger_update_timestamp() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
    new.updated_at = now();
    return new;
end;
$$;


--
-- Name: admin_passkey; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.admin_passkey (
    id text NOT NULL,
    subject text NOT NULL,
    public_key bytea NOT NULL,
    counter bigint NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    name text,
    last_used_at timestamp with time zone,
    CONSTRAINT admin_passkey_counter_check CHECK ((counter >= 0)),
    CONSTRAINT admin_passkey_name_check CHECK (((char_length(name) >= 1) AND (char_length(name) <= 80)))
);


--
-- Name: admin_passkey_challenge; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.admin_passkey_challenge (
    login_id text NOT NULL,
    challenge text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    enrollment_hash bytea
);


--
-- Name: admin_passkey_enrollment; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.admin_passkey_enrollment (
    subject text NOT NULL,
    token_hash bytea NOT NULL,
    expires_at timestamp with time zone NOT NULL
);


--
-- Name: admin_passkey_session; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.admin_passkey_session (
    token_hash bytea NOT NULL,
    credential_id text NOT NULL,
    expires_at timestamp with time zone NOT NULL
);


--
-- Name: charge; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.charge (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    donation_id uuid NOT NULL,
    short_id text DEFAULT giveffektivt.gen_short_id('charge'::text, 'short_id'::text, 'c-'::text) NOT NULL,
    status giveffektivt.charge_status NOT NULL,
    gateway_metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    retry numeric DEFAULT 0 NOT NULL,
    company_receipt_status text DEFAULT 'skipped'::text NOT NULL,
    bank_transaction_id bigint,
    received_at timestamp with time zone,
    CONSTRAINT bank_receipt_complete CHECK (((bank_transaction_id IS NULL) = (received_at IS NULL))),
    CONSTRAINT charge_company_receipt_status_check CHECK ((company_receipt_status = ANY (ARRAY['skipped'::text, 'pending'::text, 'not_found'::text, 'attempted'::text, 'sent'::text, 'failed'::text])))
);


--
-- Name: charge_transfer; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.charge_transfer (
    charge_id uuid NOT NULL,
    transfer_id uuid NOT NULL,
    donation_id uuid NOT NULL,
    earmark giveffektivt.donation_recipient NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    amount numeric NOT NULL,
    CONSTRAINT charge_transfer_amount_positive_finite CHECK (((amount > (0)::numeric) AND (amount < 'Infinity'::numeric)))
);


--
-- Name: earmark; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.earmark (
    donation_id uuid NOT NULL,
    recipient giveffektivt.donation_recipient NOT NULL,
    amount numeric NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT earmark_amount_check CHECK ((amount > (0)::numeric))
);


--
-- Name: charge_earmark_allocations; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charge_earmark_allocations AS
 SELECT c.id AS charge_id,
    c.donation_id,
    e.recipient AS earmark,
    allocation.transfer_id,
    allocation.amount
   FROM ((giveffektivt.charge c
     JOIN giveffektivt.earmark e ON ((e.donation_id = c.donation_id)))
     CROSS JOIN LATERAL ( SELECT ct.transfer_id,
            ct.amount
           FROM giveffektivt.charge_transfer ct
          WHERE ((ct.charge_id = c.id) AND (ct.earmark = e.recipient))
        UNION ALL
         SELECT NULL::uuid AS uuid,
            (e.amount - COALESCE(sum(ct.amount), (0)::numeric))
           FROM giveffektivt.charge_transfer ct
          WHERE ((ct.charge_id = c.id) AND (ct.earmark = e.recipient))
         HAVING ((e.amount - COALESCE(sum(ct.amount), (0)::numeric)) > (0)::numeric)) allocation)
  WHERE (c.status = 'charged'::giveffektivt.charge_status);


--
-- Name: donations_overview_internal; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donations_overview_internal AS
 SELECT p.id AS donor_id,
    p.name,
    p.email,
    p.address,
    p.postcode,
    p.city,
    p.country,
    p.tin,
    p.birthday,
    p.created_at AS donor_created_at,
    p.updated_at AS donor_updated_at,
    d.id AS donation_id,
    d.frequency,
    d.amount,
    COALESCE(( SELECT string_agg(((e.recipient || '='::text) || e.amount), ', '::text ORDER BY e.amount DESC) AS string_agg
           FROM giveffektivt.earmark e
          WHERE (e.donation_id = d.id)), ''::text) AS earmarks,
    d.cancelled,
    d.subscription_confirmed_at,
    d.method,
    d.gateway,
    d.gateway_metadata AS donation_gateway_metadata,
    d.tax_deductible,
    d.fundraiser_id,
    d.referral_code,
    d.emailed AS donation_emailed,
    d.created_at AS donation_created_at,
    d.updated_at AS donation_updated_at,
    c.id AS charge_id,
    c.short_id AS charge_short_id,
    c.status,
    c.retry,
    c.gateway_metadata AS charge_gateway_metadata,
    c.company_receipt_status,
    c.created_at AS charged_at,
    c.updated_at AS charge_updated_at
   FROM ((giveffektivt.donor p
     JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
     LEFT JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
  ORDER BY c.created_at DESC NULLS LAST;


--
-- Name: charged_donations_internal; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_donations_internal AS
 SELECT donor_id,
    name,
    email,
    address,
    postcode,
    city,
    country,
    tin,
    birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
    donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
    charge_gateway_metadata,
    company_receipt_status,
    charged_at,
    charge_updated_at
   FROM giveffektivt.donations_overview_internal d
  WHERE ((status = 'charged'::giveffektivt.charge_status) AND (NOT (EXISTS ( SELECT 1
           FROM giveffektivt.earmark e
          WHERE ((e.donation_id = d.donation_id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient))))));


--
-- Name: charged_donations_by_transfer_internal; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_donations_by_transfer_internal AS
 SELECT cd.donor_id,
    cd.name,
    cd.email,
    cd.tin,
    cd.donation_id,
    allocation.amount,
    cd.frequency,
    cd.cancelled,
    cd.method,
    cd.gateway,
    cd.tax_deductible,
    cd.charge_id,
    cd.charged_at,
    allocation.earmark,
    allocation.transfer_id,
    cd.donation_gateway_metadata
   FROM (giveffektivt.charged_donations_internal cd
     JOIN giveffektivt.charge_earmark_allocations allocation ON ((allocation.charge_id = cd.charge_id)))
  ORDER BY cd.charged_at DESC;


--
-- Name: charged_memberships_internal; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_memberships_internal AS
 SELECT donor_id,
    name,
    email,
    address,
    postcode,
    city,
    country,
    tin,
    birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
    donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
    charge_gateway_metadata,
    company_receipt_status,
    charged_at,
    charge_updated_at
   FROM giveffektivt.donations_overview_internal d
  WHERE ((status = 'charged'::giveffektivt.charge_status) AND (EXISTS ( SELECT 1
           FROM giveffektivt.earmark e
          WHERE ((e.donation_id = d.donation_id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient)))));


--
-- Name: transfer; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.transfer (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    recipient giveffektivt.transfer_recipient NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    unit_cost_external numeric,
    life_cost_external numeric,
    exchange_rate numeric,
    earmark giveffektivt.donation_recipient NOT NULL,
    unit_cost_conversion numeric,
    unit text,
    bank_transaction_id bigint,
    CONSTRAINT transfer_unit_not_blank CHECK (((unit IS NULL) OR (length(btrim(unit)) > 0)))
);


--
-- Name: annual_email_report; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_email_report AS
 WITH const AS (
         SELECT date_trunc('year'::text, (now() - '9 mons'::interval)) AS year_from,
            date_trunc('year'::text, (now() + '3 mons'::interval)) AS year_to
        ), data_per_transfer AS (
         SELECT cdt.tin,
            cdt.email,
            cdt.tax_deductible,
            min(t.recipient) AS recipient,
            min(t.unit) AS unit_label,
            round(((sum(cdt.amount) / max(t.exchange_rate)) / (max(t.unit_cost_external) / max(t.unit_cost_conversion))), 1) AS unit,
            sum(cdt.amount) AS amount,
            min(cdt.charged_at) AS first_donated
           FROM ((const
             CROSS JOIN giveffektivt.charged_donations_by_transfer_internal cdt)
             LEFT JOIN giveffektivt.transfer t ON ((cdt.transfer_id = t.id)))
          WHERE (cdt.charged_at <@ tstzrange(const.year_from, const.year_to, '[)'::text))
          GROUP BY cdt.tin, cdt.email, cdt.tax_deductible, t.id
        ), data AS (
         SELECT data_per_transfer.tin,
            data_per_transfer.email,
            data_per_transfer.tax_deductible,
            data_per_transfer.recipient,
            data_per_transfer.unit_label,
            sum(data_per_transfer.unit) AS unit,
            sum(data_per_transfer.amount) AS total,
            min(data_per_transfer.first_donated) AS first_donated
           FROM data_per_transfer
          GROUP BY data_per_transfer.tin, data_per_transfer.email, data_per_transfer.tax_deductible, data_per_transfer.recipient, data_per_transfer.unit_label
        ), members_confirmed AS (
         SELECT DISTINCT ON (charged_memberships_internal.tin) charged_memberships_internal.tin,
            charged_memberships_internal.email
           FROM (const
             CROSS JOIN giveffektivt.charged_memberships_internal)
          WHERE (charged_memberships_internal.charged_at <@ tstzrange(const.year_from, const.year_to, '[)'::text))
        ), active_gavebrev AS (
         SELECT p.tin
           FROM ((const
             CROSS JOIN giveffektivt.gavebrev g)
             JOIN giveffektivt.donor p ON ((g.donor_id = p.id)))
          WHERE ((g.started_at <= const.year_from) AND (g.stopped_at > const.year_from))
          GROUP BY p.tin
        ), email_to_tin_guess AS (
         SELECT DISTINCT ON (p.email) p.email,
            p.tin
           FROM (((const
             CROSS JOIN giveffektivt.donor p)
             JOIN giveffektivt.donation d_1 ON ((p.id = d_1.donor_id)))
             JOIN giveffektivt.charge c_1 ON ((d_1.id = c_1.donation_id)))
          WHERE ((c_1.status = 'charged'::giveffektivt.charge_status) AND (p.tin IS NOT NULL))
          ORDER BY p.email, p.tin, c_1.created_at DESC
        ), with_tax AS (
         SELECT data.tin,
            data.email,
            data.tax_deductible,
            data.recipient,
            data.unit_label,
            data.unit,
            data.total,
            data.first_donated
           FROM data
          WHERE data.tax_deductible
        ), with_tin_no_tax AS (
         SELECT data.tin,
            data.email,
            data.tax_deductible,
            data.recipient,
            data.unit_label,
            data.unit,
            data.total,
            data.first_donated
           FROM data
          WHERE ((NOT data.tax_deductible) AND (data.tin IS NOT NULL))
        ), with_no_tin_no_tax AS (
         SELECT data.tin,
            data.email,
            data.tax_deductible,
            data.recipient,
            data.unit_label,
            data.unit,
            data.total,
            data.first_donated
           FROM data
          WHERE ((NOT data.tax_deductible) AND (data.tin IS NULL))
        )
 SELECT COALESCE(a.tin, b.tin, d.tin) AS tin,
    COALESCE(a.email, b.email, c.email) AS email,
    ((COALESCE(a.tin, b.tin) IS NULL) AND (d.tin IS NOT NULL)) AS is_tin_guessed,
    (length(COALESCE(a.tin, b.tin, d.tin, ''::text)) = 8) AS is_company,
    (e.tin IS NOT NULL) AS is_member,
    (f.tin IS NOT NULL) AS has_gavebrev,
    COALESCE(a.recipient, b.recipient, c.recipient) AS recipient,
    a.total AS amount_tax_deductible,
    NULLIF((COALESCE(b.total, (0)::numeric) + COALESCE(c.total, (0)::numeric)), (0)::numeric) AS amount_not_tax_deductible,
    ((COALESCE(a.total, (0)::numeric) + COALESCE(b.total, (0)::numeric)) + COALESCE(c.total, (0)::numeric)) AS amount_total,
    ((COALESCE(a.unit, (0)::numeric) + COALESCE(b.unit, (0)::numeric)) + COALESCE(c.unit, (0)::numeric)) AS unit_total,
    LEAST(a.first_donated, b.first_donated, c.first_donated) AS first_donated,
    COALESCE(a.unit_label, b.unit_label, c.unit_label) AS unit_label
   FROM (((((with_tax a
     FULL JOIN with_tin_no_tax b ON (((NOT (a.tin IS DISTINCT FROM b.tin)) AND (a.email = b.email) AND (NOT (a.recipient IS DISTINCT FROM b.recipient)) AND (NOT (a.unit_label IS DISTINCT FROM b.unit_label)))))
     FULL JOIN with_no_tin_no_tax c ON (((COALESCE(a.email, b.email) = c.email) AND (NOT (COALESCE(a.recipient, b.recipient) IS DISTINCT FROM c.recipient)) AND (NOT (COALESCE(a.unit_label, b.unit_label) IS DISTINCT FROM c.unit_label)))))
     LEFT JOIN email_to_tin_guess d ON ((COALESCE(a.email, b.email, c.email) = d.email)))
     LEFT JOIN members_confirmed e ON ((COALESCE(a.tin, b.tin, d.tin) = e.tin)))
     LEFT JOIN active_gavebrev f ON ((COALESCE(a.tin, b.tin) = f.tin)))
  ORDER BY COALESCE(a.email, b.email, c.email), COALESCE(a.tin, b.tin, d.tin), COALESCE(a.recipient, b.recipient, c.recipient);


--
-- Name: annual_tax_report_const; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_const AS
 SELECT date_trunc('year'::text, (now() - '9 mons'::interval)) AS year_from,
    date_trunc('year'::text, (now() + '3 mons'::interval)) AS year_to;


--
-- Name: annual_tax_report_current_payments; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_current_payments AS
 SELECT charged_donations_internal.tin,
    round(sum(charged_donations_internal.amount)) AS total,
    min(EXTRACT(year FROM charged_donations_internal.charged_at)) AS year
   FROM (giveffektivt.annual_tax_report_const
     CROSS JOIN giveffektivt.charged_donations_internal)
  WHERE ((charged_donations_internal.charged_at <@ tstzrange(annual_tax_report_const.year_from, annual_tax_report_const.year_to, '[)'::text)) AND charged_donations_internal.tax_deductible)
  GROUP BY charged_donations_internal.tin;


--
-- Name: annual_tax_report_gavebrev_all_payments; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_gavebrev_all_payments AS
 WITH gavebrev_per_tin AS (
         SELECT p.tin,
            min(g.started_at) AS started_at,
            max(g.stopped_at) AS stopped_at
           FROM (giveffektivt.gavebrev g
             JOIN giveffektivt.donor p ON ((g.donor_id = p.id)))
          WHERE (g.status = 'signed'::giveffektivt.gavebrev_status)
          GROUP BY p.tin
        ), gavebrev_tin_years_until_now AS (
         SELECT g.tin,
            generate_series(EXTRACT(year FROM g.started_at), EXTRACT(year FROM annual_tax_report_const.year_from)) AS year
           FROM (giveffektivt.annual_tax_report_const
             CROSS JOIN gavebrev_per_tin g)
          WHERE ((g.started_at <= annual_tax_report_const.year_from) AND (g.stopped_at > annual_tax_report_const.year_from))
        ), gavebrev_tin_all_donations_per_year AS (
         SELECT i_1.tin,
            i_1.year,
            c.amount
           FROM (gavebrev_tin_years_until_now i_1
             JOIN giveffektivt.charged_donations_internal c ON (((i_1.tin = c.tin) AND (i_1.year = EXTRACT(year FROM c.charged_at)))))
          WHERE c.tax_deductible
        )
 SELECT i.tin,
    i.year,
    COALESCE(round(sum(d.amount)), (0)::numeric) AS actual_total
   FROM (gavebrev_tin_years_until_now i
     LEFT JOIN gavebrev_tin_all_donations_per_year d ON (((i.tin = d.tin) AND (i.year = d.year))))
  GROUP BY i.tin, i.year
  ORDER BY i.tin, i.year;


--
-- Name: annual_tax_report_gavebrev_since; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_gavebrev_since AS
 SELECT g.donor_id,
    p.tin,
    min(EXTRACT(year FROM g.started_at)) AS gavebrev_start
   FROM ((giveffektivt.annual_tax_report_const
     JOIN giveffektivt.gavebrev g ON (((g.status = 'signed'::giveffektivt.gavebrev_status) AND (g.started_at < annual_tax_report_const.year_to) AND (g.stopped_at > annual_tax_report_const.year_from))))
     JOIN giveffektivt.donor p ON ((p.id = g.donor_id)))
  GROUP BY g.donor_id, p.tin;


--
-- Name: gavebrev_checkin; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.gavebrev_checkin (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    donor_id uuid NOT NULL,
    year numeric NOT NULL,
    income_inferred numeric,
    income_preliminary numeric,
    income_verified numeric,
    limit_normal_donation numeric,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    percentage_tier_threshold numeric,
    CONSTRAINT gavebrev_checkin_percentage_tier_threshold_check CHECK (((percentage_tier_threshold IS NULL) OR (percentage_tier_threshold >= (0)::numeric)))
);


--
-- Name: annual_tax_report_gavebrev_checkins; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_gavebrev_checkins AS
 SELECT g.tin,
    y.y AS year,
    COALESCE(c.income_verified, c.income_preliminary, c.income_inferred, (0)::numeric) AS income,
        CASE
            WHEN (c.year IS NULL) THEN (0)::numeric
            ELSE c.limit_normal_donation
        END AS limit_normal_donation,
    c.percentage_tier_threshold
   FROM (((giveffektivt.annual_tax_report_const
     CROSS JOIN giveffektivt.annual_tax_report_gavebrev_since g)
     CROSS JOIN LATERAL generate_series(g.gavebrev_start, (EXTRACT(year FROM annual_tax_report_const.year_to) - (1)::numeric)) y(y))
     LEFT JOIN giveffektivt.gavebrev_checkin c ON (((c.year = y.y) AND (c.donor_id = g.donor_id))));


--
-- Name: annual_tax_report_gavebrev_expected_totals; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_gavebrev_expected_totals AS
 SELECT c.tin,
    c.year,
    c.income,
    c.limit_normal_donation,
        CASE
            WHEN (count(a.promised) = count(*)) THEN round(sum(a.promised))
            ELSE NULL::numeric
        END AS expected_total
   FROM (((giveffektivt.annual_tax_report_gavebrev_checkins c
     JOIN giveffektivt.donor p ON ((p.tin = c.tin)))
     JOIN giveffektivt.gavebrev g ON (((g.donor_id = p.id) AND (g.status = 'signed'::giveffektivt.gavebrev_status) AND (g.started_at < make_date(((c.year)::integer + 1), 1, 1)) AND (g.stopped_at > make_date((c.year)::integer, 1, 1)))))
     CROSS JOIN LATERAL ( SELECT giveffektivt.gavebrev_promised_amount(g.type, g.amount, g.minimal_income, g.percentage_above_threshold, c.percentage_tier_threshold, c.income) AS promised) a)
  GROUP BY c.tin, c.year, c.income, c.limit_normal_donation;


--
-- Name: max_tax_deduction; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.max_tax_deduction (
    year numeric NOT NULL,
    value numeric NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: annual_tax_report_gavebrev_results; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_gavebrev_results AS
 WITH RECURSIVE inputs AS MATERIALIZED (
         SELECT get.tin,
            get.year,
            get.expected_total,
            gap.actual_total,
            get.income,
            get.limit_normal_donation,
            m.value AS max_deduction
           FROM ((giveffektivt.annual_tax_report_gavebrev_expected_totals get
             JOIN giveffektivt.annual_tax_report_gavebrev_all_payments gap ON (((gap.tin = get.tin) AND (gap.year = get.year))))
             LEFT JOIN giveffektivt.max_tax_deduction m ON ((m.year = get.year)))
        ), data AS (
         SELECT _a.tin,
            _a.year,
            _a.can_be_reported_this_year,
            _a.expected_total,
            _a.actual_total,
            _a.non_gavebrev_total,
            _a.result,
            _a.aconto_debt
           FROM ( SELECT DISTINCT ON (get.tin) get.tin,
                    get.year,
                    b.can_be_reported_this_year,
                    get.expected_total,
                    get.actual_total,
                    b.non_gavebrev_total,
                    b.gavebrev_total AS result,
                    b.aconto_debt
                   FROM (inputs get
                     CROSS JOIN LATERAL giveffektivt.gavebrev_tax_year_result(get.expected_total, get.actual_total, get.income, get.limit_normal_donation, get.max_deduction, NULL::numeric, false) b(can_be_reported_this_year, non_gavebrev_total, gavebrev_total, aconto_debt))
                  ORDER BY get.tin, get.year) _a
        UNION ALL
         SELECT get.tin,
            get.year,
            b.can_be_reported_this_year,
            get.expected_total,
            get.actual_total,
            b.non_gavebrev_total,
            b.gavebrev_total AS result,
            b.aconto_debt
           FROM ((inputs get
             JOIN data data_1 ON (((data_1.tin = get.tin) AND (data_1.year = (get.year - (1)::numeric)))))
             CROSS JOIN LATERAL giveffektivt.gavebrev_tax_year_result(get.expected_total, get.actual_total, get.income, get.limit_normal_donation, get.max_deduction, data_1.aconto_debt, true) b(can_be_reported_this_year, non_gavebrev_total, gavebrev_total, aconto_debt))
        )
 SELECT tin,
    year,
    can_be_reported_this_year,
    expected_total,
    actual_total,
    non_gavebrev_total,
    result,
    aconto_debt
   FROM data;


--
-- Name: annual_tax_report_data; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_data AS
 WITH gavebrev_results AS MATERIALIZED (
         SELECT annual_tax_report_gavebrev_results.tin,
            annual_tax_report_gavebrev_results.year,
            annual_tax_report_gavebrev_results.can_be_reported_this_year,
            annual_tax_report_gavebrev_results.expected_total,
            annual_tax_report_gavebrev_results.actual_total,
            annual_tax_report_gavebrev_results.non_gavebrev_total,
            annual_tax_report_gavebrev_results.result,
            annual_tax_report_gavebrev_results.aconto_debt
           FROM giveffektivt.annual_tax_report_gavebrev_results
        ), with_gavebrev AS (
         SELECT DISTINCT ON (gr.tin) 'L'::text AS ll8a_or_gavebrev,
            gr.tin,
            gr.result AS total,
            gr.aconto_debt,
            gr.year
           FROM gavebrev_results gr
          ORDER BY gr.tin, gr.year DESC
        ), gavebrev_current_non_gavebrev_total AS (
         SELECT DISTINCT ON (gr.tin) gr.tin,
            gr.year,
            gr.non_gavebrev_total
           FROM gavebrev_results gr
          ORDER BY gr.tin, gr.year DESC
        ), without_gavebrev AS (
         SELECT 'A'::text AS ll8a_or_gavebrev,
            d.tin,
            COALESCE(gr.non_gavebrev_total, d.total) AS total,
            0 AS aconto_debt,
            d.year
           FROM (giveffektivt.annual_tax_report_current_payments d
             LEFT JOIN gavebrev_current_non_gavebrev_total gr ON ((gr.tin = d.tin)))
        ), data AS (
         SELECT with_gavebrev.ll8a_or_gavebrev,
            with_gavebrev.tin,
            with_gavebrev.total,
            with_gavebrev.aconto_debt,
            with_gavebrev.year
           FROM with_gavebrev
        UNION
         SELECT without_gavebrev.ll8a_or_gavebrev,
            without_gavebrev.tin,
            without_gavebrev.total,
            without_gavebrev.aconto_debt,
            without_gavebrev.year
           FROM without_gavebrev
        )
 SELECT ll8a_or_gavebrev,
    tin,
    total,
    aconto_debt,
    year
   FROM data
  WHERE ((total > (0)::numeric) OR (aconto_debt > (0)::numeric))
  ORDER BY tin, ll8a_or_gavebrev DESC;


--
-- Name: annual_tax_report; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report AS
 SELECT 2262 AS const,
    42490903 AS ge_cvr,
    replace(tin, '-'::text, ''::text) AS donor_cpr,
    year,
    ''::text AS blank,
    total,
    ll8a_or_gavebrev,
    ''::text AS ge_notes,
    0 AS rettekode
   FROM giveffektivt.annual_tax_report_data
  WHERE (total > (0)::numeric);


--
-- Name: annual_tax_report_gaveskema; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_gaveskema AS
 WITH const AS (
         SELECT date_trunc('year'::text, (now() - '9 mons'::interval)) AS year_from,
            date_trunc('year'::text, (now() + '3 mons'::interval)) AS year_to
        ), report AS (
         SELECT annual_tax_report.const,
            annual_tax_report.ge_cvr,
            annual_tax_report.donor_cpr,
            annual_tax_report.year,
            annual_tax_report.blank,
            annual_tax_report.total,
            annual_tax_report.ll8a_or_gavebrev,
            annual_tax_report.ge_notes,
            annual_tax_report.rettekode
           FROM giveffektivt.annual_tax_report
        ), donors_200 AS (
         SELECT count(report.donor_cpr) AS count_donors_donated_min_200_kr
           FROM report
          WHERE ((report.ll8a_or_gavebrev = 'A'::text) AND (report.total >= (200)::numeric))
        ), members AS (
         SELECT count(DISTINCT c.tin) AS count_members
           FROM (const const_1
             CROSS JOIN giveffektivt.charged_memberships_internal c)
          WHERE (c.charged_at <@ tstzrange(const_1.year_from, const_1.year_to, '[)'::text))
        ), donated_a AS (
         SELECT COALESCE(sum(report.total), (0)::numeric) AS amount_donated_a
           FROM report
          WHERE (report.ll8a_or_gavebrev = 'A'::text)
        ), donated_l AS (
         SELECT COALESCE(sum(report.total), (0)::numeric) AS amount_donated_l
           FROM report
          WHERE (report.ll8a_or_gavebrev = 'L'::text)
        ), donated_total AS (
         SELECT COALESCE(sum(c.amount), (0)::numeric) AS amount_donated_total
           FROM (const const_1
             CROSS JOIN giveffektivt.charged_donations_internal c)
          WHERE (c.charged_at <@ tstzrange(const_1.year_from, const_1.year_to, '[)'::text))
        )
 SELECT EXTRACT(year FROM const.year_from) AS year,
    donors_200.count_donors_donated_min_200_kr,
    members.count_members,
    donated_a.amount_donated_a,
    donated_l.amount_donated_l,
    donated_total.amount_donated_total
   FROM const,
    donors_200,
    members,
    donated_a,
    donated_l,
    donated_total;


--
-- Name: skat; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.skat (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    const numeric NOT NULL,
    ge_cvr numeric NOT NULL,
    donor_cpr text NOT NULL,
    year numeric NOT NULL,
    blank text NOT NULL,
    total numeric NOT NULL,
    ll8a_or_gavebrev text NOT NULL,
    ge_notes text NOT NULL,
    rettekode numeric NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: skat_reported_totals; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.skat_reported_totals AS
 WITH latest_original AS (
         SELECT DISTINCT ON (skat.year, skat.donor_cpr, skat.ll8a_or_gavebrev) skat.year,
            skat.donor_cpr,
            skat.ll8a_or_gavebrev,
            skat.created_at,
            skat.id
           FROM giveffektivt.skat
          WHERE (skat.rettekode = (0)::numeric)
          ORDER BY skat.year, skat.donor_cpr, skat.ll8a_or_gavebrev, skat.created_at DESC, skat.id DESC
        )
 SELECT s.year,
    s.donor_cpr,
    s.ll8a_or_gavebrev,
    sum(s.total) AS total
   FROM (giveffektivt.skat s
     LEFT JOIN latest_original b USING (year, donor_cpr, ll8a_or_gavebrev))
  WHERE
        CASE
            WHEN (s.rettekode = (0)::numeric) THEN (s.id = b.id)
            ELSE ((b.id IS NULL) OR (s.created_at >= b.created_at))
        END
  GROUP BY s.year, s.donor_cpr, s.ll8a_or_gavebrev;


--
-- Name: annual_tax_report_pending_update; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.annual_tax_report_pending_update AS
 WITH last_reported AS (
         SELECT s_1.year,
            s_1.donor_cpr,
            s_1.ll8a_or_gavebrev,
            s_1.total
           FROM (giveffektivt.skat_reported_totals s_1
             JOIN giveffektivt.annual_tax_report_const c ON ((s_1.year = EXTRACT(year FROM c.year_from))))
        )
 SELECT COALESCE(a.year, s.year) AS year,
    COALESCE(a.donor_cpr, s.donor_cpr) AS donor_cpr,
    COALESCE(a.ll8a_or_gavebrev, s.ll8a_or_gavebrev) AS ll8a_or_gavebrev,
    (COALESCE(a.total, (0)::numeric) - COALESCE(s.total, (0)::numeric)) AS difference
   FROM (giveffektivt.annual_tax_report a
     FULL JOIN last_reported s ON (((s.donor_cpr = a.donor_cpr) AND (s.ll8a_or_gavebrev = a.ll8a_or_gavebrev) AND (s.year = a.year))))
  WHERE (COALESCE(a.total, (0)::numeric) <> COALESCE(s.total, (0)::numeric))
  ORDER BY COALESCE(a.donor_cpr, s.donor_cpr), COALESCE(a.ll8a_or_gavebrev, s.ll8a_or_gavebrev), COALESCE(a.year, s.year);


--
-- Name: audit_log; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.audit_log (
    id bigint NOT NULL,
    table_name text NOT NULL,
    operation text NOT NULL,
    changed_at timestamp with time zone DEFAULT now() NOT NULL,
    changed_by text DEFAULT CURRENT_USER NOT NULL,
    txid bigint DEFAULT txid_current() NOT NULL,
    data jsonb NOT NULL
);


--
-- Name: audit_log_id_seq; Type: SEQUENCE; Schema: giveffektivt; Owner: -
--

ALTER TABLE giveffektivt.audit_log ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME giveffektivt.audit_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: bank_transaction; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.bank_transaction (
    id bigint NOT NULL,
    booked date NOT NULL,
    value_date date NOT NULL,
    description text NOT NULL,
    amount numeric(16,2) NOT NULL,
    balance numeric(16,2) NOT NULL,
    occurrence integer NOT NULL,
    imported_at timestamp with time zone DEFAULT now() NOT NULL,
    kind text NOT NULL,
    historical boolean DEFAULT false NOT NULL,
    matched_at timestamp with time zone,
    settlement text,
    fee numeric(16,2),
    problem text,
    sending_at timestamp with time zone,
    sent_at timestamp with time zone,
    matched_rule text,
    CONSTRAINT bank_transaction_check CHECK (((fee >= (0)::numeric) OR (amount < (0)::numeric))),
    CONSTRAINT bank_transaction_kind_check CHECK ((kind = ANY (ARRAY['bank'::text, 'clearhaus'::text, 'mobilepay'::text, 'mobilepay_qr'::text, 'ignored'::text, 'external'::text])))
);


--
-- Name: pending_by_receipt; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.pending_by_receipt AS
 SELECT a.earmark,
    (c.received_at IS NOT NULL) AS received,
    sum(a.amount) AS dkk_total,
    (count(*))::integer AS payments_total
   FROM ((giveffektivt.charge_earmark_allocations a
     JOIN giveffektivt.charge c ON ((c.id = a.charge_id)))
     JOIN giveffektivt.donation d ON ((d.id = a.donation_id)))
  WHERE ((a.transfer_id IS NULL) AND ((c.received_at IS NOT NULL) OR (NOT COALESCE((d.gateway_metadata ? 'quickpay_legacy'::text), false))))
  GROUP BY a.earmark, (c.received_at IS NOT NULL);


--
-- Name: bank_budget; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.bank_budget AS
 WITH latest AS (
         SELECT bank_transaction.booked,
            bank_transaction.balance,
            bank_transaction.imported_at
           FROM giveffektivt.bank_transaction
          WHERE (bank_transaction.kind <> 'external'::text)
          ORDER BY bank_transaction.booked DESC, bank_transaction.id DESC
         LIMIT 1
        ), unresolved AS (
         SELECT COALESCE(sum(bank_transaction.amount) FILTER (WHERE (bank_transaction.amount > (0)::numeric)), (0)::numeric) AS reserved,
            (count(*))::integer AS outstanding,
            count(*) FILTER (WHERE (bank_transaction.kind = ANY (ARRAY['clearhaus'::text, 'mobilepay'::text, 'mobilepay_qr'::text]))) AS settlements
           FROM giveffektivt.bank_transaction
          WHERE ((bank_transaction.matched_at IS NULL) AND (bank_transaction.kind <> 'ignored'::text))
        ), pending AS (
         SELECT COALESCE(sum(pending_by_receipt.dkk_total) FILTER (WHERE (pending_by_receipt.earmark <> ALL (ARRAY['drift'::giveffektivt.donation_recipient, 'medlemskab'::giveffektivt.donation_recipient]))), (0)::numeric) AS earmarked,
            COALESCE(sum(pending_by_receipt.dkk_total) FILTER (WHERE (pending_by_receipt.earmark = 'drift'::giveffektivt.donation_recipient)), (0)::numeric) AS earmarked_ops,
            COALESCE(sum(pending_by_receipt.dkk_total) FILTER (WHERE (pending_by_receipt.earmark = 'medlemskab'::giveffektivt.donation_recipient)), (0)::numeric) AS earmarked_membership
           FROM giveffektivt.pending_by_receipt
          WHERE pending_by_receipt.received
        ), unsent AS (
         SELECT COALESCE(sum(ct.amount), (0)::numeric) AS unsent
           FROM (giveffektivt.charge_transfer ct
             JOIN giveffektivt.transfer t ON ((t.id = ct.transfer_id)))
          WHERE ((t.bank_transaction_id IS NULL) AND (t.created_at <= now()))
        ), budget AS (
         SELECT l.booked,
            l.balance,
            l.imported_at,
            u.reserved,
            u.outstanding,
            u.settlements,
            p.earmarked,
            p.earmarked_ops,
            p.earmarked_membership,
            s.unsent,
                CASE
                    WHEN (u.settlements = 0) THEN (((l.balance - u.reserved) - p.earmarked) - s.unsent)
                    ELSE NULL::numeric
                END AS available
           FROM (((latest l
             CROSS JOIN unresolved u)
             CROSS JOIN pending p)
             CROSS JOIN unsent s)
        )
 SELECT booked,
    balance,
    imported_at,
    reserved,
    outstanding,
    settlements,
    earmarked,
    earmarked_ops,
    earmarked_membership,
    unsent,
    available,
        CASE
            WHEN (available IS NOT NULL) THEN LEAST(((available - earmarked_ops) - earmarked_membership), (0)::numeric)
            ELSE NULL::numeric
        END AS fee_shortfall
   FROM budget;


--
-- Name: bank_earmark_check; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.bank_earmark_check AS
 WITH expected AS (
         SELECT pending_by_receipt.earmark,
            pending_by_receipt.dkk_total AS amount
           FROM giveffektivt.pending_by_receipt
          WHERE pending_by_receipt.received
        UNION ALL
         SELECT ct.earmark,
            ct.amount
           FROM (giveffektivt.charge_transfer ct
             JOIN giveffektivt.transfer t ON ((t.id = ct.transfer_id)))
          WHERE ((t.bank_transaction_id IS NULL) AND (t.created_at <= now()))
        ), actual AS (
         SELECT e_1.recipient AS earmark,
            e_1.amount
           FROM (giveffektivt.charge c
             JOIN giveffektivt.earmark e_1 USING (donation_id))
          WHERE (c.received_at IS NOT NULL)
        UNION ALL
         SELECT ct.earmark,
            (- ct.amount)
           FROM (giveffektivt.charge_transfer ct
             JOIN giveffektivt.transfer t ON ((t.id = ct.transfer_id)))
          WHERE (t.bank_transaction_id IS NOT NULL)
        )
 SELECT earmark,
    COALESCE(e.amount, (0)::numeric) AS expected,
    COALESCE(a.amount, (0)::numeric) AS actual
   FROM (( SELECT expected.earmark,
            sum(expected.amount) AS amount
           FROM expected
          GROUP BY expected.earmark) e
     FULL JOIN ( SELECT actual.earmark,
            sum(actual.amount) AS amount
           FROM actual
          GROUP BY actual.earmark) a USING (earmark))
  WHERE (COALESCE(e.amount, (0)::numeric) <> COALESCE(a.amount, (0)::numeric));


--
-- Name: bank_rule; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.bank_rule (
    description text NOT NULL,
    bank_msg text,
    CONSTRAINT bank_rule_bank_msg_check CHECK ((bank_msg ~ '^d-[0-9a-z]{4}$'::text)),
    CONSTRAINT bank_rule_check CHECK (((bank_msg IS NULL) OR (POSITION(('*'::text) IN (description)) = 0)))
);


--
-- Name: bank_transaction_id_seq; Type: SEQUENCE; Schema: giveffektivt; Owner: -
--

ALTER TABLE giveffektivt.bank_transaction ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME giveffektivt.bank_transaction_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: bank_value_events; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.bank_value_events AS
 WITH payments AS (
         SELECT d.donor_id,
            (d.gateway_metadata ->> 'bank_msg'::text) AS msg,
            c.id,
            c.created_at AS paid,
            d.amount,
            d.cancelled,
            c.bank_transaction_id
           FROM (giveffektivt.charge c
             JOIN giveffektivt.donation d ON ((d.id = c.donation_id)))
          WHERE ((c.status = 'charged'::giveffektivt.charge_status) AND (d.method = 'Bank transfer'::giveffektivt.payment_method) AND (d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.gateway_metadata ? 'bank_msg'::text) AND (NOT (EXISTS ( SELECT
                   FROM giveffektivt.earmark
                  WHERE ((earmark.donation_id = d.id) AND (earmark.recipient = 'medlemskab'::giveffektivt.donation_recipient))))))
        ), neighbours AS (
         SELECT payments.donor_id,
            payments.msg,
            payments.id,
            payments.paid,
            payments.amount,
            payments.cancelled,
            payments.bank_transaction_id,
            lag(payments.amount) OVER w AS previous,
            lead(payments.amount) OVER w AS following_amount,
            lag(payments.paid) OVER w AS prior_at,
            lead(payments.paid) OVER w AS next_at
           FROM payments
          WINDOW w AS (PARTITION BY payments.donor_id, payments.msg ORDER BY payments.paid, payments.bank_transaction_id, payments.id)
        ), normalized AS (
         SELECT neighbours.donor_id,
            neighbours.msg,
            neighbours.id,
            neighbours.paid,
            neighbours.amount,
            neighbours.cancelled,
            neighbours.bank_transaction_id,
            neighbours.previous,
            neighbours.following_amount,
            neighbours.prior_at,
            neighbours.next_at,
                CASE
                    WHEN ((neighbours.previous = neighbours.following_amount) AND ((neighbours.paid - neighbours.prior_at) <= '40 days'::interval) AND ((neighbours.next_at - neighbours.paid) <= '40 days'::interval)) THEN neighbours.previous
                    ELSE neighbours.amount
                END AS base
           FROM neighbours
        ), runs AS (
         SELECT n.donor_id,
            n.msg,
            n.id,
            n.paid,
            n.amount,
            n.cancelled,
            n.bank_transaction_id,
            n.previous,
            n.following_amount,
            n.prior_at,
            n.next_at,
            n.base,
            n.new_run,
            count(*) FILTER (WHERE n.new_run) OVER (PARTITION BY n.donor_id, n.msg ORDER BY n.paid, n.bank_transaction_id, n.id) AS run
           FROM ( SELECT normalized.donor_id,
                    normalized.msg,
                    normalized.id,
                    normalized.paid,
                    normalized.amount,
                    normalized.cancelled,
                    normalized.bank_transaction_id,
                    normalized.previous,
                    normalized.following_amount,
                    normalized.prior_at,
                    normalized.next_at,
                    normalized.base,
                    ((normalized.base IS DISTINCT FROM lag(normalized.base) OVER w) OR (normalized.paid >= (normalized.prior_at + '3 mons'::interval))) AS new_run
                   FROM normalized
                  WINDOW w AS (PARTITION BY normalized.donor_id, normalized.msg ORDER BY normalized.paid, normalized.bank_transaction_id, normalized.id)) n
        ), series AS (
         SELECT runs.donor_id,
            runs.msg,
            runs.run,
            runs.base,
            min(runs.paid) AS first_at,
            max(runs.paid) AS last_at,
            ((count(*) > 1) OR ((NOT bool_and(runs.cancelled)) AND (max(runs.paid) >= (now() - '40 days'::interval)))) AS recurring,
            (bool_and(runs.cancelled) OR (max(runs.paid) < (now() - '40 days'::interval))) AS stopped
           FROM runs
          GROUP BY runs.donor_id, runs.msg, runs.run, runs.base
        ), changes AS (
         SELECT series.donor_id,
            series.msg,
            series.run,
            series.base,
            series.first_at,
            series.last_at,
            series.recurring,
            series.stopped,
            lag(series.base) OVER w AS prior,
            lag(series.last_at) OVER w AS prior_end,
            lead(series.first_at) OVER w AS next_start
           FROM series
          WHERE series.recurring
          WINDOW w AS (PARTITION BY series.donor_id, series.msg ORDER BY series.run)
        )
 SELECT changes.first_at AS charged_at,
    'monthly'::giveffektivt.donation_frequency AS frequency,
    (changes.base -
        CASE
            WHEN (changes.first_at < (changes.prior_end + '3 mons'::interval)) THEN changes.prior
            ELSE (0)::numeric
        END) AS amount,
    changes.donor_id,
    true AS has_active_donation
   FROM changes
UNION ALL
 SELECT (changes.last_at + '1 mon'::interval) AS charged_at,
    'monthly'::giveffektivt.donation_frequency AS frequency,
    (- changes.base) AS amount,
    changes.donor_id,
    false AS has_active_donation
   FROM changes
  WHERE (changes.stopped AND ((changes.next_start IS NULL) OR (changes.next_start >= (changes.last_at + '3 mons'::interval))))
UNION ALL
 SELECT series.first_at AS charged_at,
    'once'::giveffektivt.donation_frequency AS frequency,
    series.base AS amount,
    series.donor_id,
    false AS has_active_donation
   FROM series
  WHERE (NOT series.recurring)
UNION ALL
 SELECT normalized.paid AS charged_at,
    'once'::giveffektivt.donation_frequency AS frequency,
    (normalized.amount - normalized.base) AS amount,
    normalized.donor_id,
    true AS has_active_donation
   FROM normalized
  WHERE (normalized.amount > normalized.base);


--
-- Name: donations_overview; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donations_overview WITH (security_barrier='true') AS
 SELECT donor_id,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_contact'::name, 'member'::text) THEN name
            ELSE '***'::text
        END AS name,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_contact'::name, 'member'::text) THEN email
            ELSE '***'::text
        END AS email,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN address
            ELSE '***'::text
        END AS address,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN postcode
            ELSE '***'::text
        END AS postcode,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN city
            ELSE '***'::text
        END AS city,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN country
            ELSE '***'::text
        END AS country,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN tin
            ELSE '***'::text
        END AS tin,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN birthday
            ELSE NULL::date
        END AS birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN donation_gateway_metadata
            ELSE NULL::jsonb
        END AS donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN charge_gateway_metadata
            ELSE NULL::jsonb
        END AS charge_gateway_metadata,
        CASE
            WHEN pg_has_role(CURRENT_USER, 'reader_sensitive'::name, 'member'::text) THEN company_receipt_status
            ELSE NULL::text
        END AS company_receipt_status,
    charged_at,
    charge_updated_at
   FROM giveffektivt.donations_overview_internal;


--
-- Name: charged_donations; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_donations AS
 SELECT donor_id,
    name,
    email,
    address,
    postcode,
    city,
    country,
    tin,
    birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
    donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
    charge_gateway_metadata,
    company_receipt_status,
    charged_at,
    charge_updated_at
   FROM giveffektivt.donations_overview d
  WHERE ((status = 'charged'::giveffektivt.charge_status) AND (NOT (EXISTS ( SELECT 1
           FROM giveffektivt.earmark e
          WHERE ((e.donation_id = d.donation_id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient))))));


--
-- Name: charged_donations_by_transfer; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_donations_by_transfer AS
 SELECT cd.donor_id,
    cd.name,
    cd.email,
    cd.tin,
    cd.donation_id,
    allocation.amount,
    cd.frequency,
    cd.cancelled,
    cd.method,
    cd.gateway,
    cd.tax_deductible,
    cd.charge_id,
    cd.charged_at,
    allocation.earmark,
    allocation.transfer_id
   FROM (giveffektivt.charged_donations cd
     JOIN giveffektivt.charge_earmark_allocations allocation ON ((allocation.charge_id = cd.charge_id)))
  ORDER BY cd.charged_at DESC;


--
-- Name: charged_memberships; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_memberships AS
 SELECT donor_id,
    name,
    email,
    address,
    postcode,
    city,
    country,
    tin,
    birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
    donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
    charge_gateway_metadata,
    company_receipt_status,
    charged_at,
    charge_updated_at
   FROM giveffektivt.donations_overview d
  WHERE ((status = 'charged'::giveffektivt.charge_status) AND (EXISTS ( SELECT 1
           FROM giveffektivt.earmark e
          WHERE ((e.donation_id = d.donation_id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient)))));


--
-- Name: charged_or_created_donations; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charged_or_created_donations AS
 SELECT donor_id,
    name,
    email,
    address,
    postcode,
    city,
    country,
    tin,
    birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
    donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
    charge_gateway_metadata,
    company_receipt_status,
    charged_at,
    charge_updated_at
   FROM giveffektivt.donations_overview_internal d
  WHERE ((status = ANY (ARRAY['charged'::giveffektivt.charge_status, 'created'::giveffektivt.charge_status])) AND (NOT (EXISTS ( SELECT 1
           FROM giveffektivt.earmark e
          WHERE ((e.donation_id = d.donation_id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient))))));


--
-- Name: charges_to_charge; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.charges_to_charge AS
 SELECT c.id,
    c.short_id,
    dc.email,
    d.amount,
    d.gateway,
    d.method,
    c.gateway_metadata,
    d.gateway_metadata AS donation_gateway_metadata
   FROM ((giveffektivt.donor dc
     JOIN giveffektivt.donation d ON ((d.donor_id = dc.id)))
     JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
  WHERE ((d.gateway = ANY (ARRAY['Quickpay'::giveffektivt.payment_gateway, 'Scanpay'::giveffektivt.payment_gateway])) AND (NOT d.cancelled) AND (c.status = 'created'::giveffektivt.charge_status) AND (c.created_at <= now()));


--
-- Name: fundraiser; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.fundraiser (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    email text NOT NULL,
    title text NOT NULL,
    key uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    has_match boolean DEFAULT false NOT NULL,
    match_currency text
);


--
-- Name: survey; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.survey (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    email text NOT NULL,
    donor_id uuid,
    how_discovered text,
    who_recommended text,
    search_terms text,
    how_discovered_through_ea text,
    social_media text,
    media_article_podcast_radio text,
    why_donate text,
    alternative_use_of_money text,
    improvement_suggestions text,
    may_contact boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: donor_acquisition; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donor_acquisition AS
 WITH donation_ep AS (
         SELECT DISTINCT ON (d.email) d.email,
            dn.created_at,
            (('Indsamling ('::text || f.title) || ')'::text) AS acquisition
           FROM ((giveffektivt.donation dn
             JOIN giveffektivt.donor d ON ((d.id = dn.donor_id)))
             JOIN giveffektivt.fundraiser f ON ((f.id = dn.fundraiser_id)))
          WHERE (dn.fundraiser_id IS NOT NULL)
          ORDER BY d.email, dn.created_at
        ), survey_ep AS (
         SELECT DISTINCT ON (s.email) s.email,
            s.created_at,
            (s.how_discovered || COALESCE(((' ('::text || NULLIF(array_to_string(array_remove(ARRAY[s.who_recommended, s.search_terms, s.how_discovered_through_ea, s.social_media], NULL::text), ', '::text), ''::text)) || ')'::text), ''::text)) AS acquisition
           FROM giveffektivt.survey s
          ORDER BY s.email, s.created_at
        ), all_ep AS (
         SELECT donation_ep.email,
            donation_ep.created_at,
            donation_ep.acquisition
           FROM donation_ep
        UNION ALL
         SELECT survey_ep.email,
            survey_ep.created_at,
            survey_ep.acquisition
           FROM survey_ep
        ), ranked AS (
         SELECT all_ep.email,
            all_ep.acquisition,
            all_ep.created_at,
            row_number() OVER (PARTITION BY all_ep.email ORDER BY all_ep.created_at) AS rn
           FROM all_ep
        )
 SELECT email,
    acquisition,
    created_at
   FROM ranked
  WHERE (rn = 1)
  ORDER BY email;


--
-- Name: donor_impact_report; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donor_impact_report AS
 WITH data AS (
         SELECT cdt.email,
            min(t.recipient) AS transferred_to,
            min(t.unit) AS unit_label,
            min(t.created_at) AS transferred_at,
            sum(cdt.amount) AS amount,
            round(((sum(cdt.amount) / max(t.exchange_rate)) / (max(t.unit_cost_external) / max(t.unit_cost_conversion))), 1) AS units,
            round(((sum(cdt.amount) / max(t.exchange_rate)) / max(t.life_cost_external)), 2) AS lives
           FROM (giveffektivt.charged_donations_by_transfer_internal cdt
             LEFT JOIN giveffektivt.transfer t ON ((cdt.transfer_id = t.id)))
          GROUP BY cdt.email, t.id
        )
 SELECT email,
    COALESCE((transferred_to)::text, '== Fremtiden =='::text) AS transferred_to,
    COALESCE(to_char(transferred_at, 'YYYY-MM-DD'::text), '== Fremtiden =='::text) AS transferred_at,
    amount,
    units,
    lives,
    unit_label
   FROM data
  ORDER BY email, data.transferred_at;


--
-- Name: ignored_renewals; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.ignored_renewals AS
 WITH recurring_donations AS (
         SELECT d.id AS donation_id,
            d.donor_id,
            p.name,
            p.email,
            d.amount,
            d.cancelled,
            d.created_at,
            (EXISTS ( SELECT 1
                   FROM giveffektivt.earmark e
                  WHERE ((e.donation_id = d.id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient)))) AS is_membership
           FROM (giveffektivt.donor p
             JOIN giveffektivt.donation d ON ((p.id = d.donor_id)))
          WHERE (d.frequency <> 'once'::giveffektivt.donation_frequency)
        ), last_charge AS (
         SELECT DISTINCT ON (d.donor_id, d.is_membership) d.donor_id,
            d.name,
            d.email,
            d.amount,
            d.is_membership,
            c.status,
            c.created_at
           FROM (recurring_donations d
             JOIN giveffektivt.charge c ON ((d.donation_id = c.donation_id)))
          ORDER BY d.donor_id, d.is_membership, c.created_at DESC, c.id DESC
        ), never_activated AS (
         SELECT DISTINCT ON (d.donor_id, d.is_membership) d.donor_id,
            d.is_membership,
            d.donation_id,
            d.created_at
           FROM recurring_donations d
          WHERE ((NOT d.cancelled) AND (NOT (EXISTS ( SELECT 1
                   FROM giveffektivt.charge c
                  WHERE (c.donation_id = d.donation_id)))))
          ORDER BY d.donor_id, d.is_membership, d.created_at DESC, d.donation_id DESC
        ), last_payment_by_email AS (
         SELECT DISTINCT ON (d.email, d.is_membership) d.email,
            d.is_membership,
            c.created_at
           FROM (recurring_donations d
             JOIN giveffektivt.charge c ON ((d.donation_id = c.donation_id)))
          WHERE (c.status = 'charged'::giveffektivt.charge_status)
          ORDER BY d.email, d.is_membership, c.created_at DESC, c.id DESC
        ), email_to_name AS (
         SELECT donor.email,
            max(donor.name) AS name
           FROM giveffektivt.donor
          WHERE (donor.name IS NOT NULL)
          GROUP BY donor.email
        )
 SELECT lc.donor_id,
    COALESCE(lc.name, en.name) AS name,
    lc.email,
    lc.amount,
    lc.is_membership,
    na.donation_id,
    na.created_at AS expired_at,
    ((now())::date - (na.created_at)::date) AS days_ago
   FROM (((last_charge lc
     JOIN never_activated na ON (((lc.donor_id = na.donor_id) AND (lc.is_membership = na.is_membership))))
     LEFT JOIN last_payment_by_email lp ON (((lc.email = lp.email) AND (lc.is_membership = lp.is_membership))))
     LEFT JOIN email_to_name en ON ((lc.email = en.email)))
  WHERE ((lc.status = 'error'::giveffektivt.charge_status) AND (na.created_at >= lc.created_at) AND ((lp.created_at IS NULL) OR (lp.created_at < lc.created_at)))
  ORDER BY na.created_at;


--
-- Name: crm_export; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.crm_export AS
 WITH emails AS (
         SELECT DISTINCT ON (p.email) p.email,
            p.created_at AS registered_at
           FROM ((giveffektivt.donor p
             JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
             LEFT JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
          WHERE ((c.status = 'charged'::giveffektivt.charge_status) OR (d.method = 'Bank transfer'::giveffektivt.payment_method))
          ORDER BY p.email, p.created_at
        ), names AS (
         SELECT DISTINCT ON (p.email) p.email,
            p.name
           FROM ((giveffektivt.donor p
             JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
             LEFT JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
          WHERE (((c.status = 'charged'::giveffektivt.charge_status) OR (d.method = 'Bank transfer'::giveffektivt.payment_method)) AND (p.name IS NOT NULL))
          ORDER BY p.email, COALESCE(c.created_at, d.created_at) DESC
        ), referral_codes AS (
         SELECT DISTINCT ON (p.email) p.email,
            d.referral_code
           FROM ((giveffektivt.donor p
             JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
             LEFT JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
          WHERE ((d.referral_code IS NOT NULL) AND ((c.status = 'charged'::giveffektivt.charge_status) OR (d.method = 'Bank transfer'::giveffektivt.payment_method)))
          ORDER BY p.email, COALESCE(c.created_at, d.created_at) DESC
        ), cvrs AS (
         SELECT DISTINCT ON (p.email) p.email,
            p.tin AS cvr
           FROM giveffektivt.donor p
          WHERE ((p.tin ~ '^\d{8}$'::text) AND ((p.country IS NULL) OR (p.country = 'Denmark'::text)))
          ORDER BY p.email, p.created_at
        ), ages AS (
         SELECT DISTINCT ON (p.email) p.email,
                CASE
                    WHEN ((p.tin ~ '^\d{6}-\d{4}$'::text) AND ((("substring"(p.tin, 3, 2))::integer >= 1) AND (("substring"(p.tin, 3, 2))::integer <= 12)) AND ((("substring"(p.tin, 1, 2))::integer >= 1) AND (("substring"(p.tin, 1, 2))::integer <= 31))) THEN date_part('year'::text, age((to_date((((((
                    CASE
                        WHEN ((("substring"(p.tin, 8, 4))::integer >= 0) AND (("substring"(p.tin, 8, 4))::integer <= 3999)) THEN
                        CASE
                            WHEN ((("substring"(p.tin, 5, 2))::integer >= 0) AND (("substring"(p.tin, 5, 2))::integer <= 36)) THEN '20'::text
                            ELSE '19'::text
                        END
                        WHEN ((("substring"(p.tin, 8, 4))::integer >= 4000) AND (("substring"(p.tin, 8, 4))::integer <= 4999)) THEN
                        CASE
                            WHEN ((("substring"(p.tin, 5, 2))::integer >= 0) AND (("substring"(p.tin, 5, 2))::integer <= 36)) THEN '20'::text
                            ELSE '19'::text
                        END
                        WHEN ((("substring"(p.tin, 8, 4))::integer >= 5000) AND (("substring"(p.tin, 8, 4))::integer <= 9999)) THEN
                        CASE
                            WHEN ((("substring"(p.tin, 5, 2))::integer >= 0) AND (("substring"(p.tin, 5, 2))::integer <= 57)) THEN '20'::text
                            ELSE '19'::text
                        END
                        ELSE NULL::text
                    END || "substring"(p.tin, 5, 2)) || '-'::text) || "substring"(p.tin, 3, 2)) || '-'::text) || "substring"(p.tin, 1, 2)), 'yyyy-mm-dd'::text))::timestamp with time zone))
                    ELSE NULL::double precision
                END AS age
           FROM giveffektivt.donor p
          WHERE (p.tin IS NOT NULL)
          ORDER BY p.email, p.created_at
        ), members AS (
         SELECT DISTINCT ON (charged_memberships_internal.donor_id) charged_memberships_internal.donor_id,
            charged_memberships_internal.email,
            charged_memberships_internal.name
           FROM giveffektivt.charged_memberships_internal
          WHERE (charged_memberships_internal.charged_at >= (now() - '1 year'::interval))
        ), member_emails AS (
         SELECT DISTINCT ON (members.email) members.email,
            members.name
           FROM members
        ), member_emails_including_past AS (
         SELECT DISTINCT ON (charged_memberships_internal.email) charged_memberships_internal.email,
            charged_memberships_internal.name
           FROM giveffektivt.charged_memberships_internal
        ), donations AS (
         SELECT charged_donations_internal.email,
            sum(charged_donations_internal.amount) AS total_donated,
            count(1) AS donations_count
           FROM giveffektivt.charged_donations_internal
          GROUP BY charged_donations_internal.email
        ), tax_deductible_donations AS (
         SELECT charged_donations_internal.email,
            sum(charged_donations_internal.amount) AS total_donated_this_year,
            GREATEST((0)::numeric, (( SELECT max_tax_deduction.value
                   FROM giveffektivt.max_tax_deduction
                  WHERE (max_tax_deduction.year = EXTRACT(year FROM now()))) - sum(charged_donations_internal.amount))) AS deductible_potential_this_year
           FROM giveffektivt.charged_donations_internal
          WHERE (charged_donations_internal.charged_at >= date_trunc('year'::text, now()))
          GROUP BY charged_donations_internal.email
        ), latest_donations AS (
         SELECT DISTINCT ON (charged_donations_internal.email) charged_donations_internal.email,
            charged_donations_internal.amount AS last_donated_amount,
            charged_donations_internal.method AS last_donated_method,
            charged_donations_internal.frequency AS last_donated_frequency,
            charged_donations_internal.tax_deductible AS last_donation_tax_deductible,
            charged_donations_internal.cancelled AS last_donation_cancelled,
            charged_donations_internal.charged_at AS last_donated_at
           FROM giveffektivt.charged_donations_internal
          ORDER BY charged_donations_internal.email, charged_donations_internal.charged_at DESC
        ), first_donations AS (
         SELECT d.email,
            min(d.charged_at) FILTER (WHERE (e.recipient = 'medlemskab'::giveffektivt.donation_recipient)) AS first_membership_at,
            min(d.charged_at) FILTER (WHERE (e.recipient <> 'medlemskab'::giveffektivt.donation_recipient)) AS first_donation_at,
            min(d.charged_at) FILTER (WHERE (d.frequency = 'monthly'::giveffektivt.donation_frequency)) AS first_monthly_donation_at
           FROM (giveffektivt.donations_overview_internal d
             JOIN giveffektivt.earmark e ON ((d.donation_id = e.donation_id)))
          WHERE (d.status = 'charged'::giveffektivt.charge_status)
          GROUP BY d.email
        ), has_gavebrev AS (
         SELECT p.email
           FROM (giveffektivt.gavebrev g
             JOIN giveffektivt.donor p ON ((g.donor_id = p.id)))
          WHERE ((g.started_at <= date_trunc('year'::text, now())) AND (g.stopped_at > date_trunc('year'::text, now())))
          GROUP BY p.email
        ), impact AS (
         SELECT donor_impact_report.email,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Helen Keller International'::text) THEN donor_impact_report.amount
                    ELSE (0)::numeric
                END) AS vitamin_a_amount,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Helen Keller International'::text) THEN donor_impact_report.units
                    ELSE (0)::numeric
                END) AS vitamin_a_units,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'New Incentives'::text) THEN donor_impact_report.amount
                    ELSE (0)::numeric
                END) AS vaccinations_amount,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'New Incentives'::text) THEN donor_impact_report.units
                    ELSE (0)::numeric
                END) AS vaccinations_units,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Against Malaria Foundation'::text) THEN donor_impact_report.amount
                    ELSE (0)::numeric
                END) AS bednets_amount,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Against Malaria Foundation'::text) THEN donor_impact_report.units
                    ELSE (0)::numeric
                END) AS bednets_units,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Malaria Consortium'::text) THEN donor_impact_report.amount
                    ELSE (0)::numeric
                END) AS malaria_medicine_amount,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Malaria Consortium'::text) THEN donor_impact_report.units
                    ELSE (0)::numeric
                END) AS malaria_medicine_units,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Give Directly'::text) THEN donor_impact_report.amount
                    ELSE (0)::numeric
                END) AS direct_transfer_amount,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'Give Directly'::text) THEN donor_impact_report.units
                    ELSE (0)::numeric
                END) AS direct_transfer_units,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'SCI Foundation'::text) THEN donor_impact_report.amount
                    ELSE (0)::numeric
                END) AS deworming_amount,
            sum(
                CASE
                    WHEN (donor_impact_report.transferred_to = 'SCI Foundation'::text) THEN donor_impact_report.units
                    ELSE (0)::numeric
                END) AS deworming_units,
            sum(donor_impact_report.lives) AS lives
           FROM giveffektivt.donor_impact_report
          GROUP BY donor_impact_report.email
        ), expired_memberships AS (
         SELECT DISTINCT ON (ir.email) ir.email,
            ir.donation_id AS expired_membership_id,
            ir.expired_at AS expired_membership_at
           FROM giveffektivt.ignored_renewals ir
          WHERE (ir.is_membership AND (NOT (EXISTS ( SELECT 1
                   FROM members m
                  WHERE (m.donor_id = ir.donor_id)))))
          ORDER BY ir.email, ir.expired_at DESC, ir.donation_id DESC
        ), expired_donations AS (
         SELECT DISTINCT ON (ignored_renewals.email) ignored_renewals.email,
            ignored_renewals.donation_id AS expired_donation_id,
            ignored_renewals.expired_at AS expired_donation_at
           FROM giveffektivt.ignored_renewals
          WHERE (NOT ignored_renewals.is_membership)
          ORDER BY ignored_renewals.email, ignored_renewals.expired_at DESC
        ), renewals AS (
         SELECT COALESCE(m.email, d.email) AS email,
            m.expired_membership_id,
            m.expired_membership_at,
            d.expired_donation_id,
            d.expired_donation_at
           FROM (expired_memberships m
             FULL JOIN expired_donations d USING (email))
        ), data AS (
         SELECT e.email,
            e.registered_at,
            n.name,
            rc.referral_code,
            c.cvr,
            a.age,
            COALESCE(d.total_donated, (0)::numeric) AS total_donated,
            COALESCE(d.donations_count, (0)::bigint) AS donations_count,
            l.last_donated_amount,
            COALESCE(l.last_donated_method,
                CASE
                    WHEN (EXISTS ( SELECT 1
                       FROM (giveffektivt.donor p_1
                         JOIN giveffektivt.donation d_1 ON ((d_1.donor_id = p_1.id)))
                      WHERE ((p_1.email = e.email) AND (d_1.method = 'Bank transfer'::giveffektivt.payment_method)))) THEN 'Bank transfer'::giveffektivt.payment_method
                    ELSE NULL::giveffektivt.payment_method
                END) AS last_donated_method,
            l.last_donated_frequency,
            l.last_donation_tax_deductible,
            l.last_donation_cancelled,
            l.last_donated_at,
            t.total_donated_this_year,
            t.deductible_potential_this_year,
            f.first_membership_at,
            f.first_donation_at,
            f.first_monthly_donation_at,
            (m.email IS NOT NULL) AS is_member,
            (p.email IS NOT NULL) AS is_past_member,
            (g.email IS NOT NULL) AS has_gavebrev,
            i.vitamin_a_amount,
            i.vitamin_a_units,
            i.vaccinations_amount,
            i.vaccinations_units,
            i.bednets_amount,
            i.bednets_units,
            i.malaria_medicine_amount,
            i.malaria_medicine_units,
            i.direct_transfer_amount,
            i.direct_transfer_units,
            i.deworming_amount,
            i.deworming_units,
            i.lives,
            r.expired_donation_id,
            r.expired_donation_at,
            r.expired_membership_id,
            r.expired_membership_at,
            q.acquisition
           FROM ((((((((((((((emails e
             LEFT JOIN names n ON ((n.email = e.email)))
             LEFT JOIN referral_codes rc ON ((rc.email = e.email)))
             LEFT JOIN ages a ON ((a.email = e.email)))
             LEFT JOIN donations d ON ((d.email = e.email)))
             LEFT JOIN tax_deductible_donations t ON ((t.email = e.email)))
             LEFT JOIN member_emails m ON ((m.email = e.email)))
             LEFT JOIN member_emails_including_past p ON ((p.email = e.email)))
             LEFT JOIN latest_donations l ON ((l.email = e.email)))
             LEFT JOIN first_donations f ON ((f.email = e.email)))
             LEFT JOIN has_gavebrev g ON ((g.email = e.email)))
             LEFT JOIN impact i ON ((i.email = e.email)))
             LEFT JOIN renewals r ON ((r.email = e.email)))
             LEFT JOIN cvrs c ON ((c.email = e.email)))
             LEFT JOIN giveffektivt.donor_acquisition q ON ((q.email = e.email)))
        )
 SELECT email,
    registered_at,
    name,
    referral_code,
    cvr,
    age,
    total_donated,
    donations_count,
    last_donated_amount,
    last_donated_method,
    last_donated_frequency,
    last_donation_tax_deductible,
    last_donation_cancelled,
    last_donated_at,
    total_donated_this_year,
    deductible_potential_this_year,
    first_membership_at,
    first_donation_at,
    first_monthly_donation_at,
    is_member,
    is_past_member,
    has_gavebrev,
    vitamin_a_amount,
    vitamin_a_units,
    vaccinations_amount,
    vaccinations_units,
    bednets_amount,
    bednets_units,
    malaria_medicine_amount,
    malaria_medicine_units,
    direct_transfer_amount,
    direct_transfer_units,
    deworming_amount,
    deworming_units,
    lives,
    expired_donation_id,
    expired_donation_at,
    expired_membership_id,
    expired_membership_at,
    acquisition
   FROM data
  WHERE ((email ~~ '%@%'::text) AND ((total_donated > (0)::numeric) OR is_member OR is_past_member OR has_gavebrev OR (EXISTS ( SELECT 1
           FROM (giveffektivt.donor p
             JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
          WHERE ((p.email = data.email) AND (d.method = 'Bank transfer'::giveffektivt.payment_method))))));


--
-- Name: donations_to_create_charges; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donations_to_create_charges AS
 SELECT donation_id,
    frequency,
    last_charge,
    next_charge
   FROM ( SELECT DISTINCT ON (d.id) d.id AS donation_id,
            d.frequency,
            c.created_at AS last_charge,
                CASE
                    WHEN (d.frequency = 'monthly'::giveffektivt.donation_frequency) THEN (c.created_at + '1 mon'::interval)
                    WHEN (d.frequency = 'yearly'::giveffektivt.donation_frequency) THEN (c.created_at + '1 year'::interval)
                    ELSE NULL::timestamp with time zone
                END AS next_charge
           FROM (giveffektivt.donation d
             JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
          WHERE ((d.gateway = ANY (ARRAY['Quickpay'::giveffektivt.payment_gateway, 'Scanpay'::giveffektivt.payment_gateway])) AND (NOT d.cancelled) AND (d.frequency = ANY (ARRAY['monthly'::giveffektivt.donation_frequency, 'yearly'::giveffektivt.donation_frequency])))
          ORDER BY d.id, c.created_at DESC) s
  WHERE (next_charge <= now());


--
-- Name: donations_to_create_retry_charges; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donations_to_create_retry_charges AS
 WITH latest_charges AS (
         SELECT DISTINCT ON (charge.donation_id) charge.id,
            charge.donation_id,
            charge.short_id,
            charge.status,
            charge.gateway_metadata,
            charge.created_at,
            charge.updated_at,
            charge.retry,
            charge.company_receipt_status,
            charge.bank_transaction_id,
            charge.received_at
           FROM giveffektivt.charge
          ORDER BY charge.donation_id, charge.created_at DESC, charge.updated_at DESC, charge.id DESC
        )
 SELECT lc.donation_id,
    (lc.retry + (1)::numeric) AS retry
   FROM (latest_charges lc
     JOIN giveffektivt.donation d ON ((lc.donation_id = d.id)))
  WHERE ((NOT d.cancelled) AND (d.frequency <> 'once'::giveffektivt.donation_frequency) AND (lc.status = 'error'::giveffektivt.charge_status) AND (lc.retry < (2)::numeric) AND (lc.updated_at <= (now() - '1 day'::interval)));


--
-- Name: donations_to_email; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.donations_to_email AS
 WITH latest_charge AS (
         SELECT DISTINCT ON (charge.donation_id) charge.donation_id,
            charge.id,
            charge.status
           FROM giveffektivt.charge
          ORDER BY charge.donation_id, charge.created_at DESC
        ), earmark_details AS (
         SELECT earmark.donation_id,
            jsonb_agg(jsonb_build_object('recipient', earmark.recipient, 'amount', earmark.amount) ORDER BY earmark.recipient) AS earmarks
           FROM giveffektivt.earmark
          GROUP BY earmark.donation_id
        )
 SELECT d.id,
    p.email,
    d.amount,
    ed.earmarks,
    d.frequency,
    d.tax_deductible,
    d.referral_code,
    (NOT (EXISTS ( SELECT 1
           FROM giveffektivt.charged_memberships_internal m
          WHERE ((m.donor_id = d.donor_id) AND (m.charged_at >= (now() - '1 year'::interval)))))) AS suggest_membership
   FROM (((giveffektivt.donor p
     JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
     JOIN latest_charge c ON ((c.donation_id = d.id)))
     JOIN earmark_details ed ON ((ed.donation_id = d.id)))
  WHERE ((d.emailed = 'no'::giveffektivt.emailed_status) AND ((c.status = 'charged'::giveffektivt.charge_status) OR ((d.method = 'MobilePay'::giveffektivt.payment_method) AND (d.frequency <> 'once'::giveffektivt.donation_frequency) AND (c.status <> 'error'::giveffektivt.charge_status))));


--
-- Name: failed_recurring_donations; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.failed_recurring_donations AS
 WITH single_recipient AS (
         SELECT earmark.donation_id,
                CASE
                    WHEN (count(*) = 1) THEN max(earmark.recipient)
                    ELSE NULL::giveffektivt.donation_recipient
                END AS recipient
           FROM giveffektivt.earmark
          GROUP BY earmark.donation_id
        )
 SELECT failed_at,
    charge_id,
    short_id,
    amount,
    method,
    gateway,
    donor_id,
    donor_name,
    donor_email,
    donation_id,
    gateway_metadata,
    recipient,
    frequency,
    tax_deductible,
    fundraiser_id,
    message,
    status
   FROM ( SELECT DISTINCT ON (d.id) c.created_at AS failed_at,
            c.id AS charge_id,
            c.short_id,
            d.amount,
            d.method,
            d.gateway,
            p.id AS donor_id,
            p.name AS donor_name,
            p.email AS donor_email,
            d.id AS donation_id,
            d.gateway_metadata,
            sr.recipient,
            d.frequency,
            d.tax_deductible,
            d.fundraiser_id,
            d.message,
            c.status
           FROM (((giveffektivt.donation d
             JOIN giveffektivt.donor p ON ((d.donor_id = p.id)))
             JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
             LEFT JOIN single_recipient sr ON ((sr.donation_id = d.id)))
          WHERE ((d.gateway = ANY (ARRAY['Quickpay'::giveffektivt.payment_gateway, 'Scanpay'::giveffektivt.payment_gateway])) AND (NOT d.cancelled) AND (d.frequency = ANY (ARRAY['monthly'::giveffektivt.donation_frequency, 'yearly'::giveffektivt.donation_frequency])) AND (d.subscription_confirmed_at IS NOT NULL))
          ORDER BY d.id, c.created_at DESC) s
  WHERE (status = 'error'::giveffektivt.charge_status)
  ORDER BY failed_at DESC;


--
-- Name: failed_recurring_donations_to_auto_renew; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.failed_recurring_donations_to_auto_renew AS
 WITH latest_charges AS (
         SELECT c.donation_id AS id,
            c.status,
            (EXISTS ( SELECT 1
                   FROM giveffektivt.earmark e
                  WHERE ((e.donation_id = d.id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient)))) AS is_membership,
            row_number() OVER (PARTITION BY c.donation_id ORDER BY c.created_at DESC, c.id DESC) AS rn
           FROM (giveffektivt.donation d
             JOIN giveffektivt.charge c ON ((c.donation_id = d.id)))
          WHERE ((d.frequency = ANY (ARRAY['monthly'::giveffektivt.donation_frequency, 'yearly'::giveffektivt.donation_frequency])) AND (NOT d.cancelled))
        )
 SELECT id
   FROM latest_charges
  WHERE (rn <=
        CASE
            WHEN is_membership THEN 6
            ELSE 6
        END)
  GROUP BY id, is_membership
 HAVING ((count(*) =
        CASE
            WHEN is_membership THEN 6
            ELSE 6
        END) AND bool_and((status = 'error'::giveffektivt.charge_status)))
  ORDER BY id;


--
-- Name: fundraiser_activity_checkin; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.fundraiser_activity_checkin (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    fundraiser_id uuid NOT NULL,
    amount numeric NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: gateway_webhook; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.gateway_webhook (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    gateway giveffektivt.payment_gateway NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: gavebrev_checkins_to_create; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.gavebrev_checkins_to_create AS
 WITH eligible_years AS (
         SELECT DISTINCT g.donor_id,
            (y.year)::numeric AS year
           FROM (giveffektivt.gavebrev g
             CROSS JOIN LATERAL generate_series((EXTRACT(year FROM g.started_at))::integer, (EXTRACT(year FROM CURRENT_DATE))::integer) y(year))
          WHERE ((g.status = 'signed'::giveffektivt.gavebrev_status) AND (g.started_at < make_date((y.year + 1), 1, 1)) AND (g.stopped_at > make_date(y.year, 1, 1)))
        )
 SELECT e.donor_id,
    e.year,
    COALESCE(c.income_verified, c.income_preliminary, c.income_inferred) AS income_inferred
   FROM ((eligible_years e
     LEFT JOIN giveffektivt.gavebrev_checkin existing ON (((existing.donor_id = e.donor_id) AND (existing.year = e.year))))
     LEFT JOIN LATERAL ( SELECT c_1.income_verified,
            c_1.income_preliminary,
            c_1.income_inferred
           FROM giveffektivt.gavebrev_checkin c_1
          WHERE ((c_1.donor_id = e.donor_id) AND (c_1.year < e.year))
          ORDER BY c_1.year DESC
         LIMIT 1) c ON (true))
  WHERE (existing.id IS NULL);


--
-- Name: general_assembly_voting_code; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.general_assembly_voting_code (
    code text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: gwwc_money_moved; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.gwwc_money_moved AS
 SELECT to_char(cdt.charged_at, 'YYYY-MM'::text) AS month,
    (t.recipient ||
        CASE
            WHEN (min(t.created_at) < '2024-11-29 00:00:00+00'::timestamp with time zone) THEN ' (via GiveWell)'::text
            ELSE ''::text
        END) AS recipient,
    'GHD'::text AS cause,
    sum(cdt.amount) AS amount
   FROM (giveffektivt.charged_donations_by_transfer_internal cdt
     LEFT JOIN giveffektivt.transfer t ON ((cdt.transfer_id = t.id)))
  GROUP BY (to_char(cdt.charged_at, 'YYYY-MM'::text)), t.recipient
  ORDER BY (to_char(cdt.charged_at, 'YYYY-MM'::text));


--
-- Name: transfer_pending; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.transfer_pending AS
 SELECT c.created_at AS charged_at,
    a.amount,
    a.earmark
   FROM ((giveffektivt.charge_earmark_allocations a
     JOIN giveffektivt.charge c ON ((c.id = a.charge_id)))
     JOIN giveffektivt.donation d ON ((d.id = a.donation_id)))
  WHERE ((a.transfer_id IS NULL) AND ((c.received_at IS NOT NULL) OR (NOT COALESCE((d.gateway_metadata ? 'quickpay_legacy'::text), false))))
  ORDER BY c.created_at;


--
-- Name: kpi; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.kpi AS
 WITH dkk_total AS (
         SELECT round(sum(charged_donations_internal.amount)) AS dkk_total
           FROM giveffektivt.charged_donations_internal
        ), dkk_total_ops AS (
         SELECT max(bank_budget.available) AS dkk_total_ops
           FROM giveffektivt.bank_budget
        ), dkk_pending_transfer AS (
         SELECT COALESCE(( SELECT sum(pending_by_receipt.dkk_total) AS sum
                   FROM giveffektivt.pending_by_receipt
                  WHERE pending_by_receipt.received), (0)::numeric) AS dkk_pending_transfer,
            floor(EXTRACT(epoch FROM (now() - min(transfer_pending.charged_at)))) AS oldest_pending_donation_age
           FROM giveffektivt.transfer_pending
        ), dkk_pending_transfer_ops AS (
         SELECT COALESCE(round(sum(transfer_pending.amount) FILTER (WHERE (transfer_pending.earmark = 'drift'::giveffektivt.donation_recipient))), (0)::numeric) AS dkk_pending_transfer_ops,
            COALESCE(round(sum(transfer_pending.amount) FILTER (WHERE (transfer_pending.earmark = 'medlemskab'::giveffektivt.donation_recipient))), (0)::numeric) AS dkk_pending_transfer_membership
           FROM giveffektivt.transfer_pending
        ), dkk_last_30_days AS (
         SELECT round(sum(charged_donations_internal.amount)) AS dkk_last_30_days
           FROM giveffektivt.charged_donations_internal
          WHERE (charged_donations_internal.charged_at >= (date_trunc('day'::text, now()) - '30 days'::interval))
        ), dkk_recurring_next_year AS (
         SELECT ((12)::numeric * sum(c1.amount)) AS dkk_recurring_next_year
           FROM ( SELECT DISTINCT ON (charged_or_created_donations.donation_id) charged_or_created_donations.amount
                   FROM giveffektivt.charged_or_created_donations
                  WHERE ((charged_or_created_donations.frequency = 'monthly'::giveffektivt.donation_frequency) AND (NOT charged_or_created_donations.cancelled) AND (charged_or_created_donations.charged_at >= (date_trunc('month'::text, now()) - '1 mon'::interval)))) c1
        ), members_confirmed AS (
         SELECT (count(DISTINCT charged_memberships_internal.tin))::numeric AS members_confirmed
           FROM giveffektivt.charged_memberships_internal
          WHERE (charged_memberships_internal.charged_at >= date_trunc('year'::text, now()))
        ), members_pending_renewal AS (
         SELECT (count(*))::numeric AS members_pending_renewal
           FROM ( SELECT DISTINCT ON (charged_memberships_internal.tin) charged_memberships_internal.tin,
                    charged_memberships_internal.charged_at
                   FROM giveffektivt.charged_memberships_internal
                  WHERE (NOT charged_memberships_internal.cancelled)
                  ORDER BY charged_memberships_internal.tin, charged_memberships_internal.charged_at DESC) a
          WHERE (a.charged_at < date_trunc('year'::text, now()))
        ), monthly_donors AS (
         SELECT (count(DISTINCT charged_or_created_donations.donation_id))::numeric AS monthly_donors
           FROM giveffektivt.charged_or_created_donations
          WHERE ((charged_or_created_donations.frequency = 'monthly'::giveffektivt.donation_frequency) AND (NOT charged_or_created_donations.cancelled) AND (charged_or_created_donations.charged_at >= (date_trunc('month'::text, now()) - '1 mon'::interval)))
        ), number_of_donors AS (
         SELECT sum(unnamed_subquery.donors) AS number_of_donors
           FROM ( SELECT charged_donations_internal.email,
                        CASE
                            WHEN (count(DISTINCT charged_donations_internal.tin) = 0) THEN (1)::bigint
                            ELSE count(DISTINCT charged_donations_internal.tin)
                        END AS donors
                   FROM giveffektivt.charged_donations_internal
                  GROUP BY charged_donations_internal.email) unnamed_subquery
        ), number_of_gavebrev AS (
         SELECT (count(1))::numeric AS number_of_gavebrev
           FROM giveffektivt.gavebrev
          WHERE ((gavebrev.status = 'signed'::giveffektivt.gavebrev_status) AND (gavebrev.started_at <= now()) AND (gavebrev.stopped_at > now()))
        ), is_max_tax_deduction_known AS (
         SELECT ((max(max_tax_deduction.year) = EXTRACT(year FROM now())))::integer AS is_max_tax_deduction_known
           FROM giveffektivt.max_tax_deduction
        ), oldest_stopped_donation_age AS (
         SELECT floor(EXTRACT(epoch FROM (now() - min(unnamed_subquery.max_charged_at)))) AS oldest_stopped_donation_age
           FROM ( SELECT max(donations_overview_internal.charged_at) AS max_charged_at
                   FROM giveffektivt.donations_overview_internal
                  WHERE (donations_overview_internal.status = 'charged'::giveffektivt.charge_status)
                  GROUP BY donations_overview_internal.email) unnamed_subquery
        ), gavebrev_kpi_checkins AS (
         SELECT gavebrev_checkin.donor_id,
            gavebrev_checkin.year,
            gavebrev_checkin.income_preliminary,
            gavebrev_checkin.income_verified,
            gavebrev_checkin.percentage_tier_threshold
           FROM giveffektivt.gavebrev_checkin
        UNION ALL
         SELECT gavebrev_checkins_to_create.donor_id,
            gavebrev_checkins_to_create.year,
            NULL::numeric,
            NULL::numeric,
            NULL::numeric
           FROM giveffektivt.gavebrev_checkins_to_create
        ), missing_gavebrev_income_proof AS (
         SELECT (count(DISTINCT c.donor_id))::numeric AS missing_gavebrev_income_proof
           FROM gavebrev_kpi_checkins c
          WHERE ((c.income_verified IS NULL) AND (CURRENT_DATE > make_date(((c.year)::integer + 1), 3, 15)) AND (EXISTS ( SELECT 1
                   FROM giveffektivt.gavebrev g
                  WHERE ((g.donor_id = c.donor_id) AND (g.status = 'signed'::giveffektivt.gavebrev_status) AND (g.started_at < make_date(((c.year)::integer + 1), 1, 1)) AND (g.stopped_at > make_date((c.year)::integer, 1, 1))))))
        ), missing_gavebrev_preliminary_income AS (
         SELECT (count(DISTINCT c.donor_id))::numeric AS missing_gavebrev_preliminary_income
           FROM gavebrev_kpi_checkins c
          WHERE ((c.income_preliminary IS NULL) AND (c.income_verified IS NULL) AND (c.year = (((EXTRACT(year FROM CURRENT_DATE))::integer -
                CASE
                    WHEN (CURRENT_DATE >= make_date((EXTRACT(year FROM CURRENT_DATE))::integer, 12, 1)) THEN 0
                    ELSE 1
                END))::numeric) AND (EXISTS ( SELECT 1
                   FROM giveffektivt.gavebrev g
                  WHERE ((g.donor_id = c.donor_id) AND (g.status = 'signed'::giveffektivt.gavebrev_status) AND (g.started_at < make_date(((c.year)::integer + 1), 1, 1)) AND (g.stopped_at > make_date((c.year)::integer, 1, 1))))))
        ), missing_gavebrev_percentage_tier_threshold AS (
         SELECT (count(DISTINCT c.donor_id))::numeric AS missing_gavebrev_percentage_tier_threshold
           FROM gavebrev_kpi_checkins c
          WHERE ((c.percentage_tier_threshold IS NULL) AND (c.year = (((EXTRACT(year FROM CURRENT_DATE))::integer -
                CASE
                    WHEN (CURRENT_DATE >= make_date((EXTRACT(year FROM CURRENT_DATE))::integer, 12, 1)) THEN 0
                    ELSE 1
                END))::numeric) AND (EXISTS ( SELECT 1
                   FROM giveffektivt.gavebrev g
                  WHERE ((g.donor_id = c.donor_id) AND (g.status = 'signed'::giveffektivt.gavebrev_status) AND (g.percentage_above_threshold IS NOT NULL) AND (g.started_at < make_date(((c.year)::integer + 1), 1, 1)) AND (g.stopped_at > make_date((c.year)::integer, 1, 1))))))
        ), pending_skat_update AS (
         SELECT (count(1))::numeric AS pending_skat_update
           FROM giveffektivt.annual_tax_report_pending_update
          WHERE (annual_tax_report_pending_update.year < EXTRACT(year FROM CURRENT_DATE))
        )
 SELECT dkk_total.dkk_total,
    dkk_total_ops.dkk_total_ops,
    dkk_pending_transfer.dkk_pending_transfer,
    dkk_pending_transfer.oldest_pending_donation_age,
    dkk_pending_transfer_ops.dkk_pending_transfer_ops,
    dkk_pending_transfer_ops.dkk_pending_transfer_membership,
    dkk_last_30_days.dkk_last_30_days,
    dkk_recurring_next_year.dkk_recurring_next_year,
    members_confirmed.members_confirmed,
    members_pending_renewal.members_pending_renewal,
    monthly_donors.monthly_donors,
    number_of_donors.number_of_donors,
    number_of_gavebrev.number_of_gavebrev,
    is_max_tax_deduction_known.is_max_tax_deduction_known,
    oldest_stopped_donation_age.oldest_stopped_donation_age,
    missing_gavebrev_income_proof.missing_gavebrev_income_proof,
    missing_gavebrev_preliminary_income.missing_gavebrev_preliminary_income,
    missing_gavebrev_percentage_tier_threshold.missing_gavebrev_percentage_tier_threshold,
    pending_skat_update.pending_skat_update
   FROM dkk_total,
    dkk_total_ops,
    dkk_pending_transfer,
    dkk_pending_transfer_ops,
    dkk_last_30_days,
    dkk_recurring_next_year,
    members_confirmed,
    members_pending_renewal,
    monthly_donors,
    number_of_donors,
    number_of_gavebrev,
    is_max_tax_deduction_known,
    oldest_stopped_donation_age,
    missing_gavebrev_income_proof,
    missing_gavebrev_preliminary_income,
    missing_gavebrev_percentage_tier_threshold,
    pending_skat_update;


--
-- Name: provider_payout; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.provider_payout (
    key text NOT NULL,
    kind text NOT NULL,
    paid date NOT NULL,
    amount numeric(16,2) NOT NULL,
    reference text,
    CONSTRAINT provider_payout_amount_check CHECK ((amount > (0)::numeric)),
    CONSTRAINT provider_payout_kind_check CHECK ((kind = ANY (ARRAY['clearhaus'::text, 'mobilepay'::text])))
);


--
-- Name: renew_donations_to_email; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.renew_donations_to_email AS
 WITH single_recipient AS (
         SELECT earmark.donation_id,
                CASE
                    WHEN (count(*) = 1) THEN max(earmark.recipient)
                    ELSE NULL::giveffektivt.donation_recipient
                END AS recipient
           FROM giveffektivt.earmark
          GROUP BY earmark.donation_id
        )
 SELECT d.id,
    p.email,
    p.name,
    sr.recipient
   FROM ((giveffektivt.donor p
     JOIN giveffektivt.donation d ON ((d.donor_id = p.id)))
     LEFT JOIN single_recipient sr ON ((sr.donation_id = d.id)))
  WHERE (d.emailed = 'renew-no'::giveffektivt.emailed_status);


--
-- Name: transfer_overview_allocations; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.transfer_overview_allocations AS
 SELECT t.id AS transfer_id,
    t.earmark,
    t.recipient,
    t.unit,
    t.created_at,
    t.bank_transaction_id,
    t.exchange_rate,
    t.unit_cost_external,
    t.unit_cost_conversion,
    t.life_cost_external,
    cdt.amount,
    c.created_at AS charged_at
   FROM ((giveffektivt.charge_earmark_allocations cdt
     JOIN giveffektivt.charge c ON ((c.id = cdt.charge_id)))
     JOIN giveffektivt.transfer t ON (((cdt.transfer_id = t.id) OR ((cdt.transfer_id IS NULL) AND (cdt.earmark = t.earmark) AND (cdt.earmark <> 'andet'::giveffektivt.donation_recipient) AND (t.created_at > now())))));


--
-- Name: results_monthly_outputs; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.results_monthly_outputs AS
 SELECT round(sum(transfer_overview_allocations.amount)) AS total_dkk,
    transfer_overview_allocations.earmark,
        CASE
            WHEN (transfer_overview_allocations.created_at > now()) THEN 'Næste overførsel'::text
            ELSE to_char(transfer_overview_allocations.created_at, 'yyyy-mm-dd'::text)
        END AS transferred_at,
    transfer_overview_allocations.unit,
    round(((sum(transfer_overview_allocations.amount) / max(transfer_overview_allocations.exchange_rate)) / (max(transfer_overview_allocations.unit_cost_external) / max(transfer_overview_allocations.unit_cost_conversion))), 1) AS unit_impact,
    (
        CASE
            WHEN (transfer_overview_allocations.created_at > now()) THEN 'Forventet: '::text
            ELSE ''::text
        END || transfer_overview_allocations.recipient) AS recipient
   FROM giveffektivt.transfer_overview_allocations
  WHERE (transfer_overview_allocations.earmark <> ALL (ARRAY['drift'::giveffektivt.donation_recipient, 'medlemskab'::giveffektivt.donation_recipient]))
  GROUP BY transfer_overview_allocations.transfer_id, transfer_overview_allocations.earmark, transfer_overview_allocations.recipient, transfer_overview_allocations.unit, transfer_overview_allocations.created_at
UNION ALL
 SELECT round(sum(charged_donations_by_transfer_internal.amount)) AS total_dkk,
    charged_donations_by_transfer_internal.earmark,
    ((date_trunc('month'::text, charged_donations_by_transfer_internal.charged_at))::date)::text AS transferred_at,
    'kr. til vores arbejde og vækst'::text AS unit,
    round(sum(charged_donations_by_transfer_internal.amount)) AS unit_impact,
    'Giv Effektivt'::text AS recipient
   FROM giveffektivt.charged_donations_by_transfer_internal
  WHERE (charged_donations_by_transfer_internal.earmark = 'drift'::giveffektivt.donation_recipient)
  GROUP BY charged_donations_by_transfer_internal.earmark, ((date_trunc('month'::text, charged_donations_by_transfer_internal.charged_at))::date)::text
  ORDER BY 3, 1 DESC;


--
-- Name: schedule_memberships_charges; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.schedule_memberships_charges AS
 SELECT donor_id,
    name,
    email,
    address,
    postcode,
    city,
    country,
    tin,
    birthday,
    donor_created_at,
    donor_updated_at,
    donation_id,
    frequency,
    amount,
    earmarks,
    cancelled,
    subscription_confirmed_at,
    method,
    gateway,
    donation_gateway_metadata,
    tax_deductible,
    fundraiser_id,
    referral_code,
    donation_emailed,
    donation_created_at,
    donation_updated_at,
    charge_id,
    charge_short_id,
    status,
    retry,
    charge_gateway_metadata,
    company_receipt_status,
    charged_at,
    charge_updated_at,
    next_year_to_charge_at,
        CASE
            WHEN ((method = 'MobilePay'::giveffektivt.payment_method) AND (EXTRACT(year FROM charged_at) = EXTRACT(year FROM CURRENT_DATE))) THEN next_year_to_charge_at
            WHEN ((method = 'Credit card'::giveffektivt.payment_method) AND (next_year_to_charge_at < (charged_at + '395 days'::interval))) THEN next_year_to_charge_at
            ELSE (next_year_to_charge_at - '1 year'::interval)
        END AS next_charged_at
   FROM ( SELECT DISTINCT ON (d.donation_id) d.donor_id,
            d.name,
            d.email,
            d.address,
            d.postcode,
            d.city,
            d.country,
            d.tin,
            d.birthday,
            d.donor_created_at,
            d.donor_updated_at,
            d.donation_id,
            d.frequency,
            d.amount,
            d.earmarks,
            d.cancelled,
            d.subscription_confirmed_at,
            d.method,
            d.gateway,
            d.donation_gateway_metadata,
            d.tax_deductible,
            d.fundraiser_id,
            d.referral_code,
            d.donation_emailed,
            d.donation_created_at,
            d.donation_updated_at,
            d.charge_id,
            d.charge_short_id,
            d.status,
            d.retry,
            d.charge_gateway_metadata,
            d.company_receipt_status,
            d.charged_at,
            d.charge_updated_at,
            ((make_date(((EXTRACT(year FROM CURRENT_DATE))::integer + 1), 4, 5) + (d.charged_at)::time without time zone))::timestamp with time zone AS next_year_to_charge_at
           FROM giveffektivt.donations_overview d
          WHERE ((NOT d.cancelled) AND (EXISTS ( SELECT 1
                   FROM giveffektivt.earmark e
                  WHERE ((e.donation_id = d.donation_id) AND (e.recipient = 'medlemskab'::giveffektivt.donation_recipient)))))
          ORDER BY d.donation_id, d.charged_at DESC, d.charge_id) m
  WHERE (status = 'charged'::giveffektivt.charge_status)
  ORDER BY charged_at;


--
-- Name: schema_migrations; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.schema_migrations (
    version character varying(128) NOT NULL
);


--
-- Name: skat_export_draft; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.skat_export_draft (
    active boolean DEFAULT true NOT NULL,
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    year integer NOT NULL,
    rows jsonb NOT NULL,
    total numeric NOT NULL,
    ledger_version text NOT NULL,
    CONSTRAINT skat_export_draft_active_check CHECK (active)
);


--
-- Name: skat_gaveskema; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.skat_gaveskema (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    year numeric NOT NULL,
    count_donors_donated_min_200_kr numeric NOT NULL,
    count_members numeric NOT NULL,
    amount_donated_a numeric NOT NULL,
    amount_donated_l numeric NOT NULL,
    amount_donated_total numeric NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: time_distribution_daily; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.time_distribution_daily AS
 WITH buckets AS (
         SELECT bucket_table.frequency,
            bucket_table.start,
            bucket_table.stop,
            bucket_table.bucket
           FROM ( VALUES ('once'::giveffektivt.donation_frequency,0,1000,'small'::text), ('once'::giveffektivt.donation_frequency,1000,6000,'medium'::text), ('once'::giveffektivt.donation_frequency,6000,24000,'large'::text), ('once'::giveffektivt.donation_frequency,24000,'999999999999'::bigint,'major'::text), ('monthly'::giveffektivt.donation_frequency,0,200,'small'::text), ('monthly'::giveffektivt.donation_frequency,200,500,'medium'::text), ('monthly'::giveffektivt.donation_frequency,500,2000,'large'::text), ('monthly'::giveffektivt.donation_frequency,2000,'999999999999'::bigint,'major'::text)) bucket_table(frequency, start, stop, bucket)
        ), monthly_donations_charged_exactly_once AS (
         SELECT unnamed_subquery.donation_id
           FROM ( SELECT charged_donations_internal.donation_id,
                    bool_or(charged_donations_internal.cancelled) AS cancelled,
                    count(charged_donations_internal.charge_id) AS number_of_donations,
                    max(charged_donations_internal.charged_at) AS last_donated_at
                   FROM giveffektivt.charged_donations_internal
                  WHERE (charged_donations_internal.frequency = 'monthly'::giveffektivt.donation_frequency)
                  GROUP BY charged_donations_internal.donation_id) unnamed_subquery
          WHERE ((unnamed_subquery.number_of_donations = 1) AND (unnamed_subquery.cancelled OR (unnamed_subquery.last_donated_at < (now() - '40 days'::interval))))
        ), successful_charges AS (
         SELECT a_1.period,
            a_1.month,
            a_1.charged_at,
            a_1.email,
            a_1.donation_id,
            a_1.cancelled,
            a_1.amount,
            a_1.method,
            a_1.frequency,
            b_1.bucket
           FROM (( SELECT date_trunc('day'::text, cd.charged_at) AS period,
                    date_trunc('day'::text, cd.charged_at) AS month,
                    cd.charged_at,
                    cd.email,
                    cd.donation_id,
                    cd.cancelled,
                    cd.amount,
                    cd.method,
                        CASE
                            WHEN (EXISTS ( SELECT 1
                               FROM monthly_donations_charged_exactly_once m
                              WHERE (cd.donation_id = m.donation_id))) THEN 'once'::giveffektivt.donation_frequency
                            ELSE cd.frequency
                        END AS frequency
                   FROM giveffektivt.charged_donations_internal cd) a_1
             JOIN buckets b_1 ON (((a_1.frequency = b_1.frequency) AND (a_1.amount > (b_1.start)::numeric) AND (a_1.amount <= (b_1.stop)::numeric))))
        ), first_time_by_email AS (
         SELECT charged_donations_internal.email,
            date_trunc('day'::text, min(charged_donations_internal.charged_at)) AS period
           FROM giveffektivt.charged_donations_internal
          GROUP BY charged_donations_internal.email
        ), first_time_donations AS (
         SELECT first_time_by_email.period,
            count(1) AS payments
           FROM first_time_by_email
          GROUP BY first_time_by_email.period
        ), changed_donations AS (
         WITH successful_charges AS (
                 SELECT s.period,
                    s.month,
                    s.charged_at,
                    s.email,
                    s.donation_id,
                    s.cancelled,
                    s.amount,
                    s.method,
                    s.frequency,
                    s.bucket
                   FROM successful_charges s
                  WHERE (NOT (EXISTS ( SELECT
                           FROM giveffektivt.donation d_1
                          WHERE ((d_1.id = s.donation_id) AND (d_1.method = 'Bank transfer'::giveffektivt.payment_method) AND (d_1.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d_1.gateway_metadata ? 'bank_msg'::text)))))
                ), stopped_monthly_donations AS (
                 SELECT a_1.email,
                    date_trunc('day'::text, (a_1.last_donated_at + '1 mon'::interval)) AS stop_period,
                    (- sum(a_1.amount)) AS amount,
                    a_1.frequency
                   FROM ( SELECT DISTINCT ON (s.donation_id) s.email,
                            s.charged_at AS last_donated_at,
                            s.amount,
                            s.frequency,
                            s.cancelled
                           FROM successful_charges s
                          WHERE (s.frequency = 'monthly'::giveffektivt.donation_frequency)
                          ORDER BY s.donation_id, s.charged_at DESC) a_1
                  WHERE (((a_1.last_donated_at + '40 days'::interval) < now()) OR a_1.cancelled)
                  GROUP BY a_1.email, (date_trunc('day'::text, (a_1.last_donated_at + '1 mon'::interval))), a_1.frequency
                ), started_donations AS (
                 SELECT unnamed_subquery.email,
                    unnamed_subquery.period AS start_period,
                    sum(unnamed_subquery.amount) AS amount,
                    unnamed_subquery.frequency
                   FROM ( SELECT DISTINCT ON (successful_charges.donation_id) successful_charges.email,
                            successful_charges.period,
                            successful_charges.amount,
                            successful_charges.frequency
                           FROM successful_charges
                          ORDER BY successful_charges.donation_id, successful_charges.charged_at) unnamed_subquery
                  GROUP BY unnamed_subquery.email, unnamed_subquery.period, unnamed_subquery.frequency
                ), changed_donations AS (
                 SELECT a_1.period,
                    a_1.frequency,
                    a_1.amount,
                    b_1.bucket
                   FROM (( SELECT COALESCE(a_2.start_period, b_2.stop_period) AS period,
                            COALESCE(a_2.frequency, b_2.frequency) AS frequency,
                            (sum(COALESCE(a_2.amount, (0)::numeric)) + sum(COALESCE(b_2.amount, (0)::numeric))) AS amount
                           FROM (started_donations a_2
                             FULL JOIN stopped_monthly_donations b_2 ON (((a_2.email = b_2.email) AND (a_2.frequency = b_2.frequency) AND (date_trunc('day'::text, a_2.start_period) = date_trunc('day'::text, b_2.stop_period)))))
                          GROUP BY COALESCE(a_2.email, b_2.email), COALESCE(a_2.frequency, b_2.frequency), COALESCE(a_2.start_period, b_2.stop_period)) a_1
                     JOIN buckets b_1 ON (((a_1.frequency = b_1.frequency) AND (abs(a_1.amount) > (b_1.start)::numeric) AND (abs(a_1.amount) <= (b_1.stop)::numeric))))
                )
         SELECT changed_donations.period,
            changed_donations.frequency,
            changed_donations.amount,
            changed_donations.bucket
           FROM changed_donations
        UNION ALL
         SELECT date_trunc('day'::text, e.charged_at) AS date_trunc,
            e.frequency,
            e.amount,
            b_1.bucket
           FROM (giveffektivt.bank_value_events e
             JOIN buckets b_1 ON (((e.frequency = b_1.frequency) AND (abs(e.amount) > (b_1.start)::numeric) AND (abs(e.amount) <= (b_1.stop)::numeric))))
        ), value_added_lost AS (
         SELECT changed_donations.period,
            changed_donations.frequency,
            changed_donations.bucket,
            sum(((changed_donations.amount * (
                CASE
                    WHEN (changed_donations.amount > (0)::numeric) THEN 1
                    ELSE 0
                END)::numeric) * (
                CASE
                    WHEN (changed_donations.frequency = 'monthly'::giveffektivt.donation_frequency) THEN 18
                    ELSE 1
                END)::numeric)) AS value_added,
            sum(((changed_donations.amount * (
                CASE
                    WHEN (changed_donations.amount < (0)::numeric) THEN 1
                    ELSE 0
                END)::numeric) * (18)::numeric)) AS value_lost
           FROM changed_donations
          GROUP BY changed_donations.period, changed_donations.frequency, changed_donations.bucket
        ), payments AS (
         SELECT successful_charges.period,
            sum(successful_charges.amount) AS amount,
            count(DISTINCT successful_charges.donation_id) AS payments,
            sum(successful_charges.amount) FILTER (WHERE (successful_charges.method = 'Credit card'::giveffektivt.payment_method)) AS amount_card,
            sum(successful_charges.amount) FILTER (WHERE (successful_charges.method = 'MobilePay'::giveffektivt.payment_method)) AS amount_mobilepay,
            sum(successful_charges.amount) FILTER (WHERE (successful_charges.method = 'Bank transfer'::giveffektivt.payment_method)) AS amount_bank,
            count(DISTINCT successful_charges.donation_id) FILTER (WHERE (successful_charges.method = 'Credit card'::giveffektivt.payment_method)) AS payments_card,
            count(DISTINCT successful_charges.donation_id) FILTER (WHERE (successful_charges.method = 'MobilePay'::giveffektivt.payment_method)) AS payments_mobilepay,
            count(DISTINCT successful_charges.donation_id) FILTER (WHERE (successful_charges.method = 'Bank transfer'::giveffektivt.payment_method)) AS payments_bank,
            successful_charges.frequency,
            successful_charges.bucket
           FROM successful_charges
          GROUP BY successful_charges.period, successful_charges.frequency, successful_charges.bucket
        ), payments_new_donors AS (
         SELECT s.period,
            sum(s.amount) AS amount,
            count(DISTINCT s.donation_id) AS payments,
            sum(s.amount) FILTER (WHERE (s.method = 'Bank transfer'::giveffektivt.payment_method)) AS amount_bank,
            sum(s.amount) FILTER (WHERE (s.method = 'Credit card'::giveffektivt.payment_method)) AS amount_card,
            sum(s.amount) FILTER (WHERE (s.method = 'MobilePay'::giveffektivt.payment_method)) AS amount_mobilepay,
            count(DISTINCT s.donation_id) FILTER (WHERE (s.method = 'Bank transfer'::giveffektivt.payment_method)) AS payments_bank,
            count(DISTINCT s.donation_id) FILTER (WHERE (s.method = 'Credit card'::giveffektivt.payment_method)) AS payments_card,
            count(DISTINCT s.donation_id) FILTER (WHERE (s.method = 'MobilePay'::giveffektivt.payment_method)) AS payments_mobilepay,
            s.frequency,
            s.bucket
           FROM (successful_charges s
             JOIN first_time_by_email f ON (((s.email = f.email) AND (s.period = f.period))))
          GROUP BY s.period, s.frequency, s.bucket
        )
 SELECT ((((to_char(COALESCE(a.period, b.period), 'yyyy'::text) || '-'::text) || to_char(COALESCE(a.period, b.period), 'MM'::text)) || '-'::text) || to_char(COALESCE(a.period, b.period), 'dd'::text)) AS date,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_major,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_major,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_major,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_major,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_small,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_large,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_major,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_major,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text))), (0)::numeric) AS amount_new_once_small,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text))), (0)::numeric) AS amount_new_once_medium,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text))), (0)::numeric) AS amount_new_once_large,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text))), (0)::numeric) AS amount_new_once_major,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text))), (0)::numeric) AS amount_new_monthly_small,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text))), (0)::numeric) AS amount_new_monthly_medium,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text))), (0)::numeric) AS amount_new_monthly_large,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text))), (0)::numeric) AS amount_new_monthly_major,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS amount_new_bank_small,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS amount_new_bank_medium,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS amount_new_bank_large,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS amount_new_bank_major,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS amount_new_card_small,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS amount_new_card_medium,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS amount_new_card_large,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS amount_new_card_major,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS amount_new_mobilepay_small,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS amount_new_mobilepay_medium,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS amount_new_mobilepay_large,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS amount_new_mobilepay_major,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS payments_new_bank_small,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS payments_new_bank_medium,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS payments_new_bank_large,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS payments_new_bank_major,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS payments_new_card_small,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS payments_new_card_medium,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS payments_new_card_large,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS payments_new_card_major,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS payments_new_mobilepay_small,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS payments_new_mobilepay_medium,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS payments_new_mobilepay_large,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS payments_new_mobilepay_major,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'small'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_small,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'medium'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'large'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_large,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'major'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_major,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'small'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'medium'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'large'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'major'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_major,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'small'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_small,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'medium'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_medium,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'large'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_large,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'major'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_major,
    (COALESCE(sum(b.value_added), (0)::numeric) + COALESCE(sum(b.value_lost), (0)::numeric)) AS value_total,
    COALESCE(sum(
        CASE
            WHEN (a.frequency = 'monthly'::giveffektivt.donation_frequency) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS monthly_donors,
    COALESCE(sum(a.payments), (0)::numeric) AS payments_total,
    COALESCE(sum(a.amount), (0)::numeric) AS dkk_total,
    COALESCE(sum(b.value_added), (0)::numeric) AS value_added,
    COALESCE(sum(
        CASE
            WHEN (b.frequency = 'once'::giveffektivt.donation_frequency) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once,
    COALESCE(sum(
        CASE
            WHEN (b.frequency = 'monthly'::giveffektivt.donation_frequency) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly,
    COALESCE(sum(b.value_lost), (0)::numeric) AS value_lost,
    COALESCE(sum(d.amount), (0)::numeric) AS amount_new,
    (COALESCE(max(c.payments), (0)::bigint))::numeric AS payments_new,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS amount_card_small,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS amount_card_medium,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS amount_card_large,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS amount_card_major,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS payments_card_small,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS payments_card_medium,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS payments_card_large,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS payments_card_major,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS amount_mobilepay_small,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS amount_mobilepay_medium,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS amount_mobilepay_large,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS amount_mobilepay_major,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS payments_mobilepay_small,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS payments_mobilepay_medium,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS payments_mobilepay_large,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS payments_mobilepay_major,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS amount_bank_small,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS amount_bank_medium,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS amount_bank_large,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS amount_bank_major,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS payments_bank_small,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS payments_bank_medium,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS payments_bank_large,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS payments_bank_major
   FROM (((payments a
     FULL JOIN value_added_lost b ON (((a.period = b.period) AND (a.frequency = b.frequency) AND (a.bucket = b.bucket))))
     FULL JOIN first_time_donations c ON ((a.period = c.period)))
     FULL JOIN payments_new_donors d ON (((a.period = d.period) AND (a.frequency = d.frequency) AND (a.bucket = d.bucket))))
  GROUP BY COALESCE(a.period, b.period)
  ORDER BY COALESCE(a.period, b.period) DESC;


--
-- Name: time_distribution_monthly; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.time_distribution_monthly AS
 WITH buckets AS (
         SELECT bucket_table.frequency,
            bucket_table.start,
            bucket_table.stop,
            bucket_table.bucket
           FROM ( VALUES ('once'::giveffektivt.donation_frequency,0,1000,'small'::text), ('once'::giveffektivt.donation_frequency,1000,6000,'medium'::text), ('once'::giveffektivt.donation_frequency,6000,24000,'large'::text), ('once'::giveffektivt.donation_frequency,24000,'999999999999'::bigint,'major'::text), ('monthly'::giveffektivt.donation_frequency,0,200,'small'::text), ('monthly'::giveffektivt.donation_frequency,200,500,'medium'::text), ('monthly'::giveffektivt.donation_frequency,500,2000,'large'::text), ('monthly'::giveffektivt.donation_frequency,2000,'999999999999'::bigint,'major'::text)) bucket_table(frequency, start, stop, bucket)
        ), monthly_donations_charged_exactly_once AS (
         SELECT unnamed_subquery.donation_id
           FROM ( SELECT charged_donations_internal.donation_id,
                    bool_or(charged_donations_internal.cancelled) AS cancelled,
                    count(charged_donations_internal.charge_id) AS number_of_donations,
                    max(charged_donations_internal.charged_at) AS last_donated_at
                   FROM giveffektivt.charged_donations_internal
                  WHERE (charged_donations_internal.frequency = 'monthly'::giveffektivt.donation_frequency)
                  GROUP BY charged_donations_internal.donation_id) unnamed_subquery
          WHERE ((unnamed_subquery.number_of_donations = 1) AND (unnamed_subquery.cancelled OR (unnamed_subquery.last_donated_at < (now() - '40 days'::interval))))
        ), successful_charges AS (
         SELECT a_1.period,
            a_1.month,
            a_1.charged_at,
            a_1.email,
            a_1.donation_id,
            a_1.cancelled,
            a_1.amount,
            a_1.method,
            a_1.frequency,
            b_1.bucket
           FROM (( SELECT date_trunc('month'::text, cd.charged_at) AS period,
                    date_trunc('month'::text, cd.charged_at) AS month,
                    cd.charged_at,
                    cd.email,
                    cd.donation_id,
                    cd.cancelled,
                    cd.amount,
                    cd.method,
                        CASE
                            WHEN (EXISTS ( SELECT 1
                               FROM monthly_donations_charged_exactly_once m
                              WHERE (cd.donation_id = m.donation_id))) THEN 'once'::giveffektivt.donation_frequency
                            ELSE cd.frequency
                        END AS frequency
                   FROM giveffektivt.charged_donations_internal cd) a_1
             JOIN buckets b_1 ON (((a_1.frequency = b_1.frequency) AND (a_1.amount > (b_1.start)::numeric) AND (a_1.amount <= (b_1.stop)::numeric))))
        ), first_time_by_email AS (
         SELECT charged_donations_internal.email,
            date_trunc('month'::text, min(charged_donations_internal.charged_at)) AS period
           FROM giveffektivt.charged_donations_internal
          GROUP BY charged_donations_internal.email
        ), first_time_donations AS (
         SELECT first_time_by_email.period,
            count(1) AS payments
           FROM first_time_by_email
          GROUP BY first_time_by_email.period
        ), changed_donations AS (
         WITH successful_charges AS (
                 SELECT s.period,
                    s.month,
                    s.charged_at,
                    s.email,
                    s.donation_id,
                    s.cancelled,
                    s.amount,
                    s.method,
                    s.frequency,
                    s.bucket
                   FROM successful_charges s
                  WHERE (NOT (EXISTS ( SELECT
                           FROM giveffektivt.donation d_1
                          WHERE ((d_1.id = s.donation_id) AND (d_1.method = 'Bank transfer'::giveffektivt.payment_method) AND (d_1.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d_1.gateway_metadata ? 'bank_msg'::text)))))
                ), stopped_monthly_donations AS (
                 SELECT a_1.email,
                    date_trunc('month'::text, (a_1.last_donated_at + '1 mon'::interval)) AS stop_period,
                    (- sum(a_1.amount)) AS amount,
                    a_1.frequency
                   FROM ( SELECT DISTINCT ON (s.donation_id) s.email,
                            s.charged_at AS last_donated_at,
                            s.amount,
                            s.frequency,
                            s.cancelled
                           FROM successful_charges s
                          WHERE (s.frequency = 'monthly'::giveffektivt.donation_frequency)
                          ORDER BY s.donation_id, s.charged_at DESC) a_1
                  WHERE (((a_1.last_donated_at + '40 days'::interval) < now()) OR a_1.cancelled)
                  GROUP BY a_1.email, (date_trunc('month'::text, (a_1.last_donated_at + '1 mon'::interval))), a_1.frequency
                ), started_donations AS (
                 SELECT unnamed_subquery.email,
                    unnamed_subquery.period AS start_period,
                    sum(unnamed_subquery.amount) AS amount,
                    unnamed_subquery.frequency
                   FROM ( SELECT DISTINCT ON (successful_charges.donation_id) successful_charges.email,
                            successful_charges.period,
                            successful_charges.amount,
                            successful_charges.frequency
                           FROM successful_charges
                          ORDER BY successful_charges.donation_id, successful_charges.charged_at) unnamed_subquery
                  GROUP BY unnamed_subquery.email, unnamed_subquery.period, unnamed_subquery.frequency
                ), changed_donations AS (
                 SELECT a_1.period,
                    a_1.frequency,
                    a_1.amount,
                    b_1.bucket
                   FROM (( SELECT COALESCE(a_2.start_period, b_2.stop_period) AS period,
                            COALESCE(a_2.frequency, b_2.frequency) AS frequency,
                            (sum(COALESCE(a_2.amount, (0)::numeric)) + sum(COALESCE(b_2.amount, (0)::numeric))) AS amount
                           FROM (started_donations a_2
                             FULL JOIN stopped_monthly_donations b_2 ON (((a_2.email = b_2.email) AND (a_2.frequency = b_2.frequency) AND ((date_trunc('month'::text, a_2.start_period) = date_trunc('month'::text, b_2.stop_period)) OR (date_trunc('month'::text, a_2.start_period) = date_trunc('month'::text, (b_2.stop_period - '1 mon'::interval)))))))
                          GROUP BY COALESCE(a_2.email, b_2.email), COALESCE(a_2.frequency, b_2.frequency), COALESCE(a_2.start_period, b_2.stop_period)) a_1
                     JOIN buckets b_1 ON (((a_1.frequency = b_1.frequency) AND (abs(a_1.amount) > (b_1.start)::numeric) AND (abs(a_1.amount) <= (b_1.stop)::numeric))))
                )
         SELECT changed_donations.period,
            changed_donations.frequency,
            changed_donations.amount,
            changed_donations.bucket
           FROM changed_donations
        UNION ALL
         SELECT date_trunc('month'::text, e.charged_at) AS date_trunc,
            e.frequency,
            e.amount,
            b_1.bucket
           FROM (giveffektivt.bank_value_events e
             JOIN buckets b_1 ON (((e.frequency = b_1.frequency) AND (abs(e.amount) > (b_1.start)::numeric) AND (abs(e.amount) <= (b_1.stop)::numeric))))
        ), value_added_lost AS (
         SELECT changed_donations.period,
            changed_donations.frequency,
            changed_donations.bucket,
            sum(((changed_donations.amount * (
                CASE
                    WHEN (changed_donations.amount > (0)::numeric) THEN 1
                    ELSE 0
                END)::numeric) * (
                CASE
                    WHEN (changed_donations.frequency = 'monthly'::giveffektivt.donation_frequency) THEN 18
                    ELSE 1
                END)::numeric)) AS value_added,
            sum(((changed_donations.amount * (
                CASE
                    WHEN (changed_donations.amount < (0)::numeric) THEN 1
                    ELSE 0
                END)::numeric) * (18)::numeric)) AS value_lost,
            sum(
                CASE
                    WHEN (changed_donations.amount < (0)::numeric) THEN 1
                    ELSE 0
                END) AS monthly_donors_lost
           FROM changed_donations
          GROUP BY changed_donations.period, changed_donations.frequency, changed_donations.bucket
        ), payments AS (
         SELECT successful_charges.period,
            sum(successful_charges.amount) AS amount,
            count(DISTINCT successful_charges.donation_id) AS payments,
            sum(successful_charges.amount) FILTER (WHERE (successful_charges.method = 'Credit card'::giveffektivt.payment_method)) AS amount_card,
            sum(successful_charges.amount) FILTER (WHERE (successful_charges.method = 'MobilePay'::giveffektivt.payment_method)) AS amount_mobilepay,
            sum(successful_charges.amount) FILTER (WHERE (successful_charges.method = 'Bank transfer'::giveffektivt.payment_method)) AS amount_bank,
            count(DISTINCT successful_charges.donation_id) FILTER (WHERE (successful_charges.method = 'Credit card'::giveffektivt.payment_method)) AS payments_card,
            count(DISTINCT successful_charges.donation_id) FILTER (WHERE (successful_charges.method = 'MobilePay'::giveffektivt.payment_method)) AS payments_mobilepay,
            count(DISTINCT successful_charges.donation_id) FILTER (WHERE (successful_charges.method = 'Bank transfer'::giveffektivt.payment_method)) AS payments_bank,
            successful_charges.frequency,
            successful_charges.bucket
           FROM successful_charges
          GROUP BY successful_charges.period, successful_charges.frequency, successful_charges.bucket
        ), payments_new_donors AS (
         SELECT s.period,
            sum(s.amount) AS amount,
            count(DISTINCT s.donation_id) AS payments,
            sum(s.amount) FILTER (WHERE (s.method = 'Bank transfer'::giveffektivt.payment_method)) AS amount_bank,
            sum(s.amount) FILTER (WHERE (s.method = 'Credit card'::giveffektivt.payment_method)) AS amount_card,
            sum(s.amount) FILTER (WHERE (s.method = 'MobilePay'::giveffektivt.payment_method)) AS amount_mobilepay,
            count(DISTINCT s.donation_id) FILTER (WHERE (s.method = 'Bank transfer'::giveffektivt.payment_method)) AS payments_bank,
            count(DISTINCT s.donation_id) FILTER (WHERE (s.method = 'Credit card'::giveffektivt.payment_method)) AS payments_card,
            count(DISTINCT s.donation_id) FILTER (WHERE (s.method = 'MobilePay'::giveffektivt.payment_method)) AS payments_mobilepay,
            s.frequency,
            s.bucket
           FROM (successful_charges s
             JOIN first_time_by_email f ON (((s.email = f.email) AND (s.period = f.period))))
          GROUP BY s.period, s.frequency, s.bucket
        )
 SELECT ((((to_char(COALESCE(a.period, b.period), 'yyyy'::text) || '-'::text) || to_char(COALESCE(a.period, b.period), 'MM'::text)) || '-'::text) || to_char(COALESCE(a.period, b.period), 'dd'::text)) AS date,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_once_major,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS amount_monthly_major,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'once'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_once_major,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'small'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'medium'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'large'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((a.frequency = 'monthly'::giveffektivt.donation_frequency) AND (a.bucket = 'major'::text)) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_monthly_major,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_small,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_large,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_once_major,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text)) THEN d.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS payments_new_monthly_major,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text))), (0)::numeric) AS amount_new_once_small,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text))), (0)::numeric) AS amount_new_once_medium,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text))), (0)::numeric) AS amount_new_once_large,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'once'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text))), (0)::numeric) AS amount_new_once_major,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'small'::text))), (0)::numeric) AS amount_new_monthly_small,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'medium'::text))), (0)::numeric) AS amount_new_monthly_medium,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'large'::text))), (0)::numeric) AS amount_new_monthly_large,
    COALESCE(sum(d.amount) FILTER (WHERE ((d.frequency = 'monthly'::giveffektivt.donation_frequency) AND (d.bucket = 'major'::text))), (0)::numeric) AS amount_new_monthly_major,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS amount_new_bank_small,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS amount_new_bank_medium,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS amount_new_bank_large,
    COALESCE(sum(d.amount_bank) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS amount_new_bank_major,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS amount_new_card_small,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS amount_new_card_medium,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS amount_new_card_large,
    COALESCE(sum(d.amount_card) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS amount_new_card_major,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS amount_new_mobilepay_small,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS amount_new_mobilepay_medium,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS amount_new_mobilepay_large,
    COALESCE(sum(d.amount_mobilepay) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS amount_new_mobilepay_major,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS payments_new_bank_small,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS payments_new_bank_medium,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS payments_new_bank_large,
    COALESCE(sum(d.payments_bank) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS payments_new_bank_major,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS payments_new_card_small,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS payments_new_card_medium,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS payments_new_card_large,
    COALESCE(sum(d.payments_card) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS payments_new_card_major,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'small'::text)), (0)::numeric) AS payments_new_mobilepay_small,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'medium'::text)), (0)::numeric) AS payments_new_mobilepay_medium,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'large'::text)), (0)::numeric) AS payments_new_mobilepay_large,
    COALESCE(sum(d.payments_mobilepay) FILTER (WHERE (d.bucket = 'major'::text)), (0)::numeric) AS payments_new_mobilepay_major,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'small'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_small,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'medium'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_medium,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'large'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_large,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'once'::giveffektivt.donation_frequency) AND (b.bucket = 'major'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once_major,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'small'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_small,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'medium'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_medium,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'large'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_large,
    COALESCE(sum(
        CASE
            WHEN ((b.frequency = 'monthly'::giveffektivt.donation_frequency) AND (b.bucket = 'major'::text)) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly_major,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'small'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_small,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'medium'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_medium,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'large'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_large,
    COALESCE(sum(
        CASE
            WHEN (b.bucket = 'major'::text) THEN b.value_lost
            ELSE (0)::numeric
        END), (0)::numeric) AS value_lost_major,
    (COALESCE(sum(b.value_added), (0)::numeric) + COALESCE(sum(b.value_lost), (0)::numeric)) AS value_total,
    COALESCE(sum(
        CASE
            WHEN (a.frequency = 'monthly'::giveffektivt.donation_frequency) THEN a.payments
            ELSE (0)::bigint
        END), (0)::numeric) AS monthly_donors,
    COALESCE(sum(a.payments), (0)::numeric) AS payments_total,
    COALESCE(sum(a.amount), (0)::numeric) AS dkk_total,
    COALESCE(sum(b.value_added), (0)::numeric) AS value_added,
    COALESCE(sum(
        CASE
            WHEN (b.frequency = 'once'::giveffektivt.donation_frequency) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_once,
    COALESCE(sum(
        CASE
            WHEN (b.frequency = 'monthly'::giveffektivt.donation_frequency) THEN b.value_added
            ELSE (0)::numeric
        END), (0)::numeric) AS value_added_monthly,
    COALESCE(sum(b.value_lost), (0)::numeric) AS value_lost,
    COALESCE(sum(b.monthly_donors_lost), (0)::numeric) AS monthly_donors_lost,
    COALESCE(sum(d.amount), (0)::numeric) AS amount_new,
    (COALESCE(max(c.payments), (0)::bigint))::numeric AS payments_new,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS amount_card_small,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS amount_card_medium,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS amount_card_large,
    COALESCE(sum(a.amount_card) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS amount_card_major,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS payments_card_small,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS payments_card_medium,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS payments_card_large,
    COALESCE(sum(a.payments_card) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS payments_card_major,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS amount_mobilepay_small,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS amount_mobilepay_medium,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS amount_mobilepay_large,
    COALESCE(sum(a.amount_mobilepay) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS amount_mobilepay_major,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS payments_mobilepay_small,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS payments_mobilepay_medium,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS payments_mobilepay_large,
    COALESCE(sum(a.payments_mobilepay) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS payments_mobilepay_major,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS amount_bank_small,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS amount_bank_medium,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS amount_bank_large,
    COALESCE(sum(a.amount_bank) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS amount_bank_major,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'small'::text)), (0)::numeric) AS payments_bank_small,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'medium'::text)), (0)::numeric) AS payments_bank_medium,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'large'::text)), (0)::numeric) AS payments_bank_large,
    COALESCE(sum(a.payments_bank) FILTER (WHERE (a.bucket = 'major'::text)), (0)::numeric) AS payments_bank_major
   FROM (((payments a
     FULL JOIN value_added_lost b ON (((a.period = b.period) AND (a.frequency = b.frequency) AND (a.bucket = b.bucket))))
     FULL JOIN first_time_donations c ON ((a.period = c.period)))
     FULL JOIN payments_new_donors d ON (((a.period = d.period) AND (a.frequency = d.frequency) AND (a.bucket = d.bucket))))
  GROUP BY COALESCE(a.period, b.period)
  ORDER BY COALESCE(a.period, b.period) DESC;


--
-- Name: transfer_history; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.transfer_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    source_row integer,
    exchange_rate numeric,
    ecb_rate_on date,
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
    todo_fields text[] DEFAULT '{}'::text[] NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT transfer_history_check CHECK (((ecb_rate_on IS NULL) OR (exchange_rate IS NOT NULL))),
    CONSTRAINT transfer_history_exchange_rate_check CHECK ((exchange_rate > (0)::numeric)),
    CONSTRAINT transfer_history_source_row_check CHECK ((source_row > 1))
);


--
-- Name: transfer_history_ecb_rate; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.transfer_history_ecb_rate (
    booked_on date NOT NULL,
    observed_on date NOT NULL,
    rate numeric NOT NULL,
    CONSTRAINT transfer_history_ecb_rate_check CHECK (((observed_on >= (booked_on - 7)) AND (observed_on <= booked_on))),
    CONSTRAINT transfer_history_ecb_rate_rate_check CHECK ((rate > (0)::numeric))
);


--
-- Name: transfer_history_member; Type: TABLE; Schema: giveffektivt; Owner: -
--

CREATE TABLE giveffektivt.transfer_history_member (
    transfer_id uuid NOT NULL,
    history_id uuid NOT NULL
);


--
-- Name: transfer_overview; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.transfer_overview AS
 WITH allocations AS (
         SELECT a.transfer_id,
            a.earmark,
            a.recipient,
            a.unit,
            a.created_at,
            a.bank_transaction_id,
            a.exchange_rate,
            a.unit_cost_external,
            a.unit_cost_conversion,
            a.life_cost_external,
            a.amount,
            a.charged_at,
            COALESCE(('bank:'::text || b.id), ('registered:'::text || (a.created_at)::date)) AS posting,
            b.booked,
            b.description,
            h.unit_gw,
            h.message_recipient,
            h.effectiveness_status,
            h.receipt_on,
            h.receipt,
            h.allocation_receipt,
            h.report,
            h.geography,
            h.unit_cost_notes,
            h.life_cost_notes
           FROM (((giveffektivt.transfer_overview_allocations a
             LEFT JOIN giveffektivt.bank_transaction b ON (((b.id = a.bank_transaction_id) AND (b.matched_at IS NOT NULL))))
             LEFT JOIN giveffektivt.transfer_history_member m ON ((m.transfer_id = a.transfer_id)))
             LEFT JOIN giveffektivt.transfer_history h ON ((h.id = m.history_id)))
        ), grouped AS (
         SELECT (array_agg(allocations.transfer_id ORDER BY allocations.created_at DESC, allocations.transfer_id))[1] AS id,
            array_agg(DISTINCT (allocations.earmark)::text ORDER BY (allocations.earmark)::text) AS earmark,
            allocations.recipient,
            allocations.unit,
            max(allocations.created_at) AS created_at,
            sum(allocations.amount) AS total_dkk,
                CASE
                    WHEN bool_and((allocations.exchange_rate > (0)::numeric)) THEN sum((allocations.amount / allocations.exchange_rate))
                    ELSE NULL::numeric
                END AS total_usd,
                CASE
                    WHEN (min(allocations.exchange_rate) = max(allocations.exchange_rate)) THEN min(allocations.exchange_rate)
                    ELSE NULL::numeric
                END AS exchange_rate,
                CASE
                    WHEN (min(allocations.unit_cost_external) = max(allocations.unit_cost_external)) THEN min(allocations.unit_cost_external)
                    ELSE NULL::numeric
                END AS unit_cost_external,
                CASE
                    WHEN (min(allocations.unit_cost_conversion) = max(allocations.unit_cost_conversion)) THEN min(allocations.unit_cost_conversion)
                    ELSE NULL::numeric
                END AS unit_cost_conversion,
                CASE
                    WHEN (min(allocations.life_cost_external) = max(allocations.life_cost_external)) THEN min(allocations.life_cost_external)
                    ELSE NULL::numeric
                END AS life_cost_external,
                CASE
                    WHEN bool_and(((allocations.exchange_rate > (0)::numeric) AND (allocations.unit_cost_external > (0)::numeric) AND (allocations.unit_cost_conversion > (0)::numeric))) THEN sum(((allocations.amount / allocations.exchange_rate) / (allocations.unit_cost_external / allocations.unit_cost_conversion)))
                    ELSE NULL::numeric
                END AS unit_impact,
                CASE
                    WHEN bool_and(((allocations.exchange_rate > (0)::numeric) AND (allocations.unit_cost_external > (0)::numeric))) THEN sum(((allocations.amount / allocations.exchange_rate) / allocations.unit_cost_external))
                    ELSE NULL::numeric
                END AS unit_impact_gw,
                CASE
                    WHEN bool_and(((allocations.exchange_rate > (0)::numeric) AND (allocations.life_cost_external > (0)::numeric))) THEN sum(((allocations.amount / allocations.exchange_rate) / allocations.life_cost_external))
                    ELSE NULL::numeric
                END AS life_impact,
            max(allocations.charged_at) AS computed_at,
            max(allocations.booked) AS sent_at,
            max(allocations.description) AS message_internal,
            string_agg(DISTINCT allocations.unit_gw, ' / '::text) AS unit_gw,
            string_agg(DISTINCT allocations.message_recipient, ' · '::text) AS message_recipient,
            string_agg(DISTINCT allocations.effectiveness_status, '

'::text) AS effectiveness_status,
            min(allocations.receipt_on) AS receipt_on,
            string_agg(DISTINCT allocations.receipt, '

'::text) AS receipt,
            string_agg(DISTINCT allocations.allocation_receipt, '

'::text) AS allocation_receipt,
            string_agg(DISTINCT allocations.report, '

'::text) AS report,
            string_agg(DISTINCT allocations.geography, '

'::text) AS geography,
            string_agg(DISTINCT allocations.unit_cost_notes, '

'::text) AS unit_cost_notes,
            string_agg(DISTINCT allocations.life_cost_notes, '

'::text) AS life_cost_notes
           FROM allocations
          GROUP BY allocations.posting, allocations.recipient, allocations.unit
        )
 SELECT id,
    earmark,
    (
        CASE
            WHEN (created_at > now()) THEN 'Forventet: '::text
            ELSE ''::text
        END || recipient) AS recipient,
    unit,
    round(total_dkk) AS total_dkk,
    round(total_usd) AS total_usd,
    round(unit_cost_external, 2) AS unit_cost_external,
    round(unit_cost_conversion, 2) AS unit_cost_conversion,
    round(((unit_cost_external / unit_cost_conversion) * exchange_rate), 2) AS unit_cost_dkk,
    round(unit_impact, 1) AS unit_impact,
    round(life_cost_external, 2) AS life_cost_external,
    round((life_cost_external * exchange_rate), 2) AS life_cost_dkk,
    round(life_impact, 1) AS life_impact,
    computed_at,
        CASE
            WHEN (created_at > now()) THEN 'Næste overførsel'::text
            ELSE to_char(created_at, 'yyyy-mm-dd'::text)
        END AS transferred_at,
    unit_gw,
    round(unit_impact_gw, 1) AS unit_impact_gw,
    exchange_rate,
    sent_at,
    message_recipient,
    message_internal,
    effectiveness_status,
    receipt_on,
    receipt,
    allocation_receipt,
    report,
    geography,
    unit_cost_notes,
    life_cost_notes
   FROM grouped
  ORDER BY created_at, (round(total_dkk)) DESC;


--
-- Name: transferred_distribution; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.transferred_distribution AS
 SELECT t.recipient,
    round(sum(cdt.amount)) AS dkk_total,
    (count(DISTINCT cdt.charge_id))::numeric AS payments_total
   FROM (giveffektivt.charge_earmark_allocations cdt
     JOIN giveffektivt.transfer t ON ((cdt.transfer_id = t.id)))
  GROUP BY t.recipient
  ORDER BY (round(sum(cdt.amount))) DESC;


--
-- Name: value_lost_analysis; Type: VIEW; Schema: giveffektivt; Owner: -
--

CREATE VIEW giveffektivt.value_lost_analysis AS
 WITH buckets AS (
         SELECT bucket_table.frequency,
            bucket_table.start,
            bucket_table.stop,
            bucket_table.bucket
           FROM ( VALUES ('once'::giveffektivt.donation_frequency,0,1000,'small'::text), ('once'::giveffektivt.donation_frequency,1000,6000,'medium'::text), ('once'::giveffektivt.donation_frequency,6000,24000,'large'::text), ('once'::giveffektivt.donation_frequency,24000,'999999999999'::bigint,'major'::text), ('monthly'::giveffektivt.donation_frequency,0,200,'small'::text), ('monthly'::giveffektivt.donation_frequency,200,500,'medium'::text), ('monthly'::giveffektivt.donation_frequency,500,2000,'large'::text), ('monthly'::giveffektivt.donation_frequency,2000,'999999999999'::bigint,'major'::text)) bucket_table(frequency, start, stop, bucket)
        ), monthly_donations_charged_exactly_once AS (
         SELECT unnamed_subquery.donation_id
           FROM ( SELECT charged_donations_internal.donation_id,
                    bool_or(charged_donations_internal.cancelled) AS cancelled,
                    count(charged_donations_internal.charge_id) AS number_of_donations,
                    max(charged_donations_internal.charged_at) AS last_donated_at
                   FROM giveffektivt.charged_donations_internal
                  WHERE (charged_donations_internal.frequency = 'monthly'::giveffektivt.donation_frequency)
                  GROUP BY charged_donations_internal.donation_id) unnamed_subquery
          WHERE ((unnamed_subquery.number_of_donations = 1) AND (unnamed_subquery.cancelled OR (unnamed_subquery.last_donated_at < (now() - '40 days'::interval))))
        ), successful_charges AS (
         SELECT a.period,
            a.month,
            a.charged_at,
            a.email,
            a.donation_id,
            a.cancelled,
            a.amount,
            a.frequency,
            b.bucket
           FROM (( SELECT date_trunc('month'::text, cd.charged_at) AS period,
                    date_trunc('month'::text, cd.charged_at) AS month,
                    cd.charged_at,
                    cd.email,
                    cd.donation_id,
                    cd.cancelled,
                    cd.amount,
                        CASE
                            WHEN (EXISTS ( SELECT 1
                               FROM monthly_donations_charged_exactly_once m
                              WHERE (cd.donation_id = m.donation_id))) THEN 'once'::giveffektivt.donation_frequency
                            ELSE cd.frequency
                        END AS frequency
                   FROM giveffektivt.charged_donations_internal cd
                  WHERE (NOT ((cd.method = 'Bank transfer'::giveffektivt.payment_method) AND (cd.frequency = 'monthly'::giveffektivt.donation_frequency) AND (cd.donation_gateway_metadata ? 'bank_msg'::text)))) a
             JOIN buckets b ON (((a.frequency = b.frequency) AND (a.amount > (b.start)::numeric) AND (a.amount <= (b.stop)::numeric))))
        ), first_time_donations AS (
         SELECT unnamed_subquery.period,
            sum(unnamed_subquery.amount) AS amount,
            count(1) AS payments
           FROM ( SELECT DISTINCT ON (charged_donations_internal.email) charged_donations_internal.email,
                    charged_donations_internal.amount,
                    date_trunc('month'::text, charged_donations_internal.charged_at) AS period,
                    charged_donations_internal.charged_at
                   FROM giveffektivt.charged_donations_internal
                  ORDER BY charged_donations_internal.email, charged_donations_internal.charged_at) unnamed_subquery
          GROUP BY unnamed_subquery.period
        ), stopped_monthly_donations AS (
         SELECT a.email,
            date_trunc('month'::text, (a.last_donated_at + '1 mon'::interval)) AS stop_period,
            (- sum(a.amount)) AS amount,
            a.frequency
           FROM ( SELECT DISTINCT ON (s.donation_id) s.email,
                    s.charged_at AS last_donated_at,
                    s.amount,
                    s.frequency,
                    s.cancelled
                   FROM successful_charges s
                  WHERE (s.frequency = 'monthly'::giveffektivt.donation_frequency)
                  ORDER BY s.donation_id, s.charged_at DESC) a
          WHERE (((a.last_donated_at + '40 days'::interval) < now()) OR a.cancelled)
          GROUP BY a.email, (date_trunc('month'::text, (a.last_donated_at + '1 mon'::interval))), a.frequency
        ), started_donations AS (
         SELECT unnamed_subquery.email,
            unnamed_subquery.period AS start_period,
            sum(unnamed_subquery.amount) AS amount,
            unnamed_subquery.frequency
           FROM ( SELECT DISTINCT ON (successful_charges.donation_id) successful_charges.email,
                    successful_charges.period,
                    successful_charges.amount,
                    successful_charges.frequency
                   FROM successful_charges
                  ORDER BY successful_charges.donation_id, successful_charges.charged_at) unnamed_subquery
          GROUP BY unnamed_subquery.email, unnamed_subquery.period, unnamed_subquery.frequency
        ), changed_donations AS (
         SELECT a.period,
            a.frequency,
            a.amount,
            a.email,
            a.has_active_donation,
            b.bucket
           FROM (( SELECT COALESCE(a_1.start_period, b_1.stop_period) AS period,
                    COALESCE(a_1.frequency, b_1.frequency) AS frequency,
                    (sum(COALESCE(a_1.amount, (0)::numeric)) + sum(COALESCE(b_1.amount, (0)::numeric))) AS amount,
                    COALESCE(a_1.email, b_1.email) AS email,
                    (min(a_1.frequency) IS NOT NULL) AS has_active_donation
                   FROM (started_donations a_1
                     FULL JOIN stopped_monthly_donations b_1 ON (((a_1.email = b_1.email) AND (a_1.frequency = b_1.frequency) AND ((date_trunc('month'::text, a_1.start_period) = date_trunc('month'::text, b_1.stop_period)) OR (date_trunc('month'::text, a_1.start_period) = date_trunc('month'::text, (b_1.stop_period - '1 mon'::interval)))))))
                  GROUP BY COALESCE(a_1.email, b_1.email), COALESCE(a_1.frequency, b_1.frequency), COALESCE(a_1.start_period, b_1.stop_period)) a
             JOIN buckets b ON (((a.frequency = b.frequency) AND (abs(a.amount) > (b.start)::numeric) AND (abs(a.amount) <= (b.stop)::numeric))))
        )
 SELECT period,
    frequency,
    amount,
    email,
    has_active_donation,
    bucket
   FROM ( SELECT changed_donations.period,
            changed_donations.frequency,
            changed_donations.amount,
            changed_donations.email,
            changed_donations.has_active_donation,
            changed_donations.bucket
           FROM changed_donations
        UNION ALL
         SELECT date_trunc('month'::text, e.charged_at) AS date_trunc,
            e.frequency,
            e.amount,
            d.email,
            e.has_active_donation,
            b.bucket
           FROM ((giveffektivt.bank_value_events e
             JOIN giveffektivt.donor d ON ((e.donor_id = d.id)))
             JOIN buckets b ON (((e.frequency = b.frequency) AND (abs(e.amount) > (b.start)::numeric) AND (abs(e.amount) <= (b.stop)::numeric))))) changes
  WHERE ((amount < (0)::numeric) AND (period <= now()))
  ORDER BY period DESC, amount;


--
-- Name: charge _charge_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge
    ADD CONSTRAINT _charge_pkey PRIMARY KEY (id);


--
-- Name: charge _charge_short_id_key; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge
    ADD CONSTRAINT _charge_short_id_key UNIQUE (short_id);


--
-- Name: donation _donation_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.donation
    ADD CONSTRAINT _donation_pkey PRIMARY KEY (id);


--
-- Name: donor _donor_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.donor
    ADD CONSTRAINT _donor_pkey PRIMARY KEY (id);


--
-- Name: fundraiser_activity_checkin _fundraiser_activity_checkin_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.fundraiser_activity_checkin
    ADD CONSTRAINT _fundraiser_activity_checkin_pkey PRIMARY KEY (id);


--
-- Name: fundraiser _fundraiser_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.fundraiser
    ADD CONSTRAINT _fundraiser_pkey PRIMARY KEY (id);


--
-- Name: gavebrev_checkin _gavebrev_checkin_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.gavebrev_checkin
    ADD CONSTRAINT _gavebrev_checkin_pkey PRIMARY KEY (id);


--
-- Name: gavebrev _gavebrev_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.gavebrev
    ADD CONSTRAINT _gavebrev_pkey PRIMARY KEY (id);


--
-- Name: skat_gaveskema _skat_gaveskema_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.skat_gaveskema
    ADD CONSTRAINT _skat_gaveskema_pkey PRIMARY KEY (id);


--
-- Name: skat _skat_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.skat
    ADD CONSTRAINT _skat_pkey PRIMARY KEY (id);


--
-- Name: transfer _transfer_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer
    ADD CONSTRAINT _transfer_pkey PRIMARY KEY (id);


--
-- Name: admin_passkey_challenge admin_passkey_challenge_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.admin_passkey_challenge
    ADD CONSTRAINT admin_passkey_challenge_pkey PRIMARY KEY (login_id);


--
-- Name: admin_passkey_enrollment admin_passkey_enrollment_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.admin_passkey_enrollment
    ADD CONSTRAINT admin_passkey_enrollment_pkey PRIMARY KEY (subject);


--
-- Name: admin_passkey admin_passkey_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.admin_passkey
    ADD CONSTRAINT admin_passkey_pkey PRIMARY KEY (id);


--
-- Name: admin_passkey_session admin_passkey_session_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.admin_passkey_session
    ADD CONSTRAINT admin_passkey_session_pkey PRIMARY KEY (token_hash);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);


--
-- Name: bank_rule bank_rule_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.bank_rule
    ADD CONSTRAINT bank_rule_pkey PRIMARY KEY (description);


--
-- Name: bank_transaction bank_transaction_booked_value_date_amount_balance_occurrenc_key; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.bank_transaction
    ADD CONSTRAINT bank_transaction_booked_value_date_amount_balance_occurrenc_key UNIQUE (booked, value_date, amount, balance, occurrence);


--
-- Name: bank_transaction bank_transaction_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.bank_transaction
    ADD CONSTRAINT bank_transaction_pkey PRIMARY KEY (id);


--
-- Name: bank_transaction bank_transaction_settlement_key; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.bank_transaction
    ADD CONSTRAINT bank_transaction_settlement_key UNIQUE (settlement);


--
-- Name: charge charge_id_donation_id_uniq; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge
    ADD CONSTRAINT charge_id_donation_id_uniq UNIQUE (id, donation_id);


--
-- Name: charge_transfer charge_transfer_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge_transfer
    ADD CONSTRAINT charge_transfer_pkey PRIMARY KEY (charge_id, transfer_id, earmark);


--
-- Name: earmark earmark_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.earmark
    ADD CONSTRAINT earmark_pkey PRIMARY KEY (donation_id, recipient);


--
-- Name: gateway_webhook gateway_webhook_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.gateway_webhook
    ADD CONSTRAINT gateway_webhook_pkey PRIMARY KEY (id);


--
-- Name: gavebrev_checkin gavebrev_checkin_donor_id_year_key; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.gavebrev_checkin
    ADD CONSTRAINT gavebrev_checkin_donor_id_year_key UNIQUE (donor_id, year);


--
-- Name: general_assembly_voting_code general_assembly_voting_code_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.general_assembly_voting_code
    ADD CONSTRAINT general_assembly_voting_code_pkey PRIMARY KEY (code);


--
-- Name: max_tax_deduction max_tax_deduction_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.max_tax_deduction
    ADD CONSTRAINT max_tax_deduction_pkey PRIMARY KEY (year);


--
-- Name: provider_payout provider_payout_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.provider_payout
    ADD CONSTRAINT provider_payout_pkey PRIMARY KEY (key);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: skat_export_draft skat_export_draft_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.skat_export_draft
    ADD CONSTRAINT skat_export_draft_pkey PRIMARY KEY (active);


--
-- Name: survey survey_email_created_at_key; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.survey
    ADD CONSTRAINT survey_email_created_at_key UNIQUE (email, created_at);


--
-- Name: survey survey_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.survey
    ADD CONSTRAINT survey_pkey PRIMARY KEY (id);


--
-- Name: transfer_history_ecb_rate transfer_history_ecb_rate_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer_history_ecb_rate
    ADD CONSTRAINT transfer_history_ecb_rate_pkey PRIMARY KEY (booked_on);


--
-- Name: transfer_history_member transfer_history_member_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer_history_member
    ADD CONSTRAINT transfer_history_member_pkey PRIMARY KEY (transfer_id);


--
-- Name: transfer_history transfer_history_pkey; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer_history
    ADD CONSTRAINT transfer_history_pkey PRIMARY KEY (id);


--
-- Name: transfer_history transfer_history_source_row_key; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer_history
    ADD CONSTRAINT transfer_history_source_row_key UNIQUE (source_row);


--
-- Name: transfer transfer_id_earmark_uniq; Type: CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer
    ADD CONSTRAINT transfer_id_earmark_uniq UNIQUE (id, earmark);


--
-- Name: admin_passkey_session_credential_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX admin_passkey_session_credential_idx ON giveffektivt.admin_passkey_session USING btree (credential_id);


--
-- Name: admin_passkey_subject_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX admin_passkey_subject_idx ON giveffektivt.admin_passkey USING btree (subject);


--
-- Name: audit_log_changed_at_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX audit_log_changed_at_idx ON giveffektivt.audit_log USING btree (changed_at);


--
-- Name: audit_log_data_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX audit_log_data_idx ON giveffektivt.audit_log USING gin (data);


--
-- Name: audit_log_table_name_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX audit_log_table_name_idx ON giveffektivt.audit_log USING btree (table_name);


--
-- Name: bank_chronology; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX bank_chronology ON giveffektivt.bank_transaction USING btree (booked, id);


--
-- Name: bank_unmatched; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX bank_unmatched ON giveffektivt.bank_transaction USING btree (kind, booked) WHERE (matched_at IS NULL);


--
-- Name: charge_bank_transaction; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX charge_bank_transaction ON giveffektivt.charge USING btree (bank_transaction_id) WHERE (bank_transaction_id IS NOT NULL);


--
-- Name: charge_company_receipt_candidates_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX charge_company_receipt_candidates_idx ON giveffektivt.charge USING btree (created_at, id) WHERE ((status = 'charged'::giveffektivt.charge_status) AND (company_receipt_status = 'pending'::text));


--
-- Name: charge_quickpay_reference; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX charge_quickpay_reference ON giveffektivt.charge USING btree (((gateway_metadata ->> 'quickpay_id'::text))) WHERE (gateway_metadata ? 'quickpay_id'::text);


--
-- Name: charge_transfer_donation_earmark_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX charge_transfer_donation_earmark_idx ON giveffektivt.charge_transfer USING btree (donation_id, earmark);


--
-- Name: donation_bank_msg; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX donation_bank_msg ON giveffektivt.donation USING btree (((gateway_metadata ->> 'bank_msg'::text)), created_at DESC) WHERE (method = 'Bank transfer'::giveffektivt.payment_method);


--
-- Name: donor_unique_email_tin; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE UNIQUE INDEX donor_unique_email_tin ON giveffektivt.donor USING btree (email, COALESCE(tin, ''::text));


--
-- Name: provider_payout_amount; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX provider_payout_amount ON giveffektivt.provider_payout USING btree (amount, paid);


--
-- Name: transfer_bank_transaction; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX transfer_bank_transaction ON giveffektivt.transfer USING btree (bank_transaction_id) WHERE (bank_transaction_id IS NOT NULL);


--
-- Name: transfer_history_member_history_id_idx; Type: INDEX; Schema: giveffektivt; Owner: -
--

CREATE INDEX transfer_history_member_history_id_idx ON giveffektivt.transfer_history_member USING btree (history_id);


--
-- Name: charge_transfer charge_transfer_allocation_total; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE CONSTRAINT TRIGGER charge_transfer_allocation_total AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.charge_transfer DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION giveffektivt.check_charge_transfer_allocation_total();


--
-- Name: charge charge_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER charge_update_timestamp BEFORE UPDATE ON giveffektivt.charge FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: charge confirm_subscription_from_capture; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER confirm_subscription_from_capture AFTER INSERT OR UPDATE OF status ON giveffektivt.charge FOR EACH ROW EXECUTE FUNCTION giveffektivt.confirm_subscription_from_capture();


--
-- Name: donation donation_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER donation_update_timestamp BEFORE UPDATE ON giveffektivt.donation FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: donor donor_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER donor_update_timestamp BEFORE UPDATE ON giveffektivt.donor FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: donation earmark_sum_check; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE CONSTRAINT TRIGGER earmark_sum_check AFTER INSERT OR UPDATE OF id, amount ON giveffektivt.donation DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION giveffektivt.earmark_sum_check();


--
-- Name: earmark earmark_sum_check; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE CONSTRAINT TRIGGER earmark_sum_check AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.earmark DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION giveffektivt.earmark_sum_check();


--
-- Name: earmark earmark_transfer_allocation_total; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE CONSTRAINT TRIGGER earmark_transfer_allocation_total AFTER INSERT OR UPDATE ON giveffektivt.earmark DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION giveffektivt.check_charge_transfer_allocation_total();


--
-- Name: fundraiser fundraiser_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER fundraiser_update_timestamp BEFORE UPDATE ON giveffektivt.fundraiser FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: gavebrev_checkin gavebrev_checkin_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER gavebrev_checkin_update_timestamp BEFORE UPDATE ON giveffektivt.gavebrev_checkin FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: gavebrev gavebrev_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER gavebrev_update_timestamp BEFORE UPDATE ON giveffektivt.gavebrev FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: charge initialize_company_receipt_status; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER initialize_company_receipt_status BEFORE INSERT ON giveffektivt.charge FOR EACH ROW EXECUTE FUNCTION giveffektivt.initialize_company_receipt_status();


--
-- Name: max_tax_deduction max_tax_deduction_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER max_tax_deduction_update_timestamp BEFORE UPDATE ON giveffektivt.max_tax_deduction FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: charge_transfer prepare_charge_transfer_allocation; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER prepare_charge_transfer_allocation BEFORE INSERT OR DELETE OR UPDATE ON giveffektivt.charge_transfer FOR EACH ROW EXECUTE FUNCTION giveffektivt.prepare_charge_transfer_allocation();


--
-- Name: transfer set_transfer_default_unit; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER set_transfer_default_unit BEFORE INSERT ON giveffektivt.transfer FOR EACH ROW EXECUTE FUNCTION giveffektivt.set_transfer_default_unit();


--
-- Name: skat_gaveskema skat_gaveskema_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER skat_gaveskema_update_timestamp BEFORE UPDATE ON giveffektivt.skat_gaveskema FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: skat skat_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER skat_update_timestamp BEFORE UPDATE ON giveffektivt.skat FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: survey survey_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER survey_update_timestamp BEFORE UPDATE ON giveffektivt.survey FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: transfer_history transfer_history_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER transfer_history_update_timestamp BEFORE UPDATE ON giveffektivt.transfer_history FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: transfer transfers_update_timestamp; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER transfers_update_timestamp BEFORE UPDATE ON giveffektivt.transfer FOR EACH ROW EXECUTE FUNCTION giveffektivt.trigger_update_timestamp();


--
-- Name: charge trigger_audit_log_charge; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_charge AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.charge FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: charge_transfer trigger_audit_log_charge_transfer; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_charge_transfer AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.charge_transfer FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: donation trigger_audit_log_donation; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_donation AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.donation FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: donor trigger_audit_log_donor; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_donor AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.donor FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: earmark trigger_audit_log_earmark; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_earmark AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.earmark FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: fundraiser trigger_audit_log_fundraiser; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_fundraiser AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.fundraiser FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: fundraiser_activity_checkin trigger_audit_log_fundraiser_activity_checkin; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_fundraiser_activity_checkin AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.fundraiser_activity_checkin FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: gavebrev trigger_audit_log_gavebrev; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_gavebrev AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.gavebrev FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: gavebrev_checkin trigger_audit_log_gavebrev_checkin; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_gavebrev_checkin AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.gavebrev_checkin FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: max_tax_deduction trigger_audit_log_max_tax_deduction; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_max_tax_deduction AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.max_tax_deduction FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: skat trigger_audit_log_skat; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_skat AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.skat FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: skat_gaveskema trigger_audit_log_skat_gaveskema; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_skat_gaveskema AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.skat_gaveskema FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: transfer trigger_audit_log_transfer; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_transfer AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.transfer FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: transfer_history trigger_audit_log_transfer_history; Type: TRIGGER; Schema: giveffektivt; Owner: -
--

CREATE TRIGGER trigger_audit_log_transfer_history AFTER INSERT OR DELETE OR UPDATE ON giveffektivt.transfer_history FOR EACH ROW EXECUTE FUNCTION giveffektivt.record_audit_log();


--
-- Name: charge _charge_donation_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge
    ADD CONSTRAINT _charge_donation_id_fkey FOREIGN KEY (donation_id) REFERENCES giveffektivt.donation(id);


--
-- Name: donation _donation_donor_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.donation
    ADD CONSTRAINT _donation_donor_id_fkey FOREIGN KEY (donor_id) REFERENCES giveffektivt.donor(id);


--
-- Name: fundraiser_activity_checkin _fundraiser_activity_checkin_fundraiser_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.fundraiser_activity_checkin
    ADD CONSTRAINT _fundraiser_activity_checkin_fundraiser_id_fkey FOREIGN KEY (fundraiser_id) REFERENCES giveffektivt.fundraiser(id);


--
-- Name: gavebrev_checkin _gavebrev_checkin_donor_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.gavebrev_checkin
    ADD CONSTRAINT _gavebrev_checkin_donor_id_fkey FOREIGN KEY (donor_id) REFERENCES giveffektivt.donor(id);


--
-- Name: gavebrev _gavebrev_donor_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.gavebrev
    ADD CONSTRAINT _gavebrev_donor_id_fkey FOREIGN KEY (donor_id) REFERENCES giveffektivt.donor(id);


--
-- Name: admin_passkey_session admin_passkey_session_credential_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.admin_passkey_session
    ADD CONSTRAINT admin_passkey_session_credential_id_fkey FOREIGN KEY (credential_id) REFERENCES giveffektivt.admin_passkey(id) ON DELETE CASCADE;


--
-- Name: charge charge_bank_transaction_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge
    ADD CONSTRAINT charge_bank_transaction_id_fkey FOREIGN KEY (bank_transaction_id) REFERENCES giveffektivt.bank_transaction(id);


--
-- Name: charge_transfer charge_transfer_charge_id_donation_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge_transfer
    ADD CONSTRAINT charge_transfer_charge_id_donation_id_fkey FOREIGN KEY (charge_id, donation_id) REFERENCES giveffektivt.charge(id, donation_id);


--
-- Name: charge_transfer charge_transfer_donation_id_earmark_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge_transfer
    ADD CONSTRAINT charge_transfer_donation_id_earmark_fkey FOREIGN KEY (donation_id, earmark) REFERENCES giveffektivt.earmark(donation_id, recipient);


--
-- Name: charge_transfer charge_transfer_transfer_id_earmark_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.charge_transfer
    ADD CONSTRAINT charge_transfer_transfer_id_earmark_fkey FOREIGN KEY (transfer_id, earmark) REFERENCES giveffektivt.transfer(id, earmark);


--
-- Name: earmark earmark_donation_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.earmark
    ADD CONSTRAINT earmark_donation_id_fkey FOREIGN KEY (donation_id) REFERENCES giveffektivt.donation(id);


--
-- Name: survey survey_donor_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.survey
    ADD CONSTRAINT survey_donor_id_fkey FOREIGN KEY (donor_id) REFERENCES giveffektivt.donor(id);


--
-- Name: transfer transfer_bank_transaction_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer
    ADD CONSTRAINT transfer_bank_transaction_id_fkey FOREIGN KEY (bank_transaction_id) REFERENCES giveffektivt.bank_transaction(id);


--
-- Name: transfer_history_member transfer_history_member_history_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer_history_member
    ADD CONSTRAINT transfer_history_member_history_id_fkey FOREIGN KEY (history_id) REFERENCES giveffektivt.transfer_history(id) ON DELETE CASCADE;


--
-- Name: transfer_history_member transfer_history_member_transfer_id_fkey; Type: FK CONSTRAINT; Schema: giveffektivt; Owner: -
--

ALTER TABLE ONLY giveffektivt.transfer_history_member
    ADD CONSTRAINT transfer_history_member_transfer_id_fkey FOREIGN KEY (transfer_id) REFERENCES giveffektivt.transfer(id) ON DELETE RESTRICT;


--
-- PostgreSQL database dump complete
--

\unrestrict dbmate


--
-- Dbmate schema migrations
--

INSERT INTO giveffektivt.schema_migrations (version) VALUES
    ('20220620123223'),
    ('20220811105252'),
    ('20220812002209'),
    ('20220812162001'),
    ('20220816152738'),
    ('20220823110152'),
    ('20220824195743'),
    ('20220902221653'),
    ('20221007155850'),
    ('20221007165120'),
    ('20221008192012'),
    ('20221008192244'),
    ('20221026214644'),
    ('20221203144140'),
    ('20221216134936'),
    ('20221219103355'),
    ('20221219110329'),
    ('20221220103725'),
    ('20221221112039'),
    ('20221222112923'),
    ('20221223214535'),
    ('20230402233801'),
    ('20230402233802'),
    ('20230402233803'),
    ('20230402233804'),
    ('20230402233805'),
    ('20230514103740'),
    ('20230529101957'),
    ('20230619200209'),
    ('20230619213220'),
    ('20230626100725'),
    ('20230703175813'),
    ('20230826132840'),
    ('20230830183452'),
    ('20231106141243'),
    ('20231112162539'),
    ('20231212102739'),
    ('20231218184326'),
    ('20240115002613'),
    ('20240303130208'),
    ('20240308103949'),
    ('20240321100834'),
    ('20240810181005'),
    ('20240814200924'),
    ('20240817162007'),
    ('20240923191628'),
    ('20241009084603'),
    ('20241108133243'),
    ('20241113220928'),
    ('20241120215013'),
    ('20241121213227'),
    ('20241123140526'),
    ('20241211133732'),
    ('20241212214448'),
    ('20241230123042'),
    ('20250102125637'),
    ('20250103112739'),
    ('20250103221157'),
    ('20250110151414'),
    ('20250110190651'),
    ('20250115215315'),
    ('20250120213832'),
    ('20250122172829'),
    ('20250127221911'),
    ('20250223142559'),
    ('20250306220252'),
    ('20250330185137'),
    ('20250725112716'),
    ('20250802174406'),
    ('20250810104141'),
    ('20250810124953'),
    ('20250810164551'),
    ('20250819212352'),
    ('20250823163447'),
    ('20250823202042'),
    ('20251027105347'),
    ('20251106222252'),
    ('20251112140137'),
    ('20251208225104'),
    ('20260116100833'),
    ('20260119133936'),
    ('20260512084723'),
    ('20260724221542'),
    ('20260730164044'),
    ('20260730210937'),
    ('20260801120000'),
    ('20260801130000'),
    ('20260901165953'),
    ('20260901173341'),
    ('20260919232349'),
    ('20260920001055'),
    ('20261001225542'),
    ('20261001225543'),
    ('20261001230906'),
    ('20261115101104'),
    ('20261121212433'),
    ('20261219203542'),
    ('20261226125342'),
    ('20261226175016'),
    ('20261227160727'),
    ('20261228144036'),
    ('20261229154622'),
    ('20261229180039'),
    ('20261230101924'),
    ('99999999999999');
