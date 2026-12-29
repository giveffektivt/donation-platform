import type { PoolClient } from "pg";
import { z } from "zod";
import { insertGavebrevData } from "src/gavebrev/process";
import { GavebrevStatus, GavebrevType } from "src/gavebrev/types";
import { sourceLabels, type IncomeSource } from "./gavebrev-labels";
import { InputError } from "./import";

export type Agreement = {
  id: string;
  type: GavebrevType;
  status: GavebrevStatus;
  amount: number;
  minimal_income: number | null;
  percentage_above_threshold: number | null;
  started: string;
  stopped: string;
  ended: boolean;
  ended_early: boolean;
};

export type IncomeCheckin = Record<IncomeSource, number | null> & {
  tier_minimum: number | null;
  tier_threshold: number | null;
  proof_overdue: boolean;
  limit_normal_donation: number | null;
};

export type AnnualProgress = {
  year: number;
  promised: number | null;
  donated: number;
  aconto_debt: number | null;
};

export type GavebrevDonor = {
  id: string;
  name: string | null;
  email: string;
  agreements: Agreement[];
  checkins: (IncomeCheckin & { year: number })[];
};

type DonorRow = GavebrevDonor & {
  identity: string;
  annual: AnnualProgress[];
};

export async function adminGavebreve(db: PoolClient) {
  const {
    rows: [{ current_year: currentYear, today }],
  } = await db.query<{ current_year: number; today: string }>(
    `select extract(year from current_date)::int as current_year, current_date::text as today`,
  );
  const { rows } = await db.query<DonorRow>(
    `with recursive agreements as (
      select g.*, coalesce(nullif(d.tin, ''), d.id::text) as identity
      from gavebrev g join donor d on d.id = g.donor_id
    ), agreement_years as (
      select g.donor_id, g.identity, y.year,
        max(coalesce(g.minimal_income, 0)) filter (where g.percentage_above_threshold is not null) as tier_minimum,
        case when count(a.promised) = count(*) then sum(a.promised) end as promised,
        coalesce(c.income_verified, c.income_preliminary, c.income_inferred, 0) as tax_income,
        case when c.id is null then 0 else c.limit_normal_donation end as tax_limit
      from agreements g
      cross join lateral generate_series(extract(year from g.started_at)::int,
        least(extract(year from g.stopped_at)::int, $1)) y(year)
      left join gavebrev_checkin c on c.donor_id = g.donor_id and c.year = y.year
      cross join lateral (
        select gavebrev_promised_amount(g.type, g.amount, g.minimal_income,
          g.percentage_above_threshold, c.percentage_tier_threshold,
          coalesce(c.income_verified, c.income_preliminary, c.income_inferred)) as promised
      ) a
      where g.status = 'signed' and g.stopped_at > make_date(y.year, 1, 1)
      group by g.donor_id, g.identity, y.year, c.id
    ), promises as (
      select identity, year, case when count(promised) = count(*) then round(sum(promised)) end as promised,
        min(tax_income) as tax_income, min(tax_limit) as tax_limit,
        min(tax_income) = max(tax_income) and (
          count(tax_limit) = 0 or (count(tax_limit) = count(*) and min(tax_limit) = max(tax_limit))
        ) as consistent_tax_inputs
      from agreement_years group by identity, year
    ), payments as (
      select p.identity, p.year, round(sum(d.amount)) as donated
      from charged_donations d
      join promises p on p.identity = coalesce(nullif(d.tin, ''), d.donor_id::text)
        and p.year = extract(year from d.charged_at)::int
      where d.tax_deductible
      group by p.identity, p.year
    ), reported_balances as (
      select tin, year, case
        when count(aconto_debt) = count(*) and min(aconto_debt) = max(aconto_debt) then min(aconto_debt)
      end as aconto_debt
      from annual_tax_report_gavebrev_results group by tin, year
    ), ledger_years as (
      select p.*, row_number() over (partition by p.identity order by p.year) as sequence,
        coalesce(a.donated, 0) as donated, m.value as max_deduction,
        r.tin is not null as has_report, r.aconto_debt as reported_balance
      from promises p
      left join payments a using (identity, year)
      left join max_tax_deduction m on m.year = p.year
      left join reported_balances r on r.tin = p.identity and r.year = p.year
    ), balances as (
      select distinct identity, 0::bigint as sequence, null::int as year, null::numeric as aconto_debt from promises
      union all
      select y.identity, y.sequence, y.year,
        case
          when y.has_report then y.reported_balance
          when y.promised is not null and y.consistent_tax_inputs
            and (p.year is distinct from y.year - 1 or p.aconto_debt is not null)
          then b.aconto_debt
        end
      from balances p
      join ledger_years y on y.identity = p.identity and y.sequence = p.sequence + 1
      cross join lateral gavebrev_tax_year_result(y.promised, y.donated, y.tax_income,
        y.tax_limit, y.max_deduction, p.aconto_debt, coalesce(p.year = y.year - 1, false)) b
    ), annual as (
      select y.identity, jsonb_agg(jsonb_build_object(
        'year', y.year, 'promised', y.promised, 'donated', y.donated, 'aconto_debt', b.aconto_debt
      ) order by y.year desc) as progress, bool_or(y.year = $1) as is_current
      from ledger_years y join balances b using (identity, sequence)
      group by y.identity
    ), checkins as (
      select s.donor_id, jsonb_agg(jsonb_build_object(
        'year', s.year, 'income_inferred', c.income_inferred,
        'income_preliminary', c.income_preliminary, 'income_verified', c.income_verified,
        'tier_minimum', s.tier_minimum,
        'tier_threshold', c.percentage_tier_threshold, 'proof_overdue', f.proof_overdue,
        'limit_normal_donation', case when c.id is null then 0 else c.limit_normal_donation end
      ) order by s.year desc) as by_year, bool_or(f.proof_overdue) as has_overdue
      from agreement_years s
      left join gavebrev_checkin c on c.donor_id = s.donor_id and c.year = s.year
      cross join lateral (
        select current_date > make_date(s.year + 1, 3, 15) and c.income_verified is null as proof_overdue
      ) f
      group by s.donor_id
    ), donors as (
      select donor_id, identity, jsonb_agg(jsonb_build_object(
        'id', id, 'status', status, 'type', type, 'amount', amount,
        'minimal_income', minimal_income, 'percentage_above_threshold', percentage_above_threshold,
        'started', started_at::date, 'stopped', stopped_at::date,
        'ended', stopped_at <= current_date,
        'ended_early', stopped_at < started_at + interval '10 years'
      ) order by started_at desc, id) as agreements
      from agreements group by donor_id, identity
    )
    select d.id, d.name, d.email, g.identity, g.agreements,
      coalesce(c.by_year, '[]'::jsonb) as checkins, coalesce(a.progress, '[]'::jsonb) as annual
    from donors g join donor d on d.id = g.donor_id
    left join checkins c on c.donor_id = g.donor_id
    left join annual a on a.identity = g.identity
    order by coalesce(c.has_overdue, false) desc, coalesce(a.is_current, false) desc,
      lower(coalesce(d.name, d.email)), d.id`,
    [currentYear],
  );
  return {
    currentYear,
    today,
    groups: [...Map.groupBy(rows, (row) => row.identity).values()].map(
      (rows) => ({
        annual: rows[0].annual,
        donors: rows.map(({ id, name, email, agreements, checkins }) => ({
          id,
          name,
          email,
          agreements,
          checkins,
        })),
      }),
    ),
  };
}

const decimal = (value: string, label: string, min: number, max: number) => {
  const normalized = value.trim().replace(",", ".");
  const amount = Number(normalized);
  if (!/^\d+(?:\.\d{1,2})?$/.test(normalized) || amount < min || amount > max)
    throw new InputError(`Angiv et gyldigt ${label}.`);
  return amount;
};
const money = (value: string, label: string, min = 0) =>
  decimal(value, label, min, 1_000_000_000_000);

function yearNumber(value: string) {
  if (!/^(19|20)\d{2}$/.test(value))
    throw new InputError("Angiv et gyldigt årstal.");
  return Number(value);
}

function uuid(value: string) {
  if (!z.uuid().safeParse(value).success)
    throw new InputError("Vælg et gavebrev eller en donor igen.");
  return value;
}

export async function createAdminGavebrev(
  db: PoolClient,
  field: (name: string) => string,
) {
  const name = field("name").trim();
  const email = field("email").trim();
  const tin = field("tin")
    .trim()
    .replace(/^(\d{6})(\d{4})$/, "$1-$2");
  if (!name || name.length > 500) throw new InputError("Angiv donorens navn.");
  if (email.length > 500 || !z.email().safeParse(email).success)
    throw new InputError("Angiv en gyldig e-mailadresse.");
  if (!/^(\d{6}-\d{4}|\d{8})$/.test(tin))
    throw new InputError("Angiv donorens CPR- eller CVR-nummer.");
  const startYear = yearNumber(field("year"));
  const type = field("type");
  if (type !== GavebrevType.Amount && type !== GavebrevType.Percentage)
    throw new InputError("Vælg en aftaletype.");
  const minimum = field("minimum");
  const minimalIncome = minimum.trim()
    ? money(minimum, "indkomstkrav")
    : undefined;
  const upper = field("upper_rate");
  const terms =
    type === GavebrevType.Percentage
      ? {
          percentage: decimal(field("amount"), "procenttal", 0.01, 100),
          percentageAboveThreshold: upper.trim()
            ? decimal(upper, "procenttal over grænsen", 0.01, 100)
            : undefined,
        }
      : { amount: money(field("amount"), "årligt beløb", 0.01) };
  return insertGavebrevData(db, {
    name,
    email,
    tin,
    startYear,
    minimalIncome,
    ...terms,
  });
}

export async function changeAdminGavebrevStatus(
  db: PoolClient,
  id: string,
  previous: string,
  status: string,
) {
  if (
    !z.enum(GavebrevStatus).safeParse(previous).success ||
    previous === GavebrevStatus.Signed ||
    !z.enum(GavebrevStatus).safeParse(status).success
  )
    throw new InputError(
      "Vælg en gyldig status for et ikke-underskrevet gavebrev.",
    );
  const { rowCount } = await db.query(
    "update gavebrev set status = $3 where id = $1 and status = $2",
    [uuid(id), previous, status],
  );
  if (!rowCount)
    throw new InputError(
      "Gavebrevet findes ikke længere eller har ændret status. Opdatér siden.",
    );
}

export async function stopAdminGavebrev(db: PoolClient, id: string) {
  const { rowCount } = await db.query(
    `update gavebrev set stopped_at = case when started_at >= current_date
      then least(current_date, date_trunc('year', started_at)::date) else current_date end
    where id = $1 and status = 'signed' and stopped_at > current_date`,
    [uuid(id)],
  );
  if (!rowCount)
    throw new InputError(
      "Gavebrevet er allerede afsluttet eller er ikke underskrevet.",
    );
}

export async function saveAdminGavebrevCheckin(
  db: PoolClient,
  donor: string,
  inputYear: string,
  key: string,
  input: string,
) {
  const id = uuid(donor);
  const year = yearNumber(inputYear);
  const tier = key === "percentage_tier_threshold";
  if (!tier && !Object.hasOwn(sourceLabels, key))
    throw new InputError("Vælg en gyldig indkomstkilde.");
  const value = money(input, tier ? "beløb for tringrænsen" : "indkomstbeløb");
  const {
    rows: [eligibility],
  } = await db.query<{ eligible: number; minimum: number | null }>(
    `select count(*)::int as eligible,
      max(coalesce(minimal_income, 0)) filter (where percentage_above_threshold is not null) as minimum
    from gavebrev
    where donor_id = $1 and status = 'signed' and started_at < make_date($2 + 1, 1, 1)
      and stopped_at > make_date($2, 1, 1) and $2 <= extract(year from current_date)`,
    [id, year],
  );
  if (!eligibility.eligible || (tier && eligibility.minimum === null))
    throw new InputError(
      "Donoren har ingen underskrevet aftale med dette krav i året.",
    );
  if (tier && eligibility.minimum !== null && value < eligibility.minimum)
    throw new InputError(
      "Tringrænsen må ikke ligge under aftalens nedre indkomstgrænse.",
    );
  const columns = key === "income_inferred" ? [key] : [key, "income_inferred"];
  const values =
    key === "income_inferred"
      ? "$3"
      : "$3, (select income_inferred from gavebrev_checkins_to_create where donor_id = $1 and year = $2)";
  const {
    rows: [{ income }],
  } = await db.query<{ income: number | null }>(
    `insert into gavebrev_checkin (donor_id, year, limit_normal_donation, ${columns.join(", ")}) values ($1, $2, 0, ${values})
    on conflict (donor_id, year) do update set ${key} = excluded.${key}
    returning coalesce(income_verified, income_preliminary, income_inferred) as income`,
    [id, year, value],
  );
  if (tier || income === null) return;
  await db.query(
    `insert into gavebrev_checkin (donor_id, year, income_inferred, limit_normal_donation)
    select $1, $2::int + 1, $3, 0
    where exists (
      select from gavebrev where donor_id = $1 and status = 'signed'
        and started_at < make_date($2 + 2, 1, 1) and stopped_at > make_date($2 + 1, 1, 1)
    )
    on conflict (donor_id, year) do update set income_inferred = excluded.income_inferred
    where gavebrev_checkin.income_verified is null and gavebrev_checkin.income_preliminary is null
      and gavebrev_checkin.income_inferred is distinct from excluded.income_inferred`,
    [id, year, income],
  );
}

export async function saveAdminGavebrevTaxChoice(
  db: PoolClient,
  donor: string,
  inputYear: string,
  choice: string,
) {
  const id = uuid(donor);
  const year = yearNumber(inputYear);
  if (choice !== "deduction" && choice !== "advance")
    throw new InputError("Vælg, hvordan et eventuelt overskud skal bruges.");
  const limit = choice === "deduction" ? null : 0;
  const { rowCount } = await db.query(
    `insert into gavebrev_checkin (donor_id, year, limit_normal_donation, income_inferred)
    select $1, $2::int, $3,
      (select income_inferred from gavebrev_checkins_to_create where donor_id = $1 and year = $2)
    where exists (
      select from gavebrev where donor_id = $1 and status = 'signed'
        and started_at < make_date($2 + 1, 1, 1) and stopped_at > make_date($2, 1, 1)
        and $2 <= extract(year from current_date)
    )
    on conflict (donor_id, year) do update set limit_normal_donation = excluded.limit_normal_donation`,
    [id, year, limit],
  );
  if (!rowCount)
    throw new InputError("Donoren har ingen underskrevet aftale i året.");
}
