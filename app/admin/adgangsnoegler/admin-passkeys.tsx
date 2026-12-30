import type { AdminSession } from "src/admin/access";
import { listAdminPasskeys } from "src/admin/passkeys";
import { outstandingBankTransactions } from "src/admin/dashboard";
import { missingDeductionYear } from "src/admin/skat";
import { dbExecuteInTransaction } from "src/db/client";
import { AdminHeader } from "../admin-header";
import { PasskeyManager } from "./passkey-manager";

export async function AdminPasskeys({ session }: { session: AdminSession }) {
  const [keys, { outstanding, missingDeduction }] = await Promise.all([
    listAdminPasskeys(session),
    dbExecuteInTransaction(async (db) => ({
      ...(await outstandingBankTransactions(db)),
      missingDeduction: (await missingDeductionYear(db)) !== undefined,
    })),
  ]);
  return (
    <>
      <AdminHeader
        current="adgangsnoegler"
        outstanding={outstanding}
        missingDeduction={missingDeduction}
      />
      <main className="passkey-page">
        <h1>Adgangsnøgler</h1>
        <PasskeyManager
          keys={keys.map(({ id, name, last_used_at }) => ({
            id,
            name,
            lastUsed: last_used_at?.toISOString() ?? null,
            current: id === session.credentialId,
          }))}
        />
      </main>
    </>
  );
}
