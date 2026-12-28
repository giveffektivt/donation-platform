import type { PoolClient } from "pg";
import type { MatchAction } from "./bank-suggestions";

export class InputError extends Error {
  constructor(
    message: string,
    readonly details?: unknown,
  ) {
    super(message);
  }
}

function classify(text: string) {
  if (/^clearhaus( as)?$/.test(text)) return "clearhaus";
  if (/^030000\d+$/.test(text)) return "mobilepay";
  if (/^02000\d+$/.test(text)) return "mobilepay_qr";
  return "bank";
}

function date(value: string) {
  const iso = value.split(".").reverse().join("-");
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(iso) ||
    !Number.isFinite(Date.parse(iso)) ||
    new Date(iso).toISOString().slice(0, 10) !== iso
  )
    throw new InputError(`Ugyldig dato: ${value}`);
  return iso;
}

function money(value: string) {
  if (!/^-?(?:\d+|\d{1,3}(?:\.\d{3})+),\d{2}$/.test(value))
    throw new InputError(`Ugyldigt beløb: ${value}`);
  return value.replaceAll(".", "").replace(",", ".");
}

export function parseStatement(bytes: Uint8Array) {
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    text = new TextDecoder("windows-1252").decode(bytes);
  }
  const [header, ...lines] = text.trim().split(/\r?\n/);
  if (header !== "Dato;Tekst;Rente fra;Beløb;Saldo" || !lines.length)
    throw new InputError(
      "Vælg et kontoudtog med Dato, Tekst, Rente fra, Beløb og Saldo.",
    );
  const counts = new Map<string, number>();
  let previous = "";
  return lines.reverse().map((line, i) => {
    const match =
      /^([^;]+);(?:"((?:[^"]|"")*)"|([^;"]*));([^;]+);([^;]+);([^;]+)$/.exec(
        line,
      );
    if (!match)
      throw new InputError(`Ugyldig CSV på linje ${lines.length + 1 - i}.`);
    const description = (match[2]?.replaceAll('""', '"') ?? match[3]).trim();
    const row = {
      booked: date(match[1]),
      description,
      value_date: date(match[4]),
      amount: money(match[5]),
      balance: money(match[6]),
      kind: classify(description.toLowerCase()),
    };
    if (previous > row.booked)
      throw new InputError(
        "Kontoudtoget skal være sorteret med nyeste postering øverst.",
      );
    previous = row.booked;
    const key = [row.booked, row.value_date, row.amount, row.balance].join();
    const occurrence = (counts.get(key) ?? 0) + 1;
    counts.set(key, occurrence);
    return { ...row, occurrence };
  });
}

export async function lockBankReconciliation(db: PoolClient) {
  await db.query(`select pg_advisory_xact_lock(hashtext('bank_import'))`);
}

const lock = lockBankReconciliation;

export const bankText = (column: string) =>
  `lower(regexp_replace(btrim(${column}),'\\s+',' ','g'))`;

export const matchesIgnoreRule = (description: string, rule: string) =>
  `${bankText(description)} like replace(replace(replace(replace(${rule},'\\','\\\\'),'%','\\%'),'_','\\_'),'*','%')`;

export const bankCode = (column: string) =>
  `substring(${bankText(column)} from '^(d-[a-z0-9]{4})(?:[^a-z0-9]|$)')`;

export const normalizeRule = (rule: string) =>
  rule.trim().toLowerCase().replace(/\s+/g, " ");

const lostTexts = ["overførsel", "overfoersel", "overforsel", "transfer"];

export const lostText = (b: string) =>
  `${bankText(`${b}.description`)} in (${lostTexts.map((t) => `'${t}'`).join(",")})`;

export const payoutDelay = 14;

export const statement = "kind<>'external'";

export const openPayout = (b: string) =>
  `p.amount=${b}.amount and p.paid between ${b}.booked-${payoutDelay} and ${b}.booked
  and not exists (select from bank_transaction s where s.settlement=p.key)`;

export const donorCharge = (b: string) =>
  `s.method='Bank transfer' and s.gateway_metadata ? 'bank_msg' and s.amount=${b}.amount and c.status='charged'
  and c.bank_transaction_id is null and c.created_at::date between ${b}.booked-3 and ${b}.booked`;

export function transferFeeMax() {
  const max = Number(process.env.BANK_TRANSFER_FEE_MAX ?? 100);
  if (!Number.isFinite(max) || max < 0)
    throw new InputError("BANK_TRANSFER_FEE_MAX skal være et beløb i kroner.");
  return max;
}

async function reconcileOpen(db: PoolClient) {
  await db.query(`update bank_transaction b set kind='ignored',matched_rule=r.description from bank_rule r
    where r.bank_msg is null and b.kind='bank' and b.matched_at is null and ${matchesIgnoreRule("b.description", "r.description")}`);
  const { rows } = await db.query(
    `select case when amount>0 then match_bank_payment(id,msg,rule) else match_bank_transfer(id,null,$1) end as matched from (
    select b.id, b.amount, r.description as rule,
      coalesce(${bankCode("b.description")}, r.bank_msg) as msg
    from bank_transaction b left join bank_rule r on r.description=${bankText("b.description")} and r.bank_msg is not null
    where b.kind='bank' and b.matched_at is null and b.amount<>0
    order by b.booked,b.id
  ) candidates where amount<0 or msg is not null`,
    [transferFeeMax()],
  );
  const lost = await db.query(
    `select b.id,${bankText("b.description")} as rule,min(s.gateway_metadata->>'bank_msg') as msg
    from bank_transaction b join charge c on true join donation s on s.id=c.donation_id
    where b.kind='bank' and b.matched_at is null and b.amount>0 and ${lostText("b")} and ${donorCharge("b")}
      and not exists (select from provider_payout p where ${openPayout("b")})
    group by b.id,b.booked having count(*)=1 and bool_and(not exists (
      select from bank_transaction o where o.id<>b.id and o.kind='bank' and o.matched_at is null and o.amount=b.amount
        and not ${lostText("o")} and o.booked between c.created_at::date and c.created_at::date+3))
    order by b.booked,b.id`,
  );
  let matched = rows.filter((r) => r.matched).length;
  for (const r of lost.rows) {
    const result = await db.query(
      "select match_bank_payment($1,$2,$3,true) as matched",
      [r.id, r.msg, r.rule],
    );
    if (result.rows[0].matched) matched++;
  }
  return matched;
}

export async function addRule(
  db: PoolClient,
  pattern: string,
  code: string | null,
) {
  await lock(db);
  const description = normalizeRule(pattern);
  const msg = code === null ? null : code.trim().toLowerCase();
  if (msg !== null) {
    const known = await db.query(
      "select 1 from donation where method='Bank transfer' and gateway_metadata->>'bank_msg'=$1 limit 1",
      [msg],
    );
    if (!known.rowCount)
      throw new InputError(`Der findes ingen bankoverførsel med koden ${msg}.`);
  }
  await remember(db, description, msg);
  return (
    await db.query(
      "select 1 from bank_transaction where matched_rule=$1 and (kind='ignored' or matched_at is not null)",
      [description],
    )
  ).rowCount;
}

export async function removeRule(db: PoolClient, description: string) {
  await lock(db);
  const { rows: [removed] } = await db.query<{ bank_msg: string | null }>(
    "delete from bank_rule where description=$1 returning bank_msg",
    [description],
  );
  if (!removed || removed.bank_msg !== null) return null;
  const reopened = await db.query<{ id: string }>(
    "update bank_transaction set kind='bank',matched_rule=null where matched_rule=$1 and kind='ignored' and matched_at is null returning id",
    [description],
  );
  await reconcileOpen(db);
  if (!reopened.rows.length) return 0;
  const { rows: [pending] } = await db.query<{ count: number }>(
    "select count(*)::int as count from bank_transaction where id=any($1::bigint[]) and kind<>'ignored' and matched_at is null",
    [reopened.rows.map((row) => row.id)],
  );
  return pending.count;
}

export async function importStatement(
  db: PoolClient,
  rows: ReturnType<typeof parseStatement>,
) {
  await lock(db);
  const existing = await db.query(
    `select 1 from bank_transaction where ${statement} limit 1`,
  );
  const cents = (value: string) => Math.round(Number(value) * 100);
  if (!existing.rowCount && cents(rows[0].balance) !== cents(rows[0].amount))
    throw new InputError(
      "Det første kontoudtog skal starte ved kontoens første postering, hvor saldoen før posteringen er 0 kr.",
    );
  const saved = await db.query(
    `insert into bank_transaction as b(booked,value_date,description,amount,balance,kind,occurrence)
    select booked,value_date,description,amount,balance,kind,occurrence from jsonb_to_recordset($1) as r(booked date,value_date date,description text,amount numeric,balance numeric,kind text,occurrence integer)
    on conflict (booked,value_date,amount,balance,occurrence) do update set description=excluded.description,
      kind=case when b.kind='ignored' and b.matched_rule is null then b.kind else excluded.kind end,
      matched_rule=null, problem=null
    where b.matched_at is null and b.description<>excluded.description
    returning xmax=0 as inserted`,
    [JSON.stringify(rows)],
  );
  const added = saved.rows.filter((r) => r.inserted).length;
  if (existing.rowCount && added === rows.length)
    throw new InputError(
      "Kontoudtoget overlapper ikke tidligere posteringer. Eksportér en længere periode i netbanken.",
    );
  const matched = await reconcileOpen(db);
  await db.query(`with pending as materialized (
      select b.amount,b.booked,coalesce(${bankCode("b.description")},r.bank_msg,h.monthly_code) as code
      from bank_transaction b
      left join bank_rule r on r.description=${bankText("b.description")} and r.bank_msg is not null
      left join lateral bank_matched_text(${bankText("b.description")},b.booked,b.id) h
        on ${bankCode("b.description")} is null and r.bank_msg is null
      where b.kind='bank' and b.matched_at is null and b.amount>0
    ) update donation d set cancelled=true where d.method='Bank transfer' and not d.cancelled and d.frequency='monthly'
    and coalesce((select max(c.created_at)::date from charge c where c.donation_id=d.id and c.status='charged'),d.created_at::date)
    + interval '3 months' <= (select max(booked) from bank_transaction where ${statement})
    and not exists (select from pending p where p.code=d.gateway_metadata->>'bank_msg' and p.amount<>d.amount
      and not bank_month_paid(d.id,p.booked))`);
  return { added, matched };
}

async function remember(db: PoolClient, rule: string, msg: string | null) {
  const description = normalizeRule(rule);
  if (description.replaceAll("*", "").trim().length < 2)
    throw new InputError("Reglen skal indeholde mindst to tegn ud over *.");
  if (msg && description.includes("*"))
    throw new InputError("Regler for donorer kan ikke indeholde *.");
  if (lostTexts.includes(description) || /^d-[a-z0-9]{4}/.test(description))
    throw new InputError(
      "Teksten er generisk eller en bankkode. Fortsæt uden at gemme en regel.",
    );
  const saved = await db.query(
    "insert into bank_rule(description,bank_msg) values ($1,$2) on conflict do nothing",
    [description, msg],
  );
  if (!saved.rowCount) throw new InputError("Reglen findes allerede.");
  await reconcileOpen(db);
}

export async function manualMatch(
  db: PoolClient,
  id: string,
  code: string,
  rule: string | null,
  action: MatchAction | "auto" = "auto",
  target: string | null = null,
) {
  await lock(db);
  const msg = code.trim().toLowerCase();
  const result = await db.query("select match_bank_payment($1,$2,null,false,$3,$4,$5) as matched", [
    id,
    msg,
    action,
    target,
    rule !== null,
  ]);
  if (!result.rows[0].matched) {
    const { rows } = await db.query(
      "select problem from bank_transaction where id=$1",
      [id],
    );
    throw new InputError(
      rows[0]?.problem ??
        "Kunne ikke matche. Kontrollér koden, eller bed om teknisk hjælp.",
    );
  }
  if (rule !== null && action !== "start_monthly") await remember(db, rule, msg);
}

export async function matchTransfers(
  db: PoolClient,
  id: string,
  transfers: string[],
) {
  await lock(db);
  const ids = [...new Set(transfers)];
  if (!ids.length || !ids.every((t) => /^[0-9a-f-]{36}$/.test(t)))
    throw new InputError("Vælg en eller flere overførsler.");
  const result = await db.query(
    "select match_bank_transfer($1,$2::uuid[]) as matched",
    [id, ids],
  );
  if (!result.rows[0].matched)
    throw new InputError(
      "Kunne ikke matche. Overførslerne er måske allerede afstemt.",
    );
}

export const qrDonor = "mobilepay-qr";

export async function matchQrPayments(
  db: PoolClient,
  id: string,
  payments: string[],
) {
  await lock(db);
  const ids = [...new Set(payments)];
  if (!ids.length || !ids.every((t) => /^[0-9a-f-]{36}$/.test(t)))
    throw new InputError("Vælg en eller flere betalinger.");
  const {
    rows: [row],
  } = await db.query(
    `select b.amount,e.total,e.found from bank_transaction b,
      (select coalesce(sum(d.amount),0) as total,count(*)::int as found from charge c join donation d on d.id=c.donation_id
        where c.id=any($2::uuid[]) and c.status='charged'
          and c.bank_transaction_id is null) e
    where b.id=$1 and (b.kind='mobilepay_qr' or b.kind='bank' and ${lostText("b")}) and b.matched_at is null for update of b`,
    [id, ids],
  );
  if (!row || row.found !== ids.length || !row.total)
    throw new InputError(
      "Kunne ikke matche. Posteringen eller betalingerne er måske allerede afstemt.",
    );
  if (row.total < row.amount)
    throw new InputError(
      "Betalingerne er mindre end udbetalingen. Vælg flere betalinger.",
    );
  await db.query(
    "update charge set bank_transaction_id=$1,received_at=(select booked from bank_transaction where id=$1) where id=any($2::uuid[])",
    [id, ids],
  );
  await db.query(
    "update bank_transaction set matched_at=now(),fee=$2,kind='mobilepay_qr',problem=null where id=$1",
    [id, row.total - row.amount],
  );
}

export function canIgnoreMatchingText(text: string) {
  const description = normalizeRule(text);
  return description.length >= 2 && !description.includes("*") &&
    !lostTexts.includes(description) && !/^d-[a-z0-9]{4}/.test(description);
}

export async function ignore(db: PoolClient, id: string) {
  await lock(db);
  const result = await db.query(
    "update bank_transaction set kind='ignored',matched_rule=null where id=$1 and kind='bank' and matched_at is null",
    [id],
  );
  if (!result.rowCount)
    throw new InputError("Posteringen er allerede afstemt eller ignoreret.");
}

export async function ignoreMatchingText(db: PoolClient, id: string, pattern: string) {
  await lock(db);
  const rule = normalizeRule(pattern);
  const { rows: [row] } = await db.query<{ description: string; matches: boolean }>(
    `select description, ${matchesIgnoreRule("description", "$2::text")} as matches
    from bank_transaction where id=$1 and kind='bank' and matched_at is null`,
    [id, rule],
  );
  if (!row) throw new InputError("Posteringen er allerede afstemt eller ignoreret.");
  if (!canIgnoreMatchingText(row.description))
    throw new InputError("Teksten kan ikke gemmes som en regel for fremtidige posteringer.");
  if (!row.matches) throw new InputError("Reglen skal matche teksten på denne postering.");
  await remember(db, rule, null);
}

export async function restore(db: PoolClient, id: string) {
  await lock(db);
  const result = await db.query(
    "update bank_transaction set kind='bank' where id=$1 and kind='ignored' and matched_rule is null and matched_at is null",
    [id],
  );
  if (!result.rowCount)
    throw new InputError(
      "Posteringen kan ikke genåbnes. Fjern reglen, hvis den er ignoreret af en regel.",
    );
}
