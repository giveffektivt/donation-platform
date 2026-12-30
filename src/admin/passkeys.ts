import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type RegistrationResponseJSON,
  type WebAuthnCredential,
} from "@simplewebauthn/server";
import type { PoolClient } from "pg";
import { dbExecuteInTransaction } from "src/db/client";
import {
  adminTokenHash,
  createAdminSession,
  findAdminSession,
  type AdminSession,
} from "./access";

type Login = { subject: string; loginId: string };

function adminRelyingParty() {
  const url = new URL(process.env.ADMIN_BASE_URL!);
  return { rpID: url.hostname, origin: url.origin };
}

async function credentials(subject: string) {
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{ id: string }>(
      "select id from admin_passkey where subject = $1",
      [subject],
    );
    return rows;
  });
}

export async function hasAdminPasskeys(subject: string) {
  return (await credentials(subject)).length > 0;
}

async function saveChallenge(
  loginId: string,
  challenge: string,
  enrollmentHash: Buffer | null,
) {
  await dbExecuteInTransaction(async (db) => {
    await db.query(
      "delete from admin_passkey_challenge where expires_at <= now()",
    );
    await db.query(
      `insert into admin_passkey_challenge (login_id, challenge, enrollment_hash, expires_at)
       values ($1, $2, $3, now() + interval '5 minutes')
       on conflict (login_id) do update set challenge = excluded.challenge,
         enrollment_hash = excluded.enrollment_hash, expires_at = excluded.expires_at`,
      [loginId, challenge, enrollmentHash],
    );
  });
}

async function takeChallenge(loginId: string, enrollment: boolean) {
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{
      challenge: string;
      enrollment_hash: Buffer | null;
    }>(
      `delete from admin_passkey_challenge
       where login_id = $1 and expires_at > now() and (enrollment_hash is not null) = $2
       returning challenge, enrollment_hash`,
      [loginId, enrollment],
    );
    return rows[0];
  });
}

export async function adminAuthenticationOptions({ subject, loginId }: Login) {
  const allowCredentials = await credentials(subject);
  if (!allowCredentials.length) return null;
  const options = await generateAuthenticationOptions({
    rpID: adminRelyingParty().rpID,
    allowCredentials,
    userVerification: "required",
    timeout: 120_000,
  });
  await saveChallenge(loginId, options.challenge, null);
  return options;
}

export async function adminRegistrationOptions(
  { subject, loginId }: Login,
  enrollmentCode: string,
) {
  if (
    typeof enrollmentCode !== "string" ||
    !/^[A-Za-z0-9_-]{43}$/.test(enrollmentCode)
  )
    return null;
  const hash = adminTokenHash(enrollmentCode);
  const valid = await dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query(
      `select 1 from admin_passkey_enrollment
       where subject = $1 and token_hash = $2 and expires_at > now()
         and not exists (select 1 from admin_passkey where subject = $1)`,
      [subject, hash],
    );
    return rows.length > 0;
  });
  if (!valid) return null;
  const options = await registrationOptions(subject);
  await saveChallenge(loginId, options.challenge, hash);
  return options;
}

function managementChallengeId(session: AdminSession) {
  return `manage:${session.tokenHash.toString("hex")}`;
}

export async function managedRegistrationOptions(session: AdminSession) {
  const options = await registrationOptions(session.subject);
  await saveChallenge(managementChallengeId(session), options.challenge, null);
  return options;
}

async function registrationOptions(subject: string) {
  return generateRegistrationOptions({
    rpName: "Giv Effektivt Administration",
    rpID: adminRelyingParty().rpID,
    userName: subject,
    userID: Uint8Array.from(adminTokenHash(subject)),
    attestationType: "none",
    authenticatorSelection: {
      residentKey: "preferred",
      userVerification: "required",
    },
    excludeCredentials: await credentials(subject),
    timeout: 120_000,
  });
}

async function verifiedCredential(
  challenge: string,
  response: RegistrationResponseJSON,
) {
  const { rpID, origin } = adminRelyingParty();
  const result = await verifyRegistrationResponse({
    response,
    expectedChallenge: challenge,
    expectedOrigin: origin,
    expectedRPID: rpID,
    requireUserVerification: true,
  }).catch(() => null);
  if (result?.verified) return result.registrationInfo.credential;
}

async function lockPasskeys(db: PoolClient, subject: string) {
  await db.query(
    "select pg_advisory_xact_lock(hashtext('admin_passkey'), hashtext($1))",
    [subject],
  );
}

async function withManagedPasskeys<T>(
  session: AdminSession,
  change: (db: PoolClient) => Promise<T>,
) {
  return dbExecuteInTransaction(async (db) => {
    await lockPasskeys(db, session.subject);
    const active = await findAdminSession(db, session.tokenHash);
    if (active?.subject === session.subject) return change(db);
  });
}

async function insertPasskey(
  db: PoolClient,
  subject: string,
  { id, publicKey, counter }: WebAuthnCredential,
  name: string | null,
) {
  const inserted = await db.query(
    `insert into admin_passkey (id, subject, public_key, counter, name)
     values ($1, $2, $3, $4, $5) on conflict (id) do nothing`,
    [id, subject, Buffer.from(publicKey), counter, name],
  );
  return !!inserted.rowCount;
}

export async function registerAdminPasskey(
  { subject, loginId }: Login,
  response: RegistrationResponseJSON,
) {
  const challenge = await takeChallenge(loginId, true);
  if (!challenge?.enrollment_hash) return false;
  const credential = await verifiedCredential(challenge.challenge, response);
  if (!credential) return false;
  return dbExecuteInTransaction(async (db) => {
    await lockPasskeys(db, subject);
    const grant = await db.query(
      `delete from admin_passkey_enrollment
       where subject = $1 and token_hash = $2 and expires_at > now()
         and not exists (select 1 from admin_passkey where subject = $1)`,
      [subject, challenge.enrollment_hash],
    );
    if (!grant.rowCount) return false;
    return insertPasskey(db, subject, credential, null);
  });
}

function passkeyName(value: string) {
  if (typeof value !== "string") return null;
  const name = value.trim();
  return name.length > 0 && name.length <= 80 && !name.includes("\0")
    ? name
    : null;
}

export async function registerManagedPasskey(
  session: AdminSession,
  response: RegistrationResponseJSON,
  value: string,
) {
  const name = passkeyName(value);
  if (!name) return false;
  const challenge = await takeChallenge(managementChallengeId(session), false);
  if (!challenge) return false;
  const credential = await verifiedCredential(challenge.challenge, response);
  if (!credential) return false;
  return (
    (await withManagedPasskeys(session, (db) =>
      insertPasskey(db, session.subject, credential, name),
    )) ?? false
  );
}

export async function listAdminPasskeys({ subject }: AdminSession) {
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{
      id: string;
      name: string | null;
      last_used_at: Date | null;
    }>(
      `select id, name, last_used_at from admin_passkey
       where subject = $1 order by created_at, id`,
      [subject],
    );
    return rows;
  });
}

export async function renameAdminPasskey(
  session: AdminSession,
  id: string,
  value: string,
) {
  const name = passkeyName(value);
  if (!name || !validCredentialId(id)) return false;
  return (
    (await withManagedPasskeys(session, async (db) => {
      const result = await db.query(
        "update admin_passkey set name = $3 where subject = $1 and id = $2",
        [session.subject, id, name],
      );
      return !!result.rowCount;
    })) ?? false
  );
}

export async function removeAdminPasskey(session: AdminSession, id: string) {
  if (!validCredentialId(id)) return "unavailable";
  return (
    (await withManagedPasskeys(session, async (db) => {
      const { rows } = await db.query<{ id: string }>(
        "select id from admin_passkey where subject = $1",
        [session.subject],
      );
      if (!rows.some((key) => key.id === id)) return "unavailable";
      if (rows.length === 1) return "last";
      await db.query(
        "delete from admin_passkey where subject = $1 and id = $2",
        [session.subject, id],
      );
      return "removed";
    })) ?? "unavailable"
  );
}

function validCredentialId(id: string) {
  return (
    typeof id === "string" &&
    id.length > 0 &&
    id.length <= 1366 &&
    /^[A-Za-z0-9_-]+$/.test(id)
  );
}

export async function authenticateAdminPasskey(
  { subject, loginId }: Login,
  response: AuthenticationResponseJSON,
) {
  if (!validCredentialId(response?.id)) return null;
  const challenge = await takeChallenge(loginId, false);
  if (!challenge) return null;
  const { rpID, origin } = adminRelyingParty();
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{
      id: string;
      public_key: Buffer;
      counter: string;
    }>(
      "select id, public_key, counter from admin_passkey where id = $1 and subject = $2 for update",
      [response.id, subject],
    );
    const key = rows[0];
    if (!key) return null;
    const result = await verifyAuthenticationResponse({
      response,
      expectedChallenge: challenge.challenge,
      expectedOrigin: origin,
      expectedRPID: rpID,
      requireUserVerification: true,
      credential: {
        id: key.id,
        publicKey: Uint8Array.from(key.public_key),
        counter: Number(key.counter),
      },
    }).catch(() => null);
    if (!result?.verified) return null;
    await db.query(
      "update admin_passkey set counter = $1, last_used_at = clock_timestamp() where id = $2",
      [result.authenticationInfo.newCounter, key.id],
    );
    return createAdminSession(db, key.id);
  });
}
