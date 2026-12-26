import { afterEach, expect, test, vi } from "vitest";
import { RateLimited, clearhaus, mobilepay, reconcileProviders } from "src/admin/settlements";
import { dbExecuteInTransaction } from "src/db/client";

const base = "https://payments.example.org";
function responses(data: Record<string, unknown>) {
  vi.stubGlobal("fetch", async (url: string) => {
    const path = url.slice(base.length);
    if (!Object.hasOwn(data, path)) throw new Error(`Unexpected request: ${path}`);
    return Response.json(data[path]);
  });
}

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
});

const mobilepayEnv = () =>
  vi
    .stubEnv("MOBILEPAY_BASEURL", base)
    .stubEnv("MOBILEPAY_CLIENT_ID", "client")
    .stubEnv("MOBILEPAY_CLIENT_SECRET", "secret")
    .stubEnv("MOBILEPAY_LEDGER_ID", "77");
const feed = "/report/v2/ledgers/77/funds/feed";
const ledgers = {
  "/accesstoken/get": { access_token: "token" },
  "/settlement/v1/ledgers": { items: [{ ledgerId: "77", currency: "DKK" }] },
};

test("MobilePay reads the entire paged funds feed, finds the payout by bank reference and deducts that day's fees", async () => {
  mobilepayEnv();
  const reference = "03000000000010412261";
  const payout = { entryType: "payout-scheduled", amount: -9875, pspReference: "77-01", reference, balanceAfter: 0, ledgerDate: "2026-12-04" };
  responses({
    ...ledgers,
    [feed]: { items: [{ entryType: "capture", reference: "t_631791541", amount: 10000, balanceBefore: 0, ledgerDate: "2026-12-04" }], hasMore: true, cursor: "page2" },
    [feed + "?cursor=page2"]: {
      items: [{ entryType: "fees-retained", amount: -125, ledgerDate: "2026-12-04" }, payout, { ...payout, pspReference: "77-02", reference: "other", ledgerDate: "2026-12-06" }],
      hasMore: false,
      cursor: "page3",
    },
  });
  const { resolve, payouts } = await mobilepay();
  const expected = { key: "mobilepay:77-01", fee: 125, captures: [{ reference: "631791541", cents: 10000 }] };
  expect(await resolve({ kind: "mobilepay", id: "1", description: reference, booked: "2026-12-07", cents: 9875 })).toEqual(expected);
  expect(await resolve({ kind: "mobilepay", id: "2", description: "OVERFØRSEL", booked: "2026-12-07", cents: 9875, key: "mobilepay:77-01" })).toEqual(expected);
  await expect(resolve({ kind: "mobilepay", id: "3", description: "03000000000099999999", booked: "2026-12-07", cents: 9875 })).rejects.toMatchObject({
    details: [`MobilePay har disse udbetalinger i de 15 dage: ${reference}, other.`],
  });
  expect(payouts).toEqual([
    { key: "mobilepay:77-01", kind: "mobilepay", paid: "2026-12-04", cents: 9875, reference },
    { key: "mobilepay:77-02", kind: "mobilepay", paid: "2026-12-06", cents: 9875, reference: "other" },
  ]);
  const laterPayout = { ...payout, pspReference: "77-03", reference: "latest", ledgerDate: "2026-12-08" };
  responses({ ...ledgers, [feed]: { items: [payout, laterPayout], hasMore: false } });
  expect((await mobilepay()).payouts.map((p) => p.key)).toEqual(["mobilepay:77-01", "mobilepay:77-03"]);
});

test("Clearhaus follows paginated HAL links, isolates the merchant, and refuses duplicate candidates", async () => {
  vi.stubEnv("CLEARHAUS_BASEURL", base)
    .stubEnv("CLEARHAUS_CLIENT_ID", "client")
    .stubEnv("CLEARHAUS_CLIENT_SECRET", "secret")
    .stubEnv("CLEARHAUS_MERCHANT_ID", "42");
  const settlement = {
    currency: "DKK",
    settled: true,
    payout: { amount: 9700, date: "2026-12-03" },
    summary: { net: 9700, fees: -300 },
    _embedded: { "ch:account": { merchant_id: 42 } },
    _links: { self: { href: base + "/settlements/2" }, "ch:transactions": { href: base + "/settlements/2/transactions{?query,page,per_page}" } },
  };
  const candidate = { kind: "clearhaus" as const, id: "3", description: "CLEARHAUS", booked: "2026-12-04", cents: 9700 };
  responses({
    "/oauth/token": { access_token: "token" },
    "/settlements": {
      _embedded: { "ch:settlements": [{ ...settlement, _embedded: { "ch:account": { merchant_id: 41 } } }] },
      _links: { next: { href: base + "/settlements?page=2" } },
    },
    "/settlements?page=2": { _embedded: { "ch:settlements": [settlement] } },
    "/settlements/2/transactions": {
      _embedded: {
        "ch:transactions": [
          { type: "authorization", amount: 10000 },
          { type: "capture", reference: "c-abcd", currency: "DKK", amount: 10000, processed_at: "2026-12-01T23:30:00+00:00" },
        ],
      },
    },
  });
  const { resolve } = await clearhaus();
  expect(await resolve(candidate)).toMatchObject({ fee: 300, captures: [{ reference: "c-abcd", cents: 10000, day: "2026-12-02" }] });
  const page2 = "/settlements?page=2";
  responses({
    "/oauth/token": { access_token: "fresh" },
    "/settlements": { _links: { next: { href: base + page2 } } },
    [page2]: { _embedded: { "ch:settlements": [settlement, settlement] } },
  });
  await expect((await clearhaus()).resolve(candidate)).rejects.toThrow("entydig");
});

test("An unknown Clearhaus reference leaves a same-day, same-amount charge unmatched without blocking later payouts", async () => {
  mobilepayEnv();
  vi.stubEnv("CLEARHAUS_BASEURL", base)
    .stubEnv("CLEARHAUS_CLIENT_ID", "client")
    .stubEnv("CLEARHAUS_CLIENT_SECRET", "secret")
    .stubEnv("CLEARHAUS_MERCHANT_ID", "42");
  const [unreferenced, referenced] = await dbExecuteInTransaction(async (db) => {
    await db.query(`insert into bank_transaction
      (booked,value_date,description,amount,balance,occurrence,kind) values
      ('2022-05-12','2022-05-12','CLEARHAUS',5,5,1,'clearhaus'),
      ('2022-05-26','2022-05-26','CLEARHAUS',10,15,1,'clearhaus')`);
    const charges = [];
    for (const [amount, day] of [[5, "2022-05-09"], [10, "2022-05-14"]] as const) {
      const { rows: [donation] } = await db.query(
        `select id from register_donation(p_amount=>$1,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'card@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',$1::numeric)))`,
        [amount],
      );
      await db.query("update donation set gateway='Scanpay' where id=$1", [donation.id]);
      const { rows: [charge] } = await db.query(
        "insert into charge(donation_id,status,created_at) values ($1,'charged',$2) returning short_id",
        [donation.id, day],
      );
      charges.push(charge.short_id);
    }
    return charges;
  });
  const data: Record<string, unknown> = {
    ...ledgers,
    [feed]: { items: [], hasMore: false },
    "/oauth/token": { access_token: "token" },
  };
  const settlements = [
    ["2022-05-12", "2022-05-09", 500, "#2v"],
    ["2022-05-15", "2022-05-14", 1000, referenced],
  ].map(([date, day, amount, reference], i) => {
    const path = `/settlements/${i}`;
    const capture = { type: "capture", reference, currency: "DKK", amount, processed_at: `${day}T12:00:00Z` };
    data[path + "/transactions"] = { _embedded: { "ch:transactions": [capture] } };
    return data[path] = {
      currency: "DKK", settled: true, payout: { amount, date }, summary: { net: amount, fees: 0 },
      _embedded: { "ch:account": { merchant_id: 42 } },
      _links: { self: { href: base + path }, "ch:transactions": { href: base + path + "/transactions" } },
    };
  });
  responses({ ...data, "/settlements": { _embedded: { "ch:settlements": settlements } } });

  await expect(reconcileProviders()).resolves.toEqual([]);

  await dbExecuteInTransaction(async (db) => {
    const { rows: [first, second] } = await db.query(
      "select id,matched_at,problem from bank_transaction order by booked",
    );
    expect(first.matched_at).toBeNull();
    expect(first.problem).toContain("#2v · 5,00 kr: findes ikke i databasen");
    expect(second.matched_at).not.toBeNull();
    const { rows } = await db.query(
      "select short_id,bank_transaction_id from charge where short_id=any($1::text[])",
      [[unreferenced, referenced]],
    );
    expect(rows).toEqual(expect.arrayContaining([
      { short_id: unreferenced, bank_transaction_id: null },
      { short_id: referenced, bank_transaction_id: second.id },
    ]));
  });
});

test("Clearhaus leaves competing bank deposits open until an admin selects the payout", async () => {
  mobilepayEnv();
  vi.stubEnv("CLEARHAUS_BASEURL", base)
    .stubEnv("CLEARHAUS_CLIENT_ID", "client")
    .stubEnv("CLEARHAUS_CLIENT_SECRET", "secret")
    .stubEnv("CLEARHAUS_MERCHANT_ID", "42");
  const { deposits, capture } = await dbExecuteInTransaction(async (db) => {
    const { rows: deposits } = await db.query(`insert into bank_transaction
      (booked,value_date,description,amount,balance,occurrence,kind) values
      ('2023-12-29','2023-12-29','CLEARHAUS',185,185,1,'clearhaus'),
      ('2024-01-05','2024-01-05','CLEARHAUS',185,370,1,'clearhaus') returning id`);
    const { rows: [donation] } = await db.query(
      `select id from register_donation(p_amount=>185,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'Credit card',p_tax_deductible=>false,p_email=>'card@example.org',p_earmarks=>'[{"recipient":"andet","amount":185}]'::jsonb)`,
    );
    const { rows: [capture] } = await db.query(
      `insert into charge(donation_id,status,created_at) values ($1,'charged','2023-12-24') returning id,short_id`,
      [donation.id],
    );
    return { deposits, capture };
  });
  const path = "/settlements/christmas";
  const settlement = {
    currency: "DKK", settled: true, payout: { amount: 18500, date: "2023-12-25" },
    summary: { net: 18500, fees: 0 },
    _embedded: { "ch:account": { merchant_id: 42 } },
    _links: { self: { href: base + path }, "ch:transactions": { href: base + path + "/transactions" } },
  };
  responses({
    ...ledgers,
    [feed]: { items: [] },
    "/oauth/token": { access_token: "token" },
    "/settlements": { _embedded: { "ch:settlements": [settlement] } },
    [path]: settlement,
    [path + "/transactions"]: { _embedded: { "ch:transactions": [
      { type: "capture", reference: capture.short_id, currency: "DKK", amount: 18500 },
    ] } },
  });

  await expect(reconcileProviders({ untried: true })).resolves.toEqual([]);
  await dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query(
      "select matched_at,problem from bank_transaction where id=any($1::bigint[])",
      [deposits.map((d) => d.id)],
    );
    for (const row of rows) {
      expect(row.matched_at).toBeNull();
      expect(row.problem).toContain("passer på flere bankposteringer");
      expect(row.problem).toContain("2023-12-29");
      expect(row.problem).toContain("2024-01-05");
    }
  });

  const id = deposits[1].id;
  await expect(reconcileProviders({ id, key: `clearhaus:${base}${path}` })).resolves.toEqual([]);
  await dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query("select bank_transaction_id from charge where id=$1", [capture.id]);
    expect(rows).toEqual([{ bank_transaction_id: id }]);
  });
});

test.each([false, true])("MobilePay leaves an incomplete payout unmatched (partial feed: %s)", async (partial) => {
  mobilepayEnv();
  const reference = partial ? "03000000000012204233" : "03000000000011504233";
  const day = partial ? "2023-04-22" : "2023-04-15";
  const quickpayId = partial ? "379547835" : "379547833";
  responses({ ...ledgers, [feed]: { items: [
    ...(partial ? [{ entryType: "capture", amount: 25000, reference: `t_${quickpayId}`, balanceBefore: 0, ledgerDate: day }] : []),
    { entryType: "payout-scheduled", amount: -45000, pspReference: reference, reference, balanceBefore: 0, balanceAfter: 0, ledgerDate: day },
  ] } });
  const { id, charges } = await dbExecuteInTransaction(async (db) => {
    const charges = [];
    for (const [amount, code] of [[250, quickpayId], [200, `${quickpayId}0`]] as const) {
      const { rows: [donation] } = await db.query(
        `select id from register_donation(p_amount=>$1,p_frequency=>'once',p_gateway=>'Quickpay',p_method=>'MobilePay',p_tax_deductible=>false,p_email=>'mp@example.org',p_earmarks=>jsonb_build_array(jsonb_build_object('recipient','andet','amount',$1::numeric)))`,
        [amount],
      );
      const { rows: [charge] } = await db.query(
        `insert into charge(donation_id,status,created_at,gateway_metadata)
         values ($1,'charged',$2,jsonb_build_object('quickpay_id',$3::text)) returning id`,
        [donation.id, `${day}T12:00:00Z`, code],
      );
      charges.push(charge.id);
    }
    const { rows: [payout] } = await db.query(
      `insert into bank_transaction(booked,value_date,description,amount,balance,occurrence,kind)
       values ($1,$1,$2,450,450,1,'mobilepay') returning id`,
      [day, reference],
    );
    return { id: payout.id, charges };
  });

  await expect(reconcileProviders({ id })).resolves.toEqual([]);

  await dbExecuteInTransaction(async (db) => {
    const { rows: [payout] } = await db.query("select matched_at,problem from bank_transaction where id=$1", [id]);
    expect(payout.matched_at).toBeNull();
    expect(payout.problem).toContain(`${partial ? 1 : 0} betalinger på i alt`);
    const { rowCount } = await db.query("select 1 from charge where id=any($1::uuid[]) and received_at is not null", [charges]);
    expect(rowCount).toBe(0);
  });
});

test("A Clearhaus settlement with a known key is fetched directly without listing all settlements", async () => {
  vi.stubEnv("CLEARHAUS_BASEURL", base)
    .stubEnv("CLEARHAUS_CLIENT_ID", "direct-client")
    .stubEnv("CLEARHAUS_CLIENT_SECRET", "secret")
    .stubEnv("CLEARHAUS_MERCHANT_ID", "42");
  responses({
    "/oauth/token": { access_token: "token" },
    "/settlements/2": {
      currency: "DKK",
      settled: true,
      payout: { amount: 9700, date: "2026-12-03" },
      summary: { net: 9700, fees: -300 },
      _embedded: { "ch:account": { merchant_id: 42 } },
      _links: { self: { href: base + "/settlements/2" }, "ch:transactions": { href: base + "/settlements/2/transactions" } },
    },
    "/settlements/2/transactions": { _embedded: { "ch:transactions": [{ type: "capture", reference: "c-abcd", currency: "DKK", amount: 10000 }] } },
  });
  const { resolve } = await clearhaus();
  expect(
    await resolve({ kind: "clearhaus", id: "3", description: "CLEARHAUS", booked: "2026-12-04", cents: 9700, key: `clearhaus:${base}/settlements/2` }),
  ).toMatchObject({ fee: 300, captures: [{ reference: "c-abcd", cents: 10000 }] });
});

test("Rate-limited data requests report when to retry without hammering the provider", async () => {
  mobilepayEnv();
  vi.stubEnv("MOBILEPAY_CLIENT_ID", "rate-limited-client");
  let calls = 0;
  vi.stubGlobal("fetch", async (url: string) => {
    const path = url.slice(base.length);
    if (path === feed) {
      calls++;
      return new Response(null, { status: 429, headers: { "Retry-After": "120" } });
    }
    return Response.json(ledgers[path as keyof typeof ledgers]);
  });
  const error = await mobilepay().catch((e) => e);
  expect(error).toBeInstanceOf(RateLimited);
  expect(error.until.getTime()).toBeGreaterThan(Date.now() + 100000);
  expect(error.message).toMatch(/Prøv igen kl\. \d{2}\.\d{2}\./);
  expect(calls).toBe(1);

  responses({ ...ledgers, [feed]: { items: [], hasMore: false } });
  expect((await mobilepay()).payouts).toEqual([]);
});
