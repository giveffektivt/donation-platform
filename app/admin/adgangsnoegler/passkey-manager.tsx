"use client";

import { startRegistration } from "@simplewebauthn/browser";
import {
  useEffect,
  useId,
  useRef,
  useState,
  useTransition,
  type FormEvent,
} from "react";
import { DialogHeading } from "../submit";
import {
  beginRegistration,
  finishRegistration,
  removePasskey,
  renamePasskey,
} from "./actions";

type Passkey = {
  id: string;
  name: string | null;
  lastUsed: string | null;
  current: boolean;
};

const dateTime = new Intl.DateTimeFormat("da-DK", {
  dateStyle: "medium",
  timeStyle: "short",
  timeZone: "Europe/Copenhagen",
});

export function PasskeyManager({ keys }: { keys: Passkey[] }) {
  const [busy, startTransition] = useTransition();
  const [message, setMessage] = useState<{ text: string; error: boolean }>();
  const [renaming, setRenaming] = useState<Passkey>();
  const renameDialog = useRef<HTMLDialogElement>(null);
  const renameTitle = useId();

  useEffect(() => {
    const modal = renameDialog.current;
    if (!renaming || !modal || modal.open) return;
    modal.showModal();
    const input = modal.querySelector("input");
    input?.focus();
    input?.select();
  }, [renaming]);

  function run(action: () => Promise<string | void>, failure: string) {
    setMessage(undefined);
    startTransition(async () => {
      try {
        const text = await action();
        if (text) setMessage({ text, error: false });
      } catch {
        setMessage({ text: failure, error: true });
      }
    });
  }

  function submitName(
    event: FormEvent<HTMLFormElement>,
    action: (name: string, form: HTMLFormElement) => Promise<string>,
    failure: string,
  ) {
    event.preventDefault();
    const form = event.currentTarget;
    const name = String(new FormData(form).get("name") ?? "").trim();
    if (!name) {
      setMessage({ text: "Giv adgangsnøglen et navn.", error: true });
      return;
    }
    run(() => action(name, form), failure);
  }

  function remove(key: Passkey) {
    const confirmation = key.current
      ? "Vil du fjerne adgangsnøglen til denne session? Du skal logge ind igen med en anden adgangsnøgle."
      : `Vil du fjerne adgangsnøglen «${key.name ?? "Uden navn"}»?`;
    if (!window.confirm(confirmation)) return;
    run(async () => {
      const result = await removePasskey(key.id);
      if (result === "last") {
        setMessage({
          text: "Du kan ikke fjerne din sidste adgangsnøgle.",
          error: true,
        });
        return;
      }
      if (result !== "removed") throw new Error();
      return "Adgangsnøglen er fjernet.";
    }, "Kunne ikke fjerne adgangsnøglen. Prøv igen.");
  }

  return (
    <>
      {message && !renaming && (
        <p role={message.error ? "alert" : "status"}>{message.text}</p>
      )}
      <ul className="passkey-list" role="list">
        {keys.map((key) => {
          const name = key.name ?? "Adgangsnøgle uden navn";
          return (
            <li key={key.id}>
              <div className="passkey-info">
                <strong>
                  {key.current && (
                    <svg
                      className="passkey-current"
                      width="16"
                      height="16"
                      viewBox="0 0 16 16"
                      fill="none"
                      stroke="currentColor"
                      role="img"
                      aria-label="Brugt til denne session"
                    >
                      <title>Brugt til denne session</title>
                      <circle cx="8" cy="8" r="7" />
                      <path
                        d="m4.5 8 2.4 2.4 4.6-4.6"
                        strokeLinecap="round"
                        strokeLinejoin="round"
                      />
                    </svg>
                  )}
                  {name}
                </strong>
                {key.lastUsed && (
                  <small>
                    Sidst brugt:{" "}
                    <time dateTime={key.lastUsed}>
                      {dateTime.format(new Date(key.lastUsed))}
                    </time>
                  </small>
                )}
              </div>
              <div className="passkey-actions">
                <button
                  type="button"
                  className="quiet"
                  aria-label={`Omdøb ${name}`}
                  aria-haspopup="dialog"
                  disabled={busy}
                  onClick={() => {
                    setMessage(undefined);
                    setRenaming(key);
                  }}
                >
                  Omdøb
                </button>
                {keys.length > 1 && (
                  <button
                    type="button"
                    className="quiet"
                    aria-label={`Fjern ${name}`}
                    disabled={busy}
                    onClick={() => remove(key)}
                  >
                    Fjern
                  </button>
                )}
              </div>
            </li>
          );
        })}
      </ul>
      <dialog
        ref={renameDialog}
        className="admin-dialog"
        aria-labelledby={renameTitle}
        onClose={() => {
          setRenaming(undefined);
          setMessage((previous) => (previous?.error ? undefined : previous));
        }}
      >
        {renaming && (
          <>
            <DialogHeading id={renameTitle} title="Omdøb adgangsnøgle" />
            <form
              key={renaming.id}
              method="post"
              onSubmit={(event) =>
                submitName(
                  event,
                  async (name) => {
                    if (!(await renamePasskey(renaming.id, name)))
                      throw new Error();
                    renameDialog.current?.close();
                    return "Navnet er gemt.";
                  },
                  "Kunne ikke gemme navnet. Prøv igen.",
                )
              }
            >
              <label>
                Navn
                <input
                  type="text"
                  name="name"
                  defaultValue={renaming.name ?? ""}
                  maxLength={80}
                  required
                />
              </label>
              {message?.error && <p role="alert">{message.text}</p>}
              <button type="submit" className="primary" disabled={busy}>
                Gem navn
              </button>
            </form>
          </>
        )}
      </dialog>
      <div className="passkey-add">
        <form
          className="row"
          method="post"
          onSubmit={(event) =>
            submitName(
              event,
              async (name, form) => {
                const optionsJSON = await beginRegistration();
                if (
                  !(await finishRegistration(
                    await startRegistration({ optionsJSON }),
                    name,
                  ))
                ) {
                  throw new Error();
                }
                form.reset();
                return "Adgangsnøglen er tilføjet.";
              },
              "Kunne ikke tilføje adgangsnøglen. Prøv igen.",
            )
          }
        >
          <input
            name="name"
            aria-label="Navn på ny adgangsnøgle"
            placeholder="Navn, fx Arbejdsmobil"
            maxLength={80}
            required
          />
          <button type="submit" className="primary" disabled={busy}>
            Tilføj adgangsnøgle
          </button>
        </form>
        {keys.length === 1 && (
          <small>Den sidste adgangsnøgle kan ikke fjernes.</small>
        )}
      </div>
    </>
  );
}
