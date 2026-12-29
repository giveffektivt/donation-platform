import { afterEach, beforeEach, expect, test } from "vitest";
import {
  adminGavebreve,
  changeAdminGavebrevStatus,
  createAdminGavebrev,
  saveAdminGavebrevCheckin,
  saveAdminGavebrevTaxChoice,
  stopAdminGavebrev,
} from "src/admin/gavebrev";
import { dbClient } from "src/db/client";

const client = dbClient();
beforeEach(async () => {
  await (await client).query("begin");
});
afterEach(async () => {
  await (await client).query("rollback");
});

const input = (data: Record<string, string>) => (key: string) => data[key] ?? "";
const donor = { name: "Test Donor", email: "donor@example.org", tin: "1111111111" };

test("tiered promises require a threshold and keep verified income ahead of later estimates", async () => {
  const db = await client;
  const { currentYear } = await adminGavebreve(db);
  const year = String(currentYear);
  const agreement = await createAdminGavebrev(db, input({ ...donor, year, type: "percentage", amount: "10", minimum: "200000", upper_rate: "5" }));
  expect((await adminGavebreve(db)).groups[0].annual).toEqual([]);
  await changeAdminGavebrevStatus(db, agreement.id, "created", "signed");
  const save = (source: string, value: string) => saveAdminGavebrevCheckin(db, agreement.donor_id, year, source, value);
  await save("income_inferred", "500000");
  expect((await adminGavebreve(db)).groups[0].annual[0].promised).toBeNull();
  await expect(save("percentage_tier_threshold", "100000")).rejects.toThrow("Tringrænsen");
  await save("percentage_tier_threshold", "400000");
  expect((await adminGavebreve(db)).groups[0].annual).toEqual([{ year: currentYear, promised: 25000, donated: 0, aconto_debt: -25000 }]);
  await save("income_verified", "0");
  await save("income_preliminary", "600000");
  const [
    {
      donors: [row],
      annual,
    },
  ] = (await adminGavebreve(db)).groups;
  expect(row.checkins[0]).toMatchObject({ income_inferred: 500000, income_preliminary: 600000, income_verified: 0, tier_threshold: 400000 });
  expect(annual[0].promised).toBe(0);
});

test("a stopped unconditional agreement keeps its older missing proof, even without a check-in", async () => {
  const db = await client;
  const { currentYear } = await adminGavebreve(db);
  const oldYear = String(currentYear - 2);
  const agreement = await createAdminGavebrev(db, input({ ...donor, year: oldYear, type: "amount", amount: "1000" }));
  await changeAdminGavebrevStatus(db, agreement.id, "created", "signed");
  await stopAdminGavebrev(db, agreement.id);
  const before = (await adminGavebreve(db)).groups[0].donors[0];
  expect(before.agreements).toMatchObject([{ status: "signed", ended: true }]);
  expect(before.checkins.find((c) => c.year === Number(oldYear))?.proof_overdue).toBe(true);
  const { rows } = await db.query("select missing_gavebrev_income_proof from kpi");
  expect(rows).toEqual([{ missing_gavebrev_income_proof: 1 }]);
  await saveAdminGavebrevCheckin(db, agreement.donor_id, oldYear, "income_verified", "200000");
  const [
    {
      annual,
      donors: [after],
    },
  ] = (await adminGavebreve(db)).groups;
  expect(annual.find((a) => a.year === Number(oldYear))?.promised).toBe(1000);
  expect(after.checkins.find((c) => c.year === Number(oldYear))?.proof_overdue).toBe(false);
});

test("saving income on a fixed agreement refreshes the following year's estimate until the donor reports their own income", async () => {
  const db = await client;
  const { currentYear } = await adminGavebreve(db);
  const year = String(currentYear - 1);
  const agreement = await createAdminGavebrev(db, input({ ...donor, year, type: "amount", amount: "1000" }));
  await changeAdminGavebrevStatus(db, agreement.id, "created", "signed");
  const id = agreement.donor_id;
  const next = async () => (await adminGavebreve(db)).groups[0].donors[0].checkins.find((c) => c.year === currentYear);
  await saveAdminGavebrevCheckin(db, id, year, "income_preliminary", "300000");
  expect((await next())?.income_inferred).toBe(300000);
  await saveAdminGavebrevCheckin(db, id, year, "income_verified", "310000");
  expect((await next())?.income_inferred).toBe(310000);
  await saveAdminGavebrevCheckin(db, id, String(currentYear), "income_preliminary", "330000");
  await saveAdminGavebrevCheckin(db, id, year, "income_verified", "320000");
  expect(await next()).toMatchObject({ income_inferred: 310000, income_preliminary: 330000 });
});

test("surplus tax choices are available on fixed agreements and do not change the promise", async () => {
  const db = await client;
  const { currentYear } = await adminGavebreve(db);
  const year = String(currentYear);
  const agreement = await createAdminGavebrev(db, input({ ...donor, year, type: "amount", amount: "2000" }));
  await changeAdminGavebrevStatus(db, agreement.id, "created", "signed");
  const get = async () => (await adminGavebreve(db)).groups[0];
  expect((await get()).donors[0].checkins[0].limit_normal_donation).toBe(0);
  for (const [choice, limit] of [
    ["deduction", null],
    ["advance", 0],
  ] as const) {
    await saveAdminGavebrevTaxChoice(db, agreement.donor_id, year, choice);
    const group = await get();
    expect(group.donors[0].checkins[0].limit_normal_donation).toBe(limit);
    expect(group.annual[0].promised).toBe(2000);
  }
});

test.each([
  { scope: "reporting years", yearsAgo: 0 },
  { scope: "expired agreement outside reporting years", yearsAgo: 2 },
])("$scope: balances include carry-over and surplus tax choices", async ({ yearsAgo }) => {
  const db = await client;
  const { currentYear } = await adminGavebreve(db);
  const latest = currentYear - yearsAgo;
  const previous = latest - 1;
  const agreement = await createAdminGavebrev(db, input({ ...donor, year: String(previous), type: "percentage", amount: "2.5" }));
  await changeAdminGavebrevStatus(db, agreement.id, "created", "signed");
  if (yearsAgo) await db.query("update gavebrev set stopped_at = make_date($2, 1, 1) where id = $1", [agreement.id, latest + 1]);
  const id = agreement.donor_id;
  for (const year of [previous, latest]) {
    await saveAdminGavebrevCheckin(db, id, String(year), "income_verified", "400000");
  }
  await db.query(
    `with payments as (
    insert into donation(donor_id, amount, frequency, method, gateway, tax_deductible)
    values ($1, 14000, 'once', 'Bank transfer', 'Bank transfer', true),
      ($1, 7000, 'once', 'Bank transfer', 'Bank transfer', true)
    returning id, amount
  ) insert into charge(donation_id, status, created_at)
    select id, 'charged', make_date(case when amount = 14000 then $2::int else $3::int end, 1, 2) from payments`,
    [id, previous, latest],
  );
  const get = async () => (await adminGavebreve(db)).groups[0].annual;
  expect(await get()).toMatchObject([
    { year: latest, donated: 7000, aconto_debt: 1000 },
    { year: previous, donated: 14000, aconto_debt: 4000 },
  ]);
  await db.query("insert into max_tax_deduction (year, value) values ($1, 17000)", [previous]);
  await saveAdminGavebrevTaxChoice(db, id, String(previous), "deduction");
  const annual = await get();
  expect(annual).toMatchObject([
    { year: latest, aconto_debt: -3000 },
    { year: previous, aconto_debt: 0 },
  ]);
  const { rows } = await db.query("select year, aconto_debt from annual_tax_report_gavebrev_results where tin = '111111-1111'");
  expect(rows.length > 0).toBe(!yearsAgo);
  for (const row of rows) expect(annual.find((a) => a.year === row.year)?.aconto_debt).toBe(row.aconto_debt);
});

test("donor history counts eligible payments only in their year and once across emails with the same tax ID", async () => {
  const db = await client;
  const { currentYear } = await adminGavebreve(db);
  const year = String(currentYear - 1);
  for (const email of [donor.email, "alias@example.org"]) {
    const agreement = await createAdminGavebrev(db, input({ ...donor, email, year, type: "amount", amount: "1000" }));
    await changeAdminGavebrevStatus(db, agreement.id, "created", "signed");
  }
  await db.query(
    `with payments as (
    insert into donation(donor_id, amount, frequency, method, gateway, tax_deductible)
    select d.id, amounts.amount, 'once', 'Bank transfer', 'Bank transfer', amounts.deductible
    from donor d cross join (values (800, true), (50, false), (2100, true)) amounts(amount, deductible)
    where d.email = 'alias@example.org'
    returning id, amount
  ) insert into charge(donation_id, status, created_at)
    select id, 'charged', make_date(case when amount = 2100 then $1 + 1 else $1 end, 1, 1) from payments`,
    [year],
  );
  const { groups } = await adminGavebreve(db);
  expect(groups).toHaveLength(1);
  expect(groups[0].donors).toHaveLength(2);
  expect(groups[0].annual).toMatchObject([
    { year: currentYear, promised: 2000, donated: 2100 },
    { year: currentYear - 1, promised: 2000, donated: 800 },
  ]);
});
