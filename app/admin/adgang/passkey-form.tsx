"use client";

import {
  startAuthentication,
  startRegistration,
} from "@simplewebauthn/browser";
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type FormEvent,
} from "react";
import {
  beginAuthentication,
  beginRegistration,
  finishAuthentication,
  finishRegistration,
} from "./actions";

export function PasskeyForm({
  hasPasskeys,
  expiresInMs,
  emailLoginUrl,
}: {
  hasPasskeys: boolean;
  expiresInMs: number;
  emailLoginUrl: string;
}) {
  const [registered, setRegistered] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [showRetry, setShowRetry] = useState(false);
  const autoAttempted = useRef(false);
  const canSignIn = hasPasskeys || registered;

  const signIn = useCallback(async () => {
    setBusy(true);
    setError("");
    try {
      const optionsJSON = await beginAuthentication();
      if (
        !optionsJSON ||
        (await finishAuthentication(
          await startAuthentication({ optionsJSON }),
        )) === false
      ) {
        setShowRetry(true);
        setError("Adgangsnøglen blev ikke godkendt. Prøv igen.");
      }
    } catch {
      setShowRetry(true);
      setError("Kunne ikke bruge adgangsnøglen. Prøv igen.");
    } finally {
      setBusy(false);
    }
  }, []);

  useEffect(() => {
    if (!canSignIn || autoAttempted.current) return;
    autoAttempted.current = true;
    void signIn();
  }, [canSignIn, signIn]);

  useEffect(() => {
    const timer = window.setTimeout(
      () => window.location.replace(emailLoginUrl),
      Math.max(0, expiresInMs),
    );
    return () => window.clearTimeout(timer);
  }, [emailLoginUrl, expiresInMs]);

  async function register(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const code = String(new FormData(form).get("code") ?? "").trim();
    setBusy(true);
    setError("");
    try {
      const optionsJSON = await beginRegistration(code);
      if (!optionsJSON) {
        setError("Registreringskoden er ugyldig eller udløbet.");
      } else if (
        await finishRegistration(await startRegistration({ optionsJSON }))
      ) {
        form.reset();
        setRegistered(true);
      } else {
        setError(
          "Adgangsnøglen blev ikke registreret. Prøv igen, eller bed om en ny kode.",
        );
      }
    } catch {
      setError("Kunne ikke registrere adgangsnøglen. Prøv igen.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      {error && <p role="alert">{error}</p>}
      {registered && <p role="status">Adgangsnøglen er registreret.</p>}
      {canSignIn ? (
        showRetry ? (
          <p>
            <button
              className="button primary"
              type="button"
              disabled={busy}
              onClick={signIn}
            >
              Brug adgangsnøgle
            </button>
          </p>
        ) : (
          <p role="status">Venter på din adgangsnøgle…</p>
        )
      ) : (
        <p>
          Du har endnu ingen adgangsnøgle. Bed en administrator om en
          registreringskode.
        </p>
      )}
      <details open={!canSignIn}>
        <summary>Registrer en adgangsnøgle</summary>
        <form className="row" method="post" onSubmit={register}>
          <label htmlFor="enrollment-code">Registreringskode</label>
          <input
            id="enrollment-code"
            name="code"
            type="password"
            autoComplete="off"
            required
          />
          <button type="submit" className="button" disabled={busy}>
            Registrer
          </button>
        </form>
      </details>
    </>
  );
}
