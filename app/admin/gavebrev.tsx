import { danishDate, kroner } from "src/admin/accounting";
import {
  adminGavebreve,
  type Agreement,
  type AnnualProgress,
  type GavebrevDonor,
  type IncomeCheckin,
} from "src/admin/gavebrev";
import { sourceLabels, statusLabels } from "src/admin/gavebrev-labels";
import { dbExecuteInTransaction } from "src/db/client";
import { GavebrevStatus, GavebrevType } from "src/gavebrev/types";
import {
  ChangeAgreement,
  CreateAgreement,
  EditCheckin,
} from "./gavebrev-forms";

const percent = new Intl.NumberFormat("da-DK", {
  style: "percent",
  maximumFractionDigits: 2,
});

function terms(g: Agreement) {
  const minimum = g.minimal_income ?? 0;
  if (g.type === GavebrevType.Amount)
    return `${kroner(g.amount)} om året${minimum > 0 ? ` ved en indkomst på mindst ${kroner(minimum)}` : ""}`;
  const base = percent.format(g.amount / 100);
  if (g.percentage_above_threshold === null)
    return `${base} af ${minimum > 0 ? `indkomsten over ${kroner(minimum)}` : "indkomsten"}`;
  const upper = percent.format(g.percentage_above_threshold / 100);
  return `${base} af indkomsten ${minimum > 0 ? `fra ${kroner(minimum)} ` : ""}op til tringrænsen, ${upper} af indkomsten derover`;
}

function tierWarning({ tier_minimum, tier_threshold }: IncomeCheckin) {
  if (tier_minimum === null) return null;
  if (tier_threshold === null) return "Tringrænse mangler";
  return tier_threshold < tier_minimum
    ? "Tringrænsen er under aftalens nedre grænse"
    : null;
}

function Income({
  checkin,
  id,
  donor,
  year,
}: {
  checkin: IncomeCheckin;
  id: string;
  donor: string;
  year: number;
}) {
  const source =
    checkin.income_verified !== null
      ? "income_verified"
      : checkin.income_preliminary !== null
        ? "income_preliminary"
        : "income_inferred";
  const value = checkin[source];
  const tierProblem = tierWarning(checkin);
  const warning = checkin.proof_overdue || tierProblem;
  return (
    <div className="gavebrev-income-line">
      <p className={warning ? "gavebrev-overdue" : undefined}>
        {value === null ? (
          "Ikke registreret"
        ) : (
          <span
            title={
              source === "income_verified"
                ? "Verificeret med årsopgørelsen"
                : sourceLabels[source]
            }
          >
            {kroner(value)}
          </span>
        )}
      </p>
      <EditCheckin id={id} donor={donor} year={year} checkin={checkin} />
      {tierProblem && (
        <EditCheckin id={id} donor={donor} year={year} checkin={checkin} tier />
      )}
    </div>
  );
}

function Agreements({
  donor,
  today,
  showEmail,
}: {
  donor: GavebrevDonor;
  today: string;
  showEmail: boolean;
}) {
  return (
    <div className="gavebrev-donor">
      {showEmail && <small>{donor.email}</small>}
      <ul className="gavebrev-agreements" role="list">
        {donor.agreements.map((g) => (
          <li key={g.id}>
            <strong>{terms(g)}</strong>
            <ChangeAgreement agreement={g} donor={donor.name || donor.email} />
            <small className="gavebrev-agreement-meta">
              {statusLabels[g.status]}
              {g.status === GavebrevStatus.Signed &&
                (g.ended
                  ? g.ended_early
                    ? " · Stoppet"
                    : " · Udløbet"
                  : g.started > today
                    ? " · Fremtidig"
                    : "")}{" "}
              ·{" "}
              {g.stopped <= g.started
                ? `Aflyst før planlagt start ${danishDate(g.started)}`
                : `${danishDate(g.started)} til ${danishDate(g.stopped)}`}
            </small>
          </li>
        ))}
      </ul>
    </div>
  );
}

function yearCheckins(donors: GavebrevDonor[], year: number) {
  return donors.flatMap((donor) => {
    const checkin = donor.checkins.find((c) => c.year === year);
    return checkin ? [{ donor, checkin }] : [];
  });
}

function YearStatus({ entries }: { entries: ReturnType<typeof yearCheckins> }) {
  const warnings = [
    ...new Set(
      entries.flatMap(({ checkin }) => {
        const messages = [];
        if (checkin.proof_overdue) messages.push("Årsindkomst mangler");
        const tierProblem = tierWarning(checkin);
        if (tierProblem) messages.push(tierProblem);
        return messages;
      }),
    ),
  ];
  const complete = warnings.length === 0;
  if (
    !entries.length ||
    (complete &&
      entries.some(({ checkin }) => checkin.income_verified === null))
  )
    return null;
  const label = complete
    ? "Afklaret: Indkomst verificeret"
    : warnings.join(" · ");
  return (
    <span
      className={complete ? "gavebrev-verified" : "gavebrev-overdue"}
      role="img"
      title={label}
      aria-label={label}
    >
      {complete ? "✓" : "⚠"}
    </span>
  );
}

function ProgressChart({
  annual,
  donors,
}: {
  annual: AnnualProgress[];
  donors: GavebrevDonor[];
}) {
  const rows = annual.map((progress) => ({
    year: progress.year,
    donated: progress.donated,
    balance: progress.aconto_debt,
    entries: yearCheckins(donors, progress.year),
  }));
  const scale = Math.max(
    1,
    ...rows.map(({ balance }) => Math.abs(balance ?? 0)),
  );
  const hasTier = donors.some(({ checkins }) => checkins.some(tierWarning));
  return (
    <div className="gavebrev-chart-wrap">
      <table
        className={
          hasTier ? "gavebrev-chart gavebrev-chart-tier" : "gavebrev-chart"
        }
        aria-label="Årsoversigt"
      >
        <thead>
          <tr>
            <th
              scope="col"
              className="gavebrev-chart-status"
              aria-label="Årsstatus"
            />
            <th scope="col" className="gavebrev-chart-year">
              År
            </th>
            <td aria-hidden="true">
              <div className="gavebrev-chart-legend">
                <span>Gæld</span>
                <span>Aconto</span>
              </div>
            </td>
            <th scope="col" className="gavebrev-chart-amount">
              Acontosaldo
            </th>
            <th scope="col" className="gavebrev-chart-amount">
              Doneret
            </th>
            <th scope="col" className="gavebrev-chart-income">
              <div className="gavebrev-income-line">
                <span>Indkomst</span>
              </div>
            </th>
          </tr>
        </thead>
        <tbody>
          {rows.map(({ year, donated, balance, entries }) => (
            <tr key={year}>
              <td className="gavebrev-chart-status">
                <YearStatus entries={entries} />
              </td>
              <th scope="row" className="gavebrev-chart-year">
                {year}
              </th>
              <td className="gavebrev-chart-plot" aria-hidden="true">
                {balance !== null && balance !== 0 && (
                  <span
                    className={balance < 0 ? "under" : "over"}
                    style={{ width: `${(Math.abs(balance) / scale) * 50}%` }}
                  />
                )}
              </td>
              <td className="gavebrev-chart-amount">
                {balance === null
                  ? "Ukendt"
                  : `${balance > 0 ? "+" : ""}${kroner(balance)}`}
              </td>
              <td className="gavebrev-chart-amount">{kroner(donated)}</td>
              <td className="gavebrev-chart-income">
                <YearCheckinControls
                  year={year}
                  entries={entries}
                  showEmail={donors.length > 1}
                />
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function YearCheckinControls({
  year,
  entries,
  showEmail,
}: {
  year: number;
  entries: ReturnType<typeof yearCheckins>;
  showEmail: boolean;
}) {
  return entries.map(({ donor, checkin }) => (
    <div className="gavebrev-year-checkin" key={donor.id}>
      {showEmail && <small>{donor.email}</small>}
      <Income
        checkin={checkin}
        id={donor.id}
        donor={donor.name || donor.email}
        year={year}
      />
    </div>
  ));
}

export async function Gavebreve({ title }: { title: string }) {
  const { groups, currentYear, today } =
    await dbExecuteInTransaction(adminGavebreve);
  return (
    <>
      <div className="row gavebrev-heading">
        <h1>{title}</h1>
        <CreateAgreement year={currentYear} />
      </div>
      {groups.length > 0 ? (
        groups.map(({ donors, annual }) => {
          const first = donors[0];
          const emails = [
            ...new Set(donors.map((donor) => donor.email)),
          ].filter((email) => email !== (first.name || first.email));
          return (
            <section
              className="gavebrev-group"
              key={first.id}
              aria-labelledby={`gavebrev-${first.id}`}
            >
              <h2 id={`gavebrev-${first.id}`}>{first.name || first.email}</h2>
              {emails.length > 0 && (
                <p className="gavebrev-emails">
                  <small>{emails.join(", ")}</small>
                </p>
              )}
              {annual.length > 0 && (
                <ProgressChart annual={annual} donors={donors} />
              )}
              {donors.map((donor) => (
                <Agreements
                  donor={donor}
                  today={today}
                  showEmail={donors.length > 1}
                  key={donor.id}
                />
              ))}
            </section>
          );
        })
      ) : (
        <p>Der er ikke registreret nogen gavebreve.</p>
      )}
    </>
  );
}
