"use client";
import {
  createContext,
  useContext,
  useEffect,
  useState,
  useTransition,
} from "react";
import { perform } from "./actions";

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
  ...props
}: Omit<React.ComponentProps<"form">, "action" | "onSubmit">) {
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
          const data = new FormData(form);
          setError(undefined);
          start(async () => {
            const result = await perform(data);
            setError(result.error);
            if (result.message) {
              form.reset();
              notify(result.message);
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

export function RuleField({
  description,
  wildcard = false,
}: {
  description: string;
  wildcard?: boolean;
}) {
  const [on, setOn] = useState(false);
  return (
    <>
      <label>
        <input
          type="checkbox"
          name="remember"
          checked={on}
          onChange={(e) => setOn(e.target.checked)}
        />{" "}
        Husk teksten som regel
      </label>
      {on && (
        <input
          required
          type="text"
          name="rule"
          aria-label="Regel"
          defaultValue={description.trim().toLowerCase().replace(/\s+/g, " ")}
          title={
            wildcard
              ? "Brug * for vilkårlig tekst. Store og små bogstaver er ligegyldige."
              : "Skal matche hele teksten. Store og små bogstaver er ligegyldige."
          }
        />
      )}
    </>
  );
}

export function MatchFields({
  description,
  suggestions,
}: {
  description: string;
  suggestions: { code: string; text: string }[];
}) {
  const [code, setCode] = useState("");
  return (
    <>
      {!!suggestions.length && (
        <div className="suggestions">
          Mulige match{" "}
          {suggestions.map((s) => (
            <label key={s.code}>
              <input
                type="radio"
                checked={code === s.code}
                onChange={() => setCode(s.code)}
              />
              {s.text}
            </label>
          ))}
        </div>
      )}
      <div className="row">
        <input
          required
          type="text"
          name="code"
          value={code}
          onChange={(e) => setCode(e.target.value.trim().toLowerCase())}
          aria-label="Bankkode"
          placeholder="Skriv d-xxxx"
          pattern="d-[a-z0-9]{4}"
        />
        <RuleField description={description} />
        <Submit primary>Match betaling</Submit>
      </div>
    </>
  );
}

export function PickFields({
  amount,
  groups,
  inbound = false,
}: {
  amount: number;
  groups: { value: string; amount: number; text: string }[];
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
    return <p>Ingen {noun} i perioden. Bed om teknisk hjælp.</p>;
  return (
    <>
      <div className="suggestions">
        Mulige {noun}
        {groups.map((g) => (
          <label key={g.value}>
            <input
              type="checkbox"
              name="picked"
              value={g.value}
              checked={chosen.includes(g.value)}
              onChange={(e) =>
                setChosen(
                  e.target.checked
                    ? [...chosen, g.value]
                    : chosen.filter((v) => v !== g.value),
                )
              }
            />
            {g.text}
          </label>
        ))}
      </div>
      <div className="row">
        <small>
          {chosen.length > 0 && (difference === 0
            ? "Beløbet stemmer."
            : !inbound && difference < 0
              ? `Overførslerne afstemmes til det fulde beløb. ${(-difference).toFixed(2)} kr. er modregnet i bankposteringen.`
              : `Difference på ${difference.toFixed(2)} kr. bogføres separat.`)}
        </small>
        <Submit primary>Match {noun}</Submit>
      </div>
    </>
  );
}

export function Submit({
  children,
  primary = false,
}: {
  children: React.ReactNode;
  primary?: boolean;
}) {
  const pending = useContext(Pending);
  return (
    <button
      type="submit"
      className={primary ? "primary" : undefined}
      disabled={pending}
    >
      {pending ? "Arbejder …" : children}
    </button>
  );
}
