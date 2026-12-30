import { randomUUID } from "node:crypto";
import { getTransferDetails, saveTransferDetails } from "src/admin/transfer-history";
import { fillMissingTransferHistoryRates } from "src/admin/transfer-history-rates";
import type { PoolClient } from "pg";
import { dbBeginTransaction, dbClient, dbRelease, dbRollbackTransaction } from "src/db/client";
import { expect, test, vi } from "vitest";

function form(fields: Record<string, string>) {
  const data = new FormData();
  for (const [field, value] of Object.entries(fields)) data.set(field, value);
  return data;
}

async function details(db: PoolClient, id: string) {
  return (await getTransferDetails(db)).find((item) => item.id === id)!;
}

test("Editing transfer costs changes calculated impact but cannot override allocation or bank data", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [donation] } = await db.query(`select id from register_donation(
      p_amount => 1000, p_frequency => 'monthly', p_gateway => 'Bank transfer', p_method => 'Bank transfer',
      p_tax_deductible => false, p_earmarks => '[{"recipient":"andet","amount":1000}]'::jsonb, p_email => $1
    )`, [`history-${randomUUID()}@example.com`]);
    const { rows: charges } = await db.query(`insert into charge (donation_id, status) values ($1, 'charged'), ($1, 'charged') returning id`, [donation.id]);
    const { rows: [transfer, template] } = await db.query(`insert into transfer (recipient, earmark, unit, exchange_rate, unit_cost_external, created_at)
      values ('Evidence Action', 'andet', 'Vand', 8, 5, '2024-02-08'),
        ('Evidence Action', 'andet', 'Vand', 8, 5, '9999-12-31') returning id`);
    const id = transfer.id;
    await db.query(`insert into charge_transfer (charge_id, transfer_id, donation_id, earmark, amount)
      values ($1, $2, $3, 'andet', 400), ($4, $2, $3, 'andet', 600)`,
      [charges[0].id, id, donation.id, charges[1].id]);

    expect(await details(db, id)).toMatchObject({ amount: 1000, booked_on: null, bank_message: null });
    const eligible = await getTransferDetails(db);
    expect(eligible.map((item) => item.id)).not.toContain(template.id);
    const { version } = eligible.find((item) => item.id === id)!;
    await expect(saveTransferDetails(db, form({ recipient: "Fiktiv", amount_dkk: "2" }))).rejects.toThrow("registreret overførsel");
    await expect(saveTransferDetails(db, form({ id: template.id }))).rejects.toThrow("registreret overførsel");

    const costNotes = "[Beregning](https://example.org/cost#estimate)";
    await saveTransferDetails(db, form({ id, version, recipient: "Fiktiv", amount_dkk: "2", sent_on: "2000-01-01",
      message_internal: "Ikke fra banken", exchange_rate: "10", unit: "Vand", unit_cost_external: "2,5", unit_cost_conversion: "2",
      life_cost_external: "125", unit_cost_notes: costNotes, receipt: "**Kvittering**\n[PDF](https://example.org/receipt)",
      allocation_receipt: "Fordeling\n[Bilag](https://example.org/allocation)", message_recipient: "Modtager\r\n  reference",
    }));
    const { rows: [bank] } = await db.query(`insert into bank_transaction
      (booked, value_date, description, amount, balance, occurrence, kind, matched_at)
      values ('2024-02-10', '2024-02-11', 'Bankens overførselstekst', -1000, 0, 1, 'bank', now()) returning id`);
    await db.query("update transfer set bank_transaction_id = $1 where id = $2", [bank.id, id]);

    const { rows: [impact] } = await db.query("select unit_impact from transfer_overview where id = $1", [id]);
    expect(impact.unit_impact).toBe(100);
    expect(await details(db, id)).toMatchObject({ recipient: "Evidence Action", amount: 1000, registered_on: "2024-02-08",
      booked_on: "2024-02-10", bank_message: "Bankens overførselstekst", exchange_rate: "8", unit: "Vand",
      unit_cost_external: "2.5", life_cost_external: "125", amount_usd: 125, unit_cost_notes: costNotes, message_recipient: "Modtager reference",
      receipt: "**Kvittering**\n[PDF](https://example.org/receipt)", allocation_receipt: "Fordeling\n[Bilag](https://example.org/allocation)" });
    await expect(saveTransferDetails(db, form({ id, version, unit_cost_notes: "Gammelt udkast" })))
      .rejects.toThrow("Oplysningerne er ændret");
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});

test("Same-day transfers share one row, preserving imported documents and saving costs and TODOs for the whole unit", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [first, second, otherUnit] } = await db.query(`insert into transfer (recipient, earmark, unit, unit_cost_external, exchange_rate, created_at)
      values ('Evidence Action', 'andet', 'Vand', 5, 5, '2025-03-03 10:00Z'), ('Evidence Action', 'andet', 'Vand', 6, 10, '2025-03-03 15:00Z'),
        ('Evidence Action', 'andet', 'Tabletter', 8, null, '2025-03-03') returning id`);
    const { rows: [donation] } = await db.query(`select id from register_donation(
      p_amount => 1000, p_frequency => 'monthly', p_gateway => 'Bank transfer', p_method => 'Bank transfer',
      p_tax_deductible => false, p_earmarks => '[{"recipient":"andet","amount":1000}]'::jsonb, p_email => $1
    )`, [`history-group-${randomUUID()}@example.com`]);
    const { rows: [charge] } = await db.query(`insert into charge (donation_id, status) values ($1, 'charged') returning id`, [donation.id]);
    await db.query(`insert into charge_transfer (charge_id, transfer_id, donation_id, earmark, amount)
      values ($1, $2, $4, 'andet', 400), ($1, $3, $4, 'andet', 600)`, [charge.id, first.id, second.id, donation.id]);
    const { rows: [a, b] } = await db.query(`insert into transfer_history (receipt) values
      ('[Kvittering A](https://example.org/a)'), ('[Kvittering B](https://example.org/b)') returning id`);
    await db.query("insert into transfer_history_member (transfer_id, history_id) values ($1, $3), ($2, $4)", [first.id, second.id, a.id, b.id]);

    const groups = await getTransferDetails(db);
    expect(groups).toHaveLength(2);
    const water = groups.find((item) => item.unit === "Vand")!;
    expect(water).toMatchObject({ group_size: 2, amount: 1000, amount_usd: 140,
      mixed_fields: ["unit_cost_external"], unit_cost_external: null, exchange_rate: null });
    expect(water.receipt).toContain("https://example.org/a");
    expect(water.receipt).toContain("https://example.org/b");
    const status = "Foreløbig · [Kilde](https://example.org/estimate)";
    const edited = form({ id: water.id, version: water.version, unit_cost_external: "7",
      effectiveness_status: status, save_todos: "1", todo_field: "receipt" });
    edited.append("todo_field", "effectiveness_status");
    await saveTransferDetails(db, edited);
    const { rows: members } = await db.query("select distinct history_id from transfer_history_member where transfer_id = any($1)", [[first.id, second.id]]);
    expect(members).toHaveLength(1);
    expect((await db.query("select unit_cost_external, exchange_rate from transfer where id = any($1) order by exchange_rate", [[first.id, second.id]])).rows)
      .toEqual([{ unit_cost_external: 7, exchange_rate: 5 }, { unit_cost_external: 7, exchange_rate: 10 }]);
    const details = await getTransferDetails(db);
    const saved = details.find((item) => item.unit === "Vand")!;
    expect(saved).toMatchObject({ group_size: 2, unit_cost_external: "7", amount_usd: 140, receipt: water.receipt, effectiveness_status: status,
      todo_fields: ["effectiveness_status", "receipt"] });
    expect(details.find((item) => item.id === otherUnit.id)).toMatchObject({ unit_cost_external: "8", todo_fields: [] });
    await saveTransferDetails(db, form({ id: saved.id, version: saved.version, save_todos: "1" }));
    expect((await getTransferDetails(db)).find((item) => item.id === saved.id)?.todo_fields).toEqual([]);
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});

test("A reconciled bank payout groups transfers across registered dates without merging other payouts or units", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [first, second, otherUnit, nextPayout, pending] } = await db.query(`insert into transfer
      (recipient, earmark, unit, created_at) values
      ('Evidence Action', 'andet', 'Vand', '2025-04-01 10:00Z'), ('Evidence Action', 'andet', 'Vand', '2025-04-02 15:00Z'),
      ('Evidence Action', 'andet', 'Tabletter', '2025-04-02'), ('Evidence Action', 'andet', 'Vand', '2025-04-02 12:00Z'),
      ('Evidence Action', 'andet', 'Vand', '2025-04-02 10:00Z') returning id`);
    const before = (await getTransferDetails(db)).find((item) => item.id === second.id)!;
    expect(before).toMatchObject({ registered_on: "2025-04-02", booked_on: null, bank_message: null, group_size: 3 });
    await saveTransferDetails(db, form({ id: before.id, version: before.version, report: "Rapport før afstemning" }));

    const { rows: [bank, otherBank] } = await db.query(`insert into bank_transaction
      (booked, value_date, description, amount, balance, occurrence, kind, matched_at) values
      ('2025-04-04', '2025-04-04', 'Payout 1', -900, 0, 1, 'bank', now()),
      ('2025-04-04', '2025-04-04', 'Payout 2', -100, 0, 1, 'bank', now()) returning id`);
    await db.query("update transfer set bank_transaction_id = $1 where id = any($2::uuid[])", [bank.id, [first.id, second.id, otherUnit.id]]);
    await db.query("update transfer set bank_transaction_id = $1 where id = $2", [otherBank.id, nextPayout.id]);

    const rows = await getTransferDetails(db);
    expect(rows).toHaveLength(4);
    const grouped = rows.find((item) => item.id === second.id)!;
    expect(grouped).toMatchObject({ booked_on: "2025-04-04", bank_message: "Payout 1", group_size: 2, report: "Rapport før afstemning" });
    expect(rows.find((item) => item.id === otherUnit.id)).toMatchObject({ bank_message: "Payout 1", group_size: 1 });
    expect(rows.find((item) => item.id === nextPayout.id)).toMatchObject({ bank_message: "Payout 2", group_size: 1 });
    expect(rows.find((item) => item.id === pending.id)).toMatchObject({ booked_on: null, bank_message: null, group_size: 1 });

    await saveTransferDetails(db, form({ id: grouped.id, version: grouped.version, report: "Rapport for Payout 1" }));
    expect((await details(db, grouped.id)).report).toBe("Rapport for Payout 1");
    expect((await details(db, nextPayout.id)).report).toBe("Rapport før afstemning");
    expect((await details(db, pending.id)).report).toBe("Rapport før afstemning");
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});

test("A new group suggests unit fields from the previous transfer with the same recipient and impact unit", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [previous, otherUnit, next] } = await db.query(`insert into transfer
      (recipient, earmark, unit, created_at, unit_cost_external, unit_cost_conversion, exchange_rate)
      values ('Evidence Action', 'andet', 'Vand', '2025-01-01', 5, 2, 7),
        ('Evidence Action', 'andet', 'Tabletter', '2025-02-01', 1, 3, 8), ('Evidence Action', 'andet', 'Vand', '2025-03-01', null, null, null)
      returning id`);
    const initial = await getTransferDetails(db);
    const saved = initial.find((item) => item.id === previous.id)!;
    await saveTransferDetails(db, form({ id: saved.id, version: saved.version, unit_gw: "Person years", unit_cost_notes: "[Kilde](https://example.org)", receipt: "Tidligere bilag" }));
    const other = initial.find((item) => item.id === otherUnit.id)!;
    await saveTransferDetails(db, form({ id: other.id, version: other.version, unit_gw: "Tablets", unit_cost_notes: "En anden kilde" }));
    const draft = (await getTransferDetails(db)).find((item) => item.id === next.id)!;
    expect(draft).toMatchObject({ unit_gw: "Person years", unit_cost_notes: "[Kilde](https://example.org)", unit_cost_conversion: "2",
      prefilled_from: "2025-01-01", unit_cost_external: null, life_cost_external: null, receipt: null, exchange_rate: null, amount_usd: null });
    expect((await db.query("select unit_cost_conversion from transfer where id = $1", [next.id])).rows[0].unit_cost_conversion).toBeNull();
    await saveTransferDetails(db, form({ id: draft.id, version: draft.version, unit_gw: "", unit_cost_notes: "", unit_cost_conversion: "" }));
    expect((await getTransferDetails(db)).find((item) => item.id === next.id)).toMatchObject({ unit_gw: null, unit_cost_notes: null,
      unit_cost_conversion: null, prefilled_from: null });
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});

test("Only the latest transfer updates impact defaults for templates with the same recipient and unit", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [older, latest, matching, otherUnit] } = await db.query(`insert into transfer
      (recipient, earmark, unit, created_at, unit_cost_external, unit_cost_conversion, life_cost_external, exchange_rate)
      values ('Evidence Action', 'andet', 'Vand', '2025-01-01', 2, 1, 50, 7),
        ('Evidence Action', 'andet', 'Vand', '2025-02-01', 3, 1, 60, 7),
        ('Evidence Action', 'andet', 'Vand', '9999-12-31', 3, 1, 60, 8),
        ('Evidence Action', 'andet', 'Undervisning', '9999-12-31', 9, 1, 80, 8)
      returning id`);
    const details = await getTransferDetails(db);
    const templateValues = async (id: string) => (await db.query(`select unit_cost_external, unit_cost_conversion, life_cost_external, exchange_rate
      from transfer where id = $1`, [id])).rows[0];

    await saveTransferDetails(db, form({ id: older.id, version: details.find((item) => item.id === older.id)!.version, unit_cost_external: "12" }));
    expect(await templateValues(matching.id)).toMatchObject({ unit_cost_external: 3 });

    await saveTransferDetails(db, form({ id: latest.id, version: details.find((item) => item.id === latest.id)!.version, unit_cost_external: "4,5",
      unit_cost_conversion: "2", life_cost_external: "" }));
    expect(await templateValues(matching.id)).toEqual({ unit_cost_external: 4.5, unit_cost_conversion: 2, life_cost_external: null, exchange_rate: 7 });
    expect(await templateValues(otherUnit.id)).toEqual({ unit_cost_external: 9, unit_cost_conversion: 1, life_cost_external: 80, exchange_rate: 8 });
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});

test("Scheduled ECB rates fill reconciled gaps without replacing transfer rates", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [bank] } = await db.query(`insert into bank_transaction
      (booked, value_date, description, amount, balance, occurrence, kind, matched_at)
      values ('2024-02-10', '2024-02-10', 'Bankoverførsel', -400, 0, 1, 'bank', now()) returning id`);
    const { rows: [missing, known, unreconciled] } = await db.query(`insert into transfer
      (recipient, earmark, unit, created_at, exchange_rate, bank_transaction_id)
      values ('Evidence Action', 'andet', 'Vand', '2024-02-08', null, $1), ('Evidence Action', 'andet', 'Undervisning', '2024-02-08', 8, $1),
        ('Evidence Action', 'andet', 'Tabletter', '2024-02-08', null, null) returning id`, [bank.id]);
    const draft = (await getTransferDetails(db)).find((item) => item.id === missing.id)!;
    await saveTransferDetails(db, form({ id: missing.id, version: draft.version, unit_cost_external: "5",
      report: "Rapport for indsatsen\nhttps://example.org/report", geography: "Kenya\nhttps://example.org/region" }));
    expect((await details(db, missing.id)).exchange_rate).toBeNull();
    const lookup = vi.fn(async () => ({ date: "2024-02-09", rate: "7.45" }));
    const inTransaction = <T>(fn: (db: PoolClient) => Promise<T>) => fn(db);
    await fillMissingTransferHistoryRates(inTransaction, lookup);
    await fillMissingTransferHistoryRates(inTransaction, lookup);
    expect(lookup).toHaveBeenCalledExactlyOnceWith("2024-02-10");

    expect(await details(db, missing.id)).toMatchObject({ exchange_rate: "7.45",
      report: "Rapport for indsatsen\nhttps://example.org/report", geography: "Kenya\nhttps://example.org/region" });
    const { rows: [rate] } = await db.query(`select t.exchange_rate, fx.observed_on::text
      from transfer t join transfer_history_ecb_rate fx on fx.booked_on = '2024-02-10' where t.id = $1`, [missing.id]);
    expect(rate).toEqual({ exchange_rate: 7.45, observed_on: "2024-02-09" });
    expect((await details(db, known.id)).exchange_rate).toBe("8");
    expect((await details(db, unreconciled.id)).exchange_rate).toBeNull();
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});

test("The transfer overview merges past payouts, while monthly results keep earmarks and future transfers", async () => {
  const db = await dbClient();
  try {
    await dbBeginTransaction(db);
    const { rows: [donation] } = await db.query(`select id from register_donation(
      p_amount => 1000, p_frequency => 'once', p_gateway => 'Bank transfer', p_method => 'Bank transfer', p_tax_deductible => false,
      p_earmarks => '[{"recipient":"smart-fordeling-global","amount":600},{"recipient":"a-vitamin","amount":400}]'::jsonb, p_email => $1
    )`, [`overview-${randomUUID()}@example.com`]);
    const { rows: [charge] } = await db.query("insert into charge (donation_id, status) values ($1, 'charged') returning id", [donation.id]);
    const { rows: [bank] } = await db.query(`insert into bank_transaction
      (booked, value_date, description, amount, balance, occurrence, kind, matched_at)
      values ('2025-04-04', '2025-04-04', 'HKI payout', -1000, 0, 1, 'bank', now()) returning id`);
    const { rows: [smart, direct, future] } = await db.query(`insert into transfer
      (recipient, earmark, unit, created_at, exchange_rate, unit_cost_external, unit_cost_conversion, bank_transaction_id) values
      ('Helen Keller International', 'smart-fordeling-global', 'A-vitamin', '2025-04-01', 5, 2, 1, $1),
      ('Helen Keller International', 'a-vitamin', 'A-vitamin', '2025-04-02', 4, 2, 1, $1),
      ('Helen Keller International', 'smart-fordeling-global', 'A-vitamin', now() + interval '1 month', 5, 2, 1, $1) returning id`, [bank.id]);
    await db.query(`insert into charge_transfer (charge_id, transfer_id, donation_id, earmark, amount)
      values ($1, $2, $5, 'smart-fordeling-global', 500), ($1, $3, $5, 'a-vitamin', 400),
      ($1, $4, $5, 'smart-fordeling-global', 100)`, [charge.id, smart.id, direct.id, future.id, donation.id]);

    const { rows: overview } = await db.query(`select id, total_dkk, total_usd, unit_impact, exchange_rate, sent_at::text, message_internal
      from transfer_overview where recipient in ('Helen Keller International', 'Forventet: Helen Keller International')`);
    expect(overview).toEqual([{ id: direct.id, total_dkk: 900, total_usd: 200,
      unit_impact: 100, exchange_rate: null, sent_at: "2025-04-04", message_internal: "HKI payout" }]);
    const { rows: results } = await db.query(`select recipient, earmark, total_dkk, unit_impact from results_monthly_outputs
      where recipient in ('Helen Keller International', 'Forventet: Helen Keller International') order by total_dkk desc`);
    expect(results).toEqual([{ recipient: "Helen Keller International", earmark: "smart-fordeling-global", total_dkk: 500, unit_impact: 50 },
      { recipient: "Helen Keller International", earmark: "a-vitamin", total_dkk: 400, unit_impact: 50 },
      { recipient: "Forventet: Helen Keller International", earmark: "smart-fordeling-global", total_dkk: 100, unit_impact: 10 }]);
  } finally {
    await dbRollbackTransaction(db);
    dbRelease(db);
  }
});
