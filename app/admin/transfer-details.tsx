"use client";

import { useEffect, useRef, useState } from "react";
import type { DetailsField, TransferDetails } from "src/admin/transfer-history";
import { MarkdownField } from "./markdown-field";
import { ActionForm, Submit } from "./submit";

const dkk = new Intl.NumberFormat("da-DK", { style: "currency", currency: "DKK" });
const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });
const displayDate = (date: string) => date.split("-").reverse().join(".");
const transferDate = (transfer: TransferDetails) => transfer.booked_on ?? transfer.registered_on;

export function TransferDetailsEditor({ transfers }: { transfers: TransferDetails[] }) {
  const [selected, setSelected] = useState<string>();
  const dialog = useRef<HTMLDialogElement>(null);
  const transfer = transfers.find(({ id }) => id === selected);
  useEffect(() => {
    if (transfer && dialog.current && !dialog.current.open) dialog.current.showModal();
  }, [transfer]);

  function close() {
    setSelected(undefined);
    dialog.current?.close();
  }

  return (
    <section className="purpose-balances">
      <h2>Tidligere overførsler</h2>
      {!transfers.length ? <p>Der er ikke registreret nogen overførsler.</p> : (
        <div className="transfer-table past-transfer-table">
          <table aria-label="Tidligere overførsler">
            <thead><tr>
              <th scope="col">Dato</th><th scope="col">Modtager</th><th scope="col">Beløb</th><th scope="col">Handling</th>
            </tr></thead>
            <tbody>
              {transfers.map((item) => (
                <tr key={item.id} data-todo={item.todo_fields.length ? "" : undefined}>
                  <td>
                    <time dateTime={transferDate(item)}>{displayDate(transferDate(item))}</time>
                    {item.bank_message && <small className="past-transfer-bank-message">{item.bank_message}</small>}
                  </td>
                  <th scope="row">
                    {item.recipient}
                    <small className="past-transfer-unit" aria-hidden={!item.unit || undefined}>{item.unit}</small>
                  </th>
                  <td>
                    {dkk.format(item.amount)}
                    {item.amount_usd !== null && <small className="past-transfer-usd">{usd.format(item.amount_usd)}</small>}
                  </td>
                  <td>
                    <button className="transfer-button" type="button" aria-haspopup="dialog" onClick={() => setSelected(item.id)}
                      aria-label={`Oplysninger: ${item.recipient}${item.unit ? `, ${item.unit}` : ""}, ${displayDate(transferDate(item))}, ${dkk.format(item.amount)}${item.todo_fields.length ? ` · ${item.todo_fields.length} til opfølgning` : ""}`}>
                      Oplysninger
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <dialog ref={dialog} className="admin-dialog transfer-details-dialog" aria-labelledby="transfer-details-title"
        onClose={() => setSelected(undefined)}>
        {transfer && <>
          <div className="admin-dialog-heading">
            <div>
              <h2 id="transfer-details-title">Oplysninger</h2>
              <p>{displayDate(transferDate(transfer))} · {transfer.recipient}{transfer.unit && ` · ${transfer.unit}`} · {dkk.format(transfer.amount)}</p>
            </div>
            <button type="button" className="quiet admin-dialog-close" onClick={close} aria-label="Luk">×</button>
          </div>
          <TransferForm key={`${transfer.id}:${transfer.version}`}
            transfer={transfer} onSaved={close} />
        </>}
      </dialog>
    </section>
  );
}

function TransferForm({ transfer, onSaved }: { transfer: TransferDetails; onSaved: () => void }) {
  const [todo, setTodo] = useState(transfer.todo_fields);

  function field(name: DetailsField, label: string, render: (labelId: string) => React.ReactNode) {
    const marked = todo.includes(name), labelId = `transfer-${name}-label`;
    return (
      <div className="transfer-detail-field" data-todo={marked ? "" : undefined}>
        <div className="transfer-detail-label">
          <span id={labelId}>{label}</span>
          <button type="button" className="quiet transfer-todo-button" aria-label={`${label} · opfølgning`} aria-pressed={marked}
            title={marked ? "Fjern markering til opfølgning" : "Markér til opfølgning"}
            onClick={() => setTodo((previous) => previous.includes(name) ? previous.filter((field) => field !== name) : [...previous, name])}>!</button>
        </div>
        {render(labelId)}
      </div>
    );
  }
  function input(name: DetailsField, label: string, type = "text", maxLength = 200) {
    return field(name, label, (labelId) => <input name={name} type={type} maxLength={maxLength} aria-labelledby={labelId}
      defaultValue={transfer[name] ?? ""} />);
  }
  function number(name: "unit_cost_external" | "unit_cost_conversion" | "life_cost_external", label: string) {
    return field(name, label, (labelId) => <input name={name} type="text" inputMode="decimal" maxLength={28} aria-labelledby={labelId}
      defaultValue={transfer[name] ?? ""} placeholder={transfer.mixed_fields.includes(name) ? "Forskellige værdier" : undefined} />);
  }
  function markdown(name: "unit_cost_notes" | "life_cost_notes" | "effectiveness_status" | "receipt" | "allocation_receipt" | "report" | "geography", label: string) {
    return field(name, label, (labelId) => <MarkdownField name={name} label={label} labelledBy={labelId} value={transfer[name]} />);
  }

  return (
    <ActionForm className="transfer-detail-form" onSuccess={onSaved}>
      <input type="hidden" name="action" value="save_transfer_details" />
      <input type="hidden" name="id" value={transfer.id} />
      <input type="hidden" name="version" value={transfer.version} />
      <input type="hidden" name="save_todos" value="1" />
      {todo.map((name) => <input type="hidden" name="todo_field" value={name} key={name} />)}
      {transfer.mixed_fields.length > 0 && <p className="transfer-detail-help">
        Lad felter med forskellige tal stå tomme for at beholde de eksisterende tal, eller indtast en fælles værdi.
      </p>}
      <fieldset>
        <legend>Enhed</legend>
        {transfer.prefilled_from && <p className="transfer-detail-help">
          Forslag fra overførslen den {displayDate(transfer.prefilled_from)}.
        </p>}
        <div className="transfer-detail-grid">
          {input("unit_gw", "Enhed hos kilden (fx GiveWell)")}{input("unit", "Enhed hos Giv Effektivt")}
          {markdown("unit_cost_notes", "Kilde og noter til enhedspris")}{number("unit_cost_conversion", "GE-enheder pr. kildeenhed")}
        </div>
      </fieldset>
      <fieldset>
        <legend>Effekt</legend>
        <div className="transfer-detail-grid">
          {number("unit_cost_external", "Pris pr. kildeenhed (USD)")}{number("life_cost_external", "Pris pr. reddet liv (USD)")}
          {markdown("effectiveness_status", "Status for effektestimat")}{markdown("life_cost_notes", "Kilde og noter til pris pr. reddet liv")}
        </div>
      </fieldset>
      <fieldset>
        <legend>Dokumentation</legend>
        <div className="transfer-detail-grid">
          {input("message_recipient", "Besked til modtager", "text", 10000)}
          {input("receipt_on", "Kvitteringsdato", "date")}
          {markdown("receipt", "Kvittering")}{markdown("allocation_receipt", "Fordelingsbilag")}
          {markdown("report", "Rapport")}{markdown("geography", "Geografi og øvrige oplysninger")}
        </div>
      </fieldset>
      <Submit primary>Gem oplysninger</Submit>
    </ActionForm>
  );
}
