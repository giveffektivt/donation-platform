import type { PoolClient } from "pg";

type Rate = { date: string; rate: string };
type InTransaction = <T>(fn: (db: PoolClient) => Promise<T>) => Promise<T>;

async function lookupEcbRate(day: string): Promise<Rate | null> {
  const start = new Date(Date.parse(day) - 7 * 86400000).toISOString().slice(0, 10);
  const url = new URL("https://data-api.ecb.europa.eu/service/data/EXR/D.USD+DKK.EUR.SP00.A");
  url.search = new URLSearchParams({ startPeriod: start, endPeriod: day, format: "csvdata" }).toString();
  const response = await fetch(url, { signal: AbortSignal.timeout(8000), cache: "no-store" });
  if (!response.ok) return null;

  const [header, ...lines] = (await response.text()).trim().split(/\r?\n/).map((row) => row.split(","));
  const time = header.indexOf("TIME_PERIOD"), code = header.indexOf("CURRENCY"), observation = header.indexOf("OBS_VALUE");
  const samples = new Map<string, Partial<Record<"DKK" | "USD", number>>>();
  for (const line of lines) {
    const date = line[time], currency = line[code], value = Number(line[observation]);
    if (!date || date < start || date > day || (currency !== "DKK" && currency !== "USD") || !Number.isFinite(value) || value <= 0) continue;
    const sample = samples.get(date) ?? {};
    sample[currency] = value;
    samples.set(date, sample);
  }
  for (const date of [...samples.keys()].sort().reverse()) {
    const { DKK, USD } = samples.get(date)!;
    if (DKK && USD) return { date, rate: (DKK / USD).toFixed(8) };
  }
  return null;
}

export async function fillMissingTransferHistoryRates(inTransaction: InTransaction, lookup = lookupEcbRate) {
  const { rows } = await inTransaction((db) => db.query<{ day: string; today: boolean }>(`select distinct b.booked::text as day, b.booked = current_date as today
    from transfer t join bank_transaction b on b.id = t.bank_transaction_id and b.matched_at is not null
    left join transfer_history_member m on m.transfer_id = t.id
    left join transfer_history h on h.id = m.history_id
    left join transfer_history_ecb_rate fx on fx.booked_on = b.booked
    where t.created_at::date <> date '9999-12-31' and coalesce(t.exchange_rate, h.exchange_rate, fx.rate) is null
      and b.booked between date '1999-01-04' and current_date order by day limit 8`));
  const rates = await Promise.allSettled(rows.map(({ day }) => lookup(day)));
  const observations = rows.flatMap(({ day, today }, i) => {
    const result = rates[i];
    if (result.status !== "fulfilled" || !result.value || (today && result.value.date !== day)) return [];
    return [{ booked_on: day, observed_on: result.value.date, rate: result.value.rate }];
  });
  if (rows.some(({ day, today }) => !today && !observations.some((rate) => rate.booked_on === day))) {
    console.warn("ECB reference rates were unavailable for some transfer dates; will retry on the next scheduled run.");
  }
  await inTransaction(async (db) => {
    if (observations.length) {
      await db.query(`insert into transfer_history_ecb_rate (booked_on, observed_on, rate)
        select booked_on, observed_on, rate from jsonb_to_recordset($1::jsonb) as fx(booked_on date, observed_on date, rate numeric)
        on conflict (booked_on) do nothing`, [JSON.stringify(observations)]);
    }
    await db.query(`with available as (
      select t.id, coalesce(h.exchange_rate, fx.rate) as rate
      from transfer t join bank_transaction b on b.id = t.bank_transaction_id and b.matched_at is not null
      left join transfer_history_member m on m.transfer_id = t.id
      left join transfer_history h on h.id = m.history_id
      left join transfer_history_ecb_rate fx on fx.booked_on = b.booked
      where t.created_at::date <> date '9999-12-31' and t.exchange_rate is null
        and (t.unit_cost_external > 0 or t.life_cost_external > 0)
    ) update transfer t set exchange_rate = available.rate from available
      where t.id = available.id and t.exchange_rate is null and available.rate is not null`);
  });
}
