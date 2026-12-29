import { adminSkat, taxColumns } from "src/admin/skat";
import { kroner } from "src/admin/accounting";
import { dbExecuteInTransaction } from "src/db/client";
import { ActionForm, Submit } from "./submit";
import { ReviewCpr } from "./skat-forms";

const csvLabels = ["Recordtype", "CVR", "CPR/CVR", "År", "Blank", "Beløb", "Type", "Noter", "Rettekode"];

function Fields({ action, values }: { action: string; values: Record<string, string | number> }) {
  return <>
    <input type="hidden" name="action" value={action} />
    {Object.entries(values).map(([name, value]) => <input key={name} type="hidden" name={name} value={value} />)}
  </>;
}

export async function Skat() {
  const { year, draft, tax, deduction, gaveskema, invalid, income } = await dbExecuteInTransaction(async (db) => {
    await db.query("set transaction isolation level repeatable read");
    return adminSkat(db);
  });
  const batch = draft ?? tax;
  const correction = batch?.rows[0]?.rettekode === 1;
  const { current, previous, changed } = gaveskema;
  const gaveskemaRows = [
    [`Antal donorer, der har givet mindst 200 kr. i ${year}`, current.count_donors_donated_min_200_kr, previous?.count_donors_donated_min_200_kr],
    [`Antal medlemmer i ${year}`, current.count_members, previous?.count_members],
    [`Sum af almindelige donationer (A) i ${year}, kr.`, current.amount_donated_a, previous?.amount_donated_a],
    [`Sum af donationer via gavebreve (L) i ${year}, kr.`, current.amount_donated_l, previous?.amount_donated_l],
    [`Sum af alle modtagne donationer i ${year}, inkl. ikke-fradragsberettigede, kr.`, current.amount_donated_total, previous?.amount_donated_total],
  ];
  const missingEstimate = income.filter((donor) => donor.missing_estimate).length;
  const missingVerified = income.filter((donor) => donor.missing_verified).length;
  const incomeHeadingCount = missingEstimate || missingVerified;
  return (
    <>
      <h1>SKAT</h1>
      {invalid.length > 0 && <section>
        <h2>Mulige fejl i CPR-numre</h2>
        <p className="skat-note">I sjældne tilfælde kan gyldige CPR-numre også blive vist her.</p>
        <div className="skat-table skat-cpr-table"><table>
          <thead><tr><th>E-mail</th><th>Muligvis forkert CPR-nr.</th><th>Handling</th></tr></thead>
          <tbody>{invalid.map((donor) => <tr key={donor.id}>
            <th scope="row">{donor.email}</th><td>{donor.tin}</td>
            <td><ReviewCpr {...donor} /></td>
          </tr>)}</tbody>
        </table></div>
      </section>}
      {income.length > 0 && <section>
        <h2>{incomeHeadingCount} {incomeHeadingCount === 1 ? "gavebrevsdonor" : "gavebrevsdonorer"} mangler at {missingEstimate ? "oplyse indkomst" : "få verificeret indkomsten"} for {year}</h2>
        <details>
          <summary>
            Vis {income.length} {income.length === 1 ? "donor" : "donorer"}
            {missingEstimate > 0 && missingVerified > 0 && ` · ${missingVerified} mangler verificering med årsopgørelsen`}
          </summary>
          <div className="skat-table"><table>
            <thead><tr><th scope="col">Navn</th><th scope="col">E-mail</th></tr></thead>
            <tbody>{income.map((donor) => <tr key={donor.id}>
              <th scope="row">{donor.name || "–"}</th><td>{donor.email}</td>
            </tr>)}</tbody>
          </table></div>
        </details>
      </section>}
      <section>
        <h2>{correction ? "Rettelser til indberetningen" : "Indberetning"} for {batch?.year ?? year}</h2>
        {batch?.rows.length ? <>
          {correction ? <p>Kun differencer indberettes med rettekode 1. Negative beløb trækkes fra.</p> : <p className="skat-note">A = almindelige donationer. L = gavebreve.</p>}
          {draft && <p>CSV-filen er låst til rækkerne nedenfor. Bekræft først, når filen er uploadet til Skattestyrelsen.</p>}
          {draft ? <div className="row">
            <a href={`/admin/skat/csv?id=${draft.id}`} download>Download CSV</a>
            <ActionForm>
              <Fields action="confirm_skat" values={{ id: draft.id }} />
              <Submit primary>Bekræft upload til Skattestyrelsen</Submit>
            </ActionForm>
            <ActionForm className="row skat-discard">
              <Fields action="discard_skat" values={{ id: draft.id }} />
              <label><input type="checkbox" required /> Filen er ikke uploadet</label>
              <Submit>Kassér CSV-kladden</Submit>
            </ActionForm>
          </div> : <ActionForm>
            <Fields action="prepare_skat" values={{ year: batch.year }} />
            <Submit primary>Klargør CSV til download</Submit>
          </ActionForm>}
          <details className="skat-preview">
            <summary>Vis CSV-rækker ({batch.rows.length})</summary>
            <div className="skat-table skat-csv-table"><table>
              <thead><tr>{csvLabels.map((label) => <th scope="col" key={label}>{label}</th>)}</tr></thead>
              <tbody>{batch.rows.map((row) => <tr key={`${row.donor_cpr}-${row.ll8a_or_gavebrev}`}>
                {taxColumns.map((column) => <td key={column}>{row[column]}</td>)}
              </tr>)}</tbody>
              <tfoot><tr><th scope="row" colSpan={5}>I alt</th><td>{batch.total}</td><td colSpan={3}>kr.</td></tr></tfoot>
            </table></div>
          </details>
        </> : <p>{tax?.reported ? "Der er ingen ændringer at indberette." : "Der er ingen beløb at indberette."}</p>}
      </section>
      <section>
        <h2>Gaveskema for {year}</h2>
        <div className="skat-table skat-gaveskema-table"><table aria-label={`Gaveskema for ${year}`}>
          <tbody>{gaveskemaRows.map(([label, value, old]) => <tr key={label}>
            <th scope="row">{label}</th>
            <td>{value}{old !== undefined && old !== value && <small>Sidst indberettet: {old}</small>}</td>
          </tr>)}</tbody>
        </table></div>
        {changed ? <ActionForm className="skat-gaveskema-confirm">
          <Fields action="confirm_gaveskema" values={{ version: gaveskema.version }} />
          <Submit primary>{previous ? "Bekræft indberetning af rettelser til Skattestyrelsen" : "Bekræft indberetning til Skattestyrelsen"}</Submit>
        </ActionForm> : <p className="skat-note skat-gaveskema-status">Gaveskemaet er registreret som indberettet, og tallene er uændrede.</p>}
      </section>
      <section>
        <h2>Fradragsgrænse for {deduction.year}</h2>
        <div className="row skat-deduction">
          <strong className="skat-deduction-current">{deduction.value === null ? "Ikke registreret" : kroner(deduction.value)}</strong>
          <ActionForm className="row" key={`${deduction.year}-${deduction.value}`}>
            <Fields action="max_tax_deduction" values={{ year: deduction.year }} />
            <label>Ny grænse (kr.) <input type="number" name="value" required min={1} max={999999999} step={1} defaultValue={deduction.value ?? undefined} /></label>
            <Submit>Gem</Submit>
          </ActionForm>
        </div>
      </section>
    </>
  );
}
