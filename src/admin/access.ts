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

export type AdminSession = {
  subject: string;
  credentialId: string;
  tokenHash: Buffer;
};

export async function findAdminSession(db: PoolClient, tokenHash: Buffer) {
  const { rows } = await db.query<{ subject: string; credential_id: string }>(
    `select subject, credential_id from admin_passkey_session
     join admin_passkey on id = credential_id
     where token_hash = $1 and expires_at > now()`,
    [tokenHash],
  );
  const session = rows[0];
  if (session) {
    return {
      subject: session.subject,
      credentialId: session.credential_id,
      tokenHash,
    };
  }
}

export async function readAdminSession() {
  const tokenHash = await currentTokenHash();
  if (tokenHash)
    return dbExecuteInTransaction((db) => findAdminSession(db, tokenHash));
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
