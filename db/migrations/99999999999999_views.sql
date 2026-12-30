-- migrate:up
drop view if exists annual_email_report,
annual_tax_report,
annual_tax_report_const,
annual_tax_report_current_payments,
annual_tax_report_data,
annual_tax_report_gavebrev_all_payments,
annual_tax_report_gavebrev_checkins,
annual_tax_report_gavebrev_expected_totals,
annual_tax_report_gavebrev_results,
annual_tax_report_gavebrev_since,
annual_tax_report_gaveskema,
annual_tax_report_pending_update,
skat_reported_totals,
charged_donations,
charged_donations_by_transfer,
charged_donations_by_transfer_internal,
charge_earmark_allocations,
charged_donations_internal,
charged_memberships,
charged_memberships_internal,
charged_or_created_donations,
charges_to_charge,
crm_export,
donations_overview,
donations_overview_internal,
donations_to_create_charges,
donations_to_create_retry_charges,
donations_to_email,
donor_acquisition,
donor_impact_report,
failed_recurring_donations,
failed_recurring_donations_to_auto_renew,
gavebrev_checkins_to_create,
gwwc_money_moved,
ignored_renewals,
kpi,
pending_distribution,
pending_by_receipt,
bank_earmark_check,
bank_value_events,
bank_budget,
renew_donations_to_email,
results_monthly_outputs,
schedule_memberships_charges,
time_distribution_daily,
time_distribution_monthly,
transfer_overview,
transfer_overview_allocations,
transfer_pending,
transferred_distribution,
value_lost_analysis cascade;

drop function if exists match_bank_payment,
bank_matched_text,
refuse_bank_payment,
match_bank_transfer,
one_edit_apart,
register_donation,
change_donation,
copy_donation,
change_donor_tax_unit,
register_gavebrev,
gavebrev_promised_amount,
gavebrev_tax_year_result,
recreate_failed_recurring_donation,
general_assembly_invitations cascade;

--------------------------------------
create view donations_overview_internal as
select
    p.id as donor_id,
    p.name,
    p.email,
    p.address,
    p.postcode,
    p.city,
    p.country,
    p.tin,
    p.birthday,
    p.created_at as donor_created_at,
    p.updated_at as donor_updated_at,
    d.id as donation_id,
    d.frequency,
    d.amount,
    coalesce(
        (
            select
                string_agg(
                    e.recipient || '=' || e.amount,
                    ', '
                    order by
                        e.amount desc
                )
            from
                earmark e
            where
                e.donation_id = d.id
        ),
        ''
    ) as earmarks,
    d.cancelled,
    d.subscription_confirmed_at,
    d.method,
    d.gateway,
    d.gateway_metadata as donation_gateway_metadata,
    d.tax_deductible,
    d.fundraiser_id,
    d.referral_code,
    d.emailed as donation_emailed,
    d.created_at as donation_created_at,
    d.updated_at as donation_updated_at,
    c.id as charge_id,
    c.short_id as charge_short_id,
    c.status,
    c.retry,
    c.gateway_metadata as charge_gateway_metadata,
    c.company_receipt_status,
    c.created_at as charged_at,
    c.updated_at as charge_updated_at
from
    donor p
    join donation d on d.donor_id = p.id
    left join charge c on c.donation_id = d.id
order by
    c.created_at desc nulls last;

create view donations_overview
with
    (security_barrier = true) as
select
    donor_id,
    case
        when pg_has_role(current_user, 'reader_contact', 'member') then name
        else '***'
    end as name,
    case
        when pg_has_role(current_user, 'reader_contact', 'member') then email
        else '***'
    end as email,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then address
        else '***'
    end as address,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then postcode
        else '***'
    end as postcode,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then city
        else '***'
    end as city,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then country
        else '***'
    end as country,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then tin
        else '***'
    end as tin,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then birthday
        else null
    end as birthday,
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
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then donation_gateway_metadata
        else null
    end as donation_gateway_metadata,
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
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then charge_gateway_metadata
        else null
    end as charge_gateway_metadata,
    case
        when pg_has_role(current_user, 'reader_sensitive', 'member') then company_receipt_status
        else null
    end as company_receipt_status,
    charged_at,
    charge_updated_at
from
    donations_overview_internal;

grant
select
    on donations_overview to reader;

--------------------------------------
create view charged_donations_internal as
select
    *
from
    donations_overview_internal d
where
    d.status = 'charged'
    and not exists (
        select
            1
        from
            earmark e
        where
            e.donation_id = d.donation_id
            and e.recipient = 'medlemskab'
    );

create view charged_donations as
select
    *
from
    donations_overview d
where
    d.status = 'charged'
    and not exists (
        select
            1
        from
            earmark e
        where
            e.donation_id = d.donation_id
            and e.recipient = 'medlemskab'
    );

grant
select
    on charged_donations to reader;

--------------------------------------
create view charged_or_created_donations as
select
    *
from
    donations_overview_internal d
where
    d.status in ('charged', 'created')
    and not exists (
        select
            1
        from
            earmark e
        where
            e.donation_id = d.donation_id
            and e.recipient = 'medlemskab'
    );

--------------------------------------
create view charged_memberships_internal as
select
    *
from
    donations_overview_internal d
where
    d.status = 'charged'
    and exists (
        select
            1
        from
            earmark e
        where
            e.donation_id = d.donation_id
            and e.recipient = 'medlemskab'
    );

create view charged_memberships as
select
    *
from
    donations_overview d
where
    d.status = 'charged'
    and exists (
        select
            1
        from
            earmark e
        where
            e.donation_id = d.donation_id
            and e.recipient = 'medlemskab'
    );

grant
select
    on charged_memberships to reader;

--------------------------------------
create view charge_earmark_allocations as
select
    c.id as charge_id,
    c.donation_id,
    e.recipient as earmark,
    allocation.transfer_id,
    allocation.amount
from
    charge c
    join earmark e on e.donation_id = c.donation_id
    cross join lateral (
        select ct.transfer_id, ct.amount
        from charge_transfer ct
        where ct.charge_id = c.id and ct.earmark = e.recipient
        union all
        select null::uuid, e.amount - coalesce(sum(ct.amount), 0)
        from charge_transfer ct
        where ct.charge_id = c.id and ct.earmark = e.recipient
        having e.amount - coalesce(sum(ct.amount), 0) > 0
    ) allocation
where
    c.status = 'charged';

grant select on charge_earmark_allocations to writer;

create view charged_donations_by_transfer_internal as
select
    cd.donor_id,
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
from
    charged_donations_internal cd
    join charge_earmark_allocations allocation on allocation.charge_id = cd.charge_id
order by
    cd.charged_at desc;

create view charged_donations_by_transfer as
select
    cd.donor_id,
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
from
    charged_donations cd
    join charge_earmark_allocations allocation on allocation.charge_id = cd.charge_id
order by
    cd.charged_at desc;

grant
select
    on charged_donations_by_transfer to reader;

--------------------------------------
create view donations_to_create_charges as
select
    *
from
    (
        select distinct
            on (d.id) d.id as donation_id,
            d.frequency,
            c.created_at as last_charge,
            (
                case
                    when d.frequency = 'monthly' then c.created_at + interval '1 month'
                    when d.frequency = 'yearly' then c.created_at + interval '1 year'
                end
            ) as next_charge
        from
            donation d
            inner join charge c on c.donation_id = d.id
        where
            gateway in ('Quickpay', 'Scanpay')
            and not cancelled
            and frequency in ('monthly', 'yearly')
        order by
            d.id,
            c.created_at desc
    ) s
where
    next_charge <= now();

grant
select
    on donations_to_create_charges to reader_sensitive;

select
    cron.schedule (
        'create-charges',
        '0 * * * *',
        'insert into charge(donation_id, created_at, status) select donation_id, next_charge, ''created'' from donations_to_create_charges'
    );

--------------------------------------
select
    cron.schedule (
        'abort-abandoned-charges',
        '10 * * * *',
        'update charge set status=''error'' where status in (''created'', ''waiting'') and greatest(created_at, updated_at) < now() - interval ''5 days'''
    );

--------------------------------------
create view donations_to_create_retry_charges as
with
    latest_charges as (
        select distinct
            on (donation_id) *
        from
            charge
        order by
            donation_id,
            created_at desc,
            updated_at desc,
            id desc
    )
select
    lc.donation_id,
    lc.retry + 1 as retry
from
    latest_charges lc
    inner join donation d on lc.donation_id = d.id
where
    not d.cancelled
    and d.frequency != 'once'
    and lc.status = 'error'
    and lc.retry < 2
    and lc.updated_at <= now() - interval '1 day';

grant
select
    on donations_to_create_retry_charges to reader_sensitive;

select
    cron.schedule (
        'create-retry-charges',
        '20 * * * *',
        'insert into charge(donation_id, created_at, status, retry) select donation_id, now(), ''created'', retry from donations_to_create_retry_charges'
    );

--------------------------------------
create view gavebrev_checkins_to_create as
with
    eligible_years as (
        select distinct
            g.donor_id,
            y.year::numeric as year
        from
            gavebrev g
            cross join lateral generate_series(
                extract(
                    year
                    from
                        g.started_at
                )::int,
                extract(
                    year
                    from
                        current_date
                )::int
            ) as y (year)
        where
            g.status = 'signed'
            and g.started_at < make_date(y.year + 1, 1, 1)
            and g.stopped_at > make_date(y.year, 1, 1)
    )
select
    e.donor_id,
    e.year,
    coalesce(c.income_verified, c.income_preliminary, c.income_inferred) as income_inferred
from
    eligible_years e
    left join gavebrev_checkin existing on existing.donor_id = e.donor_id
    and existing.year = e.year
    left join lateral (
        select
            c.income_verified,
            c.income_preliminary,
            c.income_inferred
        from
            gavebrev_checkin c
        where
            c.donor_id = e.donor_id
            and c.year < e.year
        order by
            c.year desc
        limit
            1
    ) c on true
where
    existing.id is null;

grant
select
    on gavebrev_checkins_to_create to reader_sensitive;

select
    cron.unschedule(jobid)
from
    cron.job
where
    jobname = 'create-gavebrev-checkins'
    and database = current_database();

--------------------------------------
create view donations_to_email as
with
    latest_charge as (
        select distinct
            on (donation_id) donation_id,
            id,
            status
        from
            charge
        order by
            donation_id,
            created_at desc
    ),
    earmark_details as (
        select
            donation_id,
            jsonb_agg(
                jsonb_build_object('recipient', recipient, 'amount', amount)
                order by
                    recipient
            ) as earmarks
        from
            earmark
        group by
            donation_id
    )
select
    d.id,
    p.email,
    d.amount,
    ed.earmarks,
    d.frequency,
    d.tax_deductible,
    d.referral_code,
    not exists (
        select
            1
        from
            charged_memberships_internal m
        where
            m.donor_id = d.donor_id
            and m.charged_at >= now() - interval '1 year'
    ) as suggest_membership
from
    donor p
    join donation d on d.donor_id = p.id
    join latest_charge c on c.donation_id = d.id
    join earmark_details ed on ed.donation_id = d.id
where
    d.emailed = 'no'
    and (
        c.status = 'charged'
        or (
            d.method = 'MobilePay'
            and d.frequency <> 'once'
            and c.status <> 'error'
        )
    );

grant
select
    on donations_to_email to reader_sensitive;

grant
update on donations_to_email to writer;

--------------------------------------
create view renew_donations_to_email as
with
    single_recipient as (
        select
            donation_id,
            case
                when count(*) = 1 then max(recipient)
                else null
            end as recipient
        from
            earmark
        group by
            donation_id
    )
select
    d.id,
    p.email,
    p.name,
    sr.recipient
from
    donor p
    join donation d on d.donor_id = p.id
    left join single_recipient sr on sr.donation_id = d.id
where
    d.emailed = 'renew-no';

grant
select
    on renew_donations_to_email to reader_sensitive;

grant
select
    on renew_donations_to_email to cron;

--------------------------------------
create view charges_to_charge as
select
    c.id,
    c.short_id,
    email,
    amount,
    gateway,
    method,
    c.gateway_metadata,
    d.gateway_metadata as donation_gateway_metadata
from
    donor dc
    inner join donation d on d.donor_id = dc.id
    inner join charge c on c.donation_id = d.id
where
    gateway in ('Quickpay', 'Scanpay')
    and not cancelled
    and status = 'created'
    and c.created_at <= now();

grant
select
    on charges_to_charge to reader_sensitive;

grant
update on charges_to_charge to writer;

--------------------------------------
create view failed_recurring_donations as
with
    single_recipient as (
        select
            donation_id,
            case
                when count(*) = 1 then max(recipient)
                else null
            end as recipient
        from
            earmark
        group by
            donation_id
    )
select
    *
from
    (
        select distinct
            on (d.id) c.created_at as failed_at,
            c.id as charge_id,
            c.short_id,
            d.amount,
            d.method,
            d.gateway,
            p.id as donor_id,
            p.name as donor_name,
            p.email as donor_email,
            d.id as donation_id,
            d.gateway_metadata,
            sr.recipient,
            d.frequency,
            d.tax_deductible,
            d.fundraiser_id,
            d.message,
            c.status
        from
            donation d
            inner join donor p on d.donor_id = p.id
            inner join charge c on c.donation_id = d.id
            left join single_recipient sr on sr.donation_id = d.id
        where
            d.gateway in ('Quickpay', 'Scanpay')
            and not d.cancelled
            and d.frequency in ('monthly', 'yearly')
            and d.subscription_confirmed_at is not null
        order by
            d.id,
            c.created_at desc
    ) s
where
    status = 'error'
order by
    failed_at desc;

grant
select
    on failed_recurring_donations to reader_sensitive;

---------
create view failed_recurring_donations_to_auto_renew as
with
    latest_charges as (
        select
            c.donation_id as id,
            c.status,
            exists (
                select
                    1
                from
                    earmark e
                where
                    e.donation_id = d.id
                    and e.recipient = 'medlemskab'
            ) as is_membership,
            row_number() over (
                partition by
                    c.donation_id
                order by
                    c.created_at desc,
                    c.id desc
            ) as rn
        from
            donation d
            join charge c on c.donation_id = d.id
        where
            d.frequency in ('monthly', 'yearly')
            and not d.cancelled
    )
select
    id
from
    latest_charges
where
    rn <= case
        when is_membership then 6 -- TODO April 2027 => change to 3
        else 6
    end
group by
    id,
    is_membership
having
    count(*) = case
        when is_membership then 6 -- TODO April 2027 => change to 3
        else 6
    end
    and bool_and(status = 'error')
order by
    id;

grant
select
    on failed_recurring_donations_to_auto_renew to reader_sensitive;

grant
update on failed_recurring_donations_to_auto_renew to writer;

--------------------------------------
create view annual_tax_report_const as
select
    date_trunc('year', now() - interval '9 months') as year_from,
    date_trunc('year', now() + interval '3 months') as year_to;

grant select on annual_tax_report_const to reader_sensitive;

create view annual_tax_report_current_payments as
select
    tin,
    round(sum(amount)) as total,
    min(
        extract(
            year
            from
                charged_at
        )
    ) as year
from
    annual_tax_report_const
    cross join charged_donations_internal
where
    charged_at <@ tstzrange (year_from, year_to, '[)')
    and tax_deductible
group by
    tin;

create view annual_tax_report_gavebrev_since as
select
    donor_id,
    tin,
    min(
        extract(
            year
            from
                started_at
        )
    ) as gavebrev_start
from
    annual_tax_report_const
    join gavebrev g on g.status = 'signed'
    and g.started_at < year_to
    and g.stopped_at > year_from
    join donor p on p.id = donor_id
group by
    donor_id,
    tin;

create view annual_tax_report_gavebrev_checkins as
select
    tin,
    y as year,
    coalesce(c.income_verified, c.income_preliminary, c.income_inferred, 0) as income,
    case
        when c.year is null then 0
        else c.limit_normal_donation
    end as limit_normal_donation,
    c.percentage_tier_threshold
from
    annual_tax_report_const
    cross join annual_tax_report_gavebrev_since g
    cross join generate_series(
        g.gavebrev_start,
        extract(
            year
            from
                year_to
        ) - 1
    ) as y
    left join gavebrev_checkin c on c.year = y
    and c.donor_id = g.donor_id;

create function gavebrev_promised_amount (
    p_type gavebrev_type,
    p_rate_or_amount numeric,
    p_minimum numeric,
    p_upper_rate numeric,
    p_tier_threshold numeric,
    p_income numeric
) returns numeric language sql immutable as $$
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

grant execute on function gavebrev_promised_amount (gavebrev_type, numeric, numeric, numeric, numeric, numeric) to reader_sensitive;

create view annual_tax_report_gavebrev_expected_totals as
select
    c.tin,
    c.year,
    c.income,
    c.limit_normal_donation,
    case when count(a.promised) = count(*) then round(sum(a.promised)) end as expected_total
from
    annual_tax_report_gavebrev_checkins c
    inner join donor p on p.tin = c.tin
    inner join gavebrev g on g.donor_id = p.id
    and g.status = 'signed'
    and g.started_at < make_date(c.year::int + 1, 1, 1)
    and g.stopped_at > make_date(c.year::int, 1, 1)
    cross join lateral (
        select gavebrev_promised_amount(g.type, g.amount, g.minimal_income, g.percentage_above_threshold, c.percentage_tier_threshold, c.income) as promised
    ) a
group by
    c.tin,
    c.year,
    c.income,
    c.limit_normal_donation;

create view annual_tax_report_gavebrev_all_payments as
with
    gavebrev_per_tin as (
        select
            tin,
            min(started_at) as started_at,
            max(stopped_at) as stopped_at
        from
            gavebrev g
            inner join donor p on g.donor_id = p.id
        where
            g.status = 'signed'
        group by
            tin
    ),
    gavebrev_tin_years_until_now as (
        select
            tin,
            generate_series(
                extract(
                    year
                    from
                        started_at
                ),
                extract(
                    year
                    from
                        year_from
                )
            ) as year
        from
            annual_tax_report_const
            cross join gavebrev_per_tin g
        where
            started_at <= year_from
            and stopped_at > year_from
    ),
    gavebrev_tin_all_donations_per_year as (
        select
            i.tin,
            i.year,
            amount
        from
            gavebrev_tin_years_until_now i
            inner join charged_donations_internal c on i.tin = c.tin
            and i.year = extract(
                year
                from
                    charged_at
            )
        where
            tax_deductible
    )
select
    i.tin,
    i.year,
    coalesce(round(sum(d.amount)), 0) as actual_total
from
    gavebrev_tin_years_until_now i
    left join gavebrev_tin_all_donations_per_year d on i.tin = d.tin
    and i.year = d.year
group by
    i.tin,
    i.year
order by
    i.tin,
    i.year;

create function gavebrev_tax_year_result (
    p_expected numeric,
    p_actual numeric,
    p_income numeric,
    p_limit_normal numeric,
    p_max_deduction numeric,
    p_previous_balance numeric,
    p_has_previous boolean
) returns table (
    can_be_reported_this_year numeric,
    non_gavebrev_total numeric,
    gavebrev_total numeric,
    aconto_debt numeric
) language sql immutable as $$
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

grant execute on function gavebrev_tax_year_result (numeric, numeric, numeric, numeric, numeric, numeric, boolean) to reader_sensitive;

create view annual_tax_report_gavebrev_results as
with recursive
    inputs as materialized (
        select get.tin, get.year, get.expected_total, gap.actual_total,
            get.income, get.limit_normal_donation, m.value as max_deduction
        from annual_tax_report_gavebrev_expected_totals get
        inner join annual_tax_report_gavebrev_all_payments gap on gap.tin = get.tin and gap.year = get.year
        left join max_tax_deduction m on m.year = get.year
    ),
    data as (
        select
            *
        from
            (
                select distinct
                    on (get.tin) get.tin,
                    get.year,
                    b.can_be_reported_this_year,
                    get.expected_total,
                    get.actual_total,
                    b.non_gavebrev_total,
                    b.gavebrev_total as result,
                    b.aconto_debt
                from
                    inputs get
                    cross join lateral gavebrev_tax_year_result(
                        get.expected_total, get.actual_total, get.income, get.limit_normal_donation, get.max_deduction, null, false
                    ) b
                order by
                    get.tin,
                    get.year
            ) _a
        union all
        select
            get.tin,
            get.year,
            b.can_be_reported_this_year,
            get.expected_total,
            get.actual_total,
            b.non_gavebrev_total,
            b.gavebrev_total as result,
            b.aconto_debt
        from
            inputs get
            inner join data on data.tin = get.tin
            and data.year = get.year - 1
            cross join lateral gavebrev_tax_year_result(
                get.expected_total, get.actual_total, get.income, get.limit_normal_donation, get.max_deduction, data.aconto_debt, true
            ) b
    )
select
    *
from
    data;

create view annual_tax_report_data as
with
    gavebrev_results as materialized (
        select * from annual_tax_report_gavebrev_results
    ),
    with_gavebrev as (
        select distinct
            on (gr.tin) 'L' as ll8a_or_gavebrev,
            gr.tin,
            gr.result as total,
            gr.aconto_debt,
            gr.year
        from
            gavebrev_results gr
        order by
            gr.tin,
            gr.year desc
    ),
    gavebrev_current_non_gavebrev_total as (
        select distinct
            on (gr.tin) gr.tin,
            gr.year,
            gr.non_gavebrev_total
        from
            gavebrev_results gr
        order by
            gr.tin,
            gr.year desc
    ),
    without_gavebrev as (
        select
            'A' as ll8a_or_gavebrev,
            d.tin,
            coalesce(gr.non_gavebrev_total, d.total) as total,
            0 as aconto_debt,
            d.year
        from
            annual_tax_report_current_payments d
            left join gavebrev_current_non_gavebrev_total gr on gr.tin = d.tin
    ),
    data as (
        select
            *
        from
            with_gavebrev
        union
        select
            *
        from
            without_gavebrev
    )
select
    *
from
    data
where
    total > 0
    or aconto_debt > 0
order by
    tin,
    ll8a_or_gavebrev desc;

create view annual_tax_report as
select
    2262 as const,
    42490903 as ge_cvr,
    replace(tin, '-', '') as donor_cpr,
    year,
    '' as blank,
    total,
    ll8a_or_gavebrev,
    '' as ge_notes,
    0 as rettekode
from
    annual_tax_report_data
where
    total > 0;

grant
select
    on annual_tax_report to reader_sensitive;

grant
select
    on annual_tax_report_gavebrev_results to reader_sensitive;

grant select on annual_tax_report_gavebrev_since to reader_sensitive;

--------------------------------------
create view annual_tax_report_gaveskema as
with
    const as (
        select
            date_trunc('year', now() - interval '9 months') as year_from,
            date_trunc('year', now() + interval '3 months') as year_to
    ),
    report as (
        select
            *
        from
            annual_tax_report
    ),
    donors_200 as (
        select
            count(donor_cpr) as count_donors_donated_min_200_kr
        from
            report
        where
            ll8a_or_gavebrev = 'A'
            and total >= 200
    ),
    members as (
        select
            count(distinct tin) as count_members
        from
            const
            cross join charged_memberships_internal c
        where
            charged_at <@ tstzrange (year_from, year_to, '[)')
    ),
    donated_A as (
        select
            coalesce(sum(total), 0) as amount_donated_A
        from
            report
        where
            ll8a_or_gavebrev = 'A'
    ),
    donated_L as (
        select
            coalesce(sum(total), 0) as amount_donated_L
        from
            report
        where
            ll8a_or_gavebrev = 'L'
    ),
    donated_total as (
        select
            coalesce(sum(amount), 0) as amount_donated_total
        from
            const
            cross join charged_donations_internal c
        where
            charged_at <@ tstzrange (year_from, year_to, '[)')
    )
select
    extract(
        year
        from
            year_from
    ) as year,
    count_donors_donated_min_200_kr,
    count_members,
    amount_donated_A,
    amount_donated_L,
    amount_donated_total
from
    const,
    donors_200,
    members,
    donated_A,
    donated_L,
    donated_total;

grant
select
    on annual_tax_report_gaveskema to reader;

--------------------------------------
create view skat_reported_totals as
with latest_original as (
    select distinct on (year, donor_cpr, ll8a_or_gavebrev)
        year, donor_cpr, ll8a_or_gavebrev, created_at, id
    from skat
    where rettekode = 0
    order by year, donor_cpr, ll8a_or_gavebrev, created_at desc, id desc
)
select s.year, s.donor_cpr, s.ll8a_or_gavebrev, sum(s.total) as total
from skat s
left join latest_original b using (year, donor_cpr, ll8a_or_gavebrev)
where case
    when s.rettekode = 0 then s.id = b.id
    else b.id is null or s.created_at >= b.created_at
end
group by s.year, s.donor_cpr, s.ll8a_or_gavebrev;

grant select on skat_reported_totals to reader_sensitive;

create view annual_tax_report_pending_update as
with last_reported as (
    select s.*
    from skat_reported_totals s
    join annual_tax_report_const c on s.year = extract(year from c.year_from)
)
select
    coalesce(a.year, s.year) as year,
    coalesce(a.donor_cpr, s.donor_cpr) as donor_cpr,
    coalesce(a.ll8a_or_gavebrev, s.ll8a_or_gavebrev) as ll8a_or_gavebrev,
    coalesce(a.total, 0) - coalesce(s.total, 0) as difference
from
    annual_tax_report a
    full outer join last_reported s on s.donor_cpr = a.donor_cpr
    and s.ll8a_or_gavebrev = a.ll8a_or_gavebrev
    and s.year = a.year
where
    coalesce(a.total, 0) != coalesce(s.total, 0)
order by
    coalesce(a.donor_cpr, s.donor_cpr),
    coalesce(a.ll8a_or_gavebrev, s.ll8a_or_gavebrev),
    coalesce(a.year, s.year);

grant
select
    on annual_tax_report_pending_update to reader_sensitive;

--------------------------------------
create view annual_email_report as
with
    const as (
        select
            date_trunc('year', now() - interval '9 months') as year_from,
            date_trunc('year', now() + interval '3 months') as year_to
    ),
    data_per_transfer as (
        select
            cdt.tin,
            cdt.email,
            cdt.tax_deductible,
            min(t.recipient) as recipient,
            min(t.unit) as unit_label,
            round(sum(cdt.amount) / max(t.exchange_rate) / (max(t.unit_cost_external) / max(t.unit_cost_conversion)), 1) as unit,
            sum(cdt.amount) as amount,
            min(cdt.charged_at) as first_donated
        from
            const
            cross join charged_donations_by_transfer_internal cdt
            left join transfer t on cdt.transfer_id = t.id
        where
            cdt.charged_at <@ tstzrange (year_from, year_to, '[)')
        group by
            cdt.tin,
            cdt.email,
            cdt.tax_deductible,
            t.id
    ),
    data as (
        select
            tin,
            email,
            tax_deductible,
            recipient,
            unit_label,
            sum(unit) as unit,
            sum(amount) as total,
            min(first_donated) as first_donated
        from
            data_per_transfer
        group by
            tin,
            email,
            tax_deductible,
            recipient,
            unit_label
    ),
    members_confirmed as (
        select distinct
            on (tin) tin,
            email
        from
            const
            cross join charged_memberships_internal
        where
            charged_at <@ tstzrange (year_from, year_to, '[)')
    ),
    active_gavebrev as (
        select
            tin
        from
            const
            cross join gavebrev g
            inner join donor p on g.donor_id = p.id
        where
            started_at <= year_from
            and stopped_at > year_from
        group by
            tin
    ),
    email_to_tin_guess as (
        select distinct
            on (email) p.email,
            p.tin
        from
            const
            cross join donor p
            join donation d on p.id = d.donor_id
            join charge c on d.id = c.donation_id
        where
            c.status = 'charged'
            and p.tin is not null
        order by
            email,
            p.tin,
            c.created_at desc
    ),
    with_tax as (
        select
            *
        from
            data
        where
            tax_deductible
    ),
    with_tin_no_tax as (
        select
            *
        from
            data
        where
            not tax_deductible
            and tin is not null
    ),
    with_no_tin_no_tax as (
        select
            *
        from
            data
        where
            not tax_deductible
            and tin is null
    )
select
    coalesce(a.tin, b.tin, d.tin) as tin,
    coalesce(a.email, b.email, c.email) as email,
    coalesce(a.tin, b.tin) is null
    and d.tin is not null as is_tin_guessed,
    length(coalesce(a.tin, b.tin, d.tin, '')) = 8 as is_company,
    e.tin is not null as is_member,
    f.tin is not null as has_gavebrev,
    coalesce(a.recipient, b.recipient, c.recipient) as recipient,
    a.total as amount_tax_deductible,
    nullif(coalesce(b.total, 0) + coalesce(c.total, 0), 0) as amount_not_tax_deductible,
    coalesce(a.total, 0) + coalesce(b.total, 0) + coalesce(c.total, 0) as amount_total,
    coalesce(a.unit, 0) + coalesce(b.unit, 0) + coalesce(c.unit, 0) as unit_total,
    least(a.first_donated, b.first_donated, c.first_donated) as first_donated,
    coalesce(a.unit_label, b.unit_label, c.unit_label) as unit_label
from
    with_tax a
    full join with_tin_no_tax b on a.tin is not distinct from b.tin
    and a.email = b.email
    and a.recipient is not distinct from b.recipient
    and a.unit_label is not distinct from b.unit_label
    full join with_no_tin_no_tax c on coalesce(a.email, b.email) = c.email
    and coalesce(a.recipient, b.recipient) is not distinct from c.recipient
    and coalesce(a.unit_label, b.unit_label) is not distinct from c.unit_label
    left join email_to_tin_guess d on coalesce(a.email, b.email, c.email) = d.email
    left join members_confirmed e on coalesce(a.tin, b.tin, d.tin) = e.tin
    left join active_gavebrev f on coalesce(a.tin, b.tin) = f.tin
order by
    email,
    tin,
    coalesce(a.recipient, b.recipient, c.recipient);

grant
select
    on annual_email_report to reader_sensitive;

--------------------------------------
create view ignored_renewals as
with
    recurring_donations as (
        select
            d.id as donation_id,
            d.donor_id,
            p.name,
            p.email,
            d.amount,
            d.cancelled,
            d.created_at,
            exists (
                select
                    1
                from
                    earmark e
                where
                    e.donation_id = d.id
                    and e.recipient = 'medlemskab'
            ) as is_membership
        from
            donor p
            join donation d on p.id = d.donor_id
        where
            d.frequency != 'once'
    ),
    last_charge as (
        select distinct
            on (d.donor_id, d.is_membership) d.donor_id,
            d.name,
            d.email,
            d.amount,
            d.is_membership,
            c.status,
            c.created_at
        from
            recurring_donations d
            join charge c on d.donation_id = c.donation_id
        order by
            d.donor_id,
            d.is_membership,
            c.created_at desc,
            c.id desc
    ),
    never_activated as (
        select distinct
            on (d.donor_id, d.is_membership) d.donor_id,
            d.is_membership,
            d.donation_id,
            d.created_at
        from
            recurring_donations d
        where
            not d.cancelled
            and not exists (
                select
                    1
                from
                    charge c
                where
                    c.donation_id = d.donation_id
            )
        order by
            d.donor_id,
            d.is_membership,
            d.created_at desc,
            d.donation_id desc
    ),
    last_payment_by_email as (
        select distinct
            on (d.email, d.is_membership) d.email,
            d.is_membership,
            c.created_at
        from
            recurring_donations d
            join charge c on d.donation_id = c.donation_id
        where
            c.status = 'charged'
        order by
            d.email,
            d.is_membership,
            c.created_at desc,
            c.id desc
    ),
    email_to_name as (
        select
            email,
            max(name) as name
        from
            donor
        where
            name is not null
        group by
            email
    )
select
    lc.donor_id,
    coalesce(lc.name, en.name) as name,
    lc.email,
    lc.amount,
    lc.is_membership,
    na.donation_id,
    na.created_at as expired_at,
    now()::date - na.created_at::date as days_ago
from
    last_charge lc
    join never_activated na on lc.donor_id = na.donor_id
    and lc.is_membership = na.is_membership
    left join last_payment_by_email lp on lc.email = lp.email
    and lc.is_membership = lp.is_membership
    left join email_to_name en on lc.email = en.email
where
    lc.status = 'error'
    and na.created_at >= lc.created_at
    and (
        lp.created_at is null
        or lp.created_at < lc.created_at
    )
order by
    na.created_at;

grant
select
    on ignored_renewals to reader_contact;

--------------------------------------
create view transfer_overview_allocations as
select
    t.id as transfer_id,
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
    c.created_at as charged_at
from
    charge_earmark_allocations cdt
    join charge c on c.id = cdt.charge_id
    join transfer t on cdt.transfer_id = t.id
    or (
        cdt.transfer_id is null
        and cdt.earmark = t.earmark
        and cdt.earmark <> 'andet'
        and t.created_at > now()
    );

create view transfer_overview as
with allocations as (
    select
        a.*,
        coalesce('bank:' || b.id, 'registered:' || a.created_at::date) as posting,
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
    from
        transfer_overview_allocations a
        left join bank_transaction b on b.id = a.bank_transaction_id
        and b.matched_at is not null
        left join transfer_history_member m on m.transfer_id = a.transfer_id
        left join transfer_history h on h.id = m.history_id
),
grouped as (
    select
        (array_agg(transfer_id order by created_at desc, transfer_id))[1] as id,
        array_agg(distinct earmark::text order by earmark::text) as earmark,
        recipient,
        unit,
        max(created_at) as created_at,
        sum(amount) as total_dkk,
        case when bool_and(exchange_rate > 0) then sum(amount / exchange_rate) end as total_usd,
        case when min(exchange_rate) = max(exchange_rate) then min(exchange_rate) end as exchange_rate,
        case when min(unit_cost_external) = max(unit_cost_external) then min(unit_cost_external) end as unit_cost_external,
        case when min(unit_cost_conversion) = max(unit_cost_conversion) then min(unit_cost_conversion) end as unit_cost_conversion,
        case when min(life_cost_external) = max(life_cost_external) then min(life_cost_external) end as life_cost_external,
        case
            when bool_and(exchange_rate > 0 and unit_cost_external > 0 and unit_cost_conversion > 0)
            then sum(amount / exchange_rate / (unit_cost_external / unit_cost_conversion))
        end as unit_impact,
        case
            when bool_and(exchange_rate > 0 and unit_cost_external > 0)
            then sum(amount / exchange_rate / unit_cost_external)
        end as unit_impact_gw,
        case
            when bool_and(exchange_rate > 0 and life_cost_external > 0)
            then sum(amount / exchange_rate / life_cost_external)
        end as life_impact,
        max(charged_at) as computed_at,
        max(booked) as sent_at,
        max(description) as message_internal,
        string_agg(distinct unit_gw, ' / ') as unit_gw,
        string_agg(distinct message_recipient, ' · ') as message_recipient,
        string_agg(distinct effectiveness_status, E'\n\n') as effectiveness_status,
        min(receipt_on) as receipt_on,
        string_agg(distinct receipt, E'\n\n') as receipt,
        string_agg(distinct allocation_receipt, E'\n\n') as allocation_receipt,
        string_agg(distinct report, E'\n\n') as report,
        string_agg(distinct geography, E'\n\n') as geography,
        string_agg(distinct unit_cost_notes, E'\n\n') as unit_cost_notes,
        string_agg(distinct life_cost_notes, E'\n\n') as life_cost_notes
    from
        allocations
    group by
        posting,
        recipient,
        unit
)
select
    id,
    earmark,
    case
        when created_at > now() then 'Forventet: '
        else ''
    end || recipient as recipient,
    unit,
    round(total_dkk)::numeric as total_dkk,
    round(total_usd)::numeric as total_usd,
    round(unit_cost_external, 2) as unit_cost_external,
    round(unit_cost_conversion, 2) as unit_cost_conversion,
    round(unit_cost_external / unit_cost_conversion * exchange_rate, 2) as unit_cost_dkk,
    round(unit_impact, 1) as unit_impact,
    round(life_cost_external, 2) as life_cost_external,
    round(life_cost_external * exchange_rate, 2) as life_cost_dkk,
    round(life_impact, 1) as life_impact,
    computed_at,
    case
        when created_at > now() then 'Næste overførsel'
        else to_char(created_at, 'yyyy-mm-dd')
    end as transferred_at,
    unit_gw,
    round(unit_impact_gw, 1) as unit_impact_gw,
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
from
    grouped
order by
    created_at,
    total_dkk desc;

grant
select
    on transfer_overview to everyone;

--------------------------------------
create view results_monthly_outputs as
select
    round(sum(amount)) as total_dkk,
    earmark,
    case
        when created_at > now() then 'Næste overførsel'
        else to_char(created_at, 'yyyy-mm-dd')
    end as transferred_at,
    unit,
    round(sum(amount) / max(exchange_rate) / (max(unit_cost_external) / max(unit_cost_conversion)), 1) as unit_impact,
    case
        when created_at > now() then 'Forventet: '
        else ''
    end || recipient as recipient
from
    transfer_overview_allocations
where
    earmark not in ('drift', 'medlemskab')
group by
    transfer_id,
    earmark,
    recipient,
    unit,
    created_at
union all
select
    round(sum(amount)) as total_dkk,
    earmark,
    date_trunc('month', charged_at)::date::text as transferred_at,
    'kr. til vores arbejde og vækst' as unit,
    round(sum(amount)) as unit_impact,
    'Giv Effektivt' as recipient
from
    charged_donations_by_transfer_internal
where
    earmark = 'drift'
group by
    earmark,
    transferred_at
order by
    transferred_at,
    total_dkk desc;

grant
select
    on results_monthly_outputs to everyone;

--------------------------------------
create view transferred_distribution as
select
    t.recipient,
    round(sum(amount))::numeric as dkk_total,
    count(distinct cdt.charge_id)::numeric as payments_total
from
    charge_earmark_allocations cdt
    join transfer t on cdt.transfer_id = t.id
group by
    t.recipient
order by
    dkk_total desc;

grant
select
    on transferred_distribution to everyone;

--------------------------------------
create view pending_by_receipt as
select a.earmark, c.received_at is not null as received,
    sum(a.amount) as dkk_total, count(*)::integer as payments_total
from charge_earmark_allocations a
join charge c on c.id = a.charge_id
join donation d on d.id = a.donation_id
where a.transfer_id is null
    and (c.received_at is not null or not coalesce(d.gateway_metadata ? 'quickpay_legacy', false))
group by 1, received;
grant select on pending_by_receipt to everyone;

create view bank_earmark_check as
with expected as (
    select earmark, dkk_total as amount from pending_by_receipt where received
    union all
    select ct.earmark, ct.amount
    from charge_transfer ct join transfer t on t.id = ct.transfer_id
    where t.bank_transaction_id is null and t.created_at <= now()
), actual as (
    select e.recipient as earmark, e.amount
    from charge c join earmark e using (donation_id)
    where c.received_at is not null
    union all
    select ct.earmark, -ct.amount
    from charge_transfer ct join transfer t on t.id = ct.transfer_id
    where t.bank_transaction_id is not null
)
select earmark, coalesce(e.amount, 0) as expected, coalesce(a.amount, 0) as actual
from (select earmark, sum(amount) as amount from expected group by earmark) e
full join (select earmark, sum(amount) as amount from actual group by earmark) a using (earmark)
where coalesce(e.amount, 0) <> coalesce(a.amount, 0);
grant select on bank_earmark_check to writer;

create view bank_budget as
with latest as (
    select booked, balance, imported_at from bank_transaction where kind <> 'external' order by booked desc, id desc limit 1
), unresolved as (
    select coalesce(sum(amount) filter (where amount > 0), 0) as reserved,
        count(*)::int as outstanding, count(*) filter (where kind in ('clearhaus','mobilepay','mobilepay_qr')) as settlements
    from bank_transaction where matched_at is null and kind <> 'ignored'
), pending as (
    select coalesce(sum(dkk_total) filter (where earmark not in ('drift','medlemskab')), 0) as earmarked,
        coalesce(sum(dkk_total) filter (where earmark = 'drift'), 0) as earmarked_ops,
        coalesce(sum(dkk_total) filter (where earmark = 'medlemskab'), 0) as earmarked_membership
    from pending_by_receipt where received
), unsent as (
    select coalesce(sum(ct.amount), 0) as unsent from charge_transfer ct join transfer t on t.id = ct.transfer_id
    where t.bank_transaction_id is null and t.created_at <= now()
), budget as (
    select l.*, u.*, p.*, s.unsent,
        case when settlements = 0 then balance - reserved - earmarked - unsent end as available
    from latest l cross join unresolved u cross join pending p cross join unsent s
)
select *, case when available is not null then least(available - earmarked_ops - earmarked_membership, 0) end as fee_shortfall
from budget;
grant select on bank_budget to writer;

create view bank_value_events as
with payments as (
    select d.donor_id, d.gateway_metadata->>'bank_msg' as msg, c.id, c.created_at as paid,
        d.amount, d.cancelled, c.bank_transaction_id
    from charge c join donation d on d.id = c.donation_id
    where c.status = 'charged' and d.method = 'Bank transfer' and d.frequency = 'monthly'
        and d.gateway_metadata ? 'bank_msg'
        and not exists (select from earmark where donation_id = d.id and recipient = 'medlemskab')
), neighbours as (
    select *, lag(amount) over w as previous, lead(amount) over w as following_amount,
        lag(paid) over w as prior_at, lead(paid) over w as next_at
    from payments window w as (partition by donor_id, msg order by paid, bank_transaction_id, id)
), normalized as (
    select *, case when previous = following_amount and paid - prior_at <= interval '40 days'
        and next_at - paid <= interval '40 days' then previous else amount end as base
    from neighbours
), runs as (
    select *, count(*) filter (where new_run) over (partition by donor_id, msg order by paid, bank_transaction_id, id) as run
    from (select *, base is distinct from lag(base) over w or paid >= prior_at + interval '3 months' as new_run
        from normalized window w as (partition by donor_id, msg order by paid, bank_transaction_id, id)) n
), series as (
    select donor_id, msg, run, base, min(paid) as first_at, max(paid) as last_at,
        count(*) > 1 or (not bool_and(cancelled) and max(paid) >= now() - interval '40 days') as recurring,
        bool_and(cancelled) or max(paid) < now() - interval '40 days' as stopped
    from runs group by donor_id, msg, run, base
), changes as (
    select *, lag(base) over w as prior, lag(last_at) over w as prior_end, lead(first_at) over w as next_start
    from series where recurring window w as (partition by donor_id, msg order by run)
)
select first_at as charged_at, 'monthly'::donation_frequency as frequency,
    base - case when first_at < prior_end + interval '3 months' then prior else 0 end as amount,
    donor_id, true as has_active_donation from changes
union all select last_at + interval '1 month', 'monthly', -base, donor_id, false from changes
    where stopped and (next_start is null or next_start >= last_at + interval '3 months')
union all select first_at, 'once', base, donor_id, false from series where not recurring
union all select paid, 'once', amount - base, donor_id, true from normalized where amount > base;

create view time_distribution_monthly as
with
    buckets as (
        select
            *
        from
            (
                values
                    ('once'::donation_frequency, 0, 1000, 'small'),
                    ('once'::donation_frequency, 1000, 6000, 'medium'),
                    ('once'::donation_frequency, 6000, 24000, 'large'),
                    ('once'::donation_frequency, 24000, 999999999999, 'major'),
                    ('monthly'::donation_frequency, 0, 200, 'small'),
                    ('monthly'::donation_frequency, 200, 500, 'medium'),
                    ('monthly'::donation_frequency, 500, 2000, 'large'),
                    ('monthly'::donation_frequency, 2000, 999999999999, 'major')
            ) as bucket_table (frequency, start, stop, bucket)
    ),
    monthly_donations_charged_exactly_once as (
        select
            donation_id
        from
            (
                select
                    donation_id,
                    bool_or(cancelled) as cancelled,
                    count(charge_id) as number_of_donations,
                    max(charged_at) as last_donated_at
                from
                    charged_donations_internal
                where
                    frequency = 'monthly'
                group by
                    donation_id
            )
        where
            number_of_donations = 1
            and (
                cancelled
                or last_donated_at < now() - interval '40 days'
            )
    ),
    successful_charges as (
        select
            a.*,
            bucket
        from
            (
                select
                    date_trunc('month', charged_at) as period,
                    date_trunc('month', charged_at) as month,
                    charged_at,
                    email,
                    donation_id,
                    cancelled,
                    amount,
                    method,
                    case
                        when exists (
                            select
                                1
                            from
                                monthly_donations_charged_exactly_once m
                            where
                                cd.donation_id = m.donation_id
                        ) then 'once'
                        else frequency
                    end as frequency
                from
                    charged_donations_internal cd
            ) a
            join buckets b on a.frequency = b.frequency
            and a.amount > b.start
            and a.amount <= b.stop
    ),
    first_time_by_email as (
        select
            email,
            date_trunc('month', min(charged_at)) as period
        from
            charged_donations_internal
        group by
            email
    ),
    first_time_donations as (
        select period, count(1) as payments from first_time_by_email group by period
    ),
    changed_donations as (
    with successful_charges as (
        select s.* from successful_charges s where not exists (
            select from donation d where d.id = s.donation_id and d.method = 'Bank transfer'
                and d.frequency = 'monthly' and d.gateway_metadata ? 'bank_msg'
        )
    ),
    stopped_monthly_donations as (
        select
            email,
            date_trunc('month', last_donated_at + interval '1 month') as stop_period,
            - sum(amount) as amount,
            frequency
        from
            (
                select distinct
                    on (donation_id) email,
                    charged_at as last_donated_at,
                    amount,
                    frequency,
                    cancelled
                from
                    successful_charges s
                where
                    frequency = 'monthly'
                order by
                    donation_id,
                    charged_at desc
            ) a
        where
            last_donated_at + interval '40 days' < now()
            or cancelled
        group by
            email,
            date_trunc('month', last_donated_at + interval '1 month'),
            frequency
    ),
    started_donations as (
        select
            email,
            period as start_period,
            sum(amount) as amount,
            frequency
        from
            (
                select distinct
                    on (donation_id) email,
                    period,
                    amount,
                    frequency
                from
                    successful_charges
                order by
                    donation_id,
                    charged_at
            )
        group by
            email,
            period,
            frequency
    ),
    changed_donations as (
        select
            a.*,
            bucket
        from
            (
                select
                    coalesce(start_period, stop_period) as period,
                    coalesce(a.frequency, b.frequency) as frequency,
                    sum(coalesce(a.amount, 0)) + sum(coalesce(b.amount, 0)) as amount
                from
                    started_donations a
                    full outer join stopped_monthly_donations b on a.email = b.email
                    and a.frequency = b.frequency
                    and (
                        date_trunc('month', a.start_period) = date_trunc('month', b.stop_period)
                        or date_trunc('month', a.start_period) = date_trunc('month', b.stop_period - interval '1 month')
                    )
                group by
                    coalesce(a.email, b.email),
                    coalesce(a.frequency, b.frequency),
                    coalesce(start_period, stop_period)
            ) a
            join buckets b on a.frequency = b.frequency
            and abs(a.amount) > b.start
            and abs(a.amount) <= b.stop
    )
    select * from changed_donations
    union all select date_trunc('month', e.charged_at), e.frequency, e.amount, b.bucket
        from bank_value_events e join buckets b on e.frequency = b.frequency and abs(e.amount) > b.start and abs(e.amount) <= b.stop
    ),
    value_added_lost as (
        select
            period,
            frequency,
            bucket,
            /* sql-formatter-disable */
            sum(amount * (case when amount > 0 then 1 else 0 end) * (case when frequency = 'monthly' then 18 else 1 end)) as value_added,
            sum(amount * (case when amount < 0 then 1 else 0 end) * 18) as value_lost,
            sum((case when amount < 0 then 1 else 0 end)) as monthly_donors_lost
            /* sql-formatter-enable */
        from
            changed_donations
        group by
            period,
            frequency,
            bucket
    ),
    payments as (
        select
            period,
            sum(amount) as amount,
            count(distinct donation_id) as payments,
            sum(amount) filter (where method = 'Credit card') as amount_card,
            sum(amount) filter (where method = 'MobilePay') as amount_mobilepay,
            sum(amount) filter (where method = 'Bank transfer') as amount_bank,
            count(distinct donation_id) filter (where method = 'Credit card') as payments_card,
            count(distinct donation_id) filter (where method = 'MobilePay') as payments_mobilepay,
            count(distinct donation_id) filter (where method = 'Bank transfer') as payments_bank,
            frequency,
            bucket
        from
            successful_charges
        group by
            period,
            frequency,
            bucket
    ),
    payments_new_donors as (
        select
            s.period,
            sum(s.amount) as amount,
            count(distinct donation_id) as payments,
            sum(s.amount) filter (where s.method = 'Bank transfer') as amount_bank,
            sum(s.amount) filter (where s.method = 'Credit card') as amount_card,
            sum(s.amount) filter (where s.method = 'MobilePay') as amount_mobilepay,
            count(distinct s.donation_id) filter (where s.method = 'Bank transfer') as payments_bank,
            count(distinct s.donation_id) filter (where s.method = 'Credit card') as payments_card,
            count(distinct s.donation_id) filter (where s.method = 'MobilePay') as payments_mobilepay,
            frequency,
            bucket
        from
            successful_charges s
            join first_time_by_email f on s.email = f.email
            and s.period = f.period
        group by
            s.period,
            frequency,
            bucket
    )
select
    to_char(coalesce(a.period, b.period), 'yyyy') || '-' || to_char(coalesce(a.period, b.period), 'MM') || '-' || to_char(coalesce(a.period, b.period), 'dd') as date,
    /* sql-formatter-disable */
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'small'  then a.amount else 0 end), 0) as amount_once_small,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'medium' then a.amount else 0 end), 0) as amount_once_medium,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'large'  then a.amount else 0 end), 0) as amount_once_large,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'major'  then a.amount else 0 end), 0) as amount_once_major,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'small'  then a.amount else 0 end), 0) as amount_monthly_small,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'medium' then a.amount else 0 end), 0) as amount_monthly_medium,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'large'  then a.amount else 0 end), 0) as amount_monthly_large,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'major'  then a.amount else 0 end), 0) as amount_monthly_major,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'small'  then a.payments else 0 end), 0) as payments_once_small,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'medium' then a.payments else 0 end), 0) as payments_once_medium,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'large'  then a.payments else 0 end), 0) as payments_once_large,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'major'  then a.payments else 0 end), 0) as payments_once_major,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'small'  then a.payments else 0 end), 0) as payments_monthly_small,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'medium' then a.payments else 0 end), 0) as payments_monthly_medium,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'large'  then a.payments else 0 end), 0) as payments_monthly_large,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'major'  then a.payments else 0 end), 0) as payments_monthly_major,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'small'  then d.payments else 0 end), 0) as payments_new_once_small,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'medium' then d.payments else 0 end), 0) as payments_new_once_medium,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'large'  then d.payments else 0 end), 0) as payments_new_once_large,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'major'  then d.payments else 0 end), 0) as payments_new_once_major,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'small'  then d.payments else 0 end), 0) as payments_new_monthly_small,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'medium' then d.payments else 0 end), 0) as payments_new_monthly_medium,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'large'  then d.payments else 0 end), 0) as payments_new_monthly_large,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'major'  then d.payments else 0 end), 0) as payments_new_monthly_major,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'small'), 0) as amount_new_once_small,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'medium'), 0) as amount_new_once_medium,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'large'), 0) as amount_new_once_large,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'major'), 0) as amount_new_once_major,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'small'), 0) as amount_new_monthly_small,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'medium'), 0) as amount_new_monthly_medium,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'large'), 0) as amount_new_monthly_large,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'major'), 0) as amount_new_monthly_major,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'small'), 0) as amount_new_bank_small,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'medium'), 0) as amount_new_bank_medium,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'large'), 0) as amount_new_bank_large,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'major'), 0) as amount_new_bank_major,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'small'), 0) as amount_new_card_small,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'medium'), 0) as amount_new_card_medium,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'large'), 0) as amount_new_card_large,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'major'), 0) as amount_new_card_major,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'small'), 0) as amount_new_mobilepay_small,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'medium'), 0) as amount_new_mobilepay_medium,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'large'), 0) as amount_new_mobilepay_large,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'major'), 0) as amount_new_mobilepay_major,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'small'), 0) as payments_new_bank_small,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'medium'), 0) as payments_new_bank_medium,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'large'), 0) as payments_new_bank_large,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'major'), 0) as payments_new_bank_major,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'small'), 0) as payments_new_card_small,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'medium'), 0) as payments_new_card_medium,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'large'), 0) as payments_new_card_large,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'major'), 0) as payments_new_card_major,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'small'), 0) as payments_new_mobilepay_small,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'medium'), 0) as payments_new_mobilepay_medium,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'large'), 0) as payments_new_mobilepay_large,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'major'), 0) as payments_new_mobilepay_major,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'small'  then b.value_added else 0 end), 0) as value_added_once_small,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'medium' then b.value_added else 0 end), 0) as value_added_once_medium,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'large'  then b.value_added else 0 end), 0) as value_added_once_large,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'major'  then b.value_added else 0 end), 0) as value_added_once_major,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'small'  then b.value_added else 0 end), 0) as value_added_monthly_small,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'medium' then b.value_added else 0 end), 0) as value_added_monthly_medium,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'large'  then b.value_added else 0 end), 0) as value_added_monthly_large,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'major'  then b.value_added else 0 end), 0) as value_added_monthly_major,
    coalesce(sum(case when b.bucket = 'small'  then b.value_lost else 0 end), 0) as value_lost_small,
    coalesce(sum(case when b.bucket = 'medium' then b.value_lost else 0 end), 0) as value_lost_medium,
    coalesce(sum(case when b.bucket = 'large'  then b.value_lost else 0 end), 0) as value_lost_large,
    coalesce(sum(case when b.bucket = 'major'  then b.value_lost else 0 end), 0) as value_lost_major,
    coalesce(sum(b.value_added), 0) + coalesce(sum(b.value_lost), 0) as value_total,
    coalesce(sum(case when a.frequency = 'monthly' then a.payments else 0 end), 0) as monthly_donors,
    coalesce(sum(a.payments), 0) as payments_total,
    coalesce(sum(a.amount), 0) as dkk_total,
    coalesce(sum(b.value_added), 0) as value_added,
    coalesce(sum(case when b.frequency = 'once' then b.value_added else 0 end), 0) as value_added_once,
    coalesce(sum(case when b.frequency = 'monthly' then b.value_added else 0 end), 0) as value_added_monthly,
    coalesce(sum(b.value_lost), 0) as value_lost,
    coalesce(sum(b.monthly_donors_lost), 0) as monthly_donors_lost,
    coalesce(sum(d.amount), 0)::numeric as amount_new,
    coalesce(max(c.payments), 0)::numeric as payments_new,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'small'), 0) as amount_card_small,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'medium'), 0) as amount_card_medium,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'large'), 0) as amount_card_large,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'major'), 0) as amount_card_major,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'small'), 0) as payments_card_small,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'medium'), 0) as payments_card_medium,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'large'), 0) as payments_card_large,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'major'), 0) as payments_card_major,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'small'), 0) as amount_mobilepay_small,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'medium'), 0) as amount_mobilepay_medium,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'large'), 0) as amount_mobilepay_large,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'major'), 0) as amount_mobilepay_major,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'small'), 0) as payments_mobilepay_small,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'medium'), 0) as payments_mobilepay_medium,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'large'), 0) as payments_mobilepay_large,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'major'), 0) as payments_mobilepay_major,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'small'), 0) as amount_bank_small,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'medium'), 0) as amount_bank_medium,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'large'), 0) as amount_bank_large,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'major'), 0) as amount_bank_major,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'small'), 0) as payments_bank_small,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'medium'), 0) as payments_bank_medium,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'large'), 0) as payments_bank_large,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'major'), 0) as payments_bank_major
    /* sql-formatter-enable */
from
    payments a
    full outer join value_added_lost b on a.period = b.period
    and a.frequency = b.frequency
    and a.bucket = b.bucket
    full outer join first_time_donations c on a.period = c.period
    full outer join payments_new_donors d on a.period = d.period
    and a.frequency = d.frequency
    and a.bucket = d.bucket
group by
    coalesce(a.period, b.period)
order by
    coalesce(a.period, b.period) desc;

grant
select
    on time_distribution_monthly to everyone;

--------------------------------------
create view time_distribution_daily as
with
    buckets as (
        select
            *
        from
            (
                values
                    ('once'::donation_frequency, 0, 1000, 'small'),
                    ('once'::donation_frequency, 1000, 6000, 'medium'),
                    ('once'::donation_frequency, 6000, 24000, 'large'),
                    ('once'::donation_frequency, 24000, 999999999999, 'major'),
                    ('monthly'::donation_frequency, 0, 200, 'small'),
                    ('monthly'::donation_frequency, 200, 500, 'medium'),
                    ('monthly'::donation_frequency, 500, 2000, 'large'),
                    ('monthly'::donation_frequency, 2000, 999999999999, 'major')
            ) as bucket_table (frequency, start, stop, bucket)
    ),
    monthly_donations_charged_exactly_once as (
        select
            donation_id
        from
            (
                select
                    donation_id,
                    bool_or(cancelled) as cancelled,
                    count(charge_id) as number_of_donations,
                    max(charged_at) as last_donated_at
                from
                    charged_donations_internal
                where
                    frequency = 'monthly'
                group by
                    donation_id
            )
        where
            number_of_donations = 1
            and (
                cancelled
                or last_donated_at < now() - interval '40 days'
            )
    ),
    successful_charges as (
        select
            a.*,
            bucket
        from
            (
                select
                    date_trunc('day', charged_at) as period,
                    date_trunc('day', charged_at) as month,
                    charged_at,
                    email,
                    donation_id,
                    cancelled,
                    amount,
                    method,
                    case
                        when exists (
                            select
                                1
                            from
                                monthly_donations_charged_exactly_once m
                            where
                                cd.donation_id = m.donation_id
                        ) then 'once'
                        else frequency
                    end as frequency
                from
                    charged_donations_internal cd
            ) a
            join buckets b on a.frequency = b.frequency
            and a.amount > b.start
            and a.amount <= b.stop
    ),
    first_time_by_email as (
        select
            email,
            date_trunc('day', min(charged_at)) as period
        from
            charged_donations_internal
        group by
            email
    ),
    first_time_donations as (
        select
            period,
            count(1) as payments
        from
            first_time_by_email
        group by
            period
    ),
    changed_donations as (
    with successful_charges as (
        select s.* from successful_charges s where not exists (
            select from donation d where d.id = s.donation_id and d.method = 'Bank transfer'
                and d.frequency = 'monthly' and d.gateway_metadata ? 'bank_msg'
        )
    ),
    stopped_monthly_donations as (
        select
            email,
            date_trunc('day', last_donated_at + interval '1 month') as stop_period,
            - sum(amount) as amount,
            frequency
        from
            (
                select distinct
                    on (donation_id) email,
                    charged_at as last_donated_at,
                    amount,
                    frequency,
                    cancelled
                from
                    successful_charges s
                where
                    frequency = 'monthly'
                order by
                    donation_id,
                    charged_at desc
            ) a
        where
            last_donated_at + interval '40 days' < now()
            or cancelled
        group by
            email,
            date_trunc('day', last_donated_at + interval '1 month'),
            frequency
    ),
    started_donations as (
        select
            email,
            period as start_period,
            sum(amount) as amount,
            frequency
        from
            (
                select distinct
                    on (donation_id) email,
                    period,
                    amount,
                    frequency
                from
                    successful_charges
                order by
                    donation_id,
                    charged_at
            )
        group by
            email,
            period,
            frequency
    ),
    changed_donations as (
        select
            a.*,
            bucket
        from
            (
                select
                    coalesce(start_period, stop_period) as period,
                    coalesce(a.frequency, b.frequency) as frequency,
                    sum(coalesce(a.amount, 0)) + sum(coalesce(b.amount, 0)) as amount
                from
                    started_donations a
                    full outer join stopped_monthly_donations b on a.email = b.email
                    and a.frequency = b.frequency
                    and date_trunc('day', a.start_period) = date_trunc('day', b.stop_period)
                group by
                    coalesce(a.email, b.email),
                    coalesce(a.frequency, b.frequency),
                    coalesce(start_period, stop_period)
            ) a
            join buckets b on a.frequency = b.frequency
            and abs(a.amount) > b.start
            and abs(a.amount) <= b.stop
    )
    select * from changed_donations
    union all select date_trunc('day', e.charged_at), e.frequency, e.amount, b.bucket
        from bank_value_events e join buckets b on e.frequency = b.frequency and abs(e.amount) > b.start and abs(e.amount) <= b.stop
    ),
    value_added_lost as (
        select
            period,
            frequency,
            bucket,
            /* sql-formatter-disable */
            sum(amount * (case when amount > 0 then 1 else 0 end) * (case when frequency = 'monthly' then 18 else 1 end)) as value_added,
            sum(amount * (case when amount < 0 then 1 else 0 end) * 18) as value_lost
            /* sql-formatter-enable */
        from
            changed_donations
        group by
            period,
            frequency,
            bucket
    ),
    payments as (
        select
            period,
            sum(amount) as amount,
            count(distinct donation_id) as payments,
            sum(amount) filter (where method = 'Credit card') as amount_card,
            sum(amount) filter (where method = 'MobilePay') as amount_mobilepay,
            sum(amount) filter (where method = 'Bank transfer') as amount_bank,
            count(distinct donation_id) filter (where method = 'Credit card') as payments_card,
            count(distinct donation_id) filter (where method = 'MobilePay') as payments_mobilepay,
            count(distinct donation_id) filter (where method = 'Bank transfer') as payments_bank,
            frequency,
            bucket
        from
            successful_charges
        group by
            period,
            frequency,
            bucket
    ),
    payments_new_donors as (
        select
            s.period,
            sum(s.amount) as amount,
            count(distinct donation_id) as payments,
            sum(s.amount) filter (where s.method = 'Bank transfer') as amount_bank,
            sum(s.amount) filter (where s.method = 'Credit card') as amount_card,
            sum(s.amount) filter (where s.method = 'MobilePay') as amount_mobilepay,
            count(distinct s.donation_id) filter (where s.method = 'Bank transfer') as payments_bank,
            count(distinct s.donation_id) filter (where s.method = 'Credit card') as payments_card,
            count(distinct s.donation_id) filter (where s.method = 'MobilePay') as payments_mobilepay,
            frequency,
            bucket
        from
            successful_charges s
            join first_time_by_email f on s.email = f.email
            and s.period = f.period
        group by
            s.period,
            frequency,
            bucket
    )
select
    to_char(coalesce(a.period, b.period), 'yyyy') || '-' || to_char(coalesce(a.period, b.period), 'MM') || '-' || to_char(coalesce(a.period, b.period), 'dd') as date,
    /* sql-formatter-disable */
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'small'  then a.amount else 0 end), 0) as amount_once_small,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'medium' then a.amount else 0 end), 0) as amount_once_medium,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'large'  then a.amount else 0 end), 0) as amount_once_large,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'major'  then a.amount else 0 end), 0) as amount_once_major,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'small'  then a.amount else 0 end), 0) as amount_monthly_small,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'medium' then a.amount else 0 end), 0) as amount_monthly_medium,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'large'  then a.amount else 0 end), 0) as amount_monthly_large,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'major'  then a.amount else 0 end), 0) as amount_monthly_major,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'small'  then a.payments else 0 end), 0) as payments_once_small,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'medium' then a.payments else 0 end), 0) as payments_once_medium,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'large'  then a.payments else 0 end), 0) as payments_once_large,
    coalesce(sum(case when a.frequency = 'once'    and a.bucket = 'major'  then a.payments else 0 end), 0) as payments_once_major,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'small'  then a.payments else 0 end), 0) as payments_monthly_small,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'medium' then a.payments else 0 end), 0) as payments_monthly_medium,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'large'  then a.payments else 0 end), 0) as payments_monthly_large,
    coalesce(sum(case when a.frequency = 'monthly' and a.bucket = 'major'  then a.payments else 0 end), 0) as payments_monthly_major,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'small'  then d.payments else 0 end), 0) as payments_new_once_small,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'medium' then d.payments else 0 end), 0) as payments_new_once_medium,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'large'  then d.payments else 0 end), 0) as payments_new_once_large,
    coalesce(sum(case when d.frequency = 'once'    and d.bucket = 'major'  then d.payments else 0 end), 0) as payments_new_once_major,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'small'  then d.payments else 0 end), 0) as payments_new_monthly_small,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'medium' then d.payments else 0 end), 0) as payments_new_monthly_medium,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'large'  then d.payments else 0 end), 0) as payments_new_monthly_large,
    coalesce(sum(case when d.frequency = 'monthly' and d.bucket = 'major'  then d.payments else 0 end), 0) as payments_new_monthly_major,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'small'), 0) as amount_new_once_small,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'medium'), 0) as amount_new_once_medium,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'large'), 0) as amount_new_once_large,
    coalesce(sum(d.amount) filter (where d.frequency = 'once' and d.bucket = 'major'), 0) as amount_new_once_major,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'small'), 0) as amount_new_monthly_small,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'medium'), 0) as amount_new_monthly_medium,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'large'), 0) as amount_new_monthly_large,
    coalesce(sum(d.amount) filter (where d.frequency = 'monthly' and d.bucket = 'major'), 0) as amount_new_monthly_major,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'small'), 0) as amount_new_bank_small,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'medium'), 0) as amount_new_bank_medium,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'large'), 0) as amount_new_bank_large,
    coalesce(sum(d.amount_bank) filter (where d.bucket = 'major'), 0) as amount_new_bank_major,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'small'), 0) as amount_new_card_small,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'medium'), 0) as amount_new_card_medium,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'large'), 0) as amount_new_card_large,
    coalesce(sum(d.amount_card) filter (where d.bucket = 'major'), 0) as amount_new_card_major,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'small'), 0) as amount_new_mobilepay_small,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'medium'), 0) as amount_new_mobilepay_medium,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'large'), 0) as amount_new_mobilepay_large,
    coalesce(sum(d.amount_mobilepay) filter (where d.bucket = 'major'), 0) as amount_new_mobilepay_major,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'small'), 0) as payments_new_bank_small,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'medium'), 0) as payments_new_bank_medium,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'large'), 0) as payments_new_bank_large,
    coalesce(sum(d.payments_bank) filter (where d.bucket = 'major'), 0) as payments_new_bank_major,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'small'), 0) as payments_new_card_small,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'medium'), 0) as payments_new_card_medium,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'large'), 0) as payments_new_card_large,
    coalesce(sum(d.payments_card) filter (where d.bucket = 'major'), 0) as payments_new_card_major,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'small'), 0) as payments_new_mobilepay_small,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'medium'), 0) as payments_new_mobilepay_medium,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'large'), 0) as payments_new_mobilepay_large,
    coalesce(sum(d.payments_mobilepay) filter (where d.bucket = 'major'), 0) as payments_new_mobilepay_major,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'small'  then b.value_added else 0 end), 0) as value_added_once_small,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'medium' then b.value_added else 0 end), 0) as value_added_once_medium,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'large'  then b.value_added else 0 end), 0) as value_added_once_large,
    coalesce(sum(case when b.frequency = 'once'    and b.bucket = 'major'  then b.value_added else 0 end), 0) as value_added_once_major,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'small'  then b.value_added else 0 end), 0) as value_added_monthly_small,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'medium' then b.value_added else 0 end), 0) as value_added_monthly_medium,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'large'  then b.value_added else 0 end), 0) as value_added_monthly_large,
    coalesce(sum(case when b.frequency = 'monthly' and b.bucket = 'major'  then b.value_added else 0 end), 0) as value_added_monthly_major,
    coalesce(sum(case when b.bucket = 'small'  then b.value_lost else 0 end), 0) as value_lost_small,
    coalesce(sum(case when b.bucket = 'medium' then b.value_lost else 0 end), 0) as value_lost_medium,
    coalesce(sum(case when b.bucket = 'large'  then b.value_lost else 0 end), 0) as value_lost_large,
    coalesce(sum(case when b.bucket = 'major'  then b.value_lost else 0 end), 0) as value_lost_major,
    coalesce(sum(b.value_added), 0) + coalesce(sum(b.value_lost), 0) as value_total,
    coalesce(sum(case when a.frequency = 'monthly' then a.payments else 0 end), 0) as monthly_donors,
    coalesce(sum(a.payments), 0) as payments_total,
    coalesce(sum(a.amount), 0) as dkk_total,
    coalesce(sum(b.value_added), 0) as value_added,
    coalesce(sum(case when b.frequency = 'once' then b.value_added else 0 end), 0) as value_added_once,
    coalesce(sum(case when b.frequency = 'monthly' then b.value_added else 0 end), 0) as value_added_monthly,
    coalesce(sum(b.value_lost), 0) as value_lost,
    coalesce(sum(d.amount), 0)::numeric as amount_new,
    coalesce(max(c.payments), 0)::numeric as payments_new,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'small'), 0) as amount_card_small,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'medium'), 0) as amount_card_medium,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'large'), 0) as amount_card_large,
    coalesce(sum(a.amount_card) filter (where a.bucket = 'major'), 0) as amount_card_major,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'small'), 0) as payments_card_small,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'medium'), 0) as payments_card_medium,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'large'), 0) as payments_card_large,
    coalesce(sum(a.payments_card) filter (where a.bucket = 'major'), 0) as payments_card_major,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'small'), 0) as amount_mobilepay_small,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'medium'), 0) as amount_mobilepay_medium,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'large'), 0) as amount_mobilepay_large,
    coalesce(sum(a.amount_mobilepay) filter (where a.bucket = 'major'), 0) as amount_mobilepay_major,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'small'), 0) as payments_mobilepay_small,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'medium'), 0) as payments_mobilepay_medium,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'large'), 0) as payments_mobilepay_large,
    coalesce(sum(a.payments_mobilepay) filter (where a.bucket = 'major'), 0) as payments_mobilepay_major,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'small'), 0) as amount_bank_small,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'medium'), 0) as amount_bank_medium,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'large'), 0) as amount_bank_large,
    coalesce(sum(a.amount_bank) filter (where a.bucket = 'major'), 0) as amount_bank_major,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'small'), 0) as payments_bank_small,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'medium'), 0) as payments_bank_medium,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'large'), 0) as payments_bank_large,
    coalesce(sum(a.payments_bank) filter (where a.bucket = 'major'), 0) as payments_bank_major
    /* sql-formatter-enable */
from
    payments a
    full outer join value_added_lost b on a.period = b.period
    and a.frequency = b.frequency
    and a.bucket = b.bucket
    full outer join first_time_donations c on a.period = c.period
    full outer join payments_new_donors d on a.period = d.period
    and a.frequency = d.frequency
    and a.bucket = d.bucket
group by
    coalesce(a.period, b.period)
order by
    coalesce(a.period, b.period) desc;

grant
select
    on time_distribution_daily to everyone;

--------------------------------------
create view transfer_pending as
select
    c.created_at as charged_at,
    a.amount,
    a.earmark
from
    charge_earmark_allocations a
    join charge c on c.id = a.charge_id
    join donation d on d.id = a.donation_id
where
    a.transfer_id is null
    and (c.received_at is not null or not coalesce(d.gateway_metadata ? 'quickpay_legacy', false))
order by
    charged_at;

grant
select
    on transfer_pending to everyone;

--------------------------------------
create view kpi as
with
    dkk_total as (
        select
            round(sum(amount))::numeric as dkk_total
        from
            charged_donations_internal
    ),
    dkk_total_ops as (
        select
            max(available) as dkk_total_ops
        from bank_budget
    ),
    dkk_pending_transfer as (
        select
            coalesce((select sum(dkk_total) from pending_by_receipt where received), 0) as dkk_pending_transfer,
            floor(extract(epoch from (now() - min(charged_at)))) as oldest_pending_donation_age
        from
            transfer_pending
    ),
    dkk_pending_transfer_ops as (
        select
            coalesce(round(sum(amount) filter (where earmark = 'drift'))::numeric, 0) as dkk_pending_transfer_ops,
            coalesce(round(sum(amount) filter (where earmark = 'medlemskab'))::numeric, 0) as dkk_pending_transfer_membership
        from
            transfer_pending
    ),
    dkk_last_30_days as (
        select
            round(sum(amount))::numeric as dkk_last_30_days
        from
            charged_donations_internal
        where
            charged_at >= date_trunc('day', now()) - interval '30 days'
    ),
    dkk_recurring_next_year as (
        select
            12 * sum(amount)::numeric as dkk_recurring_next_year
        from
            (
                select distinct
                    on (donation_id) amount
                from
                    charged_or_created_donations
                where
                    frequency = 'monthly'
                    and not cancelled
                    and charged_at >= date_trunc('month', now()) - interval '1 month'
            ) c1
    ),
    members_confirmed as (
        select
            count(distinct tin)::numeric as members_confirmed
        from
            charged_memberships_internal
        where
            charged_at >= date_trunc('year', now())
    ),
    members_pending_renewal as (
        select
            count(*)::numeric as members_pending_renewal
        from
            (
                select distinct
                    on (tin) tin,
                    charged_at
                from
                    charged_memberships_internal
                where
                    not cancelled
                order by
                    tin,
                    charged_at desc
            ) a
        where
            charged_at < date_trunc('year', now())
    ),
    monthly_donors as (
        select
            count(distinct donation_id)::numeric as monthly_donors
        from
            charged_or_created_donations
        where
            frequency = 'monthly'
            and not cancelled
            and charged_at >= date_trunc('month', now()) - interval '1 month'
    ),
    number_of_donors as (
        select
            sum(donors) as number_of_donors
        from
            (
                select
                    email,
                    case
                        when count(distinct tin) = 0 then 1
                        else count(distinct tin)
                    end as donors
                from
                    charged_donations_internal
                group by
                    email
            )
    ),
    number_of_gavebrev as (
        select
            count(1)::numeric as number_of_gavebrev
        from
            gavebrev
        where
            status = 'signed'
            and started_at <= now()
            and stopped_at > now()
    ),
    is_max_tax_deduction_known as (
        select
            (
                max(year) = extract(
                    year
                    from
                        now()
                )
            )::int as is_max_tax_deduction_known
        from
            max_tax_deduction
    ),
    oldest_stopped_donation_age as (
        select
            floor(
                extract(
                    epoch
                    from
                        (now() - min(max_charged_at))
                )
            ) as oldest_stopped_donation_age
        from
            (
                select
                    max(charged_at) as max_charged_at
                from
                    donations_overview_internal
                where
                    status = 'charged'
                group by
                    email
            )
    ),
    gavebrev_kpi_checkins as (
        select donor_id, year, income_preliminary, income_verified, percentage_tier_threshold
        from gavebrev_checkin
        union all
        select donor_id, year, null, null, null
        from gavebrev_checkins_to_create
    ),
    missing_gavebrev_income_proof as (
        select
            count(distinct c.donor_id)::numeric as missing_gavebrev_income_proof
        from
            gavebrev_kpi_checkins c
        where
            c.income_verified is null
            and current_date > make_date(c.year::int + 1, 3, 15)
            and exists (
                select
                    1
                from
                    gavebrev g
                where
                    g.donor_id = c.donor_id
                    and g.status = 'signed'
                    and g.started_at < make_date(c.year::int + 1, 1, 1)
                    and g.stopped_at > make_date(c.year::int, 1, 1)
            )
    ),
    missing_gavebrev_preliminary_income as (
        select
            count(distinct c.donor_id)::numeric as missing_gavebrev_preliminary_income
        from
            gavebrev_kpi_checkins c
        where
            c.income_preliminary is null
            and c.income_verified is null
            and c.year = extract(
                year
                from
                    current_date
            )::int - case
                when current_date >= make_date(
                    extract(
                        year
                        from
                            current_date
                    )::int,
                    12,
                    1
                ) then 0
                else 1
            end
            and exists (
                select
                    1
                from
                    gavebrev g
                where
                    g.donor_id = c.donor_id
                    and g.status = 'signed'
                    and g.started_at < make_date(c.year::int + 1, 1, 1)
                    and g.stopped_at > make_date(c.year::int, 1, 1)
            )
    ),
    missing_gavebrev_percentage_tier_threshold as (
        select
            count(distinct c.donor_id)::numeric as missing_gavebrev_percentage_tier_threshold
        from
            gavebrev_kpi_checkins c
        where
            c.percentage_tier_threshold is null
            and c.year = extract(
                year
                from
                    current_date
            )::int - case
                when current_date >= make_date(
                    extract(
                        year
                        from
                            current_date
                    )::int,
                    12,
                    1
                ) then 0
                else 1
            end
            and exists (
                select
                    1
                from
                    gavebrev g
                where
                    g.donor_id = c.donor_id
                    and g.status = 'signed'
                    and g.percentage_above_threshold is not null
                    and g.started_at < make_date(c.year::int + 1, 1, 1)
                    and g.stopped_at > make_date(c.year::int, 1, 1)
            )
    ),
    pending_skat_update as (
        select
            count(1)::numeric as pending_skat_update
        from
            annual_tax_report_pending_update
        where
            year < extract(year from current_date)
    )
select
    *
from
    dkk_total,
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

grant
select
    on kpi to everyone;

--------------------------------------
-- Clearhaus stops subscriptions 397 days after inactivity, so assuming we will charge on April 5th every year,
-- we can slightly move payment date on memberships who have ~397 days until next April 5th (leaving a couple of days for retries).
-- MobilePay we can simply move everyone who already paid this year, as we assume there is no such limitation.
create view schedule_memberships_charges as
select
    *,
    case
        when method = 'MobilePay'
        and extract(
            year
            from
                charged_at
        ) = extract(
            year
            from
                current_date
        ) then next_year_to_charge_at
        when method = 'Credit card'
        and next_year_to_charge_at < charged_at + interval '395 days' then next_year_to_charge_at
        else next_year_to_charge_at - interval '1 year'
    end as next_charged_at
from
    (
        select distinct
            on (donation_id) *,
            (
                make_date(
                    extract(
                        year
                        from
                            current_date
                    )::int + 1,
                    4,
                    5
                ) + charged_at::time
            )::timestamptz as next_year_to_charge_at
        from
            donations_overview d
        where
            not cancelled
            and exists (
                select
                    1
                from
                    earmark e
                where
                    e.donation_id = d.donation_id
                    and e.recipient = 'medlemskab'
            )
        order by
            donation_id,
            charged_at desc,
            charge_id
    ) as m
where
    status = 'charged'
order by
    charged_at;

grant
select
    on schedule_memberships_charges to reader_sensitive;

select
    cron.schedule (
        'schedule-membership-charges',
        '0 5 * * *',
        'insert into charge(donation_id, created_at, status) select donation_id, next_charged_at, ''created'' from schedule_memberships_charges'
    );

--------------------------------------
create view donor_acquisition as
with
    donation_ep as (
        select distinct
            on (d.email) d.email,
            dn.created_at,
            'Indsamling (' || f.title || ')' as acquisition
        from
            donation dn
            join donor d on d.id = dn.donor_id
            join fundraiser f on f.id = dn.fundraiser_id
        where
            dn.fundraiser_id is not null
        order by
            d.email,
            dn.created_at
    ),
    survey_ep as (
        select distinct
            on (s.email) s.email,
            s.created_at,
            s.how_discovered || coalesce(
                ' (' || nullif(
                    array_to_string(array_remove(array[s.who_recommended, s.search_terms, s.how_discovered_through_ea, s.social_media], null), ', '),
                    ''
                ) || ')',
                ''
            ) as acquisition
        from
            survey s
        order by
            s.email,
            s.created_at
    ),
    all_ep as (
        select
            email,
            created_at,
            acquisition
        from
            donation_ep
        union all
        select
            email,
            created_at,
            acquisition
        from
            survey_ep
    ),
    ranked as (
        select
            email,
            acquisition,
            created_at,
            row_number() over (
                partition by
                    email
                order by
                    created_at
            ) as rn
        from
            all_ep
    )
select
    email,
    acquisition,
    created_at
from
    ranked
where
    rn = 1
order by
    email;

grant
select
    on donor_acquisition to reader_contact;

--------------------------------------
create view donor_impact_report as
with
    data as (
        select
            email,
            min(t.recipient) as transferred_to,
            min(t.unit) as unit_label,
            min(t.created_at) as transferred_at,
            sum(amount) as amount,
            round(sum(amount) / max(t.exchange_rate) / (max(t.unit_cost_external) / max(t.unit_cost_conversion)), 1) as units,
            round(sum(amount) / max(t.exchange_rate) / max(t.life_cost_external), 2) as lives
        from
            charged_donations_by_transfer_internal cdt
            left join transfer t on cdt.transfer_id = t.id
        group by
            email,
            t.id
    )
select
    email,
    coalesce(transferred_to::text, '== Fremtiden ==') as transferred_to,
    coalesce(to_char(transferred_at, 'YYYY-MM-DD'), '== Fremtiden ==') as transferred_at,
    amount,
    units,
    lives,
    unit_label
from
    data
order by
    email,
    data.transferred_at;

grant
select
    on donor_impact_report to reader_contact;

--------------------------------------
create view crm_export as
with
    emails as (
        select distinct
            on (p.email) p.email,
            p.created_at as registered_at
        from
            donor p
            join donation d on d.donor_id = p.id
            left join charge c on c.donation_id = d.id
        where
            c.status = 'charged'
            or d.method = 'Bank transfer'
        order by
            p.email,
            p.created_at
    ),
    names as (
        select distinct
            on (p.email) p.email,
            p.name
        from
            donor p
            join donation d on d.donor_id = p.id
            left join charge c on c.donation_id = d.id
        where
            (
                c.status = 'charged'
                or d.method = 'Bank transfer'
            )
            and p.name is not null
        order by
            p.email,
            coalesce(c.created_at, d.created_at) desc
    ),
    referral_codes as (
        select distinct
            on (p.email) p.email,
            d.referral_code
        from
            donor p
            join donation d on d.donor_id = p.id
            left join charge c on c.donation_id = d.id
        where
            d.referral_code is not null
            and (
                c.status = 'charged'
                or d.method = 'Bank transfer'
            )
        order by
            p.email,
            coalesce(c.created_at, d.created_at) desc
    ),
    cvrs as (
        select distinct
            on (p.email) p.email,
            p.tin as cvr
        from
            donor p
        where
            p.tin ~ '^\d{8}$'
            and (
                p.country is null
                or p.country = 'Denmark'
            )
        order by
            p.email,
            p.created_at
    ),
    ages as (
        select distinct
            on (p.email) p.email,
            case
                when p.tin ~ '^\d{6}-\d{4}$'
                and substring(p.tin, 3, 2)::int between 1 and 12
                and substring(p.tin, 1, 2)::int between 1 and 31  then date_part(
                    'year',
                    age (
                        to_date(
                            (
                                case
                                    when substring(p.tin, 8, 4)::int between 0 and 3999  then case
                                        when substring(p.tin, 5, 2)::int between 0 and 36  then '20'
                                        else '19'
                                    end
                                    when substring(p.tin, 8, 4)::int between 4000 and 4999  then case
                                        when substring(p.tin, 5, 2)::int between 0 and 36  then '20'
                                        else '19'
                                    end
                                    when substring(p.tin, 8, 4)::int between 5000 and 9999  then case
                                        when substring(p.tin, 5, 2)::int between 0 and 57  then '20'
                                        else '19'
                                    end
                                end || substring(p.tin, 5, 2) || '-' || substring(p.tin, 3, 2) || '-' || substring(p.tin, 1, 2)
                            ),
                            'yyyy-mm-dd'
                        )
                    )
                )
            end as age
        from
            donor p
        where
            p.tin is not null
        order by
            p.email,
            p.created_at
    ),
    members as (
        select distinct
            on (donor_id) donor_id,
            email,
            name
        from
            charged_memberships_internal
        where
            charged_at >= now() - interval '1 year'
    ),
    member_emails as (
        select distinct
            on (email) email,
            name
        from
            members
    ),
    member_emails_including_past as (
        select distinct
            on (email) email,
            name
        from
            charged_memberships_internal
    ),
    donations as (
        select
            email,
            sum(amount) as total_donated,
            count(1) as donations_count
        from
            charged_donations_internal
        group by
            email
    ),
    tax_deductible_donations as (
        select
            email,
            sum(amount) as total_donated_this_year,
            greatest(
                0,
                (
                    select
                        value
                    from
                        max_tax_deduction
                    where
                        year = (
                            extract(
                                year
                                from
                                    now()
                            )
                        )
                ) - sum(amount)
            ) as deductible_potential_this_year
        from
            charged_donations_internal
        where
            charged_at >= date_trunc('year', now())
        group by
            email
    ),
    latest_donations as (
        select distinct
            on (email) email,
            amount as last_donated_amount,
            method as last_donated_method,
            frequency as last_donated_frequency,
            tax_deductible as last_donation_tax_deductible,
            cancelled as last_donation_cancelled,
            charged_at as last_donated_at
        from
            charged_donations_internal
        order by
            email,
            charged_at desc
    ),
    first_donations as (
        select
            email,
            min(charged_at) filter (
                where
                    e.recipient = 'medlemskab'
            ) as first_membership_at,
            min(charged_at) filter (
                where
                    e.recipient != 'medlemskab'
            ) as first_donation_at,
            min(charged_at) filter (
                where
                    frequency = 'monthly'
            ) as first_monthly_donation_at
        from
            donations_overview_internal d
            join earmark e on d.donation_id = e.donation_id
        where
            status = 'charged'
        group by
            email
    ),
    has_gavebrev as (
        select
            p.email
        from
            gavebrev g
            join donor p on g.donor_id = p.id
        where
            g.started_at <= date_trunc('year', now())
            and stopped_at > date_trunc('year', now())
        group by
            p.email
    ),
    impact as (
        select
            email,
            /* sql-formatter-disable */
            sum(case when transferred_to = 'Helen Keller International' then amount else 0 end) as vitamin_a_amount,
            sum(case when transferred_to = 'Helen Keller International' then units else 0 end) as vitamin_a_units,
            sum(case when transferred_to = 'New Incentives' then amount else 0 end) as vaccinations_amount,
            sum(case when transferred_to = 'New Incentives' then units else 0 end) as vaccinations_units,
            sum(case when transferred_to = 'Against Malaria Foundation' then amount else 0 end) as bednets_amount,
            sum(case when transferred_to = 'Against Malaria Foundation' then units else 0 end) as bednets_units,
            sum(case when transferred_to = 'Malaria Consortium' then amount else 0 end) as malaria_medicine_amount,
            sum(case when transferred_to = 'Malaria Consortium' then units else 0 end) as malaria_medicine_units,
            sum(case when transferred_to = 'Give Directly' then amount else 0 end) as direct_transfer_amount,
            sum(case when transferred_to = 'Give Directly' then units else 0 end) as direct_transfer_units,
            sum(case when transferred_to = 'SCI Foundation' then amount else 0 end) as deworming_amount,
            sum(case when transferred_to = 'SCI Foundation' then units else 0 end) as deworming_units,
            sum(lives) as lives
            /* sql-formatter-enable */
        from
            donor_impact_report
        group by
            email
    ),
    expired_memberships as (
        select distinct
            on (ir.email) ir.email,
            ir.donation_id as expired_membership_id,
            ir.expired_at as expired_membership_at
        from
            ignored_renewals ir
        where
            ir.is_membership
            and not exists (
                select
                    1
                from
                    members m
                where
                    m.donor_id = ir.donor_id
            )
        order by
            ir.email,
            ir.expired_at desc,
            ir.donation_id desc
    ),
    expired_donations as (
        select distinct
            on (email) email,
            donation_id as expired_donation_id,
            expired_at as expired_donation_at
        from
            ignored_renewals
        where
            not is_membership
        order by
            email,
            expired_at desc
    ),
    renewals as (
        select
            coalesce(m.email, d.email) as email,
            m.expired_membership_id,
            m.expired_membership_at,
            d.expired_donation_id,
            d.expired_donation_at
        from
            expired_memberships m
            full outer join expired_donations d using (email)
    ),
    data as (
        select
            e.email,
            e.registered_at,
            n.name,
            rc.referral_code,
            c.cvr,
            a.age,
            coalesce(d.total_donated, 0) as total_donated,
            coalesce(d.donations_count, 0) as donations_count,
            l.last_donated_amount,
            coalesce(
                l.last_donated_method,
                case
                    when exists (
                        select
                            1
                        from
                            donor p
                            join donation d on d.donor_id = p.id
                        where
                            p.email = e.email
                            and d.method = 'Bank transfer'
                    ) then 'Bank transfer'::payment_method
                end
            ) as last_donated_method,
            l.last_donated_frequency,
            l.last_donation_tax_deductible,
            l.last_donation_cancelled,
            l.last_donated_at,
            t.total_donated_this_year,
            t.deductible_potential_this_year,
            f.first_membership_at,
            f.first_donation_at,
            f.first_monthly_donation_at,
            m.email is not null as is_member,
            p.email is not null as is_past_member,
            g.email is not null as has_gavebrev,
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
        from
            emails e
            left join names n on n.email = e.email
            left join referral_codes rc on rc.email = e.email
            left join ages a on a.email = e.email
            left join donations d on d.email = e.email
            left join tax_deductible_donations t on t.email = e.email
            left join member_emails m on m.email = e.email
            left join member_emails_including_past p on p.email = e.email
            left join latest_donations l on l.email = e.email
            left join first_donations f on f.email = e.email
            left join has_gavebrev g on g.email = e.email
            left join impact i on i.email = e.email
            left join renewals r on r.email = e.email
            left join cvrs c on c.email = e.email
            left join donor_acquisition q on q.email = e.email
    )
select
    *
from
    data
where
    email like '%@%'
    and (
        total_donated > 0
        or is_member
        or is_past_member
        or has_gavebrev
        or exists (
            select
                1
            from
                donor p
                join donation d on d.donor_id = p.id
            where
                p.email = data.email
                and d.method = 'Bank transfer'
        )
    );

grant
select
    on crm_export to reader_contact;

grant
select
    on crm_export to cron;

--------------------------------------
create function general_assembly_invitations (in meeting_time timestamptz) returns table (email text, first_names text, can_vote text, voting_codes text) language plpgsql as $$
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

grant
execute on function general_assembly_invitations (timestamptz) to reader_contact;

--------------------------------------
create view gwwc_money_moved as
select
    to_char(charged_at, 'YYYY-MM') as month,
    t.recipient || case
        when min(t.created_at) < '2024-11-29' then ' (via GiveWell)'
        else ''
    end as recipient,
    'GHD' as cause,
    sum(amount) as amount
from
    charged_donations_by_transfer_internal cdt
    left join transfer t on cdt.transfer_id = t.id
group by
    to_char(charged_at, 'YYYY-MM'),
    t.recipient
order by
    month;

grant
select
    on gwwc_money_moved to everyone;

create view value_lost_analysis as
with
    buckets as (
        select
            *
        from
            (
                values
                    ('once'::donation_frequency, 0, 1000, 'small'),
                    ('once'::donation_frequency, 1000, 6000, 'medium'),
                    ('once'::donation_frequency, 6000, 24000, 'large'),
                    ('once'::donation_frequency, 24000, 999999999999, 'major'),
                    ('monthly'::donation_frequency, 0, 200, 'small'),
                    ('monthly'::donation_frequency, 200, 500, 'medium'),
                    ('monthly'::donation_frequency, 500, 2000, 'large'),
                    ('monthly'::donation_frequency, 2000, 999999999999, 'major')
            ) as bucket_table (frequency, start, stop, bucket)
    ),
    monthly_donations_charged_exactly_once as (
        select
            donation_id
        from
            (
                select
                    donation_id,
                    bool_or(cancelled) as cancelled,
                    count(charge_id) as number_of_donations,
                    max(charged_at) as last_donated_at
                from
                    charged_donations_internal
                where
                    frequency = 'monthly'
                group by
                    donation_id
            )
        where
            number_of_donations = 1
            and (
                cancelled
                or last_donated_at < now() - interval '40 days'
            )
    ),
    successful_charges as (
        select
            a.*,
            bucket
        from
            (
                select
                    date_trunc('month', charged_at) as period,
                    date_trunc('month', charged_at) as month,
                    charged_at,
                    email,
                    donation_id,
                    cancelled,
                    amount,
                    case
                        when exists (
                            select
                                1
                            from
                                monthly_donations_charged_exactly_once m
                            where
                                cd.donation_id = m.donation_id
                        ) then 'once'
                        else frequency
                    end as frequency
                from
                    charged_donations_internal cd
                where not (cd.method = 'Bank transfer' and cd.frequency = 'monthly' and cd.donation_gateway_metadata ? 'bank_msg')
            ) a
            join buckets b on a.frequency = b.frequency
            and a.amount > b.start
            and a.amount <= b.stop
    ),
    first_time_donations as (
        select
            period,
            sum(amount) as amount,
            count(1) as payments
        from
            (
                select distinct
                    on (email) email,
                    amount,
                    date_trunc('month', charged_at) as period,
                    charged_at
                from
                    charged_donations_internal
                order by
                    email,
                    charged_at
            )
        group by
            period
    ),
    stopped_monthly_donations as (
        select
            email,
            date_trunc('month', last_donated_at + interval '1 month') as stop_period,
            - sum(amount) as amount,
            frequency
        from
            (
                select distinct
                    on (donation_id) email,
                    charged_at as last_donated_at,
                    amount,
                    frequency,
                    cancelled
                from
                    successful_charges s
                where
                    frequency = 'monthly'
                order by
                    donation_id,
                    charged_at desc
            ) a
        where
            last_donated_at + interval '40 days' < now()
            or cancelled
        group by
            email,
            date_trunc('month', last_donated_at + interval '1 month'),
            frequency
    ),
    started_donations as (
        select
            email,
            period as start_period,
            sum(amount) as amount,
            frequency
        from
            (
                select distinct
                    on (donation_id) email,
                    period,
                    amount,
                    frequency
                from
                    successful_charges
                order by
                    donation_id,
                    charged_at
            )
        group by
            email,
            period,
            frequency
    ),
    changed_donations as (
        select
            a.*,
            bucket
        from
            (
                select
                    coalesce(start_period, stop_period) as period,
                    coalesce(a.frequency, b.frequency) as frequency,
                    sum(coalesce(a.amount, 0)) + sum(coalesce(b.amount, 0)) as amount,
                    coalesce(a.email, b.email) as email,
                    min(a.frequency) is not null as has_active_donation
                from
                    started_donations a
                    full outer join stopped_monthly_donations b on a.email = b.email
                    and a.frequency = b.frequency
                    and (
                        date_trunc('month', a.start_period) = date_trunc('month', b.stop_period)
                        or date_trunc('month', a.start_period) = date_trunc('month', b.stop_period - interval '1 month')
                    )
                group by
                    coalesce(a.email, b.email),
                    coalesce(a.frequency, b.frequency),
                    coalesce(start_period, stop_period)
            ) a
            join buckets b on a.frequency = b.frequency
            and abs(a.amount) > b.start
            and abs(a.amount) <= b.stop
    )
select * from (
    select * from changed_donations
    union all
    select date_trunc('month', e.charged_at), e.frequency, e.amount, d.email, e.has_active_donation, b.bucket
    from bank_value_events e join donor d on e.donor_id = d.id
    join buckets b on e.frequency = b.frequency and abs(e.amount) > b.start and abs(e.amount) <= b.stop
) changes
where
    amount < 0
    and period <= now()
order by
    period desc,
    amount;

grant
select
    on value_lost_analysis to reader_contact;

--------------------------------------
create function register_donation (
    p_amount numeric,
    p_frequency donation_frequency,
    p_gateway payment_gateway,
    p_method payment_method,
    p_tax_deductible boolean,
    p_earmarks jsonb,
    p_email text,
    p_tin text default null,
    p_name text default null,
    p_fundraiser_id uuid default null,
    p_public_message_author boolean default null,
    p_message_author text default null,
    p_message text default null,
    p_address text default null,
    p_postcode text default null,
    p_city text default null,
    p_country text default null,
    p_birthday date default null,
    p_emailed emailed_status default 'no',
    p_referral_code text default null
) returns donation language plpgsql as $$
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

grant
execute on function register_donation (
    p_amount numeric,
    p_frequency donation_frequency,
    p_gateway payment_gateway,
    p_method payment_method,
    p_tax_deductible boolean,
    p_earmarks jsonb,
    p_email text,
    p_tin text,
    p_name text,
    p_fundraiser_id uuid,
    p_public_message_author boolean,
    p_message_author text,
    p_message text,
    p_address text,
    p_postcode text,
    p_city text,
    p_country text,
    p_birthday date,
    p_emailed emailed_status,
    p_referral_code text
) to writer;

--------------------------------------
create function change_donation (p_donation_id uuid, p_amount numeric default null, p_earmarks jsonb default null, p_tin text default null) returns donation language plpgsql as $$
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

grant
execute on function change_donation (uuid, numeric, jsonb, text) to writer;

--------------------------------------
create function copy_donation (
    p_donation_id uuid,
    p_amount numeric default null,
    p_frequency donation_frequency default null,
    p_earmarks jsonb default null,
    p_gateway payment_gateway default null,
    p_method payment_method default null,
    p_tax_deductible boolean default null,
    p_gateway_metadata jsonb default null,
    p_fundraiser_id uuid default null,
    p_public_message_author boolean default null,
    p_message_author text default null,
    p_message text default null,
    p_emailed emailed_status default null,
    p_cancelled boolean default null,
    p_referral_code text default null
) returns donation language plpgsql as $$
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

grant
execute on function copy_donation (
    uuid, numeric, donation_frequency, jsonb, payment_gateway, payment_method,
    boolean, jsonb, uuid, boolean, text, text, emailed_status, boolean, text
) to writer;

--------------------------------------
create function refuse_bank_payment(p_id bigint, p_reason text) returns boolean language sql as $$
    update bank_transaction set problem = p_reason where id = p_id;
    select false;
$$;
grant execute on function refuse_bank_payment(bigint,text) to writer;

create or replace function bank_month_paid(p_donation uuid, p_day date) returns boolean language sql stable as $$
    select exists (
        select from donation target join donation d on d.donor_id = target.donor_id
            and d.gateway_metadata->>'bank_msg' = target.gateway_metadata->>'bank_msg'
        join charge c on c.donation_id = d.id
        where target.id = p_donation and d.method = 'Bank transfer' and d.frequency = 'monthly' and c.status = 'charged'
            and c.created_at >= date_trunc('month', p_day::timestamp)
            and c.created_at < date_trunc('month', p_day::timestamp) + interval '1 month'
    );
$$;
grant execute on function bank_month_paid(uuid,date) to writer;

create or replace function bank_previous_donation(p_donor uuid, p_day date, p_bank bigint) returns uuid language sql stable as $$
    select d.id
    from donation d join charge c on c.donation_id = d.id join bank_transaction b on b.id = c.bank_transaction_id
    where d.donor_id = p_donor and d.method = 'Bank transfer' and c.status = 'charged'
        and b.kind = 'bank' and b.matched_at is not null and (b.booked, b.id) < (p_day, p_bank)
    order by b.booked desc, b.id desc, c.created_at desc, c.id desc limit 1;
$$;
grant execute on function bank_previous_donation(uuid,date,bigint) to writer;

create or replace function bank_scaled_earmarks(p_donation uuid, p_amount numeric) returns jsonb language sql stable as $$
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
grant execute on function bank_scaled_earmarks(uuid,numeric) to writer;

create function bank_matched_text(p_text text, p_day date, p_bank bigint)
returns table(donor_id uuid, monthly_code text, last_booked date) language sql stable as $$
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
grant execute on function bank_matched_text(text,date,bigint) to writer;

create or replace function bank_monthly_start(p_bank bigint) returns table(donation_id uuid, first_booked date)
language sql stable as $$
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
$$;
grant execute on function bank_monthly_start(bigint) to writer;

create function match_bank_payment(p_id bigint, p_msg text, p_rule text default null, p_link_only boolean default false,
    p_action text default 'auto', p_target uuid default null, p_remember_text boolean default false)
returns boolean language plpgsql as $$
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
$$;
grant execute on function match_bank_payment(bigint,text,text,boolean,text,uuid,boolean) to writer;

create function match_bank_transfer(p_id bigint, p_transfers uuid[] default null, p_fee_max numeric default 0) returns boolean language plpgsql as $$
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
grant execute on function match_bank_transfer(bigint,uuid[],numeric) to writer;

create function one_edit_apart(a text, b text) returns boolean language sql immutable as $$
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
grant execute on function one_edit_apart(text,text) to writer;

create function change_donor_tax_unit (p_donor_id uuid, p_new_name text, p_new_tin text) returns donor language plpgsql as $$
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

grant
execute on function change_donor_tax_unit (uuid, text, text) to writer;

--------------------------------------
create function recreate_failed_recurring_donation (p_donation_id uuid) returns donation language plpgsql as $$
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

grant
execute on function recreate_failed_recurring_donation (uuid) to writer;

--------------------------------------
create function register_gavebrev (
    p_name text,
    p_email text,
    p_tin text,
    p_type gavebrev_type,
    p_amount numeric,
    p_minimal_income numeric,
    p_percentage_above_threshold numeric,
    p_started_at date,
    p_stopped_at date
) returns gavebrev language plpgsql as $$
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

grant
execute on function register_gavebrev (text, text, text, gavebrev_type, numeric, numeric, numeric, date, date) to writer;

-- migrate:down
