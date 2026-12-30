import { redirect } from "next/navigation";
import { requireAdmin } from "src/admin/auth";
import { dbExecuteInTransaction } from "src/db/client";
import { dashboard, type BankRule } from "src/admin/dashboard";
import { missingDeductionYear } from "src/admin/skat";
import { groupExpectedBalances } from "src/admin/expected-balances";
import { canIgnoreMatchingText, payoutDelay } from "src/admin/import";
import {
  kroner,
  danishDate,
  time,
  voucherFeeLabel,
} from "src/admin/accounting";
import { getDonationEarmarkLabel } from "src/donation/recipients";
import { DonationRecipient } from "src/donation/types";
import { signOut } from "./actions";
import {
  ActionForm,
  IgnoreActions,
  MatchFields,
  PickFields,
  Submit,
} from "./submit";
import { Logo } from "./logo";
import { OutgoingTransfers } from "./outgoing-transfers";
import { Gavebreve } from "./gavebrev";
import { Skat } from "./skat";
import { RulesDialog } from "./rules-dialog";

export const maxDuration = 3600;
const tabs = {
  oversigt: "Oversigt",
  afstem: "Afstem",
  historik: "Posteringer",
  overfoersler: "Overførsler",
  gavebreve: "Gavebreve",
  skat: "SKAT",
};

function RuleTable({
  rules,
  donors = false,
}: {
  rules: BankRule[];
  donors?: boolean;
}) {
  if (!rules.length) return null;
  return (
    <div className="rules-table">
      <table aria-label={donors ? "Donorregler" : "Ikke relevant-regler"}>
        <thead>
          <tr>
            <th scope="col">{donors ? "Fra" : "Banktekst"}</th>
            {donors && <th scope="col">Til</th>}
            <th scope="col">Antal brugt</th>
            <th scope="col">Sidst brugt</th>
            <th scope="col">Handling</th>
          </tr>
        </thead>
        <tbody>
          {rules.map((rule) => (
            <tr key={rule.description}>
              <th scope="row">{rule.description}</th>
              {donors && <td>{rule.bank_msg}</td>}
              <td>{rule.use_count}</td>
              <td>
                {rule.last_booked ? (
                  <time dateTime={rule.last_booked}>
                    {danishDate(rule.last_booked)}
                  </time>
                ) : (
                  "–"
                )}
              </td>
              <td>
                <ActionForm>
                  <input type="hidden" name="action" value="forget" />
                  <input
                    type="hidden"
                    name="description"
                    value={rule.description}
                  />
                  <Submit>Fjern</Submit>
                </ActionForm>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function RuleManagement({ rules }: { rules: BankRule[] }) {
  return (
    <>
      <section>
        <h3>Donorregler</h3>
        <p>
          Brug en donorregel, når den samme posteringstekst altid kommer fra
          den samme donor. Indtast hele teksten fra kontoudtoget og donorens
          bankkode, fx d-abcd.
        </p>
        <ActionForm className="row">
          <input type="hidden" name="action" value="rule" />
          <input
            required
            type="text"
            name="description"
            aria-label="Tekst"
            placeholder="Fx fra john smith"
          />
          <input
            required
            type="text"
            name="code"
            aria-label="Bankkode"
            placeholder="d-xxxx"
            pattern="[dD]-[a-zA-Z0-9]{4}"
          />
          <Submit>Tilføj donorregel</Submit>
        </ActionForm>
        <RuleTable rules={rules.filter((r) => r.bank_msg !== null)} donors />
      </section>
      <section>
        <h3>Ikke relevant</h3>
        <p>
          Brug en regel til fx renter, bankgebyrer og indbetalinger fra
          driftskontoen til at dække gebyrer. Øremærkede udbetalinger til
          driftskontoen skal matches som overførsler, så fjern regler, der
          ignorerer dem. Skriv teksten fra kontoudtoget, eller brug fx rente*
          for alle tekster, der begynder med «rente».
        </p>
        <ActionForm className="row">
          <input type="hidden" name="action" value="rule" />
          <input
            required
            type="text"
            name="description"
            aria-label="Tekst"
            placeholder="Fx rente* eller fra driftskonto*"
          />
          <Submit>Tilføj ikke relevant-regel</Submit>
        </ActionForm>
        <RuleTable rules={rules.filter((r) => r.bank_msg === null)} />
      </section>
    </>
  );
}

export default async function Admin({
  searchParams,
}: {
  searchParams: Promise<Record<string, string>>;
}) {
  await requireAdmin();
  const params = await searchParams;
  if (params.vis === "regler") redirect("/admin?vis=afstem&regler=1");
  const tab = Object.hasOwn(tabs, params.vis)
    ? (params.vis as keyof typeof tabs)
    : "oversigt";
  const q = String(params.q ?? "")
    .trim()
    .slice(0, 100);
  const page = Math.min(100000, Math.max(1, parseInt(params.side) || 1));
  const detail = tab !== "gavebreve" && tab !== "skat" && /^\d{1,18}$/.test(params.bilag) ? params.bilag : "";
  const pending = tab === "afstem";
  const showRules = pending && !detail && params.regler === "1";
  const {
    budget: b,
    rules,
    transactions,
    data,
    transfers,
    payouts,
    pages,
    expected,
    annualFees,
    checks,
    deductionYear,
  } = await dbExecuteInTransaction(async (db) => ({
    ...(await dashboard(db, tab, page, q, detail, showRules)),
    deductionYear: await missingDeductionYear(db),
  }));
  const url = (side = page) =>
    `/admin?vis=${tab}&q=${encodeURIComponent(q)}&side=${side}`;
  const fields = (action: string, id?: string) => (
    <>
      <input type="hidden" name="action" value={action} />
      {id && <input type="hidden" name="id" value={id} />}
    </>
  );
  return (
    <>
      <header>
        <div className="bar">
          <a className="brand" href="/admin">
            <Logo />
          </a>
          <nav>
            {Object.entries(tabs).map(([key, title]) => (
              <a
                key={key}
                aria-current={tab === key ? "page" : undefined}
                href={`/admin?vis=${key}`}
              >
                {title}
                {key === "afstem" && !!b?.outstanding && (
                  <em>{b.outstanding}</em>
                )}
                {key === "skat" && deductionYear !== undefined && (
                  <em>1</em>
                )}
              </a>
            ))}
          </nav>
          <form action={signOut}>
            <button className="quiet">Log ud</button>
          </form>
        </div>
      </header>
      <main>
        {params.besked && <p role="status">{params.besked}</p>}
        {params.fejl && <p role="alert">{params.fejl}</p>}
        {data ? (
          <>
            <a href={url()}>← Tilbage til posteringer</a>
            <h1>Bankbilag {data.id}</h1>
            {data.matched_rule && (
              <small className="guess">
                ≈ Automatisk via regel «{data.matched_rule}»
              </small>
            )}
            <div className="row">
              <strong>
                {danishDate(data.booked)} · {data.description} ·{" "}
                {kroner(data.amount)}
              </strong>
              <a
                href={`/admin/bilag/${data.id}`}
                target="_blank"
                rel="noreferrer"
              >
                Åbn PDF ↗
              </a>
              <ActionForm>
                {fields("send", data.id)}
                {data.sent_at && (
                  <>
                    <small>Sendt {time(data.sent_at)}</small>
                    <input type="hidden" name="resend" value="1" />
                  </>
                )}
                <Submit primary={!data.sent_at}>
                  {data.sent_at ? "Send igen" : "Send til Saldi"}
                </Submit>
              </ActionForm>
            </div>
            <div className="columns voucher-details">
              <section>
                <h2>Fordeling pr. formål</h2>
                {data.totals.map((t) => (
                  <p className="line" key={t.earmark}>
                    {getDonationEarmarkLabel(t.earmark)}
                    <strong>{kroner(t.amount)}</strong>
                  </p>
                ))}
                {!!data.fee && (
                  <strong className="line voucher-fee">
                    {voucherFeeLabel(data)}
                    <span>{kroner(-data.fee)}</span>
                  </strong>
                )}
              </section>
              <section>
                <h2>{data.amount < 0 ? "Overførsler" : "Betalinger"}</h2>
                {data.charges.map((c) => (
                  <div key={c.code}>
                    <strong className="line">
                      <span>
                        {c.code}
                        {c.allocations.length === 1 && (
                          <small className="formaal">
                            {" · "}
                            {getDonationEarmarkLabel(c.allocations[0].earmark)}
                          </small>
                        )}
                      </span>
                      <span>{kroner(c.amount)}</span>
                    </strong>
                    {c.allocations.length > 1 &&
                      c.allocations.map((a) => (
                        <p key={a.earmark} className="line sub">
                          {getDonationEarmarkLabel(a.earmark)}
                          <span>{kroner(a.amount)}</span>
                        </p>
                      ))}
                  </div>
                ))}
                {!!data.fee && (
                  <strong className="line voucher-fee">
                    {voucherFeeLabel(data)}
                    <span>{kroner(-data.fee)}</span>
                  </strong>
                )}
              </section>
            </div>
          </>
        ) : (
          <>
            {tab === "gavebreve" ? <Gavebreve title={tabs[tab]} /> : tab === "skat" ? <Skat deductionYear={deductionYear} /> : <h1>{tabs[tab]}</h1>}
            {tab === "overfoersler" && <OutgoingTransfers />}
            {tab === "oversigt" && (
              <div className="columns">
                <div className="overview-account">
                  <section>
                    <h2>Reserveret til formål</h2>
                    {b ? (
                      <>
                        <strong className="figure">{kroner(b.earmarked)}</strong>
                        <p>
                          Kontoudtog til og med {danishDate(b.day)}
                          <br />
                          <small>Importeret {time(b.imported_at)}</small>
                        </p>
                        <div className="account-status">
                          {!!(b.reserved || b.unsent) && (
                            <div>
                              {!!b.reserved && (
                                <p className="line">
                                  <a href="/admin?vis=afstem">Indbetalinger til afstemning →</a>
                                  <span>{kroner(b.reserved)}</span>
                                </p>
                              )}
                              {!!b.unsent && (
                                <p className="line">
                                  Overførsler uden bankpostering <span>{kroner(b.unsent)}</span>
                                </p>
                              )}
                            </div>
                          )}
                          <div>
                            <p className="line">
                              Reserveret til drift{" "}
                              <span>{kroner(b.earmarked_ops + b.earmarked_membership)}</span>
                            </p>
                            <p className="line sub">
                              Mangler til gebyrdækning{" "}
                              <span>{b.fee_shortfall == null ? "Afventer afregning" : kroner(b.fee_shortfall)}</span>
                            </p>
                            {b.outstanding > 0 && b.fee_shortfall < 0 && (
                              <p className="line sub">(kan ændre sig, når posteringer afstemmes)</p>
                            )}
                          </div>
                          <p className="line">
                            <strong>Saldo</strong> <strong>{kroner(b.balance)}</strong>
                          </p>
                        </div>
                      </>
                    ) : (
                      <p>Importér det første kontoudtog for at se saldoen.</p>
                    )}
                  </section>
                  {checks && <Control checks={checks} />}
                </div>
                <section>
                  <h2>Importér kontoudtog</h2>
                  {b ? (
                    <p>
                      Eksportér et kontoudtog som CSV fra netbanken med startdato{" "}
                      <strong>{danishDate(b.day)}</strong> eller tidligere.
                    </p>
                  ) : (
                    <p>
                      Eksportér et kontoudtog som CSV fra netbanken fra kontoens
                      første postering.
                    </p>
                  )}
                  <ActionForm>
                    {fields("import")}
                    <label className="upload">
                      Vælg kontoudtog (CSV)
                      <input
                        name="file"
                        type="file"
                        accept=".csv,text/csv"
                        required
                      />
                    </label>
                    <Submit primary>Importér og afstem →</Submit>
                  </ActionForm>
                </section>
                {b && (
                  <section className="purpose-balances">
                    <h2>Forventede beløb på formålskonti</h2>
                    <p>
                      Når det nyeste kontoudtog er importeret og afstemt, og
                      alle bilag er bogført i Saldi, skal saldoen på hver
                      formålskonto stemme med beløbet nedenfor. Undersøg
                      eventuelle forskelle.
                    </p>
                    {groupExpectedBalances(expected).map((group) => (
                      <div className="expected-group" key={group.id}>
                        {group.heading && <h3>{group.heading}</h3>}
                        {group.rows.map((row) => (
                          <p className="line" key={row.earmark}>
                            {row.earmark === DonationRecipient.SmartFordeling ? (
                              <strong>{row.label}</strong>
                            ) : (
                              <span>{row.label}</span>
                            )}
                            <span>{kroner(row.amount)}</span>
                          </p>
                        ))}
                      </div>
                    ))}
                    <p className="line">
                      <strong>I alt</strong>
                      <strong>
                        {kroner(expected.reduce((n, e) => n + e.amount, 0))}
                      </strong>
                    </p>
                    {!!b.unsent && (
                      <small>
                        Registrerede overførsler, som endnu ikke ses i banken,
                        er allerede trukket fra her. Det kan forklare en forskel
                        i Saldi.
                      </small>
                    )}
                  </section>
                )}
                {b && (
                  <section>
                    <h2>Gebyrer trukket fra udbetalinger</h2>
                    <p>
                      Her vises kun gebyrer, som Clearhaus og MobilePay trak fra,
                      før pengene kom ind på bankkontoen. Gebyrer, der er trukket
                      særskilt, er ikke med.
                    </p>
                    {annualFees.length ? (
                      <div className="annual-fees">
                        <table aria-label="Gebyrer trukket fra udbetalinger pr. år">
                          <thead>
                            <tr>
                              <th scope="col">År</th>
                              <th scope="col">Clearhaus</th>
                              <th scope="col">MobilePay</th>
                              <th scope="col">I alt</th>
                            </tr>
                          </thead>
                          <tbody>
                            {annualFees.map((fees) => (
                              <tr key={fees.year}>
                                <th scope="row">{fees.year}</th>
                                <td>{kroner(fees.clearhaus)}</td>
                                <td>{kroner(fees.mobilepay)}</td>
                                <td>{kroner(fees.total)}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    ) : (
                      <p>Ingen tilbageholdte gebyrer registreret endnu.</p>
                    )}
                  </section>
                )}
              </div>
            )}
            {(pending || tab === "historik") && (
              <>
                <div className="row">
                  <form className="row" method="get">
                    <input type="hidden" name="vis" value={tab} />
                    <input
                      type="search"
                      name="q"
                      aria-label="Søg"
                      defaultValue={q}
                      placeholder="Tekst, beløb, kode eller dato"
                    />
                    <button>Søg</button>
                    {q && <a href={`/admin?vis=${tab}`}>Nulstil</a>}
                  </form>
                  {pending ? (
                    <div className="row">
                      <RulesDialog open={showRules} href={url()}>
                        {showRules && <RuleManagement rules={rules} />}
                      </RulesDialog>
                      <ActionForm>
                        {fields("retry")}
                        <Submit>Prøv alle afregninger igen</Submit>
                      </ActionForm>
                    </div>
                  ) : (
                    <ActionForm id="send">
                      {fields("send")}
                      <Submit primary>
                        Send valgte til Saldi
                      </Submit>
                    </ActionForm>
                  )}
                </div>
                {pending && !!(transfers.length || payouts.length) && (
                  <aside className="statement-notes" aria-label="Til orientering">
                    {!!transfers.length && (
                      <details>
                        <summary>Overførsler uden bankpostering</summary>
                        <div id="overfoersler">
                          <p>Overførslerne kan afstemmes, når de fremgår af et kontoudtog.</p>
                          {transfers.map((t) => (
                            <p className="line" key={t.id}>
                              <span>{danishDate(t.day)} · {t.recipient} · {getDonationEarmarkLabel(t.earmark)}</span>
                              <span>{kroner(t.amount)}</span>
                            </p>
                          ))}
                        </div>
                      </details>
                    )}
                    {!!payouts.length && (
                      <details>
                        <summary>Udbetalinger uden bankpostering</summary>
                        <div id="udbetalinger">
                          <p>Udbetalinger fra Clearhaus og MobilePay, der endnu ikke er fundet i kontoudtoget.</p>
                          {payouts.map((p) => (
                            <p className="line" key={p.kind + p.paid + p.amount}>
                              <span>{danishDate(p.paid)} · {provider(p.kind)}</span>
                              <span>{kroner(p.amount)}</span>
                            </p>
                          ))}
                        </div>
                      </details>
                    )}
                  </aside>
                )}
                {!transactions.length && <p>Ingen posteringer at vise.</p>}
                {transactions.map((t) => (
                  <article key={t.id}>
                    <div className="row">
                      <div>
                        {!pending && t.matched_at && !t.sent_at && (
                          <input
                            aria-label={`Vælg bilag ${t.id}`}
                            form="send"
                            type="checkbox"
                            name="id"
                            value={t.id}
                          />
                        )}
                        <small>
                          {danishDate(t.day)} · #{t.id}
                          {!pending && t.sent_at && " · Sendt til Saldi"}
                        </small>
                        <h3>{t.description || "Uden tekst"}</h3>
                        {t.matched_rule && (
                          <small className="guess">
                            ≈ Automatisk via regel «{t.matched_rule}»
                          </small>
                        )}
                        {t.kind === "external" && (
                          <small className="guess">
                            Registreret manuelt, ikke fra kontoudtoget
                          </small>
                        )}
                      </div>
                      <div className="amount">
                        <strong>{kroner(t.amount)}</strong>
                        {t.kind !== "external" && (
                          <small>Saldo {kroner(t.balance)}</small>
                        )}
                      </div>
                      {!pending &&
                        (t.matched_at ? (
                          <a className="button" href={`${url()}&bilag=${t.id}`}>
                            Vis bilag
                          </a>
                        ) : t.kind === "ignored" ? (
                          t.matched_rule ? (
                            <button type="button" className="unavailable-voucher" disabled>Ingen bilag</button>
                          ) : (
                            <ActionForm>
                              {fields("restore", t.id)}
                              <Submit>Genåbn</Submit>
                            </ActionForm>
                          )
                        ) : (
                          <a
                            className="button"
                            href={`/admin?vis=afstem&q=${encodeURIComponent(t.description)}`}
                          >
                            Afventende
                          </a>
                        ))}
                    </div>
                    {pending &&
                      (t.kind === "mobilepay_qr" ? (
                        <ActionForm>
                          {fields("match_qr", t.id)}
                          <p>
                            Udbetaling fra MobilePay-QR uden data hos MobilePay.
                            Vælg de betalinger, den dækker. Mangler de, så bed
                            om teknisk hjælp til at registrere dem.
                          </p>
                          <PickFields
                            inbound
                            amount={t.amount}
                            groups={(t.qr ?? []).map((q) => ({
                              value: q.ids.join(","),
                              amount: q.amount,
                              text: `${danishDate(q.day)} · ${q.code} · ${kroner(q.amount)}`,
                            }))}
                          />
                        </ActionForm>
                      ) : t.kind === "bank" ? (
                        <>
                          {t.problem && !/:(?: vælg i Afstem, hvordan betalingen skal registreres| der er ingen aktiv, ubetalt månedsdonation for måneden)\.$/.test(t.problem) && (
                            <Problem text={t.problem} />
                          )}
                          {!!t.qr?.length && (
                            <details>
                              <summary>Mulige MobilePay-QR-betalinger</summary>
                              <ActionForm>
                                {fields("match_qr", t.id)}
                                <PickFields
                                  inbound
                                  amount={t.amount}
                                  groups={t.qr.map((q) => ({
                                    value: q.ids.join(","),
                                    amount: q.amount,
                                    text: `${danishDate(q.day)} · ${q.code} · ${kroner(q.amount)}`,
                                  }))}
                                />
                              </ActionForm>
                            </details>
                          )}
                          {t.amount > 0 && (
                            <MatchFields
                              id={t.id}
                              amount={t.amount}
                              description={t.description}
                              canRememberText={!t.has_text_rule && canIgnoreMatchingText(t.description)}
                              suggestions={t.suggestions ?? []}
                            />
                          )}
                          {t.amount < 0 && (t.transfers?.length ? (
                            <ActionForm className="bank-match">
                              {fields("match_transfer", t.id)}
                              <PickFields
                                amount={-t.amount}
                                groups={t.transfers.map((g) => ({
                                  value: g.ids.join(","),
                                  amount: g.amount,
                                  text: g.recipient,
                                  details: [
                                    `Øremærkning: ${getDonationEarmarkLabel(g.earmark)}`,
                                    `Oprettet ${danishDate(g.day)}`,
                                  ],
                                }))}
                              />
                            </ActionForm>
                          ) : <p className="empty-transfers">Ingen overførsler i perioden.</p>)}
                          <IgnoreActions
                            id={t.id}
                            description={t.description}
                            incoming={t.amount > 0}
                            canRememberText={!t.has_text_rule && canIgnoreMatchingText(t.description)}
                          />
                        </>
                      ) : (
                        <ActionForm className="row">
                          {fields("retry", t.id)}
                          {t.problem ? (
                            <Problem text={t.problem} />
                          ) : (
                            <p>Afventer afregning fra betalingsudbyderen.</p>
                          )}
                          <Submit>Prøv igen</Submit>
                        </ActionForm>
                      ))}
                    {pending && (t.payouts ?? []).map((p) => (
                      <ActionForm className="row" key={p.key}>
                        {fields("match_payout", t.id)}
                        <input type="hidden" name="key" value={p.key} />
                        <span>
                          Mulig {provider(p.kind)}-udbetaling fra{" "}
                          {danishDate(p.paid)}
                        </span>
                        <Submit>Match som udbetaling</Submit>
                      </ActionForm>
                    ))}
                  </article>
                ))}
                {(page > 1 || pages > 1) && (
                  <nav className="pages" aria-label="Sider">
                    {page > 1 ? (
                      <>
                        <a href={url(1)}>« Første</a>
                        <a href={url(Math.min(page - 1, pages))}>← Forrige</a>
                      </>
                    ) : null}
                    <small>
                      Side {page} af {pages}
                    </small>
                    {page < pages ? (
                      <>
                        <a href={url(page + 1)}>Næste →</a>
                        <a href={url(pages)}>Sidste »</a>
                      </>
                    ) : null}
                  </nav>
                )}
              </>
            )}
          </>
        )}
      </main>
    </>
  );
}

function provider(kind: string) {
  if (kind === "mobilepay_qr") return "MobilePay-QR";
  return kind === "mobilepay" ? "MobilePay" : "Clearhaus";
}

type Checks = NonNullable<Awaited<ReturnType<typeof dashboard>>["checks"]>;

function Control({ checks }: { checks: Checks }) {
  const items = [
    checks.donationEarmarkMismatches > 0 && (
      <details key="donation-earmark-mismatches">
        <summary className="line">
          Donationer, hvor fordelingen ikke stemmer
          <strong>{checks.donationEarmarkMismatches}</strong>
        </summary>
        <p className="sub">
          Tjek, at beløbene til de enkelte formål tilsammen svarer til
          donationsbeløbet.
        </p>
        {checks.donationEarmarkMismatchRows.map((d) => (
          <div className="sub" key={d.id}>
            <p className="line">
              {danishDate(d.day)} · {d.id}
            </p>
            <small>
              Donation {d.amount.replace(".", ",")} kr. · Fordelt{" "}
              {d.earmarked.replace(".", ",")} kr. · Forskel{" "}
              {d.difference.replace(".", ",")} kr.
            </small>
          </div>
        ))}
        {checks.donationEarmarkMismatches > checks.donationEarmarkMismatchRows.length && (
          <p>Viser de {checks.donationEarmarkMismatchRows.length} nyeste donationer.</p>
        )}
      </details>
    ),
    checks.settlementMismatches > 0 && (
      <details key="settlement-mismatches">
        <summary className="line">
          Afstemte udbetalinger med afvigelser
          <strong>{checks.settlementMismatches}</strong>
        </summary>
        <p className="sub">
          Sammenlign med udbyderens afregning. Betalinger minus gebyrer skal
          svare til beløbet i banken.
        </p>
        {checks.settlementMismatchRows.map((p) => (
          <div className="sub" key={p.id}>
            <p className="line">
              {danishDate(p.day)} · {provider(p.kind)} · #{p.id}
              <strong>
                {p.difference === null
                  ? "Gebyr ikke registreret"
                  : `${kroner(Math.abs(p.difference))} ${p.difference > 0 ? "mindre" : "mere"} i banken`}
              </strong>
            </p>
            <small>
              Betalinger {kroner(p.gross)} · Gebyr{" "}
              {p.fee === null ? "ikke registreret" : kroner(p.fee)} · I banken{" "}
              {kroner(p.amount)}
            </small>
          </div>
        ))}
        {checks.settlementMismatches > checks.settlementMismatchRows.length && (
          <p>Viser de {checks.settlementMismatchRows.length} nyeste udbetalinger.</p>
        )}
      </details>
    ),
    checks.payouts > 0 && (
      <details key="payouts">
        <summary className="line">
          Udbetalinger uden match i banken
          <strong>{checks.payouts}</strong>
        </summary>
        <p className="sub">
          Tjek, om udbetalingerne fra Clearhaus eller MobilePay er gået ind på
          kontoen.{" "}
          <a href="/admin?vis=afstem#udbetalinger">Se udbetalinger under Afstem</a>.
        </p>
      </details>
    ),
    checks.transfers > 0 && (
      <details key="transfers">
        <summary className="line">
          Overførsler uden match i banken
          <strong>{checks.transfers}</strong>
        </summary>
        <p className="sub">
          Tjek, om overførslerne er gennemført. Der var gået mere end{" "}
          {payoutDelay} dage ved seneste kontoudtog, uden at de var afstemt.{" "}
          <a href="/admin?vis=afstem#overfoersler">Se overførsler under Afstem</a>.
        </p>
      </details>
    ),
    checks.unreceived > 0 && (
      <details key="unreceived">
        <summary className="line">
          Donorbetalinger uden match i banken
          <strong>{checks.unreceived}</strong>
        </summary>
        <p className="sub">
          Betalingerne stod stadig som ikke modtaget efter mere end{" "}
          {payoutDelay} dage ved seneste kontoudtog. Tjek, om de er gået ind via
          en udbetaling eller direkte til kontoen.
        </p>
        {checks.unreceivedRows.map((c) => (
          <p className="line sub" key={c.code}>
            {danishDate(c.day)} · {c.code} · {c.method}
            <span>{kroner(c.amount)}</span>
          </p>
        ))}
      </details>
    ),
    checks.unfunded > 0 && (
      <details key="unfunded">
        <summary className="line">
          Overførsler med uafstemte donorbetalinger
          <strong>{checks.unfunded}</strong>
        </summary>
        <p className="sub">
          Overførslerne omfatter donationer, der endnu ikke er afstemt som
          modtaget. Tjek, om pengene er kommet ind, og om overførslen er
          gennemført.
        </p>
        {checks.unfundedRows.map((t) => (
          <p className="line sub" key={t.day + t.recipient + t.amount}>
            {danishDate(t.day)} · {t.recipient}
            <span>{kroner(t.amount)}</span>
          </p>
        ))}
      </details>
    ),
    checks.legacy > 0 && (
      <details key="legacy">
        <summary className="line">
          Øremærkede donationer på den gamle Quickpay-konto
          <strong>{checks.legacy}</strong>
        </summary>
        <p className="sub">
          Pengene fra den gamle Quickpay-konto går til driftskontoen. Tjek, om
          beløbene er bogført på de rigtige formål i Saldi.
        </p>
      </details>
    ),
    checks.earmarks.length > 0 && (
      <details key="earmarks">
        <summary className="line">
          Formålsbeløb, der ikke stemmer
          <strong>{checks.earmarks.length}</strong>
        </summary>
        <p className="sub">
          Tjek afstemningen af indbetalinger og overførsler for de viste formål.
          Det forventede beløb inkluderer registrerede overførsler, der endnu
          ikke er afstemt mod kontoudtoget.
        </p>
        {checks.earmarks.map((e) => (
          <p className="line sub" key={e.earmark}>
            {getDonationEarmarkLabel(e.earmark)}
            <span>
              Forventet {kroner(e.expected)} · Afstemt{" "}
              {kroner(e.actual)}
            </span>
          </p>
        ))}
      </details>
    ),
  ].filter(Boolean);
  return (
    <section className={items.length ? "control" : "control ok"}>
      <h2>Kontrol</h2>
      {items.length ? items : <p>Alt stemmer.</p>}
    </section>
  );
}

function Problem({ text }: { text: string }) {
  const [message, ...details] = text.split("\n");
  return (
    <div className="problem">
      <p>{message}</p>
      {!!details.length && (
        <details>
          <summary>Vis detaljer</summary>
          <pre>{details.join("\n")}</pre>
        </details>
      )}
    </div>
  );
}
