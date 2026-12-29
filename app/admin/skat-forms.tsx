"use client";

import { useId, useRef, useState, type ChangeEvent } from "react";
import { formatCprInput, invalidCprChecksum, validCpr } from "src/admin/cpr";
import { ActionForm, DialogHeading, Submit } from "./submit";

function cprError(cpr: string) {
  return cpr.length === 11 && !validCpr(cpr) ? invalidCprChecksum : "";
}

export function ReviewCpr({ id, email, tin, suggestions }: {
  id: string;
  email: string;
  tin: string;
  suggestions: { id: string; email: string; tin: string }[];
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const cprInput = useRef<HTMLInputElement>(null);
  const [cpr, setCpr] = useState("");
  const titleId = useId();
  const feedbackId = `${titleId}-cpr-feedback`;
  const close = () => dialog.current?.close();
  const hasSuggestions = suggestions.length > 0;
  const error = cprError(cpr);

  function updateCpr(event: ChangeEvent<HTMLInputElement>) {
    const input = event.currentTarget;
    const formatted = formatCprInput(input.value);
    if (formatted !== input.value) {
      const digitsBeforeCaret = input.value.slice(0, input.selectionStart ?? input.value.length).replace(/\D/g, "").length;
      const caret = Math.min(digitsBeforeCaret > 6 ? digitsBeforeCaret + 1 : digitsBeforeCaret, formatted.length);
      input.value = formatted;
      input.setSelectionRange(caret, caret);
    }
    input.setCustomValidity(cprError(formatted));
    setCpr(formatted);
  }
  return (
    <>
      <button type="button" className="quiet transfer-button" aria-haspopup="dialog"
        aria-label={hasSuggestions ? `Se ${suggestions.length} CPR-forslag for ${email}` : `Intet forslag – ret CPR-nummer for ${email}`}
        onClick={() => dialog.current?.showModal()}>
        {hasSuggestions ? `${suggestions.length} forslag` : "Intet forslag"}
      </button>
      <dialog ref={dialog} className="admin-dialog skat-cpr-dialog" aria-labelledby={titleId} aria-describedby={`${titleId}-subtitle`}
        onClose={() => {
          cprInput.current?.setCustomValidity("");
          setCpr("");
        }}>
        <DialogHeading id={titleId} title="Ret CPR-nummer" subtitle={`${tin} · ${email}`} />
        {hasSuggestions && <ActionForm className="transfer-form" onSuccess={close}>
          <input type="hidden" name="action" value="merge_skat_donor" />
          <input type="hidden" name="id" value={id} />
          <p>Tjek først, at begge donorprofiler tilhører samme person. Vi flytter donationer og gavebreve til den profil, du vælger, og fjerner den gamle profil.</p>
          <label>
            Erstat med en eksisterende donorprofil
            <select name="target" required defaultValue="">
              <option value="" disabled>Vælg en donorprofil</option>
              {suggestions.map((candidate) => <option value={candidate.id} key={candidate.id}>{candidate.tin} · {candidate.email}</option>)}
            </select>
          </label>
          <div className="reconciliation-actions">
            <Submit primary>Læg donorprofiler sammen</Submit>
          </div>
        </ActionForm>}
        <ActionForm className={hasSuggestions ? "skat-cpr-manual" : undefined} onSuccess={close}>
          <input type="hidden" name="action" value="correct_skat_cpr" />
          <input type="hidden" name="id" value={id} />
          <input type="hidden" name="previous" value={tin} />
          <label>
            Indtast det korrekte CPR-nummer
            <input ref={cprInput} type="text" name="tin" inputMode="numeric" autoComplete="off" required
              value={cpr} onChange={updateCpr} aria-describedby={feedbackId} aria-invalid={!!error}
              pattern="[0-9]{6}-[0-9]{4}" title="10 cifre" placeholder="DDMMÅÅ-XXXX" />
            <small id={feedbackId} aria-live="polite" className={error ? "skat-cpr-invalid" : "skat-cpr-valid"}>
              {error || (cpr.length === 11 ? "Kontrolcifrene stemmer." : "")}
            </small>
          </label>
          <div className="reconciliation-actions">
            <button type="button" onClick={close}>Annuller</button>
            <Submit primary={!hasSuggestions}>Gem CPR-nummer</Submit>
          </div>
        </ActionForm>
      </dialog>
    </>
  );
}
