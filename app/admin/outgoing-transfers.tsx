import { danishDate, kroner } from "src/admin/accounting";
import { groupExpectedBalances } from "src/admin/expected-balances";
import { isSmartTransfer, outgoingTransfers, transferEarmarkLabel } from "src/admin/transfers";
import { dbExecuteInTransaction } from "src/db/client";
import { DonationRecipient } from "src/donation/types";
import { getTransferDetails } from "src/admin/transfer-history";
import { TransferDestination, TransferRegistration } from "./submit";
import { TransferDetailsEditor } from "./transfer-details";

export async function OutgoingTransfers() {
  const { templates, awaiting, today, details } = await dbExecuteInTransaction(async (db) => ({
    ...await outgoingTransfers(db),
    details: await getTransferDetails(db),
  }));
  const groups = groupExpectedBalances(templates);
  const destinations = groups.flatMap(({ rows }) => rows.filter((t) => !isSmartTransfer(t.earmark)).map((t) => ({
    id: t.id,
    label: `${t.recipient} · ${t.label}`,
  })));
  const awaitingByRecipient = [...Map.groupBy(awaiting, (t) => t.recipient)]
    .sort(([a], [b]) => a.localeCompare(b, "da-DK"));
  return (
    <>
      {awaitingByRecipient.length > 0 && <section className="purpose-balances">
        <h2>Registrerede overførsler, der afventer afstemning</h2>
        {awaitingByRecipient.map(([recipient, transfers]) => (
          <div key={recipient}>
            <p className="line">
              <span>{recipient}</span><strong>{kroner(transfers[0].recipient_total)}</strong>
            </p>
            <ul className="registered-transfer-list" role="list">
              {transfers.map((t) => (
                <li className="line" key={t.id}>
                  <span><time dateTime={t.day}>{danishDate(t.day)}</time> · {transferEarmarkLabel(t.earmark)}</span>
                  <span>{kroner(t.amount)}</span>
                </li>
              ))}
            </ul>
          </div>
        ))}
      </section>}
      {templates.length ? (
        <section className="purpose-balances">
          <h2>Forventede overførsler</h2>
          <p>Modtagne donationer, der ikke er registreret til overførsel, pr. {danishDate(today)}.</p>
          <div className="transfer-table">
            <table aria-label="Forventede overførsler">
              <thead>
                <tr>
                  <th scope="col">Formål</th>
                  <th scope="col">Modtager</th>
                  <th scope="col">Beløb</th>
                  <th scope="col">Handling</th>
                </tr>
              </thead>
              {groups.map(({ id, heading, rows }) => (
                <tbody key={id}>
                  {heading && <tr><th scope="rowgroup" colSpan={4}><h3>{heading}</h3></th></tr>}
                  {rows.map((t) => (
                    <tr key={t.id}>
                      <th scope="row" className={heading ? "transfer-group-member" : undefined}>
                        {t.earmark === DonationRecipient.SmartFordeling ? <strong>{t.label}</strong> : t.label}
                      </th>
                      <td>
                        <div className="transfer-recipient">
                          {t.recipient}
                          {isSmartTransfer(t.earmark) && destinations.length > 0 && (
                            <TransferDestination
                              id={t.id}
                              version={t.version}
                              earmark={transferEarmarkLabel(t.earmark)}
                              recipient={t.recipient}
                              choices={destinations}
                            />
                          )}
                        </div>
                      </td>
                      <td>{kroner(Number(t.amount))}</td>
                      <td>
                        <TransferRegistration
                          id={t.id}
                          version={t.version}
                          amount={t.amount}
                          earmark={transferEarmarkLabel(t.earmark)}
                          recipient={t.recipient}
                          today={today}
                        />
                      </td>
                    </tr>
                  ))}
                </tbody>
              ))}
            </table>
          </div>
        </section>
      ) : (
        <section>
          <h2>Forventede overførsler</h2>
          <p>Der er ikke opsat nogen forventede overførsler.</p>
        </section>
      )}
      <TransferDetailsEditor transfers={details} />
    </>
  );
}
