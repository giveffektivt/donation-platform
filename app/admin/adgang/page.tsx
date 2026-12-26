import { freshAdminLoginPath, requireAdminPasskeyPage } from "src/admin/auth";
import { hasAdminPasskeys } from "src/admin/passkeys";
import { Logo } from "../logo";
import { PasskeyForm } from "./passkey-form";

export default async function AdminAccess() {
  const { subject, expiresAt } = await requireAdminPasskeyPage();
  const hasPasskeys = await hasAdminPasskeys(subject);
  return (
    <>
      <header>
        <div className="bar">
          <Logo />
        </div>
      </header>
      <main>
        <h1>Administration</h1>
        <PasskeyForm
          hasPasskeys={hasPasskeys}
          expiresInMs={expiresAt - Date.now()}
          emailLoginUrl={freshAdminLoginPath}
        />
        <p>
          <a href={freshAdminLoginPath}>Log ind med en anden e-mailadresse</a>
        </p>
      </main>
    </>
  );
}
