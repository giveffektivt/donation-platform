import { dbExecuteInTransaction } from "src/db/client";
import type { PoolClient } from "pg";
import {
  InputError,
  donorCharge,
  lostText,
  openPayout,
  payoutDelay,
} from "./import";

type Kind = "mobilepay" | "clearhaus";
type Payout = {
  id: string;
  kind: Kind;
  booked: string;
  description: string;
  cents: number;
  key?: string | null;
};
type ProviderPayout = {
  key: string;
  kind: Kind;
  paid: string;
  cents: number;
  reference: string | null;
};
type Settlement = {
  key: string;
  fee: number;
  paid?: string;
  captures: { reference: string; cents: number; day?: string }[];
};

function check(
  ok: unknown,
  message = "Afregningen stemmer ikke med bankposteringen.",
  details?: string[],
): asserts ok {
  if (!ok) throw new InputError(message, details);
}

const kr = (cents: number) =>
  `${(cents / 100).toLocaleString("da-DK", { minimumFractionDigits: 2 })} kr`;

type Candidate = {
  status: string;
  gateway: string;
  cents: number;
  bank_transaction_id: string | null;
};

function explain(cents: number, found: Candidate[]) {
  if (!found.length) return "findes ikke i databasen";
  if (found.length > 1) return `passer på ${found.length} betalinger`;
  const [c] = found;
  return (
    [
      c.status !== "charged" && `har status ${c.status}`,
      !["Quickpay", "Scanpay"].includes(c.gateway) &&
        `er registreret med ${c.gateway}`,
      c.bank_transaction_id &&
        `er allerede knyttet til bankpostering #${c.bank_transaction_id}`,
      c.cents !== cents && `donationen er på ${kr(c.cents)}`,
    ]
      .filter(Boolean)
      .join(", ") || "ukendt årsag"
  );
}

const sameReference = `(c.short_id=r.reference or c.gateway_metadata->>'quickpay_id'=r.reference
  or c.gateway_metadata->>'duplicate_of'=r.reference)`;

type CaptureKey = Pick<Settlement["captures"][number], "reference" | "cents">;
const captureKey = ({ reference, cents }: CaptureKey) => `${reference}\n${cents}`;

function captureGroups(captures: Settlement["captures"]) {
  const groups = new Map<string, CaptureKey & { count: number; days: Set<string> }>();
  for (const capture of captures) {
    const key = captureKey(capture);
    const group = groups.get(key) ?? {
      reference: capture.reference,
      cents: capture.cents,
      count: 0,
      days: new Set<string>(),
    };
    group.count++;
    if (capture.day) group.days.add(capture.day);
    groups.set(key, group);
  }
  return [...groups.values()];
}

async function referenceMatches(
  db: PoolClient,
  captures: CaptureKey[],
) {
  const { rows } = await db.query<{ id: string; reference: string; cents: number }>(
    `with captures as (select * from jsonb_to_recordset($1) as r(reference text,cents bigint))
    select c.id,r.reference,r.cents::float8 as cents from captures r join charge c on ${sameReference}
    join donation d on d.id=c.donation_id where c.status='charged' and d.gateway in ('Quickpay','Scanpay')
    and c.received_at is null and d.amount*100=r.cents for update of c`,
    [JSON.stringify(captures)],
  );
  return rows;
}

export async function receive(
  db: PoolClient,
  row: Payout,
  s: Settlement,
) {
  const { fee, captures } = s;
  const captured = captures.reduce((sum, c) => sum + c.cents, 0);
  const invalid = captures.filter(
    (c) => !c.reference || !Number.isSafeInteger(c.cents) || c.cents <= 0,
  ).length;
  check(
    Number.isSafeInteger(fee) &&
      fee >= 0 &&
      !invalid &&
      captures.length > 0 &&
      captured - fee === row.cents,
    undefined,
    [
      `${captures.length} betalinger på i alt ${kr(captured)} minus gebyr ${kr(fee)} giver ${kr(captured - fee)}, bankposteringen er ${kr(row.cents)}.`,
      ...(invalid
        ? [`${invalid} betalinger mangler reference eller beløb.`]
        : []),
    ],
  );
  const bank = await db.query(
    `select id from bank_transaction where id=$1 and kind in ($2,'bank') and amount*100=$3 and booked=$4 and description=$5 and matched_at is null for update`,
    [row.id, row.kind, row.cents, row.booked, row.description],
  );
  if (!bank.rowCount) return false;
  const taken = await db.query(
    "select id from bank_transaction where settlement=$1",
    [s.key],
  );
  check(
    !taken.rowCount,
    "Udbetalingen er allerede knyttet til en anden bankpostering.",
    taken.rowCount ? [`Bankpostering #${taken.rows[0].id}.`] : undefined,
  );
  const groups = captureGroups(captures);
  const found = await referenceMatches(db, groups);
  const matches = new Map<string, number>();
  for (const charge of found) {
    const key = captureKey(charge);
    matches.set(key, (matches.get(key) ?? 0) + 1);
  }
  const rest = groups.filter((g) => matches.get(captureKey(g)) !== g.count);
  if (rest.length) {
    const { rows } = await db.query<{
      reference: string;
      cents: number;
      found: Candidate[];
    }>(
      `with captures as (select * from jsonb_to_recordset($1) as r(reference text,cents bigint))
      select r.reference,r.cents::float8 as cents,coalesce(jsonb_agg(jsonb_build_object('status',c.status,'gateway',d.gateway,
        'cents',d.amount*100,'bank_transaction_id',c.bank_transaction_id::text)) filter (where c.id is not null),'[]') as found
      from captures r left join charge c on ${sameReference}
      left join donation d on d.id=c.donation_id
      group by r.reference,r.cents order by r.reference`,
      [JSON.stringify(rest)],
    );
    const candidates = new Map(rows.map((r) => [captureKey(r), r.found]));
    const counts = new Map<string, number>();
    const problems = rest.map((g) => {
      const key = captureKey(g);
      const fits = matches.get(key) ?? 0;
      const reason = fits && g.count > 1
        ? `optræder ${g.count} gange, men passer ${fits < g.count ? "kun " : ""}på ${fits} betaling(er)`
        : explain(g.cents, candidates.get(key) ?? []);
      counts.set(reason, (counts.get(reason) ?? 0) + g.count);
      const date = g.days.size ? [...g.days].join(", ") + " · " : "";
      return `${date}${g.reference} · ${kr(g.cents)}: ${reason}`;
    });
    throw new InputError(
      `${rest.reduce((n, g) => n + g.count, 0)} af ${captures.length} betalinger kunne ikke matches.`,
      [...[...counts].map(([reason, n]) => `${n} × ${reason}`), "", ...problems],
    );
  }
  const assigned = found.map((r) => r.id);
  check(
    new Set(assigned).size === assigned.length,
    "Den samme betaling passer på flere betalinger i afregningen.",
  );
  await db.query(
    `update charge set bank_transaction_id=$1,received_at=$2::date where id=any($3::uuid[])`,
    [row.id, row.booked, assigned],
  );
  await db.query(
    `update bank_transaction set matched_at=now(),fee=$2::numeric/100,settlement=$3,kind=$4,problem=null where id=$1`,
    [row.id, fee, s.key, row.kind],
  );
  return true;
}

export class RateLimited extends InputError {
  constructor(readonly until: Date) {
    super(
      `Betalingsudbyderen beder om en pause. Prøv igen kl. ${until.toLocaleTimeString(
        "da-DK",
        { timeZone: "Europe/Copenhagen", hour: "2-digit", minute: "2-digit" },
      )}.`,
    );
  }
}

function retryAfter(value: string | null) {
  const seconds = Number(value);
  const at =
    value && Number.isFinite(seconds)
      ? Date.now() + seconds * 1000
      : Date.parse(value ?? "");
  return new Date(Number.isFinite(at) ? at : Date.now() + 60000);
}

async function request(
  url: string,
  headers: Record<string, string>,
  body?: string,
) {
  for (let attempt = 0; ; attempt++) {
    await new Promise((r) => setTimeout(r, 100));
    const res = await fetch(url, {
      headers,
      body,
      method: body === undefined ? "GET" : "POST",
      cache: "no-store",
      redirect: "error",
      signal: AbortSignal.timeout(20000),
    });
    if (res.status === 429) {
      const until = retryAfter(res.headers.get("Retry-After"));
      if (attempt > 0 || until.getTime() - Date.now() > 5000)
        throw new RateLimited(until);
      await new Promise((r) => setTimeout(r, until.getTime() - Date.now()));
      continue;
    }
    if (res.status >= 500 && attempt < 3) {
      await new Promise((r) => setTimeout(r, 2 ** attempt * 1000));
      continue;
    }
    check(res.ok, `Betalingsudbyderen svarede med HTTP ${res.status}.`);
    return res.json();
  }
}

function providerRequests(authorize: () => Promise<Record<string, string>>) {
  let auth: ReturnType<typeof authorize> | undefined;
  return async (url: string) => request(url, await (auth ??= authorize()));
}

export async function clearhaus() {
  const {
    CLEARHAUS_BASEURL: base,
    CLEARHAUS_CLIENT_ID: id,
    CLEARHAUS_CLIENT_SECRET: secret,
    CLEARHAUS_MERCHANT_ID: merchant,
  } = process.env;
  check(base && id && secret && merchant, "Clearhaus er ikke konfigureret.");
  const get = providerRequests(async () => {
    const auth = await request(
      `${base}/oauth/token`,
      {
        Authorization:
          "Basic " + Buffer.from(`${id}:${secret}`).toString("base64"),
        "Content-Type": "application/x-www-form-urlencoded",
      },
      new URLSearchParams({
        audience: base,
        grant_type: "client_credentials",
      }).toString(),
    );
    return { Authorization: `Bearer ${auth.access_token}` };
  });
  async function pages(path: string, rel: string) {
    const result = [];
    const seen = new Set<string>();
    while (path) {
      const url = new URL(path.split("{")[0], base);
      check(url.origin === new URL(base!).origin && !seen.has(url.href));
      seen.add(url.href);
      const page = await get(url.href);
      result.push(...(page._embedded?.[rel] ?? []));
      path = page._links?.next?.href;
    }
    return result;
  }
  type ClearhausSettlement = Awaited<ReturnType<typeof request>>;
  const valid = (s: ClearhausSettlement) =>
    String(s._embedded?.["ch:account"]?.merchant_id) === merchant &&
    s.currency === "DKK" &&
    s.settled &&
    s.payout?.amount > 0 &&
    !s.payout.cancelled_date;
  const key = (s: ClearhausSettlement) => `clearhaus:${s._links.self.href}`;
  let list: Promise<ClearhausSettlement[]> | undefined;
  const settlements = () =>
    (list ??= pages(`${base}/settlements`, "ch:settlements").then((all) =>
      all.filter(valid),
    ));
  const paid = (s: ClearhausSettlement) => String(s.payout.date).slice(0, 10);
  const payouts = async (): Promise<ProviderPayout[]> =>
    (await settlements()).map((s) => ({
      key: key(s),
      kind: "clearhaus",
      paid: paid(s),
      cents: s.payout.amount,
      reference: null,
    }));
  async function settlement(rowKey: string) {
    const url = new URL(rowKey.slice("clearhaus:".length));
    check(url.origin === new URL(base!).origin);
    const s = await get(url.href);
    return valid(s) && key(s) === rowKey ? [s] : [];
  }
  const resolve = async (row: Payout): Promise<Settlement> => {
    const available = row.key ? await settlement(row.key) : await settlements();
    const candidates = available.filter((s) => {
      const delay = Date.parse(row.booked) - Date.parse(paid(s));
      return s.payout.amount === row.cents && delay >= 0 && delay <= payoutDelay * 86400000;
    });
    check(
      candidates.length === 1,
      "Ingen entydig afregning hos Clearhaus på dato og beløb.",
      [
        candidates.length
          ? `Afregninger på ${kr(row.cents)}: ${candidates.map(paid).join(", ")}.`
          : `Ingen afregning på ${kr(row.cents)} er udbetalt inden for ${payoutDelay} dage før bogføringsdatoen.`,
      ],
    );
    const [s] = candidates;
    const transactions = await pages(
      s._links["ch:transactions"].href,
      "ch:transactions",
    );
    const captures = transactions
      .filter((t) => t.type === "capture")
      .map((t) => ({
        reference: t.reference,
        cents: t.currency === "DKK" ? t.amount : null,
        day: t.processed_at
          ? new Date(t.processed_at).toLocaleDateString("sv-SE", {
              timeZone: "Europe/Copenhagen",
            })
          : undefined,
      }));
    const other = [
      ...new Set(
        transactions
          .map((t) => t.type)
          .filter((t) => ["refund", "credit", "debit"].includes(t)),
      ),
    ];
    const problems = [
      s.summary.net !== row.cents &&
        `Afregningens nettobeløb er ${kr(s.summary.net)}, bankposteringen er ${kr(row.cents)}.`,
      !Number.isSafeInteger(s.summary.fees) && "Afregningen mangler gebyrer.",
      s.summary.refunds && `Refunderinger: ${kr(s.summary.refunds)}.`,
      s.summary.chargebacks && `Chargebacks: ${kr(s.summary.chargebacks)}.`,
      s.summary.credits && `Krediteringer: ${kr(s.summary.credits)}.`,
      s.summary.other_postings &&
        `Andre posteringer: ${kr(s.summary.other_postings)}.`,
      s.reserve?.amount && `Reserve: ${kr(s.reserve.amount)}.`,
      other.length > 0 && `Uventede transaktionstyper: ${other.join(", ")}.`,
    ].filter((l): l is string => !!l);
    check(!problems.length, undefined, problems);
    return { key: key(s), paid: paid(s), fee: -s.summary.fees, captures };
  };
  return { resolve, payouts };
}

type Entry = {
  entryType: string;
  amount: number;
  reference: string;
  pspReference: string;
  balanceBefore: number;
  balanceAfter: number;
  ledgerDate: string;
};
export async function mobilepay() {
  const {
    MOBILEPAY_BASEURL: base,
    MOBILEPAY_CLIENT_ID: client_id,
    MOBILEPAY_CLIENT_SECRET: client_secret,
    MOBILEPAY_LEDGER_ID: ledger,
    MOBILEPAY_SUBSCRIPTION_KEY: key,
  } = process.env;
  check(base && client_id && client_secret, "MobilePay er ikke konfigureret.");
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
  };
  if (key) headers["Ocp-Apim-Subscription-Key"] = key;
  const get = providerRequests(async () => {
    const auth = await request(
      `${base}/accesstoken/get`,
      { ...headers, client_id, client_secret },
      "",
    );
    return { ...headers, Authorization: `Bearer ${auth.access_token}` };
  });
  const valid: string[] = [];
  let after = "";
  do {
    const page = await get(
      `${base}/settlement/v1/ledgers${after ? "?cursor=" + encodeURIComponent(after) : ""}`,
    );
    for (const l of page.items) {
      if (l.currency === "DKK" && (!ledger || String(l.ledgerId) === ledger))
        valid.push(String(l.ledgerId));
    }
    check(!page.cursor || after !== page.cursor);
    after = page.cursor;
  } while (after);
  check(valid.length === 1, "Vælg en entydig DKK-konto hos MobilePay.");
  const entries: Entry[] = [];
  let cursor = "";
  for (;;) {
    const page = await get(
      `${base}/report/v2/ledgers/${valid[0]}/funds/feed${cursor ? "?cursor=" + encodeURIComponent(cursor) : ""}`,
    );
    const items: Entry[] = page.items ?? [];
    entries.push(...items);
    if (!items.length || page.hasMore === false || !page.cursor) break;
    check(page.cursor !== cursor);
    cursor = page.cursor;
  }
  const days = new Map<string, Entry[]>();
  for (const e of entries)
    days.set(e.ledgerDate, [...(days.get(e.ledgerDate) ?? []), e]);
  const scheduled = entries
    .filter((e) => e.entryType === "payout-scheduled" && e.pspReference)
    .sort((a, b) => a.ledgerDate.localeCompare(b.ledgerDate));
  const payoutKey = (e: Entry) => `mobilepay:${e.pspReference}`;
  const payouts: ProviderPayout[] = scheduled.map((e) => ({
    key: payoutKey(e),
    kind: "mobilepay",
    paid: e.ledgerDate,
    cents: -e.amount,
    reference: e.reference,
  }));
  function settle(row: Payout, entries: Entry[], payout: Entry): Settlement {
    const payouts = entries.filter((e) => e.entryType === "payout-scheduled");
    const unexpected = [
      ...new Set(
        entries
          .map((e) => e.entryType)
          .filter(
            (t) =>
              !["payout-scheduled", "fees-retained", "capture"].includes(t),
          ),
      ),
    ];
    const problems = [
      payouts.length !== 1 &&
        `Dagen har ${payouts.length} udbetalinger, forventet 1.`,
      payout.amount !== -row.cents &&
        `Udbetalingen er på ${kr(-payout.amount)}, bankposteringen er ${kr(row.cents)}.`,
      entries[0].balanceBefore !== 0 &&
        `Dagen starter med saldo ${kr(entries[0].balanceBefore)}, forventet 0 kr.`,
      payout.balanceAfter !== 0 &&
        `Saldoen efter udbetalingen er ${kr(payout.balanceAfter)}, forventet 0 kr.`,
      entries.at(-1) !== payout &&
        "Udbetalingen er ikke dagens sidste postering.",
      unexpected.length > 0 &&
        `Uventede posteringstyper: ${unexpected.join(", ")}.`,
    ].filter((l): l is string => !!l);
    check(!problems.length, undefined, [
      `Fundet i MobilePays dagsregnskab for ${payout.ledgerDate}.`,
      ...problems,
    ]);
    const fee = entries
      .filter((e) => e.entryType === "fees-retained")
      .reduce((n, e) => n - e.amount, 0);
    const captures = entries
      .filter((e) => e.entryType === "capture")
      .map((e) => ({
        reference: e.reference?.replace(/^t_(?=\d+$)/, ""),
        cents: e.amount,
      }));
    return { key: payoutKey(payout), fee, captures };
  }
  const resolve = async (row: Payout): Promise<Settlement> => {
    const from = new Date(Date.parse(row.booked) - payoutDelay * 86400000)
      .toISOString()
      .slice(0, 10);
    const window = scheduled.filter(
      (e) => e.ledgerDate >= from && e.ledgerDate <= row.booked,
    );
    const candidates = row.key
      ? scheduled.filter((e) => payoutKey(e) === row.key)
      : window.filter((e) => e.reference === row.description);
    check(candidates.length, "Bankreferencen blev ikke fundet hos MobilePay.", [
      window.length
        ? `MobilePay har disse udbetalinger i de ${payoutDelay + 1} dage: ${window.map((e) => e.reference).join(", ")}.`
        : `MobilePay har ingen udbetalinger i de ${payoutDelay + 1} dage.`,
    ]);
    check(
      candidates.length === 1,
      "Bankreferencen passer på flere udbetalinger hos MobilePay.",
    );
    const [payout] = candidates;
    return settle(row, days.get(payout.ledgerDate)!, payout);
  };
  return { resolve, payouts };
}

type Scope = { id?: string; untried?: boolean; key?: string };
let running: { scope: Scope; result: Promise<string[]> } | null = null;

export async function reconcileProviders(scope: Scope = {}) {
  if (running && !scope.id && !running.scope.id &&
      !!scope.untried === !!running.scope.untried) return running.result;
  while (running) await running.result;
  const result = reconcile(scope).finally(() => {
    running = null;
  });
  running = { scope, result };
  return result;
}

async function savePayouts(payouts: ProviderPayout[]) {
  await dbExecuteInTransaction((db) =>
    db.query(
      `insert into provider_payout(key,kind,paid,amount,reference)
      select key,kind,paid,cents/100.0,reference from jsonb_to_recordset($1) as r(key text,kind text,paid date,cents bigint,reference text)
      on conflict (key) do update set paid=excluded.paid,amount=excluded.amount,reference=excluded.reference`,
      [JSON.stringify([...new Map(payouts.map((p) => [p.key, p])).values()])],
    ),
  );
}

function payoutClients() {
  let cards: ReturnType<typeof clearhaus> | undefined;
  let wallets: ReturnType<typeof mobilepay> | undefined;
  return (kind: Kind) => kind === "mobilepay"
    ? (wallets ??= mobilepay())
    : (cards ??= clearhaus());
}

function pendingPayouts({ id, untried, key }: Scope) {
  return dbExecuteInTransaction(
    async (db) =>
      (
        await db.query<Payout>(
          `select b.id,b.kind,b.booked::text,b.description,(b.amount*100)::float8 as cents,
      coalesce(p.key,(select min(q.key) from provider_payout q where b.kind='clearhaus' and q.kind='clearhaus'
        and q.amount=b.amount and q.paid between b.booked-${payoutDelay} and b.booked
        and not exists (select from bank_transaction s where s.settlement=q.key) having count(*)=1)) as key
    from bank_transaction b
    left join provider_payout p on b.kind='mobilepay' and p.kind='mobilepay' and p.reference=b.description
      and p.amount=b.amount and p.paid between b.booked-${payoutDelay} and b.booked
    where b.kind in ('clearhaus','mobilepay') and b.matched_at is null and ($1::bigint is null or b.id=$1)
      and (not $2 or b.problem is null) and $3::text is null
    union all
    select b.id,p.kind,b.booked::text,b.description,(b.amount*100)::float8,p.key
    from bank_transaction b join provider_payout p on ${openPayout("b")}
    where b.kind in ('bank','clearhaus') and b.matched_at is null and b.amount>0 and ($1::bigint is null or b.id=$1)
      and (p.key=$3 and (b.kind='bank' or p.kind=b.kind)
        or $3::text is null and b.kind='bank' and ${lostText("b")} and (not $2 or b.problem is null)
        and (select count(*) from provider_payout p where ${openPayout("b")})=1
        and not exists (select from charge c join donation s on s.id=c.donation_id where ${donorCharge("b")}))
    order by booked,id`,
          [id, !!untried, key ?? null],
        )
      ).rows,
  );
}

async function checkClearhausBankCandidates(db: PoolClient, row: Payout, paid: string) {
  const { rows } = await db.query<{ id: string; booked: string }>(
    `select b.id,b.booked::text from bank_transaction b
    where b.id<>$1 and b.matched_at is null and b.amount*100=$2
      and b.booked between $3::date and $3::date+${payoutDelay}
      and (b.kind='clearhaus' or b.kind='bank' and ${lostText("b")}
        and not exists (select from charge c join donation s on s.id=c.donation_id where ${donorCharge("b")}))
    order by b.booked,b.id`,
    [row.id, row.cents, paid],
  );
  check(
    !rows.length,
    "Clearhaus-udbetalingen passer på flere bankposteringer.",
    [
      `Udbetaling fra ${paid} på ${kr(row.cents)}.`,
      `Bankpostering #${row.id} · ${row.booked}`,
      ...rows.map((r) => `Bankpostering #${r.id} · ${r.booked}`),
    ],
  );
}

async function reconcile(scope: Scope) {
  const { id } = scope;
  const warnings: string[] = [];
  const client = payoutClients();
  if (!id) {
    await Promise.all((["clearhaus", "mobilepay"] as const).map(async (kind) => {
      try {
        const { payouts } = await client(kind);
        await savePayouts(typeof payouts === "function" ? await payouts() : payouts);
      } catch (e) {
        console.error(`${kind} payout sync failed`, e);
        warnings.push(`Udbetalinger fra ${kind} kunne ikke hentes: ${e instanceof Error ? e.message : String(e)}`);
      }
    }));
  }
  const rows = await pendingPayouts(scope);
  for (const kind of ["clearhaus", "mobilepay"] as const) {
    let paused = false;
    for (const row of rows.filter((r) => r.kind === kind)) {
      if (paused) break;
      try {
        const settlement = await (await client(kind)).resolve(row);
        await dbExecuteInTransaction(async (db) => {
          if (!scope.key && kind === "clearhaus" && settlement.paid)
            await checkClearhausBankCandidates(db, row, settlement.paid);
          await receive(db, row, settlement);
        });
      } catch (e) {
        if (e instanceof RateLimited) {
          if (id) throw e;
          paused = true;
          warnings.push(
            `${kind === "mobilepay" ? "MobilePay" : "Clearhaus"}: ${e.message}`,
          );
          continue;
        }
        if (!(e instanceof InputError))
          console.error(`Bank reconciliation failed for #${row.id}`, e);
        const reason = [
          e instanceof InputError
            ? e.message
            : "Afregningen kunne ikke hentes eller kontrolleres.",
          ...(e instanceof InputError
            ? ((e.details as string[] | undefined) ?? [])
            : [(e as Error)?.message]),
        ].join("\n");
        await dbExecuteInTransaction((db) =>
          db.query(
            "update bank_transaction set problem=$2 where id=$1 and matched_at is null",
            [row.id, reason],
          ),
        );
      }
    }
  }
  return warnings;
}
