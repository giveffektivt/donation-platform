import { beforeEach, afterEach, test, expect } from "vitest";
import { dbClient } from "src/db/client";
import { parseStatement, importStatement, manualMatch, ignore, restore, addRule, removeRule, matchTransfers, matchQrPayments } from "src/admin/import";
import { dashboard } from "src/admin/dashboard";
import { groupExpectedBalances } from "src/admin/expected-balances";
import { receive } from "src/admin/settlements";
import { voucher, pdf } from "src/admin/accounting";

const client = dbClient();
beforeEach(async () => {
  await (await client).query("begin");
});
afterEach(async () => {
  await (await client).query("rollback");
});
async function register(frequency = "monthly", amount = 500) {
  const db = await client;
  const {
    rows: [data],
  } = await db.query(
    `select id,gateway_metadata->>'bank_msg' as code from register_donation(
    p_amount=>$1,p_frequency=>$2,p_gateway=>'Bank transfer',p_method=>'Bank transfer',p_tax_deductible=>false,p_email=>'donor@example.org',p_name=>'Test Nielsen',
    p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',$1::numeric/2),jsonb_build_object('recipient','drift','amount',$1::numeric/2)))`,
    [amount, frequency],
  );
  return data;
}
function csv(rows: string[], encoding: BufferEncoding = "utf8") {
  return parseStatement(Buffer.from(["Dato;Tekst;Rente fra;Beløb;Saldo", ...rows.reverse()].join("\r\n"), encoding));
}
function line(month: number, code: string, amount: number, balance = amount) {
  const day = `01.${String(month).padStart(2, "0")}.2024`;
  return `${day};${code};${day};${amount},00;${balance},00`;
}

test("Expected Saldi balances show Smart fordeling first and order other earmarks by name within their cause area", () => {
  const groups = groupExpectedBalances([
    { earmark: "myggenet", amount: 800 },
    { earmark: "dyrevelfærd", amount: 600 },
    { earmark: "a-vitamin", amount: 300 },
    { earmark: "smart-fordeling-dyr", amount: 200 },
    { earmark: "smart-fordeling", amount: 100 },
    { earmark: "smart-fordeling-global", amount: 50 },
    { earmark: "medlemskab", amount: 75 },
    { earmark: "drift", amount: 250 },
  ]);
  expect(groups.map(({ heading, rows }) => ({
    heading,
    lines: rows.map(({ label, amount }) => [label, amount]),
  }))).toEqual([
    { heading: undefined, lines: [["Smart fordeling", 100]] },
    {
      heading: "Global sundhed og fattigdom",
      lines: [["Smart fordeling", 50], ["A-vitamin mod fejlernæring", 300], ["Myggenet mod malaria", 800]],
    },
    {
      heading: "Dyrevelfærd og fødevareomstilling",
      lines: [["Smart fordeling", 200], ["Dyrevelfærd", 600]],
    },
    { heading: undefined, lines: [["Giv Effektivts arbejde og vækst", 250], ["Giv Effektivts medlemskab", 75]] },
  ]);
});

test("Annual payment fees use the bank booking year and include QR and historical payouts, but not bank fees", async () => {
  const db = await client;
  await db.query(`insert into provider_payout(key,kind,paid,amount) values
    ('clearhaus:year-end','clearhaus','2025-12-31',100),
    ('mobilepay:december','mobilepay','2025-12-30',100),
    ('mobilepay:january','mobilepay','2026-01-03',100),
    ('mobilepay:unmatched','mobilepay','2026-01-06',100)`);
  await db.query(`insert into bank_transaction
    (booked,value_date,description,amount,balance,occurrence,kind,historical,matched_at,settlement,fee) values
    ('2025-12-31','2025-12-31','MobilePay',100,100,1,'mobilepay',true,now(),'mobilepay:december',2.50),
    ('2026-01-02','2025-12-31','Clearhaus',100,200,1,'clearhaus',true,now(),'clearhaus:year-end',3.75),
    ('2026-01-04','2026-01-04','MobilePay',100,300,1,'mobilepay',false,now(),'mobilepay:january',1.25),
    ('2026-01-05','2026-01-05','MobilePay QR',100,400,1,'mobilepay_qr',false,now(),null,2),
    ('2026-01-06','2026-01-06','MobilePay',100,500,1,'mobilepay',false,null,null,null),
    ('2026-01-07','2026-01-07','Bank transfer',-100,400,1,'bank',false,now(),null,15)`);
  const { annualFees } = await dashboard(db, "oversigt", 1, "", "");
  expect(annualFees).toEqual([
    { year: 2026, clearhaus: 3.75, mobilepay: 3.25, total: 7 },
    { year: 2025, clearhaus: 0, mobilepay: 2.50, total: 2.50 },
  ]);
});

test("Kontrol flags exact earmark mismatches once per donation, even without charges or earmarks", async () => {
  const db = await client;
  await importStatement(db, csv([line(1, "FRA TEST", 500)]));
  const { id: mismatched } = await register();
  const { id: unallocated } = await register();
  await register();
  await db.query(`insert into charge(donation_id,status,created_at)
    values ($1,'charged','2024-01-01'),($1,'charged','2024-02-01')`, [mismatched]);
  expect((await dashboard(db, "oversigt", 1, "", "")).checks?.donationEarmarkMismatches).toBe(0);

  await db.query("update donation set amount=500.001 where id=$1", [mismatched]);
  await db.query("delete from earmark where donation_id=$1", [unallocated]);

  const { checks } = await dashboard(db, "oversigt", 1, "", "");
  expect(checks?.donationEarmarkMismatches).toBe(2);
  expect(checks?.donationEarmarkMismatchRows).toEqual(expect.arrayContaining([
    expect.objectContaining({ id: mismatched, amount: "500.001", earmarked: "500", difference: "-0.001" }),
    expect.objectContaining({ id: unallocated, amount: "500", earmarked: "0", difference: "-500" }),
  ]));
});

test("Afstem counts the same bank text across imported history, including matched rows and fees", async () => {
  const db = await client;
  const { id, code } = await register("once");
  await db.query("insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-01')", [id]);
  await importStatement(db, csv([
    line(1, "JOHN   SMITH", 500),
    line(2, "John Smith", 10, 510),
    line(3, "John Smith", -10, 500),
    line(4, "John Smith Jr", 20, 520),
    line(5, "d-zzzz", 10, 530),
    line(6, "Overførsel", 10, 540),
    line(7, "GEBYR", -17, 523),
    line(8, "Gebyr", -2, 521),
  ]));
  const { rows: [old] } = await db.query("select id from bank_transaction where description='JOHN   SMITH'");
  await manualMatch(db, old.id, code, null);
  const { transactions } = await dashboard(db, "afstem", 1, "John Smith", "");
  expect(transactions.map((t) => [t.description, t.description_count])).toEqual([
    ["John Smith", 3],
    ["John Smith", 3],
    ["John Smith Jr", 1],
  ]);
  const all = await dashboard(db, "afstem", 1, "", "");
  expect(all.transactions.filter((t) => ["d-zzzz", "Overførsel", "GEBYR", "Gebyr"].includes(t.description))
    .map((t) => [t.description, t.description_count])).toEqual([
      ["d-zzzz", null],
      ["Overførsel", null],
      ["GEBYR", 2],
      ["Gebyr", 2],
    ]);
});

test("SQL-seeded historical rows stay link-only across manual matching and overlapping imports", async () => {
  const db = await client;
  const { id, code } = await register();
  await db.query("insert into bank_rule(description) values ('rente')");
  await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-01'), ($1,'charged','2024-02-01')`, [id]);
  const missing = line(3, code, 700);
  const overlap = line(6, "rente", 10);
  await db.query(`insert into bank_transaction
    (booked,value_date,description,amount,balance,occurrence,kind,historical,matched_at) values
    ('2024-01-01','2024-01-01',$1,500,500,1,'bank',true,now()),
    ('2024-02-01','2024-02-01','FRA TEST',500,500,1,'bank',true,null),
    ('2024-03-01','2024-03-01',$1,700,700,1,'bank',true,null),
    ('2024-06-01','2024-06-01','rente',10,10,1,'ignored',true,null)`, [code]);
  await db.query(`update charge set bank_transaction_id=(select id from bank_transaction where booked='2024-01-01'),
    received_at='2024-01-01' where created_at::date='2024-01-01'`);
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  expect(transactions.map((t) => t.description)).toEqual(["FRA TEST", code]);
  await manualMatch(db, transactions[0].id, code, null);
  await expect(manualMatch(db, transactions[1].id, code, null)).rejects.toThrow("historiske posteringer kan kun knyttes til eksisterende betalinger");
  expect((await db.query("select amount,cancelled from donation")).rows).toEqual([{ amount: 500, cancelled: false }]);
  expect((await db.query("select received_at is not null as linked from charge")).rows).toEqual([{ linked: true }, { linked: true }]);
  expect(await importStatement(db, csv([missing, overlap, line(7, code, 500)]))).toEqual({ added: 1, matched: 1 });
  const after = await dashboard(db, "afstem", 1, "", "");
  expect(after.transactions).toMatchObject([{ id: transactions[1].id, historical: true }]);
  expect((await db.query("select * from charge")).rowCount).toBe(3);
});

test("Overlapping statement links existing charges once, preserves identical payments and keeps unmatched history", async () => {
  const db = await client;
  const { id, code } = await register("once");
  await db.query("insert into bank_rule(description) values ('til drift'),('o-*')");
  await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-01')`, [id]);
  const first = csv(
    [line(1, code.toUpperCase(), 500), line(1, code, 500, 1500), line(2, '"FRA TEST NIELSEN; Ø"', 500), line(2, "o-amf-26-10", -500)],
    "latin1",
  );
  expect(await importStatement(db, first)).toEqual({ added: 4, matched: 2 });
  expect(await importStatement(db, first)).toEqual({ added: 0, matched: 0 });
  expect((await db.query("select count(distinct donation_id)::int as donations,count(received_at)::int as charges from charge")).rows[0]).toEqual({
    donations: 2,
    charges: 2,
  });
  await importStatement(db, csv([line(2, "o-amf-26-10", -500), line(3, "til drift", -100)]));
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  expect(transactions).toHaveLength(1);
  expect(transactions[0].suggestions?.[0].code).toBe(code);
  await manualMatch(db, transactions[0].id, code, "  FRA test   nielsen; ø ");
  expect(await importStatement(db, csv([line(3, "til drift", -100), line(4, '"Fra Test Nielsen; Ø"', 501)]))).toEqual({ added: 1, matched: 1 });
  expect((await db.query("select sum(amount) as total from donation join charge on donation.id=charge.donation_id")).rows[0].total).toBe(2001);
  await expect(importStatement(db, csv([line(6, code, 500)]))).rejects.toThrow("overlapper");
});

test("A missed reference can be resolved after the next payment without replacing the active mandate", async () => {
  const db = await client;
  const { code, id } = await register();
  await importStatement(db, csv([line(1, code, 500), line(2, "OVERFØRSEL", 500), line(3, code, 500)]));
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  await manualMatch(db, transactions[0].id, code, null);
  expect((await db.query("select * from charge where donation_id=$1 and received_at is not null", [id])).rowCount).toBe(3);
});

test("Inactive mandates are replaced even at the same amount, with only the latest mandate active", async () => {
  const db = await client;
  const { code } = await register();
  await importStatement(db, csv([line(1, code, 500), line(2, code, 500), line(6, code, 500), line(7, code, 501)]));
  expect((await db.query("select cancelled,amount from donation order by cancelled,amount")).rows).toEqual([
    { cancelled: false, amount: 501 },
    { cancelled: true, amount: 500 },
    { cancelled: true, amount: 500 },
  ]);
  expect((await db.query("select amount from earmark where donation_id=(select id from donation where not cancelled)")).rows).toEqual([
    { amount: 250.5 },
    { amount: 250.5 },
  ]);
  await importStatement(db, csv([line(7, code, 501), line(10, "rente", 10)]));
  expect((await db.query("select * from donation where not cancelled")).rowCount).toBe(0);
});

test.each([700, 300])(
  "A temporary change to %i affects revenue but not recurring value; a lasting change adds only the difference",
  async (temporary) => {
    const db = await client;
    const { code } = await register();
    await importStatement(db, csv([500, 500, temporary, 500, 500, 750, 750].map((n, i) => line(i + 1, code, n))));
    for (const period of ["daily", "monthly"]) {
      const { rows } = await db.query(
        `select date,value_added_monthly,value_added_once,value_lost,dkk_total as amount from time_distribution_${period} where date<='2024-07-01' order by date`,
      );
      expect(rows.map((r) => r.value_added_monthly)).toEqual([9000, 0, 0, 0, 0, 4500, 0]);
      expect(rows.map((r) => r.value_lost)).toEqual([0, 0, 0, 0, 0, 0, 0]);
      expect(rows[2].value_added_once).toBe(Math.max(0, temporary - 500));
      expect(rows[2].amount).toBe(temporary);
    }
  },
);

test("Existing charges are linked when back-dated a few days or split across donations, without creating new ones", async () => {
  const db = await client;
  const { code, id } = await register("once", 300);
  const copy = await db.query(`select id from copy_donation($1,p_amount=>50)`, [id]);
  await db.query(
    `insert into charge(donation_id,status,created_at) values ($1,'charged','2022-06-29'),($2,'charged','2022-06-29'),($1,'charged','2022-12-31')`,
    [id, copy.rows[0].id],
  );
  await importStatement(
    db,
    csv([`29.06.2022;${code};29.06.2022;350,00;350,00`, `02.01.2023;${code};02.01.2023;300,00;650,00`]),
  );
  const { rows: banks } = await db.query("select id from bank_transaction order by booked");
  expect((await voucher(db, banks[0].id)).charges.map((c) => c.amount).sort((a, b) => a - b)).toEqual([50, 300]);
  expect((await voucher(db, banks[1].id)).charges.map((c) => c.amount)).toEqual([300]);
  expect((await db.query("select * from charge")).rowCount).toBe(3);
});

test("The first statement must start at the account's first posting, and charges are only received through real bank rows", async () => {
  const db = await client;
  await expect(importStatement(db, csv([line(1, "CLEARHAUS", 500, 1500)]))).rejects.toThrow("saldoen før posteringen er 0 kr");
  const card = await db.query(
    `select id from register_donation(p_amount=>500,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'test@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',500)))`,
  );
  const {
    rows: [charge],
  } = await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2023-12-30') returning short_id`, [card.rows[0].id]);
  await importStatement(db, csv([line(1, "CLEARHAUS", 500, 500), line(2, "rente", 1, 501)]));
  expect((await db.query("select count(*)::int as n from charge where received_at is null")).rows[0].n).toBe(1);
  const {
    rows: [row],
  } = await db.query("select id,booked::text,description,kind,50000 as cents from bank_transaction where kind='clearhaus'");
  expect(await receive(db, row, { key: "clearhaus:1", fee: 0, captures: [{ reference: charge.short_id, cents: 50000 }] })).toBe(true);
  expect((await voucher(db, row.id)).charges).toHaveLength(1);
  expect((await db.query("select available from bank_budget")).rows[0].available).toBe(501 - 1 - 500);
});

test("An ignore rule applies to later statements, and an ignored row can be reopened", async () => {
  const db = await client;
  await importStatement(db, csv([line(1, "Til GiveWell", -100), line(2, "rente", 1, -99)]));
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  await ignore(db, transactions.find((t) => t.description === "Til GiveWell")!.id, "Til GiveWell");
  await importStatement(db, csv([line(2, "rente", 1, -99), line(3, "Til GiveWell", -100, -199)]));
  const after = await dashboard(db, "afstem", 1, "", "");
  expect(after.transactions.map((t) => t.description)).toEqual(["rente"]);
  await addRule(db, "til *", null);
  expect((await dashboard(db, "regler", 1, "", "")).rules).toEqual([
    { description: "til *", bank_msg: null, use_count: 2, last_booked: "2024-03-01" },
    { description: "til givewell", bank_msg: null, use_count: 2, last_booked: "2024-03-01" },
  ]);
  await restore(db, transactions[0].id);
  expect((await dashboard(db, "afstem", 1, "", "")).transactions).toHaveLength(2);
  expect((await dashboard(db, "regler", 1, "", "")).rules.map((r) => r.use_count)).toEqual([1, 1]);
});

test("A wildcard ignore rule applies to open rows right away and treats only * as a wildcard", async () => {
  const db = await client;
  await importStatement(db, csv([line(1, "Til GiveWell", -100), line(2, "TIL_AMF", -100, -200), line(3, "tilbagebetaling", -5, -205)]));
  await expect(addRule(db, " * ", null)).rejects.toThrow("mindst to tegn");
  expect(await addRule(db, "Til *", null)).toBe(1);
  expect(await addRule(db, "til_*", null)).toBe(1);
  expect((await dashboard(db, "afstem", 1, "", "")).transactions.map((t) => t.description)).toEqual(["tilbagebetaling"]);
});

test("Internal transfers change the amount available for operations without matching donations", async () => {
  const db = await client;
  const opening = line(1, "Fra driftskonto", 20000);
  const incoming = line(2, "Fra driftskonto", 10000, 30000);
  const outgoing = line(3, "Til driftskonto", -25000, 5000);
  const available = async () =>
    (await db.query("select available from bank_budget")).rows[0].available;
  const ignoreOn = async (date: string) => {
    const { rows: [row] } = await db.query("select id from bank_transaction where booked=$1", [date]);
    await ignore(db, row.id, null);
  };

  await importStatement(db, csv([opening]));
  await ignoreOn("2024-01-01");
  await importStatement(db, csv([opening, incoming]));
  expect(await available()).toBe(20000);
  await ignoreOn("2024-02-01");
  expect(await available()).toBe(30000);
  await importStatement(db, csv([incoming, outgoing]));
  expect(await available()).toBe(5000);
  await ignoreOn("2024-03-01");
  expect(await available()).toBe(5000);
});

test.each(["split", "net"])("Operations transfers clear the full earmarks with a %s bank payout", async (mode) => {
  const db = await client;
  const rows = [];
  for (const [earmark, amount] of [["drift", 200000], ["medlemskab", 50000]] as const) {
    const { rows: [donation] } = await db.query(`select id,gateway_metadata->>'bank_msg' as code from register_donation(
      p_amount=>$1,p_frequency=>'once',p_gateway=>'Bank transfer',p_method=>'Bank transfer',p_tax_deductible=>false,
      p_email=>'donor@example.org',p_name=>'Test Nielsen',
      p_earmarks=>jsonb_build_array(jsonb_build_object('recipient',$2::text,'amount',$1::numeric)))`, [amount, earmark]);
    rows.push({ ...donation, earmark, amount });
  }
  const fee = line(2, "Gebyrer", -20000, 230000);
  await importStatement(db, csv([
    line(1, rows[0].code, 200000),
    line(1, rows[1].code, 50000, 250000),
    fee,
  ]));
  const rowId = async (text: string) =>
    (await db.query("select id from bank_transaction where description=$1", [text])).rows[0].id;
  await ignore(db, await rowId("Gebyrer"), null);
  const { budget, expected } = await dashboard(db, "oversigt", 1, "", "");
  expect(budget).toMatchObject({ available: 230000, earmarked: 0, earmarked_ops: 200000, earmarked_membership: 50000, fee_shortfall: -20000 });
  expect(expected).toHaveLength(2);
  expect(expected).toEqual(expect.arrayContaining([{ earmark: "drift", amount: 200000 }, { earmark: "medlemskab", amount: 50000 }]));
  expect((await db.query("select dkk_pending_transfer,dkk_total_ops,dkk_pending_transfer_ops,dkk_pending_transfer_membership from kpi")).rows[0])
    .toEqual({ dkk_pending_transfer: 250000, dkk_total_ops: 230000, dkk_pending_transfer_ops: 200000, dkk_pending_transfer_membership: 50000 });

  const ids = [];
  for (const { id, earmark, amount } of rows) {
    const { rows: [transfer] } = await db.query(`insert into transfer(recipient,earmark,created_at)
      values ('Giv Effektivt',$1,'2024-03-01') returning id`, [earmark]);
    await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount)
      select id,donation_id,$2,$3,$4 from charge where donation_id=$1`, [id, transfer.id, earmark, amount]);
    ids.push(transfer.id);
  }
  const afterRegistration = await dashboard(db, "oversigt", 1, "", "");
  expect(afterRegistration.budget).toMatchObject({ earmarked_ops: 0, earmarked_membership: 0, unsent: 250000, fee_shortfall: -20000 });
  expect(afterRegistration.checks?.earmarks).toEqual([]);

  if (mode === "split") {
    expect(await importStatement(db, csv([
      fee,
      line(3, "Fra driftskonto", 20000, 250000),
      line(3, "Til driftskonto", -250000, 0),
    ]))).toEqual({ added: 2, matched: 1 });
    await ignore(db, await rowId("Fra driftskonto"), null);
  } else {
    expect(await importStatement(db, csv([fee, line(3, "Til driftskonto", -230000, 0)]))).toEqual({ added: 1, matched: 0 });
    const { transactions: [outgoing] } = await dashboard(db, "afstem", 1, "", "");
    expect(outgoing.transfers?.flatMap((t) => t.ids)).toEqual(expect.arrayContaining(ids));
    await matchTransfers(db, outgoing.id, ids);
  }
  const outgoing = await voucher(db, await rowId("Til driftskonto"));
  expect(outgoing).toMatchObject({
    fee: mode === "split" ? 0 : -20000,
    totals: [{ earmark: "medlemskab", amount: -50000 }, { earmark: "drift", amount: -200000 }],
  });
  const after = await dashboard(db, "oversigt", 1, "", "");
  expect(after.budget).toMatchObject({ available: 0, earmarked_ops: 0, earmarked_membership: 0, unsent: 0, fee_shortfall: 0 });
  expect(after.checks?.earmarks).toEqual([]);
});

test("The overview and KPI include received, unallocated legacy Quickpay payments", async () => {
  const db = await client;
  const { id, code } = await register("once");
  await importStatement(db, csv([line(1, code, 500), line(2, "Gebyrer", -20, 480)]));
  const { rows: [fee] } = await db.query("select id from bank_transaction where description='Gebyrer'");
  await ignore(db, fee.id, null);
  await db.query("update donation set gateway_metadata=gateway_metadata || '{\"quickpay_legacy\":true}'::jsonb where id=$1", [id]);
  await db.query("insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-02')", [id]);
  const { rows: [transfer] } = await db.query(`insert into transfer(recipient,earmark,created_at)
    values ('Giv Effektivt','drift','2024-02-01') returning id`);
  await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount)
    select id,donation_id,$2,'drift',100 from charge where donation_id=$1 and received_at is not null`, [id, transfer.id]);

  const { budget, expected, checks } = await dashboard(db, "oversigt", 1, "", "");
  expect(expected).toHaveLength(2);
  expect(expected).toEqual(expect.arrayContaining([{ earmark: "drift", amount: 150 }, { earmark: "andet", amount: 250 }]));
  expect(budget).toMatchObject({ earmarked: 250, earmarked_ops: 150, unsent: 100, fee_shortfall: -20 });
  expect(checks?.earmarks).toEqual([]);
  expect((await db.query("select dkk_pending_transfer,dkk_pending_transfer_ops from kpi")).rows[0])
    .toEqual({ dkk_pending_transfer: 400, dkk_pending_transfer_ops: 150 });
  expect((await db.query("select 1 from pending_by_receipt where not received")).rowCount).toBe(0);
});

test("Outgoing rows are matched to transfers, and only transfers that left the account release reserved money", async () => {
  const db = await client;
  const { code } = await register("once");
  const statement = csv([
    line(1, code, 500, 500),
    line(2, "ukendt", 200, 700),
    line(3, "o-givewell", -100, 600),
    line(3, "Til driftskonto", -50, 550),
  ]);
  await importStatement(db, statement);
  const {
    rows: [payment],
  } = await db.query("select id,donation_id from charge");
  for (const date of ["2024-03-01", "2024-04-01"]) {
    const {
      rows: [transfer],
    } = await db.query(`insert into transfer(recipient,earmark,created_at) values ('Evidence Action','andet',$1) returning id`, [date]);
    await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'andet',100)`, [
      payment.id,
      payment.donation_id,
      transfer.id,
    ]);
  }
  await importStatement(db, statement);
  const { transactions, transfers } = await dashboard(db, "afstem", 1, "", "");
  expect(transactions.map((t) => t.description)).toEqual(["ukendt", "Til driftskonto"]);
  expect(transfers).toMatchObject([{ day: "2024-04-01", recipient: "Evidence Action", earmark: "andet", amount: 100 }]);
  await ignore(db, transactions[1].id, null);
  expect((await db.query("select available,earmarked,unsent,reserved from bank_budget")).rows[0]).toEqual({ available: 200, earmarked: 50, unsent: 100, reserved: 200 });
  expect((await db.query("select dkk_total_ops from kpi")).rows[0].dkk_total_ops).toBe(200);
  const {
    rows: [outgoing],
  } = await db.query("select id from bank_transaction where description='o-givewell'");
  expect((await voucher(db, outgoing.id)).totals).toEqual([{ earmark: "andet", amount: -100 }]);
});

test("One outgoing payment is matched to several transfer records for the same recipient on that day", async () => {
  const db = await client;
  const { code } = await register("once");
  await importStatement(db, csv([line(1, code, 500, 500)]));
  const {
    rows: [payment],
  } = await db.query("select id,donation_id from charge");
  for (const [recipient, amount] of [["Evidence Action", 100], ["Evidence Action", 150], ["Against Malaria Foundation", 150]] as const) {
    const {
      rows: [transfer],
    } = await db.query(`insert into transfer(recipient,earmark,created_at) values ($1,'andet','2024-02-01') returning id`, [recipient]);
    await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'andet',$4)`, [
      payment.id,
      payment.donation_id,
      transfer.id,
      amount,
    ]);
  }
  expect(await importStatement(db, csv([line(1, code, 500, 500), line(2, "o-ea", -250, 250)]))).toEqual({ added: 1, matched: 1 });
  expect((await db.query("select count(*)::int as n from transfer where bank_transaction_id is not null")).rows[0].n).toBe(2);
});

test("An outgoing row that includes the bank's transfer fee is matched automatically within a few days, preferring an exact match", async () => {
  const db = await client;
  const { code } = await register("once", 2000);
  await importStatement(db, csv([line(1, code, 2000, 2000)]));
  const {
    rows: [payment],
  } = await db.query("select id,donation_id from charge");
  for (const [recipient, amount, date] of [
    ["Evidence Action", 1000, "2024-02-01"],
    ["Against Malaria Foundation", 960, "2024-01-28"],
  ] as const) {
    const {
      rows: [transfer],
    } = await db.query(`insert into transfer(recipient,earmark,created_at) values ($1,'andet',$2) returning id`, [recipient, date]);
    await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'andet',$4)`, [
      payment.id,
      payment.donation_id,
      transfer.id,
      amount,
    ]);
  }
  expect(await importStatement(db, csv([line(1, code, 2000, 2000), line(2, "Evidence Action", -1000, 1000)]))).toEqual({ added: 1, matched: 1 });
  expect(await importStatement(db, csv([line(2, "Evidence Action", -1000, 1000), line(2, "AMF", -1015, -15)]))).toEqual({ added: 1, matched: 1 });
  const {
    rows: [row],
  } = await db.query("select id from bank_transaction where description='AMF'");
  expect(await voucher(db, row.id)).toMatchObject({ fee: 55, totals: [{ earmark: "andet", amount: -960 }] });
});

test("Separate bank payments to one recipient on one day are matched to their own transfer records", async () => {
  const db = await client;
  const { code } = await register("once", 1000);
  await importStatement(db, csv([line(1, code, 1000, 1000)]));
  const {
    rows: [payment],
  } = await db.query("select id,donation_id from charge");
  const ids = [];
  for (const amount of [300, 500]) {
    const {
      rows: [transfer],
    } = await db.query(`insert into transfer(recipient,earmark,created_at) values ('Helen Keller International','andet','2024-02-01') returning id`);
    await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'andet',$4)`, [
      payment.id,
      payment.donation_id,
      transfer.id,
      amount,
    ]);
    ids.push(transfer.id);
  }
  expect(
    await importStatement(db, csv([line(1, code, 1000, 1000), line(2, "o-hkeller-01-24", -355, 645), line(2, "o-hkeller-01-2-24", -555, 90)])),
  ).toEqual({ added: 2, matched: 2 });
  expect((await db.query("select t.id,b.amount from transfer t join bank_transaction b on b.id=t.bank_transaction_id order by b.amount desc")).rows).toEqual([
    { id: ids[0], amount: -355 },
    { id: ids[1], amount: -555 },
  ]);
});

test("An outgoing row can be matched manually to transfers with a different amount, and the difference is carried by drift", async () => {
  const db = await client;
  const { code } = await register("once");
  await importStatement(db, csv([line(1, code, 500, 500)]));
  const {
    rows: [payment],
  } = await db.query("select id,donation_id from charge");
  const {
    rows: [transfer],
  } = await db.query(`insert into transfer(recipient,earmark,created_at) values ('Evidence Action','andet','2024-02-01') returning id`);
  await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'andet',250)`, [
    payment.id,
    payment.donation_id,
    transfer.id,
  ]);
  await importStatement(db, csv([line(1, code, 500, 500), line(2, "Evidence Action", -400, 100)]));
  const {
    transactions: [row],
  } = await dashboard(db, "afstem", 1, "", "");
  expect(row.transfers).toEqual([{ ids: [transfer.id], day: "2024-02-01", recipient: "Evidence Action", earmark: "andet", amount: 250 }]);
  await matchTransfers(db, row.id, [transfer.id]);
  expect(await voucher(db, row.id)).toMatchObject({ fee: 150, totals: [{ earmark: "andet", amount: -250 }] });
});

test("A changed bank text updates an open row instead of duplicating it, and never alters a matched row", async () => {
  const db = await client;
  const { code } = await register("once");
  await db.query("insert into bank_rule(description) values ('john *')");
  await importStatement(db, csv([`01.01.2024;Betaling;01.01.2024;500,00;500,00`, `02.01.2024;John Smith;02.01.2024;200,00;700,00`]));
  const edited = csv([`01.01.2024;${code};01.01.2024;500,00;500,00`, `02.01.2024;${code};02.01.2024;200,00;700,00`]);
  expect(await importStatement(db, edited)).toEqual({ added: 0, matched: 2 });
  expect(await importStatement(db, csv([`01.01.2024;Something else;01.01.2024;500,00;500,00`]))).toEqual({ added: 0, matched: 0 });
  expect((await db.query("select description,matched_at is not null as matched from bank_transaction order by booked")).rows).toEqual([
    { description: code, matched: true },
    { description: code, matched: true },
  ]);
});

test("A donor rule added on the rules page matches open rows right away and requires a known code", async () => {
  const db = await client;
  const { code } = await register("once");
  await importStatement(db, csv([line(1, "Fra John Smith", 500)]));
  await expect(addRule(db, "fra john smith", "d-zzzz")).rejects.toThrow("ingen bankoverførsel");
  await expect(addRule(db, "fra john*", code)).rejects.toThrow("kan ikke indeholde *");
  expect(await addRule(db, "  FRA John  Smith ", code.toUpperCase())).toBe(1);
  expect((await db.query("select matched_rule from bank_transaction where matched_at is not null and kind='bank'")).rows).toEqual([
    { matched_rule: "fra john smith" },
  ]);
});

test("Donor rule stats count older manual matches once per bank row and exclude matches to another code", async () => {
  const db = await client;
  const { id, code } = await register("once");
  const other = await register("once");
  await db.query(`insert into charge(donation_id,status,created_at) values
    ($1,'charged','2024-01-01'),($1,'charged','2024-03-01'),($1,'charged','2024-03-01')`, [id]);
  await importStatement(db, csv([
    line(1, "Fra John Smith", 500),
    line(3, "FRA   JOHN SMITH", 1000, 1500),
    line(5, "Fra John Smith", 500, 2000),
  ]));
  const { rows: [, march, may] } = await db.query("select id from bank_transaction order by booked");
  await manualMatch(db, march.id, code, null);
  await manualMatch(db, may.id, other.code, null);
  await addRule(db, "fra john smith", code);

  expect((await dashboard(db, "regler", 1, "", "")).rules).toEqual([
    { description: "fra john smith", bank_msg: code, use_count: 2, last_booked: "2024-03-01" },
  ]);
});

test("Removing a rule reopens rows it ignored, and rule-based matches are marked as guesses", async () => {
  const db = await client;
  const { code } = await register();
  await db.query("insert into bank_rule(description,bank_msg) values ('fra john smith',$1),('til *',null),('rente',null),('z-*',null)", [code]);
  await importStatement(db, csv([
    line(1, "Fra John Smith", 500),
    line(2, "Til AMF", -100, 400),
    line(3, "Til Malaria Consortium", -100, 300),
    line(4, code, 500, 800),
    line(5, "Z-postering", -100, 700),
  ]));
  const history = await dashboard(db, "historik", 1, "", "");
  expect(history.transactions.map((t) => [t.description, t.matched_rule])).toEqual([
    ["Z-postering", "z-*"],
    [code, null],
    ["Til Malaria Consortium", "til *"],
    ["Til AMF", "til *"],
    ["Fra John Smith", "fra john smith"],
  ]);
  expect((await dashboard(db, "regler", 1, "", "")).rules).toEqual([
    { description: "fra john smith", bank_msg: code, use_count: 1, last_booked: "2024-01-01" },
    { description: "z-*", bank_msg: null, use_count: 1, last_booked: "2024-05-01" },
    { description: "til *", bank_msg: null, use_count: 2, last_booked: "2024-03-01" },
    { description: "rente", bank_msg: null, use_count: 0, last_booked: null },
  ]);
  expect(await removeRule(db, "fra john smith")).toBeNull();
  expect((await dashboard(db, "regler", 1, "", "")).rules.some((r) => r.description === "fra john smith")).toBe(false);
  await addRule(db, "til amf", null);
  expect(await removeRule(db, "til *")).toBe(1);
  expect((await dashboard(db, "afstem", 1, "", "")).transactions.map((t) => t.description)).toEqual(["Til Malaria Consortium"]);
});

test("An existing unlinked payment on the same day ranks above new donations with the same amount", async () => {
  const db = await client;
  const { code, id } = await register("once", 300);
  await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2022-11-02')`, [id]);
  await db.query("update donation set created_at='2022-10-01' where id=$1", [id]);
  const other = await register("once", 300);
  await db.query("update donation set created_at='2022-10-20' where id=$1", [other.id]);
  await importStatement(db, csv([`02.11.2022;Fra en donor;02.11.2022;300,00;300,00`]));
  const {
    transactions: [row],
  } = await dashboard(db, "afstem", 1, "", "");
  expect(row.suggestions?.[0]).toEqual({ code, name: "Test Nielsen", amount: 300, reasons: ["betaling registreret 02.11.2022", "samme beløb"] });
});

test("Suggestions explain why a donation may fit an unknown deposit", async () => {
  const db = await client;
  const { code } = await register("monthly", 300);
  await importStatement(db, csv([line(1, code, 300, 300), line(2, code.slice(0, 5).toUpperCase(), 300, 600), line(3, "Fra Test Nielsen", 300, 900)]));
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  expect(transactions.map((t) => t.suggestions?.[0])).toEqual([
    { code, name: "Test Nielsen", amount: 300, reasons: ["koden ligner", "månedlig betaling forventet", "samme beløb"] },
    { code, name: "Test Nielsen", amount: 300, reasons: ["navnet står i teksten", "samme beløb"] },
  ]);
});

test("A Clearhaus payout also matches card payments that were made through Scanpay", async () => {
  const db = await client;
  const d = await db.query(
    `select id from register_donation(p_amount=>200,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'test@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',200)))`,
  );
  await db.query("update donation set gateway='Scanpay' where id=$1", [d.rows[0].id]);
  const c = await db.query(`insert into charge(donation_id,status) values($1,'charged') returning short_id`, [d.rows[0].id]);
  await importStatement(db, csv([line(1, "CLEARHAUS", 195, 195)]));
  const {
    rows: [row],
  } = await db.query("select id,booked::text,description,kind,19500 as cents from bank_transaction where kind='clearhaus'");
  expect(await receive(db, row, { key: "clearhaus:2", fee: 500, captures: [{ reference: c.rows[0].short_id, cents: 20000 }] })).toBe(true);
});

test("A bank row whose text was lost is linked to the one existing payment with that amount, but never creates one", async () => {
  const db = await client;
  const { id } = await register("once", 300);
  await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-30')`, [id]);
  expect(await importStatement(db, csv([line(2, "OVERFØRSEL", 300, 300), line(2, "Overførsel", 777, 1077)]))).toEqual({ added: 2, matched: 1 });
  expect((await db.query("select amount,matched_rule from bank_transaction where matched_at is not null and kind='bank'")).rows).toEqual([
    { amount: 300, matched_rule: "overførsel" },
  ]);
  expect((await db.query("select count(*)::int as n from charge")).rows[0].n).toBe(1);
});

test("A bank row matched to a provider payout becomes that payout", async () => {
  const db = await client;
  const d = await db.query(
    `select id from register_donation(p_amount=>200,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'test@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',200)))`,
  );
  const c = await db.query(`insert into charge(donation_id,status) values($1,'charged') returning short_id`, [d.rows[0].id]);
  await importStatement(db, csv([line(1, "OVERFØRSEL", 195, 195)]));
  const {
    rows: [row],
  } = await db.query("select id,booked::text,description,'clearhaus' as kind,19500 as cents from bank_transaction where kind='bank'");
  const settlement = { key: "clearhaus:3", fee: 500, captures: [{ reference: c.rows[0].short_id, cents: 20000 }] };
  expect(await receive(db, row, settlement)).toBe(true);
  expect((await db.query("select kind,settlement from bank_transaction where id=$1", [row.id])).rows[0]).toEqual({
    kind: "clearhaus",
    settlement: "clearhaus:3",
  });
});

test("A MobilePay QR payout is matched by hand to the QR donor's payments, with the difference booked as fee", async () => {
  const db = await client;
  const ids = [];
  for (const amount of [50, 100]) {
    const d = await db.query(
      `select id from register_donation(p_amount=>$1,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'MobilePay',p_tax_deductible=>false,p_email=>'mobilepay-qr',p_name=>'Anonymous',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',$1::numeric)))`,
      [amount],
    );
    const c = await db.query(`insert into charge(donation_id,status,created_at) values($1,'charged','2024-02-28') returning id`, [d.rows[0].id]);
    ids.push(c.rows[0].id);
  }
  await importStatement(db, csv([`01.03.2024;02000282080013103264;01.03.2024;148,50;148,50`]));
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  expect(transactions[0]).toMatchObject({ kind: "mobilepay_qr", suggestions: null });
  expect(transactions[0].qr?.map((q) => q.amount).sort()).toEqual([100, 50]);
  await expect(matchQrPayments(db, transactions[0].id, [ids[0]])).rejects.toThrow("mindre end udbetalingen");
  await matchQrPayments(db, transactions[0].id, ids);
  expect(await voucher(db, transactions[0].id)).toMatchObject({ fee: 1.5, totals: [{ earmark: "andet", amount: 150 }] });
  expect((await dashboard(db, "oversigt", 1, "", "")).checks?.settlementMismatches).toBe(0);

  await db.query("update bank_transaction set fee=0.50 where id=$1", [transactions[0].id]);
  const { checks } = await dashboard(db, "oversigt", 1, "", "");
  expect(checks?.settlementMismatches).toBe(1);
  expect(checks?.settlementMismatchRows).toMatchObject([
    { id: transactions[0].id, kind: "mobilepay_qr", gross: 150, fee: 0.5, amount: 148.5, difference: 1 },
  ]);
});

test("A capture repeated by the provider is matched to the original payment and a replacement marked with duplicate_of", async () => {
  const db = await client;
  const d = await db.query(
    `select id from register_donation(p_amount=>100,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'test@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',100)))`,
  );
  const c = await db.query(`insert into charge(donation_id,status) values($1,'charged') returning short_id`, [d.rows[0].id]);
  await importStatement(db, csv([line(1, "CLEARHAUS", 195, 195)]));
  const {
    rows: [row],
  } = await db.query("select id,booked::text,description,kind,19500 as cents from bank_transaction where kind='clearhaus'");
  const capture = { reference: c.rows[0].short_id, cents: 10000 };
  const settlement = { key: "clearhaus:4", fee: 500, captures: [capture, capture] };
  await expect(receive(db, row, settlement)).rejects.toMatchObject({
    details: expect.arrayContaining([`${capture.reference} · 100,00 kr: optræder 2 gange, men passer kun på 1 betaling(er)`]),
  });
  await db.query(`insert into charge(donation_id,status,gateway_metadata) values($1,'charged',jsonb_build_object('duplicate_of',$2::text))`, [
    d.rows[0].id,
    capture.reference,
  ]);
  expect(await receive(db, row, settlement)).toBe(true);
  expect((await voucher(db, row.id)).charges).toHaveLength(2);
});

test("A bank row with a lost text can be matched to MobilePay QR payments and becomes a QR payout", async () => {
  const db = await client;
  const d = await db.query(
    `select id from register_donation(p_amount=>200,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'MobilePay',p_tax_deductible=>false,p_email=>'mobilepay-qr',p_name=>'Anonymous',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',200)))`,
  );
  const c = await db.query(`insert into charge(donation_id,status,created_at) values($1,'charged','2025-05-05') returning id`, [d.rows[0].id]);
  await importStatement(db, csv([`07.05.2025;Overførsel;07.05.2025;198,02;198,02`]));
  const {
    transactions: [row],
  } = await dashboard(db, "afstem", 1, "", "");
  expect(row.qr?.map((q) => q.ids[0])).toEqual([c.rows[0].id]);
  await matchQrPayments(db, row.id, [c.rows[0].id]);
  expect((await db.query("select kind,fee from bank_transaction where id=$1", [row.id])).rows[0]).toEqual({ kind: "mobilepay_qr", fee: 1.98 });
});

test("SQL-seeded transfers from another account do not affect the bank balance", async () => {
  const db = await client;
  const { code } = await register("once");
  await db.query(`insert into charge(donation_id,status,created_at) select id,'charged','2024-01-01' from donation`);
  await importStatement(db, csv([line(1, code, 500, 500), line(2, "Til højrente", -400, 100)]));
  const {
    rows: [payment],
  } = await db.query("select id,donation_id from charge");
  const {
    rows: [transfer],
  } = await db.query(`insert into transfer(recipient,earmark,created_at) values ('Evidence Action','andet','2024-02-10') returning id`);
  await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'andet',250)`, [
    payment.id,
    payment.donation_id,
    transfer.id,
  ]);
  const { rows: [{ id }] } = await db.query(`insert into bank_transaction
    (booked,value_date,description,amount,balance,occurrence,kind,historical,matched_at,fee)
    values ('2024-02-10','2024-02-10','Betalt fra højrentekontoen',-250,0,-1,'external',true,now(),0) returning id`);
  await db.query("update transfer set bank_transaction_id=$1 where id=$2", [id, transfer.id]);
  expect((await voucher(db, id)).totals).toEqual([{ earmark: "andet", amount: -250 }]);
  expect((await db.query("select balance,earmarked from bank_budget")).rows[0]).toEqual({ balance: 100, earmarked: 0 });
  expect((await dashboard(db, "afstem", 1, "", "")).transfers).toEqual([]);
  await expect(importStatement(db, csv([line(3, code, 500, 600)]))).rejects.toThrow("overlapper");
});

test("When a saved rule cannot create the payment, the reason is shown on the row", async () => {
  const db = await client;
  const { code } = await register("monthly", 200);
  await register("monthly", 300).then(({ id }) => db.query("update donation set gateway_metadata=jsonb_build_object('bank_msg',$1::text) where id=$2", [code, id]));
  await db.query("insert into bank_rule(description,bank_msg) values ('john smith',$1)", [code]);
  await importStatement(db, csv([line(1, "John Smith", 200)]));
  const {
    transactions: [row],
  } = await dashboard(db, "afstem", 1, "", "");
  expect(row.problem).toBe(`Reglen «john smith» → ${code} kunne ikke bruges: koden har flere aktive månedlige donationer.`);
});

test("A bulk payout must balance and keeps work and growth, membership, and fees separate", async () => {
  const db = await client;
  const refs = [];
  for (const recipient of ["medlemskab", "andet", "drift", "andet"]) {
    const d = await db.query(
      `select id from register_donation(p_amount=>500,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'test@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient',$1::text,'amount',500)))`,
      [recipient],
    );
    const c = await db.query(`insert into charge(donation_id,status) values($1,'charged') returning short_id`, [d.rows[0].id]);
    refs.push({ reference: c.rows[0].short_id, cents: 50000 });
  }
  await importStatement(db, csv([line(1, "CLEARHAUS", 1400, 1400)]));
  const {
    rows: [row],
  } = await db.query("select id,booked::text,description,kind,140000 as cents from bank_transaction where kind='clearhaus'");
  expect((await db.query("select available from bank_budget")).rows[0].available).toBeNull();
  const s = { key: "clearhaus:1", fee: 10000, captures: refs.slice(0, 3) };
  await expect(receive(db, row, { ...s, fee: 100 })).rejects.toThrow("stemmer ikke");
  await expect(receive(db, row, { ...s, captures: [refs[0], refs[1], { reference: "unknown", cents: 50000 }] })).rejects.toMatchObject({
    message: "1 af 3 betalinger kunne ikke matches.",
    details: ["1 × findes ikke i databasen", "", "unknown · 500,00 kr: findes ikke i databasen"],
  });
  expect((await db.query("select * from charge where received_at is not null")).rowCount).toBe(0);
  expect(await receive(db, row, s)).toBe(true);
  expect(await receive(db, row, s)).toBe(false);
  expect((await db.query("select available,fee_shortfall from bank_budget")).rows[0]).toEqual({ available: 900, fee_shortfall: -100 });
  const data = await voucher(db, row.id);
  expect(data.fee).toBe(100);
  expect(data.totals).toEqual([
    { earmark: "andet", amount: 500 },
    { earmark: "medlemskab", amount: 500 },
    { earmark: "drift", amount: 500 },
  ]);
  expect((await pdf(data)).subarray(0, 4).toString()).toBe("%PDF");
  expect((await db.query("select received,earmark,dkk_total from pending_by_receipt order by received,earmark::text")).rows).toEqual([
    { received: false, earmark: "andet", dkk_total: 500 },
    { received: true, earmark: "andet", dkk_total: 500 },
    { received: true, earmark: "drift", dkk_total: 500 },
    { received: true, earmark: "medlemskab", dkk_total: 500 },
  ]);
});

test("Control flags payments that never arrive, stale or unfunded transfers, and earmarks that do not add up, ignoring placeholders", async () => {
  const db = await client;
  const { code } = await register("once");
  const {
    rows: [card],
  } = await db.query(
    `select id from register_donation(p_amount=>500,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'card@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','myggenet','amount',500)))`,
  );
  const {
    rows: [charge],
  } = await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-05') returning id`, [card.id]);
  await importStatement(db, csv([line(1, code, 500, 500), line(3, "rente", 10, 510)]));
  const {
    rows: [transfer],
  } = await db.query(`insert into transfer(recipient,earmark,created_at) values ('Against Malaria Foundation','myggenet','2024-03-01') returning id`);
  await db.query(`insert into charge_transfer(charge_id,donation_id,transfer_id,earmark,amount) values ($1,$2,$3,'myggenet',500)`, [
    charge.id,
    card.id,
    transfer.id,
  ]);
  await db.query(`insert into transfer(recipient,earmark,created_at) values ('Evidence Action','andet','2024-01-10'),('Evidence Action','andet','9999-12-31')`);
  const before = await dashboard(db, "oversigt", 1, "", "");
  expect(before.expected).toEqual(expect.arrayContaining([{ earmark: "andet", amount: 250 }, { earmark: "drift", amount: 250 }]));
  expect(before.checks).toMatchObject({ transfers: 1, unreceived: 1, unfunded: 1, legacy: 0, earmarks: [{ earmark: "myggenet", expected: 500, actual: 0 }] });
  await db.query("update charge set bank_transaction_id=(select id from bank_transaction where description='rente'),received_at='2024-03-01' where id=$1", [charge.id]);
  const after = await dashboard(db, "oversigt", 1, "", "");
  expect(after.checks).toMatchObject({ transfers: 1, unreceived: 0, unfunded: 0, earmarks: [] });
});

test("A bank row without text does not take a payment that another open row with the same amount may own", async () => {
  const db = await client;
  const { id, code } = await register("once");
  await db.query(`insert into charge(donation_id,status,created_at) values ($1,'charged','2024-01-05')`, [id]);
  await importStatement(db, csv(["05.01.2024;FRA TEST NIELSEN;05.01.2024;500,00;500,00", "06.01.2024;Overførsel;06.01.2024;500,00;1000,00"]));
  expect((await db.query("select count(*)::int as n from charge where received_at is not null")).rows[0].n).toBe(0);
  const { transactions } = await dashboard(db, "afstem", 1, "", "");
  expect(transactions.map((t) => t.description)).toEqual(["FRA TEST NIELSEN", "Overførsel"]);
  await manualMatch(db, transactions[0].id, code, null);
});
