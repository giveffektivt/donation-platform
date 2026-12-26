import type { PoolClient } from "pg";
import { voucher } from "./accounting";
import {
  bankCode,
  bankText,
  lostText,
  matchesIgnoreRule,
  statement,
  openPayout,
  payoutDelay,
  qrDonor,
} from "./import";

export const pageSize = 25;
export type BankRule = {
  description: string;
  bank_msg: string | null;
  use_count: number;
  last_booked: string | null;
};
type Transaction = {
  id: string;
  description: string;
  day: string;
  amount: number;
  balance: number;
  kind: string;
  historical: boolean;
  matched_at: Date | null;
  sent_at: Date | null;
  problem: string | null;
  matched_rule: string | null;
  description_count: number | null;
  total: string;
  suggestions: Suggestion[] | null;
  transfers: TransferSuggestion[] | null;
  payouts: PayoutSuggestion[] | null;
  qr: QrSuggestion[] | null;
};
type QrSuggestion = {
  ids: string[];
  day: string;
  code: string;
  amount: number;
};
type PayoutSuggestion = { key: string; kind: string; paid: string };
type OpenPayout = { kind: string; paid: string; amount: number };
type Suggestion = {
  code: string;
  name: string;
  amount: number;
  reasons: string[];
};
type TransferSuggestion = {
  ids: string[];
  day: string;
  recipient: string;
  earmark: string;
  amount: number;
};
type Checks = {
  payouts: number;
  settlementMismatches: number;
  settlementMismatchRows: {
    id: string;
    day: string;
    kind: "clearhaus" | "mobilepay" | "mobilepay_qr";
    amount: number;
    fee: number | null;
    gross: number;
    difference: number | null;
  }[];
  transfers: number;
  unreceived: number;
  unfunded: number;
  unreceivedRows: {
    code: string;
    day: string;
    method: string;
    amount: number;
  }[];
  unfundedRows: { day: string; recipient: string; amount: number }[];
  legacy: number;
  earmarks: { earmark: string; expected: number; actual: number }[];
  donationEarmarkMismatches: number;
  donationEarmarkMismatchRows: {
    id: string;
    day: string;
    amount: string;
    earmarked: string;
    difference: string;
  }[];
};

const unmatchedPayouts = `from provider_payout p
  where not exists (select from bank_transaction s where s.settlement=p.key)
    and p.paid between (select min(booked) from bank_transaction where ${statement})
      and (select max(booked) from bank_transaction where ${statement})-${payoutDelay}`;

const unreceivedCharges = `from charge c join donation d on d.id=c.donation_id
  where c.status='charged' and c.received_at is null and not coalesce(d.gateway_metadata ? 'quickpay_legacy',false)
    and c.created_at::date < (select max(booked) from bank_transaction where ${statement})-${payoutDelay}`;

const unfundedTransfers = `from transfer t join charge_transfer ct on ct.transfer_id=t.id join charge c on c.id=ct.charge_id
  where c.received_at is null and t.created_at<=now() group by t.id`;

async function checks(db: PoolClient): Promise<Checks> {
  const {
    rows: [counts],
  } = await db.query(
    `select (select count(*)::int ${unmatchedPayouts}) as payouts,
      (select count(*)::int from transfer where bank_transaction_id is null
        and created_at::date < (select max(booked) from bank_transaction where ${statement})-${payoutDelay}) as transfers,
      (select count(*)::int ${unreceivedCharges}) as unreceived,
      (select count(*)::int from (select ${unfundedTransfers}) u) as unfunded,
      (select count(distinct d.id)::int from donation d join earmark e on e.donation_id=d.id
        where d.gateway_metadata ? 'quickpay_legacy' and e.recipient not in ('drift','medlemskab')) as legacy`,
  );
  const settlementMismatches = await db.query<Checks["settlementMismatchRows"][number] & { total: number }>(
    `select b.id,b.booked::text as day,b.kind,b.amount,b.fee,c.gross,
      c.gross-b.fee-b.amount as difference,count(*) over()::int as total
    from bank_transaction b
    cross join lateral (
      select coalesce(sum(d.amount),0) as gross from charge c join donation d on d.id=c.donation_id
      where c.bank_transaction_id=b.id and c.status='charged'
    ) c
    where b.kind in ('clearhaus','mobilepay','mobilepay_qr') and b.matched_at is not null
      and (b.fee is null or c.gross-b.fee<>b.amount)
    order by b.booked desc,b.id desc limit 100`,
  );
  const unreceived = await db.query(
    `select c.short_id as code,c.created_at::date::text as day,d.method::text,d.amount ${unreceivedCharges}
    order by c.created_at desc limit 100`,
  );
  const unfunded = await db.query(
    `select t.created_at::date::text as day,t.recipient::text,sum(ct.amount) as amount
    ${unfundedTransfers} order by t.created_at desc limit 100`,
  );
  const earmarks = await db.query(
    "select earmark::text,expected,actual from bank_earmark_check order by earmark",
  );
  const donationEarmarkMismatches = await db.query<Checks["donationEarmarkMismatchRows"][number] & { total: number }>(
    `select d.id,d.created_at::date::text as day,trim_scale(d.amount)::text as amount,
      trim_scale(coalesce(sum(e.amount),0))::text as earmarked,
      trim_scale(coalesce(sum(e.amount),0)-d.amount)::text as difference,count(*) over()::int as total
    from donation d left join earmark e on e.donation_id=d.id
    group by d.id
    having coalesce(sum(e.amount),0)<>d.amount
    order by d.created_at desc,d.id desc limit 100`,
  );
  return {
    ...counts,
    donationEarmarkMismatches: donationEarmarkMismatches.rows[0]?.total ?? 0,
    donationEarmarkMismatchRows: donationEarmarkMismatches.rows,
    settlementMismatches: settlementMismatches.rows[0]?.total ?? 0,
    settlementMismatchRows: settlementMismatches.rows,
    unreceivedRows: unreceived.rows,
    unfundedRows: unfunded.rows,
    earmarks: earmarks.rows,
  };
}

type OpenTransfer = {
  id: string;
  day: string;
  recipient: string;
  earmark: string;
  amount: number;
};

export async function dashboard(
  db: PoolClient,
  tab: string,
  page: number,
  query: string,
  detail: string,
) {
  const {
    rows: [budget],
  } = await db.query(`select *,booked::text as day from bank_budget`);
  const data = detail ? await voucher(db, detail) : null;
  const overview = tab === "oversigt" && !!budget;
  const expected = overview
    ? (
        await db.query<{ earmark: string; amount: number }>(
          `select earmark::text,dkk_total as amount from pending_by_receipt
          where received and earmark not in ('drift','medlemskab')`,
        )
      ).rows
    : [];
  const annualFees = overview
    ? (
        await db.query<{
          year: number;
          clearhaus: number;
          mobilepay: number;
          total: number;
        }>(`select extract(year from booked)::int as year,
          coalesce(sum(fee) filter (where kind='clearhaus'),0) as clearhaus,
          coalesce(sum(fee) filter (where kind in ('mobilepay','mobilepay_qr')),0) as mobilepay,
          sum(fee) as total
          from bank_transaction
          where kind in ('clearhaus','mobilepay','mobilepay_qr') and matched_at is not null and fee is not null
          group by 1 order by 1 desc`)
      ).rows
    : [];
  const control = overview ? await checks(db) : null;
  const rules =
    tab === "regler"
      ? (
          await db.query<BankRule>(`with rule_matches as (
            select r.description,b.booked
            from bank_rule r join bank_transaction b on ${bankText("b.description")}=r.description
            where r.bank_msg is not null and b.kind='bank' and b.amount>0 and b.matched_at is not null
              and exists (
                select from charge c join donation d on d.id=c.donation_id
                where c.bank_transaction_id=b.id and d.method='Bank transfer'
                  and d.gateway_metadata->>'bank_msg'=r.bank_msg
              )
            union all
            select r.description,b.booked
            from bank_rule r join bank_transaction b on ${matchesIgnoreRule("b.description", "r.description")}
            where r.bank_msg is null and b.kind='ignored'
          )
          select r.description,r.bank_msg,count(m.booked)::int as use_count,max(m.booked)::text as last_booked
          from bank_rule r left join rule_matches m on m.description=r.description
          group by r.description,r.bank_msg
          order by r.bank_msg is null,max(m.booked) desc nulls last,r.description`)
        ).rows
      : [];
  const pending = tab === "afstem";
  const transactions =
    !data && (pending || tab === "historik")
      ? (
          await db.query<Transaction>(
            `with items as (
    select b.*,booked::text as day,count(*) over () as total,
      case when $1 and b.kind='bank' and not ${lostText("b")}
        and ${bankCode("b.description")} is null then nullif(${bankText("b.description")},'') end as history_text
    from bank_transaction b
    where (not $1 or (b.kind<>'ignored' and b.matched_at is null))
      and ($2='' or b.description ilike '%' || $2 || '%' or b.amount::text like '%' || $2 || '%' or booked::text=$2
        or exists (select from charge c join donation d on d.id=c.donation_id where c.bank_transaction_id=b.id
          and (c.short_id=lower($2) or d.gateway_metadata->>'bank_msg'=lower($2))))
    order by ${pending ? "booked,id" : "booked desc,id desc"} limit $3 offset $4
  ),
  text_counts as (
    select ${bankText("h.description")} as history_text,count(*)::int as description_count
    from bank_transaction h where ${statement}
      and ${bankText("h.description")} in (select history_text from items where history_text is not null)
    group by 1
  ),
  bank_donations as materialized (
    select distinct on (d.gateway_metadata->>'bank_msg') d.gateway_metadata->>'bank_msg' as code,
      coalesce(p.name,p.email) as name,lower(trim(p.name)) as lname,d.amount,d.cancelled,d.frequency,
      d.created_at::date as created,last.paid
    from donation d join donor p on p.id=d.donor_id
    left join (select donation_id,max(created_at)::date as paid from charge where status='charged'
      and donation_id in (select id from donation where method='Bank transfer') group by donation_id) last on last.donation_id=d.id
    where d.method='Bank transfer' and d.gateway_metadata ? 'bank_msg'
    order by d.gateway_metadata->>'bank_msg',d.created_at desc
  ),
  nearby as materialized (
    select d.gateway_metadata->>'bank_msg' as code,c.created_at::date as day,d.amount,d.frequency,
      c.bank_transaction_id is null as unlinked
    from charge c join donation d on d.id=c.donation_id
    where c.status='charged' and d.method='Bank transfer' and d.gateway_metadata ? 'bank_msg'
      and c.created_at>=(select min(booked) from items)-40 and c.created_at<(select max(booked) from items)+4
  ),
  open_transfers as materialized (
    select t.id,t.recipient::text,t.earmark::text,t.created_at::date as day,coalesce(sum(ct.amount),0) as amount
    from transfer t left join charge_transfer ct on ct.transfer_id=t.id
    where t.created_at<=now() and t.bank_transaction_id is null group by t.id
  ) select i.*,h.description_count, case when $1 and i.kind='bank' and i.amount>0 then (
    select jsonb_agg(s) from (
      select code,name,amount,reasons from (
        select *, array_remove(array[
            case when existing is not null then 'betaling registreret '||to_char(existing,'DD.MM.YYYY') end,
            case when named then 'navnet står i teksten' end,
            case when near_code then 'koden ligner' end,
            case when expected then 'månedlig betaling forventet' end,
            case when awaiting then 'ny donation uden betaling' end,
            case when amount=i.amount then 'samme beløb' end], null) as reasons,
          6*(existing is not null)::int + 4*named::int + 4*near_code::int + 3*expected::int + 3*awaiting::int
            + (amount=i.amount)::int as score
        from (
          select b.code,b.name,case when n.existing is not null then i.amount else b.amount end as amount,b.cancelled,n.existing,
            coalesce(length(b.lname)>3 and position(b.lname in lower(i.description))>0,false) as named,
            coalesce(token is not null and one_edit_apart(token,substring(b.code from 3)),false) as near_code,
            coalesce(n.recent,false) as expected,
            b.frequency='once' and b.paid is null and b.created between i.booked-30 and i.booked as awaiting
          from bank_donations b
          left join (
            select code,max(day) filter (where unlinked and amount=i.amount and day between i.booked-3 and i.booked+3) as existing,
              bool_or(frequency='monthly' and day between i.booked-40 and i.booked-20) as recent
            from nearby group by code
          ) n on n.code=b.code,
            (select substring(lower(i.description) from '(?:^|[^a-z0-9])d[- ]?([a-z0-9]{3,5})(?:[^a-z0-9]|$)') as token) t
        ) latest
      ) choices where score>1 or (score=1 and not cancelled)
      order by score desc,cancelled,abs(amount-i.amount),code limit 10
    ) s
  ) end as suggestions,
  case when $1 and i.kind='bank' and i.amount<0 then (
    select jsonb_agg(g) from (
      select array[id] as ids,day::text,recipient,earmark,amount from open_transfers
      where day between i.booked-14 and i.booked+3
      order by abs(day-i.booked),recipient,earmark,amount limit 20
    ) g
  ) end as transfers,
  case when $1 and i.kind in ('bank','clearhaus') and i.amount>0 then (
    select jsonb_agg(p order by p.paid desc) from (
      select key,kind,paid::text from provider_payout p where ${openPayout("i")}
        and (i.kind='bank' or p.kind=i.kind)
    ) p
  ) end as payouts,
  case when $1 and (i.kind='mobilepay_qr' or i.kind='bank' and i.amount>0 and ${lostText("i")}) then (
    select jsonb_agg(q) from (
      select array[c.id] as ids,c.created_at::date::text as day,c.short_id as code,d.amount
      from charge c join donation d on d.id=c.donation_id join donor p on p.id=d.donor_id
      where p.email='${qrDonor}' and c.status='charged'
        and c.bank_transaction_id is null
        and c.created_at::date between i.booked-30 and i.booked
      order by c.created_at desc,c.short_id limit 50
    ) q
  ) end as qr from items i left join text_counts h using (history_text)
  order by ${pending ? "i.booked,i.id" : "i.booked desc,i.id desc"}`,
            [pending, query, pageSize, (page - 1) * pageSize],
          )
        ).rows
      : [];
  const transfers = pending
    ? (
        await db.query<OpenTransfer>(
          `select t.id,t.created_at::date::text as day,t.recipient::text,t.earmark::text,coalesce(sum(ct.amount),0) as amount
          from transfer t left join charge_transfer ct on ct.transfer_id=t.id where t.bank_transaction_id is null and t.created_at<=now()
          group by t.id order by 2 desc,3,4 limit 50`,
        )
      ).rows
    : [];
  const payouts = pending
    ? (
        await db.query<OpenPayout>(
          `select kind,paid::text,amount ${unmatchedPayouts} order by paid desc limit 50`,
        )
      ).rows
    : [];
  const pages = Math.max(
    1,
    Math.ceil(Number(transactions[0]?.total ?? 0) / pageSize),
  );
  return {
    budget,
    rules,
    transactions,
    data,
    transfers,
    payouts,
    pages,
    expected,
    annualFees,
    checks: control,
  };
}
