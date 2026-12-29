"use client";
import {
  createContext,
  useContext,
  useEffect,
  useId,
  useRef,
  useState,
  useTransition,
} from "react";
import type { BankSuggestion, MatchAction } from "src/admin/bank-suggestions";
import { perform, previewTransfer } from "./actions";

const Notify = createContext<(message: string) => void>(() => {});
const Pending = createContext(false);

export function Notices({ children }: { children: React.ReactNode }) {
  const [message, setMessage] = useState<string | null>(null);
  useEffect(() => {
    if (!message) return;
    const timer = setTimeout(() => setMessage(null), 6000);
    return () => clearTimeout(timer);
  }, [message]);
  return (
    <Notify.Provider value={setMessage}>
      {children}
      {message && (
        <p className="toast" role="status" onClick={() => setMessage(null)}>
          {message}
        </p>
      )}
    </Notify.Provider>
  );
}

export function ActionForm({
  children,
  onSuccess,
  onError,
  ...props
}: Omit<React.ComponentProps<"form">, "action" | "onSubmit"> & {
  onSuccess?: () => void;
  onError?: () => void;
}) {
  const notify = useContext(Notify);
  const [error, setError] = useState<string>();
  const [pending, start] = useTransition();
  return (
    <Pending.Provider value={pending}>
      <form
        {...props}
        onSubmit={(e) => {
          e.preventDefault();
          if (pending) return;
          const form = e.currentTarget;
          const data = new FormData(form, (e.nativeEvent as SubmitEvent).submitter);
          setError(undefined);
          start(async () => {
            const result = await perform(data);
            setError(result.error);
            if (result.error) onError?.();
            if (result.message) {
              form.reset();
              notify(result.message);
              onSuccess?.();
            }
          });
        }}
      >
        {children}
        {error && <p role="alert">{error}</p>}
      </form>
    </Pending.Provider>
  );
}

const matchLabels: Record<MatchAction, string> = {
  new: "Match med ny donation",
  monthly: "Match med månedlig donation",
  change: "Skift månedligt beløb",
  once: "Registrér som ny engangsdonation",
  start_monthly: "Registrér som månedlig donation fra",
};

const currency = new Intl.NumberFormat("da-DK", { style: "currency", currency: "DKK" });

export function MatchFields({
  id,
  amount,
  description,
  canRememberText,
  suggestions,
}: {
  id: string;
  amount: number;
  description: string;
  canRememberText: boolean;
  suggestions: BankSuggestion[];
}) {
  const [selected, setSelected] = useState<string>();
  const choice = suggestions.length === 1 ? suggestions[0] : suggestions.find((s) => s.id === selected);
  if (!suggestions.length) return null;

  return (
    <div className="bank-match">
      <fieldset className="match-options">
        <legend>Vælg det forslag, der passer. Er du i tvivl, så lad posteringen stå åben.</legend>
        {suggestions.map((s) => {
          const checked = choice?.id === s.id;
          const existingCode = s.actions.some((action) => action !== "once");
          return (
            <div key={s.id} className="bank-candidate">
              <label>
                <input
                  type="radio"
                  name={`candidate-${id}`}
                  checked={checked}
                  onChange={() => setSelected(s.id)}
                />
                <span>
                  <strong>{s.name || s.email || "Ukendt donor"}</strong>
                  {` → ${s.code}`}
                  {s.name && s.email && s.name !== s.email && <small>{s.email}</small>}
                  <small>
                    {s.reason}
                  </small>
                </span>
              </label>
              {checked && (
                <ActionForm className="bank-match-form">
                  <input type="hidden" name="action" value="match" />
                  <input type="hidden" name="id" value={id} />
                  <input type="hidden" name="code" value={s.code} />
                  <input type="hidden" name="target" value={s.id} />
                  <div className="reconciliation-actions">
                    {s.actions.map((action) => (
                      <Submit key={action} name="match_action" value={action}>
                        {matchLabels[action]}
                        {action === "monthly" && ` ${s.code}`}
                        {action === "change" && `: ${currency.format(s.amount)} → ${currency.format(amount)}`}
                        {action === "start_monthly" && ` ${s.monthlyStart}`}
                      </Submit>
                    ))}
                  </div>
                  {canRememberText && (s.reason === "koden ligner" || existingCode) && (
                    <label className="remember-match">
                      <input type="hidden" name="rule" value={description} />
                      <input type="checkbox" name="remember" /> {`Husk “${description}” som ${s.code}`}
                    </label>
                  )}
                </ActionForm>
              )}
            </div>
          );
        })}
      </fieldset>
    </div>
  );
}

export function DialogHeading({ id, title, subtitle }: {
  id: string;
  title: string;
  subtitle?: React.ReactNode;
}) {
  return (
    <div className="admin-dialog-heading">
      <div>
        <h2 id={id}>{title}</h2>
        {subtitle && <p id={`${id}-subtitle`}>{subtitle}</p>}
      </div>
      <form method="dialog">
        <button type="submit" className="quiet admin-dialog-close" aria-label="Luk dialog">×</button>
      </form>
    </div>
  );
}

export function IgnoreActions({
  id,
  description,
  incoming,
  canRememberText,
}: {
  id: string;
  description: string;
  incoming: boolean;
  canRememberText: boolean;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [editing, setEditing] = useState(false);
  const titleId = `ignore-rule-${id}`;
  useEffect(() => {
    if (editing && dialog.current && !dialog.current.open) dialog.current.showModal();
  }, [editing]);

  return (
    <>
      <ActionForm className="bank-ignore-form">
        <input type="hidden" name="action" value="ignore" />
        <input type="hidden" name="id" value={id} />
        <div className="reconciliation-actions">
          <Submit>{incoming ? "Markér som ikke en donation" : "Ignorér postering"}</Submit>
          {canRememberText && (
            <button type="button" onClick={() => setEditing(true)}>Ignorér også fremtidige…</button>
          )}
        </div>
      </ActionForm>
      {canRememberText && (
        <dialog ref={dialog} className="admin-dialog" aria-labelledby={titleId} aria-describedby={`${titleId}-subtitle`} onClose={() => setEditing(false)}>
          <DialogHeading id={titleId} title="Ignorér posteringer" subtitle="Denne og lignende posteringer" />
          <p>Reglen gælder åbne og fremtidige posteringer. Brug <code>*</code> for vilkårlig tekst.</p>
          {editing && (
            <ActionForm onSuccess={() => dialog.current?.close()}>
              <input type="hidden" name="action" value="ignore_matching_text" />
              <input type="hidden" name="id" value={id} />
              <label>
                Banktekst eller mønster
                <input type="text" name="rule" defaultValue={description} required />
              </label>
              <div className="reconciliation-actions">
                <button type="button" onClick={() => dialog.current?.close()}>Annuller</button>
                <Submit>Gem regel</Submit>
              </div>
            </ActionForm>
          )}
        </dialog>
      )}
    </>
  );
}

export function TransferDestination({ id, version, earmark, recipient, choices }: {
  id: string;
  version: string;
  earmark: string;
  recipient: string;
  choices: { id: string; label: string }[];
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  const [editing, setEditing] = useState(false);
  useEffect(() => {
    if (editing && dialog.current && !dialog.current.open) dialog.current.showModal();
  }, [editing]);

  return (
    <>
      <button className="quiet transfer-button" type="button" aria-label={`Skift modtager for ${earmark}`} aria-haspopup="dialog" onClick={() => setEditing(true)}>
        Skift
      </button>
      <dialog ref={dialog} className="admin-dialog" aria-labelledby={titleId} aria-describedby={`${titleId}-subtitle`} onClose={() => setEditing(false)}>
        <DialogHeading id={titleId} title="Skift modtager" subtitle={earmark} />
        <p>Nuværende modtager: {recipient}</p>
        {editing && (
          <ActionForm className="transfer-form" onSuccess={() => dialog.current?.close()}>
            <input type="hidden" name="action" value="change_transfer_destination" />
            <input type="hidden" name="id" value={id} />
            <input type="hidden" name="version" value={version} />
            <label>
              Ny modtager
              <select required name="destination" defaultValue="">
                <option value="" disabled>Vælg modtager</option>
                {choices.map((choice) => <option key={choice.id} value={choice.id}>{choice.label}</option>)}
              </select>
            </label>
            <div className="reconciliation-actions">
              <button type="button" onClick={() => dialog.current?.close()}>Annuller</button>
              <Submit primary>Gem</Submit>
            </div>
          </ActionForm>
        )}
      </dialog>
    </>
  );
}

type Registration = {
  id: string;
  version: string;
  today: string;
  amount: string;
};

export function TransferRegistration({ earmark, recipient, ...registration }: Registration & {
  earmark: string;
  recipient: string;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  const [editing, setEditing] = useState(false);
  useEffect(() => {
    if (editing && dialog.current && !dialog.current.open) dialog.current.showModal();
  }, [editing]);

  return (
    <>
      <button className="quiet transfer-button" type="button" aria-label={`Opret overførsel for ${earmark}`} aria-haspopup="dialog"
        disabled={Number(registration.amount) <= 0} onClick={() => setEditing(true)}>
        Opret overførsel
      </button>
      <dialog ref={dialog} className="admin-dialog" aria-labelledby={titleId} aria-describedby={`${titleId}-subtitle`} onClose={() => setEditing(false)}>
        <DialogHeading id={titleId} title="Opret overførsel" subtitle={`${earmark} → ${recipient}`} />
        <p>Registreringen reserverer donationerne, men sender ikke penge. Afstem betalingen, når den fremgår af kontoudtoget.</p>
        {editing && <TransferRegistrationForm {...registration} close={() => dialog.current?.close()} />}
      </dialog>
    </>
  );
}

function TransferRegistrationForm({ id, version, today, amount, close }: Registration & { close: () => void }) {
  const [day, setDay] = useState(today);
  const [preview, setPreview] = useState<{ day: string; amount: string } | null>({ day: today, amount });
  const [previewError, setPreviewError] = useState<{ day: string; message: string }>();
  const [loading, start] = useTransition();
  const confirmedAmount = preview?.day === day ? preview.amount : undefined;
  return (
    <ActionForm className="transfer-form" onSuccess={close} onError={() => setPreview(null)}>
      <input type="hidden" name="action" value="register_transfer" />
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="version" value={version} />
      <input type="hidden" name="amount" value={confirmedAmount ?? ""} />
      <label>
        Overførselsdato
        <input required type="date" name="day" value={day} max={today} onChange={(e) => setDay(e.target.value)} />
      </label>
      {confirmedAmount !== undefined && (
        <p>Beløb: <strong>{currency.format(Number(confirmedAmount))}</strong>
          {Number(confirmedAmount) <= 0 && " · Ingen modtagne donationer til overførsel."}
        </p>
      )}
      {previewError?.day === day && <p role="alert">{previewError.message}</p>}
      <div className="reconciliation-actions">
        <button type="button" onClick={close}>Annuller</button>
        {confirmedAmount === undefined ? (
          <button type="button" className="primary" disabled={loading || !day || day > today} onClick={() => {
            setPreviewError(undefined);
            start(async () => {
              try {
                const result = await previewTransfer(id, version, day);
                if (result.amount !== undefined) setPreview({ day, amount: result.amount });
                else setPreviewError({ day, message: result.error });
              } catch {
                setPreviewError({ day, message: "Beløbet kunne ikke hentes. Prøv igen." });
              }
            });
          }}>{loading ? "Henter …" : "Vis beløb"}</button>
        ) : Number(confirmedAmount) > 0 && <Submit primary>Opret overførsel</Submit>}
      </div>
    </ActionForm>
  );
}

export function PickFields({
  amount,
  groups,
  inbound = false,
}: {
  amount: number;
  groups: { value: string; amount: number; text: string; details?: string[] }[];
  inbound?: boolean;
}) {
  const [chosen, setChosen] = useState<string[]>([]);
  const total = groups
    .filter((g) => chosen.includes(g.value))
    .reduce((sum, g) => sum + g.amount, 0);
  const difference =
    Math.round((inbound ? total - amount : amount - total) * 100) / 100;
  const noun = inbound ? "betalinger" : "overførsler";
  if (!groups.length)
    return <p>Ingen {noun} i perioden.{inbound && " Bed om teknisk hjælp."}</p>;
  const options = groups.map((g) => (
    <div key={g.value} className={inbound ? undefined : "bank-candidate"}>
      <label>
        <input
          type="checkbox"
          name="picked"
          value={g.value}
          checked={chosen.includes(g.value)}
          onChange={(e) => {
            const checked = e.target.checked;
            setChosen((current) => checked ? [...current, g.value] : current.filter((v) => v !== g.value));
          }}
        />
        {inbound ? <span>{g.text}</span> : (
          <span>
            <strong>{g.text}</strong> · {currency.format(g.amount)}
            {g.details?.map((detail) => <small key={detail}>{detail}</small>)}
          </span>
        )}
      </label>
    </div>
  ));
  const note = difference === 0
    ? "Beløbet stemmer."
    : !inbound && difference < 0
      ? `Overførslerne afstemmes til det fulde beløb. ${currency.format(-difference)} er modregnet i bankposteringen.`
      : `Difference på ${currency.format(difference)} bogføres separat.`;
  return (
    <>
      {inbound ? (
        <div className="match-options">
          <small>Mulige betalinger</small>
          {options}
        </div>
      ) : (
        <fieldset className="match-options">
          <legend>Vælg den eller de overførsler, posteringen dækker. Er du i tvivl, så lad den stå åben.</legend>
          {options}
        </fieldset>
      )}
      <div className={inbound ? "row" : "reconciliation-actions transfer-match-summary"}>
        {chosen.length > 0 && <small>{note}</small>}
        <Submit primary={inbound}>{inbound ? "Match betalinger" : "Match valgte overførsler"}</Submit>
      </div>
    </>
  );
}

export function Submit({
  children,
  primary = false,
  name,
  value,
}: {
  children: React.ReactNode;
  primary?: boolean;
  name?: string;
  value?: string;
}) {
  const pending = useContext(Pending);
  return (
    <button
      type="submit"
      name={name}
      value={value}
      className={primary ? "primary" : undefined}
      disabled={pending}
    >
      {pending ? "Arbejder …" : children}
    </button>
  );
}
