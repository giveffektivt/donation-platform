import { createHash } from "node:crypto";
import type { PoolClient } from "pg";
import { formatCprInput, invalidCprChecksum, validCpr } from "./cpr";
import { InputError } from "./import";

export const taxColumns = [
  "const", "ge_cvr", "donor_cpr", "year", "blank", "total", "ll8a_or_gavebrev", "ge_notes", "rettekode",
] as const;
export const gaveskemaColumns = [
  "year", "count_donors_donated_min_200_kr", "count_members", "amount_donated_a", "amount_donated_l", "amount_donated_total",
] as const;

const taxFields = taxColumns.join(", ");
const gaveskemaFields = gaveskemaColumns.join(", ");
const gaveskemaReadFields = ["year::int", ...gaveskemaColumns.slice(1).map((field) => `trim_scale(${field})::text as ${field}`)].join(", ");
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

type TaxRow = Record<(typeof taxColumns)[number], string | number>;
type Gaveskema = { year: number } & Record<Exclude<(typeof gaveskemaColumns)[number], "year">, string>;
type TaxBatch = { year: number; rows: TaxRow[]; total: string };
type Draft = TaxBatch & { id: string; ledger_version: string };
type Donor = { id: string; email: string; tin: string };

const digits = (tin: string) => tin.replaceAll("-", "");

function similarCpr(from: string, to: string) {
  const a = digits(from);
  const b = digits(to);
  if (!/^\d{9,11}$/.test(a) || a === b) return false;
  if (a.length !== b.length) {
    const [long, short] = a.length > b.length ? [a, b] : [b, a];
    return [...long].some((_, i) => long.slice(0, i) + long.slice(i + 1) === short);
  }
  return [...a].filter((digit, i) => digit !== b[i]).length <= 4;
}

async function flaggedDonors(db: PoolClient, id?: string) {
  const { rows } = await db.query<Donor>(`
    with charged_donors as (
      select distinct c.donor_id
      from charged_donations c cross join annual_tax_report_const r
      where c.charged_at >= r.year_from and c.charged_at <= now()
    )
    select d.id, d.email, d.tin from charged_donors c join donor d on d.id = c.donor_id
    where nullif(btrim(d.tin), '') is not null and ($1::uuid is null or d.id = $1)
    order by d.email, d.tin, d.id`, [id ?? null]);
  return rows.filter(({ tin }) => !/^\d{8}$/.test(digits(tin)) && !validCpr(tin));
}

async function invalidDonors(db: PoolClient, id?: string) {
  const invalid = await flaggedDonors(db, id);
  if (!invalid.length) return [];
  const { rows: candidates } = await db.query<Donor>(`
    select id, email, tin from donor
    where lower(email) = any($1::text[]) and tin is not null
    order by tin, id`, [invalid.map(({ email }) => email.toLowerCase())]);
  const byEmail = new Map<string, Donor[]>();
  for (const candidate of candidates) {
    if (!validCpr(candidate.tin)) continue;
    const email = candidate.email.toLowerCase();
    const group = byEmail.get(email) ?? [];
    group.push(candidate);
    byEmail.set(email, group);
  }
  return invalid.map((donor) => ({
    ...donor,
    suggestions: (byEmail.get(donor.email.toLowerCase()) ?? []).filter(({ tin }) => similarCpr(donor.tin, tin)),
  }));
}

async function incomeWarnings(db: PoolClient, year: number) {
  return (await db.query<{
    id: string; name: string | null; email: string; missing_estimate: boolean; missing_verified: boolean;
  }>(`
    select d.id, d.name, d.email,
      c.income_preliminary is null as missing_estimate,
      current_date > make_date($1::int + 1, 3, 15) as missing_verified
    from annual_tax_report_gavebrev_since g
    join donor d on d.id = g.donor_id
    left join gavebrev_checkin c on c.donor_id = g.donor_id and c.year = $1::int
    where c.income_verified is null
      and (c.income_preliminary is null or current_date > make_date($1::int + 1, 3, 15))
    order by lower(coalesce(d.name, d.email)), d.email, d.id`, [year])).rows;
}

async function currentGaveskema(db: PoolClient) {
  return (await db.query<Gaveskema>(`select ${gaveskemaReadFields} from annual_tax_report_gaveskema`)).rows[0];
}

async function gaveskemaStatus(db: PoolClient, current: Gaveskema) {
  const { rows: [previous] } = await db.query<Gaveskema & { id: string }>(`
    select id, ${gaveskemaReadFields} from skat_gaveskema where year = $1
    order by created_at desc, id desc limit 1`, [current.year]);
  const changed = !previous || gaveskemaColumns.some((field) => previous[field] !== current[field]);
  const version = createHash("sha256").update(JSON.stringify([current, previous])).digest("hex");
  return { current, previous, changed, version };
}

async function taxBatch(db: PoolClient, year: number) {
  const { rows: [{ reported, version }] } = await db.query<{ reported: boolean; version: string }>(`
    select count(*) > 0 as reported,
      coalesce(md5(string_agg(s::text, E'\\n' order by id)), '') as version
    from skat s where year = $1`, [year]);
  const { rows } = await db.query<TaxRow & { batch_total: string }>(`
    select ${taxColumns.map((column) => column === "total" ? "total::text as total" : column).join(", ")},
      (sum(total) over ())::text as batch_total from (
      ${reported ? `select 2262 as const, 42490903 as ge_cvr, donor_cpr, year, '' as blank,
        difference as total, ll8a_or_gavebrev, '' as ge_notes, 1 as rettekode
        from annual_tax_report_pending_update` : `select ${taxFields} from annual_tax_report`}
    ) r where year = $1 order by donor_cpr, ll8a_or_gavebrev desc`, [year]);
  return { year, reported, version, rows: rows.map(({ batch_total, ...row }) => row), total: rows[0]?.batch_total ?? "0" };
}

export async function skatDraft(db: PoolClient, id?: string) {
  if (id !== undefined && !uuid.test(id)) return undefined;
  return (await db.query<Draft>(`
    select id, year, rows, total::text, ledger_version from skat_export_draft
    where ($1::uuid is null or id = $1)`, [id ?? null])).rows[0];
}

export async function missingDeductionYear(db: PoolClient) {
  const { rows: [missing] } = await db.query<{ year: number }>(`
    select y.year from (select extract(year from current_date)::int as year) y
    left join max_tax_deduction m using (year) where m.value is null`);
  return missing?.year;
}

export async function adminSkat(db: PoolClient) {
  const current = await currentGaveskema(db);
  const year = current.year;
  const draft = await skatDraft(db);
  const tax = draft ? undefined : await taxBatch(db, year);
  return { year, draft, tax, gaveskema: await gaveskemaStatus(db, current),
    invalid: await invalidDonors(db), income: await incomeWarnings(db, year) };
}

export function taxCsv(batch: TaxBatch) {
  return [
    `0001;42490903;${batch.year}00001;Giv Effektivt`,
    ...batch.rows.map((row) => taxColumns.map((column) => String(row[column]).replaceAll(',', ';').replace(/["\r\n]/g, "")).join(";")),
    `9998;42490903;${batch.rows.length + 2}`,
  ].join("\r\n") + "\r\n";
}

async function lockDraft(db: PoolClient) {
  await db.query("select pg_advisory_xact_lock(hashtext('skat_export_draft'))");
}

export async function prepareSkatExport(db: PoolClient, year: string) {
  await lockDraft(db);
  if (await skatDraft(db)) throw new InputError("Der findes allerede en CSV til indberetning.");
  await db.query("lock table skat in share row exclusive mode");
  const current = await currentGaveskema(db);
  if (year !== String(current.year)) throw new InputError("Indberetningsåret er ændret. Opdatér siden.");
  const batch = await taxBatch(db, current.year);
  if (!batch.rows.length) throw new InputError("Der er ingen beløb at indberette.");
  await db.query(`insert into skat_export_draft (year, rows, total, ledger_version) values ($1, $2, $3, $4)`,
    [batch.year, JSON.stringify(batch.rows), batch.total, batch.version]);
}

export async function closeSkatExport(db: PoolClient, id: string, confirm: boolean) {
  await lockDraft(db);
  const draft = await skatDraft(db, id);
  if (!draft) throw new InputError("CSV-filen er ikke længere klar til indberetning.");
  if (confirm) {
    await db.query("lock table skat in share row exclusive mode");
    const { rows: [{ version }] } = await db.query<{ version: string }>(`
      select coalesce(md5(string_agg(s::text, E'\\n' order by id)), '') as version from skat s where year = $1`, [draft.year]);
    if (version !== draft.ledger_version)
      throw new InputError("De registrerede indberetninger er ændret siden eksporten. Afstem CSV-filen med Skattestyrelsen før du fortsætter.");
    await db.query(`insert into skat (${taxFields}, created_at, updated_at)
      select ${taxFields}, statement_timestamp(), statement_timestamp()
      from jsonb_populate_recordset(null::skat, $1::jsonb)`, [JSON.stringify(draft.rows)]);
  }
  await db.query("delete from skat_export_draft where id = $1", [draft.id]);
}

export async function confirmGaveskema(db: PoolClient, version: string) {
  await db.query("lock table skat_gaveskema in share row exclusive mode");
  const current = await currentGaveskema(db);
  const status = await gaveskemaStatus(db, current);
  if (!status.changed || version !== status.version)
    throw new InputError("Gaveskemaet er ændret eller allerede bekræftet. Opdatér siden.");
  await db.query(`insert into skat_gaveskema (${gaveskemaFields}, created_at, updated_at)
    values ($1, $2, $3, $4, $5, $6, statement_timestamp(), statement_timestamp())`,
    gaveskemaColumns.map((key) => current[key]));
}

export async function saveMaxTaxDeduction(db: PoolClient, year: string, value: string) {
  if (!/^[1-9]\d{0,8}$/.test(value)) throw new InputError("Angiv et positivt helt beløb i kroner.");
  const result = await db.query(`insert into max_tax_deduction (year, value)
    select extract(year from current_date), $2::numeric where extract(year from current_date)::text = $1
    on conflict (year) do update set value = excluded.value`, [year, value]);
  if (!result.rowCount) throw new InputError("Kalenderåret er ændret. Opdatér siden.");
}

const duplicateCpr = "Der findes allerede en donorprofil med samme e-mail og CPR-nummer. Kontrollér den eksisterende profil, før du fortsætter.";

export async function correctSkatCpr(db: PoolClient, id: string, previous: string, input: string) {
  const value = input.trim();
  if (!/^\d{6}-?\d{4}$/.test(value)) throw new InputError("Indtast et CPR-nummer med 10 cifre, med eller uden bindestreg.");
  if (!validCpr(value)) throw new InputError(invalidCprChecksum);
  if (!uuid.test(id)) throw new InputError("Donorprofilen findes ikke længere.");

  const normalized = formatCprInput(value);
  await db.query("select id from donor where id = $1 for update", [id]);
  const [donor] = await flaggedDonors(db, id);
  if (!donor || donor.tin !== previous) throw new InputError("Donorprofilen er ændret. Opdatér siden, og prøv igen.");
  const { rowCount } = await db.query(`select from donor
    where id <> $1 and lower(email) = lower($2) and replace(tin, '-', '') = $3`,
    [id, donor.email, digits(normalized)]);
  if (rowCount) throw new InputError(duplicateCpr);
  try {
    await db.query("update donor set tin = $2 where id = $1", [id, normalized]);
  } catch (error) {
    if ((error as { code?: string }).code === "23505") throw new InputError(duplicateCpr);
    throw error;
  }
}

export async function mergeSkatDonor(db: PoolClient, id: string, targetId: string) {
  if (!uuid.test(id) || !uuid.test(targetId) || id === targetId) throw new InputError("Vælg en donor fra forslagene.");
  await db.query("select id from donor where id in ($1, $2) order by id for update", [id, targetId]);
  const [donor] = await invalidDonors(db, id);
  if (!donor?.suggestions.some((candidate) => candidate.id === targetId))
    throw new InputError("Forslaget er ikke længere gyldigt. Opdatér siden.");
  const pair = [id, targetId];
  await db.query("select id from gavebrev_checkin where donor_id in ($1, $2) order by id for update", pair);
  const { rowCount } = await db.query(`select from gavebrev_checkin a join gavebrev_checkin b using (year)
    where a.donor_id = $1 and b.donor_id = $2 and (
      a.limit_normal_donation is distinct from b.limit_normal_donation or
      (a.income_inferred is not null and b.income_inferred is not null and a.income_inferred <> b.income_inferred) or
      (a.income_preliminary is not null and b.income_preliminary is not null and a.income_preliminary <> b.income_preliminary) or
      (a.income_verified is not null and b.income_verified is not null and a.income_verified <> b.income_verified) or
      (a.percentage_tier_threshold is not null and b.percentage_tier_threshold is not null and a.percentage_tier_threshold <> b.percentage_tier_threshold)
    )`, pair);
  if (rowCount) throw new InputError("Donorerne har modstridende gavebrevsoplysninger for samme år. Afstem dem før sammenlægning.");
  await db.query(`update gavebrev_checkin b set
      income_inferred = coalesce(b.income_inferred, a.income_inferred),
      income_preliminary = coalesce(b.income_preliminary, a.income_preliminary),
      income_verified = coalesce(b.income_verified, a.income_verified),
      percentage_tier_threshold = coalesce(b.percentage_tier_threshold, a.percentage_tier_threshold)
    from gavebrev_checkin a where a.donor_id = $1 and b.donor_id = $2 and a.year = b.year`, pair);
  await db.query(`delete from gavebrev_checkin a using gavebrev_checkin b
    where a.donor_id = $1 and b.donor_id = $2 and a.year = b.year`, pair);
  for (const table of ["donation", "gavebrev", "gavebrev_checkin", "survey"]) {
    await db.query(`update ${table} set donor_id = $2 where donor_id = $1`, pair);
  }
  await db.query(`update donor target set
      name = case when nullif(btrim(target.name), '') is null and btrim(source.name) <> '' then source.name else target.name end,
      address = case when nullif(btrim(target.address), '') is null and btrim(source.address) <> '' then source.address else target.address end,
      postcode = case when nullif(btrim(target.postcode), '') is null and btrim(source.postcode) <> '' then source.postcode else target.postcode end,
      city = case when nullif(btrim(target.city), '') is null and btrim(source.city) <> '' then source.city else target.city end,
      country = case when nullif(btrim(target.country), '') is null and btrim(source.country) <> '' then source.country else target.country end,
      birthday = coalesce(target.birthday, source.birthday)
    from donor source where source.id = $1 and target.id = $2`, pair);
  await db.query("delete from donor where id = $1", [id]);
}
