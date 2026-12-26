import { createHash, randomBytes } from "node:crypto";
import { cookies } from "next/headers";
import type { PoolClient } from "pg";
import { dbExecuteInTransaction } from "src/db/client";

export const adminAccessPath = "/admin/adgang";
export const adminSessionCookie = "admin-passkey-session";

export function adminCookieOptions(base: string) {
  return {
    path: "/admin",
    httpOnly: true,
    secure: new URL(base).protocol === "https:",
    sameSite: "lax" as const,
  };
}

export function adminTokenHash(token: string) {
  return createHash("sha256").update(token).digest();
}

export async function createAdminSession(db: PoolClient, credentialId: string) {
  const maxAge = 24 * 3600;
  const token = randomBytes(32).toString("base64url");
  await db.query("delete from admin_passkey_session where expires_at <= now()");
  await db.query(
    "insert into admin_passkey_session (token_hash, credential_id, expires_at) values ($1, $2, now() + $3 * interval '1 second')",
    [adminTokenHash(token), credentialId, maxAge],
  );
  return { token, maxAge };
}

async function currentTokenHash() {
  const token = (await cookies()).get(adminSessionCookie)?.value;
  if (token && /^[A-Za-z0-9_-]{43}$/.test(token)) return adminTokenHash(token);
}

export async function readAdminSession() {
  const token = await currentTokenHash();
  if (!token) return;
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{ subject: string }>(
      `select subject from admin_passkey_session
       join admin_passkey on id = credential_id
       where token_hash = $1 and expires_at > now()`,
      [token],
    );
    return rows[0]?.subject;
  });
}

export async function clearAdminSession(base: string) {
  const token = await currentTokenHash();
  if (token) {
    await dbExecuteInTransaction((db) =>
      db.query("delete from admin_passkey_session where token_hash = $1", [
        token,
      ]),
    );
  }
  (await cookies()).set(adminSessionCookie, "", {
    ...adminCookieOptions(base),
    maxAge: 0,
  });
}
