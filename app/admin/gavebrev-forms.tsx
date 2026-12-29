"use client";

import { useEffect, useId, useRef, useState } from "react";
import type { Agreement, IncomeCheckin } from "src/admin/gavebrev";
import {
  sourceLabels,
  statusLabels,
  type IncomeSource,
} from "src/admin/gavebrev-labels";
import { GavebrevStatus, GavebrevType } from "src/gavebrev/types";
import { ActionForm, DialogHeading, Submit } from "./submit";

function Editor({
  label,
  title,
  subtitle,
  action,
  primary,
  accessibleLabel,
  submitLabel,
  afterForm,
  children,
}: {
  label: string;
  title: string;
  subtitle?: string;
  action: string;
  primary?: boolean;
  accessibleLabel?: string;
  submitLabel?: string;
  afterForm?: (close: () => void) => React.ReactNode;
  children: React.ReactNode;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  const [open, setOpen] = useState(false);
  useEffect(() => {
    if (open && dialog.current && !dialog.current.open)
      dialog.current.showModal();
  }, [open]);
  return (
    <>
      <button
        type="button"
        className={primary ? "primary" : "quiet transfer-button"}
        aria-haspopup="dialog"
        aria-label={accessibleLabel}
        onClick={() => setOpen(true)}
      >
        {label}
      </button>
      <dialog
        ref={dialog}
        className="admin-dialog"
        aria-labelledby={titleId}
        aria-describedby={subtitle ? `${titleId}-subtitle` : undefined}
        onClose={() => setOpen(false)}
      >
        <DialogHeading id={titleId} title={title} subtitle={subtitle} />
        {open && (
          <ActionForm
            className="transfer-form gavebrev-form"
            onSuccess={() => dialog.current?.close()}
          >
            <input type="hidden" name="action" value={action} />
            {children}
            <div className="reconciliation-actions">
              <button type="button" onClick={() => dialog.current?.close()}>
                Annuller
              </button>
              <Submit primary>
                {submitLabel ?? (primary ? label : "Gem")}
              </Submit>
            </div>
          </ActionForm>
        )}
        {open && afterForm?.(() => dialog.current?.close())}
      </dialog>
    </>
  );
}

function AgreementFields({ year }: { year: number }) {
  const [type, setType] = useState(GavebrevType.Amount);
  const percent = type === GavebrevType.Percentage;
  return (
    <>
      <label>
        Donorens navn
        <input type="text" name="name" maxLength={500} required />
      </label>
      <label>
        E-mail
        <input type="email" name="email" maxLength={500} required />
      </label>
      <label>
        CPR- eller CVR-nummer
        <input
          type="text"
          name="tin"
          inputMode="numeric"
          autoComplete="off"
          required
        />
      </label>
      <label>
        Startår (aftalen løber i 10 år)
        <input
          type="number"
          name="year"
          min={1900}
          max={2099}
          defaultValue={year}
          required
        />
      </label>
      <label>
        Aftaletype
        <select
          name="type"
          value={type}
          onChange={(e) => setType(e.target.value as GavebrevType)}
        >
          <option value={GavebrevType.Amount}>Fast årligt beløb</option>
          <option value={GavebrevType.Percentage}>Procent af indkomsten</option>
        </select>
      </label>
      <label key={type}>
        {percent ? "Procent (%)" : "Årligt beløb (kr.)"}
        <input
          type="number"
          name="amount"
          step="0.01"
          min="0.01"
          max={percent ? 100 : undefined}
          required
        />
      </label>
      <label>
        {percent
          ? "Af indkomsten over (kr.)"
          : "Når indkomsten er mindst (kr.)"}
        <input
          type="number"
          name="minimum"
          step="0.01"
          min={0}
          placeholder="0"
        />
      </label>
    </>
  );
}

export function CreateAgreement({ year }: { year: number }) {
  return (
    <Editor
      label="Opret gavebrev"
      title="Nyt gavebrev"
      action="create_gavebrev"
      primary
    >
      <p>Registrerer aftalen uden at sende den til donor.</p>
      <AgreementFields year={year} />
    </Editor>
  );
}

export function ChangeAgreement({
  agreement,
  donor,
}: {
  agreement: Agreement;
  donor: string;
}) {
  if (agreement.status === GavebrevStatus.Signed) {
    if (agreement.ended) return null;
    return (
      <Editor
        label="Stop gavebrev"
        title="Stop gavebrev"
        subtitle={donor}
        action="stop_gavebrev"
      >
        <input type="hidden" name="id" value={agreement.id} />
        <p>
          Gavebrevet stoppes fra i dag. Det forbliver underskrevet i de år, hvor
          det har været aktivt.
        </p>
      </Editor>
    );
  }
  return (
    <Editor
      label="Skift status"
      title="Skift status"
      subtitle={donor}
      action="status_gavebrev"
    >
      <input type="hidden" name="id" value={agreement.id} />
      <input type="hidden" name="previous" value={agreement.status} />
      <label>
        Status
        <select name="status" defaultValue={agreement.status}>
          {Object.entries(statusLabels).map(([status, name]) => (
            <option key={status} value={status}>
              {name}
            </option>
          ))}
        </select>
      </label>
    </Editor>
  );
}

function IncomeFields({ checkin }: { checkin: IncomeCheckin }) {
  const [source, setSource] = useState<IncomeSource>(
    checkin.proof_overdue || checkin.income_verified !== null
      ? "income_verified"
      : "income_preliminary",
  );
  const [draft, setDraft] = useState<string>();
  return (
    <>
      <label>
        Kilde
        <select
          name="source"
          value={source}
          onChange={(e) => setSource(e.target.value as IncomeSource)}
        >
          {Object.entries(sourceLabels).map(([key, label]) => (
            <option key={key} value={key}>
              {label}
            </option>
          ))}
        </select>
      </label>
      <label>
        Personlig indkomst (kr.)
        <input
          type="number"
          name="amount"
          step="0.01"
          min={0}
          value={draft ?? checkin[source] ?? ""}
          onChange={(e) => setDraft(e.target.value)}
          required
        />
      </label>
    </>
  );
}

function TaxChoiceFields({
  id,
  year,
  limit,
}: {
  id: string;
  year: number;
  limit: number | null;
}) {
  const choice = limit === null ? "deduction" : limit === 0 ? "advance" : "";
  return (
    <>
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="year" value={year} />
      <label>
        Brug af årets overskud
        <select name="choice" defaultValue={choice} required>
          {limit !== null && limit !== 0 && (
            <option value="" disabled>
              Nuværende beløbsgrænse:{" "}
              {new Intl.NumberFormat("da-DK", {
                style: "currency",
                currency: "DKK",
              }).format(limit)}
            </option>
          )}
          <option value="advance">Maks. afdrag</option>
          <option value="deduction">Maks. fradrag</option>
        </select>
      </label>
    </>
  );
}

export function EditCheckin({
  id,
  donor,
  year,
  checkin,
  tier = false,
}: {
  id: string;
  donor: string;
  year: number;
  checkin: IncomeCheckin;
  tier?: boolean;
}) {
  const label = tier
    ? checkin.tier_threshold === null
      ? "Registrér tringrænse"
      : "Opdatér tringrænse"
    : "Opdatér";
  const title = tier ? label : "Opdatér indkomst";
  const subtitle = `${donor} · ${year}`;
  return (
    <Editor
      label={label}
      accessibleLabel={`${title} · ${subtitle}`}
      title={title}
      subtitle={subtitle}
      action="gavebrev_checkin"
      submitLabel={tier ? undefined : "Gem indkomst"}
      afterForm={
        tier
          ? undefined
          : (close) => (
              <ActionForm className="gavebrev-tax-choice" onSuccess={close}>
                <input
                  type="hidden"
                  name="action"
                  value="gavebrev_tax_choice"
                />
                <TaxChoiceFields
                  id={id}
                  year={year}
                  limit={checkin.limit_normal_donation}
                />
                <div className="reconciliation-actions">
                  <Submit>Gem skattevalg</Submit>
                </div>
              </ActionForm>
            )
      }
    >
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="year" value={year} />
      {tier ? (
        <>
          <input
            type="hidden"
            name="source"
            value="percentage_tier_threshold"
          />
          <label>
            Årets indkomstgrænse mellem de to satser (kr.)
            <input
              type="number"
              name="amount"
              step="0.01"
              min={checkin.tier_minimum ?? 0}
              defaultValue={checkin.tier_threshold ?? ""}
              required
            />
          </label>
        </>
      ) : (
        <IncomeFields checkin={checkin} />
      )}
    </Editor>
  );
}
