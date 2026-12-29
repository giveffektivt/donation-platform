import { afterEach, beforeEach, expect, test } from "vitest";
import {
  ChargeStatus,
  DonationFrequency,
  DonationRecipient,
  GavebrevStatus,
  GavebrevType,
  PaymentMethod,
  registerDonationViaQuickpay,
  registerGavebrev,
  setGavebrevStatus,
} from "src";
import { adminSkat, closeSkatExport, confirmGaveskema, correctSkatCpr, mergeSkatDonor, prepareSkatExport, taxCsv } from "src/admin/skat";
import { dbClient } from "src/db/client";
import { insertChargeWithCreatedAt } from "./repository";

const client = dbClient();
beforeEach(async () => { await (await client).query("begin"); });
afterEach(async () => { await (await client).query("rollback"); });

async function donate(year: number, tin: string, amount: number, email = `${tin}@example.org`, taxDeductible = true) {
  const db = await client;
  const donation = await registerDonationViaQuickpay(db, {
    email, tin, amount, taxDeductible,
    frequency: DonationFrequency.Once, method: PaymentMethod.CreditCard,
    earmarks: [{ recipient: DonationRecipient.SmartFordeling, amount }],
  });
  await insertChargeWithCreatedAt(db, {
    donation_id: donation.id, status: ChargeStatus.Charged,
    created_at: new Date(Date.UTC(year, 0, 5)),
  });
  return donation;
}

test("confirmation records the downloaded CSV, and subsequent corrections are signed deltas including removals", async () => {
  const db = await client;
  const { year } = await adminSkat(db);
  await donate(year, "010101-1232", 1000);
  const removed = await donate(year, "020202-0123", 600);
  await prepareSkatExport(db, String(year));
  const draft = (await adminSkat(db)).draft!;
  expect(taxCsv(draft)).toBe([
    `0001;42490903;${year}00001;Giv Effektivt`,
    `2262;42490903;0101011232;${year};;1000;A;;0`,
    `2262;42490903;0202020123;${year};;600;A;;0`,
    "9998;42490903;4",
    "",
  ].join("\r\n"));

  await donate(year, "010101-1232", 200);
  await donate(year, "12345678", 300);
  await db.query("update charge set status = 'refunded' where donation_id = $1", [removed.id]);
  await closeSkatExport(db, draft.id, true);
  await expect(closeSkatExport(db, draft.id, true)).rejects.toThrow();
  const afterInitial = await adminSkat(db);
  expect(afterInitial.tax?.rows).toMatchObject([
    { donor_cpr: "0101011232", total: "200", rettekode: 1 },
    { donor_cpr: "0202020123", total: "-600", rettekode: 1 },
    { donor_cpr: "12345678", total: "300", rettekode: 1 },
  ]);
  expect(afterInitial.tax?.total).toBe("-100");
  await prepareSkatExport(db, String(year));
  await closeSkatExport(db, (await adminSkat(db)).draft!.id, true);
  expect((await adminSkat(db)).tax?.rows).toEqual([]);
});

test("gaveskema reconfirmation is only available after the reported figures change", async () => {
  const db = await client;
  const { year, gaveskema } = await adminSkat(db);
  await confirmGaveskema(db, gaveskema.version);
  expect((await adminSkat(db)).gaveskema.changed).toBe(false);
  await donate(year, "010101-1232", 250);
  await donate(year - 1, "010101-1232", 500);
  await donate(year, "020202-0123", 100, "other@example.org", false);
  const changed = (await adminSkat(db)).gaveskema;
  expect(changed).toMatchObject({ changed: true, previous: { amount_donated_a: "0" },
    current: { amount_donated_a: "250", amount_donated_total: "350" } });
  await expect(confirmGaveskema(db, gaveskema.version)).rejects.toThrow();
  await confirmGaveskema(db, changed.version);
  expect((await adminSkat(db)).gaveskema.changed).toBe(false);
});

test("CPR warnings cover charged donations through now, even when they are not tax deductible", async () => {
  const db = await client;
  const { year } = await adminSkat(db);
  const recent = await donate(year, "010101-9876", 150, "recent@example.org", false);
  const future = await donate(year, "020202-0123", 100);
  const refunded = await donate(year, "111111-1111", 100);
  await donate(year - 1, "010101-9876", 100, "old@example.org");
  await db.query(`update charge set created_at = now() where donation_id = $1`, [recent.id]);
  await db.query(`update charge set created_at = now() + interval '1 day' where donation_id = $1`, [future.id]);
  await db.query(`update charge set status = 'refunded' where donation_id = $1`, [refunded.id]);
  expect((await adminSkat(db)).invalid).toMatchObject([{ id: recent.donor_id }]);
});

test("manual CPR correction validates the new number and preserves the existing donor record", async () => {
  const db = await client;
  const { year } = await adminSkat(db);
  const previous = "010101-9876";
  const email = "manual@example.org";
  const wrong = await donate(year, previous, 800, email);
  await donate(year, "311299-1238", 200, email);
  expect((await adminSkat(db)).invalid).toMatchObject([{ id: wrong.donor_id, suggestions: [] }]);

  await expect(correctSkatCpr(db, wrong.donor_id, previous, "12345678")).rejects.toThrow("10 cifre");
  await expect(correctSkatCpr(db, wrong.donor_id, previous, "0101011233")).rejects.toThrow("kontrolcifferprøven");
  await expect(correctSkatCpr(db, wrong.donor_id, previous, "3112991238")).rejects.toThrow("allerede en donorprofil");
  await correctSkatCpr(db, wrong.donor_id, previous, "0101011232");
  const { rows } = await db.query(`select donor_id, tin from donation join donor on donor.id = donation.donor_id where donation.id = $1`, [wrong.id]);
  expect(rows).toEqual([{ donor_id: wrong.donor_id, tin: "010101-1232" }]);
  expect((await adminSkat(db)).invalid).toEqual([]);
});

test("CPR suggestions allow four wrong digits but require the same email, and merging preserves reported income and donor details", async () => {
  const db = await client;
  const { year } = await adminSkat(db);
  const email = "donor@example.org";
  const wrong = await donate(year, "010101-9876", 800, email);
  const right = await donate(year, "010101-1232", 200, email);
  await donate(year, "010101-1232", 100, "other@example.org");
  await donate(year, "12345678", 60);
  const agreement = await registerGavebrev(db, {
    email, tin: "010101-9876", name: "Test Donor", type: GavebrevType.Percentage,
    amount: 10, started_at: new Date(Date.UTC(year, 0, 1)), stopped_at: new Date(Date.UTC(year + 10, 0, 1)),
  });
  await setGavebrevStatus(db, agreement.id, GavebrevStatus.Signed);
  await db.query(`insert into gavebrev_checkin (donor_id, year, income_inferred, limit_normal_donation) values ($1, $2, 5000, 0)`, [wrong.donor_id, year]);
  await db.query(`insert into gavebrev_checkin (donor_id, year, income_preliminary, limit_normal_donation) values ($1, $2, 6000, 0)`, [right.donor_id, year]);
  const before = await adminSkat(db);
  expect(before.invalid).toMatchObject([{ id: wrong.donor_id, suggestions: [{ id: right.donor_id }] }]);
  expect(before.income.filter((donor) => donor.missing_estimate)).toMatchObject([{ id: wrong.donor_id }]);

  await db.query(`update gavebrev_checkin set income_inferred = 9000 where donor_id = $1 and year = $2`, [right.donor_id, year]);
  await expect(mergeSkatDonor(db, wrong.donor_id, right.donor_id)).rejects.toThrow("modstridende gavebrevsoplysninger");
  const unchanged = await db.query(`select donor_id from donation where id = $1
    union all select donor_id from gavebrev where id = $2`, [wrong.id, agreement.id]);
  expect(unchanged.rows).toEqual([{ donor_id: wrong.donor_id }, { donor_id: wrong.donor_id }]);
  await db.query(`update gavebrev_checkin set income_inferred = null where donor_id = $1 and year = $2`, [right.donor_id, year]);

  await db.query(`update donor set name = 'Test Donor', address = 'Testvej 1', postcode = '8000', city = 'Aarhus',
    country = 'DK', birthday = '2001-01-01' where id = $1`, [wrong.donor_id]);
  await db.query(`update donor set name = 'Target Donor', address = '  ', postcode = '' where id = $1`, [right.donor_id]);

  await mergeSkatDonor(db, wrong.donor_id, right.donor_id);
  const profiles = await db.query(`select id, name, email, tin, address, postcode, city, country, birthday::text
    from donor where id in ($1, $2)`, [wrong.donor_id, right.donor_id]);
  expect(profiles.rows).toEqual([{
    id: right.donor_id, name: "Target Donor", email, tin: "010101-1232",
    address: "Testvej 1", postcode: "8000", city: "Aarhus", country: "DK", birthday: "2001-01-01",
  }]);
  const after = await adminSkat(db);
  expect(after.invalid).toEqual([]);
  expect(after.income.some((donor) => donor.missing_estimate)).toBe(false);
  const { rows } = await db.query(`select d.donor_id, c.income_inferred, c.income_preliminary
    from donation d join gavebrev g using (donor_id) join gavebrev_checkin c using (donor_id)
    where d.id = $1 and g.id = $2 and c.year = $3`, [wrong.id, agreement.id, year]);
  expect(rows).toEqual([{ donor_id: right.donor_id, income_inferred: 5000, income_preliminary: 6000 }]);
});
